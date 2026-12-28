import SaikouRuntime
import SwiftUI

/// One search over several sources. It outlives a visit to a result.
@MainActor @Observable
final class SearchRun {
    enum Answer { case waiting, books([Book]), failed(String) }

    private(set) var query = ""
    private(set) var sources: [Source] = []
    private(set) var answers: [String: Answer] = [:]
    private(set) var running = false
    private var task: Task<Void, Never>?

    func start(_ text: String, in sources: [Source], host: ExtensionHost?) {
        let term = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty, let host else { return }
        query = term
        self.sources = sources
        answers = Dictionary(sources.map { ($0.id, .waiting) }, uniquingKeysWith: { $1 })
        task?.cancel()
        running = true
        task = Task {
            // A few at a time, however many sources there are.
            await withTaskGroup(of: Void.self) { group in
                for (n, source) in sources.enumerated() {
                    if n >= 4 { await group.next() }
                    group.addTask { await self.ask(source, host: host) }
                }
            }
            if !Task.isCancelled { running = false }
        }
    }

    func retry(_ source: Source, host: ExtensionHost?) {
        guard let host else { return }
        answers[source.id] = .waiting
        Task { await ask(source, host: host) }
    }

    private func ask(_ source: Source, host: ExtensionHost) async {
        guard !Task.isCancelled else { return }
        let term = query
        var answer: Answer
        do {
            let page = try await host.search(SearchParams(sourceId: source.id, query: term))
            var ids = Set<String>()
            answer = .books(page.mangas.map { Book(source: source, manga: $0) }.filter { ids.insert($0.id).inserted })
        } catch { answer = .failed(message(error)) }
        if !Task.isCancelled && term == query { answers[source.id] = answer }
    }

    func found(_ source: Source) -> Bool {
        if case .books(let books) = answers[source.id] { return !books.isEmpty }
        return false
    }

    /// Pinned sources first, then the last used one, then English, then by language and name.
    static func order(_ sources: [Source], preferences: SourcePreferences) -> [Source] {
        func key(_ source: Source) -> (Int, Int, Int) {
            (preferences.pinned.contains(source.id) ? 0 : 1, source.id == preferences.lastUsed ? 0 : 1, source.lang == "en" ? 0 : 1)
        }
        return sources.sorted { a, b in
            let (x, y) = (key(a), key(b))
            if x != y { return x < y }
            return (languageName(a.lang), a.name.lowercased(), a.id) < (languageName(b.lang), b.name.lowercased(), b.id)
        }
    }
}

struct GlobalSearch: View {
    /// The title to find a replacement for, if there is one.
    var replacing: Replacing?
    @Environment(Catalog.self) private var catalog
    @Environment(RuntimeModel.self) private var runtime
    @Environment(Library.self) private var library
    @Environment(\.palette) private var colors
    @State private var draft: String
    @State private var run = SearchRun()
    @State private var opened: Book?
    @State private var target: Book?
    @State private var more: Source?
    @AppStorage("search.pinned") private var pinnedOnly = false
    @AppStorage("search.found") private var foundOnly = false
    @FocusState private var focused: Bool

    init(replacing: Replacing? = nil, query: String = "") {
        self.replacing = replacing
        _draft = State(initialValue: replacing?.item.book.title ?? query)
    }

    private var sources: [Source] {
        if let replacing { return replacing.sources }
        let all = catalog.visibleSources
        return SearchRun.order(pinnedOnly ? all.filter { catalog.preferences.pinned.contains($0.id) } : all, preferences: catalog.preferences)
    }

    var body: some View {
        VStack(spacing: 0) {
            ScreenBar(replacing == nil ? "Search all sources" : "Find replacement", back: true) { EmptyView() }
            HStack(spacing: 8) {
                TextField("Search every enabled source", text: $draft, prompt: Text("Search every enabled source").foregroundStyle(colors.muted)).autocorrectionDisabled().focused($focused)
                    .submitLabel(.search).onSubmit(submit)
                Button("Search", action: submit).font(.subheadline.weight(.medium)).buttonStyle(.plain)
                    .foregroundStyle(colors.accent).frame(minHeight: 44)
            }.modifier(Outlined()).padding(16)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if replacing == nil {
                        Chip("Pinned", selected: pinnedOnly) { ask(pinned: true) }
                        Chip("All", selected: !pinnedOnly) { ask(pinned: false) }
                        colors.outline.frame(width: 1, height: 32)
                    }
                    Chip("Has results", selected: foundOnly) { foundOnly.toggle() }
                }.padding(.horizontal, 16)
            }.padding(.bottom, 8)
            results
        }.screenSurface()
        .onAppear { if run.query.isEmpty && draft.isEmpty { focused = true } }
        // A search that came with its text starts by itself, once.
        .task(id: runtime.host != nil && catalog.loaded) {
            if catalog.loaded && run.query.isEmpty && !draft.isEmpty { submit() }
        }
        .navigationDestination(item: $more) { SourceScreen(source: $0, query: run.query, replacing: replacing) }
        .navigationDestination(item: $opened) { EntryScreen(book: $0) }
        .migration(of: replacing, to: $target) { opened = $0 }
    }

    @ViewBuilder private var results: some View {
        let found = run.sources.filter(run.found)
        // For a replacement the order of the sources is chosen, so only those with none move down.
        let shown = foundOnly ? found : replacing == nil ? run.sources : found + run.sources.filter { !run.found($0) }
        if runtime.host == nil { RuntimeNotice().frame(maxHeight: .infinity) }
        else if sources.isEmpty && run.sources.isEmpty {
            VStack(spacing: 20) {
                NoResults(title: pinnedOnly && replacing == nil && !catalog.visibleSources.isEmpty ? "You have no pinned sources"
                          : "Install or enable a source to search here.")
                NavigationLink("Manage sources") { LanguageFilter(sources: true) }.foregroundStyle(colors.accent)
            }.frame(maxHeight: .infinity)
        } else if run.query.isEmpty {
            NoResults(title: "Type a title to search every enabled source.").frame(maxHeight: .infinity)
        } else if shown.isEmpty && !run.running {
            NoResults(title: "No source returned a result.").frame(maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(shown, id: \.id) { source in
                        section(source).padding(.vertical, 4)
                        Divider()
                    }
                }
            }.scrollDismissesKeyboard(.immediately)
        }
    }

    @ViewBuilder private func section(_ source: Source) -> some View {
        HStack(spacing: 8) {
            // Two sources may share a name in different languages.
            let shared = run.sources.contains { $0.id != source.id && $0.name == source.name }
            Text((own(source) ? "▶ " : "") + (shared ? "\(source.name) (\(source.lang.uppercased()))" : source.name)).font(.subheadline.weight(.medium)).lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if run.found(source) {
                Button("More from this source") { more = source }.font(.subheadline.weight(.medium)).buttonStyle(.plain)
                    .foregroundStyle(colors.accent)
            }
        }.padding(.horizontal, 16).frame(minHeight: 44)
        switch run.answers[source.id] {
        case .failed(let reason):
            HStack(spacing: 12) {
                Text(reason).font(.footnote).foregroundStyle(colors.muted).frame(maxWidth: .infinity, alignment: .leading)
                Button("Retry") { run.retry(source, host: runtime.host) }.buttonStyle(.borderedProminent).foregroundStyle(colors.onAccent)
            }.padding(.horizontal, 16).padding(.bottom, 12)
        case .books(let books) where books.isEmpty:
            Text("No results").font(.subheadline).foregroundStyle(colors.muted).padding(.horizontal, 16).padding(.bottom, 12)
        case .books(let books):
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 8) { ForEach(books, content: cover) }.padding(.horizontal, 16)
            }.padding(.bottom, 12)
        default: ProgressView().frame(maxWidth: .infinity).padding(24)
        }
    }

    private func cover(_ book: Book) -> some View {
        let saved = library.listings[book.id]?.added != nil
        return VStack(alignment: .leading, spacing: 4) {
            Cover(book: book).opacity(saved ? 0.34 : 1).overlay(alignment: .topLeading) { if saved { InLibraryBadge().padding(4) } }
            Text(book.title).font(.caption).lineLimit(2).multilineTextAlignment(.leading)
        }.frame(width: 110).press(book.title, held: "Open entry", tap: { choose(book) }, hold: replacing.map { _ in { opened = book } })
            .accessibilityValue(saved ? "In library" : "")
    }

    /// Whether the title that is being replaced is from here.
    private func own(_ source: Source) -> Bool {
        if case .online(let old, _) = replacing?.item.book.origin { return old.id == source.id }
        return false
    }

    private func choose(_ book: Book) {
        if let pick = replacing?.pick { pick(book) } else if replacing != nil { target = book } else { opened = book }
    }

    private func submit() {
        focused = false
        run.start(draft, in: sources, host: runtime.host)
    }

    private func ask(pinned: Bool) {
        guard pinned != pinnedOnly else { return }
        pinnedOnly = pinned
        if !run.query.isEmpty { run.start(run.query, in: sources, host: runtime.host) }
    }
}
