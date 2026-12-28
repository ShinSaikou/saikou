package eu.kanade.tachiyomi.network

import android.content.Context
import com.shinsaikou.engine.NoSockets
import com.shinsaikou.engine.Platform
import eu.kanade.tachiyomi.network.interceptor.CloudflareInterceptor
import eu.kanade.tachiyomi.network.interceptor.UncaughtExceptionInterceptor
import eu.kanade.tachiyomi.network.interceptor.UserAgentInterceptor
import okhttp3.Cache
import okhttp3.OkHttpClient
import java.io.File
import java.io.IOException
import kotlin.time.Duration.Companion.minutes
import kotlin.time.Duration.Companion.seconds

/** The client extensions build theirs from. The class and its members are part of the extension API. */
class NetworkHelper(context: Context) {
    val cookieJar = AndroidCookieJar()

    /** iOS decides which certificates count. */
    val trustsUserCertificates: Boolean = false

    val client: OkHttpClient = OkHttpClient.Builder()
        .cookieJar(cookieJar)
        .connectTimeout(30.seconds)
        .readTimeout(30.seconds)
        .callTimeout(2.minutes)
        .cache(Cache(directory = File(context.cacheDir, "network_cache"), maxSize = 5L * 1024 * 1024))
        // Otherwise every start reads the certificate store, for connections nothing here opens.
        .sslSocketFactory(NoSockets, NoSockets.TrustNobody)
        .addInterceptor(UncaughtExceptionInterceptor())
        .addInterceptor(UserAgentInterceptor(::defaultUserAgentProvider))
        .addInterceptor(CloudflareInterceptor())
        .build()

    @Deprecated("The regular client handles Cloudflare by default")
    @Suppress("UNUSED")
    val cloudflareClient: OkHttpClient = client

    fun defaultUserAgentProvider(): String = Platform.userAgent
}

/** The site wants to see a browser first. The app opens one and shares the session it gets. */
class ChallengeException(val url: String, val status: Int) : IOException("This site asks for a browser check first")
