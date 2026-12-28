package com.shinsaikou.reader.viewer

import eu.kanade.tachiyomi.ui.reader.model.ChapterTransition
import eu.kanade.tachiyomi.ui.reader.model.ReaderChapter
import eu.kanade.tachiyomi.ui.reader.model.ReaderPage
import eu.kanade.tachiyomi.ui.reader.model.ViewerChapters
import eu.kanade.tachiyomi.ui.reader.viewer.calculateChapterGap

/**
 * What a viewer shows for a chapter window, in reading order: the pages of the chapter before, the
 * current one's and the next one's, with a [ChapterTransition] between two of them where one belongs.
 *
 * [nextTransition] is there whether or not it is among the [items]: the viewers preload the chapter
 * it leads to.
 */
class ViewerItems(val items: List<Any>, val nextTransition: ChapterTransition.Next)

/**
 * The items of [chapters]. A transition stands between two chapters while [forceTransition] asks for
 * it, while chapters are missing between them, and until the chapter it leads to is loaded.
 *
 * [currentItems] and [adjacentItems] turn a chapter's pages into items: the pages themselves, or the
 * spreads while two pages show side by side ([spreadItems]).
 */
fun viewerItems(
    chapters: ViewerChapters,
    forceTransition: Boolean,
    adjacentItems: (List<ReaderPage>) -> List<Any> = { it },
    currentItems: (List<ReaderPage>) -> List<Any> = adjacentItems,
): ViewerItems {
    val (current, previous, next) = chapters
    val nextTransition = ChapterTransition.Next(current, next)
    val items = buildList {
        previous?.pages?.let { addAll(adjacentItems(it)) }
        if (forceTransition || previous.needsTransition() || calculateChapterGap(current, previous) > 0) {
            add(ChapterTransition.Prev(current, previous))
        }
        current.pages?.let { addAll(currentItems(it)) }
        if (forceTransition || next.needsTransition() || calculateChapterGap(next, current) > 0) {
            add(nextTransition)
        }
        next?.pages?.let { addAll(adjacentItems(it)) }
    }
    return ViewerItems(items, nextTransition)
}

/** Whether nothing of this neighbour can be shown yet, a missing one included. */
private fun ReaderChapter?.needsTransition(): Boolean = this?.state !is ReaderChapter.State.Loaded
