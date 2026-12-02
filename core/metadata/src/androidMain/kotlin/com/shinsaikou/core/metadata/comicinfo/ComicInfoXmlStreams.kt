package com.shinsaikou.core.metadata.comicinfo

import nl.adaptivity.xmlutil.newGenericReader
import nl.adaptivity.xmlutil.xmlStreaming
import tachiyomi.core.metadata.comicinfo.ComicInfo
import java.io.InputStream
import java.io.OutputStream

/**
 * Parses [stream], which the caller closes. The stream goes to the same generic (pure Kotlin) reader
 * [ComicInfoXml.decodeFromString] uses, rather than Android's pull parser, so the same code path runs
 * on the device and under unit tests.
 */
fun ComicInfoXml.decode(stream: InputStream): ComicInfo =
    xmlStreaming.newGenericReader(stream, Charsets.UTF_8.name())
        .use { xml.decodeFromReader(ComicInfo.serializer(), it) }

/** Writes [info] to [stream] as UTF-8; the caller closes the stream. */
fun ComicInfoXml.encode(info: ComicInfo, stream: OutputStream) {
    stream.write(encodeToString(info).toByteArray())
}
