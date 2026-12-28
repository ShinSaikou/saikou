package com.shinsaikou.engine

import kotlinx.serialization.Serializable
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicLong

/** Makes one HTTP request, without following redirects or keeping cookies: OkHttp does both. */
interface Transport {
    /** Sends [request] and returns at once; [done] is called once, on any thread. */
    fun send(request: TransportRequest, done: (TransportResponse) -> Unit): Cancel

    fun interface Cancel {
        fun cancel()
    }
}

class TransportRequest(
    val url: String,
    val method: String,
    val headers: List<Pair<String, String>>,
    val body: ByteArray?,
    /** How long the server may stay silent. */
    val timeoutMillis: Long,
)

/** The server's answer, or [failure] when there was none. */
class TransportResponse(
    val code: Int,
    val message: String,
    val headers: List<Pair<String, String>>,
    val body: ByteArray,
    val failure: TransportFailure? = null,
)

@Serializable
class TransportFailure(val code: String, val message: String, val retryable: Boolean = false)

/** Hands requests to the app, which makes them with URLSession. */
internal class PhoneTransport : Transport {
    private val waiting = ConcurrentHashMap<Long, (TransportResponse) -> Unit>()
    private val nextId = AtomicLong(1)

    @Serializable
    private class Request(
        val id: String,
        val url: String,
        val method: String,
        val headers: List<List<String>>,
        val timeoutMillis: Long,
    )

    @Serializable
    private class Answer(
        val code: Int = 0,
        val message: String = "",
        val headers: List<List<String>> = emptyList(),
        val error: TransportFailure? = null,
    )

    override fun send(request: TransportRequest, done: (TransportResponse) -> Unit): Transport.Cancel {
        val id = nextId.getAndIncrement()
        waiting[id] = done
        val described = Request(
            id = id.toString(),
            url = request.url,
            method = request.method,
            headers = request.headers.map { (name, value) -> listOf(name, value) },
            timeoutMillis = request.timeoutMillis,
        )
        Bridge.fetch(id, EngineJson.encodeToString(described).encodeToByteArray(), request.body)
        return Transport.Cancel { if (waiting.remove(id) != null) Bridge.fetchCancel(id) }
    }

    fun answer(id: Long, result: ByteArray, body: ByteArray?) {
        val done = waiting.remove(id) ?: return
        val answer = try {
            EngineJson.decodeFromString<Answer>(result.decodeToString())
        } catch (e: IllegalArgumentException) {
            Answer(error = TransportFailure("INTERNAL", "The app's answer could not be read: ${e.message}"))
        }
        done(
            TransportResponse(
                code = answer.code,
                message = answer.message,
                headers = answer.headers.mapNotNull { if (it.size == 2) it[0] to it[1] else null },
                body = body ?: ByteArray(0),
                failure = answer.error,
            ),
        )
    }
}
