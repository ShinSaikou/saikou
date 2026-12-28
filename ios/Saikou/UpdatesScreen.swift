import SaikouRuntime
import SwiftUI

/// What the Updates list draws: a day, a title with several new chapters that day, or one chapter.
enum UpdateRow: Identifiable {
    case day(Date)
    case fold([ChapterLink], open: Bool)
    case chapter(ChapterLink, inFold: Bool)

    var id: String {
        switch self {
        case .day(let date): "day-\(date.timeIntervalSince1970)"
        // The oldest chapter: a newer one of the same title leaves it in place.
        case .fold(let links, _): "fold-" + (links.last?.id ?? "")
        case .chapter(let link, _): link.id
        }
    }

    /// Chapters of one title that follow each other within a day share a row, which starts closed when
    /// there are more than three. `choices` holds the folds that were tapped, by chapter.
    static func list(_ links: [ChapterLink], choices: [String: Bool], calendar: Calendar = .current) -> [UpdateRow] {
        var rows: [UpdateRow] = []
        var start = 0
        var last: Date?
        while start < links.count {
            let day = calendar.startOfDay(for: links[start].date)
            if day != last { rows.append(.day(day)); last = day }
            var end = start + 1
            while end < links.count, links[end].book.id == links[start].book.id, calendar.startOfDay(for: links[end].date) == day { end += 1 }
            let run = Array(links[start..<end])
            if run.count == 1 { rows.append(.chapter(run[0], inFold: false)) }
            else {
                let open = run.lazy.compactMap { choices[$0.id] }.first ?? (run.count <= 3)
                rows.append(.fold(run, open: open))
                if open { rows += run.map { .chapter($0, inFold: true) } }
            }
            start = end
        }
        return rows
    }
}

/// When the library was last checked for chapters, and what that left out.
struct LastUpdate: View {
    var skips = false
    @AppStorage(Library.lastUpdate) private var time = 0.0
    @AppStorage(Library.skippedKey) private var skipped = Data()

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // A new minute gives a new text.
            TimelineView(.everyMinute) { _ in Text("Library last updated: \(ago)") }
            if skips, let text = Library.skippedText(skipped) { Text(text) }
        }
    }

    private var ago: String {
        let date = Date(timeIntervalSince1970: time)
        if time == 0 { return "Never" }
        return Date.now.timeIntervalSince(date) < 60 ? "Just now" : date.formatted(.relative(presentation: .numeric, unitsStyle: .wide))
    }
}

struct UpdatesScreen: View {
    @Environment(Library.self) private var library
    @Environment(RuntimeModel.self) private var runtime
    @Environment(Downloads.self) private var downloads
    @Environment(\.palette) private var colors
    @State private var reading: ChapterLink?
    @State private var details: Book?
    @State private var filters = false
    @State private var errors = false
    @State private var choices: [String: Bool] = [:]
    @State private var selection = Selection<String>()
    @AppStorage("updates.unread") private var unread = UpdateRule.any
    @AppStorage("updates.started") private var started = UpdateRule.any
    @AppStorage("updates.downloaded") private var downloaded = UpdateRule.any
    @AppStorage("updates.bookmarked") private var bookmarked = UpdateRule.any
    @AppStorage("updates.category") private var category = ""
    @AppStorage("downloadedOnly") private var offline = false
    private var day = DayStyle()

    private var filtered: Bool {
        !category.isEmpty || [unread, started, downloaded, bookmarked].contains { $0 != .any }
    }

    private func matches(_ link: ChapterLink) -> Bool {
        let position = library.position(link.book, link.chapter)
        let item = library.listing(link.book)
        return unread.matches(position?.finished != true)
            && started.matches(position?.finished != true && (position?.page ?? 0) > 0)
            && bookmarked.matches(library.bookmarked(item, link.chapter))
            && downloaded.matches(downloads.keys.contains(Artwork.key(link.book, link.chapter)))
            && (category.isEmpty || library.shelfKeys(item).contains(category))
    }

    var body: some View {
        let links = filtered ? library.updates().filter(matches) : library.updates()
        let rows = UpdateRow.list(links, choices: choices)
        VStack(spacing: 0) {
            if selection.active { selectionBar(links) } else { bar }
            RefreshBanner()
            List {
                LastUpdate(skips: true).italic().font(.subheadline).padding(.horizontal, 16).padding(.vertical, 8)
                    .listRowBackground(colors.surface).modifier(BareRow())
                if links.isEmpty {
                    NoResults(title: filtered ? "No chapters match the active filters." : "New chapters from library updates appear here.")
                        .frame(maxWidth: .infinity, minHeight: 420).listRowBackground(colors.surface).modifier(BareRow())
                }
                ForEach(rows) { row in
                    switch row {
                    case .day(let date):
                        SectionCaption(day(date)).padding(.horizontal, 16).padding(.vertical, 8)
                            .listRowBackground(colors.surface).modifier(BareRow())
                    case .fold(let run, let open): fold(run, open: open, in: links)
                    case .chapter(let link, let inFold): chapter(link, inFold: inFold, in: links)
                    }
                }
            }
            .listStyle(.plain).scrollContentBackground(.hidden).environment(\.defaultMinListRowHeight, 1)
            .refreshable { await refresh() }
        }
        .screenSurface()
        .sheet(isPresented: $filters) {
            UpdateFilters(unread: $unread, started: $started, downloaded: $downloaded, bookmarked: $bookmarked, category: $category)
        }
        .sheet(isPresented: $errors) { UpdateErrors() }
        .navigationDestination(item: $details) { EntryScreen(book: $0) }
        .fullScreenCover(item: $reading) {
            let book = $0.book
            ReaderScreen(item: library.listing(book), chapter: $0.chapter) { details = book }
        }
    }

    private var bar: some View {
        let failed = library.updateErrors.reduce(0) { $0 + $1.items.count }
        return ScreenBar("Updates") {
            if failed > 0 {
                Button("Update errors", image: .errorOutline) { errors = true }
                    .overlay(alignment: .topTrailing) {
                        Text("\(failed)").font(.caption2.bold()).foregroundStyle(.white).padding(.horizontal, 4)
                            .frame(minWidth: 16, minHeight: 16).background(.red, in: Capsule()).padding(4)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }.accessibilityValue("\(failed)")
            }
            Button("Filter updates", image: .filterList) { filters = true }
                .foregroundStyle(filtered ? colors.accent : colors.muted)
            NavigationLink { UpcomingScreen() } label: { Label("Upcoming", image: .calendarMonth) }.accessibilityLabel("Upcoming")
            Button("Update library", image: .refresh) { Task { await refresh() } }
                .disabled(runtime.host == nil || library.refreshing)
        }
    }

    private func selectionBar(_ links: [ChapterLink]) -> some View {
        func act(_ change: (Listing, [Chapter]) -> Void) {
            for (id, links) in Dictionary(grouping: links.filter { selection.contains($0.id) }, by: \.book.id) {
                if let item = library.listings[id] { change(item, links.map(\.chapter)) }
            }
            selection.clear()
        }
        return SelectionBar(count: selection.ids.count) { selection.clear() } actions: {
            Button("Mark as read", image: .doneAll) { act { library.mark($0, $1, read: true) } }
            Button("Mark as unread", image: .removeDone) { act { library.mark($0, $1, read: false) } }
            BarMenu("Selection menu") {
                Button("Bookmark chapter", image: .bookmarkAdd) { act { library.bookmark($0, $1, true) } }
                Button("Unbookmark chapter", image: .bookmarkRemove) { act { library.bookmark($0, $1, false) } }
                Divider()
                Button("Select all") { selection.pick(links.map(\.id)) }
                Button("Invert selection") { selection.invert(in: links.map(\.id)) }
                Button("Deselect all") { selection.clear() }
            }
        }
    }

    // MARK: Rows

    @ViewBuilder private func cover(_ book: Book) -> some View {
        Cover(book: book).frame(width: 48).press("Open \(book.title)", tap: { details = book }, hold: nil)
            .allowsHitTesting(!selection.active)
    }

    private func fold(_ run: [ChapterLink], open: Bool, in links: [ChapterLink]) -> some View {
        let ids = run.map(\.id)
        let selected = ids.allSatisfy(selection.contains)
        let count = AttributedString(localized: "^[\(run.count) chapter](inflect: true)")
        return HStack(spacing: 16) {
            cover(run[0].book)
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(run[0].book.title).font(.subheadline.weight(.medium)).lineLimit(1)
                    Text(count).font(.caption).foregroundStyle(colors.muted)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Image(open ? .expandLess : .expandMore).foregroundStyle(colors.muted).frame(width: 44)
            }.press(run[0].book.title, tap: { for id in ids { choices[id] = !open } },
                    hold: { selection.hold(ids, in: links.map(\.id)) })
                .accessibilityValue("\(run.count) chapters").accessibilityHint(open ? "Hides the chapters" : "Shows the chapters")
        }
        .padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 6)
        .listRowBackground(selected ? colors.selection : colors.surface).modifier(BareRow())
    }

    private func chapter(_ link: ChapterLink, inFold: Bool, in links: [ChapterLink]) -> some View {
        let item = library.listing(link.book)
        let position = library.position(link.book, link.chapter)
        let read = position?.finished == true
        let marked = library.bookmarked(item, link.chapter)
        let selected = selection.contains(link.id)
        let detail = [link.chapter.name, link.chapter.scanlator, position?.reached].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: " · ")
        return HStack(spacing: 16) {
            if inFold { Color.clear.frame(width: 48, height: 1) } else { cover(link.book) }
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    if !inFold { Text(link.book.title).font(.subheadline).lineLimit(1).opacity(read ? 0.38 : 1) }
                    ChapterMark(text: detail, read: read, marked: marked).font(.caption)
                }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .press(link.book.title + ", " + detail, tap: {
                    if selection.active { selection.toggle(link.id) } else { reading = link }
                }, hold: { selection.hold(link.id, in: links.map(\.id)) })
                .accessibilityValue([marked ? "Bookmarked" : "", read ? "Read" : "Unread"].filter { !$0.isEmpty }.joined(separator: ", "))
                .accessibilityAddTraits(selected ? .isSelected : [])
                if !link.book.isLocal && !selection.active { DownloadControl(item: item, chapter: link.chapter) }
            }
        }
        .padding(.leading, 16).padding(.trailing, 8).padding(.vertical, inFold ? 0 : 6)
        .listRowBackground(selected ? colors.selection : colors.surface).modifier(BareRow())
    }

    private func refresh() async {
        if let host = runtime.host { await library.refreshAll(host) }
    }
}
