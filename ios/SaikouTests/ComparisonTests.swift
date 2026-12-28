import Foundation
import SaikouRuntime
import Testing
@testable import Saikou

struct ComparisonRowTests {
    /// Five chapters, `read` of them here; `answer` has the service at `remote`.
    private func row(read: Int, remote: Double, total: Int = 0, status: Int = 1, opened: Bool = true,
                     waiting: Double? = nil, numbered: Bool = true) -> Comparison {
        let track = Track(trackerId: 11, remoteId: 42, title: "Book", lastChapterRead: remote, totalChapters: total, status: status)
        return row(.listed(track), read: read, opened: opened, waiting: waiting, numbered: numbered)
    }

    private func row(_ answer: Comparison.Answer, read: Int, opened: Bool = true, waiting: Double? = nil,
                     numbered: Bool = true) -> Comparison {
        let chapters = (1...5).reversed().map { Chapter(url: "/\($0)", name: "\($0)", chapterNumber: numbered ? Double($0) : -1) }
        let item = Listing(book: Book(source: .restored(id: 1, name: "Test"), manga: Manga(url: "/book", title: "Book")),
                           chapters: chapters, added: .now)
        return Comparison(item, .mangabaka, Track(trackerId: 11, remoteId: 42, title: "Book"), answer, waiting: waiting) {
            Int($0.url.dropFirst())! <= read
                ? ReadingPosition(page: 0, count: 0, finished: true, visited: opened ? .now : nil) : nil
        }
    }

    @Test func theServiceIsAhead() {
        let row = row(read: 2, remote: 4)
        #expect(row.section == .remoteAhead && row.choices == [.nothing, .markRead, .setBack])
        #expect(row.marks.map(\.url).sorted() == ["/3", "/4"])
        #expect(row.read == 2 && row.remote == 4 && row.warnings.isEmpty)
    }

    @Test func theServiceIsPastTheLastChapter() {
        let row = row(read: 5, remote: 9)
        #expect(row.section == .remoteAhead && row.choices == [.nothing, .setBack] && row.marks.isEmpty)
    }

    @Test func theAppIsAhead() {
        let row = row(read: 4, remote: 2)
        #expect(row.section == .appAhead && row.choices == [.nothing, .update])
        #expect(row.target == 4 && !row.completes && row.warnings.isEmpty)
    }

    @Test func aWaitingUpdateCanBeKeptBack() {
        let row = row(read: 4, remote: 2, waiting: 4)
        #expect(row.choices == [.nothing, .update, .keep] && row.waiting == 4)
    }

    @Test func aWaitingUpdateTheServiceHasPassedIsNotOffered() {
        let row = row(read: 4, remote: 2, waiting: 2)
        #expect(row.choices == [.nothing, .update] && row.waiting == nil)
    }

    @Test func anUpdateStopsAtTheServiceCountAndWarns() {
        let row = row(read: 5, remote: 1, total: 3)
        #expect(row.target == 3 && row.completes)
        #expect(row.warnings == [.numbering])
    }

    @Test func rereadingAndMarkedByHandAreWarnedOf() {
        let row = row(read: 4, remote: 2, status: 6, opened: false)
        #expect(row.warnings == [.reread, .notOpened])
    }

    @Test func reachingTheTotalCompletes() {
        #expect(row(read: 5, remote: 2, total: 5).completes)
        #expect(!row(read: 4, remote: 2, total: 5).completes)
    }

    @Test(arguments: [(2, 2.0, 0), (2, 2.5, 0), (0, 0.0, 0), (5, 3.0, 3), (5, 4.0, 3), (5, 5.0, 3)])
    func whenBothAgreeThereIsNoRow(_ read: Int, _ remote: Double, _ total: Int) {
        let row = row(read: read, remote: remote, total: total)
        #expect(row.section == nil && row.choices.isEmpty && row.warnings.isEmpty)
    }

    @Test func chaptersWithoutNumbersAreUnclear() {
        #expect(row(read: 0, remote: 3, numbered: false).section == .unclear)
        #expect(row(read: 0, remote: 0, numbered: false).section == nil)
    }

    @Test func unlistedGoneAndFailed() {
        let unlisted = row(.unlisted(total: 8), read: 2, waiting: 2)
        #expect(unlisted.section == .unlisted && unlisted.choices == [.nothing, .addBack, .unlink])
        #expect(unlisted.total == 8 && unlisted.waiting == 2)
        let gone = row(.gone, read: 2)
        #expect(gone.section == .unlisted && gone.choices == [.nothing, .unlink])
        let failed = row(.failed("No"), read: 2)
        #expect(failed.section == .unclear && failed.choices.isEmpty)
    }
}

@MainActor
struct ComparisonApplyTests {
    private let shelf = Shelf()
    private var library: Library { shelf.library }
    private var remote: FakeTracker { shelf.remote }

    private func compared() async throws -> Comparison {
        try #require(try await library.compare(.mangabaka) { _, _ in }.first)
    }

    @Test func comparingReadsTheServiceEntry() async throws {
        defer { shelf.cleanUp() }
        shelf.follow(1)
        remote.entry?["progress_chapter"] = 4.0
        let row = try await compared()
        #expect(row.section == .remoteAhead && row.remote == 4)
        remote.entry = nil
        #expect(try await compared().choices == [.nothing, .addBack, .unlink])
        remote.failure = 404
        #expect(try await compared().choices == [.nothing, .unlink])
        remote.failure = 500
        #expect(try await compared().section == .unclear)
        remote.failure = 403
        await #expect(throws: TransferError.self) { try await compared() }
        #expect(remote.writes.isEmpty)
    }

    @Test func anAnswerAboutAnEntryNoLongerFollowedIsNotShown() async throws {
        defer { shelf.cleanUp() }
        shelf.follow(1)
        let gate = Gate()
        let held = remote.api(holding: gate) { url, _ in url.path.contains("/series/") }
        library.trackers.api = { _ in held }
        let comparing = Task { try await library.compare(.mangabaka) { _, _ in }.map(\.track.remoteId) }
        try await until { gate.reached }
        library.setTrack(Track(trackerId: 11, remoteId: 43, title: "Other"), for: .mangabaka, on: shelf.now)
        gate.open()
        #expect(try await comparing.value.isEmpty)
    }

    @Test func markingAsReadTakesTheAppThere() async throws {
        defer { shelf.cleanUp() }
        shelf.follow(4)
        shelf.read([1, 2])
        let row = try await compared()
        #expect(try await library.apply(.markRead, to: row) == .done(marked: 2))
        #expect((1...5).map { library.position(shelf.item.book, shelf.chapter($0))?.finished == true } == [true, true, true, true, false])
        #expect(remote.writes.isEmpty)
    }

    private func changeChapters(_ change: ([Chapter]) -> [Chapter]) {
        var item = shelf.now
        item.chapters = change(item.chapters)
        library.save(item)
    }

    @Test func aRenamedChapterIsStillMarkedAsRead() async throws {
        defer { shelf.cleanUp() }
        shelf.follow(4)
        shelf.read([1, 2])
        let row = try await compared()
        changeChapters { $0.map { Chapter(url: $0.url, name: "New \($0.name)", chapterNumber: $0.chapterNumber) } }
        #expect(try await library.apply(.markRead, to: row) == .done(marked: 2))
        #expect((1...5).map { library.position(shelf.item.book, shelf.chapter($0))?.finished == true } == [true, true, true, true, false])
    }

    @Test func nothingIsMarkedWhenOneOfTheChaptersIsGone() async throws {
        defer { shelf.cleanUp() }
        shelf.follow(4)
        shelf.read([1, 2])
        let row = try await compared()
        changeChapters { $0.filter { $0.url != "/4" } }
        #expect(try await library.apply(.markRead, to: row) == .changed)
        #expect(library.position(shelf.item.book, shelf.chapter(3))?.finished != true)
        #expect(shelf.track?.lastChapterRead == 4 && remote.writes.isEmpty)
    }

    /// Applies an update to chapter 3 and reads chapter 4 while the request that `fits` is held.
    private func updateWhileChapterFourIsRead(waiting: Bool, serviceAt: Double,
                                              holding fits: @escaping @Sendable (URL, String) -> Bool) async throws {
        shelf.follow(1)
        shelf.read([1, 2, 3])
        remote.ready = false
        if waiting { library.advanceTracks(shelf.item.id, chapter: 3) }
        let row = try await compared()
        remote.entry?["progress_chapter"] = serviceAt
        let gate = Gate()
        let held = remote.api(holding: gate, fits)
        library.trackers.api = { _ in held }
        let applying = Task { try await library.apply(.update, to: row) }
        try await until { gate.reached }
        library.advanceTracks(shelf.item.id, chapter: 4)
        gate.open()
        #expect(try await applying.value == .done())
    }

    @Test(arguments: [false, true])
    func aChapterReadWhileAnUpdateIsSavedStaysQueued(waiting: Bool) async throws {
        defer { shelf.cleanUp() }
        try await updateWhileChapterFourIsRead(waiting: waiting, serviceAt: 1) { _, method in method == "PUT" }
        #expect(remote.progress == 3 && shelf.track?.lastChapterRead == 3 && shelf.waiting == 4)
    }

    @Test func aChapterReadWhileTheServiceAlreadyHasTheUpdateStaysQueued() async throws {
        defer { shelf.cleanUp() }
        try await updateWhileChapterFourIsRead(waiting: true, serviceAt: 3) { url, _ in url.path.contains("/series/") }
        #expect(remote.writes.isEmpty && shelf.track?.lastChapterRead == 3 && shelf.waiting == 4)
    }

    @Test(arguments: [(Comparison.Choice.update, 1.0, 3.0), (.setBack, 5.0, 3.0)])
    func theServiceIsBroughtToTheChapterReadHere(_ choice: Comparison.Choice, _ before: Double, _ after: Double) async throws {
        defer { shelf.cleanUp() }
        shelf.follow(before)
        shelf.read([1, 2, 3])
        remote.ready = false
        library.advanceTracks(shelf.item.id, chapter: 3)
        let row = try await compared()
        #expect(try await library.apply(choice, to: row) == .done())
        #expect(remote.progress == after && shelf.track?.lastChapterRead == after)
        #expect(library.queued == 0)
    }

    @Test func keepingDropsTheWaitingUpdateOnly() async throws {
        defer { shelf.cleanUp() }
        shelf.follow(1)
        shelf.read([1, 2, 3])
        remote.ready = false
        library.advanceTracks(shelf.item.id, chapter: 3)
        let row = try await compared()
        #expect(try await library.apply(.keep, to: row) == .done())
        #expect(library.queued == 0 && remote.writes.isEmpty && remote.progress == 1)
    }

    @Test func nothingChosenChangesNothing() async throws {
        defer { shelf.cleanUp() }
        shelf.follow(1)
        shelf.read([1, 2, 3])
        let row = try await compared()
        #expect(try await library.apply(.nothing, to: row) == .done())
        #expect(remote.writes.isEmpty && shelf.track?.lastChapterRead == 1)
    }

    @Test func addingBackPutsTheEntryOnTheListAtTheChapterReadHere() async throws {
        defer { shelf.cleanUp() }
        shelf.follow(5, status: 3)
        shelf.read([1, 2])
        remote.entry = nil
        let row = try await compared()
        #expect(try await library.apply(.addBack, to: row) == .done())
        #expect(remote.progress == 2 && remote.state == "paused" && shelf.track?.lastChapterRead == 2)
    }

    @Test(arguments: [nil, 404] as [Int?])
    func unlinkingAnEntryThatIsNotListed(_ failure: Int?) async throws {
        defer { shelf.cleanUp() }
        shelf.follow(1)
        remote.entry = nil
        remote.failure = failure
        let row = try await compared()
        #expect(try await library.apply(.unlink, to: row) == .done())
        #expect(shelf.track == nil && remote.writes.isEmpty)
    }

    @Test func aTitleReadFurtherSinceIsLeftAlone() async throws {
        defer { shelf.cleanUp() }
        shelf.follow(1)
        shelf.read([1, 2])
        let row = try await compared()
        shelf.read([3])
        #expect(try await library.apply(.update, to: row) == .changed)
        #expect(remote.writes.isEmpty)
    }

    @Test(arguments: [Comparison.Choice.update, .markRead, .addBack, .unlink])
    func anEntryChangedOnTheServiceSinceIsLeftAlone(_ choice: Comparison.Choice) async throws {
        defer { shelf.cleanUp() }
        shelf.follow(choice == .update ? 1 : 4)
        shelf.read([1, 2])
        if choice == .addBack || choice == .unlink { remote.entry = nil }
        let row = try await compared()
        remote.entry = ["state": "reading", "progress_chapter": 5.0]
        #expect(try await library.apply(choice, to: row) == .changed)
        #expect(remote.writes.isEmpty && shelf.track != nil && shelf.track?.lastChapterRead != 5)
    }

    @Test func anUnlinkedTitleIsLeftAlone() async throws {
        defer { shelf.cleanUp() }
        shelf.follow(1)
        shelf.read([1, 2])
        let row = try await compared()
        library.setTrack(nil, for: .mangabaka, on: shelf.now)
        #expect(try await library.apply(.update, to: row) == .changed)
        #expect(remote.writes.isEmpty)
    }

    @Test func aNumberTheServiceWillNotTakeIsReportedAsKept() async throws {
        defer { shelf.cleanUp() }
        shelf.read([1, 2, 3])
        library.setTrack(Track(trackerId: Service.mal.id, remoteId: 7, title: "Book", lastChapterRead: 1), for: .mal, on: shelf.now)
        library.trackers.api = { _ in
            TrackerAPI(service: .mal) { url, method, _ in
                let entry = #"{"status":"reading","num_chapters_read":1}"#
                let text = method == "PUT" ? entry : url.path.hasSuffix("/mangalist") ? #"{"data":[]}"# : #"{"id":7,"my_list_status":\#(entry)}"#
                return (Data(text.utf8), 200)
            }
        }
        let row = try #require(try await library.compare(.mal) { _, _ in }.first)
        #expect(try await library.apply(.update, to: row) == .kept(1))
    }
}
