package com.shinsaikou.engine

import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import java.io.File
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.TimeUnit

class CancelInstallTest {
    @TempDir
    lateinit var folder: File

    @AfterEach
    fun settle() = drainWrites()

    private val catalog = "https://example.org/list/index.pb"

    /** Answers the catalog, and never answers for a package file. */
    private class Held(private val canned: CannedTransport) : Transport {
        val waiting = CopyOnWriteArrayList<String>()

        override fun send(request: TransportRequest, done: (TransportResponse) -> Unit): Transport.Cancel {
            if (!request.url.endsWith(".apk")) return canned.send(request, done)
            waiting += request.url
            return Transport.Cancel { }
        }
    }

    private fun index(vararg packages: String) = """{"name":"Test","badgeLabel":"T","signingKey":"key",
        "contact":{"website":"https://example.org"},"extensionList":{"extensions":[${
        packages.joinToString {
            """{"name":"Test","packageName":"$it","resources":{"apkUrl":"$it.apk","iconUrl":"i.png"},
            "extensionLib":"1.4","versionCode":1,"versionName":"1.4.1"}"""
        }
    }]}}"""

    private fun DesktopEngine.ends(pkg: String): List<String> = events
        .filter { it["event"]?.jsonPrimitive?.content == "ext.progress" }
        .map { it.getValue("data").jsonObject }
        .filter { it.getValue("pkgName").jsonPrimitive.content == pkg }
        .filter { it.getValue("phase").jsonPrimitive.content in setOf("DONE", "FAILED") }
        .map { it["error"]?.jsonObject?.get("code")?.jsonPrimitive?.content ?: "DONE" }

    private fun named(name: String) = JsonObject(mapOf("pkgName" to JsonPrimitive(name)))

    private fun await(what: String, done: () -> Boolean) {
        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(30)
        while (!done()) {
            check(System.nanoTime() < deadline) { "Never happened: $what" }
            Thread.sleep(10)
        }
    }

    @Test
    fun cancellingEndsARunningOrWaitingInstallAsCancelled() {
        val canned = CannedTransport()
        canned.pages[catalog] = { TransportResponse(200, "OK", emptyList(), index("org.test.one", "org.test.two").toByteArray()) }
        val transport = Held(canned)
        val engine = DesktopEngine(folder, transport)

        // Nothing runs for this package: the call just returns.
        engine.call<JsonObject>("ext.cancelInstall", named("org.test.one"), seconds = 10)

        engine.call<JsonObject>("repo.add", JsonObject(mapOf("url" to JsonPrimitive(catalog))))
        engine.call<JsonObject>("ext.install", named("org.test.one"))
        await("the first download started") { transport.waiting.size == 1 }
        engine.call<JsonObject>("ext.install", named("org.test.two"))

        // The second one is still waiting for its turn.
        engine.call<JsonObject>("ext.cancelInstall", named("org.test.two"), seconds = 30)
        await("the waiting install ended") { engine.ends("org.test.two").isNotEmpty() }
        assertEquals(listOf("CANCELLED"), engine.ends("org.test.two"))
        assertEquals(emptyList<String>(), engine.ends("org.test.one"))

        engine.call<JsonObject>("ext.cancelInstall", named("org.test.one"), seconds = 30)
        // The call returns only once the job is over, so its last event is already there.
        assertEquals(listOf("CANCELLED"), engine.ends("org.test.one"))
        assertEquals(1, transport.waiting.size)
    }
}
