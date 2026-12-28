import Foundation
import SaikouRuntime

/// How often a title has new chapters and when the next one should come, estimated as on Android.
/// It stays on this device: neither the sync nor a backup takes it along.
struct Rhythm: Codable, Equatable {
    static let choices = [1, 2, 3, 5, 7, 10, 14, 21, 28]
    static let longest = 28

    /// The days from one release to the next, going by past ones unless they were chosen.
    var days: Int
    var chosen = false
    var next: Date
}

extension Listing {
    /// What the last check worked out.
    var schedule: Rhythm? { rhythm ?? (chapters.isEmpty && checked == nil ? nil : predicted(now: checked ?? .now)) }

    /// The estimate as of `now`. An expected day holds until the title was checked two days after it,
    /// so that a release that is a day late isn't skipped.
    func predicted(now: Date, calendar: Calendar = .current) -> Rhythm {
        func days(from start: Date, to end: Date) -> Int { calendar.dateComponents([.day], from: start, to: end).day ?? 0 }
        let chosen = rhythm?.chosen == true ? rhythm?.days : nil
        var result = Rhythm(days: chosen ?? usualDays(calendar), chosen: chosen != nil, next: rhythm?.next ?? .distantPast)
        let today = calendar.startOfDay(for: now)
        if (-1...1).contains(days(from: today, to: result.next)) { return result }
        let last = calendar.startOfDay(for: fetched > 0 ? Date(millis: fetched) : added ?? now)
        let passed = max(0, days(from: last, to: today))
        // After ten misses the title is looked for half as often. As on Android the day itself still
        // counts in the days above, so it can lie in the past: the next update then checks the title.
        var step = result.days
        if chosen == nil { while step < Rhythm.longest, passed / step >= 10 { step = min(Rhythm.longest, step * 2) } }
        result.next = calendar.date(byAdding: .day, value: (passed / step + 1) * result.days, to: last) ?? today
        return result
    }

    /// The lower median of the days between the last releases. A week when there are too few of them.
    private func usualDays(_ calendar: Calendar) -> Int {
        let chapters = chapters.filter(includesGroup)
        func gaps(_ times: [Int64]) -> [Int]? {
            let days = Set(times.filter { $0 > 0 }.map { calendar.startOfDay(for: Date(millis: $0)) })
                .sorted(by: >).prefix(chapters.count <= 8 ? 3 : 10)
            guard days.count >= 3 else { return nil }
            return zip(days, days.dropFirst()).map { calendar.dateComponents([.day], from: $1, to: $0).day ?? 1 }.sorted()
        }
        let found = gaps(chapters.map(\.dateUpload))
            // A chapter that isn't in the updates was there when the title was added.
            ?? gaps(chapters.map { chapter in
                if let found = android?.chapters[chapter.url]?.dateFetch, found > 0 { return found }
                return (updates[chapter.url] ?? added)?.millis ?? 0
            })
        return found.map { min(Rhythm.longest, max(1, $0[($0.count - 1) / 2])) } ?? 7
    }
}

/// Whether and when automatic updates check a title, as its hourglass says.
enum Cadence: Equatable {
    case skipped(UpdateRules.Skip)
    /// Every update checks it.
    case always
    case ended, unknown
    case chosen(Rhythm), estimated(Rhythm)
    /// No automatic update acts on the estimate.
    case predicted(Rhythm)

    private static func distance(_ rhythm: Rhythm) -> Int {
        let calendar = Calendar.current
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: .now), to: rhythm.next).day ?? 0
    }

    private static func days(_ count: Int) -> String { count == 1 ? "1 day" : "\(count) days" }

    /// What fits under the hourglass.
    var caption: String {
        switch self {
        case .skipped(.once), .ended, .unknown: "N/A"
        case .skipped: "Skipped"
        case .always: "Every update"
        case .chosen: label
        // A day that has passed reads as today: the next update is the first that can act on it.
        case .estimated(let rhythm), .predicted(let rhythm): Self.distance(rhythm) <= 0 ? "Today" : Self.days(Self.distance(rhythm))
        }
    }

    /// The same in full, for VoiceOver.
    var label: String {
        func coming(_ what: String, _ rhythm: Rhythm) -> String {
            let days = Self.distance(rhythm)
            return what + (days <= 0 ? " today" : days == 1 ? " tomorrow" : " in \(days) days")
        }
        return switch self {
        case .skipped(.completed): "Skipped, completed"
        case .skipped(.unread): "Skipped while unread"
        case .skipped(.unstarted): "Skipped until started"
        case .skipped: "Not checked by updates"
        case .always: "Checked every update"
        case .ended, .unknown: "No release predicted"
        case .chosen(let rhythm): rhythm.days == 1 ? "Every day" : "Every \(rhythm.days) days"
        case .estimated(let rhythm): coming("Next check", rhythm)
        case .predicted(let rhythm): coming("Next release", rhythm)
        }
    }

    var text: String {
        switch self {
        case .skipped(.completed): "Automatic updates skip completed entries, so this entry is not checked."
        case .skipped(.unread): "Automatic updates skip entries with unread chapters, so this entry waits until you read them."
        case .skipped(.unstarted): "Automatic updates skip entries you have not started, so this entry waits until you read a chapter."
        case .skipped: "This entry is only fetched once, so library updates do not check it."
        case .always: "Predict next release time is off in Settings > Library, so every automatic update checks this entry."
        case .ended: "This entry is completed, so no release is predicted."
        case .unknown: "No release is predicted yet. A prediction comes from this entry’s release dates after a library update."
        case .chosen(let rhythm): "You set this entry to be checked every \(Self.days(rhythm.days))."
        case .estimated(let rhythm), .predicted(let rhythm):
            "New chapters are predicted about every \(Self.days(rhythm.days)), from this entry’s release dates."
        }
    }

    /// What does check the title when no automatic update does.
    func note(saved: Bool) -> String? {
        switch self {
        case .predicted where saved: "Automatic updates are off, so this entry is checked when you update the library."
        case .predicted, .unknown: saved ? nil : "Library updates check this entry once it is in your library."
        case .skipped(let reason) where reason != .once: "Refreshing this entry always checks it."
        default: nil
        }
    }

    var rhythm: Rhythm? {
        switch self {
        case .chosen(let rhythm), .estimated(let rhythm), .predicted(let rhythm): rhythm
        default: nil
        }
    }
}

extension Library {
    func cadence(_ item: Listing) -> Cadence {
        guard case .online(_, let manga) = item.book.origin else { return .unknown }
        let rules = updateRules()
        // Updates never check a title outside the library, so only the prediction is left for it.
        let automatic = rules.hours > 0 && item.added != nil
        if let reason = skip(item, automatic: automatic), reason != .undue { return .skipped(reason) }
        if automatic, !rules.skipUndue { return .always }
        let schedule = item.schedule
        if automatic, let schedule, schedule.chosen { return .chosen(schedule) }
        if manga.status == 2 { return .ended }
        guard let schedule else { return .unknown }
        return automatic ? .estimated(schedule) : .predicted(schedule)
    }

    /// Sets the days between two checks of a title. Nil goes back to the estimate.
    func check(_ item: Listing, every days: Int?) {
        guard var item = listings[item.id], days != nil || item.rhythm?.chosen == true else { return }
        item.rhythm = Rhythm(days: days ?? 0, chosen: days != nil, next: item.schedule?.next ?? .distantPast)
        item.rhythm = item.predicted(now: .now)
        save(item)
    }

    /// The titles with a release expected from today on, by its day. An update has to be able to find it.
    func upcoming(_ filter: CategoryRule, now: Date = .now, calendar: Calendar = .current) -> [(day: Date, books: [Book])] {
        let today = calendar.startOfDay(for: now), categories = updateRules().categories
        let rows = favorites.compactMap { item -> (day: Date, book: Book)? in
            let own = shelfKeys(item)
            guard case .online(_, let manga) = item.book.origin, [1, 4].contains(manga.status), manga.updateStrategy != "ONLY_FETCH_ONCE",
                  categories.allows(own), filter.allows(own), let next = item.schedule?.next, next >= today else { return nil }
            return (calendar.startOfDay(for: next), item.book)
        }
        return Dictionary(grouping: rows, by: \.day).sorted { $0.key < $1.key }.map { day, rows in
            (day, rows.map(\.book).sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending })
        }
    }
}

/// The filter of the Upcoming list.
struct UpcomingRules: StoredRules {
    static let key = "upcoming.rules"
    var categories = CategoryRule()
}
