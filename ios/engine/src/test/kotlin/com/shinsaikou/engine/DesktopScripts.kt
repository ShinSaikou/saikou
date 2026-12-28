package com.shinsaikou.engine

import org.mozilla.javascript.Context
import org.mozilla.javascript.NativeJSON
import org.mozilla.javascript.RhinoException
import org.mozilla.javascript.Undefined

/** Runs scripts in Rhino, and answers in the form the phone does. */
internal object DesktopScripts : Platform.Scripts {
    override fun open(): Platform.Script = object : Platform.Script {
        private val scope = with { it.initStandardObjects() }

        private fun <T> with(body: (Context) -> T): T = Context.enter().use { context ->
            context.languageVersion = Context.VERSION_ES6
            context.isInterpretedMode = true
            body(context)
        }

        override fun evaluate(script: String, fileName: String): Any? = scriptResult(
            with { context ->
                try {
                    val result = context.evaluateString(scope, script, fileName, 1, null)
                    val json = if (Undefined.isUndefined(result)) "null" else NativeJSON.stringify(context, scope, result, null, null)
                    "=" + if (Undefined.isUndefined(json)) "null" else json.toString()
                } catch (e: RhinoException) {
                    "!" + e.message
                }
            },
        )

        override fun close() = Unit
    }
}
