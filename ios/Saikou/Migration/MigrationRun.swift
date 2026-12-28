import Foundation
import SaikouRuntime

protocol MigrationHost: ChapterProvider {
    func search(_ params: SearchParams) async throws -> MangasPage
}

extension ExtensionHost: MigrationHost {}

/// Looks for replacements of several titles, one title after the other, and moves them.
@MainActor @Observable final class MigrationRun {
    enum Answer {
        case searching, none, found(Listing)

        var match: Listing? { if case .found(let item) = self { item } else { nil } }
        var isSearching: Bool { if case .searching = self { true } else { false } }
    }

    struct Row: Identifiable {
        let item: Listing
        var answer = Answer.searching
        var writing = false
        var id: String { item.id }
    }

    private(set) var rows: [Row]
    /// How much of the list is written, while it is.
    private(set) var progress: Double?
    /// Nothing is left to do here.
    private(set) var ended = false
    var notice: String?
    /// The downloaded chapters of old titles that stayed on the phone.
    var left: Set<String> = []

    let rules: MigrationRules
    private let keywords: String
    /// None of these can take the place of another one.
    private let batch: Set<String>
    private var taken: Set<String> = []
    @ObservationIgnored private let library: Library
    @ObservationIgnored private var host: (any MigrationHost)?
    @ObservationIgnored private var searching: Task<Void, Never>?
    @ObservationIgnored private var writing: Task<Void, Never>?
    @ObservationIgnored private var current: (id: String, work: Task<Listing?, Never>)?
    @ObservationIgnored private var picks: [String: Task<Void, Never>] = [:]

    init(_ items: [Listing], library: Library, rules: MigrationRules, keywords: String = "") {
        rows = items.map { Row(item: $0) }
        batch = Set(items.map(\.id))
        (self.library, self.rules, self.keywords) = (library, rules, keywords)
    }

    isolated deinit { stop() }

    /// The screen is about to go, maybe after a title that is being moved. No other one is started.
    private var leaving = false

    /// Ends the search. What is being moved comes to its end first, as its downloads may leave a question.
    func leave() {
        stop()
        leaving = true
        if !rows.contains(where: \.writing) { (left, ended) = ([], true) }
    }

    func stop() {
        searching?.cancel()
        writing?.cancel()
        current?.work.cancel()
        for pick in picks.values { pick.cancel() }
    }

    var settled: Int { rows.count { !$0.answer.isSearching } }
    var busy: Bool { progress != nil || settled < rows.count || rows.contains(where: \.writing) }
    /// Whether the whole list can be moved.
    var ready: Bool { !busy && rows.contains { $0.answer.match != nil } }

    private func index(_ id: String) -> Int? { rows.firstIndex { $0.id == id } }

    private func remove(_ id: String) {
        rows.removeAll { $0.id == id }
        if rows.isEmpty { ended = true }
    }

    // MARK: Searching

    func start(_ sources: [Source], host: any MigrationHost) {
        self.host = host
        guard searching == nil else { return }
        searching = Task { [weak self] in
            for id in self?.rows.map(\.id) ?? [] { await self?.search(id, sources) }
        }
    }

    private func search(_ id: String, _ sources: [Source]) async {
        guard !Task.isCancelled, let index = index(id), rows[index].answer.isSearching, picks[id] == nil else { return }
        let item = rows[index].item
        let work = Task { await find(item, in: sources) }
        current = (id, work)
        let match = await work.value
        current = nil
        guard !work.isCancelled, let index = self.index(id), rows[index].answer.isSearching, picks[id] == nil else { return }
        rows[index].answer = match.map(Answer.found) ?? .none
        if match == nil ? rules.hideUnmatched : rules.hideWithoutUpdates && (match?.latestChapter ?? 0) <= (item.latestChapter ?? 0) { remove(id) }
    }

    private func find(_ item: Listing, in sources: [Source]) async -> Listing? {
        guard rules.byChapters else {
            for source in sources {
                if Task.isCancelled { return nil }
                if let match = await ask(source, for: item) { return match }
            }
            return nil
        }
        return await withTaskGroup(of: (Int, Listing?).self) { group in
            var matches: [(place: Int, item: Listing)] = []
            func take(_ answer: (Int, Listing?)?) {
                if let answer, let match = answer.1 { matches.append((answer.0, match)) }
            }
            for (n, source) in sources.enumerated() {
                if n >= 5 { take(await group.next()) }
                group.addTask { (n, await self.ask(source, for: item)) }
            }
            while let answer = await group.next() { take(answer) }
            return matches.sorted { $0.place < $1.place }.max { ($0.item.latestChapter ?? 0) < ($1.item.latestChapter ?? 0) }?.item
        }
    }

    /// The title's match on a source, with its chapters.
    private func ask(_ source: Source, for item: Listing) async -> Listing? {
        guard let host else { return nil }
        let match = TitleMatch(title: item.book.sourceTitle, keywords: keywords, deep: rules.deep)
        let books = try? await withHostTimeout(.seconds(25)) {
            try await withThrowingTaskGroup(of: (Int, [Manga]).self) { group in
                for (n, query) in match.queries.enumerated() {
                    group.addTask { (n, try await host.search(SearchParams(sourceId: source.id, query: query)).mangas) }
                }
                var pages: [(Int, [Manga])] = []
                for try await page in group { pages.append(page) }
                return pages.sorted { $0.0 < $1.0 }.flatMap(\.1).map { Book(source: source, manga: $0) }
            }
        }
        guard let best = books.flatMap(match.best), !batch.contains(best.id) else { return nil }
        let known = library.listing(best)
        let fresh = (try? await known.refreshed(with: host)) ?? known
        return fresh.chapters.isEmpty ? nil : fresh
    }

    // MARK: Rows

    /// Leaves a title out.
    func skip(_ id: String) {
        if current?.id == id { current?.work.cancel() }
        picks.removeValue(forKey: id)?.cancel()
        remove(id)
    }

    /// Takes the title that was chosen by hand.
    func pick(_ book: Book, for id: String) {
        guard !batch.contains(book.id) else { return notice = "This entry is part of this migration and cannot be a target" }
        guard let host, let index = index(id) else { return }
        rows[index].answer = .searching
        picks[id]?.cancel()
        if current?.id == id { current?.work.cancel() }
        picks[id] = Task { [weak self, library] in
            let fetched = try? await library.listing(book).refreshed(with: host)
            guard let self, !Task.isCancelled, let index = self.index(id) else { return }
            picks[id] = nil
            if let fetched, !fetched.chapters.isEmpty { rows[index].answer = .found(fetched) }
            else {
                rows[index].answer = .none
                notice = "No chapters found, this entry cannot be used for migration"
            }
        }
    }

    // MARK: Moving

    /// Moves one title now, or copies it.
    func write(_ id: String, replace: Bool) {
        Task {
            switch await move(id, replace: replace) {
            case .done: break
            case .failed: notice = Self.failed(1)
            case .held: notice = Self.held(1)
            }
        }
    }

    private enum Move { case done, failed, held }

    private func move(_ id: String, replace: Bool) async -> Move {
        guard !leaving, let host, let index = index(id), !rows[index].writing, let match = rows[index].answer.match else { return .done }
        // Two titles never go to the same one, not even at the same time.
        guard taken.insert(match.id).inserted else { return .held }
        rows[index].writing = true
        defer { if leaving, !rows.contains(where: \.writing) { ended = true } }
        do {
            left.formUnion(try await library.migrate(rows[index].item, to: match, host: host, replace: replace, flags: MigrationFlags(rawValue: rules.flags)))
            remove(id)
            return .done
        } catch {
            taken.remove(match.id)
            if let index = self.index(id) { rows[index].writing = false }
            return .failed
        }
    }

    /// Moves every title that has a match, or copies them.
    func writeAll(replace: Bool) {
        guard ready else { return }
        progress = 0
        writing = Task { [weak self] in
            var failed = 0, held = 0
            let ids = self?.rows.filter { $0.answer.match != nil }.map(\.id) ?? []
            for (n, id) in ids.enumerated() {
                guard let self, !Task.isCancelled else { break }
                // Its own task, as a cancelled one would leave the title with half of it done.
                switch await Task(operation: { await self.move(id, replace: replace) }).value {
                case .done: break
                case .failed: failed += 1
                case .held: held += 1
                }
                if progress != nil { progress = Double(n + 1) / Double(ids.count) }
            }
            guard let self else { return }
            progress = nil
            let news = [failed > 0 ? Self.failed(failed) : nil, held > 0 ? Self.held(held) : nil].compactMap(\.self)
            if !news.isEmpty { notice = news.joined(separator: "\n") }
            else if !Task.isCancelled { ended = true }
        }
    }

    /// Stops after the title that is being moved.
    func cancelWriting() { writing?.cancel() }

    static func failed(_ count: Int) -> String {
        count == 1 ? "An entry could not be migrated and stays in the list" : "\(count) entries could not be migrated and stay in the list"
    }
    static func held(_ count: Int) -> String {
        count == 1 ? "An entry was not migrated because another entry was just migrated onto its match"
            : "\(count) entries were not migrated because other entries were just migrated onto their matches"
    }
    /// What became of the old titles' downloads. `carried` when they were meant to come along.
    static func left(_ count: Int, carried: Bool, several: Bool) -> String {
        if carried {
            return (count == 1 ? "A downloaded chapter" : "\(count) downloaded chapters") + " could not be moved to "
                + (!several ? "the new entry" : count == 1 ? "its new entry" : "their new entries")
        }
        return (count == 1 ? "A downloaded chapter of " : "\(count) downloaded chapters of ")
            + (!several ? "the old entry" : count == 1 ? "an old entry" : "the old entries") + (count == 1 ? " stays on this device" : " stay on this device")
    }
}
