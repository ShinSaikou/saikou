import Foundation
import SaikouRuntime

/// What a migration takes along. The values are Android's.
struct MigrationFlags: OptionSet, Hashable {
    let rawValue: Int
    static let chapters = Self(rawValue: 1), categories = Self(rawValue: 2), cover = Self(rawValue: 8)
    static let removeDownloads = Self(rawValue: 16), notes = Self(rawValue: 32), downloads = Self(rawValue: 64)
    static let all: Self = [.chapters, .categories, .cover, .removeDownloads, .notes, .downloads]
}

/// How to look for the titles' replacements.
struct MigrationRules: StoredRules {
    static let key = "migration.rules"

    /// The sources to search, the first one first. Empty until they were chosen.
    var sources: [String] = []
    var flags = MigrationFlags.all.rawValue
    var hideUnmatched = false
    var hideWithoutUpdates = false
    var deep = false
    /// Takes the match that is furthest ahead, where otherwise the first source with one wins.
    var byChapters = false

    subscript(_ flag: MigrationFlags) -> Bool {
        get { MigrationFlags(rawValue: flags).contains(flag) }
        set { flags = newValue ? flags | flag.rawValue : flags & ~flag.rawValue }
    }
}

extension Listing {
    var latestChapter: Double? { chapters.map(\.chapterNumber).filter { $0 >= 0 }.max() }

    var notes: String {
        if case .string(let text) = android?.fields["notes"] { return text }
        return ""
    }
}

extension LibraryImage {
    /// Puts `target` in the library with what `id` has. With `replace` it takes its place, and
    /// otherwise both stay.
    mutating func migrate(from id: String, to target: Listing, replace: Bool, flags: MigrationFlags, clock: Int64) throws {
        guard var old = listings[id], id != target.id, !old.book.isLocal, !target.book.isLocal, !replace || old.added != nil else {
            throw TransferError.invalid
        }
        var new = listings[target.id] ?? target
        if new.chapters.isEmpty { (new.book, new.chapters, new.checked) = (target.book, target.chapters, target.checked) }
        guard !new.chapters.isEmpty else { throw TransferError.empty }
        if new.added == nil { new.updates = [:] }
        if flags.contains(.chapters) { carryChapters(from: old, to: &new, replace: replace, clock: clock) }
        carryTracks(from: old, to: &new, clock: clock)
        carryDetails(from: old, to: &new, notes: flags.contains(.notes), clock: clock)

        new.added = replace ? old.added : Date(millis: clock)
        new.favoriteModifiedAt = clock
        new.android?.restored = clock
        listings[new.id] = new
        if flags.contains(.categories) { setCategories(Set(old.categories ?? []), for: new.id, clock: clock) }
        if replace {
            old.added = nil
            old.favoriteModifiedAt = clock
            old.updates = [:]
            listings[id] = old
        }
    }

    /// Everything up to the furthest chapter read is read, and a chapter with a number the old title
    /// has takes that one's bookmark. When it was read goes to the first copy of its number.
    private mutating func carryChapters(from old: Listing, to new: inout Listing, replace: Bool, clock: Int64) {
        var before = progress[old.id] ?? [:], positions = progress[new.id] ?? [:]
        let numbered = old.chapters.filter { $0.chapterNumber >= 0 }, targets = new.chapters.filter { $0.chapterNumber >= 0 }
        let matches = Dictionary(numbered.map { ($0.chapterNumber, $0.url) }) { first, _ in first }
        let furthest = numbered.filter { before[$0.url]?.finished == true }.map(\.chapterNumber).max()
        var meta = new.android ?? AndroidMetadata()
        for chapter in targets {
            if let furthest, chapter.chapterNumber <= furthest, positions[chapter.url]?.finished != true {
                positions[chapter.url, default: ReadingPosition(page: 0, count: 0, finished: true)].finished = true
                positions[chapter.url]?.readModifiedAt = clock
            }
            guard let url = matches[chapter.chapterNumber] else { continue }
            if replace, let date = old.updates[url] { new.updates[chapter.url] = date }
            let known = old.android?.chapters[url]
            var info = meta.chapters[chapter.url] ?? ChapterMetadata()
            if info.bookmark != (known?.bookmark ?? false) {
                info.bookmark.toggle()
                info.bookmarkClock = clock
                meta.chapters[chapter.url] = info
            }
            if let fetched = known?.dateFetch, fetched > 0, fetched != info.dateFetch {
                info.dateFetch = fetched
                meta.chapters[chapter.url] = info
            }
        }
        new.android = meta

        let places = Dictionary(targets.map { ($0.chapterNumber, $0.url) }) { first, _ in first }
        for chapter in numbered {
            guard let from = before[chapter.url], let date = from.visited, let url = places[chapter.chapterNumber] else { continue }
            var place = positions[url] ?? ReadingPosition(page: 0, count: 0, finished: false)
            place.visited = max(place.visited ?? .distantPast, date)
            // The time would count twice if both kept it.
            if replace {
                if let time = from.timeRead { place.timeRead = (place.timeRead ?? 0) + time }
                before[chapter.url]?.visited = nil
                before[chapter.url]?.timeRead = nil
            }
            positions[url] = place
        }
        if !positions.isEmpty { progress[new.id] = positions }
        if replace, !before.isEmpty { progress[old.id] = before }
    }

    private func carryTracks(from old: Listing, to new: inout Listing, clock: Int64) {
        guard let tracks = old.tracks, !tracks.isEmpty else { return }
        var result = new.tracks ?? []
        for track in tracks {
            if let index = result.firstIndex(where: { $0.id == track.id }) {
                // What waits for another entry of the tracker is not this one's.
                if result[index].remoteId != track.remoteId { new.pendingTracks?[track.id] = nil }
                if result[index].remoteId != track.remoteId || result[index].lastChapterRead < track.lastChapterRead { result[index] = track }
            } else { result.append(track) }
            // What wasn't sent yet is this one's progress too.
            if let waiting = old.pendingTracks?[track.id] { new.pendingTracks = (new.pendingTracks ?? [:]).merging([track.id: waiting], uniquingKeysWith: max) }
        }
        new.tracks = result
        new.trackersModifiedAt = clock
    }

    /// The details that were edited, the notes and how the chapters are shown and read.
    private func carryDetails(from old: Listing, to new: inout Listing, notes: Bool, clock: Int64) {
        var meta = new.android ?? AndroidMetadata()
        defer { new.android = meta }
        let fields = old.android?.fields ?? [:]
        for key in ["viewer", "chapterFlags"] where fields[key] != meta.fields[key] {
            meta.fields[key] = fields[key] ?? .int(0)
            meta.fields["displayModifiedAt"] = .int(clock)
        }
        if notes, old.notes != new.notes {
            meta.fields["notes"] = .string(old.notes)
            meta.fields["notesModifiedAt"] = .int(clock)
        }
        guard case .online(let source, var manga) = new.book.origin else { return }
        let edits = fields.filter { $0.key.hasSuffix("Override") && $0.value != .null }
        guard !edits.isEmpty else { return }
        // What the source says stays known, so that an edit can be taken back.
        if meta.fields["title"] == nil { meta.fields["title"] = .string(manga.title) }
        if meta.fields["description"] == nil { meta.fields["description"] = .string(manga.description ?? "") }
        meta.fields.merge(edits) { $1 }
        meta.fields["detailsModifiedAt"] = .int(clock)
        manga.apply(meta)
        new.book.origin = .online(source, manga)
    }
}

extension Manga {
    /// Shows the details that were edited in place of the source's.
    mutating func apply(_ metadata: AndroidMetadata?) {
        guard let fields = metadata?.fields else { return }
        if case .string(let text) = fields["titleOverride"] { title = text }
        if case .string(let text) = fields["descriptionOverride"] { description = text }
        if case .string(let name) = fields["authorOverride"] { author = name }
        if case .string(let name) = fields["artistOverride"] { artist = name }
        if case .int(let value) = fields["statusOverride"] { status = Int(value) }
        if case .array(let names) = fields["genreOverride"] {
            genre = names.compactMap { if case .string(let name) = $0 { name } else { nil } }.joined(separator: ", ")
        }
    }
}

extension Library {
    /// Moves a title to another source, or copies it there, and returns its downloaded chapters that
    /// could not come along. When it throws, neither was changed, apart from a newer chapter list.
    func migrate(_ old: Listing, to target: Listing, host: any ChapterProvider, replace: Bool, flags: MigrationFlags) async throws -> Set<String> {
        var target = target
        if let known = listings[target.id] {
            target = !target.chapters.isEmpty && (target.checked ?? .distantPast) > (known.checked ?? .distantPast) ? accept(target).item : known
        }
        // The list may be from a while ago, or the library's own.
        if (target.checked ?? .distantPast) < .now.addingTimeInterval(-600) {
            let fresh = try await target.refreshed(with: host)
            guard !fresh.chapters.isEmpty else { throw TransferError.empty }
            target = accept(fresh).item
        }
        guard let old = listings[old.id] else { throw TransferError.invalid }
        try change([old.id, target.id]) {
            try $0.migrate(from: old.id, to: target, replace: replace, flags: flags, clock: Date.now.millis)
        }
        if replace { failures[old.id] = nil }
        if flags.contains(.cover), await !copyCover(from: old.book, to: target.book) {
            error = "The custom cover of \(target.book.title) could not be copied."
        }
        guard let downloads else { return [] }
        let delete = flags.contains(.removeDownloads)
        if flags.contains(.downloads) { await downloads.transfer(from: old, to: listings[target.id] ?? target, move: replace || delete) }
        if delete {
            downloads.removeAll(of: old, library: self)
            return []
        }
        // The ones the source no longer lists too.
        return replace ? downloads.keys.filter { $0.hasPrefix(old.id) } : []
    }
}
