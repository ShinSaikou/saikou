package com.shinsaikou.engine

import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.jsonObject
import java.io.File
import java.util.concurrent.CompletableFuture
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.TimeUnit

/** Answers every request from [pages], by address, and refuses the rest. */
internal class CannedTransport : Transport {
    val pages = HashMap<String, (TransportRequest) -> TransportResponse>()
    val requests = CopyOnWriteArrayList<TransportRequest>()

    override fun send(request: TransportRequest, done: (TransportResponse) -> Unit): Transport.Cancel {
        requests += request
        val page = pages[request.url]
        done(page?.invoke(request) ?: TransportResponse(0, "", emptyList(), ByteArray(0), TransportFailure("NETWORK", "There is no network in a test")))
        return Transport.Cancel { }
    }
}

/** The engine on a desktop, called the way the app calls it. */
internal class DesktopEngine(val folder: File, transport: Transport = CannedTransport()) {
    val events = CopyOnWriteArrayList<JsonObject>()
    val engine = Engine(
        EngineConfig(File(folder, "data").path, File(folder, "cache").path, File(folder, "tmp").path, "1.0"),
        transport, DesktopGraphics, DesktopScripts,
    ) { events += EngineJson.parseToJsonElement(it.decodeToString()).jsonObject }

    fun raw(method: String, params: JsonElement = JsonObject(emptyMap()), seconds: Long = 60): JsonObject {
        val answer = CompletableFuture<ByteArray>()
        val call = JsonObject(mapOf("id" to JsonPrimitive("1"), "method" to JsonPrimitive(method), "params" to params))
        engine.rpc.call(call.toString().encodeToByteArray(), answer::complete)
        return EngineJson.parseToJsonElement(answer.get(seconds, TimeUnit.SECONDS).decodeToString()).jsonObject
    }

    /** The result, or an error with everything the engine said. */
    inline fun <reified T> call(method: String, params: JsonElement = JsonObject(emptyMap()), seconds: Long = 60): T {
        val reply = raw(method, params, seconds)
        return EngineJson.decodeFromJsonElement(reply["result"] ?: error("$method: ${reply["error"]}"))
    }
}
