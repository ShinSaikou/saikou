import Foundation
@testable import SaikouRuntime
import Testing
import UIKit
@testable import Saikou

/// A search finds what `found` says for its source, and an entry has the chapters of its address.
private actor Host: MigrationHost {
    private var found: [String: [Manga]] = [:]
    private var chapters: [String: [Chapter]] = [:]
    private var failing: Set<String> = []
    /// A search for one of these is never answered.
    private var stuck: Set<String> = []
    /// An update of one of these waits until it is opened, and fails if it is cancelled.
    private var gated: Set<String> = []
    private(set) var searched: [String] = []
    private(set) var updated: [String] = []

    func offer(_ source: Source, _ url: String, _ title: String = "First Lantern", upTo last: Int = 2) {
        found[source.id, default: []].append(Manga(url: url, title: title))
        give(url, upTo: last)
    }
    func give(_ url: String, upTo last: Int) {
        chapters[url] = (0..<last).map { Chapter(url: "\(url)/\(last - $0)", name: "\(last - $0)", chapterNumber: Double(last - $0)) }
    }
    func fail(_ url: String) { failing.insert(url) }
    func mend(_ url: String) { failing.remove(url) }
    func hang(_ title: String) { stuck.insert(title) }
    func close(_ url: String) { gated.insert(url) }
    func open(_ url: String) { gated.remove(url) }

    func sources() -> [Source] { [] }
    func search(_ params: SearchParams) async throws -> MangasPage {
        searched.append(params.query)
        if stuck.contains(params.query) { try await Task.sleep(for: .seconds(60)) }
        return MangasPage(mangas: found[params.sourceId] ?? [], hasNextPage: false)
    }
    func mangaUpdate(_ params: MangaUpdateParams) async throws -> MangaUpdate {
        updated.append(params.manga.url)
        while gated.contains(params.manga.url) { try await Task.sleep(for: .milliseconds(10)) }
        if failing.contains(params.manga.url) { throw HostError(code: .sourceException, message: "Broken") }
        return MangaUpdate(manga: params.manga, chapters: chapters[params.manga.url] ?? [])
    }
}

/// Moving titles in a library, their downloads, and the run over several titles.
@MainActor @Suite(.serialized)
final class MigrationRunTests {
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private let paused = UserDefaults.standard.object(forKey: "downloads.paused")
    private let library: Library
    private let host = Host()
    private let alpha = Source.restored(id: 2, name: "Alpha")
    private let beta = Source.restored(id: 3, name: "Beta")
    private let gamma = Source.restored(id: 4, name: "Gamma")
    /// Addresses are new each time, so that no file on the phone matches.
    private let mark = "/" + UUID().uuidString
    private var created: [URL] = []

    init() {
        library = Library(folder: folder.appending(path: "library"))
        library.updateRules = { UpdateRules() }
    }

    isolated deinit {
        UserDefaults.standard.set(paused, forKey: "downloads.paused")
        for url in created + [folder, folder.appending(path: "library.failures")] { try? FileManager.default.removeItem(at: url) }
    }

    private func chapter(_ url: String, _ number: Double, _ group: String? = nil) -> Chapter { .init(url: url, name: url, chapterNumber: number, scanlator: group) }

    private func listing(_ name: String, _ title: String = "First Lantern", source: Int64 = 1,
                         chapters: [Chapter]? = nil, added: Date? = nil, checked: Date? = nil) -> Listing {
        let book = Book(source: .restored(id: source, name: "Old"), manga: Manga(url: mark + name, title: title))
        return Listing(book: book, chapters: chapters ?? [chapter("/2", 2), chapter("/1", 1)], added: added, checked: checked)
    }

    /// A title that is in the library.
    private func saved(_ name: String, _ title: String = "First Lantern", _ chapters: [Chapter]? = nil) -> Listing {
        let item = listing(name, title, chapters: chapters, added: .now)
        library.save(item)
        return item
    }

    private func until(_ done: () async -> Bool) async throws {
        let end = ContinuousClock.now.advanced(by: .seconds(30))
        while await !done(), .now < end { try await Task.sleep(for: .milliseconds(10)) }
        #expect(await done())
    }

    private func matches(_ run: MigrationRun) -> [String?] {
        run.rows.map { row in row.answer.match.map { String($0.book.subtitle) + " " + ($0.latestChapter?.formatted() ?? "-") } }
    }

    private func started(_ items: [Listing], _ sources: [Source], _ rules: MigrationRules = MigrationRules()) async throws -> MigrationRun {
        let run = MigrationRun(items, library: library, rules: rules)
        run.start(sources, host: host)
        try await until { !run.busy }
        return run
    }

    // MARK: Library.migrate
    @Test(arguments: [nil, Date.now.addingTimeInterval(-700)])
    func aStaleTargetIsRefreshedBeforeItIsWritten(_ checked: Date?) async throws {
        let old = saved("/old"), target = listing("/new", source: 2, chapters: [], checked: checked)
        await host.give(mark + "/new", upTo: 3)
        library.failures[old.id] = UpdateFailure(source: "Old", reason: "Broken")
        _ = try await library.migrate(old, to: target, host: host, replace: true, flags: [])
        #expect(await host.updated == [mark + "/new"])
        let new = try #require(library.listings[target.id])
        #expect(new.chapters.map(\.chapterNumber) == [3, 2, 1])
        #expect(new.added != nil && new.updates.isEmpty)
        #expect(library.listings[old.id]?.added == nil)
        #expect(library.failures[old.id] == nil)
    }

    @Test func aTargetCheckedJustNowIsNotAskedForAgain() async throws {
        let old = saved("/old"), target = listing("/new", source: 2, checked: .now)
        _ = try await library.migrate(old, to: target, host: host, replace: false, flags: [])
        #expect(await host.updated.isEmpty)
        #expect(library.listings[target.id]?.added != nil)
        #expect(library.listings[old.id]?.added != nil)
    }

    @Test func aFailedRefreshChangesNothing() async throws {
        let old = saved("/old"), target = listing("/new", source: 2, chapters: [])
        await host.fail(mark + "/new")
        let revision = library.revision
        await #expect(throws: HostError.self) {
            _ = try await library.migrate(old, to: target, host: host, replace: true, flags: .all)
        }
        #expect(library.revision == revision)
        #expect(library.listings[target.id] == nil)
        #expect(library.listings[old.id]?.added != nil)
    }

    @Test(arguments: [true, false])
    func theChosenCoverComesAlongOnlyWithItsFlag(_ wanted: Bool) async throws {
        let old = saved("/old"), target = listing("/new", source: 2, checked: .now)
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).pngData { $0.fill($0.format.bounds) }
        #expect(await library.chooseCover(picture, for: old.book))
        _ = try await library.migrate(old, to: target, host: host, replace: false, flags: wanted ? .cover : [])
        #expect(await Artwork.shared.chosenCover(target.book) == (wanted ? picture : nil))
        await library.chooseCover(nil, for: old.book)
        await library.chooseCover(nil, for: target.book)
    }

    @Test(arguments: [true, false])
    func aStoredTargetTakesTheFetchedListOnlyWhenItIsNewer(_ newer: Bool) async throws {
        let old = saved("/old")
        var known = listing("/new", source: 2, chapters: [chapter("/n1", 1)],
                            checked: .now.addingTimeInterval(newer ? -300 : -10))
        library.save(known)
        known.chapters = [chapter("/n2", 2), chapter("/n1", 1)]
        known.checked = .now.addingTimeInterval(newer ? -10 : -300)
        _ = try await library.migrate(old, to: known, host: host, replace: false, flags: [])
        #expect(library.listings[known.id]?.chapters.map(\.url) == (newer ? ["/n2", "/n1"] : ["/n1"]))
        #expect(await host.updated.isEmpty)
    }

    @Test func aNewerListWithoutChaptersDoesNotReplaceTheStoredOne() async throws {
        let old = saved("/old")
        library.setRead(old, [old.chapters[1]])
        var known = listing("/new", source: 2, chapters: [chapter("/n2", 2), chapter("/n1", 1)],
                            added: .now, checked: .now.addingTimeInterval(-300))
        let updates = ["/n2": Date(timeIntervalSince1970: 1_770_000_000)]
        known.updates = updates
        library.save(known)
        var empty = known
        (empty.chapters, empty.updates, empty.checked) = ([], [:], .now.addingTimeInterval(-10))
        _ = try await library.migrate(old, to: empty, host: host, replace: true, flags: .chapters)
        for stored in [library, Library(folder: folder.appending(path: "library"))] {
            #expect(stored.listings[known.id]?.chapters.map(\.url) == ["/n2", "/n1"])
            #expect(stored.listings[known.id]?.updates == updates)
            #expect(stored.position(known.book, known.chapters[1])?.finished == true)
            #expect(stored.listings[old.id]?.added == nil)
        }
        #expect(await host.updated.isEmpty)
    }

    @Test func aTargetWithoutChaptersIsRefusedAndNothingChanges() async throws {
        let old = saved("/old"), target = listing("/new", source: 2, chapters: [])
        let revision = library.revision
        await #expect {
            _ = try await self.library.migrate(old, to: target, host: self.host, replace: true, flags: .all)
        } throws: { if case TransferError.empty = $0 { true } else { false } }
        #expect(library.revision == revision)
        #expect(library.listings[target.id] == nil)
        #expect(library.listings[old.id]?.added != nil)
    }

    @Test func aStoredTargetWithoutChaptersIsLeftAloneWhenTheRefreshBringsNone() async throws {
        let old = saved("/old"), known = listing("/new", source: 2, chapters: [])
        library.save(known)
        await host.give(mark + "/new", upTo: 0)
        let files = try onDisk(), revision = library.revision
        await #expect {
            _ = try await self.library.migrate(old, to: known, host: self.host, replace: true, flags: .all)
        } throws: { if case TransferError.empty = $0 { true } else { false } }
        #expect(await host.updated == [mark + "/new"])
        #expect(try onDisk() == files)
        #expect(library.revision == revision)
        let kept = try #require(library.listings[known.id])
        #expect(kept.checked == known.checked && kept.added == nil && kept.chapters.isEmpty)
        #expect(library.listings[old.id]?.added != nil)
    }

    @Test func aCoverThatCannotBeCopiedIsReported() async throws {
        let old = saved("/old"), target = listing("/new", source: 2, checked: .now)
        #expect(await library.chooseCover(picture(), for: old.book))
        try FileManager.default.createDirectory(at: coverFile(target.book), withIntermediateDirectories: true)
        created += [coverFile(old.book), coverFile(target.book)]
        _ = try await library.migrate(old, to: target, host: host, replace: false, flags: .cover)
        #expect(library.error == "The custom cover of \(target.book.title) could not be copied.")
    }

    // MARK: Covers

    private func picture() -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).pngData { $0.fill($0.format.bounds) }
    }

    private func coverFile(_ book: Book) -> URL {
        URL.applicationSupportDirectory.appending(path: "Covers/" + fileKey(book.id))
    }

    @Test(arguments: [true, false])
    func copyingACoverSucceedsWithAndWithoutAChosenOne(_ chosen: Bool) async throws {
        let old = listing("/old"), new = listing("/new", source: 2)
        created += [coverFile(old.book), coverFile(new.book)]
        let data = picture()
        if chosen { #expect(await library.chooseCover(data, for: old.book)) }
        #expect(await library.copyCover(from: old.book, to: new.book))
        #expect(await Artwork.shared.chosenCover(new.book) == (chosen ? data : nil))
    }

    /// A directory in a cover's place can't be read as one, or written over.
    @Test(arguments: [true, false])
    func copyingACoverThatCannotBeReadOrWrittenFails(_ unreadable: Bool) async throws {
        let old = listing("/old"), new = listing("/new", source: 2)
        created += [coverFile(old.book), coverFile(new.book)]
        if unreadable {
            try FileManager.default.createDirectory(at: coverFile(old.book), withIntermediateDirectories: true)
        } else {
            #expect(await library.chooseCover(picture(), for: old.book))
            try FileManager.default.createDirectory(at: coverFile(new.book), withIntermediateDirectories: true)
        }
        #expect(await library.copyCover(from: old.book, to: new.book) == false)
    }

    // MARK: Library.change

    /// The library's files, as what they hold.
    private func onDisk() throws -> [String: NSObject] {
        let directory = folder.appending(path: "library")
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        return try Dictionary(uniqueKeysWithValues: names.map { name in
            let data = try Data(contentsOf: directory.appending(path: name))
            return (name, try #require(JSONSerialization.jsonObject(with: data) as? NSObject))
        })
    }

    @Test func aChangeThatFailsHalfwayLeavesEverythingAsItWas() throws {
        let stored = saved("/stored"), fresh = listing("/fresh", source: 2, added: .now)
        var leaving = listing("/leaving")
        library.save(leaving)
        library.setRead(stored, [stored.chapters[1]])
        library.setRead(leaving, [leaving.chapters[1]])
        let files = try onDisk()
        // The titles in the library are written first, so both are when the other one fails.
        #expect(throws: (any Error).self) {
            try library.change([stored.id, fresh.id, leaving.id]) { image in
                image.listings[stored.id]?.book = Book(source: .restored(id: 1, name: "Old"),
                                                       manga: Manga(url: mark + "/stored", title: "Changed"))
                image.progress[stored.id]?["/2"] = ReadingPosition(page: 0, count: 0, finished: true)
                image.listings[fresh.id] = fresh
                image.progress[fresh.id] = ["/2": ReadingPosition(page: 0, count: 0, finished: true)]
                // A number that is no number can't be written.
                leaving.chapters[0].chapterNumber = .infinity
                image.listings[leaving.id] = leaving
                image.progress[leaving.id]?["/2"] = ReadingPosition(page: 0, count: 0, finished: true)
            }
        }
        #expect(try onDisk() == files)
        #expect(library.listings[stored.id]?.book.title == "First Lantern")
        #expect(library.listings[fresh.id] == nil)
        #expect(library.listings[leaving.id]?.chapters[0].chapterNumber == 2)
        for item in [stored, fresh, leaving] {
            #expect(library.position(item.book, item.chapters[0]) == nil)
        }
        #expect(library.position(stored.book, stored.chapters[1])?.finished == true)
    }

    @Test func aChangeWhoseFileCannotBePutInPlaceThrowsAndKeepsTheTitleThatLeaves() throws {
        let leaving = saved("/leaving"), joining = listing("/joining", source: 2)
        library.save(joining)
        library.setRead(leaving, [leaving.chapters[1]])
        let directory = folder.appending(path: "library")
        // A directory with something in it can't be renamed over.
        let blocked = directory.appending(path: joining.id + ".json")
        try FileManager.default.removeItem(at: blocked)
        try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: false)
        try Data().write(to: blocked.appending(path: "occupied"))
        let files = [leaving.id + ".json", "read-" + leaving.id + ".json"].map { directory.appending(path: $0) }
        let contents = try files.map { try Data(contentsOf: $0) }
        // Where staging folders are made, next to one of its own. Nothing else runs on the main actor
        // between here and the end of the change.
        let probe = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                                appropriateFor: directory, create: true)
        defer { try? FileManager.default.removeItem(at: probe) }
        func staged() throws -> Set<String> {
            Set(try FileManager.default.contentsOfDirectory(atPath: probe.deletingLastPathComponent().path))
        }
        let others = try staged()
        let revision = library.revision

        #expect(throws: POSIXError.self) {
            try library.change([leaving.id, joining.id]) { image in
                image.listings[joining.id]?.added = .now
                image.listings[leaving.id]?.added = nil
                image.progress[leaving.id]?["/2"] = ReadingPosition(page: 0, count: 0, finished: true)
            }
        }

        #expect(try staged() == others)
        #expect(library.revision == revision)
        #expect(library.listings[joining.id]?.added == nil)
        #expect(library.listings[leaving.id]?.added != nil)
        #expect(library.position(leaving.book, leaving.chapters[0]) == nil)
        #expect(try files.map { try Data(contentsOf: $0) } == contents)
    }

    @Test func aChangeThatFailsAtTheSecondTitleKeepsMemoryInStepWithTheFiles() throws {
        let leaving = saved("/leaving"), joining = listing("/joining", source: 2)
        library.save(joining)
        let directory = folder.appending(path: "library")
        let blocked = directory.appending(path: leaving.id + ".json")
        try FileManager.default.removeItem(at: blocked)
        try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: false)
        try Data().write(to: blocked.appending(path: "occupied"))

        #expect(throws: POSIXError.self) {
            try library.change([leaving.id, joining.id]) { image in
                image.listings[joining.id]?.added = Date(timeIntervalSince1970: 1_770_000_000)
                image.progress[joining.id] = ["/2": ReadingPosition(page: 0, count: 0, finished: true)]
                image.listings[leaving.id]?.added = nil
                image.progress[leaving.id] = ["/1": ReadingPosition(page: 0, count: 0, finished: true)]
            }
        }

        // The one that joins was written before the other one's file got in the way.
        let reopened = Library(folder: directory)
        #expect(reopened.listings[joining.id]?.added == Date(timeIntervalSince1970: 1_770_000_000))
        #expect(library.listings[joining.id]?.added == reopened.listings[joining.id]?.added)
        #expect(library.listings[joining.id]?.chapters.map(\.url) == reopened.listings[joining.id]?.chapters.map(\.url))
        #expect(reopened.position(joining.book, joining.chapters[0])?.finished == true)
        #expect(library.position(joining.book, joining.chapters[0])?.finished == true)
        // What was read of the other one got to its file too. The title itself did not.
        #expect(leaving.chapters.contains { reopened.position(leaving.book, $0)?.finished == true })
        for chapter in leaving.chapters {
            #expect(library.position(leaving.book, chapter)?.finished == reopened.position(leaving.book, chapter)?.finished)
        }
        #expect(library.listings[leaving.id]?.added != nil)
    }

    // MARK: Downloads
    private func file(_ item: Listing, _ url: String) -> URL {
        Artwork.downloads.appending(path: Artwork.key(item.book, chapter(url, 0)))
    }

    /// Puts chapters on the phone, each holding its old address. Has to come before `queue()`.
    private func keep(_ item: Listing, _ urls: [String]) throws {
        try FileManager.default.createDirectory(at: Artwork.downloads, withIntermediateDirectories: true)
        for url in urls {
            try Data(url.utf8).write(to: file(item, url))
            created.append(file(item, url))
        }
    }

    private func held(_ item: Listing, _ url: String) -> String? { (try? Data(contentsOf: file(item, url))).map { String(decoding: $0, as: UTF8.self) } }

    private func queue() -> Downloads {
        let downloads = Downloads(file: folder.appending(path: UUID().uuidString))
        library.downloads = downloads  // Held weakly by the library.
        return downloads
    }

    @Test(arguments: [true, false])
    func downloadsGoToTheSameGroupFirstAndTheRestStays(_ move: Bool) async throws {
        let old = listing("/old", chapters: [chapter("/2a", 2, "Alpha"), chapter("/2b", 2, "Beta"), chapter("/3", 3)])
        let new = listing("/new", source: 2, chapters: [chapter("/n2b", 2, "Beta"), chapter("/n2c", 2, "Gamma")])
        created += new.chapters.map { file(new, $0.url) }
        try keep(old, ["/2a", "/2b", "/3"])
        let downloads = queue()
        let stayed = await downloads.transfer(from: old, to: new, move: move)
        #expect(stayed == [Artwork.key(old.book, old.chapters[2])])
        #expect(held(new, "/n2b") == "/2b")
        #expect(held(new, "/n2c") == "/2a")
        #expect(held(old, "/2a") == (move ? nil : "/2a"))
        #expect(held(old, "/3") == "/3")
        #expect(downloads.counts[new.id] == 2)
        #expect(downloads.counts[old.id] == (move ? 1 : 3))
    }

    @Test(arguments: [(MigrationFlags(), ["/9", "/1", "/gone"]), (.downloads, ["/9", "/gone"])])
    func everyDownloadOfTheOldTitleThatStaysIsReported(_ flags: MigrationFlags, _ stay: [String]) async throws {
        let old = saved("/old", "First Lantern", [chapter("/9", 9), chapter("/1", 1)])
        let new = listing("/new", source: 2, chapters: [chapter("/n1", 1)], checked: .now)
        created.append(file(new, "/n1"))
        // The source no longer lists the last one.
        try keep(old, ["/9", "/1", "/gone"])
        let downloads = queue()
        let left = try await library.migrate(old, to: new, host: host, replace: true, flags: flags)
        #expect(left == Set(stay.map { Artwork.key(old.book, chapter($0, 0)) }))
        withExtendedLifetime(downloads) {}
    }

    @Test(arguments: [
        // replace, flags, chapters reported as left, whether the old file and the new one are there
        (true, MigrationFlags.downloads, 1, false, true),
        (false, MigrationFlags.downloads, 0, true, true),
        (true, MigrationFlags(), 2, true, false),
        (false, [.downloads, .removeDownloads] as MigrationFlags, 0, false, true),
        (false, MigrationFlags.removeDownloads, 0, false, false),
    ])
    func migrationTreatsDownloadsAsTheFlagsSay(_ replace: Bool, _ flags: MigrationFlags, _ count: Int,
                                               _ oldKept: Bool, _ newThere: Bool) async throws {
        let old = saved("/old", "First Lantern", [chapter("/9", 9), chapter("/1", 1)])
        let new = listing("/new", source: 2, chapters: [chapter("/n1", 1)], checked: .now)
        created.append(file(new, "/n1"))
        try keep(old, ["/9", "/1"])
        let downloads = queue()
        let left = try await library.migrate(old, to: new, host: host, replace: replace, flags: flags)
        #expect(left.count == count)
        try await until { (held(old, "/1") != nil) == oldKept }  // Deleting happens later.
        #expect((held(new, "/n1") != nil) == newThere)
        withExtendedLifetime(downloads) {}
    }

    // MARK: Searching
    @Test func theFirstSourceWithAMatchWinsInTheGivenOrder() async throws {
        await host.offer(alpha, mark + "/a", upTo: 9)
        await host.offer(beta, mark + "/b", upTo: 2)
        let run = try await started([saved("/old")], [gamma, beta, alpha])
        #expect(matches(run) == ["Beta 2"])
        #expect(run.ready && !run.ended && run.settled == 1)
    }

    @Test func byChaptersTheSourceFurthestAheadWins() async throws {
        await host.offer(alpha, mark + "/a", upTo: 2)
        await host.offer(beta, mark + "/b", upTo: 5)
        await host.offer(gamma, mark + "/c", upTo: 5)
        var rules = MigrationRules()
        rules.byChapters = true
        let run = try await started([saved("/old")], [alpha, gamma, beta], rules)
        #expect(matches(run) == ["Gamma 5"])
    }

    @Test(arguments: [false, true])
    func aMatchWithoutChaptersIsSkipped(_ byChapters: Bool) async throws {
        await host.offer(alpha, mark + "/a", upTo: 0)
        await host.offer(beta, mark + "/b", upTo: 2)
        var rules = MigrationRules()
        rules.byChapters = byChapters
        #expect(matches(try await started([saved("/old")], [alpha], rules)) == [nil])
        #expect(matches(try await started([saved("/second")], [alpha, beta], rules)) == ["Beta 2"])
    }

    @Test func aTitleOfTheBatchIsNotTakenAsAMatch() async throws {
        let first = saved("/old"), second = saved("/second")
        // Alpha only offers the first title itself.
        await host.offer(.restored(id: 1, name: "Old"), mark + "/old")
        await host.offer(beta, mark + "/b")
        let run = try await started([first, second], [.restored(id: 1, name: "Old"), beta])
        #expect(matches(run) == ["Beta 2", "Beta 2"])
    }

    @Test func unmatchedTitlesCanBeHidden() async throws {
        var rules = MigrationRules()
        rules.hideUnmatched = true
        let run = try await started([saved("/old")], [alpha], rules)
        #expect(run.rows.isEmpty && run.ended)
    }

    @Test(arguments: [(2, true), (3, false)])
    func titlesWithoutNewChaptersCanBeHidden(_ last: Int, _ hidden: Bool) async throws {
        await host.offer(alpha, mark + "/a", upTo: last)
        var rules = MigrationRules()
        rules.hideWithoutUpdates = true
        let run = try await started([saved("/old")], [alpha], rules)
        #expect(run.rows.isEmpty == hidden)
    }

    @Test func skippingWhileSearchingGoesOnWithTheNextTitle() async throws {
        let first = saved("/old", "Stuck Harbour"), second = saved("/second")
        await host.hang("Stuck Harbour")
        await host.offer(alpha, mark + "/a")
        let run = MigrationRun([first, second], library: library, rules: MigrationRules())
        run.start([alpha], host: host)
        try await until { await host.searched == ["Stuck Harbour"] }
        #expect(run.busy && !run.ready)
        run.skip(first.id)
        try await until { !run.busy }
        #expect(run.rows.map(\.id) == [second.id])
        #expect(matches(run) == ["Alpha 2"])
        run.skip(second.id)
        #expect(run.ended)
    }

    // MARK: Picking by hand
    @Test func aPickedTitleBecomesTheMatch() async throws {
        let old = saved("/old")
        let run = try await started([old], [alpha])
        await host.give(mark + "/hand", upTo: 4)
        run.pick(Book(source: beta, manga: Manga(url: mark + "/hand", title: "Other")), for: old.id)
        try await until { !run.busy }
        #expect(matches(run) == ["Beta 4"])
        #expect(run.notice == nil)
    }

    @Test func aTitleOfTheBatchCannotBePicked() async throws {
        let first = saved("/old"), second = saved("/second")
        let run = try await started([first, second], [alpha])
        run.pick(second.book, for: first.id)
        #expect(run.notice == "This entry is part of this migration and cannot be a target")
        #expect(matches(run) == [nil, nil] && !run.busy)
    }

    @Test func aPickedTitleWithoutChaptersIsRefused() async throws {
        let old = saved("/old")
        await host.offer(alpha, mark + "/a")
        let run = try await started([old], [alpha])
        run.pick(Book(source: beta, manga: Manga(url: mark + "/empty", title: "Other")), for: old.id)
        try await until { !run.busy }
        #expect(run.notice == "No chapters found, this entry cannot be used for migration")
        #expect(matches(run) == [nil])
    }

    // MARK: Moving
    @Test(arguments: [true, false])
    func oneRowIsMovedOrCopied(_ replace: Bool) async throws {
        let first = saved("/old"), second = saved("/second")
        await host.offer(alpha, mark + "/a")
        let run = try await started([first, second], [alpha])
        run.write(first.id, replace: replace)
        try await until { run.rows.count == 1 }
        #expect(run.rows.map(\.id) == [second.id] && !run.ended)
        #expect((library.listings[first.id]?.added == nil) == replace)
        #expect(library.favorites.contains { $0.book.subtitle == "Alpha" })
    }

    @Test func twoRowsWithOneMatchHoldTheSecond() async throws {
        let first = saved("/old"), second = saved("/second")
        await host.offer(alpha, mark + "/a")
        let run = try await started([first, second], [alpha])
        run.writeAll(replace: true)
        try await until { !run.busy }
        #expect(run.rows.map(\.id) == [second.id])
        #expect(run.notice == MigrationRun.held(1))
        #expect(library.listings[second.id]?.added != nil)
        #expect(!run.ended)
    }

    @Test func movingAllTellsHowManyFailedAndHowManyWereHeld() async throws {
        let done = saved("/old"), held = saved("/second"), alsoHeld = saved("/third")
        let failing = saved("/fourth", "Quiet Harbour"), last = saved("/fifth", "Amber Orchard")
        await host.offer(alpha, mark + "/a")
        await stale("/q", "Quiet Harbour")
        await host.offer(alpha, mark + "/o", "Amber Orchard")
        let run = try await started([done, held, alsoHeld, failing, last], [alpha])
        run.writeAll(replace: true)
        try await until { !run.busy }
        #expect(run.rows.map(\.id) == [held.id, alsoHeld.id, failing.id])
        #expect(run.notice == MigrationRun.failed(1) + "\n" + MigrationRun.held(2))
        #expect(!run.ended)
    }

    @Test func aMatchBeingTakenCannotBeTakenByAnotherRowMeanwhile() async throws {
        let first = saved("/old"), second = saved("/second")
        let match = await stale("/a")
        let run = try await started([first, second], [alpha])
        await host.mend(mark + "/a")
        await host.close(mark + "/a")
        let asked = await host.updated.count
        run.write(first.id, replace: true)
        try await until { await host.updated.count > asked }
        run.write(second.id, replace: true)
        try await until { run.notice != nil }
        #expect(run.notice == MigrationRun.held(1))
        #expect(run.rows.map(\.writing) == [true, false])
        await host.open(mark + "/a")
        try await until { !run.busy }
        #expect(run.rows.map(\.id) == [second.id])
        #expect(library.listings[second.id]?.added != nil)
        #expect(library.listings[match.id]?.added != nil)
    }

    @Test func aMatchIsFreeAgainAfterMovingOntoItFailed() async throws {
        let first = saved("/old"), second = saved("/second")
        await stale("/a")
        let run = try await started([first, second], [alpha])
        run.write(first.id, replace: true)
        try await until { run.notice != nil && !run.busy }
        #expect(run.notice == MigrationRun.failed(1))
        run.notice = nil
        await host.mend(mark + "/a")
        run.write(second.id, replace: true)
        try await until { run.rows.count == 1 || run.notice != nil }
        #expect(run.rows.map(\.id) == [first.id])
        #expect(run.notice == nil)
    }

    @Test(arguments: [false, true])
    func leavingWhileATitleIsMovedEndsOnceItIsWritten(_ all: Bool) async throws {
        let first = saved("/old"), second = saved("/second", "Quiet Harbour")
        await stale("/a")
        await host.offer(alpha, mark + "/q", "Quiet Harbour")
        let run = try await started([first, second], [alpha])
        await host.mend(mark + "/a")
        await host.close(mark + "/a")
        let asked = await host.updated.count
        if all { run.writeAll(replace: true) } else { run.write(first.id, replace: true) }
        try await until { await host.updated.count > asked }
        run.leave()
        #expect(!run.ended)
        // A cancelled refresh would give up while the gate is still closed.
        try await Task.sleep(for: .milliseconds(100))
        await host.open(mark + "/a")
        try await until { run.ended && !run.busy }
        #expect(library.listings[first.id]?.added == nil)
        #expect(library.listings[second.id]?.added != nil)
        #expect(run.rows.map(\.id) == [second.id])
        #expect(run.notice == nil && run.left.isEmpty)
        #expect(await host.updated.count == asked + 1)
    }

    @Test func leavingWithNothingBeingMovedEndsAtOnce() async throws {
        let run = try await started([saved("/old")], [alpha])
        run.left = ["a"]
        run.leave()
        #expect(run.ended && run.left.isEmpty)
    }

    @Test func movingAllEndsTheRunAndLeavesOutTheUnmatched() async throws {
        let first = saved("/old"), second = saved("/second", "Quiet Harbour")
        await host.offer(alpha, mark + "/a")
        let run = try await started([first, second], [alpha])
        run.writeAll(replace: true)
        try await until { run.ended }
        #expect(run.rows.map(\.id) == [second.id])
        #expect(run.notice == nil && run.progress == nil)
    }

    /// A match the library has had from long ago, which the search can't refresh. Moving onto it asks for
    /// its chapters again, and fails until the address is mended.
    @discardableResult
    private func stale(_ url: String, _ title: String = "First Lantern") async -> Listing {
        await host.offer(alpha, mark + url, title)
        await host.fail(mark + url)
        let item = Listing(book: Book(source: alpha, manga: Manga(url: mark + url, title: title)),
                           chapters: [chapter(mark + url + "/1", 1)], added: .now, checked: .distantPast)
        library.save(item)
        return item
    }

    @Test func cancellingLetsTheTitleBeingMovedFinishAndStopsThere() async throws {
        let first = saved("/old"), second = saved("/second", "Quiet Harbour")
        let match = await stale("/a")
        await host.offer(alpha, mark + "/q", "Quiet Harbour")
        let run = try await started([first, second], [alpha])
        await host.mend(mark + "/a")
        let asked = await host.updated.count
        await host.close(mark + "/a")
        run.writeAll(replace: true)
        try await until { await host.updated.count > asked }
        run.cancelWriting()
        // A cancelled refresh would give up while the gate is still closed.
        try await Task.sleep(for: .milliseconds(100))
        await host.open(mark + "/a")
        try await until { !run.busy }
        #expect(library.listings[first.id]?.added == nil)
        #expect(library.listings[match.id]?.chapters.count == 2)
        #expect(run.rows.map(\.id) == [second.id])
        #expect(run.rows.first?.writing == false && library.listings[second.id]?.added != nil)
        #expect(run.notice == nil && !run.ended && run.progress == nil)
    }

    @Test(arguments: [false, true])
    func aFailingRefreshLeavesTheRowWithANotice(_ all: Bool) async throws {
        let old = saved("/old")
        await stale("/a")
        let run = try await started([old], [alpha])
        if all { run.writeAll(replace: true) } else { run.write(old.id, replace: true) }
        try await until { run.notice != nil && !run.busy }
        #expect(run.notice == "An entry could not be migrated and stays in the list")
        #expect(run.rows.map(\.id) == [old.id])
        #expect(run.rows.first?.writing == false && !run.ended)
        #expect(library.listings[old.id]?.added != nil)
    }
}
