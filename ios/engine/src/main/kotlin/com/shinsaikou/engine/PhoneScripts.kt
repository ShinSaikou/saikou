package com.shinsaikou.engine

import app.cash.quickjs.QuickJsException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/** Runs scripts in JavaScriptCore, through [Bridge]. */
internal object PhoneScripts : Platform.Scripts {
    override fun open(): Platform.Script = object : Platform.Script {
        private val handle = Bridge.scriptOpen()

        override fun evaluate(script: String, fileName: String): Any? =
            scriptResult(Bridge.scriptEvaluate(handle, script, fileName))

        override fun close() = Bridge.scriptClose(handle)
    }
}

/** What a script gave back: `=` and JSON, or `!` and an error. */
internal fun scriptResult(answer: String): Any? {
    if (answer.startsWith("!")) throw QuickJsException(answer.drop(1))
    return Json.parseToJsonElement(answer.drop(1)).toJava()
}

private fun JsonElement.toJava(): Any? = when (this) {
    is JsonNull -> null
    is JsonArray -> Array(size) { this[it].toJava() }
    // The engine extensions know gives nothing back for an object either.
    is JsonObject -> null
    is JsonPrimitive -> when {
        isString -> content
        content == "true" || content == "false" -> content.toBoolean()
        else -> content.toIntOrNull() ?: content.toDouble()
    }
}
