package com.shinsaikou.engine

import com.shinsaikou.source.model.Filter
import com.shinsaikou.source.model.FilterList
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/** A source's filters, as a tree the app can draw and send back with other states. */
@Serializable
internal sealed interface FilterBody {
    @Serializable
    @SerialName("header")
    class Header(val name: String) : FilterBody

    @Serializable
    @SerialName("separator")
    class Separator(val name: String) : FilterBody

    @Serializable
    @SerialName("select")
    class Select(val name: String, val values: List<String>, val state: Int) : FilterBody

    @Serializable
    @SerialName("text")
    class Text(val name: String, val state: String) : FilterBody

    @Serializable
    @SerialName("checkbox")
    class CheckBox(val name: String, val state: Boolean) : FilterBody

    @Serializable
    @SerialName("tristate")
    class TriState(val name: String, val state: Int) : FilterBody

    @Serializable
    @SerialName("group")
    class Group(val name: String, val state: List<FilterBody>) : FilterBody

    @Serializable
    @SerialName("sort")
    class Sort(val name: String, val values: List<String>, val state: Selection? = null) : FilterBody

    @Serializable
    class Selection(val index: Int, val ascending: Boolean)
}

internal fun Filter<*>.toBody(): FilterBody = when (this) {
    is Filter.Header -> FilterBody.Header(name)
    is Filter.Separator -> FilterBody.Separator(name)
    is Filter.Select -> FilterBody.Select(name, values, state)
    is Filter.Text -> FilterBody.Text(name, state)
    is Filter.CheckBox -> FilterBody.CheckBox(name, state)
    is Filter.TriState -> FilterBody.TriState(name, state)
    is Filter.Group -> FilterBody.Group(name, state.map { it.toBody() })
    is Filter.Sort -> FilterBody.Sort(name, values, state?.let { FilterBody.Selection(it.index, it.ascending) })
}

/**
 * Puts the states the app sent into the source's own tree. The app may hold a tree from before the
 * source changed its filters (many load their genres a moment later), so filters are found by kind
 * and name. A choice that no longer has a place is refused, so a search never runs without a filter
 * the reader set.
 */
internal fun FilterList.withStates(sent: List<FilterBody>): FilterList = apply { applyStates(list, sent) }

private fun applyStates(own: List<Filter<*>>, sent: List<FilterBody>) {
    val left = sent.filterTo(ArrayList()) { it !is FilterBody.Header && it !is FilterBody.Separator }
    for (filter in own) {
        val at = left.indexOfFirst { it.isFor(filter) }
        if (at >= 0) filter.take(left.removeAt(at))
    }
    if (left.any { it.isSet() }) throw mismatch()
}

private fun FilterBody.isFor(filter: Filter<*>): Boolean = when (this) {
    is FilterBody.Header, is FilterBody.Separator -> false
    is FilterBody.Select -> filter is Filter.Select && filter.name == name
    is FilterBody.Text -> filter is Filter.Text && filter.name == name
    is FilterBody.CheckBox -> filter is Filter.CheckBox && filter.name == name
    is FilterBody.TriState -> filter is Filter.TriState && filter.name == name
    is FilterBody.Group -> filter is Filter.Group && filter.name == name
    is FilterBody.Sort -> filter is Filter.Sort && filter.name == name
}

private fun Filter<*>.take(body: FilterBody) {
    when {
        this is Filter.Select && body is FilterBody.Select -> state = values.place(body.state, body.values)
        this is Filter.Text && body is FilterBody.Text -> state = body.state
        this is Filter.CheckBox && body is FilterBody.CheckBox -> state = body.state
        this is Filter.TriState && body is FilterBody.TriState -> state = body.state
        this is Filter.Group && body is FilterBody.Group -> applyStates(state, body.state)
        this is Filter.Sort && body is FilterBody.Sort ->
            state = body.state?.let { Filter.Sort.Selection(values.place(it.index, body.values), it.ascending) }
    }
}

/** Where the choice the reader made in [seen] is now. It has the same number unless the list changed. */
private fun List<String>.place(index: Int, seen: List<String>): Int {
    val choice = seen.getOrNull(index)
    return when {
        choice == null -> index.takeIf { it in indices }
        getOrNull(index) == choice -> index
        else -> indexOf(choice).takeIf { it >= 0 }
    } ?: throw mismatch()
}

/** Whether the reader chose something, as far as a filter that is gone still tells. */
private fun FilterBody.isSet(): Boolean = when (this) {
    is FilterBody.Header, is FilterBody.Separator -> false
    is FilterBody.Select -> state != 0
    is FilterBody.Text -> state.isNotBlank()
    is FilterBody.CheckBox -> state
    is FilterBody.TriState -> state != 0
    is FilterBody.Group -> state.any { it.isSet() }
    is FilterBody.Sort -> false
}

private fun mismatch() = CallFailure("FILTER_MISMATCH", "The source has changed its filters. Open them again.")
