import Foundation
import SaikouRuntime
import Testing
@testable import Saikou

/// What is downloaded and deleted on its own. No host is set, so nothing is fetched. The chapters
/// waiting to be deleted are kept in the settings, hence one at a time.
@MainActor @Suite(.serialized)
final class AutomaticDownloadTests {
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private let staged = UserDefaults.standard.object(forKey: "downloads.finished")
    private let paused = UserDefaults.standard.object(forKey: "downloads.paused")
    private let library: Library
    private var rules = DownloadRules()
    private var updates = UpdateRules()
    private var created: [URL] = []

    init() {
        library = Library(folder: folder.appending(path: "library"))
        UserDefaults.standard.removeObject(forKey: "downloads.finished")
    }

    isolated deinit {
        UserDefaults.standard.set(staged, forKey: "downloads.finished")
        UserDefaults.standard.set(paused, forKey: "downloads.paused")
        for url in created + [folder] { try? FileManager.default.removeItem(at: url) }
    }

    /// Chapters "1" to "8", listed newest first. The url is new each run, so no file on the phone matches.
    private func title(inLibrary: Bool = true, categories: [String]? = nil) -> Listing {
        let book = Book(source: .restored(id: 1, name: "Test"), manga: Manga(url: "/" + UUID().uuidString, title: "Test"))
        let item = Listing(book: book,
                           chapters: (1...8).reversed().map { Chapter(url: "/\($0)", name: "\($0)", chapterNumber: Double($0)) },
                           added: inLibrary ? .now : nil, categories: categories)
        library.save(item)
        return item
    }

    private func chapter(_ item: Listing, _ name: String) -> Chapter { item.chapters.first { $0.name == name }! }
    private func key(_ item: Listing, _ name: String) -> String { Artwork.key(item.book, chapter(item, name)) }

    private func queue() -> Downloads {
        let rules = rules, updates = updates
        library.downloadRules = { rules }
        library.updateRules = { updates }
        let downloads = Downloads(file: folder.appending(path: UUID().uuidString))
        library.downloads = downloads
        return downloads
    }

    private func names(_ downloads: Downloads) -> [String] { downloads.jobs.map(\.chapter.name) }

    /// Puts chapters on the phone. Has to come before `queue()`.
    private func keep(_ item: Listing, _ names: [String]) throws {
        try FileManager.default.createDirectory(at: Artwork.downloads, withIntermediateDirectories: true)
        for name in names {
            let url = Artwork.downloads.appending(path: key(item, name))
            try Data().write(to: url)
            created.append(url)
        }
    }

    /// Which of the title's chapters are left. Removing happens later, so this first removes one more
    /// chapter and waits until that and `gone` have happened.
    private func left(_ downloads: Downloads, _ item: Listing, gone: [String] = []) async throws -> Set<String> {
        let marker = key(item, "8")
        downloads.remove(marker, library: library)
        let doomed = Set(gone.map { key(item, $0) } + [marker])
        for _ in 0..<500 where !downloads.keys.isDisjoint(with: doomed) { try await Task.sleep(for: .milliseconds(10)) }
        return Set(item.chapters.map(\.name).filter { downloads.keys.contains(key(item, $0)) })
    }

    // MARK: New chapters

    @Test func newChaptersAreNotDownloadedUnlessAskedFor() {
        let item = title()
        let downloads = queue()
        library.downloadNew(item, [chapter(item, "2")])
        #expect(downloads.jobs.isEmpty)
    }

    @Test func newChaptersAreQueuedOldestFirst() {
        rules.new = true
        let item = title()
        let downloads = queue()
        library.downloadNew(item, [chapter(item, "3"), chapter(item, "2")])
        #expect(names(downloads) == ["2", "3"])
    }

    @Test func newChaptersFollowTheCategoriesAndOnlyTheLibrary() {
        rules.new = true
        rules.categories = CategoryRule(exclude: [SyncCategory.key(for: "Held")])
        let held = title(categories: ["Held"]), outside = title(inLibrary: false)
        let downloads = queue()
        library.downloadNew(held, [chapter(held, "2")])
        library.downloadNew(outside, [chapter(outside, "2")])
        #expect(downloads.jobs.isEmpty)
    }

    @Test(arguments: [true, false])
    func aCopyOfAReadChapterIsLeftOutWhenAskedFor(_ skip: Bool) {
        (rules.new, rules.skipCopies) = (true, skip)
        var item = title()
        let copy = Chapter(url: "/1b", name: "1b", chapterNumber: 1)
        item.chapters.append(copy)
        library.save(item)
        library.mark(item, chapter(item, "1"), read: true)
        let downloads = queue()
        library.downloadNew(item, [chapter(item, "2"), copy])
        #expect(names(downloads) == (skip ? ["2"] : ["1b", "2"]))
    }

    // MARK: Reading ahead

    @Test func nothingIsReadAheadUntilAQuarterOfTheChapterWasRead() {
        rules.ahead = 2
        let item = title()
        let downloads = queue()
        library.downloadAhead(item, page: 4, count: 20, next: chapter(item, "2"), copies: false)
        #expect(downloads.jobs.isEmpty)
        library.downloadAhead(item, page: 5, count: 20, next: chapter(item, "2"), copies: false)
        #expect(names(downloads) == ["2", "3"])
    }

    @Test func readingAheadTakesUnreadChaptersFromTheNextOneOn() {
        rules.ahead = 3
        let item = title()
        library.mark(item, chapter(item, "5"), read: true)
        let downloads = queue()
        library.downloadAhead(item, page: 9, count: 10, next: chapter(item, "4"), copies: false)
        #expect(names(downloads) == ["4", "6", "7"])
    }

    @Test func chaptersAlreadyQueuedOrDownloadedCountTowardsTheOnesAhead() throws {
        rules.ahead = 3
        let item = title()
        try keep(item, ["2"])
        let downloads = queue()
        downloads.start(item, chapter(item, "3"), library: library)
        library.downloadAhead(item, page: 9, count: 10, next: chapter(item, "2"), copies: false)
        #expect(names(downloads) == ["3", "4"])
    }

    @Test func withTheNextChapterReadItGoesOnFromTheUnreadOnesAfterIt() {
        rules.ahead = 2
        let item = title()
        library.mark(item, chapter(item, "4"), read: true)
        let downloads = queue()
        library.downloadAhead(item, page: 9, count: 10, next: chapter(item, "4"), copies: false)
        #expect(names(downloads) == ["5", "6"])
    }

    @Test func incognitoReadsNothingAhead() {
        rules.ahead = 2
        let item = title()
        let downloads = queue()
        library.incognito = true
        library.downloadAhead(item, page: 9, count: 10, next: chapter(item, "2"), copies: false)
        #expect(downloads.jobs.isEmpty)
    }

    // MARK: Deleting after reading

    @Test(arguments: [(-1, [String]()), (0, ["3"]), (1, ["2"])])
    func theChosenChapterGoesWhenTheReaderCloses(slot: Int, gone: [String]) async throws {
        rules.deleteRead = slot
        let item = title()
        library.mark(item, ["1", "2", "3"].map { chapter(item, $0) }, read: true)
        try keep(item, ["1", "2", "3", "8"])
        let downloads = queue()
        library.finished(item, ["3", "2", "1"].map { chapter(item, $0) })
        #expect(try await left(downloads, item) == ["1", "2", "3"])
        library.deleteFinished()
        #expect(try await left(downloads, item, gone: gone) == Set(["1", "2", "3"]).subtracting(gone))
    }

    @Test(arguments: [true, false])
    func aBookmarkedChapterStaysUnlessAllowedToGo(_ allowed: Bool) async throws {
        (rules.deleteRead, rules.deleteBookmarked) = (0, allowed)
        let item = title()
        library.mark(item, chapter(item, "1"), read: true)
        library.bookmark(item, chapter(item, "1"))
        try keep(item, ["1", "8"])
        let downloads = queue()
        library.finished(item, [chapter(item, "1")])
        library.deleteFinished()
        #expect(try await left(downloads, item, gone: allowed ? ["1"] : []) == (allowed ? [] : ["1"]))
    }

    @Test func aKeptCategoryLosesNothing() async throws {
        (rules.deleteRead, rules.deleteMarked) = (0, true)
        rules.keep = [SyncCategory.key(for: "Held")]
        let item = title(categories: ["Held"])
        try keep(item, ["1", "2", "8"])
        let downloads = queue()
        library.mark(item, chapter(item, "1"), read: true)
        library.mark(item, chapter(item, "2"), read: true)
        library.finished(item, [chapter(item, "2")])
        library.deleteFinished()
        #expect(try await left(downloads, item) == ["1", "2"])
    }

    @Test func stagedChaptersStayWhenDeletingAfterReadingWasTurnedOffMeanwhile() async throws {
        rules.deleteRead = 0
        let item = title()
        library.mark(item, chapter(item, "1"), read: true)
        try keep(item, ["1", "8"])
        let downloads = queue()
        library.finished(item, [chapter(item, "1")])
        library.downloadRules = { DownloadRules() }
        library.deleteFinished()
        #expect(try await left(downloads, item) == ["1"])
    }

    /// A category that was renamed on another device, under the key it had before.
    private func renamedCategory() async throws -> String {
        try await library.change { $0.categories["kept"] = SyncCategory(key: "kept", name: "Renamed", order: 0, flags: 0) }
        return "kept"
    }

    @Test func aKeptCategoryThatWasRenamedStillLosesNothing() async throws {
        rules.deleteMarked = true
        rules.keep = [try await renamedCategory()]
        let item = title(categories: ["Renamed"])
        try keep(item, ["1", "8"])
        let downloads = queue()
        library.mark(item, chapter(item, "1"), read: true)
        #expect(try await left(downloads, item) == ["1"])
    }

    @Test func newChapterRulesStillMatchARenamedCategory() async throws {
        rules.new = true
        rules.categories = CategoryRule(include: [try await renamedCategory()])
        let item = title(categories: ["Renamed"])
        let downloads = queue()
        library.downloadNew(item, [chapter(item, "2")])
        #expect(names(downloads) == ["2"])
    }

    @Test func aMarkThatCannotBeStoredDeletesNoDownload() async throws {
        rules.deleteMarked = true
        let item = title()
        try keep(item, ["1", "8"])
        let downloads = queue()
        let state = folder.appending(path: "library/read-" + item.id + ".json")
        try FileManager.default.createDirectory(at: state, withIntermediateDirectories: false)
        library.mark(item, chapter(item, "1"), read: true)
        #expect(try await left(downloads, item) == ["1"])
    }

    @Test func copiesOfAFinishedChapterAreMarkedReadAndDeleted() async throws {
        rules.deleteRead = 0
        updates.copiesAfterReading = true
        var item = title()
        let copy = Chapter(url: "/1b", name: "1b", chapterNumber: 1)
        item.chapters.append(copy)
        library.save(item)
        library.mark(item, chapter(item, "1"), read: true)
        try keep(item, ["1", "1b", "2", "8"])
        let downloads = queue()
        library.finished(item, [chapter(item, "1")])
        #expect(library.position(item.book, copy)?.finished == true)
        library.deleteFinished()
        #expect(try await left(downloads, item, gone: ["1", "1b"]) == ["2"])
    }

    // MARK: Deleting after marking

    @Test(arguments: [true, false])
    func markingAsReadDeletesOnlyWhenAskedFor(_ on: Bool) async throws {
        rules.deleteMarked = on
        let item = title()
        try keep(item, ["1", "2", "8"])
        let downloads = queue()
        library.mark(item, chapter(item, "1"), read: true)
        #expect(try await left(downloads, item, gone: on ? ["1"] : []) == (on ? ["2"] : ["1", "2"]))
    }

    @Test func markingAsReadTakesTheChapterOutOfTheQueue() {
        rules.deleteMarked = true
        let item = title()
        let downloads = queue()
        downloads.start(item, [chapter(item, "1"), chapter(item, "2")], library: library)
        library.mark(item, chapter(item, "1"), read: true)
        #expect(names(downloads) == ["2"])
    }

    // MARK: Chapters that come to another address

    private func moved(_ chapter: Chapter) -> Chapter {
        Chapter(url: chapter.url + "-new", name: chapter.name, chapterNumber: chapter.chapterNumber, scanlator: chapter.scanlator)
    }

    /// The source answers with `chapters` as the title's list.
    @discardableResult
    private func answer(_ item: Listing, _ chapters: [Chapter]) -> Listing {
        var fetched = item
        fetched.chapters = chapters
        fetched.checked = .now
        return library.accept(fetched).item
    }

    /// The title's list with the named chapters at other addresses.
    private func relisted(_ item: Listing, moving names: Set<String>) -> [Chapter] {
        item.chapters.map { names.contains($0.name) ? moved($0) : $0 }
    }

    private func place(_ item: Listing, _ chapter: Chapter) -> URL {
        Artwork.downloads.appending(path: Artwork.key(item.book, chapter))
    }

    /// Puts a chapter on the phone as a folder with one page. Has to come before `queue()`.
    private func store(_ item: Listing, _ chapter: Chapter, page: String = "page") throws {
        let url = place(item, chapter)
        created += [url, place(item, moved(chapter))]
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try Data(page.utf8).write(to: url.appending(path: "1"))
    }

    private func page(_ item: Listing, _ chapter: Chapter) -> String? {
        (try? Data(contentsOf: place(item, chapter).appending(path: "1"))).map { String(decoding: $0, as: UTF8.self) }
    }

    @Test func aDownloadedChapterThatMovedStaysDownloaded() throws {
        let item = title()
        let old = chapter(item, "1"), new = moved(old)
        try store(item, old)
        let downloads = queue()
        #expect(downloads.counts[item.id] == 1)
        answer(item, relisted(item, moving: ["1"]))
        #expect(downloads.keys.contains(Artwork.key(item.book, new)))
        #expect(!downloads.keys.contains(Artwork.key(item.book, old)))
        #expect(page(item, new) == "page")
        #expect(!FileManager.default.fileExists(atPath: place(item, old).path))
        #expect(downloads.counts[item.id] == 1)
    }

    @Test func queuedChaptersThatMovedKeepTheirPlaceAndFailure() throws {
        let item = title()
        let jobs = [("2", nil), ("3", "Broken"), ("4", nil)].map {
            Downloads.Job(book: item.book, chapter: chapter(item, $0.0), failure: $0.1)
        }
        let file = folder.appending(path: "queue.json")
        try JSONEncoder().encode(jobs).write(to: file)
        let downloads = Downloads(file: file)
        library.downloads = downloads
        answer(item, relisted(item, moving: ["2", "3"]))
        let urls = ["/2-new", "/3-new", "/4"]
        #expect(downloads.jobs.map(\.chapter.url) == urls)
        #expect(downloads.jobs.map(\.failure) == [nil, "Broken", nil])
        #expect(Downloads(file: file).jobs.map(\.chapter.url) == urls)
    }

    @Test(arguments: [true, false])
    func whatIsDownloadedAtTheNewAddressIsNotOverwritten(_ oldIsDownloaded: Bool) throws {
        let item = title()
        let old = chapter(item, "1"), new = moved(old)
        if oldIsDownloaded { try store(item, old, page: "old") }
        try store(item, new, page: "new")
        let downloads = queue()
        if !oldIsDownloaded { downloads.start(item, old, library: library) }
        answer(item, relisted(item, moving: ["1"]))
        #expect(page(item, new) == "new")
        #expect(downloads.keys.contains(Artwork.key(item.book, new)))
        if oldIsDownloaded {
            #expect(page(item, old) == "old")
            #expect(downloads.keys.contains(Artwork.key(item.book, old)))
        } else {
            #expect(downloads.jobs.map(\.chapter.url) == [old.url])
        }
    }

    /// A title with a chapter number in two versions, "Alpha" listed first.
    private func versions(_ groups: [String]) -> Listing {
        var item = title()
        item.chapters = groups.map { Chapter(url: "/" + $0, name: $0, chapterNumber: 1, scanlator: $0) }
        library.save(item)
        return item
    }

    @Test func ofSeveralCopiesTheOneOfTheSameGroupGivesItsDownload() throws {
        let item = versions(["Alpha", "Beta"])
        let alpha = item.chapters[0], beta = item.chapters[1]
        try store(item, alpha, page: "alpha")
        try store(item, beta, page: "beta")
        let downloads = queue()
        answer(item, [moved(beta)])
        #expect(page(item, moved(beta)) == "beta")
        #expect(page(item, alpha) == "alpha")
        #expect(downloads.keys.contains(Artwork.key(item.book, alpha)))
        #expect(!downloads.keys.contains(Artwork.key(item.book, beta)))
    }

    @Test func aNewGroupListedFirstDoesNotTakeTheDownloadOfAnotherGroupsNewAddress() throws {
        let item = versions(["Alpha"])
        let alpha = item.chapters[0]
        let added = Chapter(url: "/Beta", name: "Beta", chapterNumber: 1, scanlator: "Beta")
        try store(item, alpha)
        created.append(place(item, added))
        let downloads = queue()
        answer(item, [added, moved(alpha)])
        #expect(downloads.keys.contains(Artwork.key(item.book, moved(alpha))))
        #expect(!downloads.keys.contains(Artwork.key(item.book, added)))
    }

    @Test func aChapterStagedForDeletionIsStillDeletedAfterItMoved() async throws {
        rules.deleteRead = 0
        let item = title()
        let old = chapter(item, "1"), new = moved(old)
        library.mark(item, old, read: true)
        try store(item, old)
        let downloads = queue()
        library.finished(item, [old])
        answer(item, relisted(item, moving: ["1"]))
        #expect(downloads.keys.contains(Artwork.key(item.book, new)))
        library.deleteFinished()
        for _ in 0..<500 where downloads.keys.contains(Artwork.key(item.book, new)) { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!downloads.keys.contains(Artwork.key(item.book, new)))
        #expect(!FileManager.default.fileExists(atPath: place(item, new).path))
    }

    @Test func aTitleThatCannotBeSavedKeepsItsDownloadsAtTheOldAddresses() throws {
        let item = title()
        let old = chapter(item, "1")
        try store(item, old)
        let downloads = queue()
        downloads.start(item, chapter(item, "2"), library: library)
        // A directory in the file's place makes every write of it fail.
        let saved = folder.appending(path: "library/" + item.id + ".json")
        try FileManager.default.removeItem(at: saved)
        try FileManager.default.createDirectory(at: saved, withIntermediateDirectories: false)
        answer(item, relisted(item, moving: ["1", "2"]))
        #expect(downloads.keys.contains(Artwork.key(item.book, old)))
        #expect(!downloads.keys.contains(Artwork.key(item.book, moved(old))))
        #expect(page(item, old) == "page")
        #expect(downloads.jobs.map(\.chapter.url) == ["/2"])
    }
}
