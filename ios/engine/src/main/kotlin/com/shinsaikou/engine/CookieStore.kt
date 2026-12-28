package com.shinsaikou.engine

import android.webkit.CookieManager
import android.webkit.ValueCallback
import kotlinx.serialization.Serializable
import okhttp3.Cookie
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import java.io.File

/** Every source's cookies, in one file. A cookie without an end date is kept too, as Android's are. */
internal class CookieStore(private val file: StoredFile) : CookieManager() {
    constructor(file: File) : this(StoredFile(file))

    @Serializable
    data class Saved(
        val name: String,
        val value: String,
        val domain: String,
        val path: String = "/",
        val expiresAt: Long? = null,
        val secure: Boolean = false,
        val httpOnly: Boolean = false,
        val hostOnly: Boolean = false,
    ) {
        fun toCookie(): Cookie? = try {
            Cookie.Builder().name(name.trim()).value(value.trim()).path(path)
                .apply {
                    val host = domain.trim().removePrefix(".")
                    if (hostOnly) hostOnlyDomain(host) else domain(host)
                    if (expiresAt != null) expiresAt(expiresAt)
                    if (secure) secure()
                    if (httpOnly) httpOnly()
                }
                .build()
        } catch (_: IllegalArgumentException) {
            null
        }
    }

    private val cookies = LinkedHashMap<Triple<String, String, String>, Cookie>()

    init {
        val saved = file.read()?.let { text ->
            runCatching { EngineJson.decodeFromString<List<Saved>>(text) }.getOrNull()
        }
        saved?.mapNotNull { it.toCookie() }?.forEach(::put)
    }

    private fun put(cookie: Cookie) {
        val key = Triple(cookie.name, cookie.domain, cookie.path)
        if (cookie.expiresAt <= System.currentTimeMillis()) cookies.remove(key) else cookies[key] = cookie
    }

    @Synchronized
    fun add(added: List<Cookie>) {
        added.forEach(::put)
        save()
    }

    private fun save() = file.write {
        synchronized(this) {
            EngineJson.encodeToString(
                cookies.values.map {
                    Saved(it.name, it.value, it.domain, it.path, it.expiresAt.takeIf { _ -> it.persistent }, it.secure, it.httpOnly, it.hostOnly)
                },
            )
        }
    }

    override fun setCookie(url: String, value: String?) {
        val address = url.asUrl() ?: return
        Cookie.parse(address, value ?: return)?.let { add(listOf(it)) }
    }

    @Synchronized
    override fun getCookie(url: String): String? {
        val address = url.asUrl() ?: return null
        val now = System.currentTimeMillis()
        return cookies.values.filter { it.expiresAt > now && it.matches(address) }
            // The more exact path first (RFC 6265, 5.4).
            .sortedByDescending { it.path.length }
            .joinToString("; ") { "${it.name}=${it.value}" }
            .ifEmpty { null }
    }

    /** Extensions pass a bare host name here as often as an address. */
    private fun String.asUrl(): HttpUrl? = toHttpUrlOrNull() ?: "https://${removePrefix(".")}".toHttpUrlOrNull()

    @Synchronized
    override fun hasCookies(): Boolean = cookies.isNotEmpty()

    override fun removeAllCookies(callback: ValueCallback<Boolean>?) = remove(callback) { true }

    override fun removeSessionCookies(callback: ValueCallback<Boolean>?) = remove(callback) { !it.persistent }

    private fun remove(callback: ValueCallback<Boolean>?, which: (Cookie) -> Boolean) {
        val removed = synchronized(this) { cookies.values.removeIf(which).also { if (it) save() } }
        callback?.onReceiveValue(removed)
    }

    override fun flush() {
        file.flush()
    }

    /** As [StoredFile.flush]. */
    fun isWritten(): Boolean = file.flush()
}
