package com.shinsaikou.engine

import com.shinsaikou.source.model.Filter
import com.shinsaikou.source.model.FilterList
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Test

class FiltersTest {
    private fun tree() = FilterList(
        Filter.Header("Note"),
        Filter.Separator(),
        Filter.Select("Status", listOf("Any", "Ongoing", "Done")),
        Filter.Text("Author"),
        Filter.CheckBox("Completed"),
        Filter.TriState("Action"),
        Filter.Group(
            "Genres",
            listOf(Filter.CheckBox("Drama"), Filter.Group("More", listOf(Filter.TriState("Comedy")))),
        ),
        Filter.Sort("Order", listOf("Title", "Date"), Filter.Sort.Selection(0, true)),
    )

    private fun bodies(list: FilterList) = list.map { it.toBody() }

    private fun json(list: List<FilterBody>) = EngineJson.encodeToString(list)

    private fun read(text: String) = EngineJson.decodeFromString<List<FilterBody>>(text)

    /** What the app sends back after the reader changed things. */
    private val changed = """[
        {"type":"header","name":"Note"},
        {"type":"separator","name":""},
        {"type":"select","name":"Status","values":["Any","Ongoing","Done"],"state":2},
        {"type":"text","name":"Author","state":"someone"},
        {"type":"checkbox","name":"Completed","state":true},
        {"type":"tristate","name":"Action","state":2},
        {"type":"group","name":"Genres","state":[
            {"type":"checkbox","name":"Drama","state":true},
            {"type":"group","name":"More","state":[{"type":"tristate","name":"Comedy","state":1}]}
        ]},
        {"type":"sort","name":"Order","values":["Title","Date"],"state":{"index":1,"ascending":false}}
    ]"""

    @Test
    fun everyKindGoesToJsonAndBack() {
        val text = json(bodies(tree()))
        assertEquals(text, json(read(text)))
        listOf("header", "separator", "select", "text", "checkbox", "tristate", "group", "sort")
            .forEach { assert("\"type\":\"$it\"" in text) { "$it in $text" } }
        // A default is written too, so the app has a state to draw.
        assert(""""name":"Completed","state":false""" in text) { text }
    }

    @Test
    fun aSortNobodyChoseHasNoState() {
        val list = FilterList(Filter.Sort("Order", listOf("Title")))
        val text = json(bodies(list))
        assert("\"state\"" !in text) { text }
        val applied = FilterList(Filter.Sort("Order", listOf("Title"), Filter.Sort.Selection(0, true)))
        applied.withStates(read(text))
        assertNull((applied[0] as Filter.Sort).state)
    }

    @Test
    fun statesLandOnTheirFiltersAtAnyDepth() {
        val own = tree()
        val result = own.withStates(read(changed))
        assertEquals(2, (result[2] as Filter.Select).state)
        assertEquals("someone", result[3].state)
        assertEquals(true, result[4].state)
        assertEquals(2, result[5].state)
        val genres = result[6] as Filter.Group
        assertEquals(true, genres.state[0].state)
        assertEquals(1, (genres.state[1] as Filter.Group).state[0].state)
        assertEquals(Filter.Sort.Selection(1, false), (result[7] as Filter.Sort).state)
        // The source's own objects were changed, which is what its search reads.
        assertEquals("someone", own[3].state)
    }

    private fun refused(own: FilterList, sent: List<FilterBody>) {
        val failure = assertThrows(CallFailure::class.java) { own.withStates(sent) }
        assertEquals("FILTER_MISMATCH", failure.code)
    }

    @Test
    fun aChoiceWithoutItsFilterIsRefused() {
        val sent = read(changed)
        refused(tree(), sent + FilterBody.CheckBox("Extra", true))
        refused(tree(), sent.toMutableList().also { it[4] = FilterBody.Text("Completed", "yes") })
        // The same inside a nested group.
        val more = FilterBody.Group("More", listOf(FilterBody.TriState("Gone", 1)))
        refused(tree(), sent.toMutableList().also { it[6] = FilterBody.Group("Genres", listOf(more)) })
    }

    /** Many sources load their genres after the app has read the filters for the first time. */
    @Test
    fun filtersThatCameLaterKeepTheirDefault() {
        val sent = read(changed).filter { it !is FilterBody.Group && it !is FilterBody.Header }
        val result = tree().withStates(sent)
        assertEquals("someone", result[3].state)
        assertEquals(false, (result[6] as Filter.Group).state[0].state)
        assertEquals(Filter.Sort.Selection(1, false), (result[7] as Filter.Sort).state)
    }

    @Test
    fun aFilterNobodySetMayBeGone() {
        val own = FilterList(Filter.Text("Author"))
        val sent = listOf(
            FilterBody.Header("Old note"),
            FilterBody.Group("Genres", listOf(FilterBody.CheckBox("Drama", false), FilterBody.TriState("Comedy", 0))),
            FilterBody.Text("Author", "someone"),
        )
        assertEquals("someone", own.withStates(sent)[0].state)
    }

    @Test
    fun twoFiltersWithOneNameKeepTheirOrder() {
        val own = FilterList(Filter.CheckBox("Same"), Filter.CheckBox("Same"))
        own.withStates(listOf(FilterBody.CheckBox("Same", false), FilterBody.CheckBox("Same", true)))
        assertEquals(listOf<Any?>(false, true), own.map { it.state })
    }

    @Test
    fun inputThatIsNoFilterIsNotRead() {
        listOf(
            """[{"type":"slider","name":"x"}]""",
            """[{"name":"x"}]""",
            """[{"type":"checkbox","name":"x"}]""",
            """[{"type":"select","name":"x","values":[],"state":"two"}]""",
        ).forEach { assertThrows(IllegalArgumentException::class.java, { read(it) }, it) }
        // Fields the engine does not know are passed over.
        assertEquals(1, read("""[{"type":"checkbox","name":"x","state":true,"extra":1}]""").size)
    }

    @Test
    fun aChoiceIsFoundByItsNameWhenTheListChanged() {
        val seen = listOf("Any", "Ongoing", "Done")
        val own = FilterList(Filter.Select("Status", listOf("Any", "Done")), Filter.Sort("Order", listOf("Date", "Title")))
        own.withStates(
            listOf(
                FilterBody.Select("Status", seen, 2),
                FilterBody.Sort("Order", listOf("Title", "Date"), FilterBody.Selection(1, true)),
            ),
        )
        assertEquals(1, own[0].state)
        assertEquals(Filter.Sort.Selection(0, true), own[1].state)
        refused(FilterList(Filter.Select("Status", listOf("Any", "Done"))), listOf(FilterBody.Select("Status", seen, 1)))
    }

    @Test
    fun aFilterThatWasReplacedByAnotherIsRefused() {
        val own = FilterList(Filter.CheckBox("Adult"))
        refused(own, listOf(FilterBody.CheckBox("Completed", true)))
    }
}
