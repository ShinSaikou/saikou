import Foundation
import SaikouRuntime

private func latest(_ a: Int64?, _ b: Int64?) -> Int64? {
    if let a, let b { return max(a, b) }
    return a ?? b
}

private func dateAdded(_ a: Date?, _ b: Date?) -> Date? {
    guard let a, let b else { return a ?? b }
    if a.millis == 0 { return b }
    return b.millis == 0 ? a : min(a, b)
}

struct SyncDocument {
    let header: Object
    let body: Data

    init(_ compressed: Data) throws {
        let data = try Gzip.transform(compressed)
        guard let newline = data.firstIndex(of: 10) else { throw TransferError.invalid }
        header = try jsonObject(data[..<newline])
        try Self.check(header)
        body = data[(newline + 1)...]
    }

    static func check(_ header: Object) throws {
        guard let format = header.number("format"), format >= 1 else { throw TransferError.invalid }
        if format > 4 { throw TransferError.newer }
    }

    func apply(to image: inout LibraryImage, sources: [Source]) throws {
        guard let counts = header["counts"] as? [String: Int] else { throw TransferError.invalid }
        var remaining = counts
        var categories: Set<String> = []
        var parents: [Int64: [String: String]] = [:]
        var incoming: [String: [Object]] = [:]
        var start = body.startIndex
        while start < body.endIndex {
            try Task.checkCancellation()
            let end = body[start...].firstIndex(of: 10) ?? body.endIndex
            let row = try jsonObject(body[start..<end])
            start = end + 1
            guard let kind = row.string("entity"), let n = remaining[kind], n > 0 else { throw TransferError.invalid }
            remaining[kind] = n - 1
            if kind == "category" {
                var category = try JSONDecoder().decode(SyncCategory.self, from: jsonBytes(row))
                let key = category.key
                categories.insert(key)
                if let old = image.categories[key] {
                    if (old.modifiedAt ?? .min) > (category.modifiedAt ?? .min) { category = old }
                    category.deletedAt = latest(old.deletedAt, row.number("deletedAt"))
                    category.restoredAt = latest(old.restoredAt, row.number("restoredAt"))
                }
                image.categories[key] = category
                continue
            }
            if kind == "merged_group" { continue }
            let key: Object
            switch kind {
            case "manga": key = row.object("key")
            case "chapter", "chapter_removed": key = row.object("key").object("manga")
            case "history", "bookmark_notes": key = row.object("chapter").object("manga")
            default: key = row.object("manga")
            }
            guard let source = key.number("source"), let url = key.string("url") else { throw TransferError.invalid }
            if kind == "manga" {
                let id = try image.applyTitle(row, source: source, url: url, sources: sources)
                parents[source, default: [:]][url] = id
                continue
            }
            guard let id = parents[source]?[url] else { throw TransferError.invalid }
            switch kind {
            case "chapter", "chapter_removed": incoming[id, default: []].append(row)
            case "history":
                guard let chapter = row.object("chapter").string("url") else { throw TransferError.invalid }
                let visited = row.number("lastRead").map(Date.init(millis:))
                image.mergePosition(ReadingPosition(page: 0, count: 0, finished: false, visited: visited,
                                                    timeRead: row.number("timeRead")), id: id, url: chapter)
            case "tracks":
                let tracks = try JSONDecoder().decode([Track].self, from: jsonBytes(row.rows("tracks")))
                image.listings[id]?.mergeTracks(tracks, clock: row.number("trackersModifiedAt"))
            case "manga_categories":
                let clock = row.number("categoriesModifiedAt")
                if (clock ?? .min) >= (image.listings[id]?.android?.categoryClock ?? .min) {
                    guard let members = row["categories"] as? [String], categories.isSuperset(of: members) else {
                        throw TransferError.invalid
                    }
                    var keys = Set(members)
                    if image.listings[id]?.android?.categoryClock == clock {
                        keys.formUnion(image.listings[id]?.android?.categoryKeys ?? [])
                    }
                    image.listings[id]?.android?.categoryKeys = keys.sorted()
                    image.listings[id]?.android?.categoryClock = clock
                }
            case "bookmark_notes":
                guard let url = row.object("chapter").string("url") else { throw TransferError.invalid }
                var detail = image.listings[id]?.android?.chapters[url] ?? ChapterMetadata()
                let clock = row.number("bookmarkNotesModifiedAt")
                if (clock ?? .min) >= (detail.notesClock ?? .min) {
                    var notes = [Int: PageNote]()
                    for note in row.rows("notes") {
                        guard let page = note.number("pageIndex"), page >= 0, let text = note.string("note"),
                              let added = note.number("dateAdded") else { throw TransferError.invalid }
                        notes[Int(page)] = PageNote(text: text, date: added)
                    }
                    detail.notes = notes
                    detail.notesClock = clock
                    image.listings[id]?.android?.chapters[url] = detail
                }
            case "excluded_scanlators", "scanlator_priority": break
            default: throw TransferError.invalid
            }
        }
        guard remaining.values.allSatisfy({ $0 == 0 }) else { throw TransferError.invalid }
        if !categories.isEmpty || counts["manga_categories"] != nil {
            for id in Array(image.listings.keys) {
                guard let keys = image.listings[id]?.android?.categoryKeys else { continue }
                image.listings[id]?.categories = keys.compactMap { key -> String? in
                    guard let category = image.categories[key],
                          (category.deletedAt ?? .min) <= (category.restoredAt ?? .min) else { return nil }
                    return category.name
                }.sorted()
            }
        }
        for (id, rows) in incoming { try image.applyChapters(rows, id: id) }
    }
}

extension LibraryImage {
    fileprivate mutating func applyTitle(_ row: Object, source: Int64, url: String, sources: [Source]) throws -> String {
        guard let title = row.string("title"), row.number("version") != nil, row["favorite"] is Bool else {
            throw TransferError.invalid
        }
        let id = fileKey("\(source)\n\(url)")
        let old = listings[id]
        var metadata = old?.android ?? AndroidMetadata()
        let previous = try jsonObject(JSONEncoder().encode(metadata.fields))
        var fields = row
        // Independent clocks let a new Android source refresh coexist with older user edits.
        let groups = [
            ("version", ["title", "author", "artist", "description", "genre", "status", "thumbnailUrl", "updateStrategy", "memo"]),
            ("detailsModifiedAt", ["titleOverride", "authorOverride", "artistOverride", "statusOverride", "genreOverride", "descriptionOverride"]),
            ("displayModifiedAt", ["viewer", "chapterFlags"]), ("notesModifiedAt", ["notes"]),
            ("positionModifiedAt", ["manualPosition"]),
        ]
        for (clock, keys) in groups where (previous.number(clock) ?? .min) > (row.number(clock) ?? .min) {
            for key in keys + [clock] { fields[key] = previous[key] }
        }
        metadata.fields = try JSONDecoder().decode([String: JSONValue].self, from: jsonBytes(fields))
        metadata.deleted = latest(metadata.deleted, row.number("deletedAt"))
        metadata.restored = latest(metadata.restored, row.number("restoredAt"))
        let memo = try JSONDecoder().decode([String: JSONValue].self, from: jsonBytes(fields.object("memo")))
        let genres = fields["genreOverride"] as? [String] ?? fields["genre"] as? [String]
        var manga = Manga(url: url, title: fields.string("titleOverride") ?? fields.string("title") ?? title,
                          artist: fields.string("artistOverride") ?? fields.string("artist"),
                          author: fields.string("authorOverride") ?? fields.string("author"),
                          description: fields.string("descriptionOverride") ?? fields.string("description"),
                          genre: genres?.joined(separator: ", "), status: Int(fields.number("statusOverride") ?? fields.number("status") ?? 0),
                          thumbnailUrl: fields.string("thumbnailUrl"), updateStrategy: fields.number("updateStrategy") == 1
                              ? "ONLY_FETCH_ONCE" : "ALWAYS_UPDATE", memo: memo)
        var provider = Source.restored(id: source, name: "Source \(source)")
        if case .online(let existing, let local) = old?.book.origin {
            provider = existing
            if manga.memo.isEmpty { manga.memo = local.memo }
        }
        let book = Book(source: sources.first { $0.id == String(source) } ?? provider, manga: manga)
        var item = old ?? Listing(book: book, chapters: [])
        item.book = book
        item.android = metadata
        let lhs = item.favoriteModifiedAt ?? (old?.android?.fields.isEmpty == false ? nil : item.added?.millis)
        let rhs = row.number("favoriteModifiedAt")
        let added = row.flag("favorite") ? Date(millis: row.number("dateAdded") ?? 0) : nil
        if (rhs ?? .min) > (lhs ?? .min) { item.added = added }
        else if rhs == lhs { item.added = dateAdded(item.added, added) }
        item.favoriteModifiedAt = latest(lhs, rhs)
        if (metadata.deleted ?? .min) > (metadata.restored ?? .min) { item.added = nil }
        listings[id] = item
        return id
    }

    fileprivate mutating func applyChapters(_ rows: [Object], id: String) throws {
        guard var item = listings[id] else { throw TransferError.invalid }
        var meta = item.android ?? AndroidMetadata()
        var chapters: [String: Chapter] = [:]
        var order: [String: Int64] = [:]
        for (i, chapter) in item.chapters.enumerated() {
            chapters[chapter.url] = chapter
            order[chapter.url] = Int64(i)
        }
        for row in rows {
            guard let url = row.object("key").string("url") else { throw TransferError.invalid }
            var detail = meta.chapters[url] ?? ChapterMetadata()
            detail.deleted = latest(detail.deleted, row.number("deletedAt") ?? row.number("removedAt"))
            detail.restored = latest(detail.restored, row.number("restoredAt"))
            if row.string("entity") == "chapter" {
                guard let name = row.string("name"), let version = row.number("version"),
                      let page = row.number("lastPageRead"), (0...Int64(Int32.max)).contains(page),
                      row["read"] is Bool else { throw TransferError.invalid }
                if chapters[url] == nil || version >= detail.version {
                    let chapter = Chapter(url: url, name: name, dateUpload: row.number("dateUpload") ?? 0,
                                          chapterNumber: row["chapterNumber"] as? Double ?? -1, scanlator: row.string("scanlator"),
                                          memo: chapters[url]?.memo ?? [:])
                    if chapters[url] == nil && item.checked != nil { item.updates[url] = .now }
                    chapters[url] = chapter
                    order[url] = row.number("sourceOrder") ?? 0
                    detail.version = version
                    detail.volume = row["volume"] as? Double
                }
                let clock = row.number("bookmarkModifiedAt") ?? 0
                if detail.bookmarkClock < clock { detail.bookmark = row.flag("bookmark") }
                else if detail.bookmarkClock == clock { detail.bookmark = detail.bookmark || row.flag("bookmark") }
                detail.bookmarkClock = max(detail.bookmarkClock, clock)
                let fetched = row.number("dateFetch") ?? 0
                if detail.dateFetch == 0 || (fetched > 0 && fetched < detail.dateFetch) { detail.dateFetch = fetched }
                let position = ReadingPosition(page: Int(page), count: 0, finished: row.flag("read"),
                                               readModifiedAt: row.number("readModifiedAt"))
                if position.finished || page > 0 || position.readModifiedAt != nil || progress[id]?[url] != nil {
                    mergePosition(position, id: id, url: url)
                }
            }
            meta.chapters[url] = detail
        }
        item.chapters = chapters.values.filter {
            let info = meta.chapters[$0.url]
            return (info?.deleted ?? .min) <= (info?.restored ?? .min)
        }.sorted { (order[$0.url] ?? 0, $0.url) < (order[$1.url] ?? 0, $1.url) }
        item.android = meta
        listings[id] = item
    }
}
