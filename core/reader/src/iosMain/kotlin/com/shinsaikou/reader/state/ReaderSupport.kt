package com.shinsaikou.reader.state

import com.shinsaikou.reader.memory.DisplayInfoProvider
import com.shinsaikou.reader.memory.MemoryInfoProvider
import eu.kanade.tachiyomi.ui.reader.model.ReaderChapter
import tachiyomi.domain.chapter.model.Chapter
import tachiyomi.domain.manga.model.Manga

// What the iOS app builds a session from. Kotlin's default arguments don't reach Swift, so the
// values it has no use for are filled in here.

/** The state of a reader that has opened nothing yet. */
fun initialReaderState(): ReaderState = ReaderState()

/** A session over [chapters], the oldest first, of the title called [title]. */
fun readerSession(title: String, chapters: List<ReaderChapter>): ReaderSession =
    ReaderSession(manga = Manga.create().copy(id = SESSION_MANGA, title = title), chapters = chapters)

/** One chapter of a session. [id] only has to be its own within the session. */
fun readerChapter(id: Long, url: String, name: String, number: Double, scanlator: String?): ReaderChapter =
    ReaderChapter(
        Chapter.create().copy(
            id = id,
            mangaId = SESSION_MANGA,
            url = url,
            name = name,
            chapterNumber = number,
            scanlator = scanlator,
        ),
    )

/** [PreloadPolicy]'s window for a device with [heapBytes] to spend and a screen of [widthPx] by [heightPx]. */
fun preloadWindow(heapBytes: Long, lowRam: Boolean, widthPx: Int, heightPx: Int): PreloadPolicy.Window =
    PreloadPolicy(
        memory = object : MemoryInfoProvider {
            override val isLowRamDevice = lowRam
            override val maxHeapBytes = heapBytes
            override val usedHeapBytes = 0L
        },
        display = object : DisplayInfoProvider {
            override val widthPx = widthPx
            override val heightPx = heightPx
            override val maxDimensionPx = maxOf(widthPx, heightPx)
        },
    ).compute()

/** [ChapterWindow.applyRefs] for [effect], whose `release` Swift can't read: every object there has a method of that name. */
fun applyRefs(effect: ReaderEffect.RefChapters) = ChapterWindow.applyRefs(effect.add, effect.release)

private const val SESSION_MANGA = 1L
