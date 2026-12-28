import Foundation
import SaikouRuntime
import Testing
@testable import Saikou

/// No host is set, so nothing is fetched. The pause switch is shared, hence one at a time.
@MainActor @Suite(.serialized)
final class DownloadQueueTests {
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private let paused = UserDefaults.standard.object(forKey: "downloads.paused")
    private let library: Library
    private var file: URL { folder.appending(path: "queue.json") }

    init() {
        library = Library(folder: folder.appending(path: "library"))
        UserDefaults.standard.removeObject(forKey: "downloads.paused")
    }

    isolated deinit {
        UserDefaults.standard.set(paused, forKey: "downloads.paused")
        try? FileManager.default.removeItem(at: folder)
    }

    /// Chapters "8" down to "1", newest first. The url is new each run, so no file on the phone matches.
    private func listing() -> Listing {
        let book = Book(source: .restored(id: 1, name: "Test"), manga: Manga(url: "/" + UUID().uuidString, title: "Test"))
        return Listing(book: book, chapters: (1...8).reversed().map { Chapter(url: "/\($0)", name: "\($0)") })
    }

    private func names(_ downloads: Downloads) -> [String] { downloads.jobs.map(\.chapter.name) }

    @Test func picksTakeUnreadChaptersOldestFirst() {
        let downloads = Downloads(file: file)
        var item = listing()
        item.excludedScanlators = ["Beta"]
        item.chapters[5].scanlator = "Beta"  // "3"
        library.save(item)
        library.mark(item, item.chapters[7], read: true)  // "1"
        library.bookmark(item, [item.chapters[7], item.chapters[0]], true)

        downloads.start(item, .next(1), library: library)
        #expect(names(downloads) == ["2"])
        downloads.clearQueue()
        downloads.start(item, .next(3), library: library)
        #expect(names(downloads) == ["2", "4", "5"])
        downloads.clearQueue()
        // A bookmark counts even on a read chapter.
        downloads.start(item, .bookmarked, library: library)
        #expect(names(downloads) == ["1", "8"])
        downloads.start(item, .unread, library: library)
        #expect(names(downloads) == ["1", "8", "2", "4", "5", "6", "7"])
    }

    @Test func chaptersAlreadyOnThePhoneAreLeftOut() throws {
        let item = listing()
        let key = Artwork.key(item.book, item.chapters[7])
        try FileManager.default.createDirectory(at: Artwork.downloads, withIntermediateDirectories: true)
        let kept = Artwork.downloads.appending(path: key)
        try Data().write(to: kept)
        defer { try? FileManager.default.removeItem(at: kept) }
        let downloads = Downloads(file: file)
        #expect(downloads.counts[item.id] == 1)
        downloads.start(item, .next(2), library: library)
        #expect(names(downloads) == ["2", "3"])
        downloads.start(item, item.chapters[7], library: library)
        #expect(names(downloads) == ["2", "3"])
    }

    @Test func theQueueAndThePauseSurviveARestart() {
        let downloads = Downloads(file: file)
        let item = listing()
        downloads.start(item, .next(3), library: library)
        // Queued chapters aren't "next" any more, so asking again takes the three after them.
        downloads.start(item, .next(3), library: library)
        downloads.start(Listing(book: Book(filename: "a", title: "A", pages: 1), chapters: []),
                        Chapter(url: "/1", name: "local"), library: library)
        #expect(names(downloads) == ["1", "2", "3", "4", "5", "6"])
        // A queued title is saved, so it is there after a restart.
        #expect(library.listings[item.id] != nil)
        downloads.paused = true
        let restored = Downloads(file: file)
        #expect(restored.paused)
        #expect(names(restored) == ["1", "2", "3", "4", "5", "6"])
        #expect(!restored.running)

        restored.cancel(restored.jobs[1].id)
        #expect(names(Downloads(file: file)) == ["1", "3", "4", "5", "6"])
        restored.startNow(restored.jobs[1].id)
        #expect(names(restored) == ["3", "1", "4", "5", "6"])
        #expect(!restored.paused && !Downloads(file: file).paused)
        restored.clearQueue()
        #expect(restored.jobs.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func failedDownloadsAreTriedAgain() throws {
        let item = listing()
        let jobs = [1, 2].map { Downloads.Job(book: item.book, chapter: item.chapters[8 - $0], failure: $0 == 1 ? "Broken" : nil) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(jobs).write(to: file)
        let downloads = Downloads(file: file)
        #expect(downloads.jobs.map(\.failure) == ["Broken", nil])
        // Asking for a failed one again queues it afresh, at the end.
        downloads.start(item, item.chapters[7], library: library)
        #expect(names(downloads) == ["2", "1"])
        #expect(downloads.jobs.allSatisfy { $0.failure == nil })

        try JSONEncoder().encode(jobs).write(to: file)
        let again = Downloads(file: file)
        again.retryFailed()
        #expect(again.jobs.allSatisfy { $0.failure == nil })
        #expect(Downloads(file: file).jobs.map(\.failure) == [nil, nil])
    }
}
