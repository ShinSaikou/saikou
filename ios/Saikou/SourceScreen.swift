import SaikouRuntime
import SwiftUI

/// What a source's listing holds. It outlives a visit to one of its titles.
@MainActor @Observable
final class SourceFeed {
    enum Mode { case popular, latest, search }
    nonisolated static let layoutKey = "source.layout"

    let source: Source
    private(set) var mode: Mode
    private(set) var books: [Book] = []
    private(set) var loading = false
    private(set) var failure: String?
    private(set) var hasMore = false
    private(set) var defaults: [SaikouRuntime.Filter] = []
    /// The filters in force; nil for the source's own.
    private(set) var filters: [SaikouRuntime.Filter]?
    /// The text in the field, which counts once it is submitted.
    var query: String
    var selection = Selection<String>()
    private var submitted: String
    private var page = 0
    private var task: Task<Void, Never>?

    init(source: Source, latest: Bool = false, query: String = "") {
        self.source = source
        self.query = query
        submitted = query
        mode = query.isEmpty ? (latest ? .latest : .popular) : .search
    }

    var started: Bool { page > 0 || task != nil }

    func start(_ host: ExtensionHost) {
        guard !started else { return }
        reload(host)
        Task { defaults = (try? await host.filters(sourceId: source.id)) ?? [] }
    }

    func show(_ mode: Mode, host: ExtensionHost?) {
        self.mode = mode
        query = ""
        submitted = ""
        filters = nil
        reload(host)
    }

    func submit(_ host: ExtensionHost?) {
        submitted = query.trimmingCharacters(in: .whitespacesAndNewlines)
        // No text and no filters is no search.
        mode = submitted.isEmpty && filters == nil ? .popular : .search
        reload(host)
    }

    func apply(_ values: [SaikouRuntime.Filter], host: ExtensionHost?) {
        filters = values == defaults ? nil : values
        submit(host)
    }

    func reload(_ host: ExtensionHost?) {
        task?.cancel()
        task = nil
        books = []
        page = 0
        hasMore = false
        loading = false
        selection.clear()
        load(host)
    }

    /// The next page, or the one that failed once more.
    func load(_ host: ExtensionHost?) {
        guard let host, !loading else { return }
        loading = true
        failure = nil
        let (mode, text, filters, next) = (mode, submitted, filters, page + 1)
        task = Task {
            do {
                let params = BrowseParams(sourceId: source.id, page: next)
                let result = switch mode {
                case .popular: try await host.popular(params)
                case .latest: try await host.latest(params)
                case .search: try await host.search(SearchParams(sourceId: source.id, page: next, query: text, filters: filters))
                }
                try Task.checkCancellation()
                var seen = Set(books.map(\.id))
                let new = result.mangas.map { Book(source: source, manga: $0) }.filter { seen.insert($0.id).inserted }
                books += new
                page = next
                // A source that keeps sending what it sent has no more.
                hasMore = result.hasNextPage && !new.isEmpty
            } catch {
                guard !Task.isCancelled else { return }
                failure = message(error)
            }
            loading = false
        }
    }
}

struct SourceScreen: View {
    let source: Source
    private let replacing: Replacing?
    @State private var feed: SourceFeed
    @Environment(RuntimeModel.self) private var runtime
    @Environment(Catalog.self) private var catalog
    @Environment(Library.self) private var library
    @Environment(\.palette) private var colors
    @AppStorage(SourceFeed.layoutKey) private var layout = ShelfLayout.compact
    @AppStorage(NewTitles.key) private var defaultCategory = NewTitles.ask
    @State private var editing = false
    @State private var browsing = false
    @State private var settings = false
    @State private var adding: [Listing] = []
    @State private var choosing = false
    @State private var notice: String?
    @State private var opened: Book?
    @State private var target: Book?

    init(source: Source, latest: Bool = false, query: String = "", replacing: Replacing? = nil) {
        self.source = source
        self.replacing = replacing
        _feed = State(initialValue: SourceFeed(source: source, latest: latest, query: query))
    }

    private var website: URL? { source.website }
    private var shown: [Book] {
        catalog.preferences.hideSaved == true ? feed.books.filter { library.listings[$0.id]?.added == nil } : feed.books
    }

    var body: some View {
        @Bindable var feed = feed
        let books = shown
        var options = LibraryDisplay.load()
        let _ = options.layout = layout
        VStack(spacing: 0) {
            if feed.selection.active { selectionBar(books) } else { bar }
            ScrollView {
                SourceSearchField(text: $feed.query) { feed.submit(runtime.host) }
                chips
                if books.isEmpty { state }
                else {
                    BookGrid(books: books, options: options, selection: replacing == nil ? $feed.selection : nil, pick: replacing.map { replacing in
                        { if let pick = replacing.pick { pick($0) } else { target = $0 } }
                    }) {
                        if feed.hasMore && feed.failure == nil { feed.load(runtime.host) }
                    }
                    if feed.loading { ProgressView().padding(24) }
                    else if let failure = feed.failure { problem(failure) }
                }
            }.scrollDismissesKeyboard(.immediately)
        }
        .screenSurface().notice($notice)
        .navigationDestination(item: $opened) { EntryScreen(book: $0) }
        .migration(of: replacing, to: $target) { opened = $0 }
        .task(id: runtime.host != nil) {
            guard let host = runtime.host else { return }
            if !feed.started && !library.incognito { catalog.preferences.lastUsed = source.id }
            feed.start(host)
        }
        // With every title of a page hidden there is no last one to ask for the next.
        .onChange(of: feed.loading) { if !feed.loading && shown.isEmpty && feed.hasMore && feed.failure == nil { feed.load(runtime.host) } }
        .navigationDestination(isPresented: $settings) { SourceSettings(source: source) }
        .sheet(isPresented: $browsing) { if let website { SourceBrowser(url: website) { feed.reload(runtime.host) } } }
        .sheet(isPresented: $editing) {
            FilterSheet(filters: feed.filters ?? feed.defaults, defaults: feed.defaults) { feed.apply($0, host: runtime.host) }
        }
        .sheet(isPresented: $choosing, onDismiss: finishAdding) {
            AssignCategories(ids: Set(adding.map(\.id)), adding: adding)
        }
    }

    private var bar: some View {
        ScreenBar(source.name, back: true) {
            LayoutMenu(layout: $layout)
            if !feed.defaults.isEmpty {
                Button(feed.filters == nil ? "Filter" : "Filters applied", image: .filterList) { editing = true }
                    .foregroundStyle(feed.filters == nil ? colors.muted : colors.accent)
            }
            BarMenu("Source menu") {
                Button("Source settings") { settings = true }
                if website != nil { Button("Open in WebView") { browsing = true } }
            }
        }
    }

    private var chips: some View {
        HStack(spacing: 8) {
            Chip("Popular", selected: feed.mode == .popular) { feed.show(.popular, host: runtime.host) }
            if source.supportsLatest { Chip("Latest", selected: feed.mode == .latest) { feed.show(.latest, host: runtime.host) } }
            if feed.mode == .search { Chip("Close", selected: true) { feed.show(.popular, host: runtime.host) } }
            Spacer(minLength: 0)
        }.padding(.horizontal, 16).padding(.bottom, 4)
    }

    @ViewBuilder private var state: some View {
        Group {
            if let failure = feed.failure { problem(failure) }
            else if runtime.host == nil { RuntimeNotice() }
            else if feed.loading || feed.hasMore || !feed.started { ProgressView() }
            else { NoResults(title: "This source returned no entries.") }
        }.frame(maxWidth: .infinity).padding(.top, 60)
    }

    private func problem(_ text: String) -> some View {
        VStack(spacing: 12) {
            Text(text).font(.subheadline).multilineTextAlignment(.center)
            HStack(spacing: 8) {
                Button("Retry") { feed.load(runtime.host) }.buttonStyle(.borderedProminent).foregroundStyle(colors.onAccent)
                if website != nil { Button("Open in WebView") { browsing = true }.buttonStyle(.bordered) }
            }
        }.padding(24)
    }

    private func selectionBar(_ books: [Book]) -> some View {
        SelectionBar(count: feed.selection.ids.count) { feed.selection.clear() } actions: {
            Button("Add to library", image: .libraryAdd) { add(books) }
            Button("Select all", image: .selectAll) { feed.selection.pick(books.map(\.id)) }
            Button("Invert selection", image: .flipToBack) { feed.selection.invert(in: books.map(\.id)) }
        }
    }

    // MARK: Adding

    private func add(_ books: [Book]) {
        adding = books.filter { feed.selection.contains($0.id) && library.listings[$0.id]?.added == nil }.map(library.listing)
        guard !adding.isEmpty else {
            feed.selection.clear()
            notice = "Everything selected is already in your library"
            return
        }
        let shelves = library.shelves
        if let shelf = shelves.first(where: { $0.key == defaultCategory }) { finish(to: [shelf.name]) }
        else if shelves.isEmpty || defaultCategory == NewTitles.none { finish(to: []) }
        else { choosing = true }
    }

    private func finish(to names: Set<String>) {
        for item in adding { library.add(item, to: names) }
        finishAdding()
    }

    /// The selection stays when the categories were cancelled, for another try.
    private func finishAdding() {
        let count = adding.count { library.listings[$0.id]?.added != nil }
        adding = []
        guard count > 0 else { return }
        feed.selection.clear()
        notice = count == 1 ? "Added 1 entry to your library" : "Added \(count) entries to your library"
    }
}

/// The field at the top of a source's listing.
struct SourceSearchField: View {
    @Binding var text: String
    let submit: () -> Void
    @FocusState private var focused: Bool
    @Environment(\.palette) private var colors

    var body: some View {
        HStack(spacing: 8) {
            TextField("Search this source", text: $text, prompt: Text("Search this source").foregroundStyle(colors.muted)).focused($focused).submitLabel(.search).onSubmit(submit)
                .autocorrectionDisabled().textInputAutocapitalization(.never)
            Button("Search") { focused = false; submit() }.font(.subheadline.weight(.medium)).buttonStyle(.plain)
                .foregroundStyle(colors.accent).frame(minHeight: 44)
        }.modifier(Outlined()).padding(16)
    }
}

struct LayoutMenu: View {
    @Binding var layout: ShelfLayout

    var body: some View {
        Menu {
            Picker("Display mode", selection: $layout) {
                ForEach([ShelfLayout.comfortable, .compact, .list], id: \.self) { Text($0.title).tag($0) }
            }
        } label: { Label("Display mode", image: layout == .list ? .viewList : .viewModule) }
    }
}

// MARK: Filters

private struct FilterSheet: View {
    @State var filters: [SaikouRuntime.Filter]
    let defaults: [SaikouRuntime.Filter]
    let apply: ([SaikouRuntime.Filter]) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var colors

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Filters").font(.title2).padding(.horizontal, 24).padding(.top, 28).padding(.bottom, 8).accessibilityAddTraits(.isHeader)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(filters.indices, id: \.self) { FilterRow(field: $filters[$0]) }
                }
            }.scrollDismissesKeyboard(.immediately)
            HStack(spacing: 8) {
                Spacer()
                Button("Reset") { filters = defaults }.buttonStyle(.plain).font(.subheadline.weight(.medium))
                    .foregroundStyle(colors.accent).padding(.horizontal, 16).frame(minHeight: 44)
                Button("Apply") { apply(filters); dismiss() }.buttonStyle(.borderedProminent).foregroundStyle(colors.onAccent)
            }.padding(.horizontal, 16).padding(.vertical, 12)
        }
        .foregroundStyle(colors.ink).background(colors.bar.ignoresSafeArea())
        .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
    }
}

private struct FilterRow: View {
    @Binding var field: SaikouRuntime.Filter
    var depth = 0
    @State private var open = false
    @Environment(\.palette) private var colors

    var body: some View {
        content.padding(.leading, CGFloat(depth) * 16)
    }

    @ViewBuilder private var content: some View {
        switch field {
        case .header(let name): heading(name)
        case .separator: Divider().padding(.vertical, 8)
        case let .text(name, state):
            TextField(name, text: Binding(get: { state }, set: { field = .text(name: name, state: $0) }))
                .autocorrectionDisabled().modifier(Outlined()).padding(.horizontal, 24).padding(.vertical, 4)
        case let .checkbox(name, state):
            SheetRow.check(name, Binding(get: { state }, set: { field = .checkbox(name: name, state: $0) })).buttonStyle(.plain)
        case let .tristate(name, state): tristate(name, state)
        case let .select(name, values, state):
            LabeledContent(name) {
                Picker(name, selection: Binding(get: { state }, set: { field = .select(name: name, values: values, state: $0) })) {
                    ForEach(values.indices, id: \.self) { Text(values[$0]).tag($0) }
                }.labelsHidden()
            }.font(.subheadline).padding(.leading, 24).padding(.trailing, 12).frame(minHeight: 46)
        case let .sort(name, values, state):
            heading(name)
            ForEach(values.indices, id: \.self) { sort(name, values, state, $0) }
        case let .group(name, children): group(name, children)
        }
    }

    private func heading(_ name: String) -> some View {
        SectionCaption(name, accent: true).padding(.horizontal, 24).padding(.top, 12).padding(.bottom, 4)
    }

    private func tristate(_ name: String, _ state: Int) -> some View {
        let symbol: ImageResource = state == 0 ? .checkBoxOutlineBlank : state == 1 ? .checkBox : .indeterminateCheckBox
        return Button { field = .tristate(name: name, state: (state + 1) % 3) } label: {
            HStack(spacing: 24) {
                Image(symbol)
                    .foregroundStyle(state == 0 ? colors.muted : state == 1 ? colors.accent : .red)
                Text(name).font(.subheadline.weight(.medium)).strikethrough(state == 2).foregroundStyle(state == 2 ? .red : colors.ink)
                Spacer(minLength: 0)
            }.padding(.horizontal, 24).frame(minHeight: 46).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(name).accessibilityValue(state == 0 ? "Any" : state == 1 ? "Included" : "Excluded")
    }

    /// Another key keeps the direction; the same one turns it round.
    private func sort(_ name: String, _ values: [String], _ state: SortSelection?, _ index: Int) -> some View {
        let active = state?.index == index
        let ascending = state?.ascending ?? true
        return Button {
            field = .sort(name: name, values: values, state: SortSelection(index: index, ascending: active ? !ascending : ascending))
        } label: {
            HStack(spacing: 24) {
                Image(active ? .radioButtonChecked : .radioButtonUnchecked)
                    .foregroundStyle(active ? colors.accent : colors.muted)
                Text(values[index]).font(.subheadline.weight(.medium))
                Spacer(minLength: 0)
                if active { Image(ascending ? .arrowUpward : .arrowDownward).foregroundStyle(colors.accent) }
            }.padding(.horizontal, 24).frame(minHeight: 46).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(values[index]).accessibilityAddTraits(active ? .isSelected : [])
            .accessibilityValue(active ? (ascending ? "Ascending" : "Descending") : "")
    }

    @ViewBuilder private func group(_ name: String, _ children: [SaikouRuntime.Filter]) -> some View {
        Button { withAnimation(.easeOut(duration: 0.15)) { open.toggle() } } label: {
            HStack {
                Text(name).font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, alignment: .leading)
                Image(open ? .expandLess : .expandMore).foregroundStyle(colors.muted)
            }.padding(.horizontal, 24).frame(minHeight: 48).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(name).accessibilityValue(open ? "Open" : "Closed")
        if open {
            ForEach(children.indices, id: \.self) { i in
                FilterRow(field: Binding(get: {
                    if case .group(_, let current) = field, current.indices.contains(i) { return current[i] }
                    return children[i]
                }, set: { replacement in
                    guard case .group(_, var current) = field, current.indices.contains(i) else { return }
                    current[i] = replacement
                    field = .group(name: name, state: current)
                }), depth: depth + 1)
            }
        }
    }
}

struct RetryView: View {
    let reason: String
    let retry: () -> Void
    var body: some View {
        VStack(spacing: 14) {
            Text(reason).multilineTextAlignment(.center).font(.callout)
            Button("Try again", action: retry).buttonStyle(.bordered)
        }.padding()
    }
}
