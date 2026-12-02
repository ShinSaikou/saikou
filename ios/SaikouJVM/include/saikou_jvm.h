// Saikou's JNI shim for the embedded extension host: boots the VM, registers the bridge natives and
// hands requests, replies, events and HTTP traffic between the app and the host.
// Ported from the iOS spike's shim (the same code, with the oc_jvm_ names renamed sk_jvm_).
#ifndef SAIKOU_JVM_H
#define SAIKOU_JVM_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// The callbacks run on the VM's threads, which have no autorelease pool: Objective-C and Swift
// callbacks wrap their bodies in one.
typedef struct {
    void *context;
    // A reply to sk_jvm_call(id, ...). The bytes are only valid during the call.
    void (*complete)(void *context, int64_t id, const uint8_t *bytes, size_t length);
    // A host event (UTF-8 JSON). The bytes are only valid during the call.
    void (*emit)(void *context, const uint8_t *bytes, size_t length);
    // An extension HTTP request: metadata JSON (valid during the call) and the raw request body, which
    // the callee owns and must free (NULL when there is none). Answer with sk_jvm_fetch_result. When
    // the shim cannot copy a request or its body, it answers the request with an error itself and
    // this is not called, so a request never goes out without its body. Without this callback every
    // request fails.
    void (*fetch)(void *context, int64_t id, const uint8_t *meta, size_t meta_length, uint8_t *body, size_t body_length);
    // The answer to fetch id is no longer needed: cancel the request. Optional.
    void (*fetch_cancel)(void *context, int64_t id);
} sk_jvm_callbacks;

// Boots the VM with `options` (JavaVMOption strings), registers the bridge natives on `bridge_class`
// (slash-separated), and calls its start(config). Returns 0 on success. On failure it writes a message
// to `error` (always, when given) and returns -2 when it failed before creating the VM (out of
// memory, no boot thread or thread key: the shim stays idle and accepts another start), or -1
// otherwise. `reserved` must be NULL.
// The VM is created on a thread of the shim's own (8 MB stack), which then delivers fetch results;
// the calling thread only waits and is never attached to the VM, so it may exit afterwards. Every
// argument is copied. One start per process: once a start got as far as creating the VM, a second
// call returns -1 ("the JVM is already running", or "an earlier start failed: <its error>"), because
// a failed start may leave a VM behind.
int sk_jvm_start(void *reserved, const char *const *options, int option_count, const char *bridge_class,
                 const uint8_t *config, size_t config_length, sk_jvm_callbacks callbacks, char *error,
                 size_t error_size);

// Sends one JSON-RPC request; the reply arrives through callbacks.complete with the same id.
// Returns 0, or -1 when the VM has not started successfully or the call threw. Any thread may call
// it; a thread is attached to the VM (as a daemon) on its first call and detached when it exits.
int sk_jvm_call(int64_t id, const uint8_t *request, size_t length);

// Answers fetch `id`: `meta` is copied; `body` (may be NULL) becomes the shim's and is freed after
// delivery. Delivery happens on the shim's own thread. If the body cannot be handed to the VM (out
// of memory), the extension gets an INTERNAL error instead of waiting. Returns 0 when queued, -1
// otherwise, including before sk_jvm_start or after it failed (the body is freed either way).
int sk_jvm_fetch_result(int64_t id, const uint8_t *meta, size_t meta_length, uint8_t *body, size_t body_length);

#ifdef __cplusplus
}
#endif

#endif
