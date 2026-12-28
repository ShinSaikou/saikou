package com.shinsaikou.engine

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.cancel
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Test
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit

class RpcTest {
    @Serializable
    private class Params(val number: Int, val sourceId: String? = null)

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val rpc = Rpc(scope)
    private val replies = LinkedBlockingQueue<JsonObject>()

    @AfterEach
    fun stop() {
        scope.cancel()
    }

    private fun send(text: String, to: Rpc = rpc) =
        to.call(text.encodeToByteArray()) { replies += EngineJson.parseToJsonElement(it.decodeToString()).jsonObject }

    private fun next(): JsonObject = replies.poll(10, TimeUnit.SECONDS) ?: error("No reply")

    private fun JsonObject.id() = getValue("id").jsonPrimitive.content

    private fun JsonObject.error(name: String) = getValue("error").jsonObject[name]?.jsonPrimitive?.content

    @Test
    fun aResultAnswersTheCallWithItsId() {
        rpc.on<Params, _>("double") { it.number * 2 }
        send("""{"id":"7","method":"double","params":{"number":21,"unknown":true}}""")
        val reply = next()
        assertEquals("7", reply.id())
        assertEquals(42, reply.getValue("result").jsonPrimitive.int)
        assertNull(reply["error"])
    }

    @Test
    fun anUnknownMethodIsRefused() {
        send("""{"id":"1","method":"nothing"}""")
        val reply = next()
        assertEquals("1", reply.id())
        assertEquals("METHOD_NOT_FOUND", reply.error("code"))
        assertNull(reply["result"])
    }

    @Test
    fun aCallThatCannotBeReadIsStillAnswered() {
        listOf("not json", """{"id":"1"}""", """{"id":"1","method":"x","params":[1]}""").forEach {
            send(it)
            assertEquals("INVALID_PARAMS", next().error("code"), it)
        }
    }

    @Test
    fun wrongParamsAreInvalidWithAndWithoutASource() {
        rpc.on<Params, _>("double") { it.number * 2 }
        send("""{"id":"1","method":"double","params":{}}""")
        val plain = next()
        assertEquals("1", plain.id())
        assertEquals("INVALID_PARAMS", plain.error("code"))
        assertNull(plain.error("sourceId"))

        send("""{"id":"2","method":"double","params":{"number":"many","sourceId":"99"}}""")
        val ofSource = next()
        assertEquals("INVALID_PARAMS", ofSource.error("code"))
        assertEquals("99", ofSource.error("sourceId"))
    }

    @Test
    fun whatAHandlerThrowsBecomesAnError() {
        rpc.on<Params, Int>("boom") { error("it broke") }
        send("""{"id":"1","method":"boom","params":{"number":1}}""")
        val plain = next()
        assertEquals("INTERNAL", plain.error("code"))
        assertEquals("it broke", plain.error("message"))

        send("""{"id":"2","method":"boom","params":{"number":1,"sourceId":"5"}}""")
        val ofSource = next()
        assertEquals("SOURCE_EXCEPTION", ofSource.error("code"))
        assertEquals("5", ofSource.error("sourceId"))
    }

    @Test
    fun cancellingARunningCallAnswersItOnce() {
        val started = CompletableDeferred<Unit>()
        rpc.on<Empty, Int>("wait") {
            started.complete(Unit)
            awaitCancellation()
        }
        rpc.on<Empty, _>("after") { 1 }
        send("""{"id":"1","method":"wait"}""")
        kotlinx.coroutines.runBlocking { started.await() }
        rpc.cancel("1")
        val reply = next()
        assertEquals("1", reply.id())
        assertEquals("CANCELLED", reply.error("code"))
        // A second answer to the first call would come ahead of this one.
        rpc.cancel("1")
        send("""{"id":"2","method":"after"}""")
        assertEquals("2", next().id())
    }

    @Test
    fun aCallCancelledBeforeItStartsIsAnsweredToo() {
        val one = Executors.newSingleThreadExecutor()
        val own = CoroutineScope(SupervisorJob() + one.asCoroutineDispatcher())
        try {
            val rpc = Rpc(own)
            var ran = false
            rpc.on<Empty, _>("run") {
                ran = true
                1
            }
            val busy = CountDownLatch(1)
            one.execute { busy.await() }
            send("""{"id":"1","method":"run"}""", rpc)
            rpc.cancel("1")
            busy.countDown()
            assertEquals("CANCELLED", next().error("code"))
            one.submit {}.get(10, TimeUnit.SECONDS)
            assertEquals(false, ran)
            assertNull(replies.poll())
        } finally {
            own.cancel()
            one.shutdown()
        }
    }

    @Test
    fun cancellingACallThatIsNotRunningDoesNothing() {
        rpc.cancel("nobody")
        assertNull(replies.poll())
    }
}
