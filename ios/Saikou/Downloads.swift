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
    enum Wait: String { case wifi = "Waiting for Wi-Fi", network = "Waiting for a network connection" }

    static let wifiOnly = "downloads.wifiOnly"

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
    @ObservationIgnored private var path: NWPath?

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
        let chapters = item.chapters.reversed().filter { chapter in
            guard item.includesGroup(chapter), !keys.contains(Artwork.key(item.book, chapter)) else { return false }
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
        let old = wait
        wait = blocked()
        if wait != nil, old == nil { stop() } else { schedule() }
    }

    private func moved(to path: NWPath) {
        self.path = path
        review()
    }

    private func blocked() -> Wait? {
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

    private func schedule() {
        guard !paused, wait == nil, let host else { return }
        while tasks.count < 2, let job = jobs.first(where: { $0.failure == nil && tasks[$0.id] == nil }) {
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
                    try await Artwork.shared.download(job.book, job.chapter, host: host) { [weak self] done, count in
                        self?.progress[key] = Double(done) / Double(count)
                        self?.pages[key] = count
                    }
                    if keys.insert(key).inserted { counts[job.book.id, default: 0] += 1 }
                    jobs.removeAll { $0.id == key }
                } catch {
                    guard !Task.isCancelled, let index = jobs.firstIndex(where: { $0.id == key }) else { return }
                    jobs[index].failure = message(error)
                }
            }
        }
    }

    // MARK: On the phone

    func removeAll(of item: Listing, library: Library) {
        for job in jobs where job.book.id == item.id { cancel(job.id) }
        remove(keys.filter { $0.hasPrefix(item.id) }, library: library)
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
