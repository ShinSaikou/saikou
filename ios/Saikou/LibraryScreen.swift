import SaikouRuntime
import SwiftUI
import UniformTypeIdentifiers

struct Cover: View {
    let book: Book
    var square = false
    @Environment(RuntimeModel.self) private var runtime
    @Environment(\.palette) private var colors
    @Environment(Catalog.self) private var catalog
    @Environment(Library.self) private var library
    @State private var image: CGImage?

    // A restore can put a book on screen before its extension finishes installing.
    private var coverHost: ExtensionHost? {
        guard case .online(let source, _) = book.origin else { return nil }
        return !catalog.loaded || catalog.sourceIDs.contains(source.id) ? runtime.host : nil
    }

    var body: some View {
        colors.raised
            .aspectRatio(square ? 1 : 2 / 3, contentMode: .fit)
            .overlay {
                if let image {
                    Image(decorative: image, scale: 1).resizable().scaledToFill()
                } else {
                    Image(.collectionsBookmark).foregroundStyle(colors.muted.opacity(0.6))
                }
            }
            .clipShape(.rect(cornerRadius: 4)).accessibilityHidden(true)
            .task(id: "\(book.id) \(coverHost != nil) \(library.coverEdits[book.id] ?? 0)") {
                if let result = try? await Artwork.shared.cover(book, host: coverHost), !Task.isCancelled {
                    image = result
                }
            }
    }
}

struct BookGrid: View {
    let books: [Book]
    var options = LibraryDisplay()
    var browse = true
    var resume: ((Listing) -> Void)?
    /// Holding a cover picks it when this is given, and taps pick more after that.
    var selection: Binding<Selection<String>>?
    /// Takes the title that is tapped, and holding it opens it.
    var pick: ((Book) -> Void)?
    /// Called when the end of the list comes into view.
    var more: (() -> Void)?
    @State private var opened: Book?
    @Environment(Library.self) private var library
    @Environment(Downloads.self) private var downloads
    @Environment(\.palette) private var colors

    private var columns: [GridItem] {
        // Each cell has 4 points of its own around the cover, where the outline of a picked one shows.
        if options.columns == 0 { return [GridItem(.adaptive(minimum: 116), spacing: 4, alignment: .top)] }
        return Array(repeating: GridItem(.flexible(minimum: 0), spacing: 4, alignment: .top), count: options.columns)
    }

    var body: some View {
        LazyVGrid(columns: options.layout == .list ? [GridItem(.flexible())] : columns,
                  spacing: options.layout == .list ? 0 : 4) {
            ForEach(books) { book in
                let item = library.listing(book)
                let picked = selection?.wrappedValue.contains(book.id) == true
                ZStack(alignment: options.layout == .list ? .trailing : .bottomTrailing) {
                    cell(item, picked: picked).press(book.title, held: pick == nil ? "Select" : "Open entry", tap: {
                        if selection?.wrappedValue.active == true { selection?.wrappedValue.toggle(book.id) }
                        else if let pick { pick(book) }
                        else { opened = book }
                    }, hold: pick != nil ? { opened = book } : selection.map { selection in { selection.wrappedValue.hold(book.id, in: books.map(\.id)) } })
                    .accessibilityValue(value(item))
                    .accessibilityAddTraits(picked ? .isSelected : [])
                    if canResume(item) {
                        Button { resume?(item) } label: {
                            Image(.playArrowFilled).icon(18).frame(width: 28, height: 28)
                                .foregroundStyle(colors.onContainer).background(colors.container.opacity(0.9), in: .rect(cornerRadius: 8))
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).accessibilityLabel("Continue reading \(book.title)")
                        .padding(.trailing, options.layout == .list ? 8 : 0)
                        .padding(.bottom, options.layout == .comfortable ? 42 : 0)
                    }
                }
                .onAppear { if book.id == books.last?.id { more?() } }
            }
        }
        .padding(.horizontal, options.layout == .list ? 0 : 8)
        .padding(.vertical, 8)
        .navigationDestination(item: $opened) { EntryScreen(book: $0) }
    }

    @ViewBuilder private func cell(_ item: Listing, picked: Bool) -> some View {
        let book = item.book
        let faded = picked || (browse && item.added != nil)
        if options.layout == .list {
            HStack(spacing: 16) {
                Cover(book: book, square: true).frame(width: 40).opacity(faded ? 0.34 : 1)
                Text(book.title).font(.subheadline).lineLimit(2)
                Spacer(minLength: 0)
                badges(item)
            }
            .padding(.trailing, canResume(item) ? 42 : 0)
            .padding(.horizontal, 16).padding(.vertical, 8)
            .background(picked ? colors.selection : .clear)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                Cover(book: book)
                    .opacity(faded ? 0.34 : 1)
                    .overlay(alignment: .bottomLeading) {
                        if options.layout == .compact {
                            Text(book.title).font(.caption.weight(.semibold))
                                .foregroundStyle(.white).shadow(color: .black, radius: 2)
                                .lineLimit(2).padding(8)
                                .padding(.trailing, canResume(item) ? 32 : 0)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background {
                                    LinearGradient(colors: [.clear, .black.opacity(0.67)],
                                                   startPoint: .top, endPoint: .bottom).padding(.top, -28)
                                }
                        }
                    }
                    .overlay(alignment: .topLeading) { badges(item).padding(4) }
                    .clipShape(.rect(cornerRadius: 4))
                if options.layout == .comfortable {
                    Text(book.title).font(.caption.weight(.semibold)).lineLimit(2, reservesSpace: true)
                        .foregroundStyle(picked ? colors.onUnread : colors.ink).padding(4)
                }
            }
            .padding(4).background(picked ? colors.unread : .clear, in: .rect(cornerRadius: 8))
        }
    }

    private func canResume(_ item: Listing) -> Bool {
        resume != nil && options.showContinue && selection?.wrappedValue.active != true && library.unread(item) > 0
    }

    private func value(_ item: Listing) -> String {
        browse ? (item.added == nil ? "" : "In library")
            : "\(library.unread(item)) unread, \(downloads.counts[item.id, default: 0]) downloaded"
    }

    @ViewBuilder private func badges(_ item: Listing) -> some View {
        HStack(spacing: 0) {
            if browse {
                if item.added != nil { InLibraryBadge() }
            } else {
                if options.showDownloads, let count = downloads.counts[item.id], count > 0 {
                    badge(colors.download, colors.onDownload) { Text("\(count)") }
                }
                if options.showUnread {
                    let unread = library.unread(item)
                    if unread > 0 { badge(colors.unread, colors.onUnread) { Text("\(unread)") } }
                }
                if options.showLocal && item.book.isLocal {
                    badge(colors.download, colors.onDownload) { Image(.folder).icon(14) }
                }
                if options.showLanguage, case .online(let source, _) = item.book.origin, !source.lang.isEmpty {
                    badge(colors.download, colors.onDownload) { Text(source.lang.uppercased()) }
                }
            }
        }.clipShape(.rect(cornerRadius: 4))
    }

    private func badge(_ background: Color, _ foreground: Color, @ViewBuilder _ content: () -> some View) -> some View {
        content().font(.caption2.weight(.semibold)).lineLimit(1).padding(.horizontal, 4)
            .frame(minHeight: 18).foregroundStyle(foreground).background(background)
    }
}

/// Marks a title of a source that the library has already.
struct InLibraryBadge: View {
    @Environment(\.palette) private var colors
    var body: some View {
        Image(.collectionsBookmark).icon(14).padding(.horizontal, 3)
            .frame(minHeight: 18).foregroundStyle(colors.onUnread).background(colors.unread, in: .rect(cornerRadius: 4))
    }
}

struct LibraryScreen: View {
    let browse: () -> Void
    @Environment(Library.self) private var library
    @Environment(RuntimeModel.self) private var runtime
    @Environment(Downloads.self) private var downloads
    @Environment(\.palette) private var colors
    @AppStorage("downloadedOnly") private var downloadedOnly = false
    @AppStorage("category") private var category = ""
    @State private var display = LibraryDisplay.load()
    @State private var query = ""
    @State private var searching = false
    @State private var picking = false
    @State private var settings = false
    @State private var reading: ChapterLink?
    @State private var selection = Selection<String>()
    @State private var assigning = false
    @State private var removing = false
    @State private var migrating: [String] = []
    @State private var opened: Book?
    @State private var searchSources = false

    /// One page of the library: a category, or the titles without one.
    private struct Shelf {
        let name: String
        var parent: String?
        let items: [Listing]
        var title: String { name.isEmpty ? "Default" : name }
    }

    private var shelves: [Shelf] {
        let categories = library.shelves
        let names = Set(categories.map(\.name))
        let items = library.favorites
        let loose = items.filter { names.isDisjoint(with: $0.categories ?? []) }
        let titles = Dictionary(uniqueKeysWithValues: categories.map { ($0.key, $0.name) })
        return (loose.isEmpty && !categories.isEmpty ? [] : [Shelf(name: "", items: loose)]) + categories.map { row in
            Shelf(name: row.name, parent: row.parent.flatMap { titles[$0] }, items: items.filter { $0.categories?.contains(row.name) == true })
        }
    }

    var body: some View {
        let shelves = shelves
        let index = shelves.firstIndex { $0.name == category } ?? 0
        let page = Binding(get: { index }, set: { if shelves.indices.contains($0) { category = shelves[$0].name } })
        let tabs = display.showCategories && shelves.count > 1
        VStack(spacing: 0) {
            if selection.active { selectionBar(books(shelves[index]).map(\.id)) }
            else { bar(shelves, index, tabs: tabs) }
            RefreshBanner()
            if library.importing { ProgressView().padding(.vertical, 6) }
            if tabs {
                TabStrip(labels: shelves.map(\.title), index: page, scrollable: true,
                         counts: display.showCounts ? shelves.map(\.items.count) : nil, parents: shelves.map(\.parent))
            }
            if shelves.count > 1 {
                TabView(selection: page) {
                    ForEach(shelves.indices, id: \.self) { shelf(shelves[$0]).tag($0) }
                }.tabViewStyle(.page(indexDisplayMode: .never))
            } else { shelf(shelves[0]) }
        }
        .screenSurface()
        .onAppear { display = LibraryDisplay.load() }
        .onChange(of: display) { _, value in value.save() }
        .onChange(of: library.favorites.count) { selection.keep(library.favorites.map(\.id)) }
        .sheet(isPresented: $settings) { LibrarySettings(options: $display) }
        .sheet(isPresented: $assigning, onDismiss: { selection.clear() }) { AssignCategories(ids: selection.ids) }
        .alert("Remove from library", isPresented: $removing) {
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) { library.remove(selection.ids); selection.clear() }
        } message: { Text("Remove ^[\(selection.ids.count) entry](inflect: true) from the library?") }
        .navigationDestination(item: $opened) { EntryScreen(book: $0) }
        .navigationDestination(isPresented: $searchSources) { GlobalSearch(query: query) }
        .navigationDestination(isPresented: Binding { !migrating.isEmpty } set: { if !$0 { migrating = [] } }) { MigrationScreen(ids: migrating) }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.pdf, .zip, UTType(filenameExtension: "cbz") ?? .archive]) { result in
            do {
                let url = try result.get()
                Task { await library.importComic(url) }
            } catch { library.error = error.localizedDescription }
        }
        .fullScreenCover(item: $reading) {
            let book = $0.book
            ReaderScreen(item: library.listing(book), chapter: $0.chapter) { opened = book }
        }
    }

    // MARK: Bars

    private func bar(_ shelves: [Shelf], _ index: Int, tabs: Bool) -> some View {
        // Without tabs the title says which category is on screen.
        let name = tabs || shelves.count < 2 ? "Library" : shelves[index].title
        let count = tabs || shelves.count < 2 ? library.favorites.count : shelves[index].items.count
        return ScreenBar(display.showCounts ? "\(name) (\(count))" : name, query: $query, searching: $searching, prompt: "Search library") {
            Button("Library settings", image: .filterList) { settings = true }
                .foregroundStyle(display.filtered || downloadedOnly ? colors.accent : colors.muted)
            BarMenu("Library menu") {
                if library.refreshing {
                    Button("Stop update") { library.refreshTask?.cancel() }
                } else {
                    Button("Update library") { Task { await refresh() } }
                        .disabled(runtime.host == nil)
                    if shelves.count > 1 {
                        Button("Update category") {
                            Task { await refresh(Set(shelves[index].items.map(\.id))) }
                        }.disabled(runtime.host == nil)
                    }
                }
                Button("Open random entry") { opened = books(shelves[index]).randomElement() }
                Button("Import comic") { picking = true }.disabled(library.importing)
            }
        }
    }

    private func selectionBar(_ all: [String]) -> some View {
        let items = selection.ids.compactMap { library.listings[$0] }
        let online = !items.contains(where: \.book.isLocal)
        return SelectionBar(count: selection.ids.count) { selection.clear() } actions: {
            Button("Mark as read", image: .doneAll) { mark(items, read: true) }
            Button("Mark as unread", image: .removeDone) { mark(items, read: false) }
            BarMenu("Selection menu") {
                Button("Move to category") { assigning = true }
                if online {
                    Menu("Download") {
                        ForEach(DownloadPick.menu, id: \.self) { pick in
                            Button(pick.title) {
                                for item in items { downloads.start(item, pick, library: library) }
                                selection.clear()
                            }
                        }
                    }
                    Button("Update") {
                        let ids = selection.ids
                        selection.clear()
                        Task { await refresh(ids) }
                    }.disabled(runtime.host == nil || library.refreshing)
                    Button("Migrate") {
                        // Titles picked in other categories come after the ones on screen.
                        migrating = selection.ids.sorted(by: all + library.favorites.map(\.id))
                        selection.clear()
                    }
                    Button("Remove from library") { removing = true }
                }
                Divider()
                Button("Select all") { selection.pick(all) }
                Button("Invert selection") { selection.invert(in: all) }
                Button("Deselect all") { selection.clear() }
            }
        }
    }

    private func mark(_ items: [Listing], read: Bool) {
        for item in items { library.mark(item, item.chapters, read: read) }
        selection.clear()
    }

    // MARK: Pages

    private func books(_ shelf: Shelf) -> [Book] {
        display.books(shelf.items, library: library, downloads: downloads, search: query, downloadedOnly: downloadedOnly)
    }

    @ViewBuilder private func shelf(_ shelf: Shelf) -> some View {
        let books = books(shelf)
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        ScrollView {
            if !term.isEmpty {
                Button("Search all sources for “\(term)”") { searchSources = true }
                    .font(.subheadline.weight(.medium)).foregroundStyle(colors.accent).buttonStyle(.plain)
                    .padding(.horizontal, 16).frame(maxWidth: .infinity, minHeight: 48)
            }
            if books.isEmpty {
                VStack(spacing: 18) {
                    if library.favorites.isEmpty {
                        NoResults(title: "Your library is empty. Add an entry from Browse to see it here.")
                        EmptyAction(title: "Browse", symbol: .explore, action: browse)
                    } else {
                        NoResults(title: !term.isEmpty ? "No entries match that search"
                                  : display.filtered || downloadedOnly ? "No entries match the active filters" : "Nothing in this category")
                    }
                }.containerRelativeFrame(.vertical) { height, _ in max(280, height - 60) }
            } else {
                BookGrid(books: books, options: display, browse: false, resume: resume, selection: $selection)
            }
        }.refreshable { await refresh() }.scrollDismissesKeyboard(.immediately)
    }

    private func refresh(_ only: Set<String>? = nil) async {
        if let host = runtime.host { await library.refreshAll(host, only: only) }
    }

    private func resume(_ item: Listing) {
        let eligible = item.forReading(downloadedOnly: downloadedOnly, downloads: downloads)
        guard let chapter = library.resume(eligible) else { return }
        reading = ChapterLink(book: item.book, chapter: chapter, date: .now)
    }
}

extension Listing {
    @MainActor func forReading(downloadedOnly: Bool, downloads: Downloads) -> Listing {
        guard !book.isLocal, downloadedOnly || excludedScanlators != nil else { return self }
        var copy = self
        copy.chapters = chapters.filter { includesGroup($0) && (!downloadedOnly || downloads.keys.contains(Artwork.key(book, $0))) }
        return copy
    }
}
