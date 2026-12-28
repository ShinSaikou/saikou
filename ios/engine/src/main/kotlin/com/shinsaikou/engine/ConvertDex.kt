package com.shinsaikou.engine

import com.googlecode.d2j.Method
import com.googlecode.d2j.converter.IR2JConverter
import com.googlecode.d2j.dex.BaseDexExceptionHandler
import com.googlecode.d2j.dex.ClassVisitorFactory
import com.googlecode.d2j.dex.ExDex2Asm
import com.googlecode.d2j.node.DexFileNode
import com.googlecode.d2j.node.DexMethodNode
import com.googlecode.d2j.reader.DexFileReader
import com.googlecode.d2j.reader.MultiDexFileReader
import com.googlecode.dex2jar.ir.IrMethod
import com.googlecode.dex2jar.ir.expr.Exprs
import com.googlecode.dex2jar.ir.expr.InvokeExpr
import com.googlecode.dex2jar.ir.expr.Local
import com.googlecode.dex2jar.ir.expr.NewExpr
import com.googlecode.dex2jar.ir.expr.Value
import com.googlecode.dex2jar.ir.StmtTraveler
import org.objectweb.asm.ClassReader
import org.objectweb.asm.ClassVisitor
import org.objectweb.asm.ClassWriter
import org.objectweb.asm.MethodVisitor
import org.objectweb.asm.Opcodes
import org.objectweb.asm.Type
import java.io.File
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

/**
 * Turns the Android bytecode of an APK into a jar the Java VM can run. A method that can't be
 * translated throws when it is called, and leaves the rest of the extension working.
 */
internal fun convertDex(apk: ByteArray, target: File) {
    val file = DexFileNode()
    MultiDexFileReader.open(apk).accept(file, DexFileReader.SKIP_DEBUG or DexFileReader.IGNORE_READ_EXCEPTION)
    val parents = file.clzs.associate { it.className to it.superClass }
    val classes = LinkedHashMap<String, ByteArray>()
    val converter = Converter(parents)
    converter.convertDex(file) { name ->
        val writer = ClassWriter(ClassWriter.COMPUTE_MAXS)
        object : ClassVisitor(Opcodes.ASM9, writer) {
            override fun visitEnd() {
                super.visitEnd()
                classes[name] = writer.toByteArray()
            }
        }
    }
    converter.missing.forEach { (type, signatures) ->
        val name = Type.getType(type).internalName
        val parent = Type.getType(parents.getValue(type)).internalName
        classes[name] = classes.getValue(name).withConstructors(parent, signatures)
    }
    ZipOutputStream(target.outputStream().buffered()).use { zip ->
        // Read far more often than it is written, and never sent anywhere.
        zip.setLevel(1)
        classes.forEach { (name, code) ->
            zip.putNextEntry(ZipEntry("$name.class"))
            zip.write(code)
        }
    }
}

/** What a stand-in constructor takes last, always null, so it is never one the class has already. */
private const val MARK = "Ljava/lang/Void;"

private class Converter(private val parents: Map<String, String?>) : ExDex2Asm(Handler) {
    /** By class, the constructors to add to it: what they take, and whether the parent's is a stand-in too. */
    val missing = LinkedHashMap<String, LinkedHashMap<String, Boolean>>()

    private object Handler : BaseDexExceptionHandler() {
        override fun handleFileException(e: Exception) = throw e

        override fun handleMethodTranslateException(method: Method, node: DexMethodNode?, visitor: MethodVisitor, e: Exception) {
            android.util.Log.w("ConvertDex", "$method could not be converted: $e")
            super.handleMethodTranslateException(method, node, visitor, e)
        }
    }

    override fun optimize(method: IrMethod) {
        T_CLEAN_LABEL.transform(method)
        T_DEAD_CODE.transform(method)
        T_REMOVE_LOCAL.transform(method)
        T_REMOVE_CONST.transform(method)
        T_ZERO.transform(method)
        if (T_NPE.transformReportChanged(method)) {
            T_DEAD_CODE.transform(method)
            T_REMOVE_LOCAL.transform(method)
            T_REMOVE_CONST.transform(method)
        }
        nameWhatIsBuilt(method)
        T_NEW.transform(method)
        T_FILL_ARRAY.transform(method)
        T_AGG.transform(method)
        T_MULTI_ARRAY.transform(method)
        T_VOID_INVOKE.transform(method)
        T_DEAD_CODE.transform(method)
        T_REMOVE_LOCAL.transform(method)
        T_REMOVE_CONST.transform(method)
        T_TYPE.transform(method)
        T_UNSSA.transform(method)
        T_IR_2_J_REG_ASSIGN.transform(method)
        T_TRIM_EX.transform(method)
    }

    override fun ir2j(method: IrMethod, visitor: MethodVisitor, context: ClzCtx) {
        IR2JConverter().optimizeSynchronized(true).clzCtx(context).ir(method).asm(visitor).convert()
    }

    /**
     * Android's optimizer drops a constructor that only calls its parent's, and has the parent's
     * called on the new object directly. Android runs that. Java has one instruction for both
     * halves, and the conversion would build the parent instead. So the class gets a constructor of
     * its own back, and the call goes there.
     */
    private fun nameWhatIsBuilt(method: IrMethod) {
        val built = HashMap<Local, String>()
        var found = true
        while (found) {
            found = false
            for (statement in method.stmts) {
                val target = statement.op1 as? Local ?: continue
                val type = when (val value = statement.op2) {
                    is NewExpr -> value.type
                    is Local -> built[value]
                    else -> null
                }
                if (type != null && built.put(target, type) == null) found = true
            }
        }
        if (built.isEmpty()) return
        object : StmtTraveler() {
            override fun travel(value: Value): Value {
                if (value is InvokeExpr && value.vt == Value.VT.INVOKE_SPECIAL && value.name == "<init>") {
                    val type = built[value.ops.first()]
                    if (type != null && type != value.owner && standIn(type, value)) {
                        value.method = Method(type, "<init>", value.args + MARK, "V")
                        value.setOps(value.ops + Exprs.nNull())
                    }
                }
                return super.travel(value)
            }
        }.travel(method.stmts)
    }

    /** Notes a constructor for [type] and each class between it and the one [call] names. */
    private fun standIn(type: String, call: InvokeExpr): Boolean {
        val line = generateSequence(type) { parents[it] }.takeWhile { it != call.owner }.toList()
        // Not below it: then this is not what the optimizer does, and is left as it was found.
        if (parents[line.last()] != call.owner) return false
        val signature = call.args.joinToString("")
        line.forEach { missing.getOrPut(it, ::LinkedHashMap)[signature] = it != line.last() }
        return true
    }
}

private fun ByteArray.withConstructors(parent: String, signatures: Map<String, Boolean>): ByteArray {
    val writer = ClassWriter(ClassWriter.COMPUTE_MAXS)
    ClassReader(this).accept(writer, 0)
    for ((signature, viaStandIn) in signatures) {
        val code = writer.visitMethod(Opcodes.ACC_PUBLIC or Opcodes.ACC_SYNTHETIC, "<init>", "($signature$MARK)V", null, null)
        code.visitCode()
        code.visitVarInsn(Opcodes.ALOAD, 0)
        var at = 1
        for (type in Type.getArgumentTypes("($signature)V")) {
            code.visitVarInsn(type.getOpcode(Opcodes.ILOAD), at)
            at += type.size
        }
        if (viaStandIn) code.visitInsn(Opcodes.ACONST_NULL)
        code.visitMethodInsn(Opcodes.INVOKESPECIAL, parent, "<init>", "($signature${if (viaStandIn) MARK else ""})V", false)
        code.visitInsn(Opcodes.RETURN)
        code.visitMaxs(0, 0)
        code.visitEnd()
    }
    return writer.toByteArray()
}
