import Foundation
import SaikouRuntime
import Testing
@testable import Saikou

@MainActor
struct ShelfDisplayTests {
    @Test func olderStoredDisplayKeepsItsChoicesAndTurnsSwitchesIntoRules() throws {
        let old = Data(#"{"layout":"List","columns":3,"sort":"Date added","descending":true,"unread":true,"offline":true,"tracked":false,"local":false,"showDownloads":true}"#.utf8)
        let display = try JSONDecoder().decode(LibraryDisplay.self, from: old)
        #expect(display.layout == .list && display.columns == 3)
        #expect(display.sort == .added && display.descending)
        #expect(display.rules == [.unread: .include, .downloaded: .include])
        #expect(display.showDownloads && display.showUnread && display.showCategories)
        #expect(try JSONDecoder().decode(LibraryDisplay.self, from: Data("{}".utf8)) == LibraryDisplay())
    }

    @Test func displayRoundTrips() throws {
        var display = LibraryDisplay(layout: .covers, sort: .random, descending: true)
        display.seed = 42
        display[.completed] = .exclude
        display[.tracked] = .include
        display.showCounts = true
        #expect(try JSONDecoder().decode(LibraryDisplay.self, from: JSONEncoder().encode(display)) == display)
        display[.completed] = .any
        display[.tracked] = .any
        #expect(!display.filtered)
    }

    @Test func choosingTheSameKeyTurnsItRoundAndAnotherKeepsTheDirection() {
        var display = LibraryDisplay()
        display.sort(by: .title)
        #expect(display.descending)
        display.sort(by: .unread)
        #expect(display.sort == .unread && display.descending)
        display.sort(by: .random)
        #expect(display.sort == .random && display.seed > 0)
        let seed = display.seed
        display.sort(by: .random)
        #expect(display.seed != seed && display.descending)
    }

    private func titles(_ display: LibraryDisplay, _ items: [Listing], _ library: Library) -> [String] {
        display.books(items, library: library, downloads: Downloads(), search: "", downloadedOnly: false).map(\.title)
    }

    private func item(_ title: String, status: Int = 0) -> Listing {
        var manga = Manga(url: "/" + title, title: title)
        manga.status = status
        return Listing(book: Book(source: .restored(id: 1, name: "Test"), manga: manga),
                       chapters: [Chapter(url: "/1", name: "One")], added: .now)
    }

    @Test func randomOrderDependsOnlyOnTheSeed() {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = Library(folder: folder)
        let items = (1...12).map { item("Test \($0)") }
        var display = LibraryDisplay(sort: .random)
        display.seed = 1
        let first = titles(display, items, library)
        #expect(titles(display, items.reversed(), library) == first)
        display.seed = 2
        let second = titles(display, items, library)
        #expect(second != first)
        #expect(second.sorted() == first.sorted())
    }

    @Test func filtersIncludeAndExclude() {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = Library(folder: folder)
        let started = item("Started"), done = item("Done", status: 2)
        var marked = item("Marked"), tracked = item("Tracked")
        marked.android = AndroidMetadata(chapters: ["/1": ChapterMetadata(bookmark: true)])
        tracked.tracks = [Track(trackerId: 1, remoteId: 1, title: "Tracked")]
        let file = Listing(book: Book(filename: "test.cbz", title: "File", pages: 1),
                           chapters: [.local(filename: "test.cbz", title: "File")], added: .now)
        library.record(started, started.chapters[0], page: 1, count: 5)
        let items = [started, done, marked, tracked, file]
        let all = Set(items.map(\.book.title))
        for (filter, title) in [(ShelfFilter.started, "Started"), (.completed, "Done"), (.bookmarked, "Marked"),
                                (.tracked, "Tracked"), (.downloaded, "File")] {
            var display = LibraryDisplay()
            display[filter] = .include
            #expect(titles(display, items, library) == [title], "\(filter)")
            display[filter] = .exclude
            #expect(Set(titles(display, items, library)) == all.subtracting([title]), "\(filter)")
        }
        // Rules add up.
        var display = LibraryDisplay()
        display[.completed] = .exclude
        display[.tracked] = .exclude
        display[.started] = .exclude
        #expect(titles(display, items, library) == ["File", "Marked"])
    }
}
