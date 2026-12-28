import Foundation
import SaikouRuntime
import Testing
import UserNotifications
@testable import Saikou

/// Notifications and the place a tap leads to are shared, hence one at a time.
@MainActor @Suite(.serialized)
final class NotificationTests {
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private let shared = Notices.shared.library
    private let library: Library
    private let item: Listing

    init() {
        library = Library(folder: folder)
        library.downloadRules = { DownloadRules() }
        let book = Book(source: .restored(id: 1, name: "Test"), manga: Manga(url: "/" + UUID().uuidString, title: "Test"))
        item = Listing(book: book, chapters: ["3", "2", "1"].map { Chapter(url: "/" + $0, name: $0) }, added: .now)
        library.save(item)
        Notices.shared.library = library
        _ = Route.shared.take()
    }

    isolated deinit {
        Notices.shared.library = shared
        _ = Route.shared.take()
        try? FileManager.default.removeItem(at: folder)
    }

    @Test(arguments: [
        ([-1.0], "1 new chapter"),
        ([-1, -1], "2 new chapters"),
        ([10.5], "Chapter 10.5"),
        ([3, 3], "Chapter 3 and 1 more"),
        ([5, 4, 3, 2, 1], "Chapters 1, 2, 3, 4, 5"),
        ([7, 6, 5, 4, 3, 2, 1], "Chapters 1, 2, 3, 4, 5 and 2 more"),
        ([2, 1.125], "Chapters 1.12, 2"),
    ])
    func theNotificationNamesTheChapterNumbers(numbers: [Double], text: String) {
        #expect(Notices.describe(numbers.map { Chapter(url: "/\($0)", name: "", chapterNumber: $0) }) == text)
    }

    private func open(_ kind: String, _ action: String = UNNotificationDefaultActionIdentifier) -> Route.Place? {
        Notices.shared.open(kind, action, item.id, ["/3", "/2"])
        return Route.shared.take()
    }

    @Test func tappingNewChaptersOpensTheNewestInTheReader() {
        guard case .reader(let link) = open("chapters") else { Issue.record("Expected the reader"); return }
        #expect(link.book.id == item.id)
        #expect(link.chapter.url == "/3")
    }

    @Test func viewChaptersOpensTheTitle() {
        guard case .title(let book) = open("chapters", "VIEW") else { Issue.record("Expected the title"); return }
        #expect(book.id == item.id)
    }

    @Test func markAsReadMarksTheNewChaptersAndGoesNowhere() {
        let place = open("chapters", "MARK_READ")
        #expect(place.map { _ in true } == nil)
        #expect(item.chapters.map { library.position(item.book, $0)?.finished == true } == [true, true, false])
    }

    @Test func theOtherNotificationsLeadToTheirLists() {
        guard case .updates = open("summary") else { Issue.record("Expected Updates"); return }
        guard case .errors = open("errors") else { Issue.record("Expected the errors"); return }
        guard case .queue = open("downloads") else { Issue.record("Expected the queue"); return }
    }

    /// A title in the library with these chapters, by address and number.
    private func numbered(_ chapters: [(String, Double)]) -> Listing {
        let book = Book(source: .restored(id: 1, name: "Test"), manga: Manga(url: "/" + UUID().uuidString, title: "Test"))
        let item = Listing(book: book, chapters: chapters.map { Chapter(url: $0.0, name: $0.0, chapterNumber: $0.1) }, added: .now)
        library.save(item)
        return item
    }

    private func opened(_ item: Listing, _ url: String, _ number: Double) -> Route.Place? {
        Notices.shared.open("chapters", UNNotificationDefaultActionIdentifier, item.id, [url], [number])
        return Route.shared.take()
    }

    @Test func aChapterWithANewAddressIsFoundByItsNumber() {
        let item = numbered([("/3new", 3), ("/2new", 2)])
        guard case .reader(let link) = opened(item, "/2old", 2) else { Issue.record("Expected the reader"); return }
        #expect(link.chapter.url == "/2new")
    }

    @Test func theExactAddressGoesBeforeTheNumber() {
        let item = numbered([("/2a", 2), ("/2b", 2)])
        guard case .reader(let link) = opened(item, "/2b", 2) else { Issue.record("Expected the reader"); return }
        #expect(link.chapter.url == "/2b")
    }

    @Test func anUnnumberedChapterIsNotFoundByNumber() {
        let item = numbered([("/new", -1)])
        Notices.shared.open("chapters", "MARK_READ", item.id, ["/old"], [-1])
        #expect(library.position(item.book, item.chapters[0]) == nil)
        guard case .title = opened(item, "/old", -1) else { Issue.record("Expected the title"); return }
    }

    @Test func dismissingLeadsNowhere() {
        let place = open("summary", UNNotificationDismissActionIdentifier)
        #expect(place.map { _ in true } == nil)
    }
}
