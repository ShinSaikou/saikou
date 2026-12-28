package com.shinsaikou.engine

import okhttp3.Headers
import okhttp3.Interceptor
import okhttp3.MediaType.Companion.toMediaTypeOrNull
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import okio.Buffer
import java.io.IOException
import java.net.SocketTimeoutException
import java.util.concurrent.CompletableFuture
import java.util.concurrent.ExecutionException
import java.util.concurrent.TimeUnit
import java.util.concurrent.TimeoutException

/** A request that never got an answer, with the app's reason. */
class ConnectionException(message: String, val retryable: Boolean) : IOException(message)

/** The step where OkHttp would write to a socket: here the request goes to a [Transport] instead. */
internal object Exchange {
    @Volatile
    lateinit var transport: Transport

    fun run(chain: Interceptor.Chain): Response {
        val request = chain.request()
        if (request.header("Upgrade").equals("websocket", ignoreCase = true)) {
            throw IOException("Sources can't open web sockets here")
        }
        val body = request.body?.let { body -> Buffer().also(body::writeTo).readByteArray() }
        val answered = CompletableFuture<TransportResponse>()
        val silence = maxOf(chain.connectTimeoutMillis(), chain.readTimeoutMillis()).toLong()
        val sentAt = System.currentTimeMillis()
        val sent = transport.send(
            TransportRequest(request.url.toString(), request.method, request.headers.toList(), body, silence),
            answered::complete,
        )
        val answer = await(chain, answered, sent, silence)
        when (val failure = answer.failure) {
            null -> Unit
            else -> throw when (failure.code) {
                "TIMEOUT" -> SocketTimeoutException(failure.message)
                "CANCELLED" -> IOException("Canceled")
                else -> ConnectionException(failure.message, failure.retryable)
            }
        }
        val headers = Headers.Builder().apply {
            answer.headers.forEach { (name, value) -> addUnsafeNonAscii(name, value) }
        }.build()
        return Response.Builder()
            .request(request)
            .protocol(Protocol.HTTP_2)
            .code(answer.code)
            .message(answer.message)
            .headers(headers)
            .body(answer.body.toResponseBody(headers["Content-Type"]?.toMediaTypeOrNull()))
            .sentRequestAtMillis(sentAt)
            .receivedResponseAtMillis(System.currentTimeMillis())
            .build()
    }

    /**
     * Waits for the answer. OkHttp cancels a call by closing its socket, and there is none here, so
     * the wait looks up now and then. A call that ran out of time is cancelled by OkHttp too.
     */
    private fun await(
        chain: Interceptor.Chain,
        answered: CompletableFuture<TransportResponse>,
        sent: Transport.Cancel,
        silence: Long,
    ): TransportResponse {
        // The app's own timer should end it first; this one is for an answer that got lost.
        val deadline = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(silence + LOST_ANSWER_MS)
        while (true) {
            try {
                return answered.get(LOOK_UP_MS, TimeUnit.MILLISECONDS)
            } catch (_: TimeoutException) {
                if (chain.call().isCanceled()) {
                    sent.cancel()
                    throw IOException("Canceled")
                }
                if (silence > 0 && System.nanoTime() > deadline) {
                    sent.cancel()
                    throw SocketTimeoutException("timeout")
                }
            } catch (e: InterruptedException) {
                sent.cancel()
                Thread.currentThread().interrupt()
                throw IOException("Interrupted", e)
            } catch (e: ExecutionException) {
                throw IOException(e.cause)
            }
        }
    }

    private const val LOOK_UP_MS = 100L
    private const val LOST_ANSWER_MS = 120_000L
}
