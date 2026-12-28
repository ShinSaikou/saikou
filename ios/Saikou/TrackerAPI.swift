import Foundation

extension Service {
    var statuses: [Int: String] {
        switch self {
        case .mal: [1: "reading", 2: "completed", 3: "on_hold", 4: "dropped", 6: "plan_to_read", 7: "rereading"]
        case .anilist: [1: "CURRENT", 2: "COMPLETED", 3: "PAUSED", 4: "DROPPED", 5: "PLANNING", 6: "REPEATING"]
        case .mangabaka: [1: "reading", 2: "completed", 3: "paused", 4: "dropped", 5: "plan_to_read", 6: "rereading", 7: "considering"]
        case .comick: [1: "reading", 2: "completed", 3: "on_hold", 4: "dropped", 5: "plan_to_read"]
        case .drive: [:]
        }
    }

    func statusName(_ code: Int) -> String {
        statuses[code]?.replacingOccurrences(of: "_", with: " ").capitalized ?? "Unknown"
    }

    var wholeChapters: Bool { self == .mal || self == .anilist }
}

struct TrackerAPI: Sendable {
    let service: Service
    var transport: (@Sendable (URL, String, Data?) async throws -> (Data, Int))?
    private let mal = "https://api.myanimelist.net/v2/manga"
    private let baka = "https://api.mangabaka.org/v1"
    private let graph = "https://graphql.anilist.co/"

    static func remoteID(_ hid: String) -> Int64? {
        let string = hid.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        guard hid.count == 8, let data = Data(base64Encoded: string), data.count == 6 else { return nil }
        return data.reduce(0) { ($0 << 8) | Int64($1) }
    }

    static func hid(_ id: Int64) throws -> String {
        guard id >= 0, id < 1 << 48 else { throw TransferError.invalid }
        return Data((0..<6).map { UInt8(truncatingIfNeeded: id >> (8 * (5 - $0))) }).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
    }

    private func request(_ url: URL, _ method: String = "GET", data: Data? = nil,
                         missingAllowed: Bool = false) async throws -> Object {
        let response: (Data, Int)
        if let transport { response = try await transport(url, method, data) }
        else {
            let token = try await Accounts.shared.token(service)
            response = try await HTTP.send(method, url, authorization: "Bearer " + token, body: data,
                type: data == nil ? nil : (service == .mal ? "application/x-www-form-urlencoded" : "application/json"), allow: [404])
        }
        if response.1 == 404 && missingAllowed { return [:] }
        guard (200...299).contains(response.1) else { throw TransferError.server(response.1) }
        if response.0.isEmpty || response.0 == Data("true".utf8) { return [:] }
        let row = try jsonObject(response.0)
        guard row["errors"] == nil else { throw TransferError.invalid }
        return row
    }

    private func graphql(_ query: String, _ variables: Object) async throws -> Object {
        try await request(HTTP.url(graph), "POST", data: jsonBytes(["query": query, "variables": variables])).object("data")
    }

    func search(_ query: String) async throws -> [Track] {
        let results: [Object]
        switch service {
        case .mal:
            let url = try HTTP.url(mal, ["q": query, "fields": "num_chapters", "limit": "20"])
            results = try await request(url).rows("data").map { $0.object("node") }
        case .anilist:
            let response = try await graphql("""
            query($term: String!) { Page(perPage: 20) { media(type: MANGA, format_not: NOVEL, search: $term) {
              id title { romaji english native } chapters
            } } }
            """, ["term": query])
            results = response.object("Page").rows("media")
        case .mangabaka:
            results = try await request(HTTP.url(baka + "/series/search", ["q": query, "type_not": "novel", "limit": "20"])).rows("data")
        case .comick:
            results = try await request(HTTP.url(Service.resource + "/titles", ["q": query, "media_type": "manga", "limit": "20"])).rows("data")
        case .drive: throw TransferError.invalid
        }
        return results.compactMap { row -> Track? in
            let names = row.object("title")
            guard let id = service == .comick ? Self.remoteID(row.string("hid") ?? "") : row.number("id"),
                  let name = row.string("title") ?? names.string("romaji") ?? names.string("english") ?? names.string("native") else {
                return nil
            }
            var track = Track(trackerId: service.id, remoteId: id, title: name)
            switch service {
            case .mal: track.remoteUrl = "https://myanimelist.net/manga/\(id)"
            case .anilist: track.remoteUrl = "https://anilist.co/manga/\(id)"
            case .mangabaka: track.remoteUrl = row.string("canonical_url") ?? "https://mangabaka.org/manga/\(id)"
            default: track.remoteUrl = row.string("url") ?? ""
            }
            let total = row.number("num_chapters") ?? row.number("chapters") ?? row.number("total_chapters")
            track.totalChapters = total.map(Int.init) ?? Int(row.string("total_chapters") ?? "") ?? 0
            return track
        }
    }

    func lookup(_ track: Track) async throws -> Track? {
        var result = track
        let id = track.remoteId
        let row: Object
        switch service {
        case .mal:
            let url = try HTTP.url(mal + "/\(id)", ["fields": "my_list_status,num_chapters"])
            let manga = try await request(url)
            guard manga.number("id") == id else { throw TransferError.invalid }
            row = manga.object("my_list_status")
            result.totalChapters = Int(manga.number("num_chapters") ?? 0)
        case .anilist:
            let json = try await graphql("""
            query($id: Int!) { Media(id: $id, type: MANGA) {
              id chapters mediaListEntry { id status progress private score(format: POINT_100) }
            } }
            """, ["id": id])
            let media = json.object("Media")
            guard media.number("id") == id, media["mediaListEntry"] != nil else { throw TransferError.invalid }
            row = media.object("mediaListEntry")
            result.libraryId = row.number("id")
            result.totalChapters = Int(media.number("chapters") ?? 0)
            result.private = row.flag("private")
        case .mangabaka, .comick:
            let url = try entryURL(id)
            let json = try await request(url, missingAllowed: true)
            if json.isEmpty { return nil }
            guard let entry = json["data"] as? Object, !entry.isEmpty else { throw TransferError.invalid }
            row = entry
            if service == .mangabaka {
                result.private = row.flag("is_private")
                result.startDate = Self.date(row.string("start_date"))
                result.finishDate = Self.date(row.string("finish_date"))
            }
        case .drive: throw TransferError.invalid
        }
        if row.isEmpty { return nil }
        if service == .comick {
            guard let status = row.number("status") else { throw TransferError.invalid }
            result.status = Int(status)
            result.lastChapterRead = Double(row.object("progress").string("number") ?? "") ?? 0
        } else {
            guard let state = row.string("status") ?? row.string("state"),
                  let status = service.statuses.first(where: { $0.value == state })?.key else { throw TransferError.invalid }
            result.status = row.flag("is_rereading") ? 7 : status
            result.lastChapterRead = (row["progress_chapter"] ?? row["progress"] ?? row["num_chapters_read"]) as? Double ?? 0
        }
        result.score = (row["score"] ?? row["rating"]) as? Double ?? 0
        return result
    }

    private static func date(_ string: String?) -> Int64 {
        guard let string else { return 0 }
        return tryParseDate(string)?.millis ?? 0
    }

    private static func tryParseDate(_ string: String) -> Date? {
        try? Date.ISO8601FormatStyle().year().month().day().parse(string)
    }

    private func entryURL(_ id: Int64) throws -> URL {
        try HTTP.url(service == .comick ? Service.resource + "/me/library/" + Self.hid(id) : baka + "/my/library/\(id)")
    }

    func save(_ track: Track, adding: Bool) async throws -> Track {
        let id = track.remoteId
        var result = track
        guard track.trackerId == service.id, let status = service.statuses[track.status],
              (0...1_000_000_000).contains(track.lastChapterRead) else { throw TransferError.invalid }
        if service.wholeChapters { result.lastChapterRead.round(.down) }
        let chapter = result.lastChapterRead
        switch service {
        case .mal:
            let fields = ["status": track.status == 7 ? "reading" : status, "is_rereading": String(track.status == 7),
                          "num_chapters_read": String(Int(chapter))]
            _ = try await request(HTTP.url(mal + "/\(id)/my_list_status"), "PUT", data: Data(HTTP.form(fields).utf8))
        case .anilist:
            let data = try await graphql("""
            mutation($id: Int!, $progress: Int!, $status: MediaListStatus!) {
              SaveMediaListEntry(mediaId: $id, progress: $progress, status: $status) { id }
            }
            """, ["id": id, "progress": Int(chapter), "status": status])
            guard let key = data.object("SaveMediaListEntry").number("id") else { throw TransferError.invalid }
            result.libraryId = key
        case .mangabaka:
            var body: Object = ["state": status, "is_private": track.private, "progress_chapter": nullable(chapter > 0 ? chapter : nil)]
            body["rating"] = nullable(track.score > 0 ? track.score : nil)
            for (key, date) in [("start_date", track.startDate), ("finish_date", track.finishDate)] {
                if date > 0 { body[key] = Date(millis: date).formatted(.iso8601.year().month().day()) }
            }
            _ = try await request(entryURL(id), adding ? "POST" : "PUT", data: jsonBytes(body))
        case .comick:
            let number = chapter.rounded() == chapter ? String(Int(chapter)) : String(chapter)
            let body: Object = ["status": track.status, "progress": nullable(chapter > 0 ? ["number": number] : nil)]
            _ = try await request(entryURL(id), adding ? "PUT" : "PATCH", data: jsonBytes(body))
        case .drive: throw TransferError.invalid
        }
        return result
    }
}
