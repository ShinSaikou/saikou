import Foundation
import SaikouRuntime
import Testing
@testable import Saikou

/// A settings store of its own, gone again with `body`.
private func withDefaults(_ body: (UserDefaults) throws -> Void) rethrows {
    let name = "rules-" + UUID().uuidString
    let defaults = UserDefaults(suiteName: name)!
    defer { defaults.removePersistentDomain(forName: name) }
    try body(defaults)
}

struct StoredRuleTests {
    @Test func nothingStoredGivesTheDefaults() {
        withDefaults {
            #expect(DownloadRules.load(from: $0) == DownloadRules())
            #expect(UpdateRules.load(from: $0) == UpdateRules())
        }
    }

    @Test func settingsThatWereNotStoredKeepTheirDefaults() {
        withDefaults {
            $0.set(Data(#"{"hours":24,"skipUnread":false}"#.utf8), forKey: UpdateRules.key)
            var expected = UpdateRules()
            (expected.hours, expected.skipUnread) = (24, false)
            #expect(UpdateRules.load(from: $0) == expected)
        }
    }

    @Test func changedSettingsComeBackAsSaved() {
        withDefaults {
            var rules = DownloadRules()
            (rules.pages, rules.deleteRead, rules.new, rules.ahead) = (2, 3, true, 5)
            rules.keep = ["a"]
            rules.categories = CategoryRule(include: ["b"], exclude: ["c"])
            rules.save(to: $0)
            #expect(DownloadRules.load(from: $0) == rules)
        }
    }

    @Test func theOldSettingsAreTakenOverOnce() {
        withDefaults {
            $0.set(3, forKey: "downloadAhead")
            $0.set(true, forKey: "refreshChapters")
            Rules.migrate($0)
            #expect(DownloadRules.load(from: $0).ahead == 3)
            #expect(UpdateRules.load(from: $0).hours == 12)
            #expect($0.object(forKey: "downloadAhead") == nil)
            #expect($0.object(forKey: "refreshChapters") == nil)
        }
    }

    @Test func anOldUpdateSwitchThatWasOffStaysOff() {
        withDefaults {
            $0.set(false, forKey: "refreshChapters")
            Rules.migrate($0)
            #expect(UpdateRules.load(from: $0).hours == 0)
            #expect($0.object(forKey: "refreshChapters") == nil)
        }
    }

    @Test(arguments: ["new", nil] as [String?])
    func theSettingsFollowACategoryThatWasRenamedOrDeleted(_ new: String?) {
        withDefaults {
            var downloads = DownloadRules()
            downloads.keep = ["old", "other"]
            downloads.categories = CategoryRule(include: ["old"], exclude: ["other"])
            downloads.save(to: $0)
            var updates = UpdateRules()
            updates.categories = CategoryRule(include: ["other"], exclude: ["old"])
            updates.save(to: $0)
            var upcoming = UpcomingRules()
            upcoming.categories = CategoryRule(include: ["old"], exclude: ["other"])
            upcoming.save(to: $0)
            $0.set("old", forKey: NewTitles.key)
            Rules.renamed(category: "old", to: new, $0)
            let moved = Set([new].compactMap(\.self))
            #expect(DownloadRules.load(from: $0).keep == moved.union(["other"]))
            #expect(DownloadRules.load(from: $0).categories == CategoryRule(include: moved, exclude: ["other"]))
            #expect(UpdateRules.load(from: $0).categories == CategoryRule(include: ["other"], exclude: moved))
            #expect(UpcomingRules.load(from: $0).categories == CategoryRule(include: moved, exclude: ["other"]))
            #expect($0.string(forKey: NewTitles.key) == (new ?? NewTitles.ask))
        }
    }
}

struct CategoryRuleTests {
    private let first = SyncCategory.key(for: "First"), second = SyncCategory.key(for: "Second")

    private func allows(_ rule: CategoryRule, _ names: [String]?) -> Bool {
        rule.allows([String: SyncCategory]().keys(of: names))
    }

    @Test func withNothingChosenEveryTitleIsAllowed() {
        #expect(allows(CategoryRule(), nil))
        #expect(allows(CategoryRule(), ["First"]))
    }

    @Test func onceOneIsIncludedOnlyItsTitlesAre() {
        let rule = CategoryRule(include: [first])
        #expect(allows(rule, ["Second", "First"]))
        #expect(!allows(rule, ["Second"]))
        #expect(!allows(rule, nil))
    }

    @Test func anExcludedCategoryWins() {
        let rule = CategoryRule(include: [first], exclude: [second])
        #expect(!allows(rule, ["First", "Second"]))
        #expect(!allows(CategoryRule(exclude: [second]), ["Second"]))
    }

    @Test func aTitleWithoutCategoryGoesByNone() {
        for categories in [nil, [], [""]] as [[String]?] {
            #expect(allows(CategoryRule(include: [NewTitles.none]), categories))
            #expect(!allows(CategoryRule(exclude: [NewTitles.none]), categories))
        }
    }

    /// A category renamed on another device keeps its key, which is then not the one of its name.
    @Test func aRenamedCategoryGoesByItsStoredKey() {
        let categories = ["kept": SyncCategory(key: "kept", name: "Renamed", order: 0, flags: 0)]
        #expect(categories.keys(of: ["Renamed", "Second"]) == ["kept", second])
    }

    @MainActor @Test func savingARenamedCategoryUnchangedMovesNoRule() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = Library(folder: folder)
        let shelf = SyncCategory(key: "kept", name: "Renamed", order: 0, flags: 0)
        try await library.change { $0.categories[shelf.key] = shelf }
        try await library.change { try $0.editCategory(shelf, name: shelf.name, parent: nil, clock: 1) }
        #expect(library.categoryKey("Renamed") == "kept")
        #expect(library.shelves.map(\.key) == ["kept"])
        withDefaults {
            var rules = DownloadRules()
            rules.keep = ["kept"]
            rules.save(to: $0)
            Rules.renamed(category: shelf.key, to: library.categoryKey(shelf.name), $0)
            #expect(DownloadRules.load(from: $0).keep == ["kept"])
        }
    }
}

@MainActor
final class SkipRuleTests {
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private let library: Library
    private var rules = UpdateRules()
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    init() { library = Library(folder: folder) }

    isolated deinit { try? FileManager.default.removeItem(at: folder) }

    /// Noon of a day in March 2026.
    private func day(_ number: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 3, day: number, hour: 12))!
    }

    private func midnight(_ number: Int) -> Date { calendar.startOfDay(for: day(number)) }

    /// Released weekly, on the 1st, 8th and 15th.
    private func title(status: Int = 0, strategy: String = "ALWAYS_UPDATE", initialized: Bool = true,
                       checked: Int? = nil) -> Listing {
        let manga = Manga(url: "/" + UUID().uuidString, title: "Test", status: status,
                          updateStrategy: strategy, initialized: initialized)
        var item = Listing(book: Book(source: .restored(id: 1, name: "Test"), manga: manga),
                           chapters: [15, 8, 1].map { Chapter(url: "/\($0)", name: "\($0)", dateUpload: day($0).millis) },
                           added: day(1), checked: checked.map(day))
        if let checked { item.rhythm = item.predicted(now: day(checked), calendar: calendar) }
        return item
    }

    private func skip(_ item: Listing, automatic: Bool = true, now: Int = 18) -> UpdateRules.Skip? {
        let rules = rules
        library.updateRules = { rules }
        return library.skip(item, automatic: automatic, now: day(now), calendar: calendar)
    }

    private func read(_ item: Listing, _ count: Int) -> Listing {
        library.save(item)
        library.mark(item, Array(item.chapters.suffix(count)), read: true)
        return item
    }

    @Test func aCompletedTitleIsSkipped() {
        #expect(skip(read(title(status: 2), 3)) == .completed)
        rules.skipCompleted = false
        #expect(skip(read(title(status: 2), 3)) == nil)
    }

    @Test func aTitleWithUnreadChaptersIsSkipped() {
        let item = read(title(), 2)
        #expect(skip(item) == .unread)
        rules.skipUnread = false
        #expect(skip(item) == nil)
    }

    @Test func unreadChaptersOfAnExcludedGroupDoNotCount() {
        var item = title()
        item.chapters[0].scanlator = "Beta"
        item.excludedScanlators = ["Beta"]
        #expect(skip(read(item, 2)) == nil)
    }

    @Test func aTitleNobodyStartedIsSkipped() {
        rules.skipUnread = false
        let item = title()
        library.save(item)
        #expect(skip(item) == .unstarted)
        rules.skipUnstarted = false
        #expect(skip(item) == nil)
    }

    @Test func aTitleIsSkippedUntilTheDayBeforeItsExpectedRelease() {
        // The next one is expected on the 22nd.
        let item = read(title(checked: 18), 3)
        #expect(skip(item, now: 20) == .undue)
        #expect(skip(item, now: 21) == nil)
        #expect(skip(item, now: 22) == nil)
        rules.skipUndue = false
        #expect(skip(item, now: 20) == nil)
    }

    /// The stored day is the 22nd, and the title was added on the 1st.
    @Test(arguments: [(21, 22), (22, 22), (23, 22), (24, 29)])
    func theExpectedDayHoldsUntilTheTitleWasCheckedTwoDaysAfterIt(checked: Int, expected: Int) {
        var item = title()
        item.rhythm = Rhythm(days: 7, next: midnight(22))
        #expect(item.predicted(now: day(checked), calendar: calendar).next == midnight(expected))
    }

    /// Without upload dates, a chapter counts as found on its day in the updates, or else on the day the
    /// title was added, the 1st.
    @Test(arguments: [([3, 5, 7], 9), ([4, 7], 10)])
    func withoutUploadDatesTheExpectedDayGoesByWhenChaptersWereFound(found: [Int], expected: Int) {
        var item = title(checked: 7)
        item.chapters = (found.reversed().map { "/new\($0)" } + ["/old2", "/old1"])
            .enumerated().map { Chapter(url: $1, name: $1, chapterNumber: Double(10 - $0)) }
        item.updates = Dictionary(uniqueKeysWithValues: found.map { ("/new\($0)", day($0)) })
        item.rhythm = nil
        item.rhythm = item.predicted(now: day(7), calendar: calendar)
        #expect(item.rhythm?.next == midnight(expected))
        let all = read(item, item.chapters.count)
        #expect(skip(all, now: expected - 2) == .undue)
        #expect(skip(all, now: expected - 1) == nil)
    }

    @Test func aTitleNeverCheckedIsNotSkippedAsUndue() {
        var item = title()
        item.rhythm = Rhythm(days: 7, next: midnight(28))
        #expect(skip(read(item, 3)) == nil)
    }

    @Test(arguments: [(19, UpdateRules.Skip?.none), (20, .undue)])
    func onlyADayAfterTomorrowIsUndue(next: Int, expected: UpdateRules.Skip?) {
        var item = title(checked: 18)
        item.rhythm = Rhythm(days: 7, next: midnight(next))
        #expect(skip(read(item, 3), now: 18) == expected)
    }

    /// The expected day was stored as midnight at UTC-8, and is looked at at UTC+9 on the 21st, where
    /// that instant is already in the afternoon.
    @Test(arguments: [(22, UpdateRules.Skip?.none), (23, .undue)])
    func anExpectedDayStoredInAnotherTimeZoneCountsAsItsDayHere(next: Int, expected: UpdateRules.Skip?) throws {
        var west = calendar, east = calendar
        west.timeZone = try #require(TimeZone(secondsFromGMT: -8 * 3600))
        east.timeZone = try #require(TimeZone(secondsFromGMT: 9 * 3600))
        var item = title(checked: 18)
        item.rhythm = Rhythm(days: 7, next: try #require(west.date(from: DateComponents(year: 2026, month: 3, day: next))))
        let now = try #require(east.date(from: DateComponents(year: 2026, month: 3, day: 21, hour: 12)))
        let saved = read(item, 3), rules = rules
        library.updateRules = { rules }
        #expect(library.skip(saved, automatic: true, now: now, calendar: east) == expected)
    }

    @Test func aSeriesFetchedOnlyOnceIsSkippedEvenByHand() {
        var item = title(strategy: "ONLY_FETCH_ONCE")
        #expect(skip(item, automatic: false) == .once)
        item.chapters = []
        #expect(skip(item, automatic: false) == nil)
    }

    @Test func anUpdateByHandIgnoresTheOtherRules() {
        #expect(skip(title(status: 2, checked: 18), automatic: false) == nil)
    }

    @Test func aTitleWhoseDetailsWereNeverLoadedIsNeverSkipped() {
        #expect(skip(title(status: 2, strategy: "ONLY_FETCH_ONCE", initialized: false, checked: 18)) == nil)
    }

    @Test func theSkippedSummaryListsTheReasonsInOrderWithATotal() throws {
        let data = try JSONEncoder().encode(["once": 1, "completed": 2, "undue": 3, "unread": 4, "unstarted": 5])
        #expect(Library.skippedText(data) == "Last automatic update skipped 15: 2 completed, 4 with unread chapters, "
            + "5 not started, 3 not due for a release, 1 fetched only once")
        #expect(Library.skippedText(try JSONEncoder().encode([String: Int]())) == nil)
        #expect(Library.skippedText(Data()) == nil)
    }
}
