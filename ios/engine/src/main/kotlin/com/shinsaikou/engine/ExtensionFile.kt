package com.shinsaikou.engine

import com.android.apksig.ApkVerifier
import kotlinx.serialization.Serializable
import org.jsoup.Jsoup
import org.jsoup.nodes.Element
import org.jsoup.parser.Parser
import java.io.File
import java.security.cert.X509Certificate
import java.util.jar.JarFile
import java.util.zip.ZipFile

/** What a manifest says and who signed the file. Kept on disk, since checking a signature is slow here. */
@Serializable
internal class PackageRecord(
    val size: Long,
    val modified: Long,
    val packageName: String,
    val versionName: String?,
    val versionCode: Int,
    val label: String?,
    val features: List<String>,
    /** `s`, `i`, `f` or `b`, a colon, and the value. */
    val metaData: Map<String, String>,
    /** The certificates' bytes in hex: everyone who signed it. */
    val signers: List<String>,
    /** The certificates one signer has used, the current one last. */
    val history: List<String>,
    val isApk: Boolean,
)

/** Reads an extension's file: a jar, which is what this engine asks a repository for, or an APK. */
internal object ExtensionFile {
    private const val MANIFEST = "AndroidManifest.xml"

    /** Settings whose values are names, whatever they look like. */
    private val NAMES = setOf("tachiyomix.name", "tachiyomi.extension.class", "tachiyomi.extension.factory")

    /** Null when it is no extension file at all. */
    fun read(file: File): PackageRecord? {
        val size = file.length()
        val modified = file.lastModified()
        val isApk: Boolean
        val manifest = try {
            ZipFile(file).use { zip ->
                isApk = zip.getEntry("classes.dex") != null
                val bytes = zip.getInputStream(zip.getEntry(MANIFEST) ?: return null).use { it.readBytes() }
                if (bytes.firstOrNull() == 3.toByte()) BinaryXml.parse(bytes) else textManifest(bytes.decodeToString())
            }
        } catch (e: Exception) {
            android.util.Log.w("ExtensionFile", "${file.name} is no extension", e)
            return null
        }
        val application = manifest.all("application").firstOrNull()
        val signed = try {
            if (isApk) apkSigners(file) else jarSigners(file)
        } catch (e: Exception) {
            android.util.Log.w("ExtensionFile", "${file.name}: the signature can't be read", e)
            Signers.NONE
        }
        return PackageRecord(
            size = size,
            modified = modified,
            packageName = manifest.attributes["package"] as? String ?: return null,
            versionName = manifest.attributes["versionName"]?.toString(),
            versionCode = manifest.attributes["versionCode"]?.toString()?.toIntOrNull() ?: 0,
            label = application?.attributes?.get("label") as? String,
            features = manifest.all("uses-feature").mapNotNull { it.attributes["name"] as? String },
            metaData = application?.all("meta-data").orEmpty().mapNotNull(::metaData).toMap(),
            signers = signed.current.map { it.encoded.toHexString() },
            history = signed.history.map { it.encoded.toHexString() },
            isApk = isApk,
        )
    }

    private fun metaData(element: ManifestElement): Pair<String, String>? {
        val name = element.attributes["name"] as? String ?: return null
        val type = when (element.attributes["value"] ?: return null) {
            is Int -> "i"
            is Float -> "f"
            is Boolean -> "b"
            else -> "s"
        }
        return name to "$type:${element.attributes["value"]}"
    }

    /** A jar's manifest is the text it was written as, so a value's type is read off its looks. */
    private fun textManifest(text: String): ManifestElement {
        fun value(name: String?, text: String): Any? = when {
            text.startsWith("@") -> null
            name in NAMES -> text
            else -> text.toIntOrNull() ?: text.toFloatOrNull() ?: text.toBooleanStrictOrNull() ?: text
        }

        fun convert(element: Element): ManifestElement {
            val settingName = element.attr("android:name").takeIf { element.tagName() == "meta-data" }
            val attributes = element.attributes().associate { attribute ->
                val name = attribute.key.substringAfter(':')
                name to if (name == "value") value(settingName, attribute.value) else attribute.value
            }
            return ManifestElement(element.tagName(), attributes).apply {
                element.children().mapTo(children, ::convert)
            }
        }
        return convert(Jsoup.parse(text, "", Parser.xmlParser()).children().first { it.tagName() == "manifest" })
    }

    private class Signers(val current: List<X509Certificate>, val history: List<X509Certificate>) {
        companion object {
            val NONE = Signers(emptyList(), emptyList())
        }
    }

    /**
     * Everyone who signed every file in the jar. Java checks an entry's digest only while the entry
     * is read to its end, so each of them is, and one that nobody signed spoils the whole jar.
     */
    private fun jarSigners(file: File): Signers = JarFile(file, true).use { jar ->
        val buffer = ByteArray(16 * 1024)
        var common: Set<X509Certificate>? = null
        for (entry in jar.entries()) {
            if (entry.isDirectory || entry.isSignatureFile()) continue
            jar.getInputStream(entry).use { while (it.read(buffer) >= 0) Unit }
            val signers = entry.codeSigners.orEmpty()
                .mapTo(LinkedHashSet()) { it.signerCertPath.certificates.first() as X509Certificate }
            if (signers.isEmpty() || common != null && signers != common) return Signers.NONE
            common = signers
        }
        val current = common.orEmpty().toList()
        Signers(current, current)
    }

    /** The manifest of digests and the signatures over it, which can't sign themselves. */
    private fun java.util.jar.JarEntry.isSignatureFile(): Boolean {
        val upper = name.uppercase()
        if (!upper.startsWith("META-INF/") || upper.lastIndexOf('/') != 8) return false
        return upper == JarFile.MANIFEST_NAME || upper.substringAfterLast('.') in setOf("SF", "RSA", "DSA", "EC")
    }

    private fun apkSigners(file: File): Signers {
        val result = ApkVerifier.Builder(file).setMinCheckedPlatformVersion(28).build().verify()
        if (!result.isVerified) return Signers.NONE
        val current = result.signerCertificates
        return Signers(current, result.signingCertificateLineage?.certificatesInLineage ?: current)
    }
}
