import SaikouRuntime
import SwiftUI

enum UpdateRule: String, CaseIterable, Codable {
    case any = "Any", include = "Include", exclude = "Exclude"
    func matches(_ value: Bool) -> Bool { self == .any || (self == .include) == value }
}

struct UpdateFilters: View {
    @Binding var unread: UpdateRule
    @Binding var started: UpdateRule
    @Binding var downloaded: UpdateRule
    @Binding var bookmarked: UpdateRule
    @Binding var category: String
    @Environment(Library.self) private var library
    @State private var tab = 0

    var body: some View {
        OptionsSheet(tabs: library.shelves.isEmpty ? ["Filter"] : ["Filter", "Categories"], tab: $tab) {
            if tab == 0 {
                SheetRow.rule("Downloaded", $downloaded)
                SheetRow.rule("Unread", $unread)
                SheetRow.rule("Started", $started)
                SheetRow.rule("Bookmarked", $bookmarked)
            } else {
                SheetRow.radio("All", category.isEmpty) { category = "" }
                ForEach(library.shelves) { shelf in SheetRow.radio(shelf.name, category == shelf.key) { category = shelf.key } }
            }
        }
    }
}

extension Listing {
    // Android's Updates view requires a recent upload fetched after the title
    // joined the library. Recover that history on imports and older iOS restores.
    mutating func recoverUpdates(now: Date = .now) {
        guard let added, let metadata = android,
              let since = Calendar.current.date(byAdding: .month, value: -3, to: now)?.millis else { return }
        let joined = added.millis
        let latest = now.millis
        for chapter in chapters where chapter.dateUpload > since && updates[chapter.url] == nil {
            if let fetched = metadata.chapters[chapter.url]?.dateFetch, fetched > joined, fetched <= latest {
                updates[chapter.url] = Date(millis: fetched)
            }
        }
    }

    /// The day the next chapter should come, going by past ones. A series that ended has none.
    func expectedRelease(now: Date, calendar: Calendar) -> Date? {
        guard case .online(_, let manga) = book.origin, [0, 1, 3, 4].contains(manga.status),
              manga.updateStrategy != "ONLY_FETCH_ONCE", let (last, days) = rhythm(now: now, calendar: calendar) else { return nil }
        let elapsed = max(0, calendar.dateComponents([.day], from: last, to: calendar.startOfDay(for: now)).day ?? 0)
        return calendar.date(byAdding: .day, value: (elapsed / days + 1) * days, to: last)
    }

    /// The expected day an update waits for. It holds until the title was checked two days after it, so
    /// that a release that is a day late isn't skipped.
    func dueRelease(calendar: Calendar) -> Date? {
        guard let checked, let (last, days) = rhythm(now: checked, calendar: calendar) else { return nil }
        let elapsed = max(0, (calendar.dateComponents([.day], from: last, to: calendar.startOfDay(for: checked)).day ?? 0) - 1)
        return calendar.date(byAdding: .day, value: max(1, (elapsed + days - 1) / days) * days, to: last)
    }

    /// The day of the last release and the days between two of them: the lower median of the recent
    /// ones, within 1 and 28, as on Android.
    private func rhythm(now: Date, calendar: Calendar) -> (last: Date, days: Int)? {
        func recent(_ times: [Int64]) -> [Date] {
            let days = Set(times.filter { $0 > 0 && $0 <= now.millis }.map { calendar.startOfDay(for: Date(millis: $0)) })
            return Array(days.sorted(by: >).prefix(chapters.count <= 8 ? 3 : 10))
        }
        let uploads = recent(chapters.map(\.dateUpload))
        // A chapter that isn't in the updates was there when the title was added.
        let fetches = recent(chapters.map { chapter in
            if let found = android?.chapters[chapter.url]?.dateFetch, found > 0 { return found }
            return (updates[chapter.url] ?? added)?.millis ?? 0
        })
        let dates = uploads.count >= 3 ? uploads : fetches
        guard let last = uploads.first ?? fetches.first ?? checked else { return nil }
        var interval = 7
        if dates.count >= 3 {
            let ranges = zip(dates, dates.dropFirst()).compactMap { calendar.dateComponents([.day], from: $1, to: $0).day }.sorted()
            if !ranges.isEmpty { interval = min(28, max(1, ranges[(ranges.count - 1) / 2])) }
        }
        let start = calendar.startOfDay(for: last)
        let elapsed = max(0, calendar.dateComponents([.day], from: start, to: calendar.startOfDay(for: now)).day ?? 0)
        while interval < 28 && elapsed / interval >= 10 { interval = min(28, interval * 2) }
        return (start, interval)
    }
}

struct UpcomingScreen: View {
    @Environment(Library.self) private var library
    @Environment(\.palette) private var colors
    private var relative = DayStyle()

    var body: some View {
        let calendar = Calendar.current
        let now = Date.now
        let predictions = library.favorites.compactMap { item -> (Date, Book)? in
            item.expectedRelease(now: now, calendar: calendar).map { ($0, item.book) }
        }
        let days = Dictionary(grouping: predictions, by: \.0)
        VStack(spacing: 0) {
            ScreenBar("Upcoming", back: true) { EmptyView() }
            if days.isEmpty { NoResults(title: "No releases are predicted yet. Predictions come from the dates of past chapters.").frame(maxHeight: .infinity) }
            else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        Text("Estimated from past releases. Dates may change.").font(.footnote).foregroundStyle(colors.muted)
                        ForEach(days.keys.sorted(), id: \.self) { day in
                            HStack(spacing: 8) {
                                SectionCaption(relative(day))
                                Text("\(days[day]?.count ?? 0)").font(.caption2.weight(.medium)).foregroundStyle(colors.onUnread)
                                    .padding(.horizontal, 6).padding(.vertical, 2).background(colors.unread, in: Capsule())
                            }
                            ForEach((days[day] ?? []).map(\.1)) { book in
                                NavigationLink { EntryScreen(book: book) } label: {
                                    HStack(spacing: 16) {
                                        Cover(book: book).frame(width: 42)
                                        Text(book.title)
                                        Spacer()
                                    }.contentShape(Rectangle())
                                }.buttonStyle(.plain)
                            }
                        }
                    }.padding()
                }
            }
        }.screenSurface()
    }
}
