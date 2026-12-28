package com.shinsaikou.engine

import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

class StoredFileTest {
    @TempDir
    lateinit var folder: File

    /** Nothing may still be writing when the folder is deleted. */
    @AfterEach
    fun settle() = drainWrites()

    private val file get() = File(folder, "deep/er/text")

    @Test
    fun whatWasWrittenIsReadAgainAndFoldersAreMade() {
        val stored = StoredFile(file)
        assertNull(stored.read())
        stored.flush()
        stored.write { "one" }
        stored.flush()
        assertEquals("one", StoredFile(file).read())
        stored.write { "two" }
        stored.flush()
        assertEquals("two", stored.read())
        assertEquals(listOf("text"), file.parentFile.list()!!.toList())
    }

    @Test
    fun aBurstOfWritesEndsWithTheLastAndBuildsOnlyWhatItSaves() {
        val gate = CountDownLatch(1)
        val running = CountDownLatch(1)
        // Holds the one writing thread, so the writes below wait together.
        val other = StoredFile(File(folder, "other"))
        other.write {
            running.countDown()
            gate.await(10, TimeUnit.SECONDS)
            "other"
        }
        running.await(10, TimeUnit.SECONDS)
        val stored = StoredFile(file)
        val built = AtomicInteger()
        repeat(20) { n ->
            stored.write {
                built.incrementAndGet()
                "$n"
            }
        }
        gate.countDown()
        stored.flush()
        assertEquals("19", stored.read())
        assertEquals(1, built.get())
    }

    @Test
    fun aHalfWrittenFileLeavesTheOldText() {
        file.parentFile.mkdirs()
        file.writeText("old")
        File(file.path + ".part").writeText("ne")
        val stored = StoredFile(file)
        assertEquals("old", stored.read())
        stored.write { "new" }
        stored.flush()
        assertEquals("new", stored.read())
    }

    @Test
    fun aWriteThatCannotHappenDoesNotStopLaterOnes() {
        File(folder, "taken").writeText("a file where a folder should be")
        val broken = StoredFile(File(folder, "taken/text"))
        broken.write { "x" }
        broken.flush()
        assertNull(broken.read())
        val stored = StoredFile(file)
        stored.write { "fine" }
        stored.flush()
        assertEquals("fine", stored.read())
    }

    @Test
    fun aFolderInPlaceOfTheFileReadsAsMissing() {
        file.mkdirs()
        assertNull(StoredFile(file).read())
    }
}
