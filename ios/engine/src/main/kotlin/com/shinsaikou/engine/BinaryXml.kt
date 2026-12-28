package com.shinsaikou.engine

import java.nio.ByteBuffer
import java.nio.ByteOrder

/** An element of a manifest, whichever way it was written. Attribute names have no prefix. */
internal class ManifestElement(val name: String, val attributes: Map<String, Any?>) {
    val children = mutableListOf<ManifestElement>()

    fun all(name: String): List<ManifestElement> = children.filter { it.name == name }
}

/**
 * Reads the packed form an APK keeps its manifest in: a pool of strings, then a chunk for each tag.
 * Values come out as Android gives them, a string, a whole number, a fraction or a boolean; a
 * reference into the resources is null, because extensions ship none worth reading.
 */
internal object BinaryXml {
    private const val STRING_POOL = 0x0001
    private const val START_ELEMENT = 0x0102
    private const val END_ELEMENT = 0x0103
    private const val UTF8 = 0x100

    fun parse(bytes: ByteArray): ManifestElement {
        val data = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
        var strings = emptyList<String>()
        var root: ManifestElement? = null
        val open = ArrayDeque<ManifestElement>()
        var at = data.getShort(2).toInt()
        while (at + 8 <= bytes.size) {
            val type = data.getShort(at).toInt() and 0xffff
            val header = data.getShort(at + 2).toInt() and 0xffff
            val size = data.getInt(at + 4)
            require(size >= 8 && at + size <= bytes.size) { "A broken manifest" }
            when (type) {
                STRING_POOL -> strings = strings(data, at)
                START_ELEMENT -> {
                    val element = element(data, at + header, strings)
                    open.lastOrNull()?.children?.add(element)
                    if (root == null) root = element
                    open.addLast(element)
                }
                END_ELEMENT -> open.removeLast()
            }
            at += size
        }
        return requireNotNull(root) { "An empty manifest" }
    }

    private fun element(data: ByteBuffer, at: Int, strings: List<String>): ManifestElement {
        val start = at + data.getShort(at + 8)
        val stride = data.getShort(at + 10).toInt()
        val count = data.getShort(at + 12).toInt()
        val attributes = (0 until count).associate { index ->
            val attribute = start + index * stride
            val value = data.getInt(attribute + 16)
            strings[data.getInt(attribute + 4)] to when (data.get(attribute + 15).toInt()) {
                0x03 -> strings[value]
                0x04 -> Float.fromBits(value)
                0x10, 0x11 -> value
                0x12 -> value != 0
                else -> null
            }
        }
        return ManifestElement(strings[data.getInt(at + 4)], attributes)
    }

    private fun strings(data: ByteBuffer, at: Int): List<String> {
        val count = data.getInt(at + 8)
        val utf8 = data.getInt(at + 16) and UTF8 != 0
        val start = at + data.getInt(at + 20)
        val header = data.getShort(at + 2).toInt()
        return List(count) { index ->
            var p = start + data.getInt(at + header + index * 4)
            if (utf8) {
                // Its length in characters, then in bytes; a length past 127 takes two bytes.
                p += if (data.get(p) < 0) 2 else 1
                val first = data.get(p).toInt() and 0xff
                val length = if (first and 0x80 != 0) (first and 0x7f shl 8) or (data.get(p + 1).toInt() and 0xff) else first
                p += if (first and 0x80 != 0) 2 else 1
                String(data.array(), p, length, Charsets.UTF_8)
            } else {
                val first = data.getShort(p).toInt() and 0xffff
                val long = first and 0x8000 != 0
                val length = if (long) (first and 0x7fff shl 16) or (data.getShort(p + 2).toInt() and 0xffff) else first
                p += if (long) 4 else 2
                String(data.array(), p, length * 2, Charsets.UTF_16LE)
            }
        }
    }
}
