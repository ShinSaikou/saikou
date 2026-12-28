import Foundation
import Testing
@testable import Saikou

struct TrackRulesTests {
    private let today = TrackDay.of(year: 2026, month: 5, day: 4)
    private let earlier = TrackDay.of(year: 2026, month: 1, day: 2)

    private func track(_ chapter: Double = 0, status: Int = 5, total: Int = 0, start: Int64 = 0, finish: Int64 = 0) -> Track {
        Track(trackerId: 11, remoteId: 1, title: "Book", lastChapterRead: chapter, totalChapters: total, status: status,
              startDate: start, finishDate: finish)
    }

    @Test(arguments: [("2026", "2026-01-01"), ("2026-03", "2026-03-01"), ("2026-03-01", "2026-03-01"),
                      ("2026-12-31T23:59:59+09:00", "2026-12-31")])
    func daysRoundTrip(_ text: String, _ day: String) {
        #expect(TrackDay.text(TrackDay.read(text)) == day)
        #expect(TrackDay.read(day) == TrackDay.read(text))
    }

    @Test(arguments: [nil, "", "soon", "2026-xx-01"] as [String?])
    func unreadableTextIsNoDay(_ text: String?) {
        #expect(TrackDay.read(text) == 0)
        #expect(TrackDay.text(0) == nil && TrackDay.parts(0) == nil)
    }

    @Test(arguments: [(Service.mal, nil, 11, "10"), (.comick, nil, 11, "10"), (.anilist, "POINT_100", 101, "100"),
                      (.anilist, "POINT_10_DECIMAL", 101, "10.0"), (.anilist, "POINT_10", 11, "10"), (.anilist, nil, 11, "10"),
                      (.anilist, "POINT_5", 6, "5 ★"), (.anilist, "POINT_3", 4, "😊"), (.mangabaka, nil, 101, "100"),
                      (.mangabaka, "5", 21, "100"), (.mangabaka, "10", 11, "100"), (.mangabaka, "20", 6, "100"),
                      (.mangabaka, "25", 5, "100"), (.mangabaka, "7", 101, "100")] as [(Service, String?, Int, String)])
    func scoreChoices(_ service: Service, _ scale: String?, _ count: Int, _ last: String) {
        let choices = service.scores(scale)
        #expect(choices.count == count && choices.last?.label == last)
        #expect(choices.map(\.value) == choices.map(\.value).sorted())
    }

    @Test(arguments: [(Service.mal, nil, 7, "7"), (.comick, nil, 0, "0"), (.anilist, "POINT_100", 73, "73"),
                      (.anilist, "POINT_10_DECIMAL", 73, "7.3"), (.anilist, "POINT_10", 75, "7"), (.anilist, nil, 100, "10"),
                      (.anilist, "POINT_5", 0, "0 ★"), (.anilist, "POINT_5", 70, "4 ★"), (.anilist, "POINT_5", 100, "5 ★"),
                      (.anilist, "POINT_3", 0, "-"), (.anilist, "POINT_3", 40, "😐"), (.anilist, "POINT_3", 100, "😊"),
                      (.mangabaka, "20", 73, "73")] as [(Service, String?, Double, String)])
    func scoreNames(_ service: Service, _ scale: String?, _ score: Double, _ name: String) {
        #expect(service.scoreName(score, scale) == name)
    }

    @Test func readingAChapterStartsTheEntry() {
        var entry = track()
        entry.read(3, on: .mangabaka, today: today)
        #expect(entry == track(3, status: 1, start: today))
    }

    @Test func readingKeepsAnOlderStartDay() {
        var entry = track(2, status: 3, start: earlier)
        entry.read(3, on: .mangabaka, today: today)
        #expect(entry == track(3, status: 1, start: earlier))
    }

    @Test func readingTheLastChapterCompletes() {
        var entry = track(4, status: 1, total: 5, start: earlier)
        entry.read(5, on: .mangabaka, today: today)
        #expect(entry == track(5, status: 2, total: 5, start: earlier, finish: today))
    }

    @Test func readingLeavesACompletedEntryAlone() {
        var entry = track(1, status: 2, total: 5, finish: earlier)
        entry.read(5, on: .mangabaka, today: today)
        #expect(entry == track(5, status: 2, total: 5, finish: earlier))
    }

    @Test(arguments: [(Service.mal, 7), (.anilist, 6), (.mangabaka, 6)])
    func readingKeepsARereadWithoutAStartDay(_ service: Service, _ rereading: Int) {
        var entry = track(1, status: rereading, total: 5)
        entry.read(3, on: service, today: today)
        #expect(entry == track(3, status: rereading, total: 5))
    }

    @Test func comickGetsNoDays() {
        var entry = track(total: 5)
        entry.read(5, on: .comick, today: today)
        #expect(entry == track(5, status: 2, total: 5))
    }

    @Test func choosingAChapterFromZeroStartsReading() {
        var entry = track()
        entry.choose(chapter: 2, on: .mangabaka, today: today)
        #expect(entry == track(2, status: 1, start: today))
    }

    @Test func choosingALaterChapterKeepsTheStatus() {
        var entry = track(2, status: 3)
        entry.choose(chapter: 3, on: .mangabaka, today: today)
        #expect(entry == track(3, status: 3))
    }

    @Test func choosingAHalfChapterKeepsIt() {
        var entry = track(4, status: 1, total: 5)
        entry.choose(chapter: 4.5, on: .mangabaka, today: today)
        #expect(entry == track(4.5, status: 1, total: 5))
    }

    @Test func choosingTheTotalCompletes() {
        var entry = track(2, status: 1, total: 5)
        entry.choose(chapter: 5, on: .mangabaka, today: today)
        #expect(entry == track(5, status: 2, total: 5, finish: today))
    }

    @Test func choosingCompletedFillsInChapterAndDay() {
        var entry = track(2, status: 1, total: 5)
        entry.choose(status: 2, on: .mangabaka, today: today)
        #expect(entry == track(5, status: 2, total: 5, finish: today))
    }

    @Test func choosingCompletedKeepsAnOlderFinishDayAndAnUnknownTotal() {
        var entry = track(2, status: 1, finish: earlier)
        entry.choose(status: 2, on: .mangabaka, today: today)
        #expect(entry == track(2, status: 2, finish: earlier))
    }

    @Test func choosingAnotherStatusChangesNothingElse() {
        var entry = track(2, status: 1, total: 5)
        entry.choose(status: 4, on: .mangabaka, today: today)
        #expect(entry == track(2, status: 4, total: 5))
    }
}
