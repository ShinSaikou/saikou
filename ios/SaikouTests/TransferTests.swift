import Foundation
import SaikouRuntime
import Testing
@testable import Saikou

private final class FixtureBundle {}

private actor MemoryStore: SyncStore {
    var files: [String: Data] = [:]
    var order: [String] = []
    func list() async throws -> Set<String> { Set(files.keys) }
    func get(_ path: String) async throws -> Data {
        guard let data = files[path] else { throw TransferError.gap }
        return data
    }
    func put(_ path: String, data: Data) async throws {
        guard files[path] == nil else { throw TransferError.busy }
        order.append(path)
        files[path] = data
    }
}

struct TransferTests {
    private func sample() throws -> LibraryImage {
        let file = try #require(Bundle(for: FixtureBundle.self).url(forResource: "format4", withExtension: "jsonl"))
        let doc = try SyncDocument(Gzip.transform(Data(contentsOf: file), compress: true))
        var image = LibraryImage()
        try doc.apply(to: &image, sources: [])
        return image
    }

    @Test func backupExportRoundTrip() async throws {
        let image = try sample()
        let bytes = try await image.backup()
        Attachment.record(bytes, named: "ios-library.tachibk")
        let path = URL.temporaryDirectory.appending(path: UUID().uuidString + ".tachibk")
        defer { try? FileManager.default.removeItem(at: path) }
        try bytes.write(to: path)
        let preview = try await RestorePreview.read(path, into: LibraryImage(), sources: [])
        #expect(preview.skipped == 0)
        let id = fileKey("9007199254740993\n/series/42")
        let book = try #require(preview.image.listings[id])
        #expect(book.book.title == "Edited title")
        #expect(book.viewer == 3)
        #expect(book.chapterDisplay.order == .number)
        #expect(book.categories == ["Dropped", "Reading"])
        #expect(book.tracks?.first?.remoteId == 4000000000)
        let chapter = try #require(book.chapters.first)
        #expect(chapter.chapterNumber == 7.5)
        #expect(preview.image.progress[id]?[chapter.url]?.page == 12)
        #expect(preview.image.progress[id]?[chapter.url]?.timeRead == 345000)
        #expect(book.android?.chapters[chapter.url]?.notes?[3]?.text == "Panel")
        let child = try #require(preview.image.categories[SyncCategory.key(for: "Dropped")])
        #expect(child.parent == SyncCategory.key(for: "Reading"))
    }

    @Test @MainActor func categoryEditsAreAtomicAndPersist() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = Library(folder: folder)
        try await library.commit(sample())
        let old = try #require(library.shelves.first { $0.name == "Reading" })
        let key = SyncCategory.key(for: "Active")
        try await library.change { image in
            try image.editCategory(old, name: "Active", parent: nil, clock: 1800000000000)
        }
        let reopened = Library(folder: folder)
        #expect(reopened.shelves.map(\.name) == ["Active", "Dropped"])
        #expect(reopened.shelves.last?.parent == key)
        #expect(reopened.favorites.first?.categories == ["Active", "Dropped"])
        let active = try #require(reopened.shelves.first)
        var image = try reopened.snapshot()
        #expect(throws: CategoryError.self) {
            try image.editCategory(nil, name: " active ", parent: nil, clock: 1800000000010)
        }
        try image.editCategory(active, name: nil, parent: nil, clock: 1800000000020)
        #expect(image.categories["9ab0"]?.parent == nil)
        #expect(image.listings.values.first?.android?.categoryKeys == ["9ab0"])
        #expect(image.listings.values.first?.added != nil)
    }

    @Test func migrationMatchesOnlyUniqueNumbers() throws {
        var image = try sample()
        let id = try #require(image.listings.keys.first)
        let target = Book(source: .restored(id: 55, name: "Test"), manga: Manga(url: "/new", title: "Test"))
        let chapter = Chapter(url: "/new/7", name: "Test", chapterNumber: 7.5)
        var destination = Listing(book: target, chapters: [chapter])
        try image.migrate(from: id, to: destination, keepOriginal: true, clock: 1800000000000)
        #expect(image.progress[target.id]?[chapter.url]?.page == 12)
        #expect(image.listings[id]?.added != nil)
        #expect(image.listings[target.id]?.tracks?.first?.remoteId == 4000000000)
        #expect(image.listings[target.id]?.android?.categoryKeys == ["9ab0", "c3f1"])
        image = try sample()
        destination.chapters.append(Chapter(url: "/new/7alt", name: "Alternate", chapterNumber: 7.5))
        try image.migrate(from: id, to: destination, keepOriginal: false, clock: 1800000000000)
        #expect(image.progress[target.id] == nil)
        #expect(image.listings[id]?.added == nil)
        #expect(image.listings[target.id]?.added != nil)
        #expect(image.progress[id]?.isEmpty == false)
    }

    @Test func upcomingUsesDistinctReleaseDays() {
        let calendar = Calendar(identifier: .gregorian)
        let today = calendar.startOfDay(for: Date.now)
        let book = Book(source: .restored(id: 1, name: "Test"), manga: Manga(url: "/series", title: "Test", status: 1))
        let chapters = [0, 0, -4, -11, -18].map { offset in
            Chapter(url: "/\(offset)", name: "Test", dateUpload: calendar.date(byAdding: .day, value: offset, to: today)!.millis)
        }
        let listing = Listing(book: book, chapters: chapters)
        #expect(listing.expectedRelease(now: today, calendar: calendar) == calendar.date(byAdding: .day, value: 4, to: today))
        #expect(UpdateRule.include.matches(true))
        #expect(!UpdateRule.exclude.matches(true))
    }

    @Test func androidFormat4() throws {
        let image = try sample()
        let id = fileKey("9007199254740993\n/series/42")
        let item = try #require(image.listings[id])
        #expect(item.book.title == "Edited title")
        #expect(item.categories == ["Dropped", "Reading"])
        #expect(item.chapters.map(\.chapterNumber) == [7.5])
        #expect(item.android?.chapters["/series/42/chapter/8"]?.deleted == 1600000000011)
        let position = try #require(image.progress[id]?["/series/42/chapter/7"])
        #expect(position.finished && position.page == 12)
        #expect(position.readModifiedAt == 1600000000019)
        #expect(position.visited?.millis == 1600000000012)
        #expect(position.timeRead == 345000)
        #expect(item.tracks?.first?.remoteId == 4000000000)
        #expect(item.tracks?.first?.private == true)
    }

    @Test func syncRoundTripAndNewerUnread() async throws {
        var image = try sample()
        let local = Listing(book: Book(filename: "local", title: "Not shared", pages: 2), chapters: [])
        image.listings[local.id] = local
        let store = MemoryStore()
        var a = SyncRun(store: store, sources: [], image: image, state: SyncState())
        try await a.sync(upload: true)
        let paths = await store.order
        #expect(paths.count == 2 && paths.last?.hasSuffix("done.json") == true)
        var b = SyncRun(store: store, sources: [], image: LibraryImage(), state: SyncState())
        try await b.sync(upload: false)
        #expect(b.image.listings.count == 1)
        let id = try #require(b.image.listings.keys.first)
        let url = "/series/42/chapter/7"
        #expect(b.image.progress[id]?[url]?.finished == true)
        #expect(b.image.listings[id]?.tracks == image.listings[id]?.tracks)
        #expect(b.image.listings[id]?.categories == image.listings[id]?.categories)
        a.image.progress[id]?[url]?.finished = false
        a.image.progress[id]?[url]?.readModifiedAt = 1700000000000
        try await a.sync(upload: true)
        try await a.sync(upload: true)
        let writes = await store.order
        #expect(writes.count == 3 && writes.last?.hasSuffix("/0-1.jsonl.gz") == true)
        // Keep the synthetic export and delta in the test result for Android codec checks.
        for path in writes where path.hasSuffix(".gz") {
            let file = try await store.get(path)
            Attachment.record(file, named: String(path.split(separator: "/").last ?? "rows.gz"))
        }
        try await b.sync(upload: false)
        #expect(b.image.progress[id]?[url]?.finished == false)
        #expect(b.image.progress[id]?[url]?.page == 12)
    }

    @Test func snapshotResumesAtCoveredSequence() async throws {
        let store = MemoryStore()
        let image = try sample()
        let item = try #require(image.listings.values.first)
        var buffer = try image.categoryRows()
        let title = try image.rows(for: item)
        buffer.counts.merge(title.counts, uniquingKeysWith: +)
        buffer.data.append(title.data)
        let snapshot = try buffer.compressed(device: "tablet", scope: [
            "kind": "snapshot", "generation": 2, "covers": ["tablet": 10],
        ])
        try await store.put(SyncRun.root + "snapshot-2-tablet.jsonl.gz", data: snapshot)
        let category = try #require(image.categories["c3f1"])
        var rename = RowBuffer()
        try rename.add("category", ["key": category.key, "name": "New", "order": 2, "flags": 0,
                                    "modifiedAt": 1800000000000])
        let segment = try rename.compressed(device: "tablet", scope: [
            "kind": "segment", "afterSeq": 10, "lastSeq": 11, "rawRows": 1,
        ])
        try await store.put(SyncRun.root + "devices/tablet/10-11.jsonl.gz", data: segment)
        var run = SyncRun(store: store, sources: [], image: LibraryImage(), state: SyncState())
        try await run.sync(upload: false)
        #expect(run.received == 2 && run.state.cursors["tablet"] == 11)
        #expect(run.image.listings[item.id]?.categories == ["Dropped", "New"])
    }

    @Test func refusesGapsAndIncompleteUploads() async throws {
        let store = MemoryStore()
        try await store.put(SyncRun.root + "devices/phone/full-first/done.json",
                            data: jsonBytes(["format": 4, "parts": 1, "lastSeq": 10]))
        var run = SyncRun(store: store, sources: [], image: try sample(), state: SyncState())
        await #expect(throws: TransferError.self) { try await run.sync(upload: true) }
        #expect(await store.order.count == 1)
        #expect(throws: TransferError.self) { try SyncDocument.check(["format": 5]) }
        #expect(throws: TransferError.self) { try Gzip.transform(Data([31, 139, 0])) }
    }

    @Test @MainActor func restoreAndReopenLibrary() async throws {
        // Protobuf with one title, one finished chapter, a category, history and a tracker.
        func int(_ n: Int) -> [UInt8] { n < 128 ? [UInt8(n)] : [UInt8(n & 127) | 128] + int(n >> 7) }
        func field(_ key: Int, _ value: [UInt8]) -> [UInt8] { int(8 * key + 2) + int(value.count) + value }
        func number(_ key: Int, _ value: Int) -> [UInt8] { int(8 * key) + int(value) }
        let chapter = field(1, [99]) + field(2, [67]) + number(4, 1) + number(6, 9)
        var title = number(1, 123) + field(2, [109]) + field(3, [77]) + number(13, 123456)
        title += field(16, chapter) + number(17, 7) + field(18, number(1, 2) + number(100, 4000000000))
        title += field(104, field(1, [99]) + number(2, 234567))
        let stores = field(106, field(1, Array("https://example.org/R/index.pb".utf8)))
        let bases = field(1, Array("https://EXAMPLE.org/R/".utf8)) + field(1, Array("https://example.org/legacy".utf8))
        let type = "eu.kanade.tachiyomi.data.backup.models.StringSetPreferenceValue"
        let value = field(1, Array(type.utf8)) + field(2, bases)
        let legacy = field(104, field(1, Array("extension_repos".utf8)) + field(2, value))
        let bytes = Data(field(1, title) + field(2, field(1, [65]) + number(2, 7)) + stores + legacy)
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let file = root.appending(path: "test.tachibk")
        let folder = root.appending(path: "library")
        defer { try? FileManager.default.removeItem(at: root) }
        let library = Library(folder: folder)
        for data in [bytes, try Gzip.transform(bytes, compress: true)] {
            try data.write(to: file)
            let preview = try await RestorePreview.read(file, into: library.snapshot(), sources: [])
            #expect(preview.titles == 1 && preview.chapters == 1 && preview.skipped == 0)
            #expect(preview.catalogs == ["https://example.org/R/index.pb", "https://example.org/legacy/repo.json"])
            try await library.commit(preview.image)
        }
        let reopened = Library(folder: folder)
        let item = try #require(reopened.favorites.first)
        #expect(item.categories == ["A"])
        #expect(item.tracks?.first?.remoteId == 4000000000)
        #expect(reopened.history.count == 1)
        #expect(reopened.history.first?.date.millis == 234567)
        let snapshot = try reopened.snapshot()
        let restored = try #require(item.chapters.first)
        #expect(reopened.position(item.book, restored)?.finished == true)
        reopened.mark(item, restored, read: false)
        await #expect(throws: TransferError.self) { try await reopened.commit(snapshot) }
        #expect(Library(folder: folder).position(item.book, restored)?.finished == false)
    }

    @Test func runtimeBackupSamples() async throws {
        let urls = Bundle(for: FixtureBundle.self).urls(forResourcesWithExtension: "tachibk", subdirectory: nil) ?? []
        for url in urls {
            let result = try await RestorePreview.read(url, into: LibraryImage(), sources: [])
            #expect(result.titles > 0 && result.chapters > 0 && result.skipped == 0)
            print("Backup sample restored \(result.titles) titles, \(result.chapters) chapters")
        }
    }

    @Test func webDAVRejectsInsecureOrEmbeddedCredentials() {
        for address in ["http://example.invalid", "https://user:password@example.invalid", "https://example.invalid/?password=foo"] {
            #expect(throws: TransferError.self) { try WebDAVStore(address: address, username: "", password: "") }
        }
        #expect(HTTP.form(["q": "A+B C"]) == "q=A%2BB%20C")
    }
}
