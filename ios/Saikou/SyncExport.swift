import Foundation
import SaikouRuntime

struct RowBuffer {
    var counts: [String: Int] = [:]
    var data = Data()

    mutating func add(_ entity: String, _ row: Object) throws {
        var value = row
        value["entity"] = entity
        counts[entity, default: 0] += 1
        data.append(try jsonBytes(value))
        data.append(10)
    }

    func compressed(device: String, scope: Object) throws -> Data {
        var bytes = try jsonBytes(["format": 4, "deviceId": device, "scope": scope, "counts": counts])
        bytes.append(10)
        bytes.append(data)
        return try Gzip.transform(bytes, compress: true)
    }
}

extension LibraryImage {
    func categoryRows() throws -> RowBuffer {
        var rows = RowBuffer()
        var seen = Set<String>()
        for key in categories.keys.sorted() {
            var chain: [SyncCategory] = []
            var current = categories[key]
            while let category = current, seen.insert(category.key).inserted {
                chain.append(category)
                current = category.parent.flatMap { categories[$0] }
            }
            for category in chain.reversed() {
                try rows.add("category", [
                    "key": category.key, "name": category.name, "order": category.order, "flags": category.flags,
                    "parent": nullable(category.parent), "modifiedAt": nullable(category.modifiedAt),
                    "deletedAt": nullable(category.deletedAt), "restoredAt": nullable(category.restoredAt),
                ])
            }
        }
        return rows
    }

    func rows(for item: Listing) throws -> RowBuffer {
        var result = RowBuffer()
        guard case .online(let source, let manga) = item.book.origin, let id = Int64(source.id) else { return result }
        let key: Object = ["source": id, "url": manga.url]
        let meta = item.android ?? AndroidMetadata()
        let raw = try jsonObject(JSONEncoder().encode(meta.fields))
        var row: Object = [
            "key": key, "title": manga.title, "author": nullable(manga.author), "artist": nullable(manga.artist),
            "description": nullable(manga.description), "status": manga.status, "thumbnailUrl": nullable(manga.thumbnailUrl),
            "genre": nullable(manga.genre?.components(separatedBy: ", ")), "version": 0,
            "updateStrategy": manga.updateStrategy == "ONLY_FETCH_ONCE" ? 1 : 0,
            "memo": try jsonObject(JSONEncoder().encode(manga.memo)), "viewer": 0, "chapterFlags": 0,
            "manualPosition": 0, "notes": "",
        ]
        for field in ["displayModifiedAt", "positionModifiedAt", "notesModifiedAt", "titleOverride", "descriptionOverride",
                      "detailsModifiedAt", "authorOverride", "artistOverride", "statusOverride", "genreOverride"] {
            row[field] = NSNull()
        }
        row.merge(raw) { _, remote in remote }
        row["favorite"] = item.added != nil
        row["dateAdded"] = item.added?.millis ?? 0
        row["favoriteModifiedAt"] = nullable(item.favoriteModifiedAt ?? (meta.fields.isEmpty ? item.added?.millis : nil))
        row["deletedAt"] = nullable(meta.deleted)
        row["restoredAt"] = nullable(meta.restored)
        try result.add("manga", row)
        if let keys = meta.categoryKeys {
            guard keys.allSatisfy({ categories[$0] != nil }) else { throw TransferError.incomplete }
            try result.add("manga_categories", ["manga": key, "categories": keys, "categoriesModifiedAt": nullable(meta.categoryClock)])
        }
        if let tracks = item.tracks {
            let entries = try tracks.map { track in
                var value = try jsonObject(JSONEncoder().encode(track))
                value["libraryId"] = nullable(track.libraryId)
                return value
            }
            try result.add("tracks", ["manga": key, "tracks": entries, "trackersModifiedAt": nullable(item.trackersModifiedAt)])
        }
        for (index, chapter) in item.chapters.enumerated() {
            let position = progress[item.id]?[chapter.url]
            let info = meta.chapters[chapter.url] ?? ChapterMetadata()
            let chapterKey: Object = ["manga": key, "url": chapter.url]
            try result.add("chapter", [
                "key": chapterKey, "name": chapter.name, "chapterNumber": chapter.chapterNumber,
                "dateUpload": chapter.dateUpload, "scanlator": nullable(chapter.scanlator), "sourceOrder": index,
                "volume": nullable(info.volume), "dateFetch": info.dateFetch, "version": info.version,
                "bookmark": info.bookmark, "bookmarkModifiedAt": info.bookmarkClock,
                "read": position?.finished ?? false, "lastPageRead": position?.page ?? 0,
                "readModifiedAt": position?.readModifiedAt ?? 0,
                "deletedAt": nullable(info.deleted), "restoredAt": nullable(info.restored),
            ])
            if info.notes != nil || info.notesClock != nil {
                let notes: [Object] = (info.notes ?? [:]).sorted { $0.key < $1.key }.map {
                    ["pageIndex": $0.key, "note": $0.value.text, "dateAdded": $0.value.date]
                }
                try result.add("bookmark_notes", ["chapter": chapterKey, "notes": notes,
                                                   "bookmarkNotesModifiedAt": nullable(info.notesClock)])
            }
            if let date = position?.visited {
                try result.add("history", ["chapter": chapterKey, "lastRead": date.millis, "timeRead": position?.timeRead ?? 0])
            }
        }
        for url in meta.chapters.keys.sorted() {
            guard let detail = meta.chapters[url], let deletion = detail.deleted, deletion > (detail.restored ?? .min) else { continue }
            try result.add("chapter_removed", ["key": ["manga": key, "url": url], "removedAt": deletion])
        }
        return result
    }
}
