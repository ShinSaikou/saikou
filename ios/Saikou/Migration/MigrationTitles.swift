import SaikouRuntime
import SwiftUI

/// The sources the library has titles from, to move them to another one.
struct MigrateSources: View {
    private struct Row: Identifiable {
        let source: Source
        let count: Int
        let installed: Bool
        var id: String { source.id }
    }

    @Environment(Library.self) private var library
    @Environment(Catalog.self) private var catalog
    @Environment(\.palette) private var colors
    @AppStorage("migrate.byCount") private var byCount = false
    @AppStorage("migrate.descending") private var descending = false
    @State private var opened: Source?

    private var rows: [Row] {
        var found: [String: (Source, Int)] = [:]
        for item in library.favorites {
            if case .online(let source, _) = item.book.origin { found[source.id] = (source, (found[source.id]?.1 ?? 0) + 1) }
        }
        let rows = found.values.map { source, count in
            let live = catalog.sources.first { $0.id == source.id }
            return Row(source: live ?? source, count: count, installed: live != nil)
        }.sorted {
            if byCount && $0.count != $1.count { return $0.count < $1.count }
            return ($0.source.name.lowercased(), $0.id) < ($1.source.name.lowercased(), $1.id)
        }
        return descending ? rows.reversed() : rows
    }

    var body: some View {
        let rows = rows
        Group {
            if rows.isEmpty { NoResults(title: "Add online entries to your library to migrate them.").frame(maxHeight: .infinity) }
            else {
                List {
                    Group {
                        HStack(spacing: 0) {
                            Text("Select a source to migrate from").font(.subheadline.weight(.medium)).foregroundStyle(colors.muted)
                                .frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader)
                            Button(byCount ? "Sort by name" : "Sort by count", image: byCount ? .numbers : .sortByAlpha) { byCount.toggle() }
                                .frame(width: 44, height: 44)
                            Button(descending ? "Ascending" : "Descending", image: descending ? .arrowDownward : .arrowUpward) { descending.toggle() }
                                .frame(width: 44, height: 44)
                        }.labelStyle(.iconOnly).buttonStyle(.plain).padding(.leading, 16).padding(.trailing, 8)
                        ForEach(rows) { row in
                            HStack(spacing: 16) {
                                SourceIcon(source: row.source)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(row.source.name).font(.subheadline.weight(.medium)).lineLimit(1)
                                    HStack(spacing: 8) {
                                        if !row.source.lang.isEmpty { Text(languageName(row.source.lang)).foregroundStyle(colors.muted) }
                                        if !row.installed && catalog.loaded { Text("Not installed").foregroundStyle(.red) }
                                    }.font(.caption)
                                }.frame(maxWidth: .infinity, alignment: .leading)
                                Text("\(row.count)").font(.caption.weight(.semibold)).foregroundStyle(colors.onUnread)
                                    .padding(.horizontal, 8).padding(.vertical, 3).background(colors.unread, in: .rect(cornerRadius: 6))
                            }
                            .padding(.horizontal, 16).padding(.vertical, 8)
                            .press(row.source.name, tap: { opened = row.source }, hold: nil)
                            .accessibilityValue(row.count == 1 ? "1 entry" : "\(row.count) entries")
                        }
                    }.modifier(BareRow()).listRowBackground(colors.surface)
                }.listStyle(.plain).scrollContentBackground(.hidden).environment(\.defaultMinListRowHeight, 1)
            }
        }.navigationDestination(item: $opened) { MigrateEntries(source: $0) }
    }
}

private struct MigrateEntries: View {
    let source: Source
    @Environment(Library.self) private var library
    @Environment(\.palette) private var colors
    @State private var selection = Selection<String>()
    @State private var migrating: [String] = []
    @State private var details: Book?

    var body: some View {
        let items = library.favorites.filter {
            if case .online(let source, _) = $0.book.origin { return source.id == self.source.id }
            return false
        }.sorted { $0.book.title.localizedStandardCompare($1.book.title) == .orderedAscending }
        VStack(spacing: 0) {
            ScreenBar(source.name, back: true, leave: selection.active ? { selection.clear() } : nil) { EmptyView() }
            if items.isEmpty { NoResults(title: "No entries are left from this source.").frame(maxHeight: .infinity) }
            else {
                List {
                    ForEach(items) { row($0) }
                    Color.clear.frame(height: 88).modifier(BareRow()).listRowBackground(colors.surface)
                }.listStyle(.plain).scrollContentBackground(.hidden)
                .overlay(alignment: .bottomTrailing) {
                    if selection.active {
                        FloatingButton(title: "Continue", symbol: .arrowForward) {
                            migrating = selection.ids.sorted(by: items.map(\.id))
                            selection.clear()
                        }.transition(.scale(scale: 0.8, anchor: .bottomTrailing).combined(with: .opacity))
                    }
                }.animation(.easeOut(duration: 0.15), value: selection.active)
            }
        }.screenSurface()
        .navigationDestination(isPresented: Binding { !migrating.isEmpty } set: { if !$0 { migrating = [] } }) { MigrationScreen(ids: migrating) }
        .navigationDestination(item: $details) { EntryScreen(book: $0) }
    }

    private func row(_ item: Listing) -> some View {
        let picked = selection.contains(item.id)
        return HStack(spacing: 16) {
            Cover(book: item.book).frame(width: 48).press("Open entry", tap: { details = item.book }, hold: nil)
            Text(item.book.title).font(.subheadline.weight(.medium)).lineLimit(2).frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                .press(item.book.title, tap: { selection.toggle(item.id) }, hold: nil).accessibilityAddTraits(picked ? .isSelected : [])
        }.padding(.horizontal, 16).padding(.vertical, 6).background(picked ? colors.selection : .clear)
            .modifier(BareRow()).listRowBackground(colors.surface)
    }
}
