package com.shinsaikou.engine

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import java.io.File
import java.net.URLClassLoader

class ConvertDexTest {
    @TempDir
    lateinit var folder: File

    private fun <T> converted(body: (ClassLoader) -> T): T {
        val jar = File(folder, "code.jar")
        convertDex(droppedConstructorDex(), jar)
        return URLClassLoader(arrayOf(jar.toURI().toURL()), ClassLoader.getPlatformClassLoader()).use(body)
    }

    private fun ClassLoader.make(method: String): Any = loadClass("p.Factory").getMethod(method).invoke(null)!!

    private fun Any.read(name: String): Any? =
        javaClass.classLoader.loadClass("p.Base").getDeclaredField(name).apply { isAccessible = true }.get(this)

    @Test
    fun aClassWhoseConstructorWasDroppedIsStillTheOneBuilt() = converted { loader ->
        listOf("child" to "p.Child", "grandChild" to "p.GrandChild", "base" to "p.Base").forEach { (method, name) ->
            val built = loader.make(method)
            assertEquals(name, built.javaClass.name)
            // The parent's constructor ran with the arguments it was given.
            assertEquals(42L, built.read("count"), method)
            assertEquals("kept", built.read("label"), method)
        }
    }

    @Test
    fun theSameHoldsUnderAClassOfTheHost() = converted { loader ->
        val built = loader.make("items")
        assertEquals("p.Items", built.javaClass.name)
        assertEquals(0, (built as ArrayList<*>).size)
    }

    @Test
    fun aClassThatHasItsConstructorGetsNoOther() = converted { loader ->
        assertEquals(1, loader.loadClass("p.Base").declaredConstructors.size)
        assertEquals(1, loader.loadClass("p.Child").declaredConstructors.size)
        assertEquals(0, loader.loadClass("p.Factory").declaredConstructors.size)
    }

    @Test
    fun whatIsNoDexIsRefused() {
        assertThrows(Exception::class.java) { convertDex(ByteArray(200) { 7 }, File(folder, "no.jar")) }
    }
}
