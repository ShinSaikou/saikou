import Foundation
import SaikouRuntime
import Testing
@testable import Saikou

private func gregorian(firstWeekday: Int = 2) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    calendar.firstWeekday = firstWeekday
    return calendar
}

@MainActor
final class UpcomingListTests {
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private let library: Library
    private let calendar = gregorian()
    private var rules = UpdateRules()

    init() { library = Library(folder: folder) }

    isolated deinit { try? FileManager.default.removeItem(at: folder) }

    /// Midnight of a day in March 2026.
    private func day(_ number: Int, hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 3, day: number, hour: hour))!
    }

    private func add(_ name: String, next: Int = 12, hour: Int = 0, status: Int = 1, strategy: String = "ALWAYS_UPDATE",
                     categories: [String]? = nil, saved: Bool = true) {
        let manga = Manga(url: "/" + name, title: name, status: status, updateStrategy: strategy)
        var item = Listing(book: Book(source: .restored(id: 1, name: "Alpha"), manga: manga), chapters: [],
                           added: saved ? day(1) : nil, categories: categories)
        item.checked = day(10)
        item.rhythm = Rhythm(days: 7, next: day(next, hour: hour))
        library.save(item)
    }

    private func upcoming(_ filter: CategoryRule = CategoryRule()) -> [(day: Date, books: [Book])] {
        let rules = rules
        library.updateRules = { rules }
        return library.upcoming(filter, now: day(10, hour: 15), calendar: calendar)
    }

    private func titles(_ filter: CategoryRule = CategoryRule()) -> [String] {
        upcoming(filter).flatMap(\.books).map(\.title)
    }

    @Test(arguments: [(0, false), (1, true), (2, false), (3, false), (4, true), (5, false), (6, false)])
    func onlyOngoingAndPublishingFinishedTitlesAreListed(status: Int, listed: Bool) {
        add("First Lantern", status: status)
        #expect(titles() == (listed ? ["First Lantern"] : []))
    }

    @Test func titlesFetchedOnceOrOutsideTheLibraryAreLeftOut() {
        add("Once", strategy: "ONLY_FETCH_ONCE")
        add("Outside", saved: false)
        add("Kept")
        #expect(titles() == ["Kept"])
    }

    @Test func todayIsListedAndYesterdayIsNot() {
        add("Today", next: 10)
        add("Yesterday", next: 9, hour: 23)
        #expect(titles() == ["Today"])
    }

    @Test func daysComeInOrderAndTheirTitlesByNameWithNumbersCounted() {
        add("Book 10", next: 12, hour: 1)
        add("Book 2", next: 12, hour: 20)
        add("Zeta", next: 11)
        let result = upcoming()
        #expect(result.map(\.day) == [day(11), day(12)])
        #expect(result.map { $0.books.map(\.title) } == [["Zeta"], ["Book 2", "Book 10"]])
    }

    private var first: String { SyncCategory.key(for: "First") }
    private var second: String { SyncCategory.key(for: "Second") }

    private func addCategorized() {
        add("Both", categories: ["First", "Second"])
        add("One", categories: ["First"])
        add("None")
    }

    @Test func theFiltersExclusionWinsOverItsInclusion() {
        addCategorized()
        #expect(titles(CategoryRule(include: [first], exclude: [second])) == ["One"])
    }

    @Test func noCategoryCountsAsACategoryInTheFilter() {
        addCategorized()
        #expect(titles(CategoryRule(include: [NewTitles.none])) == ["None"])
        #expect(titles(CategoryRule(exclude: [NewTitles.none])) == ["Both", "One"])
    }

    @Test func theUpdateCategoriesAlsoApply() {
        addCategorized()
        rules.categories = CategoryRule(exclude: [second])
        #expect(titles() == ["None", "One"])
        #expect(titles(CategoryRule(include: [second])).isEmpty)
    }
}

@MainActor
final class ChosenIntervalTests {
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private let library: Library

    init() { library = Library(folder: folder) }

    isolated deinit { try? FileManager.default.removeItem(at: folder) }

    private func inDays(_ count: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: count, to: Calendar.current.startOfDay(for: .now))!
    }

    /// Added ten days ago, without chapters.
    private var item: Listing {
        Listing(book: Book(source: .restored(id: 1, name: "Alpha"), manga: Manga(url: "/a", title: "First Lantern")),
                chapters: [], added: inDays(-10).addingTimeInterval(3600))
    }

    @Test func anIntervalCanBeSetChangedAndCleared() {
        library.save(item)
        library.check(item, every: 3)
        #expect(library.listings[item.id]?.rhythm == Rhythm(days: 3, chosen: true, next: inDays(2)))
        library.check(item, every: 5)
        #expect(library.listings[item.id]?.rhythm == Rhythm(days: 5, chosen: true, next: inDays(5)))
        library.check(item, every: nil)
        #expect(library.listings[item.id]?.rhythm == Rhythm(days: 7, next: inDays(4)))
        #expect(Library(folder: folder).listings[item.id]?.rhythm == library.listings[item.id]?.rhythm)
    }

    @Test(arguments: [Rhythm?.none, Rhythm(days: 14, next: .distantPast)])
    func clearingLeavesATitleWithoutAChosenIntervalAlone(stored: Rhythm?) {
        var item = item
        item.rhythm = stored
        library.save(item)
        let revision = library.revision
        library.check(item, every: nil)
        #expect(library.listings[item.id]?.rhythm == stored)
        #expect(library.revision == revision)
    }

    @Test func aTitleTheLibraryDoesNotHoldIsNotSaved() {
        library.check(item, every: 3)
        library.check(item, every: nil)
        #expect(library.listings.isEmpty)
    }
}

struct MonthWeeksTests {
    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        gregorian().date(from: DateComponents(year: year, month: month, day: day))!
    }

    /// Sunday is 1 and Monday 2. The blanks are those before the 1st.
    @Test(arguments: [
        (2026, 11, 2, 6, 6, 30), (2026, 11, 1, 0, 5, 30), (2026, 8, 2, 5, 6, 31), (2026, 8, 1, 6, 6, 31),
        (2027, 2, 2, 0, 4, 28), (2026, 2, 1, 0, 4, 28), (2028, 2, 2, 1, 5, 29),
    ])
    func theMonthIsLaidOutInWholeWeeks(year: Int, month: Int, firstWeekday: Int, blanks: Int, rows: Int, count: Int) {
        let calendar = gregorian(firstWeekday: firstWeekday)
        let weeks = calendar.weeks(ofMonth: date(year, month, 17))
        #expect(weeks.count == rows)
        #expect(weeks.allSatisfy { $0.count == 7 })
        #expect(weeks.first?.prefix { $0 == nil }.count == blanks)
        #expect(weeks.flatMap(\.self).compactMap(\.self) == (1...count).map { date(year, month, $0) })
    }
}

/// Serialized: the switch is in the app's own settings.
@MainActor @Suite(.serialized)
final class IntervalFilterTests {
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private let library: Library
    private let before = UserDefaults.standard.object(forKey: Experiments.interval)

    init() { library = Library(folder: folder) }

    isolated deinit {
        UserDefaults.standard.set(before, forKey: Experiments.interval)
        try? FileManager.default.removeItem(at: folder)
    }

    private func item(_ title: String, chosen: Bool) -> Listing {
        var item = Listing(book: Book(source: .restored(id: 1, name: "Alpha"), manga: Manga(url: "/" + title, title: title)),
                           chapters: [], added: .now)
        item.rhythm = Rhythm(days: 3, chosen: chosen, next: .now)
        return item
    }

    private func titles(_ rule: UpdateRule) -> [String] {
        var display = LibraryDisplay()
        display[.interval] = rule
        return display.books([item("Alpha", chosen: true), item("Beta", chosen: false)], library: library,
                             downloads: Downloads(file: folder.appending(path: "downloads")), search: "",
                             downloadedOnly: false).map(\.title)
    }

    @Test(arguments: [(UpdateRule.include, ["Alpha"]), (.exclude, ["Beta"])])
    func withTheSwitchOnItFiltersByAChosenInterval(rule: UpdateRule, expected: [String]) {
        UserDefaults.standard.set(true, forKey: Experiments.interval)
        #expect(titles(rule) == expected)
        var display = LibraryDisplay()
        display[.interval] = rule
        #expect(display.filtered)
        #expect(ShelfFilter.offered.contains(.interval))
    }

    @Test func withTheSwitchOffAStoredFilterDoesNothing() {
        UserDefaults.standard.set(false, forKey: Experiments.interval)
        #expect(titles(.include) == ["Alpha", "Beta"])
        var display = LibraryDisplay()
        display[.interval] = .include
        #expect(!display.filtered)
        #expect(!ShelfFilter.offered.contains(.interval))
    }
}
