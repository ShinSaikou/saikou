package okhttp3.internal.connection

import okhttp3.Interceptor
import okhttp3.Response

/**
 * Takes the place of OkHttp's class of the same name, which opens a connection. The app makes the
 * requests, so there is nothing to open. The engine's jar holds this one and leaves OkHttp's out.
 */
object ConnectInterceptor : Interceptor {
    override fun intercept(chain: Interceptor.Chain): Response = chain.proceed(chain.request())
}
