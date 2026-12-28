package com.shinsaikou.engine

import org.junit.jupiter.api.Test
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable
import org.objectweb.asm.ClassReader
import org.objectweb.asm.ClassVisitor
import org.objectweb.asm.Handle
import org.objectweb.asm.MethodVisitor
import org.objectweb.asm.Opcodes
import org.objectweb.asm.Type
import java.io.File
import java.util.zip.ZipFile

/**
 * Looks up every class, method and field the extensions of `ENGINE_CORPUS/jar` name outside their
 * own files, and prints the ones that aren't there. A missing one breaks an extension only when it
 * gets there, so the list is for reading and fails nothing.
 */
@EnabledIfEnvironmentVariable(named = "ENGINE_CORPUS", matches = ".+")
class LinkTest {
    private data class Reference(val owner: String, val name: String, val type: String)

    /** What the phone's Java has. A desktop has more. */
    private val modules = setOf(
        "java.base", "java.datatransfer", "java.desktop", "java.instrument", "java.logging", "java.management",
        "java.naming", "java.net.http", "java.prefs", "java.scripting", "java.security.sasl", "java.sql",
        "java.transaction.xa", "java.xml", "jdk.unsupported", "jdk.zipfs",
    )
    private val found = HashMap<String, Class<*>?>()

    private fun load(name: String): Class<*>? = found.getOrPut(name) {
        try {
            Class.forName(name.replace('/', '.'), false, javaClass.classLoader)
                .takeIf { !it.module.isNamed || it.module.name in modules }
        } catch (_: ClassNotFoundException) {
            null
        } catch (_: NoClassDefFoundError) {
            null
        }
    }

    private fun Class<*>.line(): Sequence<Class<*>> = sequence {
        yield(this@line)
        superclass?.let { yieldAll(it.line()) }
        interfaces.forEach { yieldAll(it.line()) }
        if (isInterface) yield(Any::class.java)
    }

    private fun Class<*>.has(reference: Reference): Boolean = when {
        !reference.type.startsWith("(") ->
            line().any { type -> type.declaredFields.any { it.name == reference.name && Type.getDescriptor(it.type) == reference.type } }
        reference.name == "<init>" -> declaredConstructors.any { Type.getConstructorDescriptor(it) == reference.type }
        else -> line().any { type ->
            type.declaredMethods.any { it.name == reference.name && Type.getMethodDescriptor(it) == reference.type } ||
                // Takes and gives anything, whatever the call says.
                type.name == "java.lang.invoke.MethodHandle"
        }
    }

    @Test
    fun everythingExtensionsUse() {
        val users = HashMap<Reference, MutableSet<String>>()
        val files = File(System.getenv("ENGINE_CORPUS"), "jar").listFiles { it -> it.extension == "jar" }!!.sorted()
        for (file in files) ZipFile(file).use { zip ->
            val own = zip.entries().asSequence().filter { it.name.endsWith(".class") }.toList()
            val names = own.mapTo(HashSet()) { it.name.removeSuffix(".class") }
            fun use(owner: String, name: String = "", type: String = "") {
                val plain = if (owner.startsWith("[")) Type.getType(owner).elementType.takeIf { it.sort == Type.OBJECT }?.internalName else owner
                if (plain == null || plain in names) return
                val reference = if (owner.startsWith("[")) Reference(plain, "", "") else Reference(plain, name, type)
                users.getOrPut(reference, ::HashSet) += file.nameWithoutExtension.substringAfter("extension.")
            }
            for (entry in own) {
                ClassReader(zip.getInputStream(entry).use { it.readBytes() }).accept(
                    object : ClassVisitor(Opcodes.ASM9) {
                        override fun visit(version: Int, access: Int, name: String, signature: String?, superName: String?, interfaces: Array<out String>?) {
                            superName?.let { use(it) }
                            interfaces?.forEach { use(it) }
                        }

                        override fun visitMethod(access: Int, name: String, descriptor: String, signature: String?, exceptions: Array<out String>?) =
                            object : MethodVisitor(Opcodes.ASM9) {
                                override fun visitTypeInsn(opcode: Int, type: String) = use(type)
                                override fun visitFieldInsn(opcode: Int, owner: String, name: String, descriptor: String) = use(owner, name, descriptor)
                                override fun visitMethodInsn(opcode: Int, owner: String, name: String, descriptor: String, isInterface: Boolean) =
                                    use(owner, name, descriptor)
                                override fun visitInvokeDynamicInsn(name: String, descriptor: String, bootstrap: Handle, vararg arguments: Any) {
                                    (arguments.toList() + bootstrap).filterIsInstance<Handle>().forEach { use(it.owner, it.name, it.desc) }
                                }
                                override fun visitLdcInsn(value: Any?) {
                                    if (value is Type && value.sort == Type.OBJECT) use(value.internalName)
                                }
                            }
                    },
                    ClassReader.SKIP_DEBUG or ClassReader.SKIP_FRAMES,
                )
            }
        }
        val missing = users.filterKeys { reference ->
            val type = load(reference.owner)
            type == null || reference.name.isNotEmpty() && !type.has(reference)
        }
        users.entries.groupBy { load(it.key.owner)?.module?.name }.forEach { (module, uses) ->
            println("LINK module $module: ${uses.size} references, ${uses.flatMap { it.value }.distinct().size} extensions")
        }
        println("LINK ${files.size} files, ${users.size} references, ${missing.size} missing")
        missing.entries.sortedByDescending { it.value.size }.forEach { (reference, by) ->
            println("LINK ${by.size} ${reference.owner} ${reference.name} ${reference.type}  ${by.sorted().take(3)}")
        }
    }
}
