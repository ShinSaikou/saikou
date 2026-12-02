package com.shinsaikou.core.metadata.comicinfo

import io.kotest.matchers.shouldBe
import org.junit.jupiter.api.Test
import tachiyomi.core.metadata.comicinfo.ComicInfo
import java.io.ByteArrayOutputStream

/** [ComicInfoGolden] through the `InputStream` and `OutputStream` API the Android callers use. */
class ComicInfoXmlStreamGoldenTest {

    private val comicInfoXml = ComicInfoXml()

    @Test
    fun `a fully populated ComicInfo is written as the recorded bytes`() {
        val bytes = encode(ComicInfoGolden.FULL)

        bytes.decodeToString() shouldBe ComicInfoGolden.FULL_XML
        bytes.size shouldBe ComicInfoGolden.FULL_XML_BYTE_COUNT
        bytes.contentEquals(ComicInfoGolden.FULL_XML.encodeToByteArray()) shouldBe true
    }

    @Test
    fun `a minimal ComicInfo is written as the recorded bytes`() {
        val bytes = encode(ComicInfoGolden.MINIMAL)

        bytes.decodeToString() shouldBe ComicInfoGolden.MINIMAL_XML
        bytes.size shouldBe ComicInfoGolden.MINIMAL_XML_BYTE_COUNT
        bytes.contentEquals(ComicInfoGolden.MINIMAL_XML.encodeToByteArray()) shouldBe true
    }

    @Test
    fun `the recorded full document reads back as the populated ComicInfo`() {
        decode(ComicInfoGolden.FULL_XML.encodeToByteArray()) shouldBe ComicInfoGolden.FULL
    }

    @Test
    fun `the recorded minimal document reads back with every field null`() {
        decode(ComicInfoGolden.MINIMAL_XML.encodeToByteArray()) shouldBe ComicInfoGolden.MINIMAL
    }

    @Test
    fun `the sample document reads as recorded`() {
        decode(ComicInfoGolden.SAMPLE_XML.encodeToByteArray()) shouldBe ComicInfoGolden.SAMPLE_PARSED
    }

    private fun encode(info: ComicInfo): ByteArray =
        ByteArrayOutputStream().also { comicInfoXml.encode(info, it) }.toByteArray()

    private fun decode(bytes: ByteArray): ComicInfo =
        bytes.inputStream().use { comicInfoXml.decode(it) }
}
