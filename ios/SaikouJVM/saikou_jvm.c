// Saikou: JNI shim between the app and the embedded extension host (see saikou_jvm.h).
//
// The host's bridge class declares four natives for its traffic (complete, emit, fetch, fetchCancel),
// registered here with RegisterNatives, the ones in saikou_natives.m, and three static entry points
// (start, call, fetchResult) that this file calls.
//
// Threads:
// - One boot thread (8 MB stack) creates the VM, registers the natives and calls start(config),
//   while sk_jvm_start waits for its report. The thread that calls sk_jvm_start is never attached
//   to the VM, so a short-lived thread (a Swift task, a GCD worker) can boot the VM and then exit.
// - After a good start the boot thread stays, already attached because it created the VM, and
//   delivers fetch results for the rest of the process. An app that answers a fetch from inside
//   its fetch callback therefore never re-enters the VM on the requesting thread. Delivery starts
//   only after start(config) returns, so the host's start must never wait on an HTTP request: it
//   would hang until that request's deadline (read timeout plus 120 s). Today's host doesn't.
// - Other threads that call sk_jvm_call attach themselves once, as daemons, and detach when they
//   exit.
#include "saikou_jvm.h"
#include "saikou_natives.h"

#include <jni.h>

#include <pthread.h>
#include <stdarg.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define BOOT_STACK_SIZE (8u << 20)  // an iOS device's main thread has 1 MB; the VM's own threads get more

enum { STATE_IDLE, STATE_STARTING, STATE_RUNNING, STATE_FAILED };
static _Atomic int state = STATE_IDLE;
// The first start's error. Written before the state becomes FAILED, read only after.
static char start_error[512];

// Written by the boot thread before the state becomes RUNNING, read only after.
static JavaVM *vm;
static jclass bridge;
static jmethodID m_start, m_call, m_fetch_result;

static sk_jvm_callbacks callbacks;
static pthread_key_t attached_key;
static int key_made;

// The boot thread's inputs, copied from the caller. The option strings and their array are kept for
// the life of the process: whether OpenJ9 keeps pointers to them after JNI_CreateJavaVM is
// unverified, and a Swift caller frees its C strings as soon as the call returns.
static JavaVMOption *vm_options;
static int vm_option_count;
static char *bridge_name;
static uint8_t *start_config;
static size_t start_config_length;

static pthread_mutex_t boot_lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t boot_reported = PTHREAD_COND_INITIALIZER;
static int boot_done;

#ifdef SK_JVM_FAULTS
// Test-only: SK_JVM_FAIL_BODY_ALLOC set at start makes every non-empty response body behave as if
// NewByteArray failed.
static int fail_body_alloc;
#endif

typedef struct result {
    int64_t id;
    uint8_t *meta;
    size_t meta_length;
    uint8_t *body;
    size_t body_length;
    struct result *next;
} result;

static pthread_mutex_t queue_lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t queue_ready = PTHREAD_COND_INITIALIZER;
static result *queue_head, *queue_tail;

static void fail(char *error, size_t size, const char *format, ...) {
    if (!error || !size) return;
    va_list args;
    va_start(args, format);
    vsnprintf(error, size, format, args);
    va_end(args);
}

static void detach_thread(void *value) {
    (void)value;
    if (vm) (*vm)->DetachCurrentThread(vm);
}

// The calling thread's JNIEnv, attaching it as a daemon thread the first time.
static JNIEnv *thread_env(void) {
    JNIEnv *env = NULL;
    jint status = (*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_8);
    if (status == JNI_OK) return env;
    if (status != JNI_EDETACHED) return NULL;
    JavaVMAttachArgs args = {JNI_VERSION_1_8, "saikou-native", NULL};
    if ((*vm)->AttachCurrentThreadAsDaemon(vm, (void **)&env, &args) != JNI_OK) return NULL;
    pthread_setspecific(attached_key, (void *)1);
    return env;
}

// Clears a pending exception; returns whether there was one. With a buffer, it always writes a
// description: the exception's toString, or a fixed text when that is not available.
static int clear_exception(JNIEnv *env, char *error, size_t size) {
    if (!(*env)->ExceptionCheck(env)) return 0;
    jthrowable thrown = (*env)->ExceptionOccurred(env);
    (*env)->ExceptionClear(env);
    if (!error || !size) {
        if (thrown) (*env)->DeleteLocalRef(env, thrown);
        return 1;
    }
    fail(error, size, "exception (could not be described)");
    if (!thrown) return 1;
    jclass type = (*env)->GetObjectClass(env, thrown);
    jmethodID to_string = type ? (*env)->GetMethodID(env, type, "toString", "()Ljava/lang/String;") : NULL;
    if (!to_string) {
        (*env)->ExceptionClear(env);
    } else {
        jstring text = (jstring)(*env)->CallObjectMethod(env, thrown, to_string);
        if ((*env)->ExceptionCheck(env)) {
            (*env)->ExceptionClear(env);
            fail(error, size, "exception (toString threw)");
        } else if (!text) {
            fail(error, size, "exception (toString returned null)");
        } else {
            const char *chars = (*env)->GetStringUTFChars(env, text, NULL);
            if (chars) {
                fail(error, size, "%s", chars);
                (*env)->ReleaseStringUTFChars(env, text, chars);
            } else {
                (*env)->ExceptionClear(env);
            }
            (*env)->DeleteLocalRef(env, text);
        }
    }
    if (type) (*env)->DeleteLocalRef(env, type);
    (*env)->DeleteLocalRef(env, thrown);
    return 1;
}

// A malloc'd copy of a Java byte array; *length gets its size. NULL for a null array, and also when
// the copy could not be made: callers tell the two apart by the array.
static uint8_t *copy_bytes(JNIEnv *env, jbyteArray array, size_t *length) {
    *length = 0;
    if (!array) return NULL;
    jsize size = (*env)->GetArrayLength(env, array);
    uint8_t *copy = malloc(size > 0 ? (size_t)size : 1);
    if (!copy) return NULL;
    (*env)->GetByteArrayRegion(env, array, 0, size, (jbyte *)copy);
    if ((*env)->ExceptionCheck(env)) {
        (*env)->ExceptionClear(env);
        free(copy);
        return NULL;
    }
    *length = (size_t)size;
    return copy;
}

// A new Java byte array holding `bytes`, or NULL. A Java array holds at most INT32_MAX bytes, so a
// longer buffer gets NULL without calling JNI (a cast to jsize would wrap negative). After a NULL
// from JNI an exception may be pending: the caller clears it before any other JNI call.
static jbyteArray new_bytes(JNIEnv *env, const uint8_t *bytes, size_t length) {
    if (length > INT32_MAX || (length && !bytes)) return NULL;
    jbyteArray array = (*env)->NewByteArray(env, (jsize)length);
    if (array && length) (*env)->SetByteArrayRegion(env, array, 0, (jsize)length, (const jbyte *)bytes);
    return array;
}

// --- fetch results ---------------------------------------------------------------------------

// Queues a result for delivery, or frees it when the VM neither runs nor is starting. Returns
// whether it was queued.
static int enqueue(result *entry) {
    pthread_mutex_lock(&queue_lock);
    int open = atomic_load(&state) == STATE_STARTING || atomic_load(&state) == STATE_RUNNING;
    if (open) {
        if (queue_tail) queue_tail->next = entry; else queue_head = entry;
        queue_tail = entry;
        pthread_cond_signal(&queue_ready);
    }
    pthread_mutex_unlock(&queue_lock);
    if (!open) {
        free(entry->meta);
        free(entry->body);
        free(entry);
    }
    return open;
}

// The JSON of a fetch result that failed in the app with error INTERNAL (retryable). `message` must
// not need JSON escaping.
static int error_json(char *out, size_t size, int64_t id, const char *message) {
    int length = snprintf(out, size,
                          "{\"id\":\"%lld\",\"code\":0,\"message\":\"\",\"headers\":[],"
                          "\"error\":{\"code\":\"INTERNAL\",\"message\":\"%s\",\"retryable\":true}}",
                          (long long)id, message);
    return length > 0 && (size_t)length < size ? length : -1;
}

// Answers fetch `id` with error INTERNAL through the delivery queue.
static void queue_error(int64_t id, const char *message) {
    char text[384];
    int length = error_json(text, sizeof text, id, message);
    if (length < 0 || sk_jvm_fetch_result(id, (const uint8_t *)text, (size_t)length, NULL, 0) != 0) {
        fprintf(stderr, "saikou-jvm: fetch %lld: could not queue an error result (%s)\n", (long long)id, message);
    }
}

// Hands one result to the host. When its arrays cannot be made (out of memory), the extension gets
// an error result instead of waiting for a reply that never comes.
static void deliver(JNIEnv *env, const result *next) {
    jbyteArray meta = new_bytes(env, next->meta, next->meta_length);
    if (!meta) clear_exception(env, NULL, 0);
    jbyteArray body = NULL;
    int body_failed = 0;
    if (meta && next->body) {
#ifdef SK_JVM_FAULTS
        if (fail_body_alloc && next->body_length > 0) body_failed = 1;
#endif
        if (!body_failed && !(body = new_bytes(env, next->body, next->body_length))) {
            clear_exception(env, NULL, 0);
            body_failed = 1;
        }
    }
    if (!meta || body_failed) {
        if (meta) (*env)->DeleteLocalRef(env, meta);
        size_t size = next->body ? next->body_length : next->meta_length;
        char message[128], text[384];
        snprintf(message, sizeof message, "Out of memory: a %zu-byte response could not be handed to the extension", size);
        int length = error_json(text, sizeof text, next->id, message);
        meta = length > 0 ? new_bytes(env, (const uint8_t *)text, (size_t)length) : NULL;
        if (!meta) {
            clear_exception(env, NULL, 0);
            // The host's deadline (read timeout plus 120 s) ends the wait.
            fprintf(stderr, "saikou-jvm: fetch %lld: a %zu-byte response was dropped (out of memory)\n", (long long)next->id, size);
            return;
        }
    }
    (*env)->CallStaticVoidMethod(env, bridge, m_fetch_result, (jlong)next->id, meta, body);
    char error[512] = "";
    if (clear_exception(env, error, sizeof error)) fprintf(stderr, "saikou-jvm: fetchResult %lld threw %s\n", (long long)next->id, error);
    (*env)->DeleteLocalRef(env, meta);
    if (body) (*env)->DeleteLocalRef(env, body);
}

// The boot thread's work after a good start. Never returns.
static void deliver_results(JNIEnv *env) {
    for (;;) {
        pthread_mutex_lock(&queue_lock);
        while (!queue_head) pthread_cond_wait(&queue_ready, &queue_lock);
        result *next = queue_head;
        queue_head = next->next;
        if (!queue_head) queue_tail = NULL;
        pthread_mutex_unlock(&queue_lock);

        deliver(env, next);
        free(next->meta);
        free(next->body);
        free(next);
    }
}

// Frees results queued while the start was still running (the state is FAILED, so none follow).
static void drop_queued_results(void) {
    pthread_mutex_lock(&queue_lock);
    result *next = queue_head;
    queue_head = queue_tail = NULL;
    pthread_mutex_unlock(&queue_lock);
    while (next) {
        result *after = next->next;
        free(next->meta);
        free(next->body);
        free(next);
        next = after;
    }
}

int sk_jvm_fetch_result(int64_t id, const uint8_t *meta, size_t meta_length, uint8_t *body, size_t body_length) {
    int current = atomic_load(&state);
    if (!meta || (current != STATE_STARTING && current != STATE_RUNNING)) {
        free(body);
        return -1;
    }
    result *entry = calloc(1, sizeof *entry);
    uint8_t *meta_copy = malloc(meta_length ? meta_length : 1);
    if (!entry || !meta_copy) {
        free(entry);
        free(meta_copy);
        free(body);
        return -1;
    }
    memcpy(meta_copy, meta, meta_length);
    *entry = (result){id, meta_copy, meta_length, body, body ? body_length : 0, NULL};
    return enqueue(entry) ? 0 : -1;
}

// --- natives the bridge declares -------------------------------------------------------------

static void JNICALL native_complete(JNIEnv *env, jclass cls, jlong id, jbyteArray response) {
    (void)cls;
    size_t length;
    uint8_t *bytes = copy_bytes(env, response, &length);
    if (callbacks.complete) callbacks.complete(callbacks.context, (int64_t)id, bytes ? bytes : (const uint8_t *)"", length);
    free(bytes);
}

static void JNICALL native_emit(JNIEnv *env, jclass cls, jbyteArray event) {
    (void)cls;
    size_t length;
    uint8_t *bytes = copy_bytes(env, event, &length);
    if (callbacks.emit) callbacks.emit(callbacks.context, bytes ? bytes : (const uint8_t *)"", length);
    free(bytes);
}

static void JNICALL native_fetch(JNIEnv *env, jclass cls, jlong id, jbyteArray meta, jbyteArray body) {
    (void)cls;
    size_t meta_length, body_length;
    uint8_t *meta_bytes = copy_bytes(env, meta, &meta_length);
    uint8_t *body_bytes = copy_bytes(env, body, &body_length);
    // Never hand the app a request without its body: a login POST would go out empty.
    if (!meta_bytes || (body && !body_bytes) || !callbacks.fetch) {
        char message[128];
        if (!callbacks.fetch) {
            snprintf(message, sizeof message, "The app does not perform HTTP requests");
        } else if (!meta_bytes) {
            snprintf(message, sizeof message, "Out of memory: the request could not be handed to the app");
        } else {
            snprintf(message, sizeof message, "Out of memory: a %d-byte request body could not be handed to the app",
                     (int)(*env)->GetArrayLength(env, body));
        }
        free(meta_bytes);
        free(body_bytes);
        queue_error((int64_t)id, message);
        return;
    }
    callbacks.fetch(callbacks.context, (int64_t)id, meta_bytes, meta_length, body_bytes, body_length);
    free(meta_bytes);
}

static void JNICALL native_fetch_cancel(JNIEnv *env, jclass cls, jlong id) {
    (void)env;
    (void)cls;
    if (callbacks.fetch_cancel) callbacks.fetch_cancel(callbacks.context, (int64_t)id);
}

// --- start -----------------------------------------------------------------------------------

// Finds the bridge class, registers the natives and looks up the three entry points.
static int bind_bridge(JNIEnv *env, char *error, size_t size) {
    char thrown[400] = "";
    jclass found = (*env)->FindClass(env, bridge_name);
    if (!found) {
        clear_exception(env, thrown, sizeof thrown);
        fail(error, size, "bridge class %s not found: %s", bridge_name, thrown);
        return 0;
    }
    bridge = (jclass)(*env)->NewGlobalRef(env, found);
    (*env)->DeleteLocalRef(env, found);
    if (!bridge) {
        clear_exception(env, NULL, 0);
        fail(error, size, "out of memory (a global reference to %s)", bridge_name);
        return 0;
    }
    JNINativeMethod natives[] = {
        {"complete", "(J[B)V", (void *)native_complete},
        {"emit", "([B)V", (void *)native_emit},
        {"fetch", "(J[B[B)V", (void *)native_fetch},
        {"fetchCancel", "(J)V", (void *)native_fetch_cancel},
    };
    if ((*env)->RegisterNatives(env, bridge, natives, (jint)(sizeof natives / sizeof natives[0])) != JNI_OK ||
        sk_register_natives(env, bridge) != JNI_OK) {
        clear_exception(env, thrown, sizeof thrown);
        fail(error, size, "RegisterNatives failed on %s: %s", bridge_name, thrown);
        return 0;
    }
    static const struct { jmethodID *id; const char *name, *signature; } entries[] = {
        {&m_start, "start", "([B)Ljava/lang/String;"},
        {&m_call, "call", "(J[B)V"},
        {&m_fetch_result, "fetchResult", "(J[B[B)V"},
    };
    for (size_t i = 0; i < sizeof entries / sizeof entries[0]; i++) {
        *entries[i].id = (*env)->GetStaticMethodID(env, bridge, entries[i].name, entries[i].signature);
        if (!*entries[i].id) {
            clear_exception(env, thrown, sizeof thrown);
            fail(error, size, "bridge entry point %s%s missing: %s", entries[i].name, entries[i].signature, thrown);
            return 0;
        }
    }
    return 1;
}

// Calls the bridge's start(config): null means the host runs.
static int start_host(JNIEnv *env, char *error, size_t size) {
    char thrown[400] = "";
    jbyteArray config = new_bytes(env, start_config, start_config_length);
    if (!config) {
        clear_exception(env, NULL, 0);
        fail(error, size, "out of memory (the %zu-byte start configuration)", start_config_length);
        return 0;
    }
    jstring refused = (jstring)(*env)->CallStaticObjectMethod(env, bridge, m_start, config);
    (*env)->DeleteLocalRef(env, config);
    if (clear_exception(env, thrown, sizeof thrown)) {
        fail(error, size, "start threw %s", thrown);
        return 0;
    }
    if (refused) {
        const char *chars = (*env)->GetStringUTFChars(env, refused, NULL);
        if (!chars) clear_exception(env, NULL, 0);
        fail(error, size, "%s", chars ? chars : "the host refused to start");
        if (chars) (*env)->ReleaseStringUTFChars(env, refused, chars);
        (*env)->DeleteLocalRef(env, refused);
        return 0;
    }
    return 1;
}

// Sets the start's outcome and wakes sk_jvm_start.
static void report(int outcome, const char *error) {
    if (error) snprintf(start_error, sizeof start_error, "%s", error);
    pthread_mutex_lock(&boot_lock);
    atomic_store(&state, outcome);
    boot_done = 1;
    pthread_cond_broadcast(&boot_reported);
    pthread_mutex_unlock(&boot_lock);
}

static void *boot_main(void *unused) {
    (void)unused;
    char error[512] = "";
    JavaVM *created = NULL;
    JNIEnv *env = NULL;
    JavaVMInitArgs args = {
        .version = JNI_VERSION_1_8,
        .nOptions = vm_option_count,
        .options = vm_options,
        .ignoreUnrecognized = JNI_FALSE,
    };
    jint status = JNI_CreateJavaVM(&created, (void **)&env, &args);
    if (status != JNI_OK) {
        fail(error, sizeof error, "JNI_CreateJavaVM returned %d", (int)status);
        report(STATE_FAILED, error);
        drop_queued_results();
        return NULL;
    }
    vm = created;
    int started = bind_bridge(env, error, sizeof error) && start_host(env, error, sizeof error);
    free(bridge_name);
    free(start_config);
    bridge_name = NULL;
    start_config = NULL;
    if (!started) {
        // The VM stays (it cannot be created twice in a process), but nothing uses it: calls need
        // RUNNING. This thread leaves it, so it can exit.
        jint detached = (*vm)->DetachCurrentThread(vm);
        if (detached != JNI_OK) fprintf(stderr, "saikou-jvm: the boot thread could not detach (%d)\n", (int)detached);
        report(STATE_FAILED, error);
        drop_queued_results();
        return NULL;
    }
    report(STATE_RUNNING, NULL);
    deliver_results(env);
    return NULL;
}

// Frees the boot inputs after a start that never reached JNI_CreateJavaVM.
static void free_boot_inputs(void) {
    if (vm_options) {
        for (int i = 0; i < vm_option_count; i++) free(vm_options[i].optionString);
        free(vm_options);
    }
    free(bridge_name);
    free(start_config);
    vm_options = NULL;
    vm_option_count = 0;
    bridge_name = NULL;
    start_config = NULL;
}

int sk_jvm_start(void *reserved, const char *const *options, int option_count, const char *bridge_class,
                 const uint8_t *config, size_t config_length, sk_jvm_callbacks given, char *error, size_t error_size) {
    fail(error, error_size, "%s", "");
    if (reserved) {
        fail(error, error_size, "reserved must be NULL");
        return -1;
    }
    if (option_count < 0 || (option_count > 0 && !options) || !bridge_class || (config_length && !config)) {
        fail(error, error_size, "invalid arguments");
        return -1;
    }
    int expected = STATE_IDLE;
    if (!atomic_compare_exchange_strong(&state, &expected, STATE_STARTING)) {
        if (expected == STATE_FAILED) fail(error, error_size, "an earlier start failed: %s", start_error);
        else if (expected == STATE_STARTING) fail(error, error_size, "the JVM is already starting");
        else fail(error, error_size, "the JVM is already running");
        return -1;
    }
    // Failures before the boot thread runs leave no VM behind, so the state goes back to IDLE and
    // they return -2: the caller may try again.
    // Not pthread_once: a failed pthread_key_create must be tried again by the next start. Only the
    // caller that moved the state to STARTING gets here, so no lock is needed.
    if (!key_made) key_made = pthread_key_create(&attached_key, detach_thread) == 0;
    if (!key_made) {
        atomic_store(&state, STATE_IDLE);
        fail(error, error_size, "pthread_key_create failed");
        return -2;
    }
    vm_options = calloc(option_count > 0 ? (size_t)option_count : 1, sizeof *vm_options);
    int copied = vm_options != NULL;
    for (int i = 0; copied && i < option_count; i++) {
        vm_options[i].optionString = strdup(options[i] ? options[i] : "");
        vm_option_count = i + 1;
        copied = vm_options[i].optionString != NULL;
    }
    bridge_name = strdup(bridge_class);
    start_config = malloc(config_length ? config_length : 1);
    if (!copied || !bridge_name || !start_config) {
        free_boot_inputs();
        atomic_store(&state, STATE_IDLE);
        fail(error, error_size, "out of memory");
        return -2;
    }
    if (config_length) memcpy(start_config, config, config_length);
    start_config_length = config_length;
    callbacks = given;
#ifdef SK_JVM_FAULTS
    fail_body_alloc = getenv("SK_JVM_FAIL_BODY_ALLOC") != NULL;
    if (fail_body_alloc) fprintf(stderr, "saikou-jvm: fault SK_JVM_FAIL_BODY_ALLOC is on\n");
#endif

    pthread_mutex_lock(&boot_lock);
    boot_done = 0;
    pthread_mutex_unlock(&boot_lock);
    pthread_t boot;
    pthread_attr_t attributes;
    pthread_attr_init(&attributes);
    pthread_attr_setstacksize(&attributes, BOOT_STACK_SIZE);
    pthread_attr_setdetachstate(&attributes, PTHREAD_CREATE_DETACHED);
    int spawned = pthread_create(&boot, &attributes, boot_main, NULL);
    pthread_attr_destroy(&attributes);
    if (spawned != 0) {
        free_boot_inputs();
        atomic_store(&state, STATE_IDLE);
        fail(error, error_size, "could not start the boot thread (%d)", spawned);
        return -2;
    }

    pthread_mutex_lock(&boot_lock);
    while (!boot_done) pthread_cond_wait(&boot_reported, &boot_lock);
    pthread_mutex_unlock(&boot_lock);
    if (atomic_load(&state) == STATE_RUNNING) return 0;
    fail(error, error_size, "%s", start_error);
    return -1;
}

// --- call ------------------------------------------------------------------------------------

int sk_jvm_call(int64_t id, const uint8_t *request, size_t length) {
    if (atomic_load(&state) != STATE_RUNNING || (!request && length)) return -1;
    JNIEnv *env = thread_env();
    if (!env) return -1;
    jbyteArray bytes = new_bytes(env, request, length);
    if (!bytes) {
        clear_exception(env, NULL, 0);
        return -1;
    }
    (*env)->CallStaticVoidMethod(env, bridge, m_call, (jlong)id, bytes);
    (*env)->DeleteLocalRef(env, bytes);
    char error[512] = "";
    if (clear_exception(env, error, sizeof error)) {
        fprintf(stderr, "saikou-jvm: call %lld threw %s\n", (long long)id, error);
        return -1;
    }
    return 0;
}
