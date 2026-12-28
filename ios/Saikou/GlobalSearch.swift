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
    var original: Listing?
    @Environment(Catalog.self) private var catalog
    @Environment(RuntimeModel.self) private var runtime
    @Environment(Library.self) private var library
    @Environment(\.palette) private var colors
    @State private var draft: String
    @State private var run = SearchRun()
    @State private var target: Book?
    @State private var more: Source?
    @AppStorage("search.pinned") private var pinnedOnly = false
    @AppStorage("search.found") private var foundOnly = false
    @FocusState private var focused: Bool

    init(original: Listing? = nil, query: String = "") {
        self.original = original
        _draft = State(initialValue: original?.book.title ?? query)
    }

    private var sources: [Source] {
        let all = catalog.visibleSources.filter { source in
            if case .online(let old, _) = original?.book.origin { return old.id != source.id }
            return true
        }
        let pinned = pinnedOnly && original == nil ? all.filter { catalog.preferences.pinned.contains($0.id) } : all
        return SearchRun.order(pinned, preferences: catalog.preferences)
    }

    var body: some View {
        VStack(spacing: 0) {
            ScreenBar(original == nil ? "Search all sources" : "Find replacement", back: true) { EmptyView() }
            HStack(spacing: 8) {
                TextField("Search every enabled source", text: $draft, prompt: Text("Search every enabled source").foregroundStyle(colors.muted)).autocorrectionDisabled().focused($focused)
                    .submitLabel(.search).onSubmit(submit)
                Button("Search", action: submit).font(.subheadline.weight(.medium)).buttonStyle(.plain)
                    .foregroundStyle(colors.accent).frame(minHeight: 44)
            }.modifier(Outlined()).padding(16)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if original == nil {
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
        .navigationDestination(item: $more) { SourceScreen(source: $0, query: run.query) }
        .navigationDestination(item: $target) { book in
            if let original { MigrationReview(original: original, target: book) }
            else { EntryScreen(book: book) }
        }
    }

    @ViewBuilder private var results: some View {
        let shown = foundOnly ? run.sources.filter(run.found) : run.sources
        if runtime.host == nil { RuntimeNotice().frame(maxHeight: .infinity) }
        else if sources.isEmpty && run.sources.isEmpty {
            VStack(spacing: 20) {
                NoResults(title: pinnedOnly && original == nil && !catalog.visibleSources.isEmpty ? "You have no pinned sources"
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
            Text(shared ? "\(source.name) (\(source.lang.uppercased()))" : source.name).font(.subheadline.weight(.medium)).lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if original == nil && run.found(source) {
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
        }.frame(width: 110).press(book.title, tap: { target = book }, hold: nil).accessibilityValue(saved ? "In library" : "")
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
    @State private var chosen: Book?
    @State private var details: Book?

    var body: some View {
        let items = library.favorites.filter {
            if case .online(let source, _) = $0.book.origin { return source.id == self.source.id }
            return false
        }.sorted { $0.book.title.localizedStandardCompare($1.book.title) == .orderedAscending }
        VStack(spacing: 0) {
            ScreenBar(source.name, back: true) { EmptyView() }
            if items.isEmpty { NoResults(title: "No entries are left from this source.").frame(maxHeight: .infinity) }
            else {
                List(items) { item in
                    HStack(spacing: 16) {
                        Cover(book: item.book).frame(width: 48).press("Open entry", tap: { details = item.book }, hold: nil)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.book.title).font(.subheadline.weight(.medium)).lineLimit(2)
                            Text("^[\(item.chapters.count) chapter](inflect: true)").font(.caption).foregroundStyle(colors.muted)
                        }.frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                            .press(item.book.title, tap: { chosen = item.book }, hold: nil)
                    }.padding(.horizontal, 16).padding(.vertical, 6).modifier(BareRow()).listRowBackground(colors.surface)
                }.listStyle(.plain).scrollContentBackground(.hidden)
            }
        }.screenSurface()
        .navigationDestination(item: $chosen) { GlobalSearch(original: library.listing($0)) }
        .navigationDestination(item: $details) { EntryScreen(book: $0) }
    }
}

extension Listing {
    func uniqueChapters() -> [Double: Chapter] {
        let groups = Dictionary(grouping: chapters.filter { $0.chapterNumber.isFinite && $0.chapterNumber > 0 }, by: \.chapterNumber)
        return groups.compactMapValues { $0.count == 1 ? $0.first : nil }
    }
}

extension LibraryImage {
    mutating func migrate(from id: String, to target: Listing, keepOriginal: Bool, clock: Int64) throws {
        guard let original = listings[id], original.added != nil, id != target.id, !target.chapters.isEmpty,
              !target.book.isLocal, !original.book.isLocal else { throw TransferError.invalid }
        var updated = listings[target.id] ?? target
        if updated.chapters.isEmpty {
            updated.book = target.book
            updated.chapters = target.chapters
            updated.checked = target.checked
        }
        var meta = updated.android ?? AndroidMetadata()
        let matched = updated.uniqueChapters()
        for (number, source) in original.uniqueChapters() {
            guard let destination = matched[number] else { continue }
            if let position = progress[id]?[source.url] {
                mergePosition(position, id: updated.id, url: destination.url)
            }
            if original.android?.chapters[source.url]?.bookmark == true {
                var info = meta.chapters[destination.url] ?? ChapterMetadata()
                info.bookmark = true
                info.bookmarkClock = clock
                meta.chapters[destination.url] = info
            }
        }
        updated.added = updated.added ?? original.added
        updated.favoriteModifiedAt = clock
        meta.restored = clock
        updated.android = meta
        for track in original.tracks ?? [] where updated.tracks?.contains(where: { $0.id == track.id }) != true {
            updated.tracks = (updated.tracks ?? []) + [track]
            updated.trackersModifiedAt = clock
        }
        listings[target.id] = updated
        setCategories(Set((updated.categories ?? []) + (original.categories ?? [])), for: target.id, clock: clock)
        if !keepOriginal {
            listings[id]?.added = nil
            listings[id]?.favoriteModifiedAt = clock
            listings[id]?.updates = [:]
        }
    }
}

struct MigrationReview: View {
    let original: Listing
    let target: Book
    @Environment(Library.self) private var library
    @Environment(RuntimeModel.self) private var runtime
    @Environment(\.palette) private var colors
    @State private var loaded: Listing?
    @State private var keepOriginal = true
    @State private var failure: String?
    @State private var confirming = false
    @State private var done = false
    @State private var saving = false
    var body: some View {
        SettingsPage("Migrate") {
            HStack {
                Cover(book: original.book).frame(width: 90)
                Image(.arrowForward).frame(maxWidth: .infinity)
                Cover(book: target).frame(width: 90)
            }
            Text(original.book.title + " → " + target.title).font(.headline)
            Text(original.book.subtitle + " → " + target.subtitle)
            if let failure { Text(failure) }
            else if done { OptionLink("Open migrated title", .chromeReaderMode) { EntryScreen(book: target) } }
            else if let loaded {
                let count = Set(loaded.uniqueChapters().keys).intersection(original.uniqueChapters().keys).count
                Text("\(count) of \(original.chapters.count) chapters match by unique chapter number.")
                Text("Copies matching progress and bookmarks, categories and missing tracking links. Downloads and notes stay with the original title.")
                    .font(.subheadline)
                Toggle("Keep original in library", isOn: $keepOriginal)
                Button(keepOriginal ? "Copy" : "Migrate") { confirming = true }
                    .buttonStyle(.borderedProminent).foregroundStyle(colors.onAccent)
                    .disabled(saving || loaded.chapters.isEmpty)
            } else { ProgressView() }
        }
        .task {
            do {
                guard let host = runtime.host else { throw ComicError.unavailable }
                let cached = library.listing(target)
                if cached.chapters.isEmpty { loaded = try await cached.refreshed(with: host) }
                else { loaded = cached }
            } catch { failure = message(error) }
        }
        .confirmationDialog(keepOriginal ? "Copy to this source?" : "Replace the original in your library?",
                            isPresented: $confirming, titleVisibility: .visible) {
            Button(keepOriginal ? "Copy" : "Migrate") {
                guard let loaded else { return }
                saving = true
                Task {
                    defer { saving = false }
                    do {
                        try await library.change {
                            try $0.migrate(from: original.id, to: loaded, keepOriginal: keepOriginal, clock: Date.now.millis)
                        }
                        done = true
                    } catch { failure = error.localizedDescription }
                }
            }
        }
    }
}
