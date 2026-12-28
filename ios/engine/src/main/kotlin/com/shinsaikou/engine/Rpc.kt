package com.shinsaikou.engine

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.encodeToJsonElement
import java.util.concurrent.ConcurrentHashMap

/** Reads the app's calls, runs each in a coroutine of its own, and answers every one exactly once. */
internal class Rpc(private val scope: CoroutineScope) {
    private val methods = HashMap<String, suspend (JsonObject) -> JsonElement>()
    private val running = ConcurrentHashMap<String, Job>()

    inline fun <reified P, reified R> on(name: String, crossinline body: suspend (P) -> R) {
        methods[name] = { params ->
            val read = try {
                EngineJson.decodeFromJsonElement<P>(params)
            } catch (e: IllegalArgumentException) {
                throw CallFailure("INVALID_PARAMS", "$name can't be called with these values: ${e.message}")
            }
            EngineJson.encodeToJsonElement(body(read))
        }
    }

    fun call(request: ByteArray, reply: (ByteArray) -> Unit) {
        fun answer(body: Reply) = reply(EngineJson.encodeToString(body).encodeToByteArray())
        val call = try {
            EngineJson.decodeFromString<Call>(request.decodeToString())
        } catch (e: IllegalArgumentException) {
            return answer(Reply("", error = ErrorBody("INVALID_PARAMS", "The call could not be read: ${e.message}")))
        }
        val method = methods[call.method]
            ?: return answer(Reply(call.id, error = ErrorBody("METHOD_NOT_FOUND", "There is no ${call.method}")))
        val job = scope.launch(start = CoroutineStart.LAZY) {
            val body = try {
                Reply(call.id, result = method(call.params))
            } catch (e: CancellationException) {
                Reply(call.id, error = ErrorBody("CANCELLED", "Cancelled"))
            } catch (e: Throwable) {
                val sourceId = (call.params["sourceId"] as? JsonPrimitive)?.content
                Reply(call.id, error = e.toBody(sourceId))
            }
            running.remove(call.id)
            answer(body)
        }
        running[call.id] = job
        // A job cancelled before its first step never runs its body, so nothing would answer.
        job.invokeOnCompletion { cause ->
            if (running.remove(call.id) != null) answer(Reply(call.id, error = ErrorBody("CANCELLED", cause?.message ?: "Cancelled")))
        }
        job.start()
    }

    fun cancel(id: String) {
        running[id]?.cancel()
    }
}
