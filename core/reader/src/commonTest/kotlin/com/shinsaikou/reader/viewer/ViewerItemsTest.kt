package com.shinsaikou.reader.viewer

import com.shinsaikou.reader.state.loadedChapter
import com.shinsaikou.reader.state.waitingChapter
import eu.kanade.tachiyomi.ui.reader.model.ChapterTransition
import eu.kanade.tachiyomi.ui.reader.model.ReaderPage
import eu.kanade.tachiyomi.ui.reader.model.ViewerChapters
import io.kotest.matchers.collections.shouldContainExactly
import io.kotest.matchers.shouldBe
import io.kotest.matchers.types.shouldBeSameInstanceAs
import kotlin.test.Test

class ViewerItemsTest {

    private val before = loadedChapter(1, pageCount = 2)
    private val current = loadedChapter(2, pageCount = 2)
    private val after = loadedChapter(3, pageCount = 2)

    @Test
    fun `loaded neighbours join the chapter with nothing between them`() {
        viewerItems(ViewerChapters(current, before, after), forceTransition = false).items shouldContainExactly
            before.pages!! + current.pages!! + after.pages!!
    }

    @Test
    fun `a neighbour that is not loaded stands behind its transition`() {
        val next = waitingChapter(3)
        val built = viewerItems(ViewerChapters(current, before, next), forceTransition = false)
        built.items shouldContainExactly
            before.pages!! + current.pages!! + listOf(ChapterTransition.Next(current, next))
        built.items.last() shouldBeSameInstanceAs built.nextTransition
    }

    @Test
    fun `the first and the last chapter end on a transition to nothing`() {
        viewerItems(ViewerChapters(current, null, null), forceTransition = false).items shouldContainExactly
            listOf(ChapterTransition.Prev(current, null)) + current.pages!! + listOf(ChapterTransition.Next(current, null))
    }

    @Test
    fun `missing chapters and the setting keep a transition between loaded chapters`() {
        val later = loadedChapter(9, pageCount = 1)
        viewerItems(ViewerChapters(current, before, later), forceTransition = false).items shouldContainExactly
            before.pages!! + current.pages!! + listOf(ChapterTransition.Next(current, later)) + later.pages!!
        viewerItems(ViewerChapters(current, before, after), forceTransition = true)
            .items.count { it is ChapterTransition } shouldBe 2
    }

    @Test
    fun `the current chapter and its neighbours are laid out separately`() {
        val built = viewerItems(
            ViewerChapters(current, before, after),
            forceTransition = false,
            adjacentItems = { it.take(1) },
            currentItems = { it.reversed() },
        )
        built.items shouldContainExactly
            before.pages!!.take(1) + current.pages!!.reversed() + after.pages!!.take(1)
    }

    @Test
    fun `the next transition is known even while it is not shown`() {
        val built = viewerItems(ViewerChapters(current, before, after), forceTransition = false)
        built.items.none { it is ChapterTransition } shouldBe true
        built.nextTransition.to shouldBeSameInstanceAs after
        built.items.all { it is ReaderPage } shouldBe true
    }
}
