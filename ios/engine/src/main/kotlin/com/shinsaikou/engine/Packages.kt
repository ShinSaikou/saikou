package com.shinsaikou.engine

import android.content.pm.ApplicationInfo
import android.content.pm.FeatureInfo
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.content.pm.Signature
import android.content.pm.SigningInfo
import android.os.Bundle
import java.io.File
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.util.concurrent.ConcurrentHashMap
import java.util.zip.ZipFile

/** Reads extension files, and remembers what it read for as long as a file stays the same. */
internal class Packages(
    private val hostVersion: String,
    private val index: StoredFile,
    private val codeFolder: File,
    private val iconFolder: File,
) : PackageManager(), Platform.ClassPaths {
    private val records = ConcurrentHashMap<String, PackageRecord>()

    init {
        index.read()?.let { text ->
            runCatching { EngineJson.decodeFromString<Map<String, PackageRecord>>(text) }.getOrNull()?.let(records::putAll)
        }
    }

    fun record(file: File): PackageRecord? {
        records[file.name]?.let { if (it.size == file.length() && it.modified == file.lastModified()) return it }
        val record = ExtensionFile.read(file)
        // A download is read before it is moved into place, and read once.
        if (file.extension != "ext") return record
        if (record == null) records.remove(file.name) else records[file.name] = record
        index.write { EngineJson.encodeToString<Map<String, PackageRecord>>(records.filterKeys { File(file.parentFile, it).isFile }) }
        return record
    }

    override fun getPackageInfo(packageName: String, flags: Int): PackageInfo {
        if (packageName != PhoneApplication.PACKAGE) throw NameNotFoundException(packageName)
        return PackageInfo().apply {
            this.packageName = packageName
            versionName = hostVersion
            versionCode = 1
        }
    }

    override fun getPackageArchiveInfo(archiveFilePath: String, flags: Int): PackageInfo? {
        val record = record(File(archiveFilePath)) ?: return null
        return PackageInfo().apply {
            packageName = record.packageName
            versionName = record.versionName
            versionCode = record.versionCode
            reqFeatures = record.features.map { FeatureInfo().apply { name = it } }.toTypedArray()
            if (record.signers.isNotEmpty()) {
                val current = record.signers.toSignatures()
                signatures = current
                signingInfo = SigningInfo(current, record.history.toSignatures())
            }
            applicationInfo = ApplicationInfo().apply {
                packageName = record.packageName
                nonLocalizedLabel = record.label
                metaData = record.metaData.toBundle()
            }
        }
    }

    private fun List<String>.toSignatures() = Array(size) { Signature(this[it].hexToByteArray()) }

    private fun Map<String, String>.toBundle() = Bundle().also { bundle ->
        forEach { (key, typed) ->
            val value = typed.drop(2)
            when (typed.first()) {
                'i' -> bundle.putInt(key, value.toInt())
                'f' -> bundle.putFloat(key, value.toFloat())
                'b' -> bundle.putBoolean(key, value.toBoolean())
                else -> bundle.putString(key, value)
            }
        }
    }

    /** A jar is its own class path. An APK's code is turned into a jar first, and it keeps its assets. */
    override fun of(path: String): Array<File> {
        val file = File(path)
        val record = record(file) ?: return arrayOf(file)
        if (!record.isApk) return arrayOf(file)
        val converted = File(codeFolder, "${record.packageName}-${record.versionCode}-${record.modified}.jar")
        if (!converted.isFile) convert(file, converted, record.packageName)
        return arrayOf(converted, file)
    }

    private fun convert(apk: File, target: File, packageName: String) {
        codeFolder.mkdirs()
        codeFolder.listFiles { old -> old.name.startsWith("$packageName-") }?.forEach { it.delete() }
        val part = File(target.path + ".part.jar")
        part.delete()
        try {
            convertDex(apk.readBytes(), part)
            Files.move(part.toPath(), target.toPath(), StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE)
        } catch (e: Exception) {
            throw ConversionException("The extension's code could not be converted: ${e.message}", e)
        } finally {
            part.delete()
        }
    }

    /** The extension's picture, copied out of its file: the largest one it carries. */
    fun icon(file: File): File? {
        val record = record(file) ?: return null
        val saved = File(iconFolder, "${record.packageName}-${record.versionCode}.png")
        if (saved.isFile) return saved
        return try {
            ZipFile(file).use { zip ->
                val best = zip.entries().asSequence()
                    .filter { it.name.startsWith("res/") && it.name.substringAfterLast('.') in PICTURES }
                    .maxByOrNull { it.size } ?: return null
                iconFolder.mkdirs()
                iconFolder.listFiles { old -> old.name.startsWith("${record.packageName}-") }?.forEach { it.delete() }
                zip.getInputStream(best).use { input -> saved.outputStream().use { input.copyTo(it) } }
            }
            saved
        } catch (e: java.io.IOException) {
            null
        }
    }

    fun forget(packageName: String) {
        records.remove("$packageName.ext")
        for (folder in listOf(iconFolder, codeFolder)) {
            folder.listFiles { old -> old.name.startsWith("$packageName-") }?.forEach { it.delete() }
        }
    }

    private companion object {
        val PICTURES = setOf("png", "webp")
    }
}

class ConversionException(message: String, cause: Throwable) : RuntimeException(message, cause)
