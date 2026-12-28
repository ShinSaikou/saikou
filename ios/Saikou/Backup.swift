import Foundation
import SaikouRuntime

// A bounded protobuf reader. Nested frames are slices of the original file. Unknown fields
// can be skipped without interpreting preferences or installing anything from a backup.
private struct Proto {
    var numbers: [Int: [Int64]] = [:]
    var fields: [Int: [Data]] = [:]

    init(_ data: Data) throws {
        var index = data.startIndex
        while index < data.endIndex {
            let tag = try Self.varint(data, &index)
            let key = Int(tag >> 3)
            guard (1...536870911).contains(key) else { throw TransferError.invalid }
            switch tag & 7 {
            case 0:
                numbers[key, default: []].append(Int64(bitPattern: try Self.varint(data, &index)))
            case 1, 5:
                let length = tag & 7 == 1 ? 8 : 4
                guard data.endIndex - index >= length else { throw TransferError.invalid }
                var value: UInt64 = 0
                for offset in 0..<length { value |= UInt64(data[index + offset]) << (8 * offset) }
                numbers[key, default: []].append(Int64(bitPattern: value))
                index += length
            case 2:
                let length = try Self.varint(data, &index)
                guard length <= UInt64(data.endIndex - index) else { throw TransferError.invalid }
                fields[key, default: []].append(data[index..<(index + Int(length))])
                index += Int(length)
            default: throw TransferError.invalid
            }
        }
    }

    private static func varint(_ data: Data, _ index: inout Int) throws -> UInt64 {
        var value: UInt64 = 0
        for shift in stride(from: 0, through: 63, by: 7) {
            guard index < data.endIndex else { throw TransferError.invalid }
            let byte = data[index]
            guard shift != 63 || byte <= 1 else { throw TransferError.invalid }
            index += 1
            value |= UInt64(byte & 127) << shift
            if byte < 128 { return value }
        }
        throw TransferError.invalid
    }

    func ids(_ key: Int) throws -> [Int64] {
        var values = numbers[key] ?? []
        for packed in fields[key] ?? [] {
            var i = packed.startIndex
            while i < packed.endIndex { values.append(Int64(bitPattern: try Self.varint(packed, &i))) }
        }
        return values
    }

    func int(_ key: Int, _ fallback: Int64 = 0) -> Int64 { numbers[key]?.last ?? fallback }
    func decimal(_ key: Int) -> Double {
        let n = Double(Float(bitPattern: UInt32(truncatingIfNeeded: int(key))))
        return n.isFinite ? n : 0
    }
    func string(_ key: Int) -> String? { fields[key]?.last.flatMap { String(data: $0, encoding: .utf8) } }
    func strings(_ key: Int) -> [String] { (fields[key] ?? []).compactMap { String(data: $0, encoding: .utf8) } }
    func memo(_ key: Int) -> [String: JSONValue] {
        guard let data = fields[key]?.last else { return [:] }
        return (try? JSONDecoder().decode([String: JSONValue].self, from: data)) ?? [:]
    }

    func track() -> Track? {
        let media = int(100) == 0 ? int(3) : int(100)
        guard media > 0, int(1) > 0 else { return nil }
        return Track(trackerId: Int(int(1)), remoteId: media, libraryId: int(2) == 0 ? nil : int(2),
                     title: string(5) ?? "", lastChapterRead: max(0, decimal(6)), totalChapters: Int(int(7)),
                     status: Int(int(9)), score: decimal(8), remoteUrl: string(4) ?? "",
                     startDate: int(10), finishDate: int(11), private: int(12) == 1)
    }
}

struct RestorePreview: Sendable {
    var image: LibraryImage
    var titles = 0
    var chapters = 0
    var skipped = 0
    var missing: [String: String] = [:]
    var catalogs: [String] = []
    var invalidCatalogs = 0

    private mutating func readCatalogs(_ root: Proto) {
        var seen = Set<String>()
        func add(_ raw: String?, legacy: Bool = false) {
            guard let raw, let url = CatalogAddress.index(raw, legacy: legacy) else {
                invalidCatalogs += 1
                return
            }
            if seen.insert(CatalogAddress.key(url)).inserted { catalogs.append(url) }
        }
        for frame in root.fields[106] ?? [] { add(try? Proto(frame).string(1)) }
        // Older backups store base URLs in a Kotlin StringSetPreferenceValue.
        for frame in root.fields[104] ?? [] {
            guard let pref = try? Proto(frame), pref.string(1) == "extension_repos",
                  let data = pref.fields[2]?.last, let value = try? Proto(data),
                  value.string(1)?.hasSuffix("StringSetPreferenceValue") == true,
                  let bytes = value.fields[2]?.last, let set = try? Proto(bytes) else { continue }
            for base in set.strings(1) { add(base, legacy: true) }
        }
    }

    static func read(_ url: URL, into original: LibraryImage, sources: [Source]) async throws -> Self {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let raw = try Data(contentsOf: url, options: .mappedIfSafe)
        guard raw.count <= 256 << 20 else { throw TransferError.tooLarge }
        let data = raw.starts(with: [31, 139]) ? try Gzip.transform(raw) : raw
        let root = try Proto(data)
        var preview = RestorePreview(image: original)
        var names: [Int64: String] = [:]
        var categories: [Int64: String] = [:]
        for frame in root.fields[101] ?? [] {
            let record = try Proto(frame)
            names[record.int(2)] = record.string(1)
        }
        let categoryRows = try (root.fields[2] ?? []).map(Proto.init)
        for record in categoryRows {
            categories[record.int(2)] = record.string(1)
        }
        for record in categoryRows {
            guard let name = record.string(1), !name.isEmpty else { continue }
            let key = preview.image.categoryKey(name)
            let parent = record.numbers[5000]?.last.flatMap { categories[$0] }.map(preview.image.categoryKey)
            if preview.image.categories[key] == nil {
                preview.image.categories[key] = SyncCategory(key: key, name: name, order: record.int(2),
                                                            flags: record.int(100), parent: parent)
            }
        }
        preview.readCatalogs(root)
        let live = Dictionary(sources.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for (id, name) in names where id != 0 && id != 6969 && live[String(id)] == nil {
            preview.missing[String(id)] = name
        }
        for frame in root.fields[1] ?? [] {
            try Task.checkCancellation()
            do {
                let record = try Proto(frame)
                guard let id = record.numbers[1]?.last, let url = record.string(2), !url.isEmpty else { throw TransferError.invalid }
                let installed = live[String(id)]
                let source = installed ?? .restored(id: id, name: names[id] ?? "Source \(id)")
                let manga = Manga(url: url, title: record.string(800) ?? record.string(3) ?? url,
                                  artist: record.string(801) ?? record.string(4), author: record.string(802) ?? record.string(5),
                                  description: record.string(804) ?? record.string(6),
                                  genre: record.strings(record.fields[805] == nil ? 7 : 805).joined(separator: ", "),
                                  status: Int(record.int(5002, record.int(8))), thumbnailUrl: record.string(9),
                                  updateStrategy: record.int(105) == 1 ? "ONLY_FETCH_ONCE" : "ALWAYS_UPDATE",
                                  initialized: record.int(111) == 1, memo: record.memo(112))
                let book = Book(source: source, manga: manga)
                try preview.add(record, book: book, categories: categories)
                if installed == nil && id != 0 && id != 6969 { preview.missing[source.id] = source.name }
            } catch { preview.skipped += 1 }
        }
        guard preview.titles > 0 else { throw TransferError.empty }
        return preview
    }

    private mutating func add(_ record: Proto, book: Book, categories: [Int64: String]) throws {
        var item = image.listings[book.id] ?? Listing(book: book, chapters: [])
        if record.int(100, 1) != 0, item.added == nil, item.favoriteModifiedAt == nil {
            item.added = Date(millis: max(0, record.int(13)))
            item.favoriteModifiedAt = record.int(107, record.int(13))
        }
        let names = try record.ids(17).compactMap { categories[$0] }
        item.categories = Set((item.categories ?? []) + names).sorted()
        let tracks = try (record.fields[18] ?? []).compactMap { try Proto($0).track() }
        if !tracks.isEmpty { item.mergeTracks(tracks, clock: nil) }
        var history: [String: (Date, Int64)] = [:]
        for frame in record.fields[104] ?? [] {
            let row = try Proto(frame)
            if let key = row.string(1), row.int(2) > 0 {
                history[key] = (Date(millis: row.int(2)), row.int(3))
            }
        }
        var seen = Set(item.chapters.map(\.url))
        var incoming: [(Int64, Chapter)] = []
        var positions: [String: ReadingPosition] = [:]
        var metadata = item.android ?? AndroidMetadata()
        if metadata.fields["notes"] == nil, let notes = record.string(110) { metadata.fields["notes"] = .string(notes) }
        if metadata.fields["viewer"] == nil, record.numbers[103] != nil || record.numbers[14] != nil {
            metadata.fields["viewer"] = .int(record.int(103, record.int(14)))
        }
        if metadata.fields["chapterFlags"] == nil, record.numbers[101] != nil {
            metadata.fields["chapterFlags"] = .int(record.int(101))
        }
        if !names.isEmpty && metadata.categoryClock == nil {
            metadata.categoryKeys = Set((metadata.categoryKeys ?? []) + names.map(image.categoryKey)).sorted()
        }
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
        item.android = metadata
        item.chapters += incoming.sorted { $0.0 < $1.0 }.map(\.1)
        item.recoverUpdates()
        image.listings[book.id] = item
        for (url, position) in positions { image.mergePosition(position, id: book.id, url: url) }
        titles += 1
        chapters += record.fields[16]?.count ?? 0
    }
}
