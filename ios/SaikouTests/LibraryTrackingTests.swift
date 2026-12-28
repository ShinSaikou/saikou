import Foundation
import SaikouRuntime
import Testing
@testable import Saikou

/// One MangaBaka entry kept in memory, and how the library is set to reach it.
final class FakeTracker: @unchecked Sendable {
    var entry: Object?
    var total = 0
    /// Answers every request with this status.
    var failure: Int?
    /// Takes this many writes and refuses the ones after them.
    var writesTaken: Int?
    var writes: [String] = []
    var ready = true
    var automatic = true
    var marked = MarkedChapters.always

    var progress: Double? { entry?["progress_chapter"] as? Double }
    var state: String? { entry?.string("state") }

    func answer(_ url: URL, _ method: String, _ data: Data?) throws -> (Data, Int) {
        if method != "GET" { writes.append(method) }
        if let failure { return (Data("{}".utf8), failure) }
        if method != "GET", let writesTaken, writes.count > writesTaken { return (Data("{}".utf8), 500) }
        if url.path.contains("/series/") {
            return (try jsonBytes(["data": ["id": 42, "title": "Book", "total_chapters": total] as Object]), 200)
        }
        switch method {
        case "GET": return try entry.map { (try jsonBytes(["data": $0]), 200) } ?? (Data("{}".utf8), 404)
        case "DELETE": entry = nil
        case "PUT" where entry == nil: return (Data("{}".utf8), 404)
        default: entry = try jsonObject(data ?? Data())
        }
        return (Data("true".utf8), 200)
    }

    var api: TrackerAPI { TrackerAPI(service: .mangabaka) { try self.answer($0, $1, $2) } }

    /// Holds the first request that `fits` at the gate, and then answers it with `status` if there is one.
    func api(holding gate: Gate, answering status: Int? = nil,
             _ fits: @escaping @Sendable (URL, String) -> Bool) -> TrackerAPI {
        TrackerAPI(service: .mangabaka) { url, method, data in
            if try await gate.hold(fits(url, method)), let status { return (Data("{}".utf8), status) }
            return try self.answer(url, method, data)
        }
    }
}

/// Waits for what another task is to bring about.
func until(isolation: isolated (any Actor)? = #isolation, _ done: () -> Bool) async throws {
    let deadline = Date.now.addingTimeInterval(30)
    while !done() {
        try #require(Date.now < deadline, "Waited too long")
        try await Task.sleep(for: .milliseconds(5))
    }
}

/// Keeps one request waiting until the test lets it go on.
final class Gate: @unchecked Sendable {
    private let lock = NSLock()
    private var held = false, opened = false

    var reached: Bool { lock.withLock { held } }
    func open() { lock.withLock { opened = true } }

    /// True for the one request that was held.
    func hold(_ fits: Bool) async throws -> Bool {
        let first = lock.withLock {
            guard fits, !held else { return false }
            held = true
            return true
        }
        if first { try await until { lock.withLock { opened } } }
        return first
    }
}

/// An entry on MyAnimeList or AniList, kept in memory.
final class WholeChapterTracker: @unchecked Sendable {
    let service: Service
    var progress: Int
    var sent: [Int] = []

    init(_ service: Service, progress: Int) { (self.service, self.progress) = (service, progress) }

    var api: TrackerAPI {
        TrackerAPI(service: service) { _, method, data in
            let body = String(decoding: data ?? Data(), as: UTF8.self)
            let text: String
            if self.service == .mal {
                if method == "PUT" {
                    let field = body.split(separator: "&").first { $0.hasPrefix("num_chapters_read=") }
                    self.progress = Int(field?.split(separator: "=").last ?? "") ?? -1
                    self.sent.append(self.progress)
                    text = #"{"status":"reading","num_chapters_read":\#(self.progress)}"#
                } else {
                    text = #"{"id":42,"my_list_status":{"status":"reading","num_chapters_read":\#(self.progress)}}"#
                }
            } else if body.contains("SaveMediaListEntry") {
                self.progress = try jsonObject(data ?? Data()).object("variables").number("progress").map(Int.init) ?? -1
                self.sent.append(self.progress)
                text = #"{"data":{"SaveMediaListEntry":{"id":51}}}"#
            } else {
                text = #"{"data":{"Media":{"id":42,"mediaListEntry":{"id":51,"status":"CURRENT","progress":\#(self.progress)}}}}"#
            }
            return (Data(text.utf8), 200)
        }
    }
}

/// A library on a temporary place with one title of five chapters that reaches a `FakeTracker`.
@MainActor
struct Shelf {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    let library: Library
    let remote = FakeTracker()
    let item: Listing

    init() {
        library = Library(folder: folder)
        let remote = remote
        library.trackers = TrackerLink(api: { _ in remote.api }, knows: { _ in true }, ready: { _ in remote.ready },
                                       automatic: { remote.automatic }, marked: { remote.marked })
        let chapters = (1...5).reversed().map { Chapter(url: "/\($0)", name: "Chapter \($0)", chapterNumber: Double($0)) }
        item = Listing(book: Book(source: .restored(id: 1, name: "Test"), manga: Manga(url: "/book", title: "Book")),
                       chapters: chapters, added: .now)
        library.save(item)
    }

    var now: Listing { library.listings[item.id]! }
    var track: Track? { library.track(item.id, on: .mangabaka) }
    var waiting: Double? { now.pendingTracks?[Service.mangabaka.id] }
    func chapter(_ number: Int) -> Chapter { item.chapters.first { $0.url == "/\(number)" }! }
    func read(_ numbers: [Int]) { library.mark(item, numbers.map(chapter), read: true) }

    /// The title follows the entry, which is on the list at `chapter`.
    func follow(_ chapter: Double, status: Int = 1, total: Int = 0) {
        let state = Service.mangabaka.statuses[status]!
        remote.total = total
        remote.entry = ["state": state, "progress_chapter": chapter]
        library.setTrack(Track(trackerId: 11, remoteId: 42, title: "Book", lastChapterRead: chapter, totalChapters: total,
                               status: status), for: .mangabaka, on: now)
    }

    func cleanUp() { try? FileManager.default.removeItem(at: folder) }
}

@MainActor
struct LibraryTrackingTests {
    private let shelf = Shelf()
    private var library: Library { shelf.library }
    private var remote: FakeTracker { shelf.remote }
    private var id: String { shelf.item.id }
    private let match = Track(trackerId: 11, remoteId: 42, title: "Book")

    @Test func aChapterIsNotedDownAndSent() async {
        defer { shelf.cleanUp() }
        shelf.follow(1)
        #expect(library.advanceTracks(id, chapter: 3) == 1)
        #expect(shelf.waiting == 3)
        await library.sendPendingTracks()
        #expect(remote.progress == 3 && shelf.track?.lastChapterRead == 3)
        #expect(shelf.waiting == nil && library.queued == 0 && library.trackError == nil)
    }

    @Test func finishingAPageSendsUnlessTurnedOff() async {
        defer { shelf.cleanUp() }
        shelf.follow(0, status: 5)
        remote.automatic = false
        library.record(shelf.item, shelf.chapter(1), page: 4, count: 5)
        #expect(library.queued == 0)
        remote.automatic = true
        library.record(shelf.item, shelf.chapter(2), page: 4, count: 5)
        await library.sendPendingTracks()
        #expect(remote.progress == 2 && remote.state == "reading")
    }

    @Test func nothingIsNotedForAChapterTheEntryHas() {
        defer { shelf.cleanUp() }
        shelf.follow(3)
        #expect(library.advanceTracks(id, chapter: 3) == 0)
        #expect(library.queued == 0)
    }

    @Test func nothingIsWrittenWhenTheServiceIsFurther() async {
        defer { shelf.cleanUp() }
        shelf.follow(1)
        remote.entry?["progress_chapter"] = 4.0
        library.advanceTracks(id, chapter: 2)
        await library.sendPendingTracks()
        #expect(remote.writes.isEmpty && remote.progress == 4)
        #expect(shelf.track?.lastChapterRead == 4 && library.queued == 0)
    }

    @Test func aFailedSendWaitsAndIsTriedOnce() async {
        defer { shelf.cleanUp() }
        shelf.follow(1)
        remote.failure = 500
        library.advanceTracks(id, chapter: 3)
        await library.sendPendingTracks()
        #expect(shelf.waiting == 3 && shelf.track?.lastChapterRead == 1)
        #expect(library.trackError?.hasPrefix("MangaBaka · Book · ") == true)
        remote.failure = nil
        await library.sendPendingTracks()
        #expect(remote.progress == 3 && library.queued == 0 && library.trackError == nil)
    }

    @Test func aMissingEntryIsDropped() async {
        defer { shelf.cleanUp() }
        shelf.follow(1)
        remote.failure = 404
        library.advanceTracks(id, chapter: 3)
        await library.sendPendingTracks()
        #expect(library.queued == 0 && shelf.track?.lastChapterRead == 1)
    }

    @Test func nothingIsSentWhileTheSignInHasRunOut() async {
        defer { shelf.cleanUp() }
        shelf.follow(1)
        remote.ready = false
        #expect(library.advanceTracks(id, chapter: 3) == 1)
        await library.sendPendingTracks()
        #expect(shelf.waiting == 3 && remote.writes.isEmpty)
        #expect(Library(folder: shelf.folder).queued == 1)
    }

    @Test func aServiceWithWholeChaptersGetsThemRoundedDown() {
        defer { shelf.cleanUp() }
        library.trackers.ready = { _ in false }
        library.setTrack(Track(trackerId: Service.mal.id, remoteId: 7, title: "Book", lastChapterRead: 2),
                         for: .mal, on: shelf.now)
        #expect(library.advanceTracks(id, chapter: 2.5) == 0)
        #expect(library.advanceTracks(id, chapter: 3.5) == 1)
        #expect(shelf.now.pendingTracks?[Service.mal.id] == 3)
    }

    @Test(arguments: MarkedChapters.allCases)
    func markingByHandFollowsTheSetting(_ setting: MarkedChapters) async {
        defer { shelf.cleanUp() }
        shelf.follow(1)
        remote.marked = setting
        let answer = library.tracksAfterMarking(shelf.item, [shelf.chapter(2), shelf.chapter(3)])
        #expect(answer?.chapter == (setting == .never ? nil : 3))
        #expect(answer?.ask == (setting == .never ? nil : setting == .ask))
        #expect(library.queued == (setting == .always ? 1 : 0))
        await library.sendPendingTracks()
        #expect(remote.progress == (setting == .always ? 3 : 1))
    }

    @Test func markingChaptersTheEntryHasSaysNothing() {
        defer { shelf.cleanUp() }
        shelf.follow(3)
        remote.marked = .ask
        #expect(library.tracksAfterMarking(shelf.item, [shelf.chapter(2)]) == nil)
    }

    @Test func anEarlierChapterSetByHandWinsOverAWaitingOne() async throws {
        defer { shelf.cleanUp() }
        shelf.follow(3)
        remote.ready = false
        library.advanceTracks(id, chapter: 5)
        try await library.editTrack(id, try #require(shelf.track), on: .mangabaka) { $0.lastChapterRead = 2 }
        #expect(library.queued == 0)
        remote.ready = true
        await library.sendPendingTracks()
        #expect(remote.progress == 2 && shelf.track?.lastChapterRead == 2)
    }

    /// Chapter 3 is on screen and 5 waits, while the service was set back to 2 elsewhere.
    private func setBackElsewhere() throws -> Track {
        shelf.follow(3)
        remote.ready = false
        library.advanceTracks(id, chapter: 5)
        remote.entry?["progress_chapter"] = 2.0
        return try #require(shelf.track)
    }

    @Test func choosingTheChapterTheServiceWasSetBackToDropsTheWaitingOne() async throws {
        defer { shelf.cleanUp() }
        let shown = try setBackElsewhere()
        try await library.editTrack(id, shown, on: .mangabaka) { $0.lastChapterRead = 2 }
        #expect(library.queued == 0)
        remote.ready = true
        await library.sendPendingTracks()
        #expect(remote.progress == 2 && shelf.track?.lastChapterRead == 2)
    }

    @Test func changingOnlyTheStatusAfterASetBackKeepsTheWaitingChapter() async throws {
        defer { shelf.cleanUp() }
        let shown = try setBackElsewhere()
        try await library.editTrack(id, shown, on: .mangabaka) { $0.status = 3 }
        #expect(shelf.waiting == 5 && remote.progress == 2)
    }

    @Test func anEditTheServiceRefusesChangesNothingHere() async throws {
        defer { shelf.cleanUp() }
        shelf.follow(3)
        remote.writesTaken = 0
        let shown = try #require(shelf.track)
        await #expect(throws: TransferError.self) {
            try await library.editTrack(id, shown, on: .mangabaka) { $0.lastChapterRead = 2 }
        }
        #expect(remote.writes == ["PUT"] && shelf.track?.lastChapterRead == 3)
    }

    @Test func anEditKeepsWhatOnlyTheServiceHas() async throws {
        defer { shelf.cleanUp() }
        shelf.follow(3)
        remote.entry?["start_date"] = "2026-01-02"
        remote.entry?["rating"] = 80
        let shown = try #require(shelf.track)
        #expect(shown.startDate == 0 && shown.score == 0)
        try await library.editTrack(id, shown, on: .mangabaka) { $0.status = 3 }
        #expect(remote.state == "paused" && remote.entry?.string("start_date") == "2026-01-02")
        #expect(remote.entry?.number("rating") == 80)
        #expect(shelf.track?.score == 80 && shelf.track?.startDate == TrackDay.read("2026-01-02"))
    }

    @Test func anEditWritesNothingWhenTheEntryCannotBeRead() async throws {
        defer { shelf.cleanUp() }
        shelf.follow(3)
        remote.failure = 500
        let shown = try #require(shelf.track)
        await #expect(throws: TransferError.self) {
            try await library.editTrack(id, shown, on: .mangabaka) { $0.status = 3 }
        }
        #expect(remote.writes.isEmpty && shelf.track == shown)
    }

    @Test func anEditMadeForAnotherEntryIsRefused() async throws {
        defer { shelf.cleanUp() }
        shelf.follow(3)
        let shown = try #require(shelf.track)
        let other = Track(trackerId: 11, remoteId: 43, title: "Other", lastChapterRead: 1, status: 1)
        library.setTrack(other, for: .mangabaka, on: shelf.now)
        await #expect(throws: TransferError.self) {
            try await library.editTrack(id, shown, on: .mangabaka) { $0.status = 4 }
        }
        #expect(remote.writes.isEmpty && shelf.track == other)
    }

    @Test func aChapterReadWhileAnEditIsSavedStaysQueued() async throws {
        defer { shelf.cleanUp() }
        shelf.follow(1)
        remote.ready = false
        library.advanceTracks(id, chapter: 3)
        let gate = Gate()
        let held = remote.api(holding: gate) { _, method in method == "PUT" }
        library.trackers.api = { _ in held }
        let shown = try #require(shelf.track)
        let edit = Task { try await library.editTrack(id, shown, on: .mangabaka) { $0.lastChapterRead = 2 } }
        try await until { gate.reached }
        library.advanceTracks(id, chapter: 4)
        gate.open()
        try await edit.value
        #expect(shelf.track?.lastChapterRead == 2 && shelf.waiting == 4)
    }

    @Test func aChapterReadWhileASendFailsForAMissingEntryIsStillSent() async throws {
        defer { shelf.cleanUp() }
        shelf.follow(1)
        let gate = Gate()
        let held = remote.api(holding: gate, answering: 404) { url, _ in url.path.contains("/series/") }
        library.trackers.api = { _ in held }
        library.advanceTracks(id, chapter: 3)
        try await until { gate.reached }
        library.advanceTracks(id, chapter: 4)
        gate.open()
        // The send that was started goes on to the newer chapter.
        try await until { !library.sendingTracks }
        #expect(remote.progress == 4 && shelf.track?.lastChapterRead == 4 && library.queued == 0)
    }

    @Test func aNewerWaitingUpdateIsNotForgotten() {
        defer { shelf.cleanUp() }
        shelf.follow(1)
        remote.ready = false
        library.advanceTracks(id, chapter: 4)
        library.forgetPending(id, .mangabaka, 3)
        library.forgetPending(id, .mangabaka, nil)
        #expect(shelf.waiting == 4)
        library.forgetPending(id, .mangabaka, 4)
        #expect(shelf.waiting == nil)
    }

    @Test func linkingAnUnlistedTitlePlansIt() async throws {
        defer { shelf.cleanUp() }
        try await library.link(match, private: true, on: .mangabaka, to: shelf.item)
        #expect(remote.state == "plan_to_read" && remote.entry?.flag("is_private") == true)
        #expect(shelf.track?.status == 5 && shelf.track?.private == true)
    }

    @Test func linkingAReadTitleSendsTheUnbrokenRun() async throws {
        defer { shelf.cleanUp() }
        shelf.read([1, 2, 4])
        try await library.link(match, private: false, on: .mangabaka, to: shelf.item)
        #expect(remote.state == "reading" && remote.progress == 2)
        #expect(shelf.track?.lastChapterRead == 2 && library.queued == 0)
        // Marked, never opened: there is no day to start at.
        #expect(shelf.track?.startDate == 0)
    }

    @Test func linkingStartsOnTheFirstDayOfHistory() async throws {
        defer { shelf.cleanUp() }
        library.record(shelf.item, shelf.chapter(1), page: 4, count: 5)
        let day = TrackDay.of(try #require(library.position(shelf.item.book, shelf.chapter(1))?.visited))
        try await library.link(match, private: false, on: .mangabaka, to: shelf.item)
        #expect(shelf.track?.startDate == day && remote.entry?.string("start_date") == TrackDay.text(day))
    }

    @Test func linkingAListedEntryKeepsWhatTheServiceHas() async throws {
        defer { shelf.cleanUp() }
        remote.entry = ["state": "paused", "progress_chapter": 4.0, "rating": 80]
        try await library.link(match, private: false, on: .mangabaka, to: shelf.item)
        #expect(shelf.track?.status == 3 && shelf.track?.lastChapterRead == 4 && shelf.track?.score == 80)
    }

    @Test(arguments: [("paused", "reading"), ("completed", "completed"), ("rereading", "rereading")])
    func linkingAListedEntryWithChaptersReadHere(_ before: String, _ after: String) async throws {
        defer { shelf.cleanUp() }
        remote.entry = ["state": before, "progress_chapter": 4.0]
        shelf.read([1])
        try await library.link(match, private: false, on: .mangabaka, to: shelf.item)
        #expect(remote.state == after && remote.progress == 4)
    }

    @Test func aLinkWhoseChapterCannotBeSentKeepsItWaiting() async throws {
        defer { shelf.cleanUp() }
        shelf.read([1, 2])
        remote.writesTaken = 1
        await #expect(throws: TransferError.self) {
            try await library.link(match, private: false, on: .mangabaka, to: shelf.item)
        }
        #expect(shelf.track?.remoteId == 42 && remote.writes.count == 2)
        #expect(shelf.waiting == 2 && library.queued == 1)
        remote.writesTaken = nil
        await library.sendPendingTracks()
        #expect(remote.progress == 2 && shelf.track?.lastChapterRead == 2 && library.queued == 0)
    }

    @Test func aChapterReadWhileALinkIsSavedStaysQueued() async throws {
        defer { shelf.cleanUp() }
        shelf.read([1, 2])
        remote.ready = false
        let gate = Gate()
        // The entry is added with a POST; the chapter follows with a PUT.
        let held = remote.api(holding: gate) { _, method in method == "PUT" }
        library.trackers.api = { _ in held }
        let link = Task { try await library.link(match, private: false, on: .mangabaka, to: shelf.item) }
        try await until { gate.reached }
        library.advanceTracks(id, chapter: 4)
        gate.open()
        try await link.value
        #expect(remote.progress == 2 && shelf.waiting == 4)
    }

    /// A title whose chapters end in a half one, all of them read.
    private func readToAHalf() -> Listing {
        let chapters = [4.5, 4, 3, 2, 1].map { Chapter(url: "/half/\($0)", name: "\($0)", chapterNumber: $0) }
        let item = Listing(book: Book(source: .restored(id: 1, name: "Test"), manga: Manga(url: "/half", title: "Half")),
                           chapters: chapters, added: .now)
        library.save(item)
        library.mark(item, chapters, read: true)
        return library.listings[item.id]!
    }

    @Test(arguments: [(4.2, 4.5), (4.5, 4.5), (4.7, 4.7)])
    func linkingSendsAHalfChapterWithoutLowering(_ before: Double, _ after: Double) async throws {
        defer { shelf.cleanUp() }
        let item = readToAHalf()
        remote.entry = ["state": "reading", "progress_chapter": before]
        try await library.link(match, private: false, on: .mangabaka, to: item)
        #expect(remote.progress == after && library.track(item.id, on: .mangabaka)?.lastChapterRead == after)
        #expect(library.queued == 0)
    }

    @Test(arguments: [(Service.mal, 2), (.mal, 4), (.anilist, 2), (.anilist, 4)])
    func linkingRoundsAHalfChapterDownForWholeChapters(_ service: Service, _ before: Int) async throws {
        defer { shelf.cleanUp() }
        let item = readToAHalf()
        let tracker = WholeChapterTracker(service, progress: before)
        let api = tracker.api
        library.trackers.api = { _ in api }
        let match = Track(trackerId: service.id, remoteId: 42, title: "Half")
        try await library.link(match, private: false, on: service, to: item)
        #expect(tracker.progress == 4 && tracker.sent.last == 4)
        #expect(library.track(item.id, on: service)?.lastChapterRead == 4)
        #expect(library.queued == 0)
    }

    @Test func anEntryTheServiceWillNotRemoveStaysLinked() async throws {
        defer { shelf.cleanUp() }
        shelf.follow(1)
        remote.failure = 500
        let track = try #require(shelf.track)
        await #expect(throws: TransferError.self) {
            try await library.unlink(track, on: .mangabaka, from: id, everywhere: true)
        }
        #expect(shelf.track == track && remote.entry != nil)
        remote.failure = nil
        try await library.unlink(track, on: .mangabaka, from: id, everywhere: true)
        #expect(shelf.track == nil && remote.entry == nil)
    }

    @Test func unlinkingOnlyHereNeedsNoService() async throws {
        defer { shelf.cleanUp() }
        shelf.follow(1)
        remote.failure = 500
        try await library.unlink(try #require(shelf.track), on: .mangabaka, from: id, everywhere: false)
        #expect(shelf.track == nil && remote.entry != nil && remote.writes.isEmpty)
    }

    @Test(arguments: [false, true])
    func unlinking(everywhere: Bool) async throws {
        defer { shelf.cleanUp() }
        shelf.follow(1)
        remote.ready = false
        library.advanceTracks(id, chapter: 3)
        try await library.unlink(try #require(shelf.track), on: .mangabaka, from: id, everywhere: everywhere)
        #expect(shelf.track == nil && library.queued == 0)
        #expect((remote.entry == nil) == everywhere)
    }

    @Test func refreshingPutsAnEntryBackThatLeftTheList() async {
        defer { shelf.cleanUp() }
        shelf.follow(3)
        remote.entry = nil
        #expect(await library.refreshTracks(id).isEmpty)
        #expect(remote.progress == 3 && remote.state == "reading")
    }

    @Test func refreshingReportsEachServiceThatFailed() async {
        defer { shelf.cleanUp() }
        shelf.follow(1)
        remote.entry?["progress_chapter"] = 4.0
        library.setTrack(Track(trackerId: Service.mal.id, remoteId: 7, title: "Book"), for: .mal, on: shelf.now)
        let good = remote.api
        library.trackers.api = { $0 == .mal ? TrackerAPI(service: .mal) { _, _, _ in (Data(), 500) } : good }
        let problems = await library.refreshTracks(id)
        #expect(Array(problems.keys) == [.mal])
        #expect(problems[.mal] == TransferError.server(500).localizedDescription)
        #expect(shelf.track?.lastChapterRead == 4)
    }
}
