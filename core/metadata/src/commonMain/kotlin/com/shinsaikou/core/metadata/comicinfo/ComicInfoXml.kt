package com.shinsaikou.core.metadata.comicinfo

import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import nl.adaptivity.xmlutil.XmlDeclMode
import nl.adaptivity.xmlutil.core.XmlVersion
import nl.adaptivity.xmlutil.serialization.XML
import nl.adaptivity.xmlutil.xmlStreaming
import tachiyomi.core.metadata.comicinfo.ComicInfo

/**
 * Reads and writes the `ComicInfo.xml` a chapter folder, a CBZ or a local manga folder carries.
 *
 * The [xml] instance is configured exactly as upstream configures its shared one, unknown children
 * included: a ComicInfo.xml written by another tool carries elements this model does not declare
 * and must still parse.
 *
 * This is the platform-neutral half, on strings and UTF-8 bytes. Android adds `decode(InputStream)`
 * and `encode(ComicInfo, OutputStream)` as extensions in androidMain.
 */
@Inject
@SingleIn(AppScope::class)
class ComicInfoXml {

    val xml: XML = XML.v1 {
        policy {
            ignoreUnknownChildren()
            autoPolymorphic = true
        }
        xmlDeclMode = XmlDeclMode.Charset
        xmlVersion = XmlVersion.XML10
        setIndent(2)
    }

    /**
     * Parses [text]. The generic (pure Kotlin) reader is used rather than a platform parser, so the
     * same code path runs on every platform, on the device and under unit tests.
     */
    fun decodeFromString(text: String): ComicInfo {
        // xmlutil's common XmlReader is not an AutoCloseable, so it is closed by hand rather than with use().
        val reader = xmlStreaming.newGenericReader(text)
        try {
            return xml.decodeFromReader(ComicInfo.serializer(), reader)
        } finally {
            reader.close()
        }
    }

    /** Parses [bytes] as UTF-8, the encoding [encodeToByteArray] writes. */
    fun decodeFromByteArray(bytes: ByteArray): ComicInfo = decodeFromString(bytes.decodeToString())

    /** The document for [info], as text. */
    fun encodeToString(info: ComicInfo): String = xml.encodeToString(ComicInfo.serializer(), info)

    /** The document for [info] as UTF-8, the bytes a ComicInfo.xml file holds. */
    fun encodeToByteArray(info: ComicInfo): ByteArray = encodeToString(info).encodeToByteArray()
}
