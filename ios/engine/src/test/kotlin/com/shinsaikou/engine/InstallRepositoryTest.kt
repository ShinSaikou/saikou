package com.shinsaikou.engine

import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.BeforeEach
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import org.junit.jupiter.params.ParameterizedTest
import org.junit.jupiter.params.provider.ValueSource
import java.io.File
import java.util.concurrent.TimeUnit

class InstallRepositoryTest {
    @TempDir
    lateinit var folder: File

    private val canned = CannedTransport()
    private lateinit var engine: DesktopEngine

    private fun catalog(name: String) = "https://example.org/$name/index.pb"

    private fun apk(name: String, pkg: String) = "https://example.org/$name/$pkg.apk"

    private fun index(name: String, vararg packages: String) = """{"name":"$name","badgeLabel":"T","signingKey":"key-$name",
        "contact":{"website":"https://example.org"},"extensionList":{"extensions":[${
        packages.joinToString {
            """{"name":"Test","packageName":"$it","resources":{"apkUrl":"${apk(name, it)}","iconUrl":"i.png"},
            "extensionLib":"1.4","versionCode":1,"versionName":"1.4.1"}"""
        }
    }]}}"""

    /** Both offer `org.test.both`. Only alpha offers `org.test.alpha`. */
    @BeforeEach
    fun addRepositories() {
        val packages = mapOf("alpha" to arrayOf("org.test.both", "org.test.alpha"), "beta" to arrayOf("org.test.both"))
        packages.forEach { (name, offered) ->
            canned.pages[catalog(name)] = { TransportResponse(200, "OK", emptyList(), index(name, *offered).toByteArray()) }
        }
        engine = DesktopEngine(folder, canned)
        packages.keys.forEach { engine.call<JsonObject>("repo.add", JsonObject(mapOf("url" to JsonPrimitive(catalog(it))))) }
    }

    @AfterEach
    fun settle() = drainWrites()

    private fun params(pkg: String, repository: String) =
        JsonObject(mapOf("pkgName" to JsonPrimitive(pkg), "repoIndexUrl" to JsonPrimitive(catalog(repository))))

    private fun packageRequests() = canned.requests.map { it.url }.filter { it.endsWith(".apk") }

    /** Nothing answers for a package file, so the install fails once it has asked for it. */
    private fun awaitEnd() {
        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(30)
        while (engine.events.none { it["data"]?.jsonObject?.get("phase")?.jsonPrimitive?.content in setOf("DONE", "FAILED") }) {
            check(System.nanoTime() < deadline) { "The install never ended" }
            Thread.sleep(10)
        }
    }

    @ParameterizedTest
    @ValueSource(strings = ["alpha", "beta"])
    fun installsThePackageOfTheNamedRepository(repository: String) {
        engine.call<JsonObject>("ext.install", params("org.test.both", repository))
        awaitEnd()
        assertEquals(setOf(apk(repository, "org.test.both")), packageRequests().toSet())
    }

    @Test
    fun aNamedRepositoryWithoutThePackageIsNotFoundThoughAnotherOffersIt() {
        val reply = engine.raw("ext.install", params("org.test.alpha", "beta"))
        assertEquals("NOT_FOUND", reply["error"]?.jsonObject?.get("code")?.jsonPrimitive?.content, "$reply")
        assertEquals(emptyList<String>(), packageRequests())
    }
}
