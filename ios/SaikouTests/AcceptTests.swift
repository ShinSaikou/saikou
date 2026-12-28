import Foundation
import SaikouRuntime
import Testing
@testable import Saikou

/// What `Library.accept` takes over from a source's answer.
@MainActor
final class AcceptTests {
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private let library: Library
    private let added = Date(timeIntervalSince1970: 1_770_000_000)
    private let checked = Date(timeIntervalSince1970: 1_771_000_000)

    init() {
        library = Library(folder: folder)
        library.updateRules = { UpdateRules() }
    }

    isolated deinit { try? FileManager.default.removeItem(at: folder) }

    private func chapter(_ url: String, _ number: Double, group: String? = nil, uploaded: Int64 = 0) -> Chapter {
        Chapter(url: url, name: url, dateUpload: uploaded, chapterNumber: number, scanlator: group)
    }

    private func saved(_ chapters: [Chapter], inLibrary: Bool = true) -> Listing {
        let book = Book(source: .restored(id: 1, name: "Test"), manga: Manga(url: "/" + UUID().uuidString, title: "Test"))
        let item = Listing(book: book, chapters: chapters, added: inLibrary ? added : nil)
        library.save(item)
        return item
    }

    private func answer(_ item: Listing, _ chapters: [Chapter]) -> (item: Listing, news: [Chapter]) {
        var fetched = item
        fetched.chapters = chapters
        fetched.checked = checked
        return library.accept(fetched)
    }

    @Test func onlyChaptersThatWereNotThereAreNews() {
        let old = chapter("/1", 1)
        let result = answer(saved([old]), [chapter("/2", 2), old])
        #expect(result.news.map(\.url) == ["/2"])
        #expect(result.item.updates == ["/2": checked])
    }

    @Test func aFirstListIsOnlyNewsForChaptersUploadedAfterTheTitleWasAdded() {
        let result = answer(saved([]), [chapter("/later", 3, uploaded: added.millis + 1),
                                        chapter("/before", 2, uploaded: added.millis - 1),
                                        chapter("/undated", 1)])
        #expect(result.news.map(\.url) == ["/later"])
        #expect(Array(result.item.updates.keys) == ["/later"])
    }

    /// A title checked at noon on the `days`th day after `checked`, added on `checked` with weekly uploads.
    private func check(_ item: Listing, after days: Int) -> Listing {
        var fetched = item
        fetched.checked = Calendar.current.date(byAdding: .day, value: days, to: noon)
        return library.accept(fetched).item
    }

    private var noon: Date { Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: added)! }

    private func day(_ number: Int) -> Date {
        Calendar.current.startOfDay(for: Calendar.current.date(byAdding: .day, value: number, to: noon)!)
    }

    private func weekly(rhythm: Rhythm? = nil) -> Listing {
        var item = saved([15, 8, 1].map { chapter("/\($0)", Double($0), uploaded: day($0 - 22).millis) })
        item.added = noon
        item.rhythm = rhythm
        library.save(item)
        return item
    }

    @Test func aCheckStoresTheEstimate() {
        let result = check(weekly(), after: 1)
        #expect(result.rhythm == Rhythm(days: 7, next: day(7)))
        #expect(Library(folder: folder).listings[result.id]?.rhythm == result.rhythm)
    }

    @Test func aCheckKeepsAChosenInterval() {
        let item = weekly(rhythm: Rhythm(days: 3, chosen: true, next: .distantPast))
        #expect(check(item, after: 1).rhythm == Rhythm(days: 3, chosen: true, next: day(3)))
    }

    /// The expected day is the 7th after the title was added.
    @Test(arguments: [(8, 7), (9, 14)])
    func aCheckHoldsALateDayOnlyForOneDay(checked: Int, expected: Int) {
        let item = weekly(rhythm: Rhythm(days: 7, next: day(7)))
        #expect(check(item, after: checked).rhythm?.next == day(expected))
    }

    @Test func aTitleOutsideTheLibraryHasNoNews() {
        let result = answer(saved([chapter("/1", 1)], inLibrary: false), [chapter("/2", 2), chapter("/1", 1)])
        #expect(result.news.isEmpty)
        #expect(result.item.updates.isEmpty)
    }

    @Test func chaptersOfAnExcludedGroupAreNotNews() {
        var item = saved([chapter("/1", 1)])
        item.excludedScanlators = ["Beta"]
        library.save(item)
        let result = answer(item, [chapter("/2b", 2, group: "Beta"), chapter("/2a", 2, group: "Alpha"), chapter("/1", 1)])
        #expect(result.news.map(\.url) == ["/2a"])
        #expect(result.item.chapters.count == 3)
    }

    @Test func aChapterThatMovedKeepsProgressBookmarkAndUpdateDate() {
        let old = chapter("/old", 1)
        var item = saved([old])
        let found = Date(timeIntervalSince1970: 1_770_500_000)
        item.updates = ["/old": found]
        library.save(item)
        library.record(item, old, page: 2, count: 5)
        library.bookmark(item, old)
        let moved = chapter("/new", 1)
        let result = answer(item, [moved])
        #expect(result.news.isEmpty)
        #expect(result.item.updates == ["/new": found])
        #expect(library.position(item.book, moved)?.page == 2)
        #expect(library.position(item.book, old) == nil)
        #expect(library.bookmarked(result.item, moved))
        let reopened = Library(folder: folder)
        #expect(reopened.position(item.book, moved)?.page == 2)
        #expect(reopened.position(item.book, old) == nil)
    }

    /// A directory in the file's place makes every write of it fail.
    private func block(_ name: String) throws {
        let url = folder.appending(path: name + ".json")
        try? FileManager.default.removeItem(at: url)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
    }

    @Test func aTitleThatCannotBeSavedKeepsItsOldAddressesAndHasNoNews() throws {
        let old = chapter("/old", 1)
        let item = saved([old])
        library.record(item, old, page: 2, count: 5)
        try block(item.id)
        let result = answer(item, [chapter("/2", 2), chapter("/new", 1)])
        #expect(result.news.isEmpty)
        #expect(result.item.chapters.map(\.url) == ["/old"])
        #expect(library.position(item.book, old)?.page == 2)
        #expect(Library(folder: folder).position(item.book, old)?.page == 2)
    }

    @Test func aReturningChapterWhoseNumberWasReadMeanwhileIsStoredAsFinished() {
        var rules = UpdateRules()
        rules.copiesWhenFound = true
        library.updateRules = { rules }
        let left = chapter("/a", 1), other = chapter("/x", 2), version = chapter("/b", 1)
        let item = saved([left, other])
        library.record(item, left, page: 2, count: 5)
        let without = answer(item, [other]).item
        let with = answer(without, [version, other]).item
        library.mark(with, version, read: true)
        #expect(library.position(item.book, left)?.finished == false)
        let result = answer(with, [left, version, other])
        #expect(result.news.isEmpty)
        #expect(Library(folder: folder).position(item.book, left)?.finished == true)
    }

    @Test(arguments: [true, false])
    func nothingCountsAsMarkedWhenTheReadingStateCannotBeStored(_ throughMark: Bool) throws {
        let item = saved([chapter("/1", 1)])
        try block("read-" + item.id)
        let changed = throughMark ? library.mark(item, item.chapters, read: true) : library.setRead(item, item.chapters)
        #expect(changed.isEmpty)
        #expect(library.error != nil)
    }

    @Test func twoCopiesOfANumberThatMoveAtOnceEachKeepTheirOwnState() {
        let first = chapter("/a", 1, group: "Alpha"), second = chapter("/b", 1, group: "Beta")
        let item = saved([first, second])
        library.mark(item, item.chapters, read: true)
        library.bookmark(item, first)
        let movedFirst = chapter("/a2", 1, group: "Alpha"), movedSecond = chapter("/b2", 1, group: "Beta")
        let result = answer(item, [movedFirst, movedSecond])
        #expect(library.position(item.book, movedFirst)?.finished == true)
        #expect(library.position(item.book, movedSecond)?.finished == true)
        #expect(library.bookmarked(result.item, movedFirst))
        #expect(!library.bookmarked(result.item, movedSecond))
        #expect(library.position(item.book, first) == nil)
        #expect(library.position(item.book, second) == nil)
        #expect(result.news.isEmpty)
    }

    @Test func bothNewCopiesOfARemovedChapterTakeItsState() {
        let old = chapter("/a", 1)
        let item = saved([old])
        library.mark(item, item.chapters, read: true)
        let copies = [chapter("/a2", 1, group: "Alpha"), chapter("/b2", 1, group: "Beta")]
        let result = answer(item, copies)
        #expect(copies.map { library.position(item.book, $0)?.finished } == [true, true])
        #expect(library.position(item.book, old) == nil)
        #expect(result.news.isEmpty)
    }

    @Test func anUploadDateTheSourceLeftOutIsKept() {
        let item = saved([chapter("/1", 1, uploaded: 1_000)])
        let result = answer(item, [chapter("/1", 1)])
        #expect(result.item.chapters.map(\.dateUpload) == [1_000])
    }

    @Test(arguments: [true, false])
    func aCopyOfAReadChapterIsMarkedReadWhenFoundIfAskedFor(_ on: Bool) {
        var rules = UpdateRules()
        rules.copiesWhenFound = on
        library.updateRules = { rules }
        let item = saved([chapter("/1a", 1)])
        library.mark(item, item.chapters, read: true)
        let copy = chapter("/1b", 1)
        let result = answer(item, [copy] + item.chapters)
        #expect(result.news.map(\.url) == (on ? [] : ["/1b"]))
        #expect((library.position(item.book, copy)?.finished == true) == on)
    }
}
