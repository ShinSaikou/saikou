import Foundation
import SaikouRuntime
import Testing
@testable import Saikou

/// Titles for `LibraryUITests`: two in the library with a name like that of a third, which is not in
/// it and shows first in History. Two categories.
struct LibrarySeed {
    static let title = "Harbor Lights"
    static let categories = ["Reading", "Finished"]

    // Synchronous, and writes its own files: other seeds write to the same folder, so the folder swap
    // behind `Library.change` could drop theirs.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SAIKOU_SEED_READER"] == "1"))
    @MainActor func seed() throws {
        let folder = URL.applicationSupportDirectory.appending(path: "Library-v1")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "categories.json")
        var shelves: [String: SyncCategory] = [:]
        if let data = try? Data(contentsOf: file) {
            shelves = try JSONDecoder().decode([String: SyncCategory].self, from: data)
        }
        for name in Self.categories where !shelves.values.contains(where: { $0.active && $0.name == name }) {
            let key = SyncCategory.key(for: name)
            shelves[key] = SyncCategory(key: key, name: name, order: Int64(shelves.count), flags: 0,
                                        restoredAt: Date.now.millis)
        }
        try JSONEncoder().encode(shelves).write(to: file, options: .atomic)

        let library = Library()
        func item(_ source: Int64, _ title: String, saved: Bool) -> Listing {
            let manga = Manga(url: "/library\(source)", title: title)
            let chapters = [Chapter(url: "/library\(source)/1", name: "Chapter 1", chapterNumber: 1)]
            return Listing(book: Book(source: .restored(id: source, name: "Test \(source)"), manga: manga),
                           chapters: chapters, added: saved ? .now : nil, checked: .now)
        }
        #expect(library.save(item(1001, Self.title, saved: true)))
        #expect(library.save(item(1002, Self.title + ": Deluxe", saved: true)))
        let unsaved = item(1003, Self.title, saved: false)
        #expect(library.save(unsaved))
        library.record(unsaved, unsaved.chapters[0], page: 1, count: 5)
    }
}
