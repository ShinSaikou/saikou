package com.shinsaikou.engine

import android.content.SharedPreferences.OnSharedPreferenceChangeListener
import android.os.Handler
import android.os.Looper
import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import java.io.File
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

class StoredPreferencesTest {
    @TempDir
    lateinit var folder: File

    /** Nothing may still be writing when the folder is deleted. */
    @AfterEach
    fun settle() = drainWrites()

    private fun open(name: String = "source_1") = StoredPreferences(File(folder, "$name.json"))

    @Test
    fun everyTypeSurvivesARestart() {
        open().edit()
            .putBoolean("yes", true)
            .putInt("int", Int.MIN_VALUE)
            .putLong("long", Long.MAX_VALUE)
            .putFloat("float", 0.1f)
            .putFloat("nan", Float.NaN)
            .putString("text", "line\n\"quoted\" é")
            .putString("looksTrue", "true")
            .putString("looksNumber", "12")
            .putString("empty", "")
            .putStringSet("set", setOf("b", "a"))
            .putStringSet("none", emptySet())
            .commit()
        val again = open()
        assertEquals(
            mapOf(
                "yes" to true,
                "int" to Int.MIN_VALUE,
                "long" to Long.MAX_VALUE,
                "float" to 0.1f,
                "nan" to Float.NaN,
                "text" to "line\n\"quoted\" é",
                "looksTrue" to "true",
                "looksNumber" to "12",
                "empty" to "",
                "set" to setOf("a", "b"),
                "none" to emptySet<String>(),
            ),
            again.all,
        )
    }

    @Test
    fun textBroughtOverIsReadAsTheTypeAskedFor() {
        val prefs = open()
        prefs.edit().putString("n", "12").putString("b", "true").putString("word", "many").commit()
        assertEquals(12, prefs.getInt("n", 0))
        assertEquals(12L, prefs.getLong("n", 0))
        assertEquals(12f, prefs.getFloat("n", 0f))
        assertEquals(true, prefs.getBoolean("b", false))
        assertEquals(5, prefs.getInt("word", 5))
        assertEquals(true, prefs.getBoolean("word", true))
        assertEquals(setOf("d"), prefs.getStringSet("word", setOf("d")))
    }

    @Test
    fun defaultsForMissingAndForASetReadAsText() {
        val prefs = open()
        assertEquals("d", prefs.getString("no", "d"))
        assertNull(prefs.getStringSet("no", null))
        assertEquals(false, prefs.contains("no"))
        prefs.edit().putStringSet("set", setOf("a")).commit()
        assertEquals("d", prefs.getString("set", "d"))
        assertEquals(3, prefs.getInt("set", 3))
    }

    @Test
    fun aSetHandedOutOrInIsACopy() {
        val prefs = open()
        val mine = mutableSetOf("a")
        prefs.edit().putStringSet("set", mine).commit()
        mine += "b"
        (prefs.getStringSet("set", null) as MutableSet<String>) += "c"
        assertEquals(setOf("a"), prefs.getStringSet("set", null))
    }

    @Test
    fun nothingChangesBeforeApply() {
        val prefs = open()
        val editor = prefs.edit().putInt("a", 1)
        assertEquals(false, prefs.contains("a"))
        editor.commit()
        assertEquals(1, prefs.getInt("a", 0))
    }

    @Test
    fun removeNullAndClear() {
        val prefs = open()
        prefs.edit().putInt("a", 1).putString("b", "2").putInt("c", 3).commit()
        prefs.edit().remove("a").putString("b", null).commit()
        assertEquals(mapOf("c" to 3), open().all)
        // Clear runs first, whatever the order it was asked in.
        prefs.edit().putInt("d", 4).clear().commit()
        assertEquals(mapOf("d" to 4), open().all)
        prefs.edit().clear().commit()
        assertEquals(emptyMap<String, Any>(), open().all)
    }

    /** Waits for what was already posted to the main thread. */
    private fun drainMain() {
        val done = CountDownLatch(1)
        Handler(Looper.getMainLooper()).post { done.countDown() }
        assert(done.await(10, TimeUnit.SECONDS))
    }

    @Test
    fun listenersHearTheKeysThatChangedOnTheMainThread() {
        val prefs = open()
        prefs.edit().putInt("same", 1).commit()
        val heard = CopyOnWriteArrayList<Pair<String?, Boolean>>()
        val listener = OnSharedPreferenceChangeListener { _, key -> heard += key to Looper.getMainLooper().isCurrentThread }
        prefs.registerOnSharedPreferenceChangeListener(listener)
        prefs.edit().putInt("same", 1).putInt("new", 2).remove("never").apply()
        drainMain()
        assertEquals(listOf<Pair<String?, Boolean>>("new" to true), heard.toList())
        heard.clear()
        prefs.edit().remove("same").apply()
        drainMain()
        assertEquals(listOf<String?>("same"), heard.map { it.first })
        heard.clear()
        prefs.unregisterOnSharedPreferenceChangeListener(listener)
        prefs.edit().putInt("new", 3).apply()
        drainMain()
        assertEquals(0, heard.size)
    }

    @Test
    fun twoSourcesDoNotShareValues() {
        val app = PhoneApplication(File(folder, "home"), File(folder, "cache"), Packages("1", StoredFile(File(folder, "i")), folder, folder))
        val one = app.getSharedPreferences("source_1", 0)
        val two = app.getSharedPreferences("source_2", 0)
        one.edit().putString("k", "one").commit()
        two.edit().putString("k", "two").commit()
        assertEquals("one", app.getSharedPreferences("source_1", 0).getString("k", null))
        assertEquals("two", two.getString("k", null))
        app.deleteSharedPreferences("source_1")
        assertNull(app.getSharedPreferences("source_1", 0).getString("k", null))
        assertEquals("two", two.getString("k", null))
    }

    @Test
    fun whatToJsonWritesRestoresIntoAnotherFileWithItsTypes() {
        val from = open()
        from.edit()
            .putBoolean("yes", true)
            .putInt("int", Int.MIN_VALUE)
            .putLong("long", Long.MAX_VALUE)
            .putFloat("float", 0.1f)
            .putString("looksNumber", "12")
            .putStringSet("set", setOf("b", "a"))
            .putStringSet("none", emptySet())
            .commit()
        val into = open("source_2")
        into.restore(from.toJson())
        assertEquals(from.all, into.all)
        drainWrites()
        assertEquals(from.all, open("source_2").all)
    }

    @Test
    fun restoreLaysItsValuesOverTheOnesHereAndKeepsTheRest() {
        val from = open()
        from.edit().putInt("both", 2).putString("new", "n").commit()
        val into = open("source_2")
        into.edit().putString("both", "old").putBoolean("mine", true).commit()
        into.restore(from.toJson())
        assertEquals(mapOf("both" to 2, "new" to "n", "mine" to true), into.all)
    }

    @Test
    fun restoreTellsListenersOfTheKeysItWrote() {
        val from = open()
        from.edit().putInt("a", 1).putInt("b", 2).commit()
        val into = open("source_2")
        into.edit().putInt("mine", 3).commit()
        val heard = CopyOnWriteArrayList<String?>()
        val listener = OnSharedPreferenceChangeListener { _, key -> heard += key }
        into.registerOnSharedPreferenceChangeListener(listener)
        into.restore(from.toJson())
        drainMain()
        assertEquals(listOf<String?>("a", "b"), heard.sortedBy { it })
    }

    @Test
    fun aDamagedFileOrEntryIsPassedOver() {
        File(folder, "source_1.json").writeText("{\"a\":")
        assertEquals(emptyMap<String, Any>(), open().all)
        File(folder, "source_1.json").writeText("""{"good":"x","bad":{"int":"many"},"odd":{"byte":1},"nothing":null}""")
        assertEquals(mapOf("good" to "x"), open().all)
    }
}
