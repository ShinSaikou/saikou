import Foundation
import SaikouRuntime
import Testing
@testable import Saikou

/// The start of the day this many days from today.
private func inDays(_ count: Int) -> Date {
    Calendar.current.date(byAdding: .day, value: count, to: Calendar.current.startOfDay(for: .now))!
}

@MainActor
final class CadenceTests {
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private let library: Library
    private var rules: UpdateRules = {
        var rules = UpdateRules()
        rules.hours = 12
        return rules
    }()
    private let expected = Rhythm(days: 7, next: inDays(3))

    init() { library = Library(folder: folder) }

    isolated deinit { try? FileManager.default.removeItem(at: folder) }

    /// A title in the library with two chapters, `read` of them read.
    private func title(status: Int = 1, strategy: String = "ALWAYS_UPDATE", saved: Bool = true, read: Int = 2,
                       rhythm: Rhythm? = nil, chapters: Int = 2) -> Listing {
        let manga = Manga(url: "/" + UUID().uuidString, title: "First Lantern", status: status, updateStrategy: strategy)
        var item = Listing(book: Book(source: .restored(id: 1, name: "Alpha"), manga: manga),
                           chapters: (0..<chapters).map { Chapter(url: "/\($0)", name: "\($0)", chapterNumber: Double($0)) },
                           added: saved ? .now : nil, checked: .now)
        item.rhythm = rhythm ?? expected
        library.save(item)
        library.mark(item, Array(item.chapters.prefix(read)), read: true)
        return item
    }

    private func cadence(_ item: Listing) -> Cadence {
        let rules = rules
        library.updateRules = { rules }
        return library.cadence(item)
    }

    private let chosen = Rhythm(days: 3, chosen: true, next: inDays(2))

    @Test func fetchOnceComesBeforeEverySkipAndAutomaticUpdatesBeingOff() {
        let item = title(status: 2, strategy: "ONLY_FETCH_ONCE", read: 0)
        #expect(cadence(item) == .skipped(.once))
        rules.hours = 0
        #expect(cadence(item) == .skipped(.once))
    }

    @Test func fetchOnceWithoutChaptersIsNotSkipped() {
        #expect(cadence(title(strategy: "ONLY_FETCH_ONCE", read: 0, chapters: 0)) == .estimated(expected))
    }

    @Test func withAutomaticUpdatesOffNoSkipRuleApplies() {
        rules.hours = 0
        #expect(cadence(title(read: 0)) == .predicted(expected))
        #expect(cadence(title(rhythm: chosen)) == .predicted(chosen))
        #expect(cadence(title(status: 2, read: 0)) == .ended)
    }

    @Test(arguments: [(2, 0, UpdateRules.Skip.completed), (1, 1, .unread), (2, 1, .completed)])
    func theSkipRulesComeInOrder(status: Int, read: Int, reason: UpdateRules.Skip) {
        #expect(cadence(title(status: status, read: read, rhythm: chosen)) == .skipped(reason))
    }

    @Test func anUnstartedTitleIsSkippedOnceUnreadOnesAreNot() {
        rules.skipUnread = false
        #expect(cadence(title(read: 0)) == .skipped(.unstarted))
    }

    @Test func withPredictionOffEveryUpdateChecksEvenAChosenOrCompletedTitle() {
        rules.skipUndue = false
        rules.skipCompleted = false
        #expect(cadence(title(rhythm: chosen)) == .always)
        #expect(cadence(title(status: 2)) == .always)
    }

    @Test func aChosenIntervalBeatsBeingCompleted() {
        rules.skipCompleted = false
        #expect(cadence(title(status: 2, rhythm: chosen)) == .chosen(chosen))
    }

    @Test func aCompletedTitleThatIsStillCheckedHasEnded() {
        rules.skipCompleted = false
        #expect(cadence(title(status: 2)) == .ended)
    }

    @Test func anOngoingTitleIsEstimated() {
        #expect(cadence(title()) == .estimated(expected))
    }

    @Test func aTitleNeverCheckedWithoutChaptersIsUnknown() {
        var item = title(read: 0, chapters: 0)
        (item.rhythm, item.checked) = (nil, nil)
        library.save(item)
        #expect(cadence(item) == .unknown)
    }

    @Test func aTitleOutsideTheLibraryOnlyHasThePrediction() {
        let item = title(saved: false, read: 0, rhythm: chosen)
        #expect(cadence(item) == .predicted(chosen))
    }

    @Test func aComicFromFilesIsUnknown() {
        let item = Listing(book: Book(filename: "local", title: "Beta", pages: 1), chapters: [])
        #expect(cadence(item) == .unknown)
    }
}

struct CadenceTextTests {
    private static func rhythm(_ next: Int, days: Int = 7, chosen: Bool = false) -> Rhythm {
        Rhythm(days: days, chosen: chosen, next: inDays(next))
    }

    @Test(arguments: [
        (Cadence.skipped(.once), "N/A", "Not checked by updates"), (.ended, "N/A", "No release predicted"),
        (.unknown, "N/A", "No release predicted"), (.skipped(.completed), "Skipped", "Skipped, completed"),
        (.skipped(.unread), "Skipped", "Skipped while unread"), (.skipped(.unstarted), "Skipped", "Skipped until started"),
        (.always, "Every update", "Checked every update"),
        (.chosen(rhythm(3, days: 1, chosen: true)), "Every day", "Every day"),
        (.chosen(rhythm(3, days: 5, chosen: true)), "Every 5 days", "Every 5 days"),
    ])
    func captionAndLabelWithoutADate(cadence: Cadence, caption: String, label: String) {
        #expect(cadence.caption == caption)
        #expect(cadence.label == label)
    }

    @Test(arguments: [(-4, "Today", "today"), (0, "Today", "today"), (1, "1 day", "tomorrow"), (5, "5 days", "in 5 days")])
    func aDayThatPassedReadsAsToday(next: Int, caption: String, when: String) {
        let estimated = Cadence.estimated(Self.rhythm(next)), predicted = Cadence.predicted(Self.rhythm(next))
        #expect(estimated.caption == caption && predicted.caption == caption)
        #expect(estimated.label == "Next check " + when)
        #expect(predicted.label == "Next release " + when)
    }

    @Test(arguments: [
        (Cadence.skipped(.once), "This entry is only fetched once, so library updates do not check it."),
        (.skipped(.completed), "Automatic updates skip completed entries, so this entry is not checked."),
        (.skipped(.unread), "Automatic updates skip entries with unread chapters, so this entry waits until you read them."),
        (.skipped(.unstarted), "Automatic updates skip entries you have not started, so this entry waits until you read a chapter."),
        (.always, "Predict next release time is off in Settings > Library, so every automatic update checks this entry."),
        (.ended, "This entry is completed, so no release is predicted."),
        (.unknown, "No release is predicted yet. A prediction comes from this entry’s release dates after a library update."),
        (.chosen(rhythm(1, days: 1, chosen: true)), "You set this entry to be checked every 1 day."),
        (.chosen(rhythm(1, days: 14, chosen: true)), "You set this entry to be checked every 14 days."),
        (.estimated(rhythm(1, days: 1)), "New chapters are predicted about every 1 day, from this entry’s release dates."),
        (.predicted(rhythm(1)), "New chapters are predicted about every 7 days, from this entry’s release dates."),
    ])
    func theTextSaysWhy(cadence: Cadence, text: String) {
        #expect(cadence.text == text)
    }

    private static let off: String? = "Automatic updates are off, so this entry is checked when you update the library."
    private static let outside: String? = "Library updates check this entry once it is in your library."
    private static let refresh: String? = "Refreshing this entry always checks it."

    @Test(arguments: [
        (Cadence.predicted(rhythm(1)), true, off), (.predicted(rhythm(1)), false, outside),
        (.unknown, false, outside), (.unknown, true, nil), (.skipped(.completed), true, refresh),
        (.skipped(.unread), true, refresh), (.skipped(.unstarted), true, refresh), (.skipped(.once), true, nil),
        (.always, true, nil), (.ended, true, nil), (.estimated(rhythm(1)), true, nil),
        (.chosen(rhythm(1, chosen: true)), true, nil),
    ])
    func theNoteSaysWhatStillChecksTheTitle(cadence: Cadence, saved: Bool, note: String?) {
        #expect(cadence.note(saved: saved) == note)
    }
}
