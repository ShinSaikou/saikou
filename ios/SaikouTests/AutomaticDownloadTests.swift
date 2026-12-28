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
}
