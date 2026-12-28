import Foundation
import SaikouRuntime

/// What the trackers hear of when chapters are marked as read by hand.
enum MarkedChapters: String, CaseIterable {
    case always = "Always", ask = "Ask", never = "Never"
    static let key = "tracking.markedChapters"
    static var current: Self { UserDefaults.standard.string(forKey: key).flatMap(Self.init) ?? .always }
}

/// How the library reaches the trackers. Tests put their own in its place.
struct TrackerLink {
    static let automatic = "tracking.automatic"

    var api: (Service) -> TrackerAPI = { TrackerAPI(service: $0) }
    /// Signed in, though perhaps with a sign-in that ran out.
    var knows: (Service) -> Bool = \.connected
    var ready: (Service) -> Bool = { $0.connected && !$0.expired }
    var automatic = { UserDefaults.standard.object(forKey: Self.automatic) as? Bool ?? true }
    var marked = { MarkedChapters.current }
}

/// Lets one change of the tracked entries end before the next one begins.
@MainActor final class TrackQueue {
    private var last: Task<Void, Never>?

    func run<T: Sendable>(_ work: @escaping @MainActor () async throws -> T) async throws -> T {
        let before = last
        let task = Task {
            await before?.value
            return try await work()
        }
        last = Task { _ = try? await task.value }
        return try await task.value
    }
}

extension Library {
    func track(_ id: String, on service: Service) -> Track? { listings[id]?.tracks?.first { $0.id == service.id } }

    /// Whether the title still follows the entry that `track` is about.
    private func follows(_ id: String, _ track: Track) -> Bool {
        listings[id]?.tracks?.contains { $0.id == track.id && $0.remoteId == track.remoteId } == true
    }

    func setTrack(_ track: Track?, for service: Service, on original: Listing) {
        var item = listings[original.id] ?? original
        let old = item.tracks?.first { $0.id == service.id }
        if let waiting = item.pendingTracks?[service.id], track?.remoteId != old?.remoteId || waiting <= track?.lastChapterRead ?? 0 {
            item.pendingTracks?[service.id] = nil
        }
        if track != old {
            item.tracks = ((item.tracks ?? []).filter { $0.id != service.id } + [track].compactMap(\.self)).sorted { $0.id < $1.id }
            item.trackersModifiedAt = Date.now.millis
        } else if item.pendingTracks == listings[item.id]?.pendingTracks { return }
        save(item)
    }

    // MARK: Chapters read here

    /// The trackers that a chapter takes further, with the number each would get.
    private func behind(_ id: String, _ chapter: Double) -> [(service: Service, number: Double)] {
        (listings[id]?.tracks ?? []).compactMap { track in
            guard let service = Service(rawValue: track.id), trackers.knows(service) else { return nil }
            let number = service.wholeChapters ? chapter.rounded(.down) : chapter
            return number > track.lastChapterRead ? (service, number) : nil
        }
    }

    /// Notes a chapter down for the trackers and sends it. Says how many trackers it is for.
    @discardableResult
    func advanceTracks(_ id: String, chapter: Double) -> Int {
        let behind = behind(id, chapter)
        guard !behind.isEmpty else { return 0 }
        if queue(behind, for: id) { Task { await sendPendingTracks() } }
        return behind.count
    }

    @discardableResult
    private func queue(_ chapters: [(service: Service, number: Double)], for id: String) -> Bool {
        guard var item = listings[id] else { return false }
        for (service, number) in chapters { item.pendingTracks = (item.pendingTracks ?? [:]).merging([service.id: number], uniquingKeysWith: max) }
        return save(item)
    }

    /// After chapters were marked as read by hand: what to say, or to ask, about the trackers.
    func tracksAfterMarking(_ item: Listing, _ chapters: [Chapter]) -> (chapter: Double, ask: Bool)? {
        guard let last = chapters.map(\.chapterNumber).max(), !behind(item.id, last).isEmpty else { return nil }
        switch trackers.marked() {
        case .never: return nil
        case .ask: return (last, true)
        case .always:
            advanceTracks(item.id, chapter: last)
            return (last, false)
        }
    }

    var queued: Int { listings.values.reduce(0) { $0 + ($1.pendingTracks?.count ?? 0) } }

    func sendPendingTracks() async {
        guard !sendingTracks, queued > 0 else { return }
        sendingTracks = true
        trackError = nil
        defer { sendingTracks = false }
        var failed: Set<String> = []
        var next: (Listing, Service, Double)? {
            for item in listings.values {
                for (id, number) in item.pendingTracks ?? [:] where !failed.contains("\(item.id)-\(id)") {
                    if let service = Service(rawValue: id), trackers.ready(service) { return (item, service, number) }
                }
            }
            return nil
        }
        while !Task.isCancelled, let (item, service, number) = next {
            do { try await tracking.run { try await self.send(number, of: item.id, to: service) } }
            catch {
                trackError = "\(service.name) · \(item.book.title) · \(error.localizedDescription)"
                // An entry that is gone will not come back.
                if case TransferError.server(404) = error { forgetPending(item.id, service, number) }
            }
            // It is sent again only when it went up meanwhile.
            if listings[item.id]?.pendingTracks?[service.id] == number { failed.insert("\(item.id)-\(service.id)") }
        }
    }

    /// Drops an update that waits, unless a newer one took its place.
    func forgetPending(_ id: String, _ service: Service, _ number: Double?) {
        guard var item = listings[id], let number, item.pendingTracks?[service.id] == number else { return }
        item.pendingTracks?[service.id] = nil
        save(item)
    }

    private func send(_ number: Double, of id: String, to service: Service) async throws {
        guard let track = track(id, on: service) else { return forgetPending(id, service, number) }
        var remote = try await current(track, service)
        // The title may have been unlinked, or its chapter set by hand, while the service answered.
        guard follows(id, track), listings[id]?.pendingTracks?[service.id] != nil else { return }
        if remote.lastChapterRead < number {
            remote.read(number, on: service)
            remote = try await trackers.api(service).save(remote)
        }
        if follows(id, track), let item = listings[id] { setTrack(remote, for: service, on: item) }
    }

    /// The entry as the service has it. One that has left the list goes back on it.
    private func current(_ track: Track, _ service: Service) async throws -> Track {
        let api = trackers.api(service)
        let found = try await api.find(track)
        return found.listed ? found.track : try await api.save(found.track, adding: true)
    }

    // MARK: The title page's sheet

    /// Brings the title's entries up to date, and says what went wrong where.
    func refreshTracks(_ id: String) async -> [Service: String] {
        var problems: [Service: String] = [:]
        for track in listings[id]?.tracks ?? [] {
            guard let service = Service(rawValue: track.id), trackers.ready(service) else { continue }
            do {
                try await tracking.run {
                    guard let track = self.track(id, on: service) else { return }
                    let remote = try await self.current(track, service)
                    if self.follows(id, track), let item = self.listings[id] { self.setTrack(remote, for: service, on: item) }
                }
            } catch { problems[service] = error.localizedDescription }
        }
        return problems
    }

    /// Changes the entry on the service, then here. `shown` is the entry the change was made for.
    func editTrack(_ id: String, _ shown: Track, on service: Service, _ change: @escaping (inout Track) -> Void) async throws {
        try await tracking.run {
            guard self.follows(id, shown) else { throw TransferError.message("The title follows another entry now. Try again.") }
            let waiting = self.listings[id]?.pendingTracks?[service.id]
            // The other fields go along, so they have to be the service's own.
            let old = try await self.current(shown, service)
            var new = old, seen = shown
            change(&new)
            change(&seen)
            let saved = try await self.trackers.api(service).save(new)
            guard self.follows(id, shown), let item = self.listings[id] else { return }
            // A chapter chosen by hand counts, also when it is an earlier one.
            if new.lastChapterRead != old.lastChapterRead || seen.lastChapterRead != shown.lastChapterRead { self.forgetPending(id, service, waiting) }
            self.setTrack(saved, for: service, on: item)
        }
    }

    /// Follows `match` from now on. What the service has goes first; what was read here goes there
    /// when it is further.
    func link(_ match: Track, private hidden: Bool, on service: Service, to original: Listing) async throws {
        try await tracking.run {
            let api = self.trackers.api(service)
            let item = self.listings[original.id] ?? original
            let read = Set(item.chapters.filter { self.position(item.book, $0)?.finished == true }.map(\.url))
            var (track, listed) = try await api.find(match)
            track.private = hidden
            if !listed {
                track.status = read.isEmpty ? service.planned : Service.reading
                track.score = 0
            } else if track.status != Service.completed, track.status != service.rereading, !read.isEmpty {
                track.status = Service.reading
            }
            track = try await api.save(track, adding: !listed)
            self.setTrack(track, for: service, on: item)
            guard !read.isEmpty else { return }

            var seeded = track
            let chapters = item.chapters.sorted { $0.chapterNumber < $1.chapterNumber }
            let last = chapters.prefix(while: { read.contains($0.url) }).last?.chapterNumber ?? 0
            let reached = service.wholeChapters ? last.rounded(.down) : last
            if reached > track.lastChapterRead {
                seeded.lastChapterRead = reached
                seeded.choose(chapter: reached, on: service)
                // It waits until the service has it, in case it can't be reached now.
                self.queue([(service, reached)], for: item.id)
            }
            if track.startDate == 0, service.hasDates, let first = item.chapters.compactMap({ self.position(item.book, $0)?.visited }).min() {
                seeded.startDate = TrackDay.of(first)
            }
            guard seeded != track else { return }
            let saved = try await api.save(seeded)
            self.forgetPending(item.id, service, reached)
            if self.follows(item.id, track), let item = self.listings[item.id] { self.setTrack(saved, for: service, on: item) }
        }
    }

    /// `everywhere` takes the entry off the service's list too.
    func unlink(_ track: Track, on service: Service, from id: String, everywhere: Bool) async throws {
        try await tracking.run {
            // Without the service it stays, to be tried again.
            if everywhere { try await self.trackers.api(service).delete(track) }
            if self.follows(id, track), let item = self.listings[id] { self.setTrack(nil, for: service, on: item) }
        }
    }
}
