import Foundation
import Network
import Observation
import SaikouRuntime

/// Which chapters to download, as the download menus offer them.
enum DownloadPick: Hashable {
    case next(Int), unread, bookmarked

    static let menu: [DownloadPick] = [.next(1), .next(5), .next(10), .next(25), .unread, .bookmarked]

    var title: String {
        switch self {
        case .next(1): "Next chapter"
        case .next(let count): "Next \(count) chapters"
        case .unread: "Unread"
        case .bookmarked: "Bookmarked"
        }
    }
}

/// The chapters kept on the phone, and the queue of those on their way. The queue is stored, so it
/// goes on after the app was closed.
@MainActor @Observable
final class Downloads {
    struct Job: Codable, Identifiable {
        let book: Book
        let chapter: Chapter
        /// Why the download stopped, until it is tried again.
        var failure: String?
        var id: String { Artwork.key(book, chapter) }
    }

    /// What keeps the queue from running.
    enum Wait: String {
        case wifi = "Waiting for Wi-Fi", network = "Waiting for a network connection"
        case storage = "Downloads stopped: less than 200 MB of storage is free"
    }

    nonisolated static let wifiOnly = "downloads.wifiOnly"

    private(set) var keys = Set((try? FileManager.default.contentsOfDirectory(atPath: Artwork.downloads.path)) ?? [])
    private(set) var counts: [String: Int] = [:]
    /// The oldest first.
    private(set) var jobs: [Job] = [] { didSet { store() } }
    /// The share of a chapter's pages that is there, for the downloads that run.
    private(set) var progress: [String: Double] = [:]
    private(set) var pages: [String: Int] = [:]
    private(set) var wait: Wait?
    var paused = UserDefaults.standard.bool(forKey: "downloads.paused") {
        didSet {
            UserDefaults.standard.set(paused, forKey: "downloads.paused")
            if paused { stop() } else { schedule() }
        }
    }
    /// Set once the sources are running.
    @ObservationIgnored var host: ExtensionHost? { didSet { schedule() } }
    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private let file: URL
    @ObservationIgnored private let monitor = NWPathMonitor()
    @ObservationIgnored private(set) var path: NWPath?
    @ObservationIgnored private var work: BackgroundWork?
    /// The app was left for too long to go on.
    @ObservationIgnored private var suspended = false
    private var pending: [Job] { jobs.filter { $0.failure == nil } }

    init(file: URL = URL.applicationSupportDirectory.appending(path: "download-queue.json")) {
        self.file = file
        for key in keys where key.count == 129 && key.dropFirst(64).first == "-" {
            counts[String(key.prefix(64)), default: 0] += 1
        }
        if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode([Job].self, from: data) {
            jobs = saved.filter { !keys.contains($0.id) }
        }
        monitor.pathUpdateHandler = { [weak self] path in Task { @MainActor in self?.moved(to: path) } }
        monitor.start(queue: .main)
    }

    deinit { monitor.cancel() }

    func job(_ key: String) -> Job? { jobs.first { $0.id == key } }
    var running: Bool { !tasks.isEmpty }

    // MARK: Queue

    func start(_ item: Listing, _ chapter: Chapter, library: Library) { start(item, [chapter], library: library) }

    func start(_ item: Listing, _ chapters: [Chapter], library: Library) {
        guard !item.book.isLocal else { return }
        let known = Set(jobs.filter { $0.failure == nil }.map(\.id))
        let new = chapters.map { Job(book: item.book, chapter: $0) }.filter { !known.contains($0.id) && !keys.contains($0.id) }
        guard !new.isEmpty else { return }
        if library.listings[item.id] == nil, !library.save(item) { return }
        let replaced = Set(new.map(\.id))
        jobs = jobs.filter { !replaced.contains($0.id) } + new
        schedule()
    }

    func start(_ item: Listing, _ pick: DownloadPick, library: Library) {
        var display = item.chapterDisplay
        display.ascending = true
        let chapters = display.ordered(item.chapters).filter { chapter in
            let key = Artwork.key(item.book, chapter)
            // The ones on their way don't count as the next ones.
            guard item.includesGroup(chapter), !keys.contains(key), job(key)?.failure != nil || job(key) == nil else { return false }
            if pick == .bookmarked { return library.bookmarked(item, chapter) }
            return library.position(item.book, chapter)?.finished != true
        }
        if case .next(let count) = pick { start(item, Array(chapters.prefix(count)), library: library) }
        else { start(item, chapters, library: library) }
    }

    /// Puts a waiting download first, and lets the queue run.
    func startNow(_ key: String) {
        guard let index = jobs.firstIndex(where: { $0.id == key }), tasks[key] == nil else { return }
        var job = jobs[index]
        job.failure = nil
        jobs = [job] + jobs[..<index] + jobs[(index + 1)...]
        if paused { paused = false } else { schedule() }
    }

    func retryFailed() {
        jobs = jobs.map { Job(book: $0.book, chapter: $0.chapter) }
        schedule()
    }

    func cancel(_ key: String) {
        jobs.removeAll { $0.id == key }
        tasks[key]?.cancel()
    }

    func clearQueue() {
        jobs = []
        stop()
    }

    /// Checks again what the queue waits for, after a setting or the network changed.
    func review() {
        wait = blocked()
        if wait != nil { stop() }
        schedule()
    }

    private func moved(to path: NWPath) {
        self.path = path
        review()
    }

    /// The network, which isn't known yet in the first moments of the app.
    func network() async -> NWPath? {
        for _ in 0..<40 where path == nil { try? await Task.sleep(for: .milliseconds(50)) }
        return path
    }

    private func blocked() -> Wait? {
        if !pending.isEmpty, let free = Artwork.freeSpace, free < 200 << 20 { return .storage }
        guard let path else { return nil }
        guard path.status == .satisfied else { return .network }
        let only = UserDefaults.standard.object(forKey: Self.wifiOnly) as? Bool ?? true
        return only && path.usesInterfaceType(.cellular) ? .wifi : nil
    }

    /// Ends what is running. The jobs stay, and start over later.
    private func stop() { for task in tasks.values { task.cancel() } }

    private func store() {
        if jobs.isEmpty { try? FileManager.default.removeItem(at: file) }
        else { try? JSONEncoder().encode(jobs).write(to: file, options: .atomic) }
    }

    /// The app came back to the front.
    func resume() {
        suspended = false
        review()
    }

    private func schedule() {
        guard let host else { return }
        wait = blocked()
        guard !paused, !suspended, wait == nil else {
            if tasks.isEmpty { rest() }
            return
        }
        while tasks.isEmpty, let job = pending.first {
            let key = job.id
            progress[key] = 0
            tasks[key] = Task {
                defer {
                    progress[key] = nil
                    pages[key] = nil
                    tasks[key] = nil
                    schedule()
                }
                do {
                    try await Artwork.shared.download(job.book, job.chapter, host: host, atOnce: DownloadRules.load().pages) { [weak self] done, count in
                        self?.progress[key] = Double(done) / Double(count)
                        self?.pages[key] = count
                        self?.tellWork()
                    }
                    if keys.insert(key).inserted { counts[job.book.id, default: 0] += 1 }
                    jobs.removeAll { $0.id == key }
                    finished += 1
                } catch {
                    guard !Task.isCancelled, let index = jobs.firstIndex(where: { $0.id == key }) else { return }
                    jobs[index].failure = message(error)
                    failed += 1
                }
            }
        }
        if tasks.isEmpty { rest() } else { tellWork() }
    }

    // MARK: Away from the app

    /// How many chapters came to an end since the queue began to run.
    @ObservationIgnored private var finished = 0
    @ObservationIgnored private var failed = 0

    private func tellWork() {
        guard let job = jobs.first(where: { tasks[$0.id] != nil }) else { return }
        if work == nil {
            work = BackgroundWork("downloads", title: "Downloading") { [weak self] asked in
                self?.work = nil
                if asked { self?.paused = true } else { self?.suspended = true; self?.stop() }
            }
        }
        let left = pending.count
        work?.update(done: Double(finished + failed) + progress[job.id, default: 0], of: finished + failed + left,
                     title: Notices.hidden ? "Downloading" : job.book.title,
                     detail: Notices.hidden ? (left == 1 ? "1 chapter left" : "\(left) chapters left") : "\(job.chapter.name) · \(left) left")
    }

    /// Nothing runs any more.
    private func rest() {
        work?.end()
        work = nil
        if failed > 0 { Notices.shared.downloadsFailed(failed) }
        if wait == .storage, finished + failed > 0 { Notices.shared.storageFull() }
        (finished, failed) = (0, 0)
    }

    // MARK: On the phone

    func removeAll(of item: Listing, library: Library) {
        for job in jobs where job.book.id == item.id { cancel(job.id) }
        remove(keys.filter { $0.hasPrefix(item.id) }, library: library)
    }

    /// Gives what is downloaded, or waits to be, to the new addresses of chapters.
    func move(_ book: Book, _ moves: [(old: Chapter, new: Chapter)]) {
        for (old, new) in moves {
            let (from, to) = (Artwork.key(book, old), Artwork.key(book, new))
            guard !keys.contains(to) else { continue }
            if keys.contains(from) {
                let files = [from, to].map { Artwork.downloads.appending(path: $0) }
                guard (try? FileManager.default.moveItem(at: files[0], to: files[1])) != nil else { continue }
                keys.remove(from)
                keys.insert(to)
            } else if tasks[from] == nil, job(to) == nil, let index = jobs.firstIndex(where: { $0.id == from }) {
                jobs[index] = Job(book: book, chapter: new, failure: jobs[index].failure)
            }
        }
    }

    /// Gives the downloaded chapters of a title to the same chapters of another one, and returns those
    /// that stayed behind.
    @discardableResult
    func transfer(from old: Listing, to new: Listing, move: Bool) async -> Set<String> {
        if move { for job in jobs where job.book.id == old.id { cancel(job.id) } }
        var left = old.chapters.filter { keys.contains(Artwork.key(old.book, $0)) }
        var free = Dictionary(grouping: new.chapters.filter { $0.chapterNumber >= 0 && !keys.contains(Artwork.key(new.book, $0)) }, by: \.chapterNumber)
        // A chapter of the same group first, so that none takes the place of another one.
        for sameGroup in [true, false] {
            for chapter in left {
                guard let index = free[chapter.chapterNumber]?.firstIndex(where: { !sameGroup || $0.scanlator == chapter.scanlator }),
                      let match = free[chapter.chapterNumber]?.remove(at: index) else { continue }
                let (from, to) = (Artwork.key(old.book, chapter), Artwork.key(new.book, match))
                guard (try? await Artwork.shared.transferDownload(from, to: to, move: move)) != nil else { continue }
                left.removeAll { $0.url == chapter.url }
                if job(to) != nil { cancel(to) }
                if keys.insert(to).inserted { counts[new.id, default: 0] += 1 }
                if move, keys.remove(from) != nil { counts[old.id, default: 1] -= 1 }
            }
        }
        return Set(left.map { Artwork.key(old.book, $0) })
    }

    func remove(_ key: String, library: Library) { remove([key], library: library) }

    func remove(_ doomed: Set<String>, library: Library) {
        Task {
            for key in doomed where keys.contains(key) {
                do {
                    try await Artwork.shared.removeDownload(key)
                    if keys.remove(key) != nil { counts[String(key.prefix(64)), default: 1] -= 1 }
                } catch { library.error = message(error) }
            }
        }
    }
}
