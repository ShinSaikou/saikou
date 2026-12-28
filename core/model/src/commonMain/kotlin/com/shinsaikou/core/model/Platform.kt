package com.shinsaikou.core.model

/** `java.io.Serializable` on Android, where saved state may hold an entry; nothing on iOS. */
expect interface PlatformSerializable

/** Compose's `@Immutable` on Android; nothing on iOS. */
@Target(AnnotationTarget.CLASS)
@Retention(AnnotationRetention.BINARY)
expect annotation class Immutable()
