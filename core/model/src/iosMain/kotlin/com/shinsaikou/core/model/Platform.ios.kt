package com.shinsaikou.core.model

actual interface PlatformSerializable

@Target(AnnotationTarget.CLASS)
@Retention(AnnotationRetention.BINARY)
actual annotation class Immutable
