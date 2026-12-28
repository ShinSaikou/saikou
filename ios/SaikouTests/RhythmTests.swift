import Foundation
import SaikouRuntime
import Testing
@testable import Saikou

private func gregorian(_ zone: String) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: zone)!
    return calendar
}

private let utc = gregorian("UTC")
private let start = utc.date(from: DateComponents(year: 2020, month: 1, day: 1))!

/// The start of a day, counted from the 1st of January 2020.
private func day(_ number: Int) -> Date { utc.date(byAdding: .day, value: number, to: start)! }

/// A title with a chapter for each of these hours after `start`, uploaded and found then, or only found.
private func title(hours: [Int], uploaded: Bool = true, added: Date? = day(0)) -> Listing {
    let times = hours.map { start.addingTimeInterval(Double($0) * 3600).millis }
    let chapters = times.enumerated().map {
        Chapter(url: "/\($0)", name: "\($0)", dateUpload: uploaded ? $1 : 0, chapterNumber: Double($0))
    }
    var item = Listing(book: Book(source: .restored(id: 1, name: "Alpha"), manga: Manga(url: "/a", title: "First Lantern")),
                       chapters: chapters, added: added)
    item.android = AndroidMetadata(chapters: Dictionary(uniqueKeysWithValues: times.enumerated().map {
        ("/\($0)", ChapterMetadata(dateFetch: $1))
    }))
    return item
}

private func title(days: [Int], uploaded: Bool = true) -> Listing { title(hours: days.map { $0 * 24 }, uploaded: uploaded) }

private let oldWeekly = (1...5).map { $0 * 7 }

struct RhythmIntervalTests {
    struct Case: CustomTestStringConvertible, Sendable {
        let testDescription: String
        let hours: [Int]
        var uploaded = true
        let expected: Int
    }

    /// The cases of Android's test of the interval, with the same inputs.
    static let cases: [Case] = [
        Case(testDescription: "fifty chapters on one day", hours: Array(repeating: 24, count: 50), expected: 7),
        Case(testDescription: "fifty undated chapters on one day", hours: Array(repeating: 24, count: 50),
             uploaded: false, expected: 7),
        Case(testDescription: "goes by the recent ones", hours: (oldWeekly + (1...10).map { 35 + $0 }).map { $0 * 24 },
             expected: 1),
        Case(testDescription: "few chapters and an old gap",
             hours: [7, 14, 21, 393, 400, 407].map { $0 * 24 }, expected: 7),
        Case(testDescription: "ten chapters at once", hours: Array(repeating: 10, count: 10), expected: 7),
        Case(testDescription: "two distinct days", hours: [24, 24] + Array(repeating: 48, count: 5), expected: 7),
        Case(testDescription: "daily", hours: (1...20).map { $0 * 24 }, expected: 1),
        Case(testDescription: "less than a day apart", hours: (1...20).map { $0 * 15 }, expected: 1),
        Case(testDescription: "every second day", hours: (1...20).map { $0 * 48 }, expected: 2),
        Case(testDescription: "a day and an hour apart", hours: (1...5).map { $0 * 25 }, expected: 1),
        Case(testDescription: "a day and an hour apart, undated", hours: (1...5).map { $0 * 25 },
             uploaded: false, expected: 1),
        Case(testDescription: "just under two days apart", hours: (1...20).map { $0 * 43 }, expected: 2),
        Case(testDescription: "forty days apart is capped", hours: [40, 80, 120].map { $0 * 24 }, expected: 28),
        Case(testDescription: "eight chapters look at three days",
             hours: [46, 56, 66, 76, 86, 96, 98, 100].map { $0 * 24 }, expected: 2),
        Case(testDescription: "nine chapters look at ten days",
             hours: [36, 46, 56, 66, 76, 86, 96, 98, 100].map { $0 * 24 }, expected: 10),
    ]

    @Test(arguments: cases) func theIntervalIsTheLowerMedianOfRecentGaps(_ c: Case) {
        let item = title(hours: c.hours, uploaded: c.uploaded)
        #expect(item.predicted(now: day(500), calendar: utc).days == c.expected)
    }

    @Test func fetchDaysAreUsedWhenFewerThanThreeUploadDaysAreKnown() {
        var item = title(days: [3, 6, 9], uploaded: false)
        item.chapters[0].dateUpload = day(3).millis
        item.chapters[1].dateUpload = day(4).millis
        #expect(item.predicted(now: day(20), calendar: utc).days == 3)
    }

    @Test func chaptersOfAHiddenGroupDoNotCount() {
        var item = title(days: [1, 2, 3, 10, 20, 30])
        for index in 0..<3 { item.chapters[index].scanlator = "Beta" }
        item.excludedScanlators = ["Beta"]
        #expect(item.predicted(now: day(40), calendar: utc).days == 10)
    }

    @Test func markingAChapterDoesNotChangeWhenItCountsAsFound() {
        var item = title(days: [], uploaded: false)
        item.chapters = (1...3).map { Chapter(url: "/\($0)", name: "\($0)") }
        item.android = nil
        item.updates = ["/1": day(2), "/2": day(4), "/3": day(6)]
        #expect(item.predicted(now: day(7), calendar: utc).days == 2)
        // What a bookmark leaves behind for a chapter that had no details.
        item.android = AndroidMetadata(chapters: ["/2": ChapterMetadata(bookmark: true)])
        #expect(item.predicted(now: day(7), calendar: utc).days == 2)
    }
}

struct RhythmNextDayTests {
    /// No chapters, added on day 0, so that day 0 is what the days are counted from.
    private func chosen(_ days: Int, next: Date = .distantPast) -> Listing {
        var item = title(days: [])
        item.rhythm = Rhythm(days: days, chosen: true, next: next)
        return item
    }

    /// Daily releases up to day 0, and day 0 is what the days are counted from.
    private var daily: Listing { title(days: [-2, -1, 0]) }

    @Test(arguments: [(7, 10, 14), (7, 7, 14), (1, 200, 201), (1, 10, 11)])
    func aChosenIntervalIsNeverDoubled(days: Int, now: Int, expected: Int) {
        #expect(chosen(days).predicted(now: day(now), calendar: utc) == Rhythm(days: days, chosen: true, next: day(expected)))
    }

    /// Yesterday, today and tomorrow are kept, seen from day 30.
    @Test(arguments: [29, 30, 31])
    func aNextDayWithinADayOfNowIsKept(next: Int) {
        let kept = day(next).addingTimeInterval(3600)
        #expect(chosen(7, next: kept).predicted(now: day(30), calendar: utc).next == kept)
    }

    @Test(arguments: [28, 32])
    func aNextDayFurtherFromNowIsWorkedOutAgain(next: Int) {
        #expect(chosen(7, next: day(next)).predicted(now: day(30), calendar: utc).next == day(35))
    }

    /// The step doubles from the tenth miss on, while the days added stay the interval's, so the day can
    /// lie in the past.
    @Test(arguments: [(9, 10), (10, 6), (11, 6)])
    func afterTenMissesTheStepIsDoubledButNotTheDaysAdded(now: Int, expected: Int) {
        let result = daily.predicted(now: day(now), calendar: utc)
        #expect(result == Rhythm(days: 1, next: day(expected)))
    }

    @Test func theDoubledStepStopsAtFourWeeks() {
        let item = title(days: [-14, -7, 0])
        #expect(item.predicted(now: day(400), calendar: utc).next == day(105))
    }

    @Test func theDaysAreCountedFromTheLastChapterFound() {
        var item = chosen(7)
        item.updates = ["/new": day(5).addingTimeInterval(3600)]
        #expect(item.predicted(now: day(6), calendar: utc).next == day(12))
    }

    @Test func aTitleNeverAddedOrFoundCountsFromNow() {
        let item = title(hours: [], added: nil)
        #expect(item.predicted(now: day(6).addingTimeInterval(3600), calendar: utc) == Rhythm(days: 7, next: day(13)))
    }

    @Test(arguments: [(0, 2), (3, 2)])
    func anIntervalThatWasNotChosenIsEstimatedAgain(stored: Int, expected: Int) {
        var item = title(days: (1...20).map { 2 * $0 })
        item.rhythm = Rhythm(days: stored, next: .distantPast)
        let result = item.predicted(now: day(40), calendar: utc)
        #expect(result.days == expected && !result.chosen)
    }

    /// Clocks in New York move an hour ahead on the 8th of March 2026.
    @Test(arguments: [(7, [23, 2, 9], 16), (1, [7, 8, 9], 11)])
    func aDaylightSavingChangeDoesNotShortenADay(interval: Int, uploads: [Int], expected: Int) {
        let calendar = gregorian("America/New_York")
        func date(_ month: Int, _ day: Int, hour: Int = 0) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
        }
        var item = title(days: [])
        item.added = date(2, 1)
        item.chapters = uploads.map { Chapter(url: "/\($0)", name: "\($0)", dateUpload: date($0 == 23 ? 2 : 3, $0, hour: 1).millis) }
        item.updates = ["/9": date(3, 9, hour: 1)]
        #expect(item.predicted(now: date(3, 10, hour: 12), calendar: calendar) == Rhythm(days: interval, next: date(3, expected)))
    }
}

struct RhythmScheduleTests {
    private let checked = Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: 10, hour: 12))!

    private func days(_ count: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: count, to: Calendar.current.startOfDay(for: checked))!
    }

    @Test func aTitleNeverCheckedWithoutChaptersHasNoSchedule() {
        #expect(title(days: []).schedule == nil)
    }

    @Test func aCheckedTitleWithoutAStoredRhythmIsEstimatedAsOfTheCheck() {
        var item = title(days: [])
        (item.added, item.checked) = (nil, checked)
        #expect(item.schedule == Rhythm(days: 7, next: days(7)))
    }

    @Test func chaptersAreEnoughForASchedule() {
        #expect(title(days: [1, 3, 5]).schedule?.days == 2)
    }

    @Test func aStoredRhythmIsTheSchedule() {
        var item = title(days: [1, 3, 5])
        item.rhythm = Rhythm(days: 21, next: day(9))
        #expect(item.schedule == item.rhythm)
    }

    @Test func aLibraryFileSavedBeforeThereWereRhythmsStillLoads() throws {
        var item = title(days: [1, 3, 5])
        item.rhythm = Rhythm(days: 3, chosen: true, next: day(9))
        var object = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(item)) as? [String: Any])
        #expect(object.removeValue(forKey: "rhythm") != nil)
        let old = try JSONDecoder().decode(Listing.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(old.rhythm == nil)
        #expect(old.chapters == item.chapters && old.added == item.added)
    }
}
