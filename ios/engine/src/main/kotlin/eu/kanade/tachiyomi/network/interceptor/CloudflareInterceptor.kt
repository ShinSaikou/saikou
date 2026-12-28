package eu.kanade.tachiyomi.network.interceptor

import eu.kanade.tachiyomi.network.ChallengeException
import okhttp3.Interceptor
import okhttp3.Response

/**
 * Tells a site that wants to see a browser from one that refuses. On Android this class opens the
 * browser itself; here the app does, so the call fails and says why. Extensions look for the class
 * by name in the client they are given, and won't work without it.
 */
class CloudflareInterceptor : Interceptor {
    override fun intercept(chain: Interceptor.Chain): Response {
        val response = chain.proceed(chain.request())
        if (response.code != 403 && response.code != 503) return response
        if (!response.isChallenge()) return response
        response.close()
        throw ChallengeException(response.request.url.toString(), response.code)
    }

    private fun Response.isChallenge(): Boolean {
        if (header("cf-mitigated").equals("challenge", ignoreCase = true)) return true
        if (header("Server")?.startsWith("cloudflare", ignoreCase = true) != true) return false
        return "/cdn-cgi/challenge-platform/" in peekBody(256 * 1024).string()
    }
}
