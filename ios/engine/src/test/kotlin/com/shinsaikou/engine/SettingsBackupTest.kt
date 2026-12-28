package com.shinsaikou.engine

import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import java.io.File

/** The two calls a backup makes. */
class SettingsBackupTest {
    @TempDir
    lateinit var folder: File

    /** Nothing may still be writing when the folder is deleted. */
    @AfterEach
    fun settle() = drainWrites()

    private fun parse(text: String) = EngineJson.parseToJsonElement(text).jsonObject

    private fun stored(id: String) = StoredPreferences(File(folder, "data/settings/source_$id.json"))

    private fun DesktopEngine.write(settings: String): Int =
        call<JsonObject>("settings.write", parse("""{"settings":$settings}""")).getValue("imported").jsonPrimitive.int

    @Test
    fun settingsOfASourceThatIsNotInstalledAreStored() {
        val engine = DesktopEngine(folder)
        val imported = engine.write("""{"123":{"text":"x","int":{"int":5},"set":["a"],"on":true},"456":{"on":false}}""")
        assertEquals(2, imported)
        assertEquals(mapOf("text" to "x", "int" to 5, "set" to setOf("a"), "on" to true), stored("123").all)
        assertEquals(mapOf("on" to false), stored("456").all)
    }

    @Test
    fun anIdThatIsNoNumberIsLeftOutAndNotCounted() {
        val engine = DesktopEngine(folder)
        assertEquals(1, engine.write("""{"abc":{"on":true},"7":{"on":true}}"""))
        assertEquals(listOf("source_7.json"), File(folder, "data/settings").list()!!.filter { it.startsWith("source_") })
    }

    @Test
    fun readListsInstalledSourcesOnly() {
        val engine = DesktopEngine(folder)
        engine.write("""{"123":{"on":true}}""")
        assertEquals(JsonObject(emptyMap()), engine.call<JsonObject>("settings.read"))
    }
}
