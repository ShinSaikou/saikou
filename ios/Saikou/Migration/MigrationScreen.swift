import SaikouRuntime
import SwiftUI

/// Moves titles to other sources: which sources to search, then what they found.
struct MigrationScreen: View {
    private enum Step { case sources, search(Listing, [Source]), list(MigrationRun, [Source]) }

    let ids: [String]
    @State private var step = Step.sources
    @Environment(Library.self) private var library

    var body: some View {
        switch step {
        case .sources: MigrationSources(count: items.count, start: start)
        case .search(let item, let sources): GlobalSearch(replacing: Replacing(item: item, sources: sources))
        case .list(let run, let sources): MigrationList(run: run, sources: sources)
        }
    }

    private var items: [Listing] { ids.compactMap { library.listings[$0] }.filter { $0.added != nil && !$0.book.isLocal } }

    private func start(_ sources: [Source], _ keywords: String) {
        let items = items
        if items.count == 1 { step = .search(items[0], sources) }
        else { step = .list(MigrationRun(items, library: library, rules: .load(), keywords: keywords), sources) }
    }
}

extension MigrationRules {
    /// The chosen sources in their order, or else the pinned ones, or else all that aren't disabled.
    func chosen(from offered: [Source], preferences: SourcePreferences) -> [String] {
        let known = Set(offered.map(\.id))
        let saved = sources.filter(known.contains)
        if !saved.isEmpty { return saved }
        let pinned = offered.map(\.id).filter(preferences.pinned.contains)
        return pinned.isEmpty ? offered.map(\.id).filter { !preferences.hiddenSources.contains($0) } : pinned
    }
}

// MARK: Sources

private struct MigrationSources: View {
    let count: Int
    let start: ([Source], String) -> Void
    @Environment(Catalog.self) private var catalog
    @Environment(RuntimeModel.self) private var runtime
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var colors
    @State private var chosen: [String]?
    @State private var asking = false

    /// What can be chosen, by name.
    private var offered: [Source] {
        catalog.sources.filter { catalog.preferences.includes(language: $0.lang) && !(catalog.preferences.hideAdult && $0.contentWarning == .nsfw) }
            .sorted { ($0.name.lowercased(), languageName($0.lang), $0.id) < ($1.name.lowercased(), languageName($1.lang), $1.id) }
    }

    var body: some View {
        let offered = offered
        let picked = (chosen ?? []).compactMap { id in offered.first { $0.id == id } }
        let others = offered.filter { chosen?.contains($0.id) != true }
        VStack(spacing: 0) {
            ScreenBar("Migrate", back: true) {
                Button("Select all", image: .selectAll) { set(picked.map(\.id) + others.map(\.id)) }
                Button("Select none", image: .deselect) { set([]) }
                BarMenu("Sources menu") {
                    Button("Select enabled sources") { set(offered.map(\.id).filter { !catalog.preferences.hiddenSources.contains($0) }) }
                    Button("Select pinned sources") { set(offered.map(\.id).filter(catalog.preferences.pinned.contains)) }
                }
            }.disabled(chosen == nil)
            if runtime.host == nil { RuntimeNotice().frame(maxHeight: .infinity) }
            else if chosen == nil { ProgressView().frame(maxHeight: .infinity) }
            else if offered.isEmpty { NoResults(title: "Install or enable a source to search here.").frame(maxHeight: .infinity) }
            else {
                List {
                    let languages = Set(offered.map(\.lang)).count > 1
                    if !picked.isEmpty {
                        caption("Selected")
                        ForEach(picked, id: \.id) { row($0, on: true, language: languages, moves: picked.count > 1) }
                            .onMove { from, to in
                                var ids = picked.map(\.id)
                                ids.move(fromOffsets: from, toOffset: to)
                                set(ids)
                            }
                    }
                    if !others.isEmpty {
                        caption("Available")
                        ForEach(others, id: \.id) { row($0, on: false, language: languages, moves: false) }
                    }
                    Color.clear.frame(height: 88).modifier(BareRow()).listRowBackground(colors.surface)
                }
                .listStyle(.plain).scrollContentBackground(.hidden).environment(\.defaultMinListRowHeight, 1)
                .overlay(alignment: .bottomTrailing) {
                    FloatingButton(title: "Continue", symbol: .arrowForward) {
                        if count == 1 { start(picked, "") } else { asking = true }
                    }.disabled(picked.isEmpty || count == 0)
                }
            }
        }
        .screenSurface().animation(.default, value: chosen)
        .onChange(of: catalog.loaded, initial: true) {
            if catalog.loaded && chosen == nil { chosen = MigrationRules.load().chosen(from: offered, preferences: catalog.preferences) }
        }
        .onChange(of: count, initial: true) { if count == 0 { dismiss() } }
        .sheet(isPresented: $asking) {
            MigrationOptions { keywords in
                asking = false
                start(picked, keywords)
            }
        }
    }

    private func set(_ ids: [String]) {
        chosen = ids
        MigrationRules.change { $0.sources = ids }
    }

    private func caption(_ title: String) -> some View {
        SectionCaption(title).padding(16).modifier(BareRow()).listRowBackground(colors.surface)
    }

    private func row(_ source: Source, on: Bool, language: Bool, moves: Bool) -> some View {
        HStack(spacing: 12) {
            ExtensionIcon(address: catalog.icons[source.pkgName], size: 24)
            Text(source.name).font(.subheadline).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            if language {
                Text(source.lang == "all" ? "MULTI" : source.lang.uppercased()).font(.caption).padding(.horizontal, 8).padding(.vertical, 2)
                    .background(colors.raised, in: Capsule())
            }
            if moves { Image(.dragHandle).foregroundStyle(colors.muted) }
        }
        .padding(.horizontal, 16).frame(minHeight: 56)
        .press(source.name, tap: { set(on ? (chosen ?? []).filter { $0 != source.id } : (chosen ?? []) + [source.id]) }, hold: nil)
        .accessibilityValue(languageName(source.lang)).accessibilityAddTraits(on ? .isSelected : [])
        .modifier(BareRow()).listRowBackground(colors.surface)
    }
}

// MARK: Options

private struct MigrationOptions: View {
    let start: (String) -> Void
    @State private var rules = MigrationRules.load()
    @State private var keywords = ""
    @Environment(\.palette) private var colors

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ChipRow("Data to migrate", [("Chapters", $rules[.chapters]), ("Categories", $rules[.categories]), ("Custom cover", $rules[.cover]),
                                                ("Downloaded chapters", $rules[.downloads]), ("Notes", $rules[.notes])], inset: 0)
                    Toggle("Delete downloads of current entry after migration", isOn: $rules[.removeDownloads])
                    Divider()
                    TextField("Additional keywords", text: $keywords, prompt: Text("Additional keywords (optional)").foregroundStyle(colors.muted))
                        .autocorrectionDisabled().textInputAutocapitalization(.never).modifier(Outlined())
                    Text("Helps narrow down search results by adding additional keywords").font(.caption).foregroundStyle(colors.muted)
                        .padding(.horizontal, 16)
                    Toggle("Hide entries without a match", isOn: $rules.hideUnmatched)
                    option("Hide entries without newer chapters", "Only show entry if the match has additional chapters", $rules.hideWithoutUpdates)
                    Divider()
                    HStack(spacing: 16) {
                        Image(.warning)
                        Text("These options are slow and dangerous and may lead to restrictions from sources").font(.subheadline)
                    }.foregroundStyle(.red)
                    option("Advanced search mode", "Breaks down the title into keywords for a wider search", $rules.deep)
                    option("Match based on chapter number",
                           "If enabled, chooses the match furthest ahead. Otherwise, picks the first match by source priority.", $rules.byChapters)
                }.padding(.horizontal, 16).padding(.top, 28).padding(.bottom, 12).toggleStyle(CheckStyle())
            }.scrollDismissesKeyboard(.immediately)
            Divider()
            Button { start(keywords) } label: { Text("Continue").frame(maxWidth: .infinity, minHeight: 32) }
                .buttonStyle(.borderedProminent).foregroundStyle(colors.onAccent).padding(.horizontal, 16).padding(.vertical, 8)
        }
        .foregroundStyle(colors.ink).background(colors.bar.ignoresSafeArea())
        .onChange(of: rules) { _, rules in rules.save() }
        .presentationDetents([.large]).presentationDragIndicator(.visible)
    }

    private func option(_ title: String, _ note: String, _ value: Binding<Bool>) -> some View {
        Toggle(isOn: value) {
            Text(title)
            Text(note).font(.footnote).foregroundStyle(colors.muted)
        }
    }
}

/// The button that floats over the end of a list.
struct FloatingButton: View {
    let title: String
    var symbol: ImageResource?
    let action: () -> Void
    @Environment(\.palette) private var colors
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                if let symbol { Image(symbol) }
                Text(title).font(.subheadline.weight(.medium))
            }
            .padding(.horizontal, symbol == nil ? 26 : 20).frame(minHeight: 56).foregroundStyle(colors.onContainer)
            .background { RoundedRectangle(cornerRadius: 16).fill(colors.container).shadow(color: .black.opacity(0.18), radius: 5, y: 4) }
        }.buttonStyle(.plain).opacity(enabled ? 1 : 0.5).padding(16)
    }
}
