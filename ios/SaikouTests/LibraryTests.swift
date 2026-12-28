import Foundation
import SaikouRuntime
import Testing
@testable import Saikou

@MainActor
struct LibraryTests {
    private let source = Source.restored(id: 1, name: "Test")

    private func temporaryFolder() -> URL { URL.temporaryDirectory.appending(path: UUID().uuidString) }

    private func listing(_ title: String, url: String? = nil, saved: Bool = false) -> Listing {
        Listing(book: Book(source: source, manga: Manga(url: url ?? "/" + title, title: title)),
                chapters: [Chapter(url: "/1", name: "One")], added: saved ? .now : nil)
    }

    /// A title that already has a category, chosen long enough ago for a new clock to differ.
    private func categorized() -> Listing {
        var item = listing("Series")
        item.categories = ["Reading"]
        item.android = AndroidMetadata(categoryClock: 1, categoryKeys: [SyncCategory.key(for: "Reading")])
        return item
    }

    @Test func addingStoresTheTitleWithItsCategories() throws {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        // Synced and renamed categories can have a key that the name no longer gives.
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stored = SyncCategory(key: "stored-key", name: "Reading", order: 0, flags: 0)
        try JSONEncoder().encode([stored.key: stored]).write(to: folder.appending(path: "categories.json"))
        var item = listing("Series")
        item.updates = ["/1": .now]
        let before = Date.now.millis
        Library(folder: folder).add(item, to: ["Reading", "Later"])

        let saved = try #require(Library(folder: folder).listings[item.id])
        #expect(saved.added != nil)
        let clock = try #require(saved.favoriteModifiedAt)
        #expect(clock >= before)
        #expect(saved.categories == ["Later", "Reading"])
        #expect(saved.android?.categoryKeys == ["stored-key", SyncCategory.key(for: "Later")].sorted())
        #expect(saved.android?.categoryClock == clock)
        #expect(saved.updates.isEmpty)
    }

    @Test func addingWithTheSameCategoriesKeepsTheirClock() throws {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = Library(folder: folder)
        let item = categorized()
        library.add(item, to: ["Reading"])
        let saved = try #require(library.listings[item.id])
        #expect(saved.added != nil)
        #expect(saved.android?.categoryClock == 1)
    }

    @Test func addingWithNoCategoriesClearsEarlierOnes() throws {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = Library(folder: folder)
        let item = categorized()
        library.add(item, to: [])
        let saved = try #require(library.listings[item.id])
        #expect(saved.categories == [])
        #expect(saved.android?.categoryKeys == [])
        #expect(try #require(saved.android?.categoryClock) > 1)
    }

    @Test func removingKeepsCategoriesAndReadingProgress() throws {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = Library(folder: folder)
        var item = categorized()
        item.added = .now
        item.favoriteModifiedAt = 1
        item.updates = ["/1": .now]
        #expect(library.save(item))
        library.record(item, item.chapters[0], page: 2, count: 5)
        library.remove(item)

        let restored = Library(folder: folder)
        let kept = try #require(restored.listings[item.id])
        #expect(kept.added == nil)
        #expect(try #require(kept.favoriteModifiedAt) > 1)
        #expect(kept.updates.isEmpty)
        #expect(kept.categories == ["Reading"])
        #expect(kept.android?.categoryClock == 1)
        #expect(restored.position(item.book, item.chapters[0])?.page == 2)
    }

    @Test func removingAnUnsavedTitleWritesNothing() {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = Library(folder: folder)
        library.remove(listing("Series", saved: true))
        #expect(library.listings.isEmpty)
        #expect(Library(folder: folder).listings.isEmpty)
    }

    @Test func duplicatesAreLibraryTitlesContainingThisName() {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = Library(folder: folder)
        let same = listing("HARBOR LIGHTS", url: "/same", saved: true)
        let longer = listing("Harbor Lights: Deluxe", saved: true)
        let own = listing("Harbor Lights", url: "/own", saved: true)
        for item in [same, longer, own, listing("Harbor Lights", url: "/unsaved"), listing("Harbor", saved: true)] {
            #expect(library.save(item))
        }
        let typed = listing("  harbor lights \n", url: "/own")
        #expect(Set(library.duplicates(of: typed).map(\.id)) == [same.id, longer.id])
        #expect(library.duplicates(of: listing(" \n ", url: "/blank")).isEmpty)
    }

    @Test(arguments: ["https://example.org", "https://example.org/series/1?page=2"])
    func websiteAcceptsHTTPSWithAHost(address: String) {
        #expect(URL(website: address)?.absoluteString == address)
    }

    @Test(arguments: ["http://example.org", "https://", "https:///series", "/series", "example.org",
                      "https://reader@example.org", "https://reader:secret@example.org", "https://:secret@example.org"])
    func websiteRefusesOtherAddresses(address: String) {
        #expect(URL(website: address) == nil)
    }
}
