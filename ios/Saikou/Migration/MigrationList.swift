import SaikouRuntime
import SwiftUI

/// The titles that are being moved, each next to what was found for it.
struct MigrationList: View {
    private struct Row: Identifiable, Hashable { let id: String }

    @State var run: MigrationRun
    let sources: [Source]
    @Environment(RuntimeModel.self) private var runtime
    @Environment(Library.self) private var library
    @Environment(Downloads.self) private var downloads
    @Environment(Catalog.self) private var catalog
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var colors
    @State private var stopping = false
    /// Whether it asks before copying or migrating everything.
    @State private var copying = false
    @State private var migrating = false
    @State private var searching: Row?
    @State private var details: Book?

    var body: some View {
        VStack(spacing: 0) {
            ScreenBar(run.rows.isEmpty ? "Migration" : "Migration (\(run.settled)/\(run.rows.count))", back: true, leave: { stopping = true }) {
                Group {
                    Button("Copy", image: .contentCopy) { copying = true }
                    Button("Migrate", image: run.rows.count == 1 ? .done : .doneAll) { migrating = true }
                }.disabled(!run.ready).opacity(run.ready ? 1 : 0.38)
            }
            if runtime.host == nil { RuntimeNotice().padding() }
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(run.rows) { row($0) }
                }.padding(.leading, 16).padding(.trailing, 4).padding(.vertical, 8)
            }
        }
        .screenSurface().navigationBarBackButtonHidden().interactiveDismissDisabled()
        .overlay(alignment: .bottom) {
            // Its time runs once nothing covers it.
            if !run.left.isEmpty, run.progress == nil { question }
        }
        .notice($run.notice)
        .overlay { if let progress = run.progress { writing(progress) } }
        .task(id: runtime.host != nil) { if let host = runtime.host { run.start(sources, host: host) } }
        .onChange(of: run.busy, initial: true) { _, busy in UIApplication.shared.isIdleTimerDisabled = busy }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .onChange(of: run.ended && run.left.isEmpty, initial: true) { _, over in if over { dismiss() } }
        .alert("Stop migrating?", isPresented: $stopping) {
            Button("Cancel", role: .cancel) {}
            Button("Stop", role: .destructive) { run.leave() }
        }
        .alert(title("Migrate"), isPresented: $migrating) {
            Button("Cancel", role: .cancel) {}
            Button("Migrate") { run.writeAll(replace: true) }
        } message: { Text(skipped) }
        .alert(title("Copy"), isPresented: $copying) {
            Button("Cancel", role: .cancel) {}
            Button("Copy") { run.writeAll(replace: false) }
        } message: { Text(skipped) }
        .navigationDestination(item: $details) { EntryScreen(book: $0) }
        .navigationDestination(item: $searching) { row in
            if let item = library.listings[row.id] {
                GlobalSearch(replacing: Replacing(item: item, sources: sources) { book in
                    searching = nil
                    run.pick(book, for: row.id)
                })
            }
        }
    }

    // MARK: Rows

    private func row(_ row: MigrationRun.Row) -> some View {
        HStack(alignment: .center, spacing: 0) {
            card(row.item, saved: false).frame(maxWidth: 150, maxHeight: .infinity, alignment: .top).layoutPriority(1)
            Image(.arrowForward).foregroundStyle(colors.muted).frame(minWidth: 32, maxWidth: .infinity).accessibilityHidden(true)
            Group {
                switch row.answer {
                case .searching: ProgressView().frame(maxWidth: .infinity).aspectRatio(2 / 3, contentMode: .fit)
                case .none: missing
                case .found(let item): card(item, saved: library.listings[item.id]?.added != nil)
                }
            }.frame(maxWidth: 150, maxHeight: .infinity, alignment: .top).layoutPriority(1)
            action(row).frame(width: 44)
        }.fixedSize(horizontal: false, vertical: true)
    }

    private func card(_ item: Listing, saved: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Cover(book: item.book)
                .overlay(alignment: .bottomLeading) {
                    Text(item.book.title).font(.caption.weight(.semibold)).foregroundStyle(.white).lineLimit(2).multilineTextAlignment(.leading)
                        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                        .background(alignment: .bottom) {
                            LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom).padding(.top, -24)
                        }
                }
                .overlay(alignment: .topLeading) {
                    HStack(spacing: 0) {
                        if saved { InLibraryBadge() }
                        Text("\(item.chapters.count)").font(.caption2.weight(.semibold)).padding(.horizontal, 4).frame(minHeight: 18)
                            .foregroundStyle(colors.onUnread).background(colors.unread)
                    }.clipShape(.rect(cornerRadius: 4)).padding(4)
                }
                .clipShape(.rect(cornerRadius: 4))
            Text(source(item)).font(.subheadline.weight(.medium)).lineLimit(1).padding(.top, 4).padding(.horizontal, 4)
            Text("Latest: " + (item.latestChapter?.formatted(.number.grouping(.never).precision(.fractionLength(0...3))) ?? "Unknown"))
                .font(.subheadline).lineLimit(1).padding(.horizontal, 4)
        }
        .padding(4).press(item.book.title, tap: { details = item.book }, hold: nil)
        .accessibilityValue("\(source(item)), ^[\(item.chapters.count) chapter](inflect: true)")
    }

    private var missing: some View {
        VStack(alignment: .leading, spacing: 4) {
            colors.raised.aspectRatio(2 / 3, contentMode: .fit).overlay { Image(.broken).icon(48).foregroundStyle(colors.muted) }
                .clipShape(.rect(cornerRadius: 4))
            Text("No alternatives found").font(.subheadline.weight(.medium)).padding(.horizontal, 4)
        }.padding(4)
    }

    /// The language only tells something where there is more than one.
    private func source(_ item: Listing) -> String {
        guard case .online(let source, _) = item.book.origin else { return item.book.subtitle }
        let languages = Set(catalog.visibleSources.map(\.lang)).subtracting(["all", "other"])
        return languages == [source.lang] || source.lang.isEmpty ? source.name : "\(source.name) (\(source.lang.uppercased()))"
    }

    @ViewBuilder private func action(_ row: MigrationRun.Row) -> some View {
        if row.writing { ProgressView() }
        else if row.answer.isSearching {
            Button("Don't migrate", image: .close) { run.skip(row.id) }.labelStyle(BarIconStyle()).buttonStyle(.plain).foregroundStyle(colors.muted)
        } else {
            Menu {
                Button("Search manually") { searching = Row(id: row.id) }
                Button("Don't migrate") { run.skip(row.id) }
                if row.answer.match != nil {
                    Button("Migrate now") { run.write(row.id, replace: true) }
                    Button("Copy now") { run.write(row.id, replace: false) }
                }
            } label: { Label("Actions for \(row.item.book.title)", image: .moreVert) }
                .labelStyle(BarIconStyle()).menuIndicator(.hidden).buttonStyle(.plain).foregroundStyle(colors.muted)
        }
    }

    // MARK: Questions

    private func title(_ action: String) -> String { "\(action) \(run.rows.count) " + (run.rows.count == 1 ? "entry?" : "entries?") }
    private var skipped: String {
        let count = run.rows.count { $0.answer.match == nil }
        return count == 0 ? "" : count == 1 ? "An entry was skipped" : "\(count) entries were skipped"
    }

    private var question: some View {
        SnackBar(text: MigrationRun.left(run.left.count, carried: run.rules[.downloads], several: true), button: "Delete them") {
            downloads.remove(run.left, library: library)
            run.left = []
        } close: { run.left = [] }
        .task(id: run.left) {
            try? await Task.sleep(for: .seconds(10))
            if !Task.isCancelled { run.left = [] }
        }
    }

    private func writing(_ progress: Double) -> some View {
        ZStack {
            Color.black.opacity(0.4).ignoresSafeArea()
            VStack(alignment: .trailing, spacing: 24) {
                ProgressView(value: progress).tint(colors.accent)
                Button("Cancel") { run.cancelWriting() }.font(.subheadline.weight(.medium)).buttonStyle(.plain)
                    .foregroundStyle(colors.accent).frame(minHeight: 44)
            }.padding(24).frame(maxWidth: 320).background(colors.raised, in: .rect(cornerRadius: 28))
        }.accessibilityAddTraits(.isModal)
    }
}

// MARK: One title

/// Asks what to take along when one title moves, and moves it.
struct MigrationSheet: View {
    let old: Listing
    let target: Book
    let show: () -> Void
    /// Called once it is moved or copied.
    var done: () -> Void = {}
    @State private var rules = MigrationRules.load()
    @State private var choices: [(name: String, flag: MigrationFlags)] = [("Chapters", .chapters), ("Categories", .categories)]
    /// The choices are all there.
    @State private var asked = false
    @State private var busy = false
    @State private var failure: String?
    @State private var left: Set<String> = []
    @Environment(RuntimeModel.self) private var runtime
    @Environment(Library.self) private var library
    @Environment(Downloads.self) private var downloads
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var colors

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Select data to include").font(.title2).padding(.horizontal, 24).padding(.top, 28).padding(.bottom, 12).accessibilityAddTraits(.isHeader)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(choices, id: \.name) { SheetRow.check($0.name, $rules[$0.flag]) }
                    if let failure { Text(failure).font(.subheadline).foregroundStyle(.red).padding(.horizontal, 24).padding(.top, 12) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.scrollBounceBehavior(.basedOnSize)
            HStack(spacing: 24) {
                Button("Show entry") { dismiss(); show() }
                Spacer(minLength: 0)
                Group {
                    Button("Copy") { move(replace: false) }
                    Button("Migrate") { move(replace: true) }
                }.disabled(!asked)
            }.font(.subheadline.weight(.medium)).foregroundStyle(colors.accent).frame(minHeight: 60).padding(.horizontal, 24)
        }
        .buttonStyle(.plain).foregroundStyle(colors.ink).disabled(busy).overlay { if busy { ProgressView() } }
        .background(colors.bar.ignoresSafeArea())
        .presentationDetents([.medium, .large]).presentationDragIndicator(.visible).interactiveDismissDisabled(busy)
        .task {
            let saved = downloads.counts[old.id, default: 0] > 0
            let cover = await Artwork.shared.chosenCover(old.book) != nil
            if cover { choices.append(("Custom cover", .cover)) }
            if !old.notes.isEmpty { choices.append(("Notes", .notes)) }
            if saved { choices += [("Downloaded chapters", .downloads), ("Delete downloaded", .removeDownloads)] }
            asked = true
        }
        .alert(MigrationRun.left(left.count, carried: rules[.downloads], several: false), isPresented: Binding { !left.isEmpty } set: { _ in }) {
            Button("Delete them", role: .destructive) { downloads.remove(left, library: library); finish() }
            Button("Keep them", role: .cancel, action: finish)
        }
    }

    private func move(replace: Bool) {
        guard let host = runtime.host else { return failure = "Could not migrate this entry" }
        (busy, failure) = (true, nil)
        MigrationRules.change { $0.flags = rules.flags }
        Task {
            defer { busy = false }
            do {
                left = try await library.migrate(old, to: library.listing(target), host: host, replace: replace, flags: MigrationFlags(rawValue: rules.flags))
                if left.isEmpty { finish() }
            } catch { failure = "Could not migrate this entry" }
        }
    }

    private func finish() {
        left = []
        dismiss()
        done()
    }
}

/// The title that a search looks for a replacement for.
struct Replacing {
    let item: Listing
    let sources: [Source]
    /// Takes the replacement. Without it the title moves at once.
    var pick: ((Book) -> Void)?
}

extension View {
    /// Asks how to move the title once its replacement was tapped.
    func migration(of replacing: Replacing?, to target: Binding<Book?>, show: @escaping (Book) -> Void) -> some View {
        sheet(item: target) { book in
            if let replacing {
                MigrationSheet(old: replacing.item, target: book) { show(book) } done: { Route.shared.go(.title(book)) }
            }
        }
    }
}
