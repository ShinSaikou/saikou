import Foundation
import SaikouRuntime

extension Proto {
    fileprivate func memo(_ key: Int) -> [String: JSONValue] {
        guard let data = fields[key]?.last else { return [:] }
        return (try? JSONDecoder().decode([String: JSONValue].self, from: data)) ?? [:]
    }

    fileprivate func track() -> Track? {
        let media = int(100) == 0 ? int(3) : int(100)
        guard media > 0, int(1) > 0 else { return nil }
        return Track(trackerId: Int(int(1)), remoteId: media, libraryId: int(2) == 0 ? nil : int(2),
                     title: string(5) ?? "", lastChapterRead: max(0, decimal(6)), totalChapters: Int(int(7)),
                     status: Int(int(9)), score: decimal(8), remoteUrl: string(4) ?? "",
                     startDate: int(10), finishDate: int(11), private: int(12) == 1)
    }

    /// The details as the source has them, under the names Android stores them by, and the ones that
    /// were changed by hand.
    fileprivate func edits() -> (originals: [String: JSONValue], edits: [String: JSONValue]) {
        func text(_ key: Int) -> JSONValue { string(key).map(JSONValue.string) ?? .null }
        let originals: [String: JSONValue] = [
            "title": text(3), "artist": text(4), "author": text(5), "description": text(6),
            "genre": .array(strings(7).map(JSONValue.string)), "status": .int(int(8)),
        ]
        var edits: [String: JSONValue] = [:]
        for (key, name) in [(800, "title"), (801, "artist"), (802, "author"), (804, "description")] {
            if let edit = string(key) { edits[name + "Override"] = .string(edit) }
        }
        if fields[805] != nil { edits["genreOverride"] = .array(strings(805).map(JSONValue.string)) }
        // Other apps have no way to say Unknown, which is 0.
        if let status = numbers[5002]?.last ?? numbers[602]?.last.flatMap({ $0 == 0 ? nil : $0 }) { edits["statusOverride"] = .int(status) }
        return (originals, edits)
    }
}

/// What a backup holds, and the library with it.
struct RestorePreview: Sendable {
    struct Cover: Sendable {
        let book: Book
        let image: Data
    }

    var image: LibraryImage
    /// The titles read, and how many of them the library had already.
    var titles = 0
    var merged = 0
    var chapters = 0
    /// Titles that couldn't be read.
    var skipped = 0
    var missing: [String: String] = [:]
    var catalogs: [String] = []
    var invalidCatalogs = 0
    var trackers: Set<Int> = []
    var covers: [Cover] = []
    /// Titles that are one of several sources on Android.
    var groups = 0
    /// Under the app's names, not the file's.
    var settings: SettingValues = [:]
    var sourceSettings: [String: SettingValues] = [:]
    /// The categories' keys by the number the settings know them by.
    var numbers: [Int64: String] = [:]

    private mutating func readCatalogs(_ root: Proto, legacy: SettingValue?) {
        var seen = Set<String>()
        func add(_ raw: String?, legacy: Bool = false) {
            guard let raw, let url = CatalogAddress.index(raw, legacy: legacy) else {
                invalidCatalogs += 1
                return
            }
            if seen.insert(CatalogAddress.key(url)).inserted { catalogs.append(url) }
        }
        for frame in root.fields[106] ?? [] { add(try? Proto(frame).string(1)) }
        // Older backups store base URLs in a setting.
        if case .set(let bases) = legacy { for base in bases.sorted() { add(base, legacy: true) } }
    }

    static func read(_ url: URL, into original: LibraryImage, sources: [Source], options: RestoreOptions = RestoreOptions()) async throws -> Self {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let raw = try Data(contentsOf: url, options: .mappedIfSafe)
        guard raw.count <= 256 << 20 else { throw TransferError.tooLarge }
        let data = raw.starts(with: [31, 139]) ? try Gzip.transform(raw) : raw
        if data.first == UInt8(ascii: "{") {
            throw TransferError.message("This is a JSON backup from an old release. Restore it in that release first, then export it again.")
        }
        guard let root = try? Proto(data), [1, 2, 101, 104, 105, 106].contains(where: { root.fields[$0] != nil }) else {
            throw TransferError.message("This file could not be read as a backup.")
        }
        var preview = RestorePreview(image: original)
        let settings = SettingValues(root.fields[104] ?? [])
        if options.settings { preview.settings = AndroidSettings.app(settings) }
        if options.repositories { preview.readCatalogs(root, legacy: settings["extension_repos"]) }
        if options.sourceSettings {
            for frame in root.fields[105] ?? [] {
                // Nothing but a source's own settings may be written by this name.
                guard let row = try? Proto(frame), let name = row.string(1), name.hasPrefix("source_"),
                      let id = Int64(name.dropFirst("source_".count)) else { continue }
                preview.sourceSettings[String(id)] = SettingValues(row.fields[2] ?? [])
            }
        }
        let live = Dictionary(sources.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var names: [Int64: String] = [:]
        for frame in root.fields[101] ?? [] {
            let record = try Proto(frame)
            names[record.int(2)] = record.string(1)
        }
        for (id, name) in names { preview.miss(id, name, live) }
        let rows = try (root.fields[2] ?? []).map(Proto.init)
        let categories = options.categories ? preview.readCategories(rows) : [:]
        for row in rows {
            guard let number = row.numbers[3]?.last, let name = row.string(1) else { continue }
            let key = preview.image.categoryKey(name)
            if preview.image.categories[key]?.active == true { preview.numbers[number] = key }
        }
        if options.entries { try preview.readTitles(root, categories: categories, names: names, live: live) }
        return preview
    }

    /// Adds the categories that aren't there yet. Returns the names by the number the titles use.
    private mutating func readCategories(_ rows: [Proto]) -> [Int64: String] {
        var categories: [Int64: String] = [:]
        for row in rows { categories[row.int(2)] = row.string(1) }
        for row in rows {
            guard let name = row.string(1), !name.isEmpty else { continue }
            let key = image.categoryKey(name)
            let parent = row.numbers[5000]?.last.flatMap { categories[$0] }.map(image.categoryKey)
            if image.categories[key] == nil {
                image.categories[key] = SyncCategory(key: key, name: name, order: row.int(2), flags: row.int(100), parent: parent)
            }
        }
        return categories
    }

    /// The app and its test extension have a source each that no extension brings.
    private mutating func miss(_ id: Int64, _ name: String, _ live: [String: Source]) {
        if id != 0, id != 6969, live[String(id)] == nil { missing[String(id)] = name }
    }

    private mutating func readTitles(_ root: Proto, categories: [Int64: String], names: [Int64: String], live: [String: Source]) throws {
        for frame in root.fields[1] ?? [] {
            try Task.checkCancellation()
            do {
                let record = try Proto(frame)
                guard let id = record.numbers[1]?.last, let url = record.string(2), !url.isEmpty else { throw TransferError.invalid }
                let source = live[String(id)] ?? .restored(id: id, name: names[id] ?? "Source \(id)")
                let manga = Manga(url: url, title: record.string(3) ?? url, artist: record.string(4), author: record.string(5),
                                  description: record.string(6), genre: record.strings(7).joined(separator: ", "),
                                  status: Int(record.int(8)), thumbnailUrl: record.string(9),
                                  updateStrategy: record.int(105) == 1 ? "ONLY_FETCH_ONCE" : "ALWAYS_UPDATE",
                                  initialized: record.int(111) == 1, memo: record.memo(112))
                try add(record, book: Book(source: source, manga: manga), categories: categories)
                miss(id, source.name, live)
            } catch { skipped += 1 }
        }
        groups = root.fields[5000]?.count ?? 0
        for frame in root.fields[5001] ?? [] {
            guard let row = try? Proto(frame), let id = row.numbers[1]?.last, let url = row.string(2), let image = row.fields[3]?.last,
                  let item = self.image.listings[fileKey("\(id)\n\(url)")] else { continue }
            covers.append(Cover(book: item.book, image: Data(image)))
        }
    }

    private mutating func add(_ record: Proto, book: Book, categories: [Int64: String]) throws {
        let old = image.listings[book.id]
        var item = old ?? Listing(book: book, chapters: [])
        if record.int(100, 1) != 0, item.added == nil {
            item.added = Date(millis: max(0, record.int(13)))
            // A title that was removed here comes back now, and the next sync must not remove it again.
            item.favoriteModifiedAt = old == nil ? record.int(107, record.int(13)) : Date.now.millis
        }
        let names = try record.ids(17).compactMap { categories[$0] }
        item.categories = Set((item.categories ?? []) + names).sorted()
        let tracks = try (record.fields[18] ?? []).compactMap { try Proto($0).track() }
        if !tracks.isEmpty { item.mergeTracks(tracks, clock: nil) }
        trackers.formUnion(tracks.map(\.trackerId))
        let excluded = record.strings(108)
        if !excluded.isEmpty { item.excludedScanlators = (item.excludedScanlators ?? []).union(excluded) }
        var history: [String: (Date, Int64)] = [:]
        for frame in record.fields[104] ?? [] {
            let row = try Proto(frame)
            if let key = row.string(1), row.int(2) > 0 {
                history[key] = (Date(millis: row.int(2)), row.int(3))
            }
        }
        var metadata = item.android ?? AndroidMetadata()
        metadata.fill(from: record)
        if !names.isEmpty && metadata.categoryClock == nil {
            metadata.categoryKeys = Set((metadata.categoryKeys ?? []) + names.map(image.categoryKey)).sorted()
        }
        var seen = Set(item.chapters.map(\.url))
        var incoming: [(Int64, Chapter)] = []
        var positions: [String: ReadingPosition] = [:]
        for frame in record.fields[16] ?? [] {
            let row = try Proto(frame)
            guard let url = row.string(1), !url.isEmpty else { throw TransferError.invalid }
            if seen.insert(url).inserted {
                let chapter = Chapter(url: url, name: row.string(2) ?? url, dateUpload: row.int(8),
                                      chapterNumber: row.decimal(9), scanlator: row.string(3), memo: row.memo(13))
                incoming.append((row.int(10), chapter))
                let volume = row.numbers[5000]?.last.map { Double(bitPattern: UInt64(bitPattern: $0)) }
                metadata.chapters[url] = ChapterMetadata(version: row.int(12), dateFetch: row.int(7),
                    volume: volume?.isFinite == true ? volume : nil, bookmark: row.int(5) == 1)
            } else if row.int(5) == 1, metadata.chapters[url]?.bookmark != true {
                metadata.chapters[url, default: ChapterMetadata()].bookmark = true
            }
            for bytes in row.fields[5001] ?? [] {
                let note = try Proto(bytes)
                guard let index = Int(exactly: note.int(1)), index >= 0, let text = note.string(2), !text.isEmpty else { continue }
                var info = metadata.chapters[url] ?? ChapterMetadata()
                var notes = info.notes ?? [:]
                if notes[index] == nil { notes[index] = PageNote(text: text, date: note.int(3)) }
                info.notes = notes
                metadata.chapters[url] = info
            }
            if row.int(4) == 1 || row.int(6) > 0 || history[url] != nil {
                positions[url] = ReadingPosition(page: Int(max(0, row.int(6))), count: 0, finished: row.int(4) == 1,
                                                 visited: history[url]?.0, timeRead: history[url]?.1)
            }
        }
        // A backup without its chapters still knows when the ones that are here were read.
        for (url, visit) in history where positions[url] == nil && seen.contains(url) {
            positions[url] = ReadingPosition(page: 0, count: 0, finished: false, visited: visit.0, timeRead: visit.1)
        }
        item.android = metadata
        if case .online(let source, var manga) = item.book.origin {
            manga.apply(metadata)
            item.book.origin = .online(source, manga)
        }
        item.chapters += incoming.sorted { $0.0 < $1.0 }.map(\.1)
        item.recoverUpdates()
        // The file doesn't have the estimate. An interval that was chosen here stays.
        item.rhythm = item.predicted(now: .now)
        image.listings[book.id] = item
        for (url, position) in positions { image.mergePosition(position, id: book.id, url: url) }
        titles += 1
        if old != nil { merged += 1 }
        chapters += record.fields[16]?.count ?? 0
    }
}

extension AndroidMetadata {
    /// Takes what this title has no value for yet.
    fileprivate mutating func fill(from record: Proto) {
        if fields["notes"] == nil, let notes = record.string(110) { fields["notes"] = .string(notes) }
        if fields["viewer"] == nil, record.numbers[103] != nil || record.numbers[14] != nil {
            fields["viewer"] = .int(record.int(103, record.int(14)))
        }
        if fields["chapterFlags"] == nil, record.numbers[101] != nil { fields["chapterFlags"] = .int(record.int(101)) }
        if fields["manualPosition"] == nil, let position = record.numbers[5000]?.last { fields["manualPosition"] = .int(position) }
        let (originals, edits) = record.edits()
        for (name, edit) in edits where fields[name] == nil || fields[name] == .null {
            fields[name] = edit
            let original = String(name.dropLast("Override".count))
            if fields[original] == nil { fields[original] = originals[original] }
        }
    }
}
