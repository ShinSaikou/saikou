package com.shinsaikou.engine

import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.junit.jupiter.api.Assertions.assertArrayEquals
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.BeforeEach
import org.junit.jupiter.api.Test
import java.io.IOException
import java.io.InterruptedIOException
import java.net.SocketTimeoutException
import java.util.concurrent.CompletableFuture
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/** OkHttp with the engine's own last steps, as extensions use it. */
class TransportTest {
    private val transport = CannedTransport()
    private val client = OkHttpClient.Builder().sslSocketFactory(NoSockets, NoSockets.TrustNobody).build()

    @BeforeEach
    fun route() {
        Exchange.transport = transport
    }

    private fun answer(code: Int, body: ByteArray = ByteArray(0), vararg headers: Pair<String, String>) =
        TransportResponse(code, "", headers.toList(), body)

    private fun get(url: String) = client.newCall(Request.Builder().url(url).build()).execute()

    @Test
    fun theRequestGoesOutWholeAndTheAnswerComesBack() {
        val sent = byteArrayOf(0, 1, -1)
        val got = byteArrayOf(5, 0, -2)
        transport.pages["https://example.com/post"] = {
            answer(201, got, "Content-Type" to "image/png", "Set-Cookie" to "a=1", "Set-Cookie" to "b=2", "X-Name" to "漫")
        }
        val request = Request.Builder().url("https://example.com/post")
            .header("X-Mine", "yes")
            .post(sent.toRequestBody("application/octet-stream".toMediaType()))
            .build()
        client.newCall(request).execute().use { response ->
            assertEquals(201, response.code)
            assertEquals(listOf("a=1", "b=2"), response.headers("Set-Cookie"))
            assertEquals("漫", response.header("X-Name"))
            assertEquals("image/png", response.body.contentType().toString())
            assertArrayEquals(got, response.body.bytes())
        }
        val seen = transport.requests.single()
        assertEquals("POST", seen.method)
        assertArrayEquals(sent, seen.body)
        val headers = seen.headers.associate { it.first.lowercase() to it.second }
        assertEquals("yes", headers["x-mine"])
        assertEquals("application/octet-stream", headers["content-type"])
        assertEquals("3", headers["content-length"])
    }

    @Test
    fun redirectsAreFollowedByOkHttp() {
        transport.pages["https://example.com/a"] = { answer(302, headers = arrayOf("Location" to "/b")) }
        transport.pages["https://example.com/b"] = { answer(200, "there".toByteArray()) }
        get("https://example.com/a").use {
            assertEquals("there", it.body.string())
            assertEquals("https://example.com/b", it.request.url.toString())
        }
        assertEquals(2, transport.requests.size)
    }

    @Test
    fun failuresBecomeTheExceptionsSourcesExpect() {
        fun fail(code: String, retryable: Boolean = false) {
            transport.pages["https://example.com/$code"] =
                { TransportResponse(0, "", emptyList(), ByteArray(0), TransportFailure(code, "why $code", retryable)) }
        }
        fail("TIMEOUT")
        fail("NETWORK", retryable = true)
        fail("CANCELLED")
        assertThrows(SocketTimeoutException::class.java) { get("https://example.com/TIMEOUT") }
        val network = assertThrows(ConnectionException::class.java) { get("https://example.com/NETWORK") }
        assertEquals("why NETWORK", network.message)
        assertEquals(true, network.retryable)
        assertEquals("Canceled", assertThrows(IOException::class.java) { get("https://example.com/CANCELLED") }.message)
    }

    @Test
    fun webSocketsAreRefusedBeforeAnythingIsSent() {
        val request = Request.Builder().url("https://example.com/ws").header("Upgrade", "WebSocket").build()
        assertThrows(IOException::class.java) { client.newCall(request).execute() }
        assertEquals(0, transport.requests.size)
    }

    /** Never answers, and says when it was asked and when it was told to stop. */
    private class Silent : Transport {
        val asked = CountDownLatch(1)
        val stopped = CountDownLatch(1)

        override fun send(request: TransportRequest, done: (TransportResponse) -> Unit): Transport.Cancel {
            asked.countDown()
            return Transport.Cancel { stopped.countDown() }
        }
    }

    @Test
    fun cancellingACallStopsTheRequest() {
        val silent = Silent()
        Exchange.transport = silent
        val call = client.newCall(Request.Builder().url("https://example.com/").build())
        val result = CompletableFuture.supplyAsync { runCatching { call.execute() } }
        assert(silent.asked.await(10, TimeUnit.SECONDS))
        call.cancel()
        assert(result.get(10, TimeUnit.SECONDS).exceptionOrNull() is IOException)
        assert(silent.stopped.await(10, TimeUnit.SECONDS))
    }

    @Test
    fun aCallThatRunsOutOfTimeStopsTheRequest() {
        val silent = Silent()
        Exchange.transport = silent
        val hurried = client.newBuilder().callTimeout(200, TimeUnit.MILLISECONDS).build()
        val failure = assertThrows(InterruptedIOException::class.java) {
            hurried.newCall(Request.Builder().url("https://example.com/").build()).execute()
        }
        assertEquals("TIMEOUT", failure.toBody().code)
        assert(silent.stopped.await(10, TimeUnit.SECONDS))
    }

    @Test
    fun theAppsAnswerIsDecoded() {
        // The request side needs the phone, but the waiting entry is made before it is reached.
        val phone = PhoneTransport()
        fun waitingFor(id: Long, json: String, body: ByteArray?): TransportResponse {
            var answered: TransportResponse? = null
            assertThrows(UnsatisfiedLinkError::class.java) {
                phone.send(TransportRequest("https://example.com/", "GET", emptyList(), null, 0)) { answered = it }
            }
            phone.answer(id, json.toByteArray(), body)
            return answered!!
        }
        val good = waitingFor(1, """{"code":200,"message":"OK","headers":[["A","1"],["odd"]]}""", byteArrayOf(9))
        assertEquals(200, good.code)
        assertEquals(listOf("A" to "1"), good.headers)
        assertArrayEquals(byteArrayOf(9), good.body)
        assertEquals("NETWORK", waitingFor(2, """{"error":{"code":"NETWORK","message":"off"}}""", null).failure!!.code)
        assertEquals("INTERNAL", waitingFor(3, "nonsense", null).failure!!.code)
        // An answer nobody waits for is dropped.
        phone.answer(99, "{}".toByteArray(), null)
    }
}
