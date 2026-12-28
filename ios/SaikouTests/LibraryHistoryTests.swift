import Foundation
@testable import SaikouRuntime
import Testing
@testable import Saikou

private actor Checker: ChapterProvider {
    var broken: Set<String>
    var asked: [String] = []
    init(broken: Set<String> = []) { self.broken = broken }
    func repair() { broken = [] }
    func sources() -> [Source] { [.restored(id: 1, name: "Test"), .restored(id: 2, name: "Alpha")] }
    func mangaUpdate(_ params: MangaUpdateParams) throws -> MangaUpdate {
        asked.append(params.manga.url)
        if broken.contains(params.manga.url) { throw URLError(.badServerResponse) }
        return MangaUpdate(manga: params.manga, chapters: params.chapters ?? [])
    }
}

@MainActor
@Suite(SharedUpdateMarks())
struct LibraryHistoryTests {
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)

    private func cleanUp() {
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.removeItem(at: folder.appendingPathExtension("failures"))
    }

    /// Chapters are listed newest first, as sources give them.
    private func title(_ name: String, source: Int64 = 1, added: Date? = .now) -> Listing {
        let book = Book(source: .restored(id: source, name: source == 1 ? "Test" : "Alpha"),
                        manga: Manga(url: "/" + name, title: name))
        return Listing(book: book, chapters: ["3", "2", "1"].map { Chapter(url: "/" + $0, name: $0) }, added: added)
    }

    private func visit(_ seconds: Double, finished: Bool = false) -> ReadingPosition {
        ReadingPosition(page: 1, count: 5, finished: finished, visited: Date(timeIntervalSince1970: seconds))
    }

    @Test func historyHasOneRowPerTitleAtTheChapterReadLast() throws {
        defer { cleanUp() }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let items = [title("Alpha"), title("Test"), title("Unread")]
        let positions = [["/1": visit(300), "/3": visit(100)], ["/2": visit(200)],
                         ["/1": ReadingPosition(page: 0, count: 0, finished: true)]]
        for (item, values) in zip(items, positions) {
            try JSONEncoder().encode(item).write(to: folder.appending(path: item.id + ".json"))
            try JSONEncoder().encode(values).write(to: folder.appending(path: "read-" + item.id + ".json"))
        }
        let library = Library(folder: folder)
        #expect(library.history.map { "\($0.book.title) \($0.chapter.name)" } == ["Alpha 1", "Test 2"])
        #expect(library.started(items[2]))

        library.forgetHistory(of: [items[0].id, items[2].id])
        let restored = Library(folder: folder)
        #expect(restored.history.map(\.book.title) == ["Test"])
        #expect(restored.position(items[2].book, items[2].chapters[2])?.finished == true)
        #expect(restored.position(items[0].book, items[0].chapters[2])?.page == 1)
    }

    @Test func updatesCoverThreeMonthsOfTheLibraryInSourceOrder() {
        defer { cleanUp() }
        let library = Library(folder: folder)
        let now = Date(timeIntervalSince1970: 1_780_000_000)
        let day: TimeInterval = 86_400
        var alpha = title("Alpha")
        alpha.updates = ["/1": now - day, "/3": now - day, "/2": now - 100 * day]
        var test = title("Test")
        test.updates = ["/2": now - 2 * day, "/1": now - 80 * day]
        var gone = title("Gone", added: nil)
        gone.updates = ["/1": now]
        for item in [alpha, test, gone] { library.save(item) }
        func rows(limit: Int = 500) -> [String] {
            library.updates(limit: limit, now: now).map { "\($0.book.title) \($0.chapter.name)" }
        }
        #expect(rows() == ["Alpha 3", "Alpha 1", "Test 2", "Test 1"])
        #expect(rows(limit: 3) == ["Alpha 3", "Alpha 1", "Test 2"])
    }

    @Test func resumingGoesOnToTheNextChapterOnceFinished() {
        defer { cleanUp() }
        let library = Library(folder: folder)
        let item = title("Test")
        let (newest, middle, oldest) = (item.chapters[0], item.chapters[1], item.chapters[2])
        #expect(!library.started(item))
        library.record(item, oldest, page: 1, count: 5)
        #expect(library.started(item))
        #expect(library.resume(item, from: oldest)?.url == oldest.url)
        library.record(item, oldest, page: 4, count: 5)
        #expect(library.resume(item, from: oldest)?.url == middle.url)
        library.mark(item, newest, read: true)
        #expect(library.resume(item, from: newest) == nil)
    }

    @Test func markingAndBookmarkingManyChaptersPersists() {
        defer { cleanUp() }
        let library = Library(folder: folder)
        let item = title("Test")
        library.record(item, item.chapters[2], page: 2, count: 5)
        library.mark(item, item.chapters, read: true)
        library.bookmark(item, Array(item.chapters.prefix(2)), true)
        var restored = Library(folder: folder)
        #expect(restored.unread(item) == 0)
        #expect(item.chapters.map { restored.bookmarked(item, $0) } == [true, true, false])
        // Unread also drops the page a chapter was left at.
        restored.mark(item, item.chapters, read: false)
        restored.bookmark(item, item.chapters, false)
        restored = Library(folder: folder)
        #expect(restored.unread(item) == 3)
        #expect(item.chapters.allSatisfy { restored.position(item.book, $0)?.page == 0 })
        #expect(!item.chapters.contains { restored.bookmarked(item, $0) })
    }

    @Test func incognitoAddsNeitherPagesNorReadingTime() {
        defer { cleanUp() }
        let library = Library(folder: folder)
        let item = title("Test")
        library.record(item, item.chapters[0], page: 1, count: 5)
        let revision = library.revision
        library.incognito = true
        library.record(item, item.chapters[0], page: 3, count: 5)
        library.record(item, item.chapters[1], page: 1, count: 5)
        library.addReadingTime(item, item.chapters[0], milliseconds: 500)
        #expect(library.revision == revision)
        #expect(library.position(item.book, item.chapters[0])?.page == 1)
        #expect(library.position(item.book, item.chapters[1]) == nil)
    }

    @Test func failuresStayUntilALaterCheckWorksAndGroupBySource() async {
        defer { cleanUp() }
        let library = Library(folder: folder)
        library.updateRules = { UpdateRules() }
        let items = [title("b2"), title("a10"), title("a2"), title("other", source: 2), title("fine", source: 2)]
        for item in items { library.save(item) }
        let host = Checker(broken: ["/b2", "/a10", "/a2", "/other"])
        await library.refreshAll(host)

        let reopened = Library(folder: folder)
        #expect(reopened.failures == library.failures)
        #expect(reopened.failures.count == 4)
        #expect(reopened.updateErrors.map(\.source) == ["Alpha", "Test"])
        #expect(reopened.updateErrors.map { $0.items.map(\.listing.book.title) } == [["other"], ["a2", "a10", "b2"]])
        reopened.remove(items[3])
        #expect(reopened.updateErrors.map(\.source) == ["Test"])

        await host.repair()
        let before = await host.asked.count
        await reopened.refreshAll(host, only: [items[0].id, items[2].id])
        #expect(await host.asked.dropFirst(before).sorted() == ["/a2", "/b2"])
        #expect(reopened.refreshStatus?.total == 2)
        #expect(Library(folder: folder).updateErrors.flatMap(\.items).map(\.listing.book.title) == ["a10"])
    }
}
