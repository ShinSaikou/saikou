import SaikouRuntime
import SwiftUI

protocol ChapterProvider: Sendable {
    func sources() async throws -> [Source]
    func mangaUpdate(_ params: MangaUpdateParams) async throws -> MangaUpdate
}

extension ExtensionHost: ChapterProvider {}

// HostBridge resumes a cancelled call immediately and sends rpc.cancel to the VM.
// Bound the whole call, including extension code and any retries between HTTP requests.
func withHostTimeout<T: Sendable>(_ duration: Duration, operation: @escaping @Sendable () async throws -> T) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        defer { group.cancelAll() }
        group.addTask(operation: operation)
        group.addTask {
            try await Task.sleep(for: duration)
            throw HostError(code: .timeout, message: "The extension request timed out.", retryable: true)
        }
        guard let value = try await group.next() else { throw CancellationError() }
        try Task.checkCancellation()
        return value
    }
}

struct RefreshStatus {
    let total: Int
    var completed = 0
    var failed = 0
    var newChapters = 0
    var stopped = false
    var active: [String: String] = [:]
    var missingSources = false

    var summary: String {
        if total == 0 { return "No online titles to check." }
        var parts = ["\(completed - failed) checked"]
        if stopped { parts.insert("Stopped", at: 0) }
        if failed > 0 { parts.append("\(failed) failed") }
        if newChapters > 0 { parts.append("\(newChapters) new") }
        else if completed > failed { parts.append("No new chapters") }
        return parts.joined(separator: " · ")
    }
}

/// A title the last update could not check. It is kept until an update checks the title again.
struct UpdateFailure: Codable, Equatable {
    var source: String
    var reason: String
}

extension Library {
    static let lastUpdate = "library.lastUpdate"
    /// The titles an automatic update still had to check when it was interrupted.
    private static let unfinished = "library.unfinished"

    /// Whether an automatic update stopped before its last title.
    static var interrupted: Bool { UserDefaults.standard.stringArray(forKey: unfinished)?.isEmpty == false }

    /// Looks for new chapters in the library, or in the titles of `only`. An `automatic` update leaves
    /// out what the settings tell it to, and goes on where the last one was interrupted.
    func refreshAll(_ host: any ChapterProvider, only: Set<String>? = nil, automatic: Bool = false,
                    timeout: Duration = .seconds(90)) async {
        guard !refreshing, !Task.isCancelled else { return }
        let rules = updateRules(), defaults = UserDefaults.standard
        let rest = automatic ? defaults.stringArray(forKey: Self.unfinished).map(Set.init) ?? [] : []
        var skipped: [String: Int] = [:]
        let items = favorites.filter { item in
            guard !item.book.isLocal, only.map({ $0.contains(item.id) }) ?? rules.categories.allows(shelfKeys(item)) else { return false }
            guard let reason = skip(item, automatic: automatic) else { return rest.isEmpty || rest.contains(item.id) }
            skipped[reason.rawValue, default: 0] += 1
            return false
        }
        if automatic, rest.isEmpty { defaults.set(try? JSONEncoder().encode(skipped), forKey: Self.skippedKey) }
        refreshStatus = RefreshStatus(total: items.count)
        // An update that was stopped by hand leaves the next automatic one its time.
        defer {
            if only == nil, automatic || refreshStatus?.stopped != true { defaults.set(Date.now.timeIntervalSince1970, forKey: Self.lastUpdate) }
        }
        guard !items.isEmpty else {
            if automatic { defaults.removeObject(forKey: Self.unfinished) }
            return
        }
        unchecked = Set(items.map(\.id))
        if automatic { keepUnchecked() }
        found = []
        let work = UIApplication.shared.applicationState == .background ? nil
            : BackgroundWork("update", title: "Updating library", shown: !automatic) { [weak self] _ in self?.refreshTask?.cancel() }
        updateWork = work
        let task = Task { await runRefresh(items, host: host, details: automatic && rules.details, automatic: automatic, timeout: timeout) }
        refreshTask = task
        defer {
            refreshTask = nil
            work?.end()
            updateWork = nil
        }
        await withTaskCancellationHandler {
            await task.value
        } onCancel: { task.cancel() }
        if automatic { defaults.set(refreshStatus?.stopped == true ? Array(unchecked) : nil, forKey: Self.unfinished) }
        Notices.shared.chapters(found)
        Notices.shared.updateFailed(refreshStatus?.failed ?? 0)
    }

    /// iOS can end the app in the middle of an update, so what is left is written down on the way.
    private func keepUnchecked() { UserDefaults.standard.set(Array(unchecked), forKey: Self.unfinished) }

    private func runRefresh(_ items: [Listing], host: any ChapterProvider, details: Bool, automatic: Bool, timeout: Duration) async {
        defer {
            refreshStatus?.active = [:]
            refreshStatus?.stopped = Task.isCancelled
        }
        let sources: [Source]
        do {
            sources = try await withHostTimeout(min(timeout, .seconds(15))) { try await host.sources() }
        } catch {
            if !Task.isCancelled { fail(items, message(error)) }
            return
        }
        let live = Dictionary(sources.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var queues: [String: [Listing]] = [:]
        for item in items.sorted(by: { $0.book.title.localizedStandardCompare($1.book.title) == .orderedAscending }) {
            if case .online(let source, _) = item.book.origin { queues[source.id, default: []].append(item) }
        }

        // One request per source at a time. A slow site leaves room for other sources.
        await withTaskGroup(of: Void.self) { group in
            var running = 0
            for (id, queue) in queues {
                guard !Task.isCancelled else { break }
                guard let source = live[id] else {
                    refreshStatus?.missingSources = true
                    fail(queue, "Install or trust the extension in Browse.")
                    continue
                }
                if running == 4 { await group.next() } else { running += 1 }
                _ = group.addTaskUnlessCancelled {
                    await self.check(queue, source: source, host: host, details: details, automatic: automatic, timeout: timeout)
                }
            }
        }
    }

    private func check(_ queue: [Listing], source: Source, host: any ChapterProvider, details: Bool, automatic: Bool, timeout: Duration) async {
        defer { refreshStatus?.active[source.id] = nil }
        var timeouts = 0
        for (index, queued) in queue.enumerated() {
            guard !Task.isCancelled else { return }
            // The network it may use was left meanwhile.
            if automatic, let path = downloads?.path, !AutomaticUpdate.allowed(updateRules(), path) { refreshTask?.cancel(); return }
            if automatic, unchecked.count % 20 == 0 { keepUnchecked() }
            guard let item = listings[queued.id], item.added != nil else {
                refreshStatus?.completed += 1
                unchecked.remove(queued.id)
                continue
            }
            refreshStatus?.active[source.id] = "\(source.name) · \(item.book.title)"
            if let status = refreshStatus {
                updateWork?.update(done: Double(status.completed), of: status.total, title: "Updating library", detail: Notices.hidden ? "" : item.book.title)
            }
            do {
                let fetched = try await item.refreshed(with: host, liveSource: source, details: details, timeout: timeout)
                try Task.checkCancellation()
                let (saved, news) = accept(fetched)
                refreshStatus?.newChapters += news.count
                if !news.isEmpty {
                    found.append((saved, news))
                    downloadNew(saved, news)
                }
                refreshStatus?.completed += 1
                failures[item.id] = nil
                unchecked.remove(item.id)
                timeouts = 0
            } catch {
                guard !Task.isCancelled else { return }
                let code = (error as? HostError)?.code
                timeouts = code == .timeout ? timeouts + 1 : 0
                let remaining = queue.count - index
                if code == .untrusted || code == .sourceNotFound { refreshStatus?.missingSources = true }
                if remaining > 1 && (timeouts >= 2 || code == .cloudflare || code == .untrusted || code == .sourceNotFound) {
                    let blocked = code == .untrusted || code == .sourceNotFound || code == .cloudflare
                    fail([item], message(error))
                    fail(Array(queue[(index + 1)...]), blocked ? message(error)
                         : "Not checked: the site kept timing out during this update.")
                    return
                }
                fail([item], message(error))
            }
        }
    }
}

extension Library {
    private func fail(_ items: [Listing], _ reason: String) {
        refreshStatus?.completed += items.count
        refreshStatus?.failed += items.count
        unchecked.subtract(items.map(\.id))
        for item in items { failures[item.id] = UpdateFailure(source: item.book.subtitle, reason: reason) }
    }

    /// What failed to update and is still in the library, by source.
    var updateErrors: [(source: String, items: [(listing: Listing, reason: String)])] {
        let rows = failures.compactMap { id, failure -> (String, Listing, String)? in
            guard let item = listings[id], item.added != nil else { return nil }
            return (failure.source, item, failure.reason)
        }
        return Dictionary(grouping: rows, by: \.0).sorted { $0.key < $1.key }.map { source, rows in
            (source, rows.map { ($0.1, $0.2) }.sorted { $0.0.book.title.localizedStandardCompare($1.0.book.title) == .orderedAscending })
        }
    }
}

struct UpdateErrors: View {
    @Environment(Library.self) private var library
    @Environment(RuntimeModel.self) private var runtime
    @Environment(\.palette) private var colors
    @Environment(\.dismiss) private var dismiss
    @State private var migrating: [String] = []

    var body: some View {
        let groups = library.updateErrors
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                Text("Update errors").font(.headline).padding(.horizontal, 16).padding(.top, 28).padding(.bottom, 8)
                    .accessibilityAddTraits(.isHeader)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(groups, id: \.source) { group in
                            HStack {
                                SectionCaption(group.source).frame(maxWidth: .infinity, alignment: .leading)
                                Button("Migrate") { migrating = group.items.map(\.listing.id) }.font(.subheadline.weight(.medium))
                                    .foregroundStyle(colors.accent).frame(minHeight: 44).accessibilityLabel("Migrate the entries of \(group.source)")
                            }.padding(.horizontal, 16).padding(.top, 6)
                            ForEach(group.items, id: \.listing.id) { row in
                                NavigationLink { EntryScreen(book: row.listing.book) } label: {
                                    HStack(spacing: 16) {
                                        Cover(book: row.listing.book).frame(width: 40)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(row.listing.book.title).font(.subheadline).lineLimit(1)
                                            Text(row.reason).font(.caption).foregroundStyle(colors.muted).lineLimit(3)
                                        }.multilineTextAlignment(.leading)
                                        Spacer(minLength: 0)
                                    }.padding(.horizontal, 16).padding(.vertical, 6).contentShape(Rectangle())
                                }
                            }
                        }
                        if groups.isEmpty { NoResults(title: "Everything is up to date.").frame(maxWidth: .infinity).padding(.top, 60) }
                    }
                }
                HStack(spacing: 28) {
                    if library.refreshStatus?.missingSources == true {
                        NavigationLink("Manage extensions") { ExtensionsScreen() }
                    }
                    Spacer()
                    Button("Retry") {
                        guard let host = runtime.host else { return }
                        let ids = Set(groups.flatMap(\.items).map(\.listing.id))
                        Task { await library.refreshAll(host, only: ids) }
                        dismiss()
                    }.disabled(groups.isEmpty || runtime.host == nil || library.refreshing)
                }.font(.subheadline.weight(.medium)).foregroundStyle(colors.accent).padding(.horizontal, 24).frame(minHeight: 60)
            }.buttonStyle(.plain).screenSurface()
            .navigationDestination(isPresented: Binding { !migrating.isEmpty } set: { if !$0 { migrating = [] } }) { MigrationScreen(ids: migrating) }
        }.presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
    }
}

/// How the running update is getting on, and what the last one did.
struct RefreshBanner: View {
    @Environment(Library.self) private var library
    @Environment(\.palette) private var colors
    @State private var details = false

    var body: some View {
        if let status = library.refreshStatus {
            HStack(spacing: 12) {
                if library.refreshing {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text("\(status.completed) of \(status.total)").monospacedDigit()
                            Text(status.active.values.sorted().first ?? "Checking sources…")
                                .lineLimit(1).foregroundStyle(colors.muted)
                        }
                        ProgressView(value: Double(status.completed), total: Double(max(1, status.total)))
                    }
                    Button("Stop") { library.refreshTask?.cancel() }
                } else {
                    Text(status.summary)
                    Spacer()
                    if status.failed > 0 { Button("Details") { details = true } }
                    Button("Dismiss", image: .close) { library.refreshStatus = nil }
                        .labelStyle(.iconOnly).foregroundStyle(colors.muted)
                }
            }
            .font(.subheadline).padding(.horizontal).frame(minHeight: 44)
            .sheet(isPresented: $details) { UpdateErrors() }
        }
    }
}
