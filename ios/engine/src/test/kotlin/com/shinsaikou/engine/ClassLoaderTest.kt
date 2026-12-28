package com.shinsaikou.engine

import dalvik.system.PathClassLoader
import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertSame
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.BeforeEach
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import org.objectweb.asm.ClassWriter
import org.objectweb.asm.Opcodes
import java.io.File

class ClassLoaderTest {
    @TempDir
    lateinit var folder: File

    private var before: Platform.ClassPaths? = null

    @BeforeEach
    fun readJarsAsTheyAre() {
        before = runCatching { Platform.classPaths }.getOrNull()
        Platform.classPaths = Platform.ClassPaths { arrayOf(File(it)) }
    }

    @AfterEach
    fun restore() {
        before?.let { Platform.classPaths = it }
    }

    private fun emptyClass(name: String): ByteArray = ClassWriter(0).run {
        visit(Opcodes.V17, Opcodes.ACC_PUBLIC, name, null, "java/lang/Object", null)
        visitEnd()
        toByteArray()
    }

    private fun loader(vararg entries: Pair<String, ByteArray>) =
        PathClassLoader(zip(File(folder, "x.jar"), *entries).path, javaClass.classLoader)

    private val own = "com/example/reader/Own"
    private val hosts = "com/shinsaikou/engine/Empty"

    @Test
    fun classesComeFromTheJar() {
        val loader = loader("$own.class" to emptyClass(own))
        val loaded = loader.loadClass("com.example.reader.Own")
        assertSame(loader, loaded.classLoader)
        assertSame(loaded, loader.loadClass("com.example.reader.Own"))
    }

    @Test
    fun aClassTheHostHasIsTheHosts() {
        val loader = loader("$hosts.class" to emptyClass(hosts))
        assertSame(Empty::class.java, loader.loadClass("com.shinsaikou.engine.Empty"))
    }

    @Test
    fun aMissingClassThrows() {
        assertThrows(ClassNotFoundException::class.java) { loader().loadClass("com.example.reader.Gone") }
    }

    @Test
    fun resourcesComeFromTheJarUnlessTheHostHasThem() {
        val shared = "org/junit/jupiter/api/Test.class"
        val loader = loader("assets/a.txt" to "mine".toByteArray(), shared to "mine".toByteArray())
        assertEquals("mine", loader.getResourceAsStream("assets/a.txt")!!.use { it.readBytes().decodeToString() })
        assertEquals("mine", loader.getResource("assets/a.txt")!!.readText())
        assertEquals(1, loader.getResources("assets/a.txt").toList().size)
        assertNull(loader.getResource("assets/none"))
        assertNull(loader.getResourceAsStream("assets/none"))
        val read = loader.getResourceAsStream(shared)!!.use { it.readBytes().decodeToString() }
        assertEquals(false, read == "mine")
        assertEquals(2, loader.getResources(shared).toList().size)
    }
}
