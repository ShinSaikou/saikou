package com.shinsaikou.engine

import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.jupiter.api.Assertions.assertEquals

import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable
import org.junit.jupiter.api.io.TempDir
import org.junit.jupiter.params.ParameterizedTest
import org.junit.jupiter.params.provider.ValueSource
import java.io.File
import java.util.concurrent.Callable
import java.util.concurrent.Executors

/**
 * Loads a folder of real extensions, `jar/<package>.jar` and `apk/<package>.apk`, the way the app
 * does, and asks each source for what it can tell without a network. The files aren't ours to
 * publish, so this runs only where someone has downloaded them.
 */
@EnabledIfEnvironmentVariable(named = "ENGINE_CORPUS", matches = ".+")
class CorpusTest {
    @TempDir
    lateinit var folder: File

    @ParameterizedTest
    @ValueSource(strings = ["jar", "apk"])
    fun everyExtensionLoads(kind: String) {
        val files = File(System.getenv("ENGINE_CORPUS"), kind).listFiles { it -> it.extension == kind }!!.sorted()
        val extensions = File(folder, "data/files/exts").apply { mkdirs() }
        files.forEach { it.copyTo(File(extensions, "${it.nameWithoutExtension}.ext")) }
        // Everyone who signed one of them is trusted, as a catalog's key would be.
        val signers = files.mapNotNull { ExtensionFile.read(it)?.signers?.lastOrNull() }.toSet()
        println("$kind: ${files.size} files, ${signers.size} signers")
        val stores = StoreFile(File(folder, "data/repos.json"))
        signers.forEachIndexed { index, signer ->
            stores.put(
                tachiyomi.domain.extension.model.ExtensionStore(
                    "https://example.com/$index/index.pb", "Test $index", "T",
                    eu.kanade.tachiyomi.util.lang.Hash.sha256(signer.hexToByteArray()),
                    tachiyomi.domain.extension.model.ExtensionStore.Contact("https://example.com", null), false, null,
                ),
            )
        }
        while (!File(folder, "data/repos.json").isFile) Thread.sleep(20)

        val began = System.currentTimeMillis()
        val desktop = DesktopEngine(folder)
        val installed = desktop.call<List<JsonObject>>("ext.listInstalled", seconds = 1200)
        val sources = desktop.call<List<JsonObject>>("source.list")
        println("$kind: ${installed.size} listed, ${sources.size} sources, ${System.currentTimeMillis() - began} ms")
        val broken = installed.filter { it.getValue("sources").toString() == "[]" }
        broken.forEach { println("  not loaded: ${it.text("pkgName")} ${it["problem"]}") }
        println("  without an icon: ${installed.count { "iconPath" !in it }}")

        val workers = Executors.newFixedThreadPool(8)
        val errors = sources.map { source ->
            workers.submit(
                Callable {
                    val id = JsonObject(mapOf("sourceId" to source.getValue("id")))
                    val calls = listOf("source.filters") + listOfNotNull("source.preferences".takeIf { source.text("isConfigurable") == "true" })
                    calls.mapNotNull { method ->
                        desktop.raw(method, id)["error"]?.let { "$method ${source.text("pkgName")}: ${it.brief()}" }
                    }
                },
            )
        }.flatMap { it.get() }
        workers.shutdown()
        errors.distinct().forEach { println("  $it") }
        println("$kind: ${errors.size} calls failed")
        assertEquals(files.size, installed.size)
        assertEquals(0, broken.size)
    }

    private fun JsonObject.text(name: String) = getValue(name).jsonPrimitive.content

    private fun JsonElement.brief(): String = jsonObject.let { error ->
        "${error.text("code")} ${error.text("message").take(200)}\n" +
            (error["stack"] as? JsonPrimitive)?.content?.lines()?.take(6)?.joinToString("\n") { "      $it" }
    }
}
