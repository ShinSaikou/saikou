import Foundation
import SaikouRuntime

/// What downloads and deletes chapters on its own. The same settings as on Android.
struct DownloadRules: StoredRules {
    static let key = "downloads.rules"

    /// How many pages of a chapter download at the same time.
    var pages = 5

    var deleteMarked = false
    /// Which chapter goes once one is finished, counted back from that one. -1 keeps them all.
    var deleteRead = -1
    var deleteBookmarked = false
    /// Categories whose titles keep their downloads.
    var keep: Set<String> = []

    var new = false
    var skipCopies = false
    var categories = CategoryRule()

    /// How many unread chapters to have ready while reading.
    var ahead = 0
}

extension Library {
    private func read(_ item: Listing, _ chapter: Chapter) -> Bool { position(item.book, chapter)?.finished == true }

    // MARK: Downloading

    /// Downloads what a check found, when the settings ask for that.
    func downloadNew(_ item: Listing, _ news: [Chapter]) {
        let rules = downloadRules()
        guard rules.new, item.added != nil, rules.categories.allows(shelfKeys(item)) else { return }
        var news = news
        if rules.skipCopies {
            let known = Set(item.chapters.filter { read(item, $0) }.map(\.chapterNumber))
            news.removeAll { $0.chapterNumber >= 0 && known.contains($0.chapterNumber) }
        }
        downloads?.start(item, news.reversed(), library: self)
    }

    /// Has the next unread chapters ready, once a quarter of the one on screen was read. `next` is
    /// the chapter the reader goes to after it.
    func downloadAhead(_ original: Listing, page: Int, count: Int, next: Chapter?, copies: Bool) {
        let wanted = downloadRules().ahead
        guard wanted > 0, !incognito, count > 0, Double(page + 1) / Double(count) > 0.25, let next, let downloads,
              let item = listings[original.id], item.added != nil, !item.book.isLocal else { return }
        var display = item.chapterDisplay
        display.ascending = true
        var list = display.ordered(item.chapters.filter(item.includesGroup))
        if let start = list.firstIndex(where: { $0.url == next.url }) { list.removeFirst(start) }
        list.removeAll { read(item, $0) }
        if copies { list = list.withoutCopies(near: next) }
        // The ones that are there already count too.
        downloads.start(item, list.prefix(wanted).filter { downloads.job(Artwork.key(item.book, $0)) == nil }, library: self)
    }

    // MARK: Deleting

    private func deletable(_ item: Listing, _ chapters: [Chapter]) -> [Chapter] {
        let rules = downloadRules()
        guard rules.keep.isDisjoint(with: shelfKeys(item)) else { return [] }
        return chapters.filter { read(item, $0) && (rules.deleteBookmarked || !bookmarked(item, $0)) }
    }

    private func delete(_ item: Listing, _ chapters: [Chapter]) {
        guard let downloads, !item.book.isLocal else { return }
        let keys = Set(deletable(item, chapters).map { Artwork.key(item.book, $0) })
        for key in keys where downloads.job(key) != nil { downloads.cancel(key) }
        downloads.remove(keys, library: self)
    }

    /// Chapters were marked as read by hand.
    func deleteMarked(_ item: Listing, _ chapters: [Chapter]) {
        if downloadRules().deleteMarked { delete(listings[item.id] ?? item, chapters) }
    }

    /// The reader came to the end of a chapter. `back` holds it and the ones read before it, the last
    /// one first.
    func finished(_ original: Listing, _ back: [Chapter]) {
        guard !incognito, let chapter = back.first, let item = listings[original.id] else { return }
        let copies = updateRules().copiesAfterReading
        func others(_ chapter: Chapter) -> [Chapter] {
            chapter.chapterNumber < 0 ? [] : item.chapters.filter { $0.chapterNumber == chapter.chapterNumber && $0.url != chapter.url }
        }
        if copies { setRead(item, others(chapter)) }
        let slot = downloadRules().deleteRead
        guard slot >= 0, slot < back.count, read(item, back[slot]) else { return }
        let doomed = [back[slot]] + (copies ? others(back[slot]) : [])
        // They go when the reader closes, so that turning back still finds them.
        staged.formUnion(deletable(item, doomed).map { StagedChapter(book: item.id, url: $0.url) })
    }

    /// The reader was closed.
    func deleteFinished() {
        // The setting may have been turned off since.
        guard downloadRules().deleteRead >= 0 else { return staged = [] }
        for (id, rows) in Dictionary(grouping: staged, by: \.book) {
            guard let item = listings[id] else { continue }
            let urls = Set(rows.map(\.url))
            delete(item, item.chapters.filter { urls.contains($0.url) })
        }
        staged = []
    }

    /// Chapters came to other addresses. What is downloaded of them goes along, and what was to be deleted still is.
    func moveDownloads(_ item: Listing, _ moves: [(old: Chapter, new: Chapter)]) {
        downloads?.move(item.book, moves)
        let urls = Dictionary(moves.map { ($0.old.url, $0.new.url) }) { first, _ in first }
        if staged.contains(where: { $0.book == item.id && urls[$0.url] != nil }) {
            staged = Set(staged.map { $0.book == item.id ? StagedChapter(book: $0.book, url: urls[$0.url] ?? $0.url) : $0 })
        }
    }

    /// Kept until the next time a reader closes, if the app ends before this one does.
    private var staged: Set<StagedChapter> {
        get { UserDefaults.standard.data(forKey: StagedChapter.key).flatMap { try? JSONDecoder().decode(Set<StagedChapter>.self, from: $0) } ?? [] }
        set { UserDefaults.standard.set(newValue.isEmpty ? nil : try? JSONEncoder().encode(newValue), forKey: StagedChapter.key) }
    }
}

private struct StagedChapter: Codable, Hashable {
    static let key = "downloads.finished"
    let book: String
    let url: String
}
