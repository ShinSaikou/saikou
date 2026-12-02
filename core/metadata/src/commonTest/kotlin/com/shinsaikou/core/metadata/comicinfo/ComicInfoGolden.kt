package com.shinsaikou.core.metadata.comicinfo

import tachiyomi.core.metadata.comicinfo.ComicInfo

/**
 * The exact bytes [ComicInfoXml] writes for a fully populated and for a minimal [ComicInfo], and
 * what it reads from a sample document another tool could have written. Recorded on `main` at
 * 9d37f29, before `:core:metadata` became multiplatform.
 *
 * Every ComicInfo.xml Saikou writes into a chapter folder, a CBZ or a local manga folder has this
 * format, and other readers depend on it, so a failure against these values is a format change, not
 * a fixture to record again. The file stays ASCII: every other character is a `\u` escape, so the
 * expected bytes cannot shift with an editor's encoding.
 */
internal object ComicInfoGolden {

    /** Every field set, with text that needs escaping, a tab, newlines and characters outside ASCII. */
    val FULL = ComicInfo(
        title = ComicInfo.Title("Chapter 1 & 2: <Prologue>"),
        series = ComicInfo.Series("A \"Quoted\" Series's Name"),
        number = ComicInfo.Number("1.5"),
        summary = ComicInfo.Summary("Line one\nLine two\twith a tab\nLine three > two ]]> end"),
        writer = ComicInfo.Writer("\u5c71\u7530 \u592a\u90ce"),
        penciller = ComicInfo.Penciller("A penciller"),
        inker = ComicInfo.Inker("\u00dcn\u00efc\u00f6d\u00e9 Inker"),
        colorist = ComicInfo.Colorist("Colorist \uD83C\uDFA8"),
        letterer = ComicInfo.Letterer("A letterer"),
        coverArtist = ComicInfo.CoverArtist("A cover artist"),
        translator = ComicInfo.Translator("Traductrice fran\u00e7aise"),
        genre = ComicInfo.Genre("Action, Drama"),
        tags = ComicInfo.Tags("tag1, tag2"),
        web = ComicInfo.Web("https://example.invalid/chapter?id=1&lang=en"),
        publishingStatus = ComicInfo.PublishingStatusTachiyomi("Ongoing"),
        categories = ComicInfo.CategoriesTachiyomi("A category"),
        source = ComicInfo.SourceName("A source"),
    )

    /** [FULL] as written: LF line endings, two-space indent, no newline after the root's end tag. */
    const val FULL_XML: String =
        "<?xml version='1.0' encoding='UTF-8' ?>\n" +
            "<ComicInfo xmlns:xsd=\"http://www.w3.org/2001/XMLSchema\" xmlns:xsi=\"http://www.w3.org/2001/XMLSchema-instance\">\n" +
            "  <Title>Chapter 1 &amp; 2: &lt;Prologue&gt;</Title>\n" +
            "  <Series>A \"Quoted\" Series's Name</Series>\n" +
            "  <Number>1.5</Number>\n" +
            "  <Summary>Line one\nLine two\twith a tab\nLine three &gt; two ]]&gt; end</Summary>\n" +
            "  <Writer>\u5c71\u7530 \u592a\u90ce</Writer>\n" +
            "  <Penciller>A penciller</Penciller>\n" +
            "  <Inker>\u00dcn\u00efc\u00f6d\u00e9 Inker</Inker>\n" +
            "  <Colorist>Colorist \uD83C\uDFA8</Colorist>\n" +
            "  <Letterer>A letterer</Letterer>\n" +
            "  <CoverArtist>A cover artist</CoverArtist>\n" +
            "  <Translator>Traductrice fran\u00e7aise</Translator>\n" +
            "  <Genre>Action, Drama</Genre>\n" +
            "  <Tags>tag1, tag2</Tags>\n" +
            "  <Web>https://example.invalid/chapter?id=1&amp;lang=en</Web>\n" +
            "  <ty:PublishingStatusTachiyomi xmlns:ty=\"http://www.w3.org/2001/XMLSchema\">Ongoing</ty:PublishingStatusTachiyomi>\n" +
            "  <ty:Categories xmlns:ty=\"http://www.w3.org/2001/XMLSchema\">A category</ty:Categories>\n" +
            "  <mh:SourceMihon xmlns:mh=\"http://www.w3.org/2001/XMLSchema\">A source</mh:SourceMihon>\n" +
            "</ComicInfo>"

    /** The UTF-8 length of [FULL_XML], pinned on its own so a platform's encoder cannot hide a change. */
    const val FULL_XML_BYTE_COUNT: Int = 1044

    /** No field set: the root and its two schema attributes are all that is written. */
    val MINIMAL = ComicInfo(
        title = null,
        series = null,
        number = null,
        summary = null,
        writer = null,
        penciller = null,
        inker = null,
        colorist = null,
        letterer = null,
        coverArtist = null,
        translator = null,
        genre = null,
        tags = null,
        web = null,
        publishingStatus = null,
        categories = null,
        source = null,
    )

    /** [MINIMAL] as written. */
    const val MINIMAL_XML: String =
        "<?xml version='1.0' encoding='UTF-8' ?>\n" +
            "<ComicInfo xmlns:xsd=\"http://www.w3.org/2001/XMLSchema\" xmlns:xsi=\"http://www.w3.org/2001/XMLSchema-instance\" />"

    /** The UTF-8 length of [MINIMAL_XML]. */
    const val MINIMAL_XML_BYTE_COUNT: Int = 152

    /**
     * A ComicInfo.xml as a Windows tool could write it: a byte order mark, CRLF line endings, a
     * comment, the extra prefixes declared on the root, entity and character references, a CDATA
     * section, an empty element, an unknown attribute and elements this model does not declare.
     */
    const val SAMPLE_XML: String =
        "\uFEFF<?xml version=\"1.0\" encoding=\"utf-8\"?>\r\n" +
            "<!-- Written by another tool -->\r\n" +
            "<ComicInfo xmlns:xsi=\"http://www.w3.org/2001/XMLSchema-instance\" xmlns:xsd=\"http://www.w3.org/2001/XMLSchema\" xmlns:ty=\"http://www.w3.org/2001/XMLSchema\" xmlns:mh=\"http://www.w3.org/2001/XMLSchema\" xsi:noNamespaceSchemaLocation=\"ComicInfo.xsd\">\r\n" +
            "\t<Series>Sample Series</Series>\r\n" +
            "\t<Title>Vol. 2 &amp; more</Title>\r\n" +
            "\t<Number>12.5</Number>\r\n" +
            "\t<Count>40</Count>\r\n" +
            "\t<Volume>2</Volume>\r\n" +
            "\t<Summary>First line\r\n" +
            "Second line &lt;b&gt; &#x3042;&#12354; <![CDATA[<raw> & text]]></Summary>\r\n" +
            "\t<Year>2024</Year>\r\n" +
            "\t<Writer>Sample Writer</Writer>\r\n" +
            "\t<Genre>Comedy, Romance</Genre>\r\n" +
            "\t<Web>https://example.invalid/series/12?x=1&amp;y=2</Web>\r\n" +
            "\t<LanguageISO>ja</LanguageISO>\r\n" +
            "\t<Manga>YesAndRightToLeft</Manga>\r\n" +
            "\t<Translator></Translator>\r\n" +
            "\t<ty:PublishingStatusTachiyomi>Completed</ty:PublishingStatusTachiyomi>\r\n" +
            "\t<ty:Categories>Reading, Favourites</ty:Categories>\r\n" +
            "\t<mh:SourceMihon>Sample Source</mh:SourceMihon>\r\n" +
            "\t<Pages>\r\n" +
            "\t\t<Page Image=\"0\" Type=\"FrontCover\" ImageSize=\"123456\" />\r\n" +
            "\t\t<Page Image=\"1\" ImageSize=\"98765\" />\r\n" +
            "\t</Pages>\r\n" +
            "</ComicInfo>\r\n"

    /**
     * What [SAMPLE_XML] reads as: unknown elements and the attribute dropped, references resolved,
     * the CDATA text kept, the CRLF inside the summary read as one LF, and an empty element read as
     * an empty value rather than null.
     */
    val SAMPLE_PARSED = ComicInfo(
        title = ComicInfo.Title("Vol. 2 & more"),
        series = ComicInfo.Series("Sample Series"),
        number = ComicInfo.Number("12.5"),
        summary = ComicInfo.Summary("First line\nSecond line <b> \u3042\u3042 <raw> & text"),
        writer = ComicInfo.Writer("Sample Writer"),
        penciller = null,
        inker = null,
        colorist = null,
        letterer = null,
        coverArtist = null,
        translator = ComicInfo.Translator(""),
        genre = ComicInfo.Genre("Comedy, Romance"),
        tags = null,
        web = ComicInfo.Web("https://example.invalid/series/12?x=1&y=2"),
        publishingStatus = ComicInfo.PublishingStatusTachiyomi("Completed"),
        categories = ComicInfo.CategoriesTachiyomi("Reading, Favourites"),
        source = ComicInfo.SourceName("Sample Source"),
    )
}
