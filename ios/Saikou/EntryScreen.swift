import PhotosUI
import SaikouRuntime
import SwiftUI

struct EntryScreen: View {
    let book: Book
    @Environment(RuntimeModel.self) private var runtime
    @Environment(Library.self) private var library
    @Environment(Downloads.self) private var downloads
    @Environment(Catalog.self) private var catalog
    @Environment(\.palette) private var colors
    @Environment(\.horizontalSizeClass) private var size
    @Environment(\.dismiss) private var dismiss
    @AppStorage("downloadedOnly") private var offline = false
    @AppStorage(NewTitles.key) private var defaultCategory = NewTitles.ask
    @AppStorage(ChapterSwipe.rightKey) private var swipeRight = ChapterSwipe.read
    @AppStorage(ChapterSwipe.leftKey) private var swipeLeft = ChapterSwipe.bookmark
    private var day = DayStyle()
    private let accounts = TrackerAccounts.shared
    @State private var fetched: Listing?
    @State private var reading: ChapterLink?
    @State private var error: String?
    @State private var loading = false
    @State private var showingChapters = false
    @State private var removing = false
    @State private var query = ""
    @State private var searching = false
    @State private var tracking = false
    @State private var trackingSettings = false
    @State private var showCover = false
    @State private var question: Question?
    @State private var expected: Date?
    @State private var showingExpected = false
    @State private var leftDownloads = false
    @State private var duplicate: Listing?
    @State private var existing: Book?
    @State private var website: Website?
    @State private var editing = false
    @State private var migrating = false
    @State private var search: String?
    @State private var genre: String?
    @State private var selection = Selection<String>()
    @State private var deleting = false
    @State private var notice: String?
    /// The chapter to ask about for the trackers.
    @State private var trackChapter: Double?

    init(book: Book) { self.book = book }

    private enum Question: String, Identifiable {
        case duplicates, categories
        var id: String { rawValue }
    }

    private struct Website: Identifiable {
        let id: URL
    }

    private var item: Listing { library.listings[book.id] ?? fetched ?? library.listing(book) }
    private var eligible: Listing { item.forReading(downloadedOnly: offline, downloads: downloads) }

    private var chapters: [Chapter] {
        let listing = eligible
        let display = listing.chapterDisplay
        let rows = listing.chapters.filter { chapter in
            display[.unread].matches(library.position(book, chapter)?.finished != true)
                && display[.bookmarked].matches(listing.android?.chapters[chapter.url]?.bookmark == true)
                && (offline || display[.downloaded] == .any || display[.downloaded].matches(downloads.keys.contains(Artwork.key(book, chapter))))
                && (query.isEmpty || chapter.name.localizedCaseInsensitiveContains(query)
                    || chapter.scanlator?.localizedCaseInsensitiveContains(query) == true)
        }
        return display.ordered(rows)
    }

    var body: some View {
        let rows = chapters
        VStack(spacing: 0) {
            if selection.active { selectionBar(rows) } else { bar }
            List {
                Group {
                    if !searching { details }
                    if loading { ProgressView().frame(maxWidth: .infinity).padding() }
                    if let error {
                        Button { Task { await refresh() } } label: {
                            Label(error, image: .refresh).font(.subheadline)
                                .multilineTextAlignment(.leading).foregroundStyle(colors.muted)
                        }.padding(16)
                    }
                    if !rows.isEmpty {
                        Text("^[\(rows.count) chapter](inflect: true)").font(.callout.weight(.medium))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 16).padding(.vertical, 6).accessibilityAddTraits(.isHeader)
                    } else if !loading && error == nil {
                        Text(item.chapters.isEmpty ? "No chapters yet. Pull down to check the source."
                             : searching ? "No chapters match that search" : "No chapters match the active filters")
                            .font(.subheadline).foregroundStyle(colors.muted).padding(16)
                    }
                }.listRowBackground(colors.surface).modifier(BareRow())
                if item.chapterDisplay.grouped, let info = item.android?.chapters, info.values.contains(where: { $0.volume != nil }) {
                    let groups = Dictionary(grouping: rows) { info[$0.url]?.volume }
                    let volumes = groups.keys.compactMap { $0 }.sorted(by: item.chapterDisplay.ascending ? (<) : (>))
                    ForEach(volumes, id: \.self) { volume in
                        header("Volume " + volume.formatted())
                        ForEach(groups[volume] ?? [], id: \.url) { row($0, in: rows) }
                    }
                    if let rest = groups[nil] {
                        header("No volume")
                        ForEach(rest, id: \.url) { row($0, in: rows) }
                    }
                } else {
                    ForEach(rows, id: \.url) { row($0, in: rows) }
                }
            }
            .listStyle(.plain).scrollContentBackground(.hidden).environment(\.defaultMinListRowHeight, 1)
            .contentMargins(.bottom, selection.active ? 8 : 96, for: .scrollContent)
            .scrollDismissesKeyboard(.immediately)
            .refreshable { await refresh(tell: true) }
            .overlay(alignment: .bottom) {
                VStack(alignment: .trailing, spacing: 0) {
                    if !searching && !selection.active { continueButton }
                    if leftDownloads { downloadsQuestion }
                    if let trackChapter {
                        SnackBar(text: "Update trackers to chapter \(TrackerAPI.number(trackChapter))?", button: "OK") {
                            library.advanceTracks(item.id, chapter: trackChapter)
                            withAnimation { self.trackChapter = nil }
                        } close: { withAnimation { self.trackChapter = nil } }
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }.frame(maxWidth: .infinity, alignment: .trailing)
            }
            .notice($notice)
            if selection.active { selectionActions(rows) }
        }
        .screenSurface()
        .sheet(isPresented: $showingChapters) { ChapterSettings(item: item, offline: offline) }
        .sheet(item: $question) { question in
            switch question {
            case .duplicates:
                DuplicateTitles(titles: library.duplicates(of: item), add: add,
                                migrate: { self.question = nil; duplicate = $0 },
                                open: { self.question = nil; existing = $0.book })
            case .categories: AssignCategories(ids: [item.id], adding: item.added == nil ? [item] : [])
            }
        }
        .sheet(item: $website) { page in SourceBrowser(url: page.id) { Task { await refresh() } } }
        .navigationDestination(item: $existing) { EntryScreen(book: $0) }
        .navigationDestination(isPresented: Binding(get: { duplicate != nil }, set: { if !$0 { duplicate = nil } })) {
            if let duplicate { MigrationReview(original: duplicate, target: item.book) }
        }
        .sheet(isPresented: $editing) { EntryEdits(item: item) }
        .navigationDestination(isPresented: $migrating) { GlobalSearch(original: item) }
        .navigationDestination(item: $search) { GlobalSearch(query: $0) }
        .navigationDestination(item: $genre) { GenreShelf(genre: $0) }
        .alert("Delete downloads", isPresented: $deleting) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                downloads.remove(Set(picked.map { Artwork.key(book, $0) }), library: library)
                selection.clear()
            }
        } message: {
            let count = picked.count { downloads.keys.contains(Artwork.key(book, $0)) }
            Text("Delete the downloaded pages of ^[\(count) chapter](inflect: true) from this device?")
        }
        .sheet(isPresented: $tracking) { TrackSheet(item: item) { trackingSettings = true } }
        .navigationDestination(isPresented: $trackingSettings) { TrackingSettings() }
        .task(id: runtime.host != nil) { await refresh() }
        .onChange(of: item.checked, initial: true) { expected = item.expectedRelease(now: .now, calendar: .current) }
        .sensoryFeedback(.impact, trigger: item.added != nil)
        .fullScreenCover(item: $reading) { ReaderScreen(item: item, chapter: $0.chapter) }
        .fullScreenCover(isPresented: $showCover) { CoverViewer(book: item.book) }
        .alert("Next chapter", isPresented: $showingExpected) {} message: {
            if let expected {
                Text("Expected around \(expected.formatted(date: .long, time: .omitted)), going by past releases.")
            } else { Text("There is no date to expect. The series has ended, or its past releases don’t tell enough.") }
        }
        .alert(book.isLocal ? "Remove this comic?" : "Are you sure?", isPresented: $removing) {
            Button("Remove", role: .destructive) {
                let current = item
                guard current.book.isLocal else {
                    library.remove(current)
                    withAnimation { leftDownloads = downloads.counts[current.id, default: 0] > 0 }
                    return
                }
                Task {
                    await library.deleteImport(current)
                    if library.listings[current.id] == nil { dismiss() }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(book.isLocal ? "This deletes the imported copy and reading history. Your original file stays in Files."
                 : "You are about to remove “\(item.book.title)” from your library.")
        }
    }

    // MARK: Bars

    private var bar: some View {
        ScreenBar(item.book.title, back: true, query: searching ? $query : nil, searching: $searching, prompt: "Search chapters") {
            if !book.isLocal {
                Menu {
                    ForEach(DownloadPick.menu, id: \.self) { pick in
                        Button(pick.title) { downloads.start(item, pick, library: library) }
                    }
                } label: { Label("Download", image: .download) }
                .disabled(item.chapters.isEmpty)
                Button("Chapter settings", image: .filterList) { showingChapters = true }
                    .foregroundStyle(item.chapterDisplay.filtered || offline ? colors.accent : colors.muted)
            }
            BarMenu("Title menu") {
                if !book.isLocal {
                    Button("Refresh") { Task { await refresh(tell: true) } }
                    Button("Search chapters") { searching = true }
                }
                if item.added != nil {
                    Button("Edit categories") { question = .categories }
                }
                if !book.isLocal {
                    Button("Edit details") { editing = true }
                    if item.added != nil { Button("Migrate") { migrating = true } }
                }
                if book.isLocal { Button("Remove comic", role: .destructive) { removing = true } }
            }
        }
    }

    private var picked: [Chapter] { item.chapters.filter { selection.contains($0.url) } }

    private func selectionBar(_ rows: [Chapter]) -> some View {
        SelectionBar(count: selection.ids.count) { selection.clear() } actions: {
            Button("Select all", image: .selectAll) { selection.pick(rows.map(\.url)) }
            Button("Invert selection", image: .flipToBack) { selection.invert(in: rows.map(\.url)) }
        }
    }

    private func selectionActions(_ rows: [Chapter]) -> some View {
        let picked = picked
        let positions = picked.map { library.position(book, $0) }
        let marks = picked.map { library.bookmarked(item, $0) }
        let saved = picked.map { downloads.keys.contains(Artwork.key(book, $0)) }
        func act(_ change: () -> Void) { change(); selection.clear() }
        return SelectionActions {
            if marks.contains(false) {
                Button("Bookmark chapter", image: .bookmarkAdd) { act { library.bookmark(item, picked, true) } }
            } else {
                Button("Unbookmark chapter", image: .bookmarkRemove) { act { library.bookmark(item, picked, false) } }
            }
            if positions.contains(where: { $0?.finished != true }) {
                Button("Mark as read", image: .done) { act { markRead(picked) } }
            }
            if positions.contains(where: { $0?.finished == true || ($0?.page ?? 0) > 0 }) {
                Button("Mark as unread", image: .removeDone) { act { library.mark(item, picked, read: false) } }
            }
            if picked.count == 1, let index = item.chapters.firstIndex(where: { $0.url == picked[0].url }) {
                Button("Mark previous as read", image: .playlistAddCheck) {
                    act { markRead(item.chapters[(index + 1)...].filter(item.includesGroup)) }
                }
            }
            if !book.isLocal && saved.contains(false) {
                Button("Download", image: .download) {
                    act { downloads.start(item, picked.reversed(), library: library) }
                }
            }
            if saved.contains(true) { Button("Delete downloads", image: .delete) { deleting = true } }
        }
    }

    // MARK: Details

    private var details: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 16) {
                Button { showCover = true } label: {
                    Cover(book: item.book).frame(width: size == .regular ? 200 : 100)
                }.accessibilityLabel("View cover")
                VStack(alignment: .leading, spacing: 4) {
                    line(item.book.title).font(.title2)
                    if case .online(let source, let manga) = item.book.origin {
                        if let author = manga.author, !author.isEmpty { line(author, "By \(author)") }
                        if let artist = manga.artist, !artist.isEmpty, artist != manga.author { line(artist, "Art by \(artist)") }
                        Text(EntryStatus.name(manga.status)).font(.caption)
                        Text(catalog.loaded && !catalog.sourceIDs.contains(source.id) ? "Source not installed" : "Source: \(source.name)")
                            .font(.caption).foregroundStyle(colors.muted)
                    } else {
                        Text(item.book.subtitle).font(.caption).foregroundStyle(colors.muted)
                    }
                }.font(.subheadline).fixedSize(horizontal: false, vertical: true)
            }
            actions
            if case .online(_, let manga) = item.book.origin {
                SummaryText(text: manga.description?.isEmpty == false ? manga.description! : "No description")
                if case .string(let notes) = item.android?.fields["notes"], !notes.isEmpty {
                    Button { editing = true } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Notes").font(.subheadline.weight(.medium)).foregroundStyle(colors.accent)
                            Text(notes).font(.subheadline).foregroundStyle(colors.muted).lineLimit(2)
                        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }
                }
                if let genre = manga.genre, !genre.isEmpty {
                    let tags = genre.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                    TagFlow {
                        ForEach(tags.indices, id: \.self) { i in
                            Text(tags[i]).font(.subheadline.weight(.medium)).padding(.horizontal, 16)
                                .frame(minHeight: 32)
                                .overlay { RoundedRectangle(cornerRadius: 8).stroke(colors.outline, lineWidth: 1) }
                                .press(tags[i], tap: { showGenre(tags[i]) }, hold: { copy(tags[i]) })
                        }
                    }
                }
            }
        }.padding(16).buttonStyle(.plain)
    }

    private func showGenre(_ name: String) { genre = name }

    /// A line of the header: a tap looks for it in every source, and holding it copies it.
    private func line(_ value: String, _ shown: String? = nil) -> some View {
        Text(shown ?? value).press(shown ?? value, tap: { search = value }, hold: { copy(value) })
    }

    private func copy(_ text: String) {
        UIPasteboard.general.string = text
        notice = "Copied to clipboard"
    }

    private var actions: some View {
        let saved = item.added != nil
        let trackers = item.tracks?.count { track in accounts.signedIn.contains { $0.id == track.id } } ?? 0
        let days = expected.flatMap { Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: .now), to: $0).day }
        return HStack(alignment: .top, spacing: 0) {
            EntryAction(title: saved ? "In library" : "Add to library", symbol: saved ? .favorite : .favoriteBorder, active: saved,
                        hold: saved ? ("Edit categories", { question = .categories }) : nil) {
                if saved { removing = true }
                else if library.duplicates(of: item).isEmpty { add() }
                else { question = .duplicates }
            }
            if !book.isLocal {
                EntryAction(title: days.map { $0 == 1 ? "1 day" : "\($0) days" } ?? "N/A", symbol: .hourglassEmpty) { showingExpected = true }
            }
            EntryAction(title: trackers == 0 ? "Tracking" : trackers == 1 ? "1 tracker" : "\(trackers) trackers",
                        symbol: trackers == 0 ? .sync : .done, active: trackers > 0) {
                // Without an account there is nothing to follow yet.
                if accounts.signedIn.isEmpty { trackingSettings = true } else { tracking = true }
            }
            if home != nil {
                EntryAction(title: "WebView", symbol: .globe) { Task { await openWebsite() } }
            }
        }
    }

    private var downloadsQuestion: some View {
        SnackBar(text: "Delete downloaded chapters?", button: "Delete") {
            downloads.removeAll(of: item, library: library)
            withAnimation { leftDownloads = false }
        } close: { withAnimation { leftDownloads = false } }
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    /// The front page of the title's source, while the source is installed.
    private var home: URL? {
        guard case .online(let source, _) = item.book.origin else { return nil }
        return catalog.sources.first { $0.id == source.id }?.website
    }

    private func openWebsite() async {
        guard let home, let host = runtime.host, case .online(let source, let manga) = item.book.origin else { return }
        let page = try? await host.mangaURL(sourceId: source.id, manga: manga)
        website = Website(id: page.flatMap(URL.init(website:)) ?? home)
    }

    private func add() {
        question = nil
        defer { if library.listings[item.id]?.added != nil { notice = "Added to your library" } }
        let shelves = library.shelves
        if let shelf = shelves.first(where: { $0.key == defaultCategory }) { library.add(item, to: [shelf.name]) }
        else if shelves.isEmpty || defaultCategory == NewTitles.none { library.add(item, to: []) }
        else { question = .categories }
    }

    @ViewBuilder private var continueButton: some View {
        // With everything read there is nothing to go on with; a tap on a chapter reads it again.
        if library.unread(eligible) > 0, let chapter = library.resume(eligible) {
            Button { open(chapter) } label: {
                Text("Continue reading").font(.subheadline.weight(.medium)).padding(.horizontal, 26).frame(minHeight: 56)
                    .foregroundStyle(colors.onContainer)
                    .background(colors.container, in: .rect(cornerRadius: 16))
                    .shadow(color: .black.opacity(0.18), radius: 5, y: 4)
            }.buttonStyle(.plain).padding(16).accessibilityIdentifier("reader.resume")
        }
    }

    // MARK: Chapters

    private func header(_ title: String) -> some View {
        SectionCaption(title).padding(.horizontal, 16).padding(.top, 12).listRowBackground(colors.surface).modifier(BareRow())
    }

    private func row(_ chapter: Chapter, in rows: [Chapter]) -> some View {
        let position = library.position(book, chapter)
        let read = position?.finished == true
        let marked = library.bookmarked(item, chapter)
        let selected = selection.contains(chapter.url)
        let title = item.chapterDisplay.title(chapter)
        let detail = [chapter.dateUpload > 0 ? day(Date(millis: chapter.dateUpload)) : book.isLocal ? nil : "N/A",
                      position?.reached, chapter.scanlator].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: " · ")
        return HStack(alignment: .top, spacing: 4) {
            VStack(alignment: .leading, spacing: 6) {
                ChapterMark(text: title, read: read, marked: marked).font(.subheadline)
                if !detail.isEmpty {
                    Text(detail).font(.caption).foregroundStyle(colors.ink).opacity(read ? 0.38 : 0.78).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 16).padding(.vertical, 12)
            .press(title, tap: {
                if selection.active { selection.toggle(chapter.url) } else { open(chapter) }
            }, hold: { selection.hold(chapter.url, in: rows.map(\.url)) })
            .accessibilityValue([marked ? "Bookmarked" : "", read ? "Read" : "Unread", detail].filter { !$0.isEmpty }.joined(separator: ", "))
            .accessibilityAddTraits(selected ? .isSelected : [])
            if !book.isLocal && !selection.active {
                DownloadControl(item: item, chapter: chapter).padding(.top, 8).padding(.trailing, 6)
            }
        }
        .listRowBackground(selected ? colors.selection : colors.surface).modifier(BareRow())
        .swipeActions(edge: .leading) { swipe(swipeRight, chapter, read: read, marked: marked) }
        .swipeActions(edge: .trailing) { swipe(swipeLeft, chapter, read: read, marked: marked) }
    }

    @ViewBuilder private func swipe(_ kind: ChapterSwipe, _ chapter: Chapter, read: Bool, marked: Bool) -> some View {
        if !selection.active {
            switch kind {
            case .none: EmptyView()
            case .bookmark:
                Button(marked ? "Unbookmark chapter" : "Bookmark chapter", image: marked ? .bookmarkRemove : .bookmarkAdd) {
                    library.bookmark(item, chapter)
                }.tint(colors.accent)
            case .read:
                Button(read ? "Mark as unread" : "Mark as read", image: read ? .removeDone : .done) {
                    if read { library.mark(item, chapter, read: false) } else { markRead([chapter]) }
                }.tint(colors.accent)
            case .download where book.isLocal: EmptyView()
            case .download:
                let key = Artwork.key(book, chapter)
                switch DownloadState(key, downloads) {
                case .none, .failed:
                    Button("Download", image: .download) { downloads.start(item, chapter, library: library) }.tint(colors.accent)
                case .queued, .running: Button("Cancel download", image: .fileDownloadOff) { downloads.cancel(key) }.tint(colors.accent)
                case .done: Button("Delete", image: .delete) { downloads.remove(key, library: library) }.tint(colors.accent)
                }
            }
        }
    }

    private func markRead(_ chapters: [Chapter]) {
        guard let news = library.tracksAfterMarking(item, library.mark(item, chapters, read: true)) else { return }
        if news.ask { withAnimation { trackChapter = news.chapter } }
        else { notice = "Updating trackers to chapter \(TrackerAPI.number(news.chapter))" }
    }

    private func open(_ chapter: Chapter) {
        reading = ChapterLink(book: item.book, chapter: chapter, date: .now)
    }

    /// `tell` says how it went, for a check the reader asked for.
    private func refresh(tell: Bool = false) async {
        guard !book.isLocal, let host = runtime.host, !loading else { return }
        loading = true
        error = nil
        defer { loading = false }
        do {
            let known = Set(item.chapters.map(\.url))
            let (current, news) = library.accept(try await item.refreshed(with: host))
            fetched = current
            library.failures[current.id] = nil
            let new = current.chapters.count { !known.contains($0.url) }
            if tell { library.downloadNew(current, news) }
            if tell { notice = new == 0 ? "No new chapters" : new == 1 ? "1 new chapter" : "\(new) new chapters" }
        }
        catch is CancellationError {}
        catch { self.error = message(error) }
    }
}

/// A list row that is only what it holds.
struct BareRow: ViewModifier {
    func body(content: Content) -> some View {
        content.listRowInsets(EdgeInsets()).listRowSeparator(.hidden)
    }
}

/// The cover on its own, to look at, share, save or change.
struct CoverViewer: View {
    let book: Book
    @Environment(\.dismiss) private var dismiss
    @Environment(RuntimeModel.self) private var runtime
    @Environment(Library.self) private var library
    @State private var file: URL?
    @State private var chosen = false
    @State private var picking = false
    @State private var picked: PhotosPickerItem?
    @State private var notice: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Button("Close", image: .close) { dismiss() }
                Spacer()
                if let file {
                    ShareLink(item: file) { Label("Share", image: .share) }
                    Button("Save", image: .save) {
                        Task { notice = await savePicture(file) ? "Cover saved" : "The cover could not be saved" }
                    }
                }
                if library.listings[book.id]?.added != nil {
                    if chosen {
                        Menu("Edit cover", image: .edit) {
                            Button("Edit") { picking = true }
                            Button("Delete", role: .destructive) { change(nil) }
                        }
                    } else { Button("Edit cover", image: .edit) { picking = true } }
                }
            }.labelStyle(BarIconStyle()).buttonStyle(.plain).foregroundStyle(.white).padding(.horizontal, 4).frame(minHeight: 56)
            Cover(book: book).frame(maxWidth: 560).padding(.horizontal, 16).frame(maxHeight: .infinity)
        }
        .background(Color.black.ignoresSafeArea()).notice($notice).preferredColorScheme(.dark)
        .photosPicker(isPresented: $picking, selection: $picked, matching: .images)
        .onChange(of: picked) { _, item in
            guard let item else { return }
            picked = nil
            Task { change(try? await item.loadTransferable(type: Data.self), failed: true) }
        }
        .task(id: library.coverEdits[book.id]) {
            chosen = await Artwork.shared.hasChosenCover(book)
            file = try? await Artwork.shared.coverFile(book, host: runtime.host)
        }
    }

    /// `failed` says that no data means the picture couldn't be read, not that the cover goes.
    private func change(_ data: Data?, failed: Bool = false) {
        Task {
            let done = data == nil && failed ? false : await library.chooseCover(data, for: book)
            notice = done ? "Cover updated" : "Couldn’t update the cover"
        }
    }
}

private struct SummaryText: View {
    let text: String
    @State private var expanded = false
    @State private var full: CGFloat = 0
    @State private var folded: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { expanded.toggle() }
        } label: {
            VStack(spacing: 4) {
                Text(text).lineLimit(expanded ? nil : 3).frame(maxWidth: .infinity, alignment: .leading)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { if !expanded { folded = $0 } }
                    .background {
                        Text(text).fixedSize(horizontal: false, vertical: true).hidden()
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { full = $0 }
                    }
                if expanded || full > folded + 1 {
                    Image(.expandMore).frame(height: 32)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                }
            }.font(.subheadline).multilineTextAlignment(.leading)
        }.buttonStyle(.plain)
    }
}

/// Rows of pieces as wide as they need to be.
struct TagFlow: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(width: proposal.width ?? 320, subviews: subviews, origin: nil)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        _ = arrange(width: bounds.width, subviews: subviews, origin: bounds.origin)
    }

    private func arrange(width: CGFloat, subviews: Subviews, origin: CGPoint?) -> CGSize {
        var x: CGFloat = 0
        var y: CGFloat = 0
        var height: CGFloat = 0
        for subview in subviews {
            let proposal = ProposedViewSize(width: width, height: nil)
            let size = subview.sizeThatFits(proposal)
            if x > 0 && x + size.width > width { y += height + 8; x = 0; height = 0 }
            if let origin { subview.place(at: CGPoint(x: origin.x + x, y: origin.y + y), proposal: proposal) }
            height = max(height, size.height)
            x += size.width + 8
        }
        return CGSize(width: width, height: y + height)
    }
}

private struct GenreShelf: View {
    let genre: String
    @Environment(Library.self) private var library
    var body: some View {
        let books = library.favorites.compactMap { item -> Book? in
            guard case .online(_, let manga) = item.book.origin, let genres = manga.genre,
                  genres.split(separator: ",").contains(where: { $0.trimmingCharacters(in: .whitespaces) == genre })
            else { return nil }
            return item.book
        }
        VStack(spacing: 0) {
            ScreenBar(genre, back: true) { EmptyView() }
            if books.isEmpty { NoResults(title: "No matching titles in your library").padding(.top, 60) }
            else { ScrollView { BookGrid(books: books, options: LibraryDisplay.load(), browse: false) } }
        }.screenSurface()
    }
}
