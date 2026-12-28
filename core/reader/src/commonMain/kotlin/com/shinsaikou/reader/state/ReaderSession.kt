package com.shinsaikou.reader.state

import com.shinsaikou.domain.download.MAX_READ_BACK_SLOT
import eu.kanade.tachiyomi.ui.reader.model.ReaderChapter
import tachiyomi.domain.chapter.model.Chapter
import tachiyomi.domain.manga.model.Manga

/**
 * The ordered, filtered chapter list of one reader session, computed once at open.
 * Contract 07 section 3.4.
 */
class ReaderSession(
    val manga: Manga,
    val chapters: List<ReaderChapter>,
    private val owners: Map<Long, Manga> = mapOf(manga.id to manga),
) {

    /** The ids of the entries this session reads, one unless the title is merged. */
    val entryIds: Set<Long> get() = owners.keys

    /** The entry [chapter] belongs to, whose source serves it: [manga] unless the title is merged. */
    fun ownerOf(chapter: Chapter): Manga = owners[chapter.mangaId] ?: manga

    fun indexOf(chapter: ReaderChapter): Int = chapters.indexOfFirst { it.chapter.id == chapter.chapter.id }

    fun chapterFor(chapterId: Long): ReaderChapter = chapters.first { it.chapter.id == chapterId }

    fun previous(chapter: ReaderChapter): ReaderChapter? = indexOf(chapter)
        .takeIf { it >= 0 }
        ?.let { chapters.getOrNull(it - 1) }

    fun next(chapter: ReaderChapter): ReaderChapter? = indexOf(chapter)
        .takeIf { it >= 0 }
        ?.let { chapters.getOrNull(it + 1) }

    /**
     * The ids of [chapter] and of up to [MAX_READ_BACK_SLOT] chapters before it in this
     * session, nearest first, for the delete after reading (phase 3 unit DR). Element `n` is upstream's
     * `chapterList.getOrNull(currentChapterPosition - n)`, taken from this list, which was built once
     * at open: rebuilt at the finish, skip read would already have dropped the chapters the session
     * held. Empty for a chapter this session does not hold.
     */
    fun readBack(chapter: ReaderChapter): List<Long> {
        val index = indexOf(chapter)
        if (index < 0) return emptyList()
        return (index downTo maxOf(0, index - MAX_READ_BACK_SLOT)).map { chapters[it].chapter.id }
    }

    companion object
}
