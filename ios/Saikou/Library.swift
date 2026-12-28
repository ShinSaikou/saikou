import CryptoKit
import Foundation
import Observation
import SaikouRuntime

func fileKey(_ value: String) -> String {
    SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
}

struct Book: Codable, Identifiable, Hashable, Sendable {
    enum Origin: Codable, Hashable, Sendable {
        case online(Source, Manga)
        case file(filename: String, title: String, pages: Int)
    }

    let id: String
    var origin: Origin

    init(source: Source, manga: Manga) {
        id = fileKey(source.id + "\n" + manga.url)
        origin = .online(source, manga)
    }

    init(filename: String, title: String, pages: Int) {
        id = fileKey(filename)
        origin = .file(filename: filename, title: title, pages: pages)
    }

    var title: String {
        switch origin {
        case .online(_, let manga): manga.title
        case .file(_, let title, _): title
        }
    }

    var subtitle: String {
        switch origin {
        case .online(let source, _): source.lang.isEmpty ? source.name : source.name + " · " + source.lang.uppercased()
        case .file(let name, _, let count): (name as NSString).pathExtension.uppercased() + " · \(count) pages"
        }
    }

    var isLocal: Bool {
        if case .file = origin { return true }
        return false
    }
}

struct ReadingPosition: Codable {
    var page: Int
    var count: Int
    var finished: Bool
    var visited: Date?
    var readModifiedAt: Int64?
    var timeRead: Int64?
}

struct Listing: Codable, Identifiable {
    var book: Book
    var chapters: [Chapter]
    var added: Date?
    var checked: Date?
    var updates: [String: Date] = [:]
    var favoriteModifiedAt: Int64?
    var tracks: [Track]?
    var pendingTracks: [Int: Double]?
    var trackersModifiedAt: Int64?
    var android: AndroidMetadata?
    var categories: [String]?
    var excludedScanlators: Set<String>?
    var rhythm: Rhythm?
    var id: String { book.id }

    var firstToRead: Chapter? { chapters.last }

    func includesGroup(_ chapter: Chapter) -> Bool {
        guard let group = chapter.scanlator else { return true }
        return excludedScanlators?.contains(group) != true
    }

    func next(after chapter: Chapter) -> Chapter? {
        guard let index = chapters.firstIndex(where: { $0.url == chapter.url }), index > 0 else { return nil }
        return chapters[index - 1]
    }

    func refreshed(with host: any ChapterProvider, liveSource: Source? = nil, details: Bool = false,
                   timeout: Duration = .seconds(90)) async throws -> Listing {
        guard case .online(let source, let current) = book.origin else { return self }
        // Library runs only need chapters for initialized titles. Opening one still refreshes its details.
        let params = MangaUpdateParams(sourceId: source.id, manga: current, chapters: chapters,
                                       fetchDetails: details || liveSource == nil || !current.initialized, fetchChapters: true)
        let result = try await withHostTimeout(timeout) { try await host.mangaUpdate(params) }
        guard !result.chapters.isEmpty || chapters.isEmpty else {
            throw HostError(code: .sourceException, message: "The source returned no chapters. Kept the saved list.")
        }
        try Task.checkCancellation()
        var next = self
        var manga = result.manga
        // Many sources return only the details that were missing from the browse card.
        manga.url = current.url
        if manga.title.isEmpty { manga.title = current.title }
        manga.thumbnailUrl = manga.thumbnailUrl ?? current.thumbnailUrl
        manga.author = manga.author ?? current.author
        manga.artist = manga.artist ?? current.artist
        manga.description = manga.description ?? current.description
        manga.memo = current.memo.merging(manga.memo) { _, new in new }
        manga.apply(android)
        next.book.origin = .online(liveSource ?? source, manga)
        var seen = Set<String>()
        next.chapters = result.chapters.filter { seen.insert($0.url).inserted }
        next.checked = .now
        next.rhythm = next.predicted(now: .now)
        return next
    }
}

struct ChapterLink: Identifiable {
    let book: Book
    let chapter: Chapter
    let date: Date
    var id: String { book.id + ":" + chapter.url }
}

@MainActor @Observable
final class Library {
    private let folder: URL
    private(set) var revision = 0
    /// How often a title's cover was changed, so that the ones on screen load again.
    private(set) var coverEdits: [String: Int] = [:]
    private var unreadableFiles = false
    private(set) var listings: [String: Listing] = [:]
    private var progress: [String: [String: ReadingPosition]] = [:]
    private var categories: [String: SyncCategory] = [:]
    var lastError: String?
    var error: String? { didSet { if let error { lastError = error } } }
    var refreshTask: Task<Void, Never>?
    var refreshing: Bool { refreshTask != nil }
    var refreshStatus: RefreshStatus?
    /// What the running update found so far, and has yet to check.
    @ObservationIgnored var found: [(item: Listing, news: [Chapter])] = []
    @ObservationIgnored var unchecked: Set<String> = []
    @ObservationIgnored var updateWork: BackgroundWork?
    /// By the title's id.
    var failures: [String: UpdateFailure] = [:] {
        didSet { if failures != oldValue { try? JSONEncoder().encode(failures).write(to: failureFile, options: .atomic) } }
    }
    private var failureFile: URL { folder.appendingPathExtension("failures") }
    var importing = false
    var incognito = false
    var sendingTracks = false
    var trackError: String?
    @ObservationIgnored var trackers = TrackerLink()
    @ObservationIgnored let tracking = TrackQueue()
    /// Where the rules put and delete chapters. Nothing is downloaded without it.
    @ObservationIgnored weak var downloads: Downloads?
    @ObservationIgnored var downloadRules = { DownloadRules.load() }
    @ObservationIgnored var updateRules = { UpdateRules.load() }
    var transferring = false

    init(folder: URL = URL.applicationSupportDirectory.appending(path: "Library-v1")) {
        self.folder = folder
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            for url in files where url.pathExtension == "json" {
                do {
                    let data = try Data(contentsOf: url)
                    let key = url.deletingPathExtension().lastPathComponent
                    if key == "categories" {
                        categories = try JSONDecoder().decode([String: SyncCategory].self, from: data)
                    } else if key.hasPrefix("read-") {
                        progress[String(key.dropFirst(5))] = try JSONDecoder().decode([String: ReadingPosition].self, from: data)
                    } else {
                        var item = try JSONDecoder().decode(Listing.self, from: data)
                        item.recoverUpdates()
                        guard item.id == key else { throw TransferError.invalid }
                        listings[item.id] = item
                    }
                } catch {
                    unreadableFiles = true
                    self.error = "One library file could not be opened. \(error.localizedDescription)"
                }
            }
            // Earlier libraries could store membership directly on a title.
            for name in Set(listings.values.flatMap { $0.categories ?? [] }).sorted() where !name.isEmpty {
                let key = SyncCategory.key(for: name)
                if categories[key] == nil && !categories.values.contains(where: { $0.name == name }) {
                    categories[key] = SyncCategory(key: key, name: name, order: Int64(categories.count), flags: 0)
                }
            }
            if let data = try? Data(contentsOf: failureFile) {
                failures = (try? JSONDecoder().decode([String: UpdateFailure].self, from: data)) ?? [:]
            }
        } catch { unreadableFiles = true; self.error = error.localizedDescription }
    }

    func snapshot() throws -> LibraryImage {
        guard !unreadableFiles else { throw TransferError.incomplete }
        return LibraryImage(listings: listings, progress: progress, categories: categories, revision: revision)
    }

    func commit(_ image: LibraryImage) async throws {
        let stage = try await image.stage(beside: folder)
        defer { try? FileManager.default.removeItem(at: stage) }
        try Task.checkCancellation()
        guard revision == image.revision else { throw TransferError.busy }
        // Both folders are siblings on the same volume. Swap only after every file is durable.
        guard renameatx_np(AT_FDCWD, stage.path, AT_FDCWD, folder.path, UInt32(RENAME_SWAP)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        listings = image.listings
        progress = image.progress
        categories = image.categories
        revision += 1
    }

    /// Changes these titles, without writing the rest of the library again. All of it is written before the
    /// first file gives way, so a full disk changes nothing.
    func change(_ ids: Set<String>, _ update: (inout LibraryImage) throws -> Void) throws {
        var image = LibraryImage(listings: listings.filter { ids.contains($0.key) }, progress: progress.filter { ids.contains($0.key) },
                                 categories: categories, revision: revision)
        try update(&image)
        let stage = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: folder, create: true)
        defer { try? FileManager.default.removeItem(at: stage) }
        func write(_ value: some Encodable, _ key: String) throws {
            try JSONEncoder().encode(value).write(to: stage.appending(path: key + ".json"))
        }
        func place(_ key: String) throws {
            let name = key + ".json"
            guard rename(stage.appending(path: name).path, folder.appending(path: name).path) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            revision += 1
        }
        // The titles that join come first, so that none is lost if this ends in between.
        let changed = image.listings.values.sorted { $0.added != nil && $1.added == nil }
        for item in changed {
            if let values = image.progress[item.id] { try write(values, "read-" + item.id) }
            try write(item, item.id)
        }
        for item in changed {
            if let values = image.progress[item.id] {
                try place("read-" + item.id)
                progress[item.id] = values
            }
            try place(item.id)
            listings[item.id] = item
        }
    }

    var favorites: [Listing] {
        listings.values.filter { $0.added != nil }.sorted { ($0.added ?? .distantPast) > ($1.added ?? .distantPast) }
    }

    /// Each title that was read, at the chapter read last.
    var history: [ChapterLink] {
        progress.compactMap { id, positions -> ChapterLink? in
            guard let item = listings[id] else { return nil }
            var latest: ChapterLink?
            for chapter in item.chapters {
                guard let date = positions[chapter.url]?.visited, date > latest?.date ?? .distantPast else { continue }
                latest = ChapterLink(book: item.book, chapter: chapter, date: date)
            }
            return latest
        }.sorted { ($0.date, $0.id) > ($1.date, $1.id) }
    }

    /// The chapters found in the last three months, the newest first, up to `limit` of them.
    func updates(limit: Int = 500, now: Date = .now) -> [ChapterLink] {
        let since = Calendar.current.date(byAdding: .month, value: -3, to: now) ?? .distantPast
        var links: [(link: ChapterLink, place: Int)] = []
        for item in favorites where !item.updates.isEmpty {
            for (place, chapter) in item.chapters.enumerated() {
                guard let date = item.updates[chapter.url], date > since, item.includesGroup(chapter) else { continue }
                links.append((ChapterLink(book: item.book, chapter: chapter, date: date), place))
            }
        }
        return links.sorted { a, b in
            if a.link.date != b.link.date { return a.link.date > b.link.date }
            return a.link.book.id == b.link.book.id ? a.place < b.place : a.link.book.id < b.link.book.id
        }.prefix(limit).map(\.link)
    }

    func listing(_ book: Book) -> Listing {
        listings[book.id] ?? Listing(book: book, chapters: [])
    }

    func position(_ book: Book, _ chapter: Chapter) -> ReadingPosition? {
        progress[book.id]?[chapter.url]
    }

    func unread(_ item: Listing) -> Int {
        guard let values = progress[item.id] else { return item.chapters.count }
        return item.chapters.count { values[$0.url]?.finished != true }
    }

    func lastRead(_ item: Listing) -> Date? {
        progress[item.id]?.values.compactMap(\.visited).max()
    }

    /// Whether a chapter has been read, or a page of one.
    func started(_ item: Listing) -> Bool {
        progress[item.id]?.values.contains { $0.finished || $0.page > 0 || $0.visited != nil } == true
    }

    func categoryKey(_ name: String) -> String { categories.key(for: name) }
    func shelfKeys(_ item: Listing) -> Set<String> { categories.keys(of: item.categories) }

    var shelves: [SyncCategory] {
        let rows = categories.values.filter(\.active).sorted { ($0.order, $0.name) < ($1.order, $1.name) }
        let children = Dictionary(grouping: rows, by: \.parent)
        return rows.filter { row in
            guard let parent = row.parent else { return true }
            return categories[parent]?.active != true
        }.flatMap { [$0] + (children[$0.key] ?? []) }
    }

    /// Where History picks a title up: the chapter read last, or the one after it once that is
    /// finished. Nil when there is no next chapter yet.
    func resume(_ item: Listing, from chapter: Chapter) -> Chapter? {
        guard position(item.book, chapter)?.finished == true, item.chapters.contains(where: { $0.url == chapter.url }) else { return chapter }
        return item.next(after: chapter)
    }

    func resume(_ item: Listing) -> Chapter? {
        let positions = progress[item.id] ?? [:]
        let latest = item.chapters.filter { positions[$0.url]?.visited != nil }.max {
            (positions[$0.url]?.visited ?? .distantPast) < (positions[$1.url]?.visited ?? .distantPast)
        }
        if let latest {
            if positions[latest.url]?.finished != true { return latest }
            if let next = item.next(after: latest), positions[next.url]?.finished != true { return next }
        }
        return item.chapters.last { positions[$0.url]?.finished != true } ?? latest ?? item.firstToRead
    }

    private func write(_ value: some Encodable, key: String) throws {
        try JSONEncoder().encode(value).write(to: folder.appending(path: key + ".json"), options: .atomic)
        revision += 1
    }

    @discardableResult
    func save(_ item: Listing) -> Bool {
        do {
            try write(item, key: item.id)
            listings[item.id] = item
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    func add(_ listing: Listing, to names: Set<String>) {
        var item = listings[listing.id] ?? listing
        let clock = Date.now.millis
        if names != Set(item.categories ?? []) {
            item.setCategories(names, keys: names.map(categories.key), clock: clock)
        }
        item.added = .now
        item.favoriteModifiedAt = clock
        item.android?.restored = clock
        item.updates = [:]
        save(item)
    }

    func remove(_ ids: Set<String>) {
        for id in ids where listings[id]?.book.isLocal == false { remove(listings[id]!) }
    }

    func remove(_ listing: Listing) {
        guard var item = listings[listing.id] else { return }
        Task { await chooseCover(nil, for: item.book) }
        item.added = nil
        item.favoriteModifiedAt = Date.now.millis
        item.updates = [:]
        save(item)
    }

    /// Shows the picture in `data` as the title's cover; nil goes back to the source's own.
    @discardableResult
    func chooseCover(_ data: Data?, for book: Book) async -> Bool {
        do {
            try await Artwork.shared.chooseCover(data, for: book)
            coverEdits[book.id, default: 0] += 1
            return true
        } catch { return false }
    }

    /// Gives a title the cover that was chosen for another one. False when that fails.
    func copyCover(from old: Book, to new: Book) async -> Bool {
        guard await Artwork.shared.hasChosenCover(old) else { return true }
        guard let data = await Artwork.shared.chosenCover(old) else { return false }
        return await chooseCover(data, for: new)
    }

    /// The library's titles whose name contains this one's, as Android looks for them.
    func duplicates(of listing: Listing) -> [Listing] {
        let title = listing.book.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !title.isEmpty else { return [] }
        return favorites.filter { $0.id != listing.id && $0.book.title.lowercased().contains(title) }
    }

    func bookmark(_ listing: Listing, _ chapters: [Chapter], _ marked: Bool) {
        var item = listings[listing.id] ?? listing
        var metadata = item.android ?? AndroidMetadata()
        for chapter in chapters where (metadata.chapters[chapter.url]?.bookmark ?? false) != marked {
            var info = metadata.chapters[chapter.url] ?? ChapterMetadata()
            info.bookmark = marked
            info.bookmarkClock = Date.now.millis
            metadata.chapters[chapter.url] = info
        }
        item.android = metadata
        save(item)
    }

    func bookmark(_ listing: Listing, _ chapter: Chapter) {
        bookmark(listing, [chapter], !bookmarked(listing, chapter))
    }

    func bookmarked(_ item: Listing, _ chapter: Chapter) -> Bool {
        (listings[item.id] ?? item).android?.chapters[chapter.url]?.bookmark == true
    }

    /// Takes over what a source answered, and says which chapters are news. Library membership stays as
    /// it is when the response arrives, even if a refresh took a while.
    @discardableResult
    func accept(_ fetched: Listing) -> (item: Listing, news: [Chapter]) {
        guard let current = listings[fetched.id] else { return (fetched, []) }
        var item = current
        item.book = fetched.book
        item.checked = fetched.checked
        let old = Dictionary(current.chapters.map { ($0.url, $0) }) { first, _ in first }
        item.chapters = fetched.chapters.map { chapter in
            var chapter = chapter
            if chapter.dateUpload == 0 { chapter.dateUpload = old[chapter.url]?.dateUpload ?? 0 }
            return chapter
        }
        let listed = Set(item.chapters.map(\.url))
        item.updates = item.updates.filter { listed.contains($0.key) }

        let before = progress[item.id] ?? [:]
        var positions = before, moved = false, moves: [(old: Chapter, new: Chapter)] = []
        let numbered = current.chapters.filter { $0.chapterNumber >= 0 }
        let read = Set(updateRules().copiesWhenFound ? numbered.filter { before[$0.url]?.finished == true }.map(\.chapterNumber) : [])
        // A chapter that moved to another address goes on where it was left.
        let gone = Dictionary(grouping: numbered.filter { !listed.contains($0.url) }) { $0.chapterNumber }
        var news: [Chapter] = []
        for chapter in item.chapters where old[chapter.url] == nil {
            if let copies = gone[chapter.chapterNumber] {
                let from = copies.first { $0.scanlator == chapter.scanlator } ?? copies[0], url = from.url
                moved = true
                moves.append((from, chapter))
                positions[chapter.url] = before[url]
                for copy in copies { positions[copy.url] = nil }
                item.updates[chapter.url] = current.updates[url]
                item.android?.chapters[chapter.url] = current.android?.chapters[url]
            } else if let added = item.added, !current.chapters.isEmpty || chapter.dateUpload > added.millis {
                // Without the last condition, a title's first list would be news from end to end.
                item.updates[chapter.url] = item.checked
                if read.contains(chapter.chapterNumber) {
                    moved = true
                    positions[chapter.url] = ReadingPosition(page: 0, count: 0, finished: true, readModifiedAt: Date.now.millis)
                } else if item.includesGroup(chapter) { news.append(chapter) }
            }
        }
        item.rhythm = current.schedule
        item.rhythm = item.predicted(now: item.checked ?? .now)
        // The old addresses go last, so that no reading position is lost when something fails in between.
        let both = positions.merging(before) { new, _ in new }
        if moved { save(both, for: item.id) }
        guard save(item) else { return (current, []) }
        if both.count > positions.count { save(positions, for: item.id) }
        // A download goes to the chapter of its own group before any other of that number.
        let same = moves.filter { $0.old.scanlator == $0.new.scanlator }, others = moves.filter { $0.old.scanlator != $0.new.scanlator }
        if !moves.isEmpty { moveDownloads(item, same + others) }
        return (item, news)
    }

    // Keep progress separate so turning a page never rewrites the chapter list.
    /// `finished` is for a chapter whose last page is on screen next to `page`.
    func record(_ item: Listing, _ chapter: Chapter, page: Int, count: Int, finished: Bool = false) {
        guard !incognito else { return }
        if listings[item.id] == nil, !save(item) { return }
        var value = position(item.book, chapter) ?? ReadingPosition(page: 0, count: count, finished: false)
        value.page = page
        value.count = count
        value.visited = .now
        let justFinished = !value.finished && (finished || page + 1 == count)
        if justFinished { value.finished = true; value.readModifiedAt = Date.now.millis }
        updateProgress(item.id, chapter.url, value)
        if justFinished, trackers.automatic() { advanceTracks(item.id, chapter: chapter.chapterNumber) }
    }

    /// Marks chapters without reading them, and returns those that weren't marked so already.
    @discardableResult
    func mark(_ item: Listing, _ chapters: [Chapter], read: Bool) -> [Chapter] {
        if listings[item.id] == nil, !save(item) { return [] }
        let changed = setRead(item, chapters, read)
        if read { deleteMarked(item, changed) }
        return changed
    }

    @discardableResult
    func setRead(_ item: Listing, _ chapters: [Chapter], _ read: Bool = true) -> [Chapter] {
        let clock = Date.now.millis
        var values = progress[item.id] ?? [:]
        var changed: [Chapter] = []
        for chapter in chapters {
            var value = values[chapter.url] ?? ReadingPosition(page: 0, count: 0, finished: false)
            guard read ? !value.finished : value.finished || value.page > 0 else { continue }
            value.finished = read
            value.page = 0
            value.readModifiedAt = clock
            values[chapter.url] = value
            changed.append(chapter)
        }
        // What wasn't stored must not lose its download.
        return changed.isEmpty || save(values, for: item.id) ? changed : []
    }

    @discardableResult
    func mark(_ item: Listing, _ chapter: Chapter, read: Bool) -> [Chapter] { mark(item, [chapter], read: read) }

    func addReadingTime(_ item: Listing, _ chapter: Chapter, milliseconds: Int64) {
        guard !incognito, var position = position(item.book, chapter), position.visited != nil else { return }
        position.timeRead = min(Int64.max - milliseconds, max(0, position.timeRead ?? 0)) + milliseconds
        updateProgress(item.id, chapter.url, position)
    }

    /// Takes titles out of History, with the time spent on them. What was read stays read.
    func forgetHistory(of ids: Set<String>) {
        for id in ids {
            guard var values = progress[id] else { continue }
            for url in values.keys { values[url]?.visited = nil; values[url]?.timeRead = nil }
            save(values, for: id)
        }
    }

    private func updateProgress(_ id: String, _ url: String, _ value: ReadingPosition) {
        var values = progress[id] ?? [:]
        values[url] = value
        save(values, for: id)
    }

    @discardableResult
    private func save(_ values: [String: ReadingPosition], for id: String) -> Bool {
        progress[id] = values
        do {
            try write(values, key: "read-" + id)
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    func importComic(_ url: URL) async {
        importing = true
        defer { importing = false }
        do {
            let item = try await ComicFiles.shared.importComic(url)
            if !save(item) { try? await ComicFiles.shared.delete(item.book) }
        } catch { self.error = error.localizedDescription }
    }

    func deleteImport(_ item: Listing) async {
        guard item.book.isLocal else { return }
        do {
            try await ComicFiles.shared.delete(item.book)
            try FileManager.default.removeItem(at: folder.appending(path: item.id + ".json"))
            try? FileManager.default.removeItem(at: folder.appending(path: "read-" + item.id + ".json"))
            revision += 1
            listings[item.id] = nil
            progress[item.id] = nil
        } catch { self.error = error.localizedDescription }
    }
}
