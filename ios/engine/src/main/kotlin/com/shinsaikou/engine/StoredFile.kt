package com.shinsaikou.engine

import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.util.concurrent.Executors
import java.util.concurrent.Future

/**
 * A small text file that is replaced whole. A write happens a moment later on one thread for all of
 * them, so a burst of changes costs one write, and goes through a second file, so a phone that dies
 * in the middle keeps the old text.
 */
internal class StoredFile(private val file: File) {
    private var pending: (() -> String)? = null
    private var writing: Future<*>? = null
    private var failed = false

    fun read(): String? = try {
        file.takeIf { it.isFile }?.readText()
    } catch (_: IOException) {
        null
    }

    fun write(text: () -> String) {
        synchronized(this) {
            val first = pending == null
            pending = text
            if (first) writing = WRITER.submit(::writePending)
        }
    }

    /** Waits for what was written so far. False when it is not on disk, for example because that is full. */
    fun flush(): Boolean {
        val running = synchronized(this) { writing }
        running?.get()
        return synchronized(this) { !failed }
    }

    private fun writePending() {
        val text = synchronized(this) { pending.also { pending = null } } ?: return
        var written = false
        try {
            file.parentFile?.mkdirs()
            val part = File(file.path + ".part")
            part.writeText(text())
            Files.move(part.toPath(), file.toPath(), StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE)
            written = true
        } catch (e: IOException) {
            android.util.Log.e("StoredFile", "${file.name} could not be written", e)
        } finally {
            synchronized(this) { failed = !written }
        }
    }

    private companion object {
        val WRITER = Executors.newSingleThreadExecutor { Thread(it, "engine-files").apply { isDaemon = true } }
    }
}
