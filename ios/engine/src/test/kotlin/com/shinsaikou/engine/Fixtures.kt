package com.shinsaikou.engine

import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

internal fun zip(file: File, vararg entries: Pair<String, ByteArray>): File {
    ZipOutputStream(file.outputStream()).use { out ->
        entries.forEach { (name, bytes) ->
            out.putNextEntry(ZipEntry(name))
            out.write(bytes)
        }
    }
    return file
}

private fun le(size: Int, body: ByteBuffer.() -> Unit): ByteArray =
    ByteBuffer.allocate(size).order(ByteOrder.LITTLE_ENDIAN).apply(body).array()

/** An element of a packed manifest. Values are a String, Int, Boolean, Float or [Reference]. */
internal class Tag(val name: String, val attributes: Map<String, Any> = emptyMap(), val children: List<Tag> = emptyList())

internal class Reference(val id: Int)

/** Writes [root] the way an APK keeps its manifest. */
internal fun binaryXml(root: Tag, utf8: Boolean = true): ByteArray {
    val strings = ArrayList<String>()
    fun string(text: String) = strings.indexOf(text).takeIf { it >= 0 } ?: strings.size.also { strings += text }
    val body = ByteArrayOutputStream()
    fun element(tag: Tag) {
        val size = 36 + 20 * tag.attributes.size
        body.write(
            le(size) {
                putShort(0x0102).putShort(16).putInt(size).putInt(1).putInt(-1)
                putInt(-1).putInt(string(tag.name)).putShort(20).putShort(20).putShort(tag.attributes.size.toShort())
                putShort(0).putShort(0).putShort(0)
                tag.attributes.forEach { (name, value) ->
                    val (type, data) = when (value) {
                        is String -> 0x03 to string(value)
                        is Float -> 0x04 to value.toRawBits()
                        is Int -> 0x10 to value
                        is Boolean -> 0x12 to if (value) -1 else 0
                        is Reference -> 0x01 to value.id
                        else -> error("No such value")
                    }
                    putInt(-1).putInt(string(name)).putInt(-1).putShort(8).put(0).put(type.toByte()).putInt(data)
                }
            },
        )
        tag.children.forEach(::element)
        body.write(le(24) { putShort(0x0103).putShort(16).putInt(24).putInt(1).putInt(-1).putInt(-1).putInt(string(tag.name)) })
    }
    element(root)

    val text = ByteArrayOutputStream()
    val offsets = strings.map { value ->
        val offset = text.size()
        fun length8(n: Int) {
            if (n > 127) text.write(0x80 or (n shr 8))
            text.write(n and 0xff)
        }
        if (utf8) {
            val bytes = value.toByteArray()
            length8(value.length)
            length8(bytes.size)
            text.write(bytes)
            text.write(0)
        } else {
            text.write(le(2) { putShort(value.length.toShort()) })
            text.write(value.toByteArray(Charsets.UTF_16LE))
            text.write(ByteArray(2))
        }
        offset
    }
    while (text.size() % 4 != 0) text.write(0)
    val poolSize = 28 + 4 * strings.size + text.size()
    val pool = le(poolSize) {
        putShort(0x0001).putShort(28).putInt(poolSize).putInt(strings.size).putInt(0)
        putInt(if (utf8) 0x100 else 0).putInt(28 + 4 * strings.size).putInt(0)
        offsets.forEach { putInt(it) }
        put(text.toByteArray())
    }
    val total = 8 + pool.size + body.size()
    return le(total) {
        putShort(0x0003).putShort(8).putInt(total)
        put(pool).put(body.toByteArray())
    }
}

/**
 * The little of the dex format these tests need: classes with fields and methods whose code is given
 * instruction by instruction. Types are written as descriptors, `Lp/Name;`.
 */
internal class DexBuilder {
    private val strings = ArrayList<String>()
    private val types = ArrayList<Int>()
    private val protos = ArrayList<Pair<String, List<String>>>()
    private val fields = ArrayList<Triple<String, String, String>>()
    private val methods = ArrayList<Triple<String, String, Pair<String, List<String>>>>()
    private val classes = ArrayList<Clazz>()

    class Method(val index: Int, val access: Int, val registers: Int, val ins: Int, val outs: Int, val code: IntArray)

    class Clazz(val name: String, val parent: String) {
        val fields = ArrayList<Int>()
        val direct = ArrayList<Method>()
    }

    private fun <T> MutableList<T>.intern(value: T): Int = indexOf(value).takeIf { it >= 0 } ?: size.also { add(value) }

    fun string(text: String) = strings.intern(text)

    fun type(name: String) = types.intern(string(name))

    private fun proto(returns: String, params: List<String>): Int {
        string((listOf(returns) + params).joinToString("") { if (it.length == 1) it else "L" })
        type(returns)
        params.forEach(::type)
        return protos.intern(returns to params)
    }

    fun field(owner: String, name: String, type: String): Int {
        type(owner)
        type(type)
        string(name)
        return fields.intern(Triple(owner, name, type))
    }

    fun method(owner: String, name: String, returns: String, vararg params: String): Int {
        type(owner)
        string(name)
        proto(returns, params.toList())
        return methods.intern(Triple(owner, name, returns to params.toList()))
    }

    fun clazz(name: String, parent: String): Clazz {
        type(name)
        type(parent)
        return Clazz(name, parent).also { classes += it }
    }

    // Instructions, as their 16-bit units.

    fun newInstance(register: Int, type: String) = intArrayOf(0x22 or (register shl 8), type(type))

    fun constWide(register: Int, value: Int) = intArrayOf(0x16 or (register shl 8), value)

    fun constString(register: Int, value: String) = intArrayOf(0x1a or (register shl 8), string(value))

    fun invokeDirect(method: Int, vararg registers: Int): IntArray {
        val r = IntArray(5).also { registers.copyInto(it) }
        return intArrayOf(0x70 or ((registers.size shl 4 or r[4]) shl 8), method, r[0] or (r[1] shl 4) or (r[2] shl 8) or (r[3] shl 12))
    }

    fun iputWide(value: Int, target: Int, field: Int) = intArrayOf(0x5a or ((target shl 4 or value) shl 8), field)

    fun iputObject(value: Int, target: Int, field: Int) = intArrayOf(0x5b or ((target shl 4 or value) shl 8), field)

    fun returnObject(register: Int) = intArrayOf(0x11 or (register shl 8))

    fun returnVoid() = intArrayOf(0x0e)

    fun build(): ByteArray {
        val headerSize = 0x70
        val stringIds = headerSize
        val typeIds = stringIds + 4 * strings.size
        val protoIds = typeIds + 4 * types.size
        val fieldIds = protoIds + 12 * protos.size
        val methodIds = fieldIds + 8 * fields.size
        val classDefs = methodIds + 8 * methods.size
        val dataStart = classDefs + 32 * classes.size

        val data = ByteArrayOutputStream()
        fun here() = dataStart + data.size()
        fun align() {
            while (here() % 4 != 0) data.write(0)
        }
        fun uleb(value: Int) {
            var rest = value
            do {
                val more = rest ushr 7 != 0
                data.write((rest and 0x7f) or (if (more) 0x80 else 0))
                rest = rest ushr 7
            } while (more)
        }

        val stringOffsets = strings.map { text ->
            here().also {
                uleb(text.length)
                data.write(text.toByteArray())
                data.write(0)
            }
        }
        val paramOffsets = protos.map { (_, params) ->
            if (params.isEmpty()) {
                0
            } else {
                align()
                here().also { _ ->
                    data.write(le(4) { putInt(params.size) })
                    params.forEach { p -> data.write(le(2) { putShort(type(p).toShort()) }) }
                }
            }
        }
        val classData = classes.map { clazz ->
            val code = clazz.direct.associateWith { method ->
                align()
                here().also {
                    data.write(
                        le(16 + 2 * method.code.size) {
                            putShort(method.registers.toShort()).putShort(method.ins.toShort()).putShort(method.outs.toShort())
                            putShort(0).putInt(0).putInt(method.code.size)
                            method.code.forEach { putShort(it.toShort()) }
                        },
                    )
                }
            }
            here().also {
                uleb(0)
                uleb(clazz.fields.size)
                uleb(clazz.direct.size)
                uleb(0)
                var last = 0
                clazz.fields.sorted().forEach {
                    uleb(it - last)
                    uleb(1)
                    last = it
                }
                last = 0
                clazz.direct.sortedBy { it.index }.forEach {
                    uleb(it.index - last)
                    uleb(it.access)
                    uleb(code.getValue(it))
                    last = it.index
                }
            }
        }
        align()
        val map = here()
        data.write(ByteArray(4))

        val size = dataStart + data.size()
        return le(size) {
            put("dex\n035\u0000".toByteArray())
            position(32)
            putInt(size).putInt(headerSize).putInt(0x12345678).putInt(0).putInt(0).putInt(map)
            putInt(strings.size).putInt(stringIds)
            putInt(types.size).putInt(typeIds)
            putInt(protos.size).putInt(protoIds)
            putInt(fields.size).putInt(fieldIds)
            putInt(methods.size).putInt(methodIds)
            putInt(classes.size).putInt(classDefs)
            putInt(data.size()).putInt(dataStart)
            stringOffsets.forEach { putInt(it) }
            types.forEach { putInt(it) }
            protos.forEachIndexed { index, (returns, params) ->
                putInt(string((listOf(returns) + params).joinToString("") { if (it.length == 1) it else "L" }))
                putInt(type(returns)).putInt(paramOffsets[index])
            }
            fields.forEach { (owner, name, type) -> putShort(type(owner).toShort()).putShort(type(type).toShort()).putInt(string(name)) }
            methods.forEach { (owner, name, proto) ->
                putShort(type(owner).toShort()).putShort(protos.indexOf(proto).toShort()).putInt(string(name))
            }
            classes.forEachIndexed { index, clazz ->
                putInt(type(clazz.name)).putInt(1).putInt(type(clazz.parent)).putInt(0).putInt(-1).putInt(0)
                putInt(classData[index]).putInt(0)
            }
            put(data.toByteArray())
        }
    }
}

internal const val PUBLIC = 0x1
internal const val STATIC = 0x8
internal const val CONSTRUCTOR = 0x10000

/**
 * What the optimizer leaves of `new Child(42, "kept")` when Child's constructor only called Base's:
 * the new object is a Child and the constructor called on it is Base's. `GrandChild` sits one level
 * further down, and `Items` drops the constructor under a class of the host's.
 */
internal fun droppedConstructorDex(): ByteArray = DexBuilder().run {
    val base = "Lp/Base;"
    val objects = "Ljava/lang/Object;"
    val string = "Ljava/lang/String;"
    val objectInit = method(objects, "<init>", "V")
    val baseInit = method(base, "<init>", "V", "J", string)
    val count = field(base, "count", "J")
    val label = field(base, "label", string)

    clazz(base, objects).also {
        it.fields += count
        it.fields += label
        it.direct += DexBuilder.Method(
            baseInit, PUBLIC or CONSTRUCTOR, registers = 4, ins = 4, outs = 1,
            code = invokeDirect(objectInit, 0) + iputWide(1, 0, count) + iputObject(3, 0, label) + returnVoid(),
        )
    }
    clazz("Lp/Child;", base)
    clazz("Lp/GrandChild;", "Lp/Child;")
    val list = "Ljava/util/ArrayList;"
    clazz("Lp/Items;", list)

    clazz("Lp/Factory;", objects).also { factory ->
        listOf("child" to "Lp/Child;", "grandChild" to "Lp/GrandChild;", "base" to base).forEach { (name, type) ->
            factory.direct += DexBuilder.Method(
                method("Lp/Factory;", name, objects), PUBLIC or STATIC, registers = 4, ins = 0, outs = 4,
                code = newInstance(0, type) + constWide(1, 42) + constString(3, "kept") +
                    invokeDirect(baseInit, 0, 1, 2, 3) + returnObject(0),
            )
        }
        factory.direct += DexBuilder.Method(
            method("Lp/Factory;", "items", objects), PUBLIC or STATIC, registers = 1, ins = 0, outs = 1,
            code = newInstance(0, "Lp/Items;") + invokeDirect(method(list, "<init>", "V"), 0) + returnObject(0),
        )
    }
    build()
}

/** Waits for the one writing thread to be done with everything asked of it. */
internal fun drainWrites() {
    val file = File.createTempFile("drain", null)
    StoredFile(file).apply { write { "" } }.flush()
    file.delete()
}
