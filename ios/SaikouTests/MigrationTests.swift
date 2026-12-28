import Foundation
@testable import SaikouRuntime
import Testing
@testable import Saikou

/// Matching a title, the settings of a migration, and what it writes.
@MainActor
struct MigrationTests {
    private let clock: Int64 = 1_800_000_000_000
    private let added = Date(timeIntervalSince1970: 1_700_000_000)
    private let early = Date(timeIntervalSince1970: 1_750_000_000)
    private let late = Date(timeIntervalSince1970: 1_760_000_000)

    // MARK: TitleMatch

    @Test(arguments: [
        ("First Lantern (Colour) [Extra] <New> {2}", "first lantern"),
        ("  First   Lantern  ", "first lantern"),
        // A bracket that never closes takes the rest, unless too little would be left.
        ("First Lantern (Colour", "first lantern"),
        ("(Extra First Lantern", "extra first lantern"),
        ("(Lantern)", "(lantern)"),
    ])
    func plainLeavesOutWhatIsInBrackets(_ title: String, _ expected: String) {
        #expect(TitleMatch.plain(title) == expected)
    }

    @Test(arguments: [
        ("Re-Lantern: The 2nd!", "re-lantern the 2nd"),
        ("First - Lantern (Extra)", "first lantern"),
        ("Первый Фонарь!", "первый фонарь"),
        ("はじめての灯り", "はじめての灯り"),
        ("Первый Фонарь - часть 2", "первый фонарь"),
    ])
    func wordsKeepsNothingButTheWords(_ title: String, _ expected: String) {
        #expect(TitleMatch.words(title) == expected)
    }

    @Test func similarityRunsFromNothingInCommonToTheSameText() {
        #expect(TitleMatch.similarity("lantern", "lantern") == 1)
        #expect(TitleMatch.similarity("", "") == 1)
        #expect(TitleMatch.similarity("abc", "xyz") == 0)
        #expect(TitleMatch.similarity("lantern", "lanterns") == 0.875)
        #expect(abs(TitleMatch.similarity("kitten", "sitting") - 4.0 / 7) < 1e-9)
    }

    @Test func aPlainSearchAsksForTheTitleAndTheKeywords() {
        #expect(TitleMatch(title: "First Lantern (Extra)").queries == ["First Lantern (Extra)"])
        #expect(TitleMatch(title: "First Lantern", keywords: "  colour ").queries == ["First Lantern colour"])
    }

    @Test func aDeepSearchAlsoAsksForTheLongestAndTheFirstWords() {
        let match = TitleMatch(title: "The Silver Lantern of Dawn", keywords: "colour", deep: true)
        #expect(match.queries == ["the silver lantern of dawn colour", "lantern silver colour", "lantern colour",
                                  "the silver colour", "the colour"])
        #expect(TitleMatch(title: "Lantern", deep: true).queries == ["lantern"])
    }

    private func book(_ title: String, url: String? = nil, source: Int64 = 1) -> Book {
        Book(source: .restored(id: source, name: "Alpha"), manga: Manga(url: url ?? "/" + title, title: title))
    }

    @Test func theBestResultHasToBeAlikeEnough() {
        let match = TitleMatch(title: "abcde")
        // Two of five letters in common is just enough.
        #expect(match.best([book("abxyz")])?.title == "abxyz")
        #expect(match.best([book("avwxyz")]) == nil)
        #expect(match.best([]) == nil)
    }

    @Test func theMostAlikeResultWinsAndTheFirstOfEquals() {
        let match = TitleMatch(title: "First Lantern")
        let near = book("First Lanterns"), exact = book("First Lantern", url: "/one"), again = book("first lantern", url: "/two")
        #expect(match.best([near, exact, again]) == exact)
        #expect(match.best([near, again, exact]) == again)
    }

    @Test func onlyADeepMatchComparesNothingButWords() {
        let books = [book("F.i.r.s.t: L.a.n.t.e.r.n")]
        #expect(TitleMatch(title: "F i r s t L a n t e r n").best(books) == books[0])
        #expect(TitleMatch(title: "First Lantern!!!!!!!!!!!!!!!!!!!!").best([book("First Lantern")]) == nil)
        #expect(TitleMatch(title: "First Lantern!!!!!!!!!!!!!!!!!!!!", deep: true).best([book("First Lantern")]) != nil)
    }

    // MARK: Settings

    @Test func theChosenSourcesKeepTheirOrderAndDropUnknownOnes() {
        let offered = [1, 2, 3].map { Source.restored(id: $0, name: "Alpha") }
        var preferences = SourcePreferences()
        preferences.pinned = ["1"]
        var rules = MigrationRules()
        rules.sources = ["3", "9", "2"]
        #expect(rules.chosen(from: offered, preferences: preferences) == ["3", "2"])
    }

    @Test func withoutChosenSourcesThePinnedOnesOrElseTheEnabledOnesAreTaken() {
        let offered = [1, 2, 3].map { Source.restored(id: $0, name: "Alpha") }
        var preferences = SourcePreferences()
        preferences.hiddenSources = ["2"]
        preferences.pinned = ["3", "2"]
        var rules = MigrationRules()
        rules.sources = ["9"]
        #expect(rules.chosen(from: offered, preferences: preferences) == ["2", "3"])
        preferences.pinned = ["9"]
        #expect(rules.chosen(from: offered, preferences: preferences) == ["1", "3"])
    }

    @Test func eachFlagIsSetAndClearedByItself() {
        var rules = MigrationRules()
        #expect(rules.flags == MigrationFlags.all.rawValue)
        rules[.notes] = false
        #expect(!rules[.notes] && rules[.chapters] && rules[.downloads])
        #expect(rules.flags == 1 | 2 | 8 | 16 | 64)
        rules[.notes] = true
        #expect(rules.flags == MigrationFlags.all.rawValue)
    }

    @Test func theRulesSurviveASaveAndALoad() {
        let name = "migration-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(MigrationRules.load(from: defaults) == MigrationRules())
        var rules = MigrationRules()
        rules.sources = ["2", "1"]
        rules.flags = 3
        (rules.hideUnmatched, rules.hideWithoutUpdates, rules.deep, rules.byChapters) = (true, true, true, true)
        rules.save(to: defaults)
        #expect(MigrationRules.load(from: defaults) == rules)
    }

    // MARK: Writing

    private func chapter(_ url: String, _ number: Double) -> Chapter {
        Chapter(url: url, name: url, chapterNumber: number)
    }

    private func listing(_ source: Int64, _ chapters: [Chapter], added: Date? = nil) -> Listing {
        Listing(book: book("First Lantern", url: "/series", source: source), chapters: chapters, added: added)
    }

    private func position(finished: Bool, visited: Date? = nil, time: Int64? = nil) -> ReadingPosition {
        ReadingPosition(page: 0, count: 0, finished: finished, visited: visited, timeRead: time)
    }

    /// An old title in the library with something of everything, and a target outside of it.
    private func pair() -> (image: LibraryImage, old: String, target: Listing) {
        var old = listing(1, [chapter("/3", 3), chapter("/2", 2), chapter("/1", 1)], added: added)
        old.categories = ["Reading"]
        old.tracks = [Track(trackerId: 2, remoteId: 70, title: "First Lantern", lastChapterRead: 3)]
        old.updates = ["/3": late]
        var meta = AndroidMetadata()
        meta.fields = ["notes": .string("Keep"), "viewer": .int(3), "chapterFlags": .int(5),
                       "titleOverride": .string("My Lantern"), "descriptionOverride": .null]
        meta.chapters["/1"] = ChapterMetadata(dateFetch: 111, bookmark: true)
        old.android = meta
        var image = LibraryImage()
        image.listings[old.id] = old
        image.progress[old.id] = ["/1": position(finished: true, visited: early, time: 100),
                                  "/3": position(finished: true, visited: late, time: 300)]
        return (image, old.id, listing(2, [chapter("/n4", 4), chapter("/n3", 3), chapter("/n2", 2), chapter("/n1", 1)]))
    }

    @Test func chaptersUpToTheFurthestReadOneBecomeRead() throws {
        var (image, old, target) = pair()
        target.chapters += [chapter("/half", 2.5), chapter("/extra", -1)]
        try image.migrate(from: old, to: target, replace: true, flags: .chapters, clock: clock)
        let read = image.progress[target.id, default: [:]].filter(\.value.finished).keys.sorted()
        #expect(read == ["/half", "/n1", "/n2", "/n3"])
        #expect(image.progress[target.id]?["/n2"]?.readModifiedAt == clock)
    }

    @Test func bookmarksAndFetchDatesFollowTheNumberAlsoWhenTakenAway() throws {
        var (image, old, target) = pair()
        var meta = AndroidMetadata()
        meta.chapters["/n2"] = ChapterMetadata(bookmark: true)
        meta.chapters["/n4"] = ChapterMetadata(bookmark: true)
        target.android = meta
        try image.migrate(from: old, to: target, replace: true, flags: .chapters, clock: clock)
        let chapters = try #require(image.listings[target.id]?.android?.chapters)
        #expect(chapters["/n1"]?.bookmark == true)
        #expect(chapters["/n1"]?.bookmarkClock == clock)
        #expect(chapters["/n1"]?.dateFetch == 111)
        #expect(chapters["/n2"]?.bookmark == false)
        #expect(chapters["/n2"]?.bookmarkClock == clock)
        // The old title has no chapter 4.
        #expect(chapters["/n4"]?.bookmark == true)
    }

    @Test func migrateMovesTheHistory() throws {
        var (image, old, target) = pair()
        try image.migrate(from: old, to: target, replace: true, flags: .chapters, clock: clock)
        let new = try #require(image.progress[target.id])
        #expect(new["/n1"]?.visited == early && new["/n1"]?.timeRead == 100)
        #expect(new["/n3"]?.visited == late && new["/n3"]?.timeRead == 300)
        #expect(image.progress[old]?.values.allSatisfy { $0.visited == nil && $0.timeRead == nil } == true)
        #expect(image.progress[old]?["/1"]?.finished == true)
        #expect(image.listings[target.id]?.updates == ["/n3": late])
    }

    @Test func copyCopiesOnlyTheHistoryDates() throws {
        var (image, old, target) = pair()
        try image.migrate(from: old, to: target, replace: false, flags: .chapters, clock: clock)
        #expect(image.progress[target.id]?["/n3"]?.visited == late)
        #expect(image.progress[target.id]?["/n3"]?.timeRead == nil)
        #expect(image.progress[old]?["/3"]?.visited == late)
        #expect(image.progress[old]?["/3"]?.timeRead == 300)
    }

    @Test func historyOfOneNumberGoesToItsFirstListedCopy() throws {
        var (image, old, target) = pair()
        image.listings[old]?.chapters.append(chapter("/1b", 1))
        image.progress[old]?["/1b"] = position(finished: false, visited: late, time: 5)
        target.chapters.append(chapter("/n1b", 1))
        try image.migrate(from: old, to: target, replace: true, flags: .chapters, clock: clock)
        let new = try #require(image.progress[target.id])
        #expect(new["/n1"]?.visited == late && new["/n1"]?.timeRead == 105)
        #expect(new["/n1b"]?.visited == nil && new["/n1b"]?.timeRead == nil)
    }

    @Test func theTargetsCategoriesAreReplaced() throws {
        var (image, old, target) = pair()
        target.categories = ["Held"]
        image.listings[target.id] = target
        try image.migrate(from: old, to: target, replace: true, flags: .categories, clock: clock)
        #expect(image.listings[target.id]?.categories == ["Reading"])
        #expect(image.listings[target.id]?.android?.categoryKeys == [SyncCategory.key(for: "Reading")])
    }

    @Test func tracksAreAddedAndReboundWhateverTheFlags() throws {
        var (image, old, target) = pair()
        image.listings[old]?.tracks?.append(Track(trackerId: 3, remoteId: 8, title: "First Lantern"))
        image.listings[old]?.pendingTracks = [3: 2]
        // Bound to another entry of the service, and further in it.
        target.tracks = [Track(trackerId: 2, remoteId: 71, title: "Other", lastChapterRead: 9)]
        try image.migrate(from: old, to: target, replace: true, flags: [], clock: clock)
        let new = try #require(image.listings[target.id])
        #expect(new.tracks?.map(\.remoteId) == [70, 8])
        #expect(new.pendingTracks == [3: 2])
        #expect(new.trackersModifiedAt == clock)
    }

    @Test(arguments: [(1.0, 3.0), (9.0, 9.0)])
    func aTrackOfTheSameEntryIsNotLowered(_ targets: Double, _ expected: Double) throws {
        var (image, old, target) = pair()
        target.tracks = [Track(trackerId: 2, remoteId: 70, title: "First Lantern", lastChapterRead: targets)]
        try image.migrate(from: old, to: target, replace: true, flags: [], clock: clock)
        #expect(image.listings[target.id]?.tracks?.map(\.lastChapterRead) == [expected])
    }

    @Test(arguments: [nil, 12.0])
    func aReboundTrackTakesOnlyTheOldTitlesWaitingPush(_ waiting: Double?) throws {
        var (image, old, target) = pair()
        if let waiting { image.listings[old]?.pendingTracks = [2: waiting] }
        target.tracks = [Track(trackerId: 2, remoteId: 71, title: "Other")]
        target.pendingTracks = [2: 50]
        try image.migrate(from: old, to: target, replace: true, flags: [], clock: clock)
        let new = try #require(image.listings[target.id])
        #expect(new.tracks?.map(\.remoteId) == [70])
        #expect(new.pendingTracks?[2] == waiting)
    }

    @Test(arguments: [true, false])
    func detailsTheOldTitleLacksClearTheTargets(_ notes: Bool) throws {
        var (image, old, target) = pair()
        image.listings[old]?.android = nil
        var meta = AndroidMetadata()
        meta.fields = ["notes": .string("Mine"), "viewer": .int(2), "chapterFlags": .int(4)]
        target.android = meta
        try image.migrate(from: old, to: target, replace: true, flags: notes ? .notes : [], clock: clock)
        let new = try #require(image.listings[target.id])
        #expect(new.notes == (notes ? "" : "Mine"))
        #expect(new.android?.fields["viewer"] == .int(0))
        #expect(new.android?.fields["chapterFlags"] == .int(0))
    }

    @Test func notesEditedDetailsAndDisplayFlagsAreCarried() throws {
        var (image, old, target) = pair()
        try image.migrate(from: old, to: target, replace: true, flags: .notes, clock: clock)
        let new = try #require(image.listings[target.id])
        #expect(new.notes == "Keep")
        #expect(new.book.title == "My Lantern")
        #expect(new.book.sourceTitle == "My Lantern")
        #expect(new.android?.fields["titleOverride"] == .string("My Lantern"))
        // What the source says stays known.
        #expect(new.android?.fields["title"] == .string("First Lantern"))
        #expect(new.android?.fields["viewer"] == .int(3))
        #expect(new.android?.fields["chapterFlags"] == .int(5))
    }

    @Test func migrateKeepsTheAddedDateAndTakesTheOldTitleOut() throws {
        var (image, old, target) = pair()
        try image.migrate(from: old, to: target, replace: true, flags: .all, clock: clock)
        #expect(image.listings[target.id]?.added == added)
        #expect(image.listings[old]?.added == nil)
        #expect(image.listings[old]?.favoriteModifiedAt == clock)
        #expect(image.listings[old]?.updates.isEmpty == true)
    }

    @Test func copyIsAddedNowAndTheOldTitleStays() throws {
        var (image, old, target) = pair()
        try image.migrate(from: old, to: target, replace: false, flags: .all, clock: clock)
        #expect(image.listings[target.id]?.added == Date(millis: clock))
        #expect(image.listings[old]?.added == added)
        #expect(image.listings[old]?.updates == ["/3": late])
    }

    @Test func dataWithoutItsFlagIsLeftAlone() throws {
        var (image, old, target) = pair()
        target.categories = ["Held"]
        var meta = AndroidMetadata()
        meta.fields = ["notes": .string("Mine")]
        meta.chapters["/n2"] = ChapterMetadata(bookmark: true)
        target.android = meta
        image.listings[target.id] = target
        image.progress[target.id] = ["/n2": position(finished: false)]
        try image.migrate(from: old, to: target, replace: true, flags: [], clock: clock)
        let new = try #require(image.listings[target.id])
        #expect(new.categories == ["Held"])
        #expect(new.notes == "Mine")
        #expect(new.android?.chapters.keys.sorted() == ["/n2"])
        #expect(new.android?.chapters["/n2"]?.bookmark == true)
        #expect(image.progress[target.id]?.keys.sorted() == ["/n2"])
        #expect(image.progress[target.id]?["/n2"]?.finished == false)
        #expect(image.progress[old]?["/3"]?.visited == late)
        #expect(new.updates.isEmpty)
    }

    @Test(arguments: [true, false])
    func aTargetWithoutChaptersThrowsAndChangesNothing(_ stored: Bool) throws {
        var (image, old, target) = pair()
        target.chapters = []
        if stored { image.listings[target.id] = target }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let before = try (encoder.encode(image.listings), encoder.encode(image.progress))
        #expect {
            try image.migrate(from: old, to: target, replace: true, flags: .all, clock: clock)
        } throws: { if case TransferError.empty = $0 { true } else { false } }
        #expect(try encoder.encode(image.listings) == before.0)
        #expect(try encoder.encode(image.progress) == before.1)
    }

    enum Refused: CaseIterable { case itself, localTarget, localOld, notInLibrary }

    @Test(arguments: Refused.allCases)
    func aRefusedMigrationChangesNothing(_ kind: Refused) throws {
        var (image, old, target) = pair()
        var from = old
        let file = Listing(book: Book(filename: "lantern.cbz", title: "First Lantern", pages: 1), chapters: [], added: added)
        switch kind {
        case .itself: target = try #require(image.listings[old])
        case .localTarget: target = file
        case .localOld: image.listings[file.id] = file; from = file.id
        case .notInLibrary: image.listings[old]?.added = nil
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let before = try (encoder.encode(image.listings), encoder.encode(image.progress))
        #expect(throws: TransferError.self) {
            try image.migrate(from: from, to: target, replace: true, flags: .all, clock: clock)
        }
        #expect(try encoder.encode(image.listings) == before.0)
        #expect(try encoder.encode(image.progress) == before.1)
    }
}
