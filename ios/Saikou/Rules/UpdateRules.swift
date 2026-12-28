import Foundation
import SaikouRuntime

/// Which titles an update checks and when it runs on its own. The same settings as on Android.
struct UpdateRules: StoredRules {
    static let key = "library.rules"

    /// The time between two automatic updates. 0 is off.
    var hours = 0
    var wifi = true
    var unmetered = false
    var charging = false

    var categories = CategoryRule()
    /// Whether an automatic update reads the titles' details too.
    var details = false

    var skipUnread = true
    var skipUnstarted = true
    var skipCompleted = true
    var skipUndue = true

    /// Mark the other chapters with a read chapter's number, after reading it and when they are found.
    var copiesAfterReading = false
    var copiesWhenFound = false

    /// Why an update leaves a title out.
    enum Skip: String, Codable, CaseIterable {
        case completed, unread, unstarted, undue, once

        func text(_ count: Int) -> String {
            switch self {
            case .completed: "\(count) completed"
            case .unread: "\(count) with unread chapters"
            case .unstarted: "\(count) not started"
            case .undue: "\(count) not due for a release"
            case .once: "\(count) fetched only once"
            }
        }
    }
}

extension Library {
    /// The rules for an update that nobody asked for go further than those for one by hand.
    func skip(_ item: Listing, automatic: Bool, now: Date = .now, calendar: Calendar = .current) -> UpdateRules.Skip? {
        guard case .online(_, let manga) = item.book.origin, manga.initialized else { return nil }
        if manga.updateStrategy == "ONLY_FETCH_ONCE", !item.chapters.isEmpty { return .once }
        guard automatic else { return nil }
        let rules = updateRules()
        let chapters = item.chapters.filter(item.includesGroup)
        let done = chapters.count { position(item.book, $0)?.finished == true }
        if rules.skipCompleted, manga.status == 2 { return .completed }
        if rules.skipUnread, done < chapters.count { return .unread }
        if rules.skipUnstarted, !chapters.isEmpty, done == 0 { return .unstarted }
        if rules.skipUndue, item.checked != nil, let day = item.schedule?.next,
           let limit = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)),
           // The day was stored as a midnight, maybe of another time zone.
           calendar.startOfDay(for: day) > limit { return .undue }
        return nil
    }

    /// What the last automatic update left out.
    static let skippedKey = "library.skipped"

    static func skippedText(_ data: Data) -> String? {
        guard let counts = try? JSONDecoder().decode([String: Int].self, from: data) else { return nil }
        let parts = UpdateRules.Skip.allCases.compactMap { skip in counts[skip.rawValue].map(skip.text) }
        return parts.isEmpty ? nil : "Last automatic update skipped \(counts.values.reduce(0, +)): " + parts.joined(separator: ", ")
    }
}
