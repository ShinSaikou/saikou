import SaikouRuntime
import SwiftUI
import UniformTypeIdentifiers

struct BrowseScreen: View {
    @Environment(RuntimeModel.self) private var runtime
    @Environment(Catalog.self) private var catalog
    @Environment(\.palette) private var colors
    @Environment(\.openURL) private var openURL
    @State private var query = ""
    @State private var extensionQuery = ""
    @State private var searching = false
    @State private var index = 0
    @State private var holding: Source?
    @State private var opened: Listed?
    @State private var repositories = false

    struct Listed: Hashable {
        let source: Source
        var latest = false
    }

    var body: some View {
        let updates = catalog.installed.count(where: \.hasUpdate)
        VStack(spacing: 0) {
            ScreenBar("Browse", query: index == 1 ? $extensionQuery : nil, searching: $searching, prompt: "Search extensions") {
                if index == 0 {
                    NavigationLink { GlobalSearch() } label: { Label("Global search", image: .search) }
                        .accessibilityLabel("Global search")
                }
                if index != 2 {
                    NavigationLink { LanguageFilter(sources: index == 0) } label: { Label("Filter", image: .filterList) }
                        .accessibilityLabel(index == 0 ? "Filter sources" : "Filter languages")
                }
                if index == 2 {
                    Button("Source migration guide", image: .helpOutline) {
                        if let guide = URL(string: "https://shinsaikou.com/docs/migration") { openURL(guide) }
                    }
                }
                if index == 1 {
                    BarMenu("Extensions menu") { Button("Repositories (\(catalog.repos.count))") { repositories = true } }
                }
            }
            TabStrip(labels: ["Sources", updates > 0 ? "Extensions (\(updates))" : "Extensions", "Migrate"], index: $index)
            TabView(selection: $index) {
                sources.tag(0)
                ExtensionList(query: extensionQuery).tag(1)
                MigrateSources().tag(2)
            }.tabViewStyle(.page(indexDisplayMode: .never))
        }
        .screenSurface()
        .onChange(of: index) { searching = false; extensionQuery = "" }
        .task(id: runtime.host != nil) { await reload() }
        .navigationDestination(isPresented: $repositories) { RepositoriesScreen() }
        .navigationDestination(item: $opened) { item in
            if item.source.id == Source.local.id { LocalSource(latest: item.latest) }
            else { SourceScreen(source: item.source, latest: item.latest) }
        }
        .alert(holding.map { $0.id == Source.local.id ? $0.name : "\($0.name) (\($0.lang.uppercased()))" } ?? "",
                            isPresented: presented($holding), presenting: holding) { source in
            let pinned = catalog.preferences.pinned.contains(source.id)
            Button(pinned ? "Unpin" : "Pin") { catalog.pin(source, !pinned) }
            if source.id != Source.local.id { Button("Disable") { catalog.show(source, false) } }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var sources: some View {
        let rows = SourceSection.list(catalog.visibleSources + [.local], preferences: catalog.preferences, query: query)
        return List {
            Group {
                TextField("Search", text: $query, prompt: Text("Search").foregroundStyle(colors.muted)).autocorrectionDisabled().textInputAutocapitalization(.never)
                    .modifier(Outlined()).padding(16)
                if runtime.host == nil { RuntimeNotice().frame(maxWidth: .infinity).padding() }
                else if !catalog.loaded && catalog.error == nil { ProgressView().frame(maxWidth: .infinity).padding() }
                else if let error = catalog.error { Text(error).font(.callout).padding(16) }
                if rows.isEmpty { NoResults(title: "No results found").frame(maxWidth: .infinity).padding(.top, 44) }
                ForEach(rows) { section in
                    if let title = section.title { SectionCaption(title).padding(16) }
                    ForEach(section.sources, id: \.id) { row($0) }
                }
                if query.isEmpty && catalog.loaded && catalog.sources.isEmpty {
                    VStack(spacing: 20) {
                        NoResults(title: "Installed sources appear here. Configure an extension repository to add them.")
                        EmptyAction(title: "Extensions", symbol: .puzzle) { withAnimation { index = 1 } }
                    }.frame(maxWidth: .infinity).padding(.top, 44)
                }
            }.modifier(BareRow()).listRowBackground(colors.surface)
        }
        .listStyle(.plain).scrollContentBackground(.hidden).environment(\.defaultMinListRowHeight, 1)
        .refreshable { await reload() }.scrollDismissesKeyboard(.immediately)
    }

    private func row(_ source: Source) -> some View {
        let pinned = catalog.preferences.pinned.contains(source.id)
        return HStack(spacing: 0) {
            HStack(spacing: 16) {
                SourceIcon(source: source)
                VStack(alignment: .leading, spacing: 4) {
                    Text(source.name).font(.subheadline.weight(.medium)).lineLimit(1)
                    Text(source.id == Source.local.id ? "On this device" : languageName(source.lang)).font(.caption).foregroundStyle(colors.muted)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.press(source.name, held: "Options", tap: { opened = Listed(source: source) }, hold: { holding = source })
            if source.supportsLatest {
                Button("Latest") { opened = Listed(source: source, latest: true) }.font(.subheadline.weight(.medium))
                    .foregroundStyle(colors.accent).padding(.horizontal, 8).frame(minHeight: 44)
            }
            Button(pinned ? "Unpin" : "Pin", image: pinned ? .pushPinFilled : .pushPin) { catalog.pin(source, !pinned) }
                .labelStyle(.iconOnly).foregroundStyle(pinned ? colors.accent : colors.muted).frame(width: 44, height: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 10)
            .overlay(alignment: .bottom) { colors.outline.frame(height: 0.6) }
    }

    private func reload() async {
        guard let host = runtime.host else { return }
        do { try await catalog.reload(host, includeOffers: true) }
        catch is CancellationError {}
        catch { catalog.error = message(error) }
    }
}

/// The last used source, the pinned ones, and the others. Without the first two the list has no
/// headers.
struct SourceSection: Identifiable, Equatable {
    let title: String?
    let sources: [Source]
    var id: String { title ?? "" }

    static func order(_ a: Source, _ b: Source, pinned: Set<String>) -> Bool {
        let (x, y) = (pinned.contains(a.id), pinned.contains(b.id))
        if x != y { return x }
        if (a.id == Source.local.id) != (b.id == Source.local.id) { return b.id == Source.local.id }
        let names = a.name.localizedCaseInsensitiveCompare(b.name)
        return names == .orderedSame ? (a.lang, a.id) < (b.lang, b.id) : names == .orderedAscending
    }

    static func list(_ all: [Source], preferences: SourcePreferences, query: String = "") -> [SourceSection] {
        let term = query.trimmingCharacters(in: .whitespaces)
        let sources = all.filter {
            term.isEmpty || $0.name.localizedCaseInsensitiveContains(term) || $0.lang.localizedCaseInsensitiveContains(term)
                || languageName($0.lang).localizedCaseInsensitiveContains(term)
        }.sorted { order($0, $1, pinned: preferences.pinned) }
        let last = sources.first { $0.id == preferences.lastUsed }
        let pinned = sources.filter { preferences.pinned.contains($0.id) }
        guard last != nil || !pinned.isEmpty else { return sources.isEmpty ? [] : [SourceSection(title: nil, sources: sources)] }
        return [SourceSection(title: "Last used", sources: last.map { [$0] } ?? []),
                SourceSection(title: "Pinned", sources: pinned),
                SourceSection(title: "Other", sources: sources.filter { !preferences.pinned.contains($0.id) })]
            .filter { !$0.sources.isEmpty }
    }
}

private struct LocalSource: View {
    @State var latest: Bool
    @Environment(Library.self) private var library
    @Environment(Catalog.self) private var catalog
    @Environment(Downloads.self) private var downloads
    @State private var importing = false
    @State private var draft = ""
    @State private var query = ""
    @AppStorage(SourceFeed.layoutKey) private var layout = ShelfLayout.compact

    var body: some View {
        let books = LibraryDisplay(sort: latest ? .added : .title, descending: latest).books(
            library.favorites.filter { $0.book.isLocal }, library: library, downloads: downloads, search: query, downloadedOnly: false)
        var options = LibraryDisplay.load()
        let _ = options.layout = layout
        VStack(spacing: 0) {
            ScreenBar("Local source", back: true) {
                LayoutMenu(layout: $layout)
                Button("Import comic", image: .add) { importing = true }
            }
            ScrollView {
                SourceSearchField(text: $draft) { query = draft }
                HStack(spacing: 8) {
                    Chip("Popular", selected: query.isEmpty && !latest) { draft = ""; query = ""; latest = false }
                    Chip("Latest", selected: query.isEmpty && latest) { draft = ""; query = ""; latest = true }
                    if !query.isEmpty { Chip("Close", selected: true) { draft = ""; query = "" } }
                    Spacer(minLength: 0)
                }.padding(.horizontal, 16).padding(.bottom, 4)
                if books.isEmpty {
                    VStack(spacing: 20) {
                        NoResults(title: query.isEmpty ? "Import a comic from Files to read it offline." : "This source returned no entries.")
                        if query.isEmpty { EmptyAction(title: "Import comic", symbol: .add) { importing = true }.disabled(library.importing) }
                    }.padding(.top, 60)
                } else { BookGrid(books: books, options: options, browse: false) }
            }.scrollDismissesKeyboard(.immediately)
        }.screenSurface()
        .onAppear { if !library.incognito { catalog.preferences.lastUsed = Source.local.id } }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.zip, .pdf, UTType(filenameExtension: "cbz") ?? .archive]) { result in
            do {
                let url = try result.get()
                Task { await library.importComic(url) }
            } catch { library.error = error.localizedDescription }
        }
    }
}
