import SaikouRuntime

extension Listing {
    /// The chapters the reader goes through, in reading order. The one being opened is always there.
    @MainActor func session(from opened: Chapter, skips: ChapterSkips, offline: Bool, library: Library, downloads: Downloads) -> [Chapter] {
        var display = chapterDisplay
        display.ascending = true
        let list = display.ordered(chapters).filter { chapter in
            if chapter.url == opened.url { return true }
            let read = library.position(book, chapter)?.finished == true
            let saved = book.isLocal || downloads.keys.contains(Artwork.key(book, chapter))
            guard includesGroup(chapter), saved || !offline, !(skips.read && read) else { return false }
            return !skips.filtered || display[.unread].matches(!read) && display[.downloaded].matches(saved)
                && display[.bookmarked].matches(library.bookmarked(self, chapter))
        }
        guard list.contains(where: { $0.url == opened.url }) else { return [opened] }
        return skips.copies ? list.withoutCopies(near: opened) : list
    }
}

extension [Chapter] {
    /// One chapter for each number: the one that is open, else its group's, else the first.
    func withoutCopies(near opened: Chapter) -> [Chapter] {
        let copies = Dictionary(grouping: self) { $0.chapterNumber }
        return filter { chapter in
            // A chapter without a number is nobody's copy.
            guard chapter.chapterNumber >= 0, let same = copies[chapter.chapterNumber] else { return true }
            let best = same.first { $0.url == opened.url } ?? same.first { $0.scanlator == opened.scanlator } ?? same[0]
            return best.url == chapter.url
        }
    }
}
