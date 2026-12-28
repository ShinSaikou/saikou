import Foundation
import SaikouRuntime

/// How far a title was read here and on a tracker, and what can be done when the two disagree. The
/// rules are those of the Android app's comparison.
struct Comparison: Identifiable {
    enum Answer { case listed(Track), unlisted(total: Int), gone, failed(String) }
    /// In the order the screen lists them.
    enum Section: Int, CaseIterable { case remoteAhead, appAhead, unlisted, unclear }
    enum Choice: Hashable { case nothing, markRead, update, setBack, keep, addBack, unlink }
    enum Warning { case numbering, reread, notOpened }
    /// What Apply did with a title.
    enum Outcome: Equatable { case done(marked: Int = 0), kept(Int), changed, failed(String) }

    let item: Listing
    let service: Service
    let track: Track
    let answer: Answer
    /// The highest chapter read here, and the highest there is. -1 when there is none.
    let furthest: Double
    let last: Double
    /// What an update would send: no more than the service has chapters.
    let target: Int
    /// The number of a chapter still waiting to be sent.
    private(set) var waiting: Double?
    /// Nil when both agree.
    private(set) var section: Section?
    private(set) var marks: [Chapter] = []
    private(set) var warnings: [Warning] = []
    private(set) var choices: [Choice] = []

    var id: String { item.id }
    var read: Int { max(0, Int(furthest)) }
    var listed: Track? { if case .listed(let track) = answer { track } else { nil } }
    var remote: Int { Int(listed?.lastChapterRead ?? 0) }
    var total: Int {
        switch answer {
        case .listed(let track): track.totalChapters
        case .unlisted(let total): total
        default: 0
        }
    }

    init(_ item: Listing, _ service: Service, _ track: Track, _ answer: Answer, waiting: Double? = nil,
         position: (Chapter) -> ReadingPosition?) {
        (self.item, self.service, self.track, self.answer) = (item, service, track, answer)
        let numbered = item.chapters.filter { $0.chapterNumber >= 0 }
        let finished = numbered.filter { position($0)?.finished == true }
        furthest = finished.map(\.chapterNumber).max() ?? -1
        last = numbered.map(\.chapterNumber).max() ?? -1
        let reached = max(0, Int(furthest))
        var count = 0
        if case .listed(let remote) = answer { count = remote.totalChapters }
        target = count > 0 ? min(count, reached) : reached

        switch answer {
        case .failed: section = .unclear
        case .gone: (section, choices) = (.unlisted, [.nothing, .unlink])
        case .unlisted: (section, choices, self.waiting) = (.unlisted, [.nothing, .addBack, .unlink], waiting)
        case .listed(let entry):
            if last < 0 { if remote > 0 { section = .unclear }; return }
            if (target...max(target, reached)).contains(remote) { return }
            if count > 0 && Int(last) != count { warnings.append(.numbering) }
            if target > remote {
                section = .appAhead
                if let waiting, waiting > Double(remote) { self.waiting = waiting }
                if entry.status == service.rereading { warnings.append(.reread) }
                // Marked by hand, on a guess perhaps.
                if !finished.contains(where: { $0.chapterNumber == furthest && position($0)?.visited != nil }) { warnings.append(.notOpened) }
                choices = [.nothing, .update] + (self.waiting == nil ? [] : [.keep])
            } else {
                section = .remoteAhead
                marks = numbered.filter { $0.chapterNumber > furthest && $0.chapterNumber <= Double(remote) && position($0)?.finished != true }
                choices = [.nothing] + (marks.isEmpty ? [] : [.markRead]) + [.setBack]
            }
        }
    }

    /// Whether an update also completes the entry.
    var completes: Bool { section == .appAhead && total > 0 && target == total }

    fileprivate func shows(_ track: Track) -> Bool { listed.map { Int(track.lastChapterRead) == Int($0.lastChapterRead) && track.status == $0.status } == true }
}

extension Library {
    private func comparison(_ item: Listing, _ service: Service, _ track: Track, _ answer: Comparison.Answer) -> Comparison {
        Comparison(item, service, track, answer, waiting: item.pendingTracks?[service.id]) { position(item.book, $0) }
    }

    /// What the service is ahead by, as its entry was last seen here.
    func comparison(_ id: String, _ service: Service) -> Comparison? {
        guard let item = listings[id], item.added != nil, let track = track(id, on: service) else { return nil }
        return comparison(item, service, track, .listed(track))
    }

    func tracked(on service: Service) -> [Listing] { favorites.filter { $0.tracks?.contains { $0.id == service.id } == true } }

    /// Reads the service's entry for every title in the library that has one. `checking` hears how
    /// many were read and how many there are.
    func compare(_ service: Service, checking: (Int, Int) -> Void) async throws -> [Comparison] {
        let items = tracked(on: service)
        let api = trackers.api(service)
        let list = try await api.listed(items.compactMap { track($0.id, on: service) })
        var answers: [String: (remote: Int64, answer: Comparison.Answer)] = [:]
        for (index, item) in items.enumerated() {
            guard let track = track(item.id, on: service) else { continue }
            if let entry = list[track.remoteId] { answers[item.id] = (track.remoteId, .listed(entry)); continue }
            checking(index, items.count)
            answers[item.id] = (track.remoteId, try await answer(api, track))
            // The services count requests by the minute.
            if index + 1 < items.count, api.transport == nil { try await Task.sleep(for: .seconds(1)) }
        }
        return items.compactMap { old in
            guard let item = listings[old.id], let track = track(old.id, on: service), let found = answers[old.id],
                  // It may follow another entry since.
                  found.remote == track.remoteId else { return nil }
            return comparison(item, service, track, found.answer)
        }.sorted { ($0.section?.rawValue ?? 9, $0.item.book.title.lowercased()) < ($1.section?.rawValue ?? 9, $1.item.book.title.lowercased()) }
    }

    private func answer(_ api: TrackerAPI, _ track: Track, again: Bool = true) async throws -> Comparison.Answer {
        do {
            let found = try await api.find(track)
            return found.listed ? .listed(found.track) : .unlisted(total: found.track.totalChapters)
        } catch TransferError.server(let status) where status == 429 && again {
            try await Task.sleep(for: .seconds(61))
            return try await answer(api, track, again: false)
        } catch TransferError.server(404) { return .gone }
        catch TransferError.server(let status) where status != 403 && status != 429 { return .failed(TransferError.server(status).localizedDescription) }
        catch TransferError.invalid { return .failed(TransferError.invalid.localizedDescription) }
    }

    /// Does what was chosen, unless the title or its entry changed since they were compared.
    func apply(_ choice: Comparison.Choice, to row: Comparison) async throws -> Comparison.Outcome {
        let service = row.service, id = row.id
        return try await tracking.run {
            @MainActor func same() -> Listing? {
                guard let item = self.listings[id], item.added != nil,
                      self.track(id, on: service)?.remoteId == row.track.remoteId,
                      self.comparison(item, service, row.track, .gone).furthest == row.furthest else { return nil }
                return item
            }
            guard same() != nil else { return .changed }
            // What is read meanwhile waits its turn.
            let waiting = self.listings[id]?.pendingTracks?[service.id]
            if choice == .nothing { return .done() }
            if choice == .keep {
                guard waiting == row.waiting else { return .changed }
                self.forgetPending(id, service, waiting)
                return .done()
            }
            let api = self.trackers.api(service)
            var found: (track: Track, listed: Bool)?
            do { found = try await api.find(self.track(id, on: service) ?? row.track) } catch TransferError.server(404) {}
            guard let item = same() else { return .changed }

            @MainActor func send(_ track: Track, _ number: Int, adding: Bool = false) async throws -> Comparison.Outcome {
                var track = track
                track.choose(chapter: Double(number), on: service)
                let saved = try await api.save(track, adding: adding)
                self.forgetPending(id, service, waiting)
                if let item = same() { self.setTrack(saved, for: service, on: item) }
                return Int(saved.lastChapterRead) == number ? .done() : .kept(Int(saved.lastChapterRead))
            }

            switch choice {
            case .nothing, .keep: return .done()
            case .markRead:
                // A refresh may have renamed them, or taken some away.
                let chapters = item.chapters.filter { chapter in row.marks.contains { $0.url == chapter.url && $0.chapterNumber == chapter.chapterNumber } }
                guard let found, found.listed, row.shows(found.track), chapters.count == row.marks.count else { return .changed }
                self.setTrack(found.track, for: service, on: item)
                let marked = self.mark(item, chapters, read: true)
                return marked.isEmpty ? .changed : .done(marked: marked.count)
            case .update, .setBack:
                let number = choice == .update ? row.target : row.read
                guard let found, found.listed, Int(found.track.lastChapterRead) == number || row.shows(found.track) else { return .changed }
                if Int(found.track.lastChapterRead) != number { return try await send(found.track, number) }
                self.setTrack(found.track, for: service, on: item)
                self.forgetPending(id, service, waiting)
                return .done()
            case .addBack:
                guard let found, !found.listed else { return .changed }
                return try await send(found.track, row.read, adding: true)
            case .unlink:
                guard found?.listed != true else { return .changed }
                self.setTrack(nil, for: service, on: item)
                return .done()
            }
        }
    }
}

// MARK: Words

extension Comparison {
    private var name: String { service.name }
    static func number(_ chapter: Double) -> String { TrackerAPI.number(chapter) }

    var here: String { furthest < 0 ? "In the app: no chapters read" : "In the app: chapter \(Self.number(furthest))" }
    var there: String? { listed.map { _ in "On \(name): chapter \(remote)" + (total > 0 ? " of \(total)" : "") } }

    func label(_ choice: Choice) -> String {
        switch choice {
        case .nothing: "Don’t change"
        case .markRead: "Mark as read in the app"
        case .setBack: "Set \(name) back to chapter \(read)"
        case .update: "Update \(name) to chapter \(target)"
        case .keep: "Keep \(name) at chapter \(remote)"
        case .addBack: "Add it back"
        case .unlink: "Remove tracking"
        }
    }

    func sentence(_ choice: Choice) -> String {
        switch choice {
        case .nothing:
            if case .gone = answer { return "Leave it as it is." }
            if section == .unlisted {
                return waiting != nil ? "Leave it for now. An update waiting to be sent will add it back to your \(name) list."
                    : "Leave it for now. The next time a device sends your progress for it, or you open its tracking, the app adds it back to your \(name) list."
            }
            guard let waiting else { return "Leave both as they are." }
            return "Leave both as they are. The update to chapter \(Self.number(waiting)) waiting to be sent will still go to \(name)."
        case .markRead:
            let numbers = marks.map(\.chapterNumber)
            let count = marks.count == 1 ? "1 chapter" : "\(marks.count) chapters" + (Set(numbers).count < marks.count ? ", counting each group’s copy" : "")
            let first = Self.number(numbers.min() ?? 0), end = Self.number(numbers.max() ?? 0)
            return "Mark chapter\(first == end ? " \(first)" : "s \(first) to \(end)") as read in the app (\(count)). \(name) stays at \(remote)."
                + (Int(last) < remote ? " Chapters after \(Self.number(last)), up to \(remote), are not in the app yet." : "")
        case .setBack:
            return "Update \(name) to chapter \(read). The app’s chapters stay as they are."
                + (listed?.status == Service.completed ? " Its status on \(name) stays Completed." : "")
        case .update:
            let end = completes ? listed?.status == service.rereading ? " This ends the reread on \(name): it will show Completed, finished today."
                : " It will also show Completed, finished today." : remote == 0 && listed?.status != service.rereading ? " It will also show Reading." : ""
            return "Update \(name) to chapter \(target)" + (target < read ? ", its last chapter." : ".") + end
        case .keep: return "Cancel the update to chapter \(Self.number(waiting ?? 0)) waiting to be sent. \(name) stays at \(remote) and the app’s chapters stay as they are."
        case .addBack: return "Add this entry back to your \(name) list at chapter \(read), with its old status, score and dates."
        case .unlink: return "Remove \(name) tracking from this entry in the app. Your \(name) list is not changed."
        }
    }

    var notes: [String] {
        var notes: [String] = []
        if case .gone = answer { notes.append("\(name) no longer has this entry.") }
        if case .failed(let reason) = answer { notes.append("Couldn’t check this entry on \(name): \(reason)") }
        else if section == .unclear {
            notes.append(item.chapters.isEmpty ? "This entry has no chapters yet."
                         : "This entry’s chapters have no numbers the app can read. You can set \(name) by hand from the entry’s tracking button.")
        }
        if section == .remoteAhead, marks.isEmpty { notes.append("The app has no unread chapter numbered from \(read + 1) to \(remote), so none can be marked as read.") }
        if let waiting, section == .appAhead { notes.append("An update to chapter \(Self.number(waiting)) is waiting to be sent to \(name).") }
        return notes + warnings.map { warning in
            switch warning {
            case .numbering: "Numbers may not match: \(name) counts \(total) chapter\(total == 1 ? "" : "s"), this entry’s go up to \(Self.number(last))."
            case .reread: "\(name) shows a reread at chapter \(remote)."
            case .notOpened: "The app has no reading history for chapter \(Self.number(furthest)). It may have been marked as read without being read."
            }
        }
    }
}
