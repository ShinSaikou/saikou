import Foundation

/// An entry a search found, with what tells it from the others.
struct TrackMatch: Identifiable, Hashable, Sendable {
    var track: Track
    var cover = "", people = "", type = "", status = "", started = "", summary = ""
    var score: Double?
    var id: Int64 { track.remoteId }
}

struct TrackerAPI: Sendable {
    let service: Service
    var transport: (@Sendable (URL, String, Data?) async throws -> (Data, Int))?
    private let mal = "https://api.myanimelist.net/v2"
    private let baka = "https://api.mangabaka.org/v1"
    private let graph = "https://graphql.anilist.co/"

    // MARK: Requests

    private func send(_ url: URL, _ method: String, _ data: Data?, as pass: Accounts.Pass) async throws -> (Data, Int) {
        try await HTTP.send(method, url, authorization: "Bearer " + pass.access, body: data,
            type: data == nil ? nil : service == .mal ? "application/x-www-form-urlencoded" : "application/json",
            headers: ["Accept": "application/json"], allow: [400, 401, 404])
    }

    /// The answer as an object, empty when there is none. `missing` allows for an entry that isn't there.
    private func request(_ url: URL, _ method: String = "GET", data: Data? = nil, missing: Bool = false) async throws -> Object {
        var body: Data, status: Int
        func refused() -> Bool {
            status == 401 || status == 400 && String(decoding: body, as: UTF8.self).localizedCaseInsensitiveContains("invalid token")
        }
        if let transport {
            (body, status) = try await transport(url, method, data)
            if refused() { throw TransferError.signIn }
        } else {
            var pass = try await Accounts.shared.pass(service)
            (body, status) = try await send(url, method, data, as: pass)
            if refused() {
                pass = try await Accounts.shared.pass(service, refused: pass)
                (body, status) = try await send(url, method, data, as: pass)
            }
            if refused() {
                await Accounts.shared.expire(service, pass)
                throw TransferError.signIn
            }
        }
        if status == 404 && missing { return [:] }
        if status == 400, String(decoding: body, as: UTF8.self).contains("invalid_content") {
            throw TransferError.message("\(service.name) hasn’t approved this title yet, so it can’t be on your list.")
        }
        guard (200...299).contains(status) else { throw TransferError.server(status) }
        if body.isEmpty || body == Data("true".utf8) { return [:] }
        let row = try jsonObject(body)
        if let error = row.rows("errors").first { throw TransferError.message(error.string("message") ?? "\(service.name) refused the request.") }
        return row
    }

    private func graphql(_ query: String, _ variables: Object = [:]) async throws -> Object {
        try await request(HTTP.url(graph), "POST", data: jsonBytes(["query": query, "variables": variables])).object("data")
    }

    private func entryURL(_ id: Int64) throws -> URL {
        switch service {
        case .mal: try HTTP.url(mal + "/manga/\(id)/my_list_status")
        case .comick: try HTTP.url(Service.resource + "/me/library/" + Self.hid(id))
        default: try HTTP.url(baka + "/my/library/\(id)")
        }
    }

    // MARK: The account

    /// The account's name and what the service calls it, and how it wants scores shown.
    func profile() async throws -> (name: String, id: String, scale: String?) {
        switch service {
        case .mal:
            let name = try await request(HTTP.url(mal + "/users/@me")).string("name") ?? ""
            return (name, name, nil)
        case .anilist:
            let viewer = try await graphql("{ Viewer { id name mediaListOptions { scoreFormat } } }").object("Viewer")
            return (viewer.string("name") ?? "", viewer.number("id").map { "\($0)" } ?? "", viewer.object("mediaListOptions").string("scoreFormat"))
        case .mangabaka:
            let user = try await request(HTTP.url(baka + "/my/profile")).object("data")
            let names = [user.string("nickname"), user.string("preferred_username")].compactMap { $0?.isEmpty == false ? $0 : nil }
            return (names.first ?? "", user.string("id") ?? "", user.number("rating_steps").map { "\($0)" })
        case .comick:
            let user = try await request(HTTP.url(Service.resource + "/me"))
            return (user.string("username") ?? "", user.string("id") ?? "", nil)
        case .drive: throw TransferError.invalid
        }
    }

    // MARK: Search

    private static let details = "num_chapters,synopsis,mean,main_picture,status,media_type,start_date,authors{first_name,last_name}"
    private static let media = """
        id title { userPreferred } coverImage { large } format countryOfOrigin status chapters description averageScore
        startDate { year month day } staff { edges { role node { name { userPreferred full } } } }
        """

    /// Entries by name. `id:` and the entry's number, or the address of its page, find that one, and
    /// `my:` looks through the MyAnimeList list instead.
    func search(_ text: String) async throws -> [TrackMatch] {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let id = named(in: query)
        let rows: [Object]
        switch service {
        case .mal:
            if let id { rows = [try await request(HTTP.url(mal + "/manga/" + id, ["fields": Self.details]))] }
            else if query.hasPrefix("my:") {
                let title = query.dropFirst(3).trimmingCharacters(in: .whitespaces)
                rows = try await list(Self.details).map { $0.object("node") }
                    .filter { $0.string("title")?.localizedCaseInsensitiveContains(title) == true }
            } else {
                // Longer queries are refused.
                let url = try HTTP.url(mal + "/manga", ["q": String(query.prefix(64)), "nsfw": "true", "fields": Self.details])
                rows = try await request(url).rows("data").map { $0.object("node") }
                    .filter { $0.string("media_type")?.contains("novel") != true }
            }
        case .anilist:
            let filter = id == nil ? "search: $query" : "id: $id"
            rows = try await graphql("""
                query(\(id == nil ? "$query: String" : "$id: Int")) {
                  Page(perPage: 50) { media(\(filter), type: MANGA, format_not_in: [NOVEL]) { \(Self.media) } }
                }
                """, id.flatMap { Int($0) }.map { ["id": $0] } ?? ["query": query]).object("Page").rows("media")
        case .mangabaka:
            rows = if let id { [try await request(HTTP.url(baka + "/series/" + id), missing: true).object("data")] }
            else { try await request(HTTP.url(baka + "/series/search", ["q": query, "type_not": "novel", "limit": "50"])).rows("data") }
        case .comick:
            let titles = Service.resource + "/titles"
            rows = if let id { [try await request(HTTP.url(titles + "/" + id), missing: true).object("data")] }
            else { try await request(HTTP.url(titles, ["q": String(query.prefix(100)), "media_type": "manga", "limit": "20"])).rows("data") }
        case .drive: throw TransferError.invalid
        }
        return rows.compactMap(match)
    }

    /// The number of the entry a query names, as `id:` or as the address of its page.
    private func named(in query: String) -> String? {
        if query.hasPrefix("id:") {
            let id = query.dropFirst(3).trimmingCharacters(in: .whitespaces)
            return service == .comick ? id : Int(id).map { "\($0)" }
        }
        let page = switch service {
        case .mal: /(?i)(?:https?:\/\/)?(?:www\.)?myanimelist\.net\/manga\/(\d+)(?:[\/?#].*)?/
        case .anilist: /(?i)(?:https?:\/\/)?(?:www\.)?anilist\.co\/manga\/(\d+)(?:[\/?#].*)?/
        default: /(?i)(?:https?:\/\/)?(?:www\.)?mangabaka\.org\/(?:manga\/)?(\d+)(?:[\/?#].*)?/
        }
        return service == .comick ? nil : query.wholeMatch(of: page).map { String($0.1) }
    }

    private func match(_ row: Object) -> TrackMatch? {
        guard let id = service == .comick ? Self.remoteID(row.string("hid") ?? "") : row.number("id"),
              let title = Self.title(row) else { return nil }
        var track = Track(trackerId: service.id, remoteId: id, title: title, totalChapters: Self.total(row))
        var match = TrackMatch(track: track)
        let started = row.object("startDate")
        switch service {
        case .mal:
            track.remoteUrl = "https://myanimelist.net/manga/\(id)"
            match.cover = row.object("main_picture").string("large") ?? ""
            match.type = row.string("media_type") ?? ""
            match.started = row.string("start_date") ?? ""
            match.score = row["mean"] as? Double
            match.people = Self.names(row.rows("authors").compactMap { author in
                [author.object("node").string("first_name"), author.object("node").string("last_name")].compactMap(\.self)
                    .filter { !$0.isEmpty }.joined(separator: " ")
            })
        case .anilist:
            track.remoteUrl = "https://anilist.co/manga/\(id)"
            match.cover = row.object("coverImage").string("large") ?? ""
            let format = row.string("format") ?? ""
            match.type = switch row.string("countryOfOrigin") {
            case _ where format != "MANGA": format
            case "KR": "Manhwa"
            case "CN", "TW": "Manhua"
            default: "Manga"
            }
            match.started = TrackDay.text(TrackDay.of(year: started.number("year").map(Int.init), month: started.number("month").map(Int.init),
                                                      day: started.number("day").map(Int.init))) ?? ""
            match.score = row["averageScore"] as? Double
            match.people = Self.names(row.object("staff").rows("edges").compactMap { edge in
                guard let role = edge.string("role"), role.contains("Story") || role.contains("Art") else { return nil }
                let name = edge.object("node").object("name")
                return name.string("userPreferred") ?? name.string("full")
            })
        case .mangabaka:
            track.remoteUrl = row.string("canonical_url") ?? "https://mangabaka.org/manga/\(id)"
            match.cover = row.object("cover").object("x250").string("x1") ?? ""
            match.type = row.string("type") ?? ""
            match.started = row.object("published").string("start_date") ?? ""
            match.score = (row["rating"] as? Double).map { ($0 * 100).rounded() / 100 }
            match.people = Self.names((row["authors"] as? [String] ?? []) + (row["artists"] as? [String] ?? []))
        default:
            track.remoteUrl = row.string("url") ?? ""
            match.cover = row.string("cover_url") ?? ""
            match.type = ["kr": "Manhwa", "cn": "Manhua", "fr": "Manfra"][row.string("country") ?? ""] ?? "Manga"
            match.started = row.number("year").map { "\($0)" } ?? ""
            match.score = row["bayesian_rating"] as? Double
        }
        let states = [1: "Ongoing", 2: "Completed", 3: "Cancelled", 4: "Hiatus"]
        match.status = row.string("status") ?? row.number("status").flatMap { states[Int($0)] } ?? ""
        match.summary = Self.plain(row.string("synopsis") ?? row.string("description") ?? "")
        for key in [\TrackMatch.type, \.status] {
            match[keyPath: key] = match[keyPath: key].replacingOccurrences(of: "_", with: " ").firstUppercased
        }
        match.track = track
        return match
    }

    private static func names(_ names: [String]) -> String {
        names.reduce(into: []) { if !$1.isEmpty, !$0.contains($1) { $0.append($1) } }.joined(separator: ", ")
    }

    /// AniList and MangaBaka mark their descriptions up.
    private static func plain(_ text: String) -> String {
        text.replacing(/<[^>]+>/, with: "").replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&#039;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func total(_ row: Object) -> Int {
        let count = row.number("num_chapters") ?? row.number("chapters") ?? row.number("total_chapters")
        return max(0, count.map(Int.init) ?? row.string("total_chapters").flatMap(Double.init).map { Int($0) } ?? 0)
    }

    /// MangaBaka has a title for each language: the English one goes first, then the original ones.
    private static func title(_ row: Object) -> String? {
        let titles = row.rows("titles")
        for language in ["en", "ja-Latn", "ja", "ko-Latn", "ko", "zh-Latn", "zh"] {
            let best = titles.filter { $0.string("language") == language }.min { rank($0) < rank($1) }
            if let title = best?.string("title") { return title }
        }
        return [titles.first?.string("title"), row.string("title"), row.object("title").string("userPreferred")]
            .compactMap { $0?.isEmpty == false ? $0 : nil }.first
    }

    private static func rank(_ title: Object) -> Int {
        let traits = title["traits"] as? [String] ?? []
        return title.flag("is_primary") ? 0 : traits.contains("official") ? 1 : traits.contains("native") ? 2 : 3
    }

    // MARK: The entry on the account's list

    /// The entry as the account has it. Unlisted, it is `track` with the service's chapter count.
    func find(_ track: Track) async throws -> (track: Track, listed: Bool) {
        var result = track
        let id = track.remoteId
        let row: Object
        switch service {
        case .mal:
            let manga = try await request(HTTP.url(mal + "/manga/\(id)", ["fields": "num_chapters,my_list_status{start_date,finish_date}"]))
            guard manga.number("id") == id else { throw TransferError.invalid }
            row = manga.object("my_list_status")
            result.totalChapters = Self.total(manga)
        case .anilist:
            let media = try await graphql("""
                query($id: Int!) { Media(id: $id, type: MANGA) { id title { userPreferred } chapters mediaListEntry {
                  id status progress private score(format: POINT_100) startedAt { year month day } completedAt { year month day }
                } } }
                """, ["id": id]).object("Media")
            guard media.number("id") == id else { throw TransferError.invalid }
            row = media.object("mediaListEntry")
            result.title = Self.title(media) ?? track.title
            result.totalChapters = Self.total(media)
        case .mangabaka:
            row = try await request(entryURL(id), missing: true).object("data")
            let series = try await request(HTTP.url(baka + "/series/\(id)")).object("data")
            result.title = Self.title(series) ?? track.title
            if Self.total(series) > 0 { result.totalChapters = Self.total(series) }
        case .comick:
            row = try await request(entryURL(id), missing: true).object("data")
            if let title = row.string("title"), !title.isEmpty { result.title = title }
        case .drive: throw TransferError.invalid
        }
        return row.isEmpty ? (result, false) : (entry(row, over: result), true)
    }

    private func entry(_ row: Object, over track: Track) -> Track {
        var result = track
        func day(_ key: String) -> Int64 {
            let date = row.object(key)
            return date.isEmpty ? TrackDay.read(row.string(key))
                : TrackDay.of(year: date.number("year").map(Int.init), month: date.number("month").map(Int.init), day: date.number("day").map(Int.init))
        }
        let state = row.string("status") ?? row.string("state")
        // A status the app doesn't know counts as reading.
        result.status = row.flag("is_rereading") ? 7 : service == .comick ? row.number("status").map(Int.init) ?? Service.reading
            : service.statuses.first { $0.value == state }?.key ?? Service.reading
        if service.statuses[result.status] == nil { result.status = Service.reading }
        result.score = (row["score"] ?? row["rating"]) as? Double ?? 0
        result.lastChapterRead = service == .comick ? row.object("progress").string("number").flatMap(Double.init) ?? 0
            : (row["progress_chapter"] ?? row["progress"] ?? row["num_chapters_read"]) as? Double ?? 0
        if service.hasDates {
            result.startDate = service == .anilist ? day("startedAt") : day("start_date")
            result.finishDate = service == .anilist ? day("completedAt") : day("finish_date")
        }
        if service.hasPrivate { result.private = row.flag("private") || row.flag("is_private") }
        if service == .anilist { result.libraryId = row.number("id") }
        return result
    }

    /// Reads MyAnimeList's list at once, which saves a request for each entry. The other services
    /// have nothing like it.
    func listed(_ tracks: [Track]) async throws -> [Int64: Track] {
        guard service == .mal else { return [:] }
        let wanted = Dictionary(tracks.map { ($0.remoteId, $0) }) { first, _ in first }
        var result: [Int64: Track] = [:]
        for row in try await list("num_chapters,list_status{start_date,finish_date}") {
            guard let id = row.object("node").number("id"), var track = wanted[id], !row.object("list_status").isEmpty else { continue }
            track.totalChapters = Self.total(row.object("node"))
            result[id] = entry(row.object("list_status"), over: track)
        }
        return result
    }

    private func list(_ fields: String) async throws -> [Object] {
        var rows: [Object] = []
        var offset = 0
        while true {
            let page = try await request(HTTP.url(mal + "/users/@me/mangalist",
                                                  ["fields": fields, "limit": "250", "nsfw": "true", "offset": "\(offset)"]))
            let found = page.rows("data")
            rows += found
            guard page.object("paging").string("next")?.isEmpty == false, !found.isEmpty else { return rows }
            offset += found.count
        }
    }

    // MARK: Changes

    /// Writes all of the entry, and puts it on the list when it isn't there. Returns it as the
    /// service has it now.
    func save(_ track: Track, adding: Bool = false) async throws -> Track {
        let id = track.remoteId
        guard track.trackerId == service.id, let status = service.statuses[track.status],
              (0...1_000_000_000).contains(track.lastChapterRead) else { throw TransferError.invalid }
        var result = track
        if service.wholeChapters { result.lastChapterRead.round(.down) }
        let chapter = result.lastChapterRead
        switch service {
        case .mal:
            let again = track.status == service.rereading
            let fields = ["status": again ? "reading" : status, "is_rereading": "\(again)", "score": "\(Int(track.score))",
                          "num_chapters_read": "\(Int(chapter))", "start_date": TrackDay.text(track.startDate) ?? "",
                          "finish_date": TrackDay.text(track.finishDate) ?? ""]
            let row = try await request(entryURL(id), "PUT", data: Data(HTTP.form(fields).utf8))
            if row.string("status") != nil {
                let kept = entry(row, over: result)
                (result.status, result.lastChapterRead, result.score) = (kept.status, kept.lastChapterRead, kept.score)
            }
        case .anilist:
            func day(_ value: Int64) -> Object {
                let parts = TrackDay.parts(value)
                return ["year": nullable(parts?.year), "month": nullable(parts?.month), "day": nullable(parts?.day)]
            }
            let entry = try await graphql("""
                mutation($id: Int!, $progress: Int, $status: MediaListStatus, $score: Int, $private: Boolean,
                         $started: FuzzyDateInput, $finished: FuzzyDateInput) {
                  SaveMediaListEntry(mediaId: $id, progress: $progress, status: $status, scoreRaw: $score, private: $private,
                                     startedAt: $started, completedAt: $finished) { id }
                }
                """, ["id": id, "progress": Int(chapter), "status": status, "score": Int(track.score), "private": track.private,
                      "started": day(track.startDate), "finished": day(track.finishDate)]).object("SaveMediaListEntry")
            guard let key = entry.number("id") else { throw TransferError.invalid }
            result.libraryId = key
        case .mangabaka:
            let body: Object = ["state": status, "is_private": track.private, "progress_chapter": nullable(chapter > 0 ? chapter : nil),
                                "rating": nullable(track.score > 0 ? min(100, Int(track.score)) : nil),
                                "start_date": nullable(TrackDay.text(track.startDate)), "finish_date": nullable(TrackDay.text(track.finishDate))]
            try await write(id, body, adding: adding, "PUT", new: "POST", body.filter { !($0.value is NSNull) })
        case .comick:
            let number = ["number": Self.number(chapter)]
            try await write(id, ["status": track.status, "progress": number, "rating": nullable(track.score > 0 ? min(10, Int(track.score)) : nil)],
                            adding: adding, "PATCH", new: "PUT", ["status": track.status, "progress": nullable(chapter > 0 ? number : nil)])
        case .drive: throw TransferError.invalid
        }
        return result
    }

    private func write(_ id: Int64, _ body: Object, adding: Bool, _ method: String, new: String, _ first: Object) async throws {
        if !adding {
            do { _ = try await request(entryURL(id), method, data: jsonBytes(body)); return }
            catch TransferError.server(404) {}
        }
        _ = try await request(entryURL(id), new, data: jsonBytes(first))
        // Comick takes no score with a new entry.
        if service == .comick, body["rating"] is Int { _ = try await request(entryURL(id), method, data: jsonBytes(body)) }
    }

    func delete(_ track: Track) async throws {
        guard service == .anilist else { _ = try await request(entryURL(track.remoteId), "DELETE", missing: true); return }
        guard let id = try await find(track).track.libraryId else { return }
        _ = try await graphql("mutation($id: Int) { DeleteMediaListEntry(id: $id) { deleted } }", ["id": id])
    }

    // MARK: Comick's names for numbers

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

    /// At most two decimals, and none when there are none.
    static func number(_ chapter: Double) -> String {
        chapter.formatted(.number.precision(.fractionLength(0...2)).grouping(.never).locale(Locale(identifier: "en_US_POSIX")))
    }
}
