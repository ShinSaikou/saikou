import SaikouRuntime
import SwiftUI

struct HistoryScreen: View {
    @Environment(Library.self) private var library
    @Environment(Downloads.self) private var downloads
    @Environment(\.palette) private var colors
    @State private var query = ""
    @State private var searching = false
    @State private var clear = false
    @State private var reading: ChapterLink?
    @State private var details: Book?
    @State private var removing: Set<String> = []
    @State private var asking = false
    @State private var selection = Selection<String>()
    @State private var notice: String?
    @AppStorage("history.hideAdult") private var hideAdult = false
    @AppStorage("downloadedOnly") private var offline = false
    private var day = DayStyle()

    var body: some View {
        let all = library.history
        let shown = hideAdult ? all.filter { link in
            if case .online(let source, _) = link.book.origin { return source.contentWarning != .nsfw }
            return true
        } : all
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let links = term.isEmpty ? shown : shown.filter { $0.book.title.localizedCaseInsensitiveContains(term) }
        let days = Dictionary(grouping: links) { Calendar.current.startOfDay(for: $0.date) }
        VStack(spacing: 0) {
            if selection.active { selectionBar(links.map(\.book.id)) } else { bar }
            if links.isEmpty {
                NoResults(title: !term.isEmpty ? "No entries match that search"
                          : all.isEmpty ? "Reading history appears after you open a chapter." : "NSFW entries are hidden.")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(days.keys.sorted(by: >), id: \.self) { date in
                        SectionCaption(day(date)).padding(.horizontal, 16).padding(.vertical, 8)
                            .listRowBackground(colors.surface).modifier(BareRow())
                        ForEach(days[date] ?? [], id: \.book.id) { row($0, in: links) }
                    }
                }
                .listStyle(.plain).scrollContentBackground(.hidden).environment(\.defaultMinListRowHeight, 1)
                .scrollDismissesKeyboard(.immediately)
            }
        }
        .screenSurface().notice($notice)
        .alert("Clear reading history?", isPresented: $clear) {
            Button("Cancel", role: .cancel) {}
            Button("Clear", role: .destructive) {
                library.forgetHistory(of: Set(library.listings.keys))
                notice = "Reading history cleared"
            }
        } message: { Text("Every entry leaves the history. Library entries and read chapters stay as they are.") }
        .alert("Remove from history", isPresented: $asking) {
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) {
                library.forgetHistory(of: removing)
                notice = "Entry removed from history"
                selection.clear()
            }
        } message: {
            if removing.count == 1, let id = removing.first, let item = library.listings[id] {
                Text("\(item.book.title) leaves the history, with the reading time recorded for it. Read chapters stay read.")
            } else {
                Text("Remove \(removing.count) entries from history? Their reading time goes with them; read chapters stay read.")
            }
        }
        .navigationDestination(item: $details) { EntryScreen(book: $0) }
        .fullScreenCover(item: $reading) {
            let book = $0.book
            ReaderScreen(item: library.listing(book), chapter: $0.chapter) { details = book }
        }
    }

    private var bar: some View {
        ScreenBar("History", query: $query, searching: $searching) {
            Button(hideAdult ? "Show NSFW entries" : "Hide NSFW entries", image: .noAdultContent) { hideAdult.toggle() }
                .foregroundStyle(hideAdult ? colors.accent : colors.muted)
            Button("Clear history", image: .deleteSweep) { clear = true }
        }
    }

    private func selectionBar(_ all: [String]) -> some View {
        SelectionBar(count: selection.ids.count) { selection.clear() } actions: {
            Button("Remove", image: .delete) { removing = selection.ids; asking = true }
            BarMenu("Selection menu") {
                Button("Select all") { selection.pick(all) }
                Button("Deselect all") { selection.clear() }
            }
        }
    }

    private func row(_ link: ChapterLink, in links: [ChapterLink]) -> some View {
        let id = link.book.id
        let selected = selection.contains(id)
        let time = link.date.formatted(date: .omitted, time: .shortened)
        let number = link.chapter.chapterNumber
        let detail = number < 0 || link.book.isLocal ? time
            : "Chapter " + number.formatted(.number.grouping(.never).precision(.fractionLength(0...3))) + " - " + time
        return HStack(spacing: 16) {
            Cover(book: link.book).frame(width: 48).press("Open entry", tap: { details = link.book }, hold: nil)
                .allowsHitTesting(!selection.active)
            VStack(alignment: .leading, spacing: 4) {
                Text(link.book.title).font(.subheadline.weight(.medium)).lineLimit(2)
                Text(detail).font(.caption).foregroundStyle(colors.muted).lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .press(link.book.title, tap: { selection.active ? selection.toggle(id) : resume(link) },
                   hold: { selection.hold(id, in: links.map(\.book.id)) })
            .accessibilityValue(detail).accessibilityAddTraits(selected ? .isSelected : [])
            if !selection.active {
                Button("Delete", image: .delete) { removing = [id]; asking = true }
                    .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(colors.muted).frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
        }
        .padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 10)
        .overlay(alignment: .bottom) { colors.outline.frame(height: 0.6) }
        .listRowBackground(selected ? colors.selection : colors.surface).modifier(BareRow())
    }

    private func resume(_ link: ChapterLink) {
        let item = library.listing(link.book).forReading(downloadedOnly: offline, downloads: downloads)
        guard let chapter = library.resume(item, from: link.chapter) else { notice = "There’s no next chapter yet"; return }
        reading = ChapterLink(book: link.book, chapter: chapter, date: .now)
    }
}
