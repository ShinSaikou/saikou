package com.shinsaikou.core.metadata.comicinfo

import io.kotest.matchers.shouldBe
import kotlin.test.Test

/**
 * [ComicInfoGolden] through the string and byte API, on every platform: the iOS app has to write
 * and read ComicInfo.xml exactly as the Android app does.
 */
class ComicInfoXmlGoldenTest {

    private val comicInfoXml = ComicInfoXml()

    @Test
    fun `a fully populated ComicInfo is written as the recorded bytes`() {
        val bytes = comicInfoXml.encodeToByteArray(ComicInfoGolden.FULL)

        comicInfoXml.encodeToString(ComicInfoGolden.FULL) shouldBe ComicInfoGolden.FULL_XML
        bytes.decodeToString() shouldBe ComicInfoGolden.FULL_XML
        bytes.size shouldBe ComicInfoGolden.FULL_XML_BYTE_COUNT
        bytes.contentEquals(ComicInfoGolden.FULL_XML.encodeToByteArray()) shouldBe true
    }

    @Test
    fun `a minimal ComicInfo is written as the recorded bytes`() {
        val bytes = comicInfoXml.encodeToByteArray(ComicInfoGolden.MINIMAL)

        comicInfoXml.encodeToString(ComicInfoGolden.MINIMAL) shouldBe ComicInfoGolden.MINIMAL_XML
        bytes.decodeToString() shouldBe ComicInfoGolden.MINIMAL_XML
        bytes.size shouldBe ComicInfoGolden.MINIMAL_XML_BYTE_COUNT
        bytes.contentEquals(ComicInfoGolden.MINIMAL_XML.encodeToByteArray()) shouldBe true
    }

    @Test
    fun `the recorded full document reads back as the populated ComicInfo`() {
        comicInfoXml.decodeFromString(ComicInfoGolden.FULL_XML) shouldBe ComicInfoGolden.FULL
        comicInfoXml.decodeFromByteArray(ComicInfoGolden.FULL_XML.encodeToByteArray()) shouldBe ComicInfoGolden.FULL
    }

    @Test
    fun `the recorded minimal document reads back with every field null`() {
        comicInfoXml.decodeFromString(ComicInfoGolden.MINIMAL_XML) shouldBe ComicInfoGolden.MINIMAL
        comicInfoXml.decodeFromByteArray(ComicInfoGolden.MINIMAL_XML.encodeToByteArray()) shouldBe ComicInfoGolden.MINIMAL
    }

    @Test
    fun `the sample document reads as recorded`() {
        comicInfoXml.decodeFromString(ComicInfoGolden.SAMPLE_XML) shouldBe ComicInfoGolden.SAMPLE_PARSED
        comicInfoXml.decodeFromByteArray(ComicInfoGolden.SAMPLE_XML.encodeToByteArray()) shouldBe ComicInfoGolden.SAMPLE_PARSED
    }
}
