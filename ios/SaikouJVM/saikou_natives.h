// The bridge class's natives for images, drawing, text and scripts (saikou_natives.m).
#ifndef SAIKOU_NATIVES_H
#define SAIKOU_NATIVES_H

#include <jni.h>

// Registers them on the bridge class. Returns JNI_OK, or an error with an exception pending.
jint sk_register_natives(JNIEnv *env, jclass bridge);

#endif
