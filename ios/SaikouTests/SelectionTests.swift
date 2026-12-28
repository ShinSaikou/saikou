import Foundation
import SaikouRuntime
import Testing
@testable import Saikou

private var utc: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}

/// A moment in June 2026, in UTC.
private func moment(_ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
    utc.date(from: DateComponents(year: 2026, month: 6, day: day, hour: hour, minute: minute))!
}

struct SelectionTests {
    private let order = ["a", "b", "c", "d", "e", "f"]

    @Test func holdingOutsideOfThePickedRowsPicksUpToThem() {
        var selection = Selection<String>()
        #expect(!selection.active)
        selection.hold("c", in: order)
        #expect(selection.ids == ["c"])
        selection.hold("e", in: order)
        #expect(selection.ids == ["c", "d", "e"])
        selection.hold("a", in: order)
        #expect(selection.ids == ["a", "b", "c", "d", "e"])
        // A picked row is dropped, and one between picked ones comes back alone.
        selection.hold("c", in: order)
        #expect(selection.ids == ["a", "b", "d", "e"])
        selection.toggle("b")
        selection.hold("c", in: order)
        #expect(selection.ids == ["a", "c", "d", "e"])
        // A row that is not listed changes nothing.
        selection.hold("z", in: order)
        #expect(selection.ids == ["a", "c", "d", "e"])
    }

    @Test func aRowDroppedAgainIsNoEndOfTheRange() {
        var selection = Selection<String>()
        selection.toggle("a")
        selection.toggle("d")
        selection.toggle("d")
        selection.hold("c", in: order)
        #expect(selection.ids == ["a", "b", "c"])
    }

    @Test func holdingAFoldPicksAllOfItAndTheGap() {
        var selection = Selection<String>()
        selection.toggle("a")
        selection.hold(["d", "e"], in: order)
        #expect(selection.ids == ["a", "b", "c", "d", "e"])
        selection.hold(["d", "e"], in: order)
        #expect(selection.ids == ["a", "b", "c"])
    }

    @Test func toggleInvertKeepAndClear() {
        var selection = Selection<String>()
        selection.toggle("a")
        selection.toggle("a")
        #expect(!selection.active)
        selection.hold("d", in: order)
        #expect(selection.ids == ["d"])
        selection.invert(in: order)
        #expect(selection.ids == ["a", "b", "c", "e", "f"])
        selection.keep(["b", "c", "d"])
        #expect(selection.ids == ["b", "c"])
        selection.pick(["c", "f"])
        #expect(selection.ids == ["b", "c", "f"])
        selection.clear()
        #expect(selection == Selection())
    }

    @Test func pickedTitlesComeOnceEachWithThoseOfOtherCategoriesLast() {
        // A title in two categories is listed twice on screen, and the whole library follows it.
        let shown = ["b", "a", "b"], everything = ["d", "c", "b", "a"]
        #expect(Set(["a", "b", "c", "d"]).sorted(by: shown + everything) == ["b", "a", "d", "c"])
    }

    @Test(arguments: [(15, 0, "Today"), (14, 23, "Yesterday"), (13, 12, "2 days ago"), (9, 12, "6 days ago"),
                      (16, 0, "Tomorrow"), (17, 12, "In 2 days"), (22, 12, "In 7 days")])
    func nearDaysAreToldByTheirDistance(day: Int, hour: Int, text: String) {
        // Calendar days count, not spans of 24 hours.
        #expect(DayText.relative(moment(day, hour), format: "yyyy-MM-dd", now: moment(15, 0, 1), calendar: utc) == text)
    }

    @Test(arguments: [8, 1, 23])
    func aWeekAgoAndFurtherOffUseTheDate(day: Int) {
        let text = DayText.relative(moment(day), format: "yyyy-MM-dd", now: moment(15), calendar: utc)
        #expect(text == DayText.date(moment(day), format: "yyyy-MM-dd"))
        #expect(text.hasPrefix("2026-06-"))
    }
}

struct UpdateRowTests {
    private func book(_ title: String) -> Book {
        Book(source: .restored(id: 1, name: "Test"), manga: Manga(url: "/" + title, title: title))
    }

    private func link(_ title: String, _ number: Int, day: Int = 10) -> ChapterLink {
        ChapterLink(book: book(title), chapter: Chapter(url: "/\(number)", name: "\(number)"), date: moment(day))
    }

    private func shape(_ rows: [UpdateRow]) -> [String] {
        rows.map {
            switch $0 {
            case .day(let date): "day \(utc.component(.day, from: date))"
            case .fold(let run, let open): "\(run[0].book.title) x\(run.count) \(open ? "open" : "closed")"
            case .chapter(let link, let inFold): (inFold ? "  " : "") + link.book.title + " " + link.chapter.name
            }
        }
    }

    @Test func runsOfOneTitleFoldWithinADay() {
        let links = [link("Alpha", 9), link("Alpha", 8), link("Alpha", 7), link("Test", 1), link("Alpha", 6),
                     link("Alpha", 5, day: 9), link("Alpha", 4, day: 9), link("Alpha", 3, day: 9), link("Alpha", 2, day: 9)]
        let rows = UpdateRow.list(links, choices: [:], calendar: utc)
        #expect(shape(rows) == ["day 10", "Alpha x3 open", "  Alpha 9", "  Alpha 8", "  Alpha 7", "Test 1", "Alpha 6",
                                "day 9", "Alpha x4 closed"])
        #expect(Set(rows.map(\.id)).count == rows.count)
        #expect(UpdateRow.list([], choices: [:], calendar: utc).isEmpty)
    }

    @Test func tappedFoldsKeepTheirChoiceAndIdWhenANewerChapterArrives() {
        let old = [link("Alpha", 2), link("Alpha", 1), link("Test", 4), link("Test", 3), link("Test", 2), link("Test", 1)]
        let before = UpdateRow.list(old, choices: [:], calendar: utc)
        let choices = [old[0].id: false, old[1].id: false, old[2].id: true]
        let new = [link("Alpha", 3)] + old
        let after = UpdateRow.list(new, choices: choices, calendar: utc)
        #expect(shape(after) == ["day 10", "Alpha x3 closed", "Test x4 open", "  Test 4", "  Test 3", "  Test 2", "  Test 1"])
        #expect(before[1].id == after[1].id)
    }
}
