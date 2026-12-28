import Foundation
@testable import SaikouRuntime
import Testing
@testable import Saikou

/// Answers with the chapters it was given. A title in `stuck` is never answered.
private actor Provider: ChapterProvider {
    var stuck: Set<String>
    var asked: [String] = []
    init(stuck: Set<String> = []) { self.stuck = stuck }
    func sources() -> [Source] { [.restored(id: 1, name: "Test")] }
    func mangaUpdate(_ params: MangaUpdateParams) async throws -> MangaUpdate {
        asked.append(params.manga.title)
        if stuck.contains(params.manga.title) { try await Task.sleep(for: .seconds(30)) }
        return MangaUpdate(manga: params.manga, chapters: params.chapters ?? [])
    }
}

/// An update's marks are kept in the settings, hence one at a time.
@MainActor @Suite(.serialized, SharedUpdateMarks())
final class AutomaticRunTests {
    private static let keys = [Library.lastUpdate, Library.skippedKey, "library.unfinished"]
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private let before = AutomaticRunTests.keys.map { UserDefaults.standard.object(forKey: $0) }
    private let library: Library

    init() {
        library = Library(folder: folder)
        for key in Self.keys { UserDefaults.standard.removeObject(forKey: key) }
        rules { _ in }
    }

    isolated deinit {
        for (key, value) in zip(Self.keys, before) { UserDefaults.standard.set(value, forKey: key) }
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.removeItem(at: folder.appendingPathExtension("failures"))
    }

    private func rules(_ change: (inout UpdateRules) -> Void) {
        var rules = UpdateRules()
        change(&rules)
        library.updateRules = { [rules] in rules }
    }

    @discardableResult
    private func add(_ name: String, status: Int = 0, read: Bool = true, categories: [String]? = nil) -> String {
        let manga = Manga(url: "/" + name, title: name, status: status)
        let item = Listing(book: Book(source: .restored(id: 1, name: "Test"), manga: manga),
                           chapters: [Chapter(url: "/1", name: "1", chapterNumber: 1)], added: .now,
                           categories: categories)
        library.save(item)
        if read { library.mark(item, item.chapters, read: true) }
        return item.id
    }

    private var lastUpdate: Double? { UserDefaults.standard.object(forKey: Library.lastUpdate) as? Double }
    private var unfinished: Set<String> { Set(UserDefaults.standard.stringArray(forKey: "library.unfinished") ?? []) }

    /// Starts an update, waits until it asks for its first title, looks, and stops it.
    private func stop(automatic: Bool, meanwhile: () -> Void = {}) async throws {
        let provider = Provider(stuck: ["Alpha"])
        let run = Task { await library.refreshAll(provider, automatic: automatic) }
        for _ in 0..<500 where await provider.asked.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(await provider.asked == ["Alpha"])
        meanwhile()
        library.refreshTask?.cancel()
        await run.value
    }

    @Test func anUpdateStoppedByHandLeavesTheTimeOfTheLastOne() async throws {
        add("Alpha")
        UserDefaults.standard.set(1_000.0, forKey: Library.lastUpdate)
        try await stop(automatic: false)
        #expect(library.refreshStatus?.stopped == true)
        #expect(lastUpdate == 1_000)
    }

    @Test func aFinishedUpdateByHandSetsTheTimeOfTheLastOne() async throws {
        add("Alpha")
        UserDefaults.standard.set(1_000.0, forKey: Library.lastUpdate)
        let start = Date.now.timeIntervalSince1970
        await library.refreshAll(Provider())
        #expect(try #require(lastUpdate) >= start)
    }

    @Test func whatIsLeftIsWrittenDownWhileTheFirstTitleIsCheckedAndKeptWhenStopped() async throws {
        let all: Set = [add("Alpha"), add("Beta")]
        try await stop(automatic: true) { #expect(unfinished == all) }
        #expect(unfinished == all)
    }

    @Test func aRenamedCategoryStaysLeftOutOfAutomaticUpdates() async throws {
        add("Alpha")
        add("Held", categories: ["Renamed"])
        try await library.change { $0.categories["kept"] = SyncCategory(key: "kept", name: "Renamed", order: 0, flags: 0) }
        rules { $0.categories = CategoryRule(exclude: ["kept"]) }
        let provider = Provider()
        await library.refreshAll(provider, automatic: true)
        #expect(await provider.asked == ["Alpha"])
    }

    private var skipped: String? {
        UserDefaults.standard.data(forKey: Library.skippedKey).flatMap(Library.skippedText)
    }

    @Test func anAutomaticRunSkipsByTheRulesAndSaysSo() async {
        add("Alpha")
        add("Done", status: 2)
        add("Behind", read: false)
        add("Held", categories: ["Held"])
        rules { $0.categories = CategoryRule(exclude: [SyncCategory.key(for: "Held")]) }
        let provider = Provider()
        await library.refreshAll(provider, automatic: true)
        #expect(await provider.asked == ["Alpha"])
        #expect(skipped == "Last automatic update skipped 2: 1 completed, 1 with unread chapters")
    }

    @Test func aRunByHandChecksWhatTheRulesWouldSkip() async {
        add("Done", status: 2)
        add("Behind", read: false)
        let provider = Provider()
        await library.refreshAll(provider)
        #expect(await provider.asked == ["Behind", "Done"])
    }

    @Test func anInterruptedRunGoesOnWithOnlyTheRest() async throws {
        for name in ["Alpha", "Beta", "Gamma"] { add(name) }
        // Otherwise the titles just checked aren't due for a week.
        rules { $0.skipUndue = false }
        let first = Provider(stuck: ["Beta"])
        let run = Task { await library.refreshAll(first, automatic: true) }
        for _ in 0..<500 where await first.asked.count < 2 { try await Task.sleep(for: .milliseconds(10)) }
        library.refreshTask?.cancel()
        await run.value
        #expect(Library.interrupted)

        let second = Provider()
        await library.refreshAll(second, automatic: true)
        #expect(await second.asked == ["Beta", "Gamma"])
        #expect(!Library.interrupted)

        let third = Provider()
        await library.refreshAll(third, automatic: true)
        #expect(await third.asked == ["Alpha", "Beta", "Gamma"])
    }

    @Test func noAutomaticUpdateIsDueWhileItIsOff() {
        withDefaults { #expect(AutomaticUpdate.due(UpdateRules(), $0) == nil) }
    }

    @Test func anAutomaticUpdateIsDueTheChosenHoursAfterTheLastOne() {
        withDefaults {
            var rules = UpdateRules()
            rules.hours = 24
            $0.set(1_000.0, forKey: Library.lastUpdate)
            #expect(AutomaticUpdate.due(rules, $0) == Date(timeIntervalSince1970: 1_000 + 86_400))
        }
    }

    @Test func anInterruptedUpdateIsDueAtOnce() {
        UserDefaults.standard.set(["a"], forKey: "library.unfinished")
        var rules = UpdateRules()
        rules.hours = 24
        #expect(AutomaticUpdate.due(rules) == .distantPast)
    }

    private func withDefaults(_ body: (UserDefaults) -> Void) {
        let name = "due-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        body(defaults)
    }
}
