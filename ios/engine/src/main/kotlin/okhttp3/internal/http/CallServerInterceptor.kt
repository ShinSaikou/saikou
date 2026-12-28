package okhttp3.internal.http

import com.shinsaikou.engine.Exchange
import okhttp3.Interceptor
import okhttp3.Response

/**
 * Takes the place of OkHttp's class of the same name, the last step of a call, which writes to the
 * connection's socket. Redirects, cookies, the cache and every interceptor stay OkHttp's.
 */
object CallServerInterceptor : Interceptor {
    override fun intercept(chain: Interceptor.Chain): Response = Exchange.run(chain)
}
