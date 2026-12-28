package com.shinsaikou.engine

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Test

class BinaryXmlTest {
    private val long = "x".repeat(300) + " é 漫"

    private val manifest = Tag(
        "manifest",
        mapOf("package" to "com.example.reader", "versionCode" to 70000, "versionName" to "1.4.2"),
        listOf(
            Tag(
                "application",
                mapOf("label" to long, "debuggable" to false, "allowBackup" to true, "icon" to Reference(0x7f010000)),
                listOf(Tag("meta-data", mapOf("name" to "ratio", "value" to 1.5f))),
            ),
            Tag("uses-feature", mapOf("name" to "com.example.feature")),
        ),
    )

    private fun check(utf8: Boolean) {
        val root = BinaryXml.parse(binaryXml(manifest, utf8))
        assertEquals("manifest", root.name)
        assertEquals("com.example.reader", root.attributes["package"])
        assertEquals(70000, root.attributes["versionCode"])
        assertEquals("1.4.2", root.attributes["versionName"])
        assertEquals(listOf("application", "uses-feature"), root.children.map { it.name })
        val application = root.all("application").single()
        assertEquals(long, application.attributes["label"])
        assertEquals(false, application.attributes["debuggable"])
        assertEquals(true, application.attributes["allowBackup"])
        assertNull(application.attributes["icon"])
        assertEquals(1.5f, application.all("meta-data").single().attributes["value"])
    }

    @Test
    fun readsBothStringEncodings() {
        check(utf8 = true)
        check(utf8 = false)
    }

    @Test
    fun aCutOrEmptyFileIsRefused() {
        val bytes = binaryXml(manifest)
        assertThrows(IllegalArgumentException::class.java) { BinaryXml.parse(bytes.copyOf(bytes.size - 6)) }
        assertThrows(IllegalArgumentException::class.java) { BinaryXml.parse(byteArrayOf(3, 0, 8, 0, 8, 0, 0, 0)) }
    }
}
