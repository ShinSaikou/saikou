import Foundation
import Testing
@testable import Saikou

struct TrackerTests {
    @Test(arguments: Service.trackers)
    func loginUsesRegisteredCallbackAndState(_ service: Service) throws {
        let login = Login(service: service, client: "test")
        let components = try #require(URLComponents(url: login.address(), resolvingAgainstBaseURL: false))
        let items = components.queryItems ?? []
        #expect(components.scheme == "https")
        #expect(items.contains(URLQueryItem(name: "state", value: login.state)))
        if service == .anilist {
            #expect(items.contains(URLQueryItem(name: "response_type", value: "token")))
        } else {
            #expect(items.contains(URLQueryItem(name: "redirect_uri", value: Service.callback)))
            #expect(items.contains(URLQueryItem(name: "code_challenge_method", value: service == .mal ? "plain" : "S256")))
        }
    }

    /// A service that answers with what `reply` says, and keeps what it was asked.
    private final class Wire: @unchecked Sendable {
        struct Call {
            let method: String, path: String, query: String, body: String
            var json: Object { (try? jsonObject(Data(body.utf8))) ?? [:] }
            var variables: Object { json.object("variables") }
        }
        var calls: [Call] = []
        let reply: @Sendable (Call) -> (String, Int)
        init(_ reply: @escaping @Sendable (Call) -> (String, Int)) { self.reply = reply }

        func api(_ service: Service) -> TrackerAPI {
            TrackerAPI(service: service) { url, method, data in
                let call = Call(method: method, path: url.path, query: url.query ?? "",
                                body: String(decoding: data ?? Data(), as: UTF8.self))
                self.calls.append(call)
                let (text, status) = self.reply(call)
                return (Data(text.utf8), status)
            }
        }
    }

    private static func row(_ service: Service) -> String {
        switch service {
        case .mal: #"{"id":42,"title":"Book","num_chapters":12,"synopsis":"About","mean":7.5,"main_picture":{"large":"https://img.test/c.jpg"},"status":"currently_publishing","media_type":"manga","start_date":"2026-03-01","authors":[{"node":{"first_name":"Ann","last_name":"Writer"}}]}"#
        case .anilist: #"{"id":42,"title":{"userPreferred":"Book"},"coverImage":{"large":"https://img.test/c.jpg"},"format":"MANGA","countryOfOrigin":"KR","status":"RELEASING","chapters":12,"description":"<i>About</i>","averageScore":75,"startDate":{"year":2026,"month":3,"day":1},"staff":{"edges":[{"role":"Story & Art","node":{"name":{"userPreferred":"Ann Writer"}}},{"role":"Translator","node":{"name":{"full":"Other"}}}]}}"#
        case .mangabaka: #"{"id":42,"titles":[{"language":"ja","title":"Hon"},{"language":"en","title":"Book"}],"cover":{"x250":{"x1":"https://img.test/c.jpg"}},"type":"manga","published":{"start_date":"2026-03-01"},"rating":7.456,"authors":["Ann Writer"],"artists":["Ann Writer"],"status":"releasing","total_chapters":"12","description":"A &amp; B"}"#
        default: #"{"hid":"AAAAAAAq","title":"Book","cover_url":"https://img.test/c.jpg","country":"kr","status":1,"year":2026,"bayesian_rating":8.5,"total_chapters":12,"description":"About","url":"https://site.test/book"}"#
        }
    }

    private static func results(_ service: Service, one: Bool) -> String {
        let row = row(service)
        return switch service {
        case .mal: one ? row : #"{"data":[{"node":\#(row)},{"node":{"id":43,"title":"Prose","media_type":"light_novel"}}]}"#
        case .anilist: #"{"data":{"Page":{"media":[\#(row)]}}}"#
        default: one ? #"{"data":\#(row)}"# : #"{"data":[\#(row)]}"#
        }
    }

    @Test(arguments: Service.trackers)
    func searchFillsTheResult(_ service: Service) async throws {
        let wire = Wire { _ in (Self.results(service, one: false), 200) }
        let matches = try await wire.api(service).search(" Book ")
        #expect(matches.count == 1)
        let match = try #require(matches.first)
        #expect(match.track.trackerId == service.id && match.id == 42)
        #expect(match.track.title == "Book" && match.track.totalChapters == 12)
        #expect(match.cover == "https://img.test/c.jpg")
        let expected: (people: String, type: String, status: String, started: String, summary: String, score: Double, url: String) = switch service {
        case .mal: ("Ann Writer", "Manga", "Currently publishing", "2026-03-01", "About", 7.5, "https://myanimelist.net/manga/42")
        case .anilist: ("Ann Writer", "Manhwa", "Releasing", "2026-03-01", "About", 75, "https://anilist.co/manga/42")
        case .mangabaka: ("Ann Writer", "Manga", "Releasing", "2026-03-01", "A & B", 7.46, "https://mangabaka.org/manga/42")
        default: ("", "Manhwa", "Ongoing", "2026", "About", 8.5, "https://site.test/book")
        }
        #expect(match.people == expected.people && match.type == expected.type && match.status == expected.status)
        #expect(match.started == expected.started && match.summary == expected.summary && match.score == expected.score)
        #expect(match.track.remoteUrl == expected.url)
    }

    @Test(arguments: [(Service.mal, "id:42"), (.mal, "https://www.myanimelist.net/manga/42/Book"),
                      (.anilist, "id: 42"), (.anilist, "anilist.co/manga/42/Book"),
                      (.mangabaka, "id:42"), (.mangabaka, "https://mangabaka.org/42"), (.comick, "id:AAAAAAAq")])
    func searchByNumberOrPageFindsThatEntry(_ service: Service, _ query: String) async throws {
        let wire = Wire { _ in (Self.results(service, one: true), 200) }
        let matches = try await wire.api(service).search(query)
        #expect(matches.map(\.id) == [42])
        let call = try #require(wire.calls.first)
        switch service {
        case .mal: #expect(call.path == "/v2/manga/42")
        case .anilist: #expect(call.variables.number("id") == 42)
        case .mangabaka: #expect(call.path == "/v1/series/42")
        default: #expect(call.path.hasSuffix("/titles/AAAAAAAq"))
        }
    }

    @Test func comickSearchesAPageAddressAsWords() async throws {
        let wire = Wire { _ in (#"{"data":[]}"#, 200) }
        _ = try await wire.api(.comick).search("https://comick.dev/comic/book")
        #expect(wire.calls.first?.path.hasSuffix("/titles") == true)
        #expect(wire.calls.first?.query.contains("q=https") == true)
    }

    @Test func mySearchLooksThroughEveryPageOfTheList() async throws {
        let wire = Wire { call in
            if call.query.contains("offset=0") {
                return (#"{"data":[{"node":{"id":1,"title":"Other"}}],"paging":{"next":"more"}}"#, 200)
            }
            return (#"{"data":[{"node":{"id":2,"title":"The Book"}}],"paging":{}}"#, 200)
        }
        let matches = try await wire.api(.mal).search("my: book")
        #expect(matches.map(\.id) == [2])
        #expect(wire.calls.map(\.path) == ["/v2/users/@me/mangalist", "/v2/users/@me/mangalist"])
        #expect(wire.calls.last?.query.contains("offset=1") == true)
    }

    @Test func listedReadsTheWantedEntriesOfTheList() async throws {
        let wire = Wire { _ in
            (#"{"data":[{"node":{"id":42,"num_chapters":12},"list_status":{"status":"on_hold","num_chapters_read":4}},{"node":{"id":9},"list_status":{"status":"reading"}}]}"#, 200)
        }
        let found = try await wire.api(.mal).listed([Track(trackerId: 1, remoteId: 42, title: "Book")])
        #expect(Array(found.keys) == [42])
        #expect(found[42]?.status == 3 && found[42]?.lastChapterRead == 4 && found[42]?.totalChapters == 12)
    }

    @Test(arguments: [Service.anilist, .mangabaka, .comick])
    func onlyMyAnimeListReadsItsListAtOnce(_ service: Service) async throws {
        let wire = Wire { _ in ("{}", 200) }
        #expect(try await wire.api(service).listed([Track(trackerId: service.id, remoteId: 42, title: "Book")]).isEmpty)
        #expect(wire.calls.isEmpty)
    }

    private static func entry(_ service: Service, listed: Bool, _ call: Wire.Call) -> (String, Int) {
        switch service {
        case .mal:
            let mine = #","my_list_status":{"status":"reading","is_rereading":false,"score":7,"num_chapters_read":7,"start_date":"2026-03-01"}"#
            return (#"{"id":42,"num_chapters":12\#(listed ? mine : "")}"#, 200)
        case .anilist:
            let mine = #"{"id":51,"status":"CURRENT","progress":7,"private":true,"score":70,"startedAt":{"year":2026,"month":3,"day":1},"completedAt":{"year":null,"month":null,"day":null}}"#
            return (#"{"data":{"Media":{"id":42,"title":{"userPreferred":"Book"},"chapters":12,"mediaListEntry":\#(listed ? mine : "null")}}}"#, 200)
        case .mangabaka:
            if call.path.contains("/series/") { return (#"{"data":{"id":42,"title":"Book","total_chapters":"12"}}"#, 200) }
            let mine = #"{"data":{"state":"reading","progress_chapter":7,"rating":70,"is_private":true,"start_date":"2026-03-01"}}"#
            return listed ? (mine, 200) : ("{}", 404)
        default:
            return listed ? (#"{"data":{"status":1,"progress":{"number":"7"},"rating":7,"title":"Book"}}"#, 200) : ("{}", 404)
        }
    }

    @Test(arguments: Service.trackers)
    func findReadsAListedEntry(_ service: Service) async throws {
        let wire = Wire { Self.entry(service, listed: true, $0) }
        let (track, listed) = try await wire.api(service).find(Track(trackerId: service.id, remoteId: 42, title: "Old", status: 3))
        #expect(listed && track.status == 1 && track.lastChapterRead == 7)
        #expect(track.score == (service == .mal || service == .comick ? 7 : 70))
        #expect(track.startDate == (service.hasDates ? TrackDay.of(year: 2026, month: 3, day: 1) : 0))
        #expect(track.finishDate == 0 && track.private == service.hasPrivate)
        #expect(track.totalChapters == (service == .comick ? 0 : 12))
        #expect(track.libraryId == (service == .anilist ? 51 : nil))
    }

    @Test(arguments: Service.trackers)
    func findKeepsAnUnlistedEntryWithTheServiceCount(_ service: Service) async throws {
        let wire = Wire { Self.entry(service, listed: false, $0) }
        let old = Track(trackerId: service.id, remoteId: 42, title: "Book", lastChapterRead: 3, status: 3)
        let (track, listed) = try await wire.api(service).find(old)
        var expected = old
        if service != .comick { expected.totalChapters = 12 }
        #expect(!listed && track == expected)
    }

    private static func saved(_ service: Service, _ call: Wire.Call) -> (String, Int) {
        switch service {
        case .anilist: (#"{"data":{"SaveMediaListEntry":{"id":51}}}"#, 200)
        case .mangabaka: ("true", 200)
        default: ("{}", 200)
        }
    }

    @Test(arguments: Service.trackers)
    func saveSendsEveryField(_ service: Service) async throws {
        let wire = Wire { Self.saved(service, $0) }
        let track = Track(trackerId: service.id, remoteId: 42, title: "Book", lastChapterRead: 12.5, status: 2,
                          score: service == .mal || service == .comick ? 8 : 80,
                          startDate: TrackDay.of(year: 2026, month: 3, day: 1), finishDate: TrackDay.of(year: 2026, month: 4, day: 2),
                          private: true)
        let saved = try await wire.api(service).save(track)
        #expect(saved.lastChapterRead == (service.wholeChapters ? 12 : 12.5))
        #expect(wire.calls.count == 1)
        let call = try #require(wire.calls.first)
        switch service {
        case .mal:
            #expect(call.method == "PUT" && call.path == "/v2/manga/42/my_list_status")
            #expect(call.body == "finish_date=2026-04-02&is_rereading=false&num_chapters_read=12&score=8&start_date=2026-03-01&status=completed")
        case .anilist:
            let sent = call.variables
            #expect(sent.number("id") == 42 && sent.number("progress") == 12 && sent.number("score") == 80)
            #expect(sent.string("status") == "COMPLETED" && sent.flag("private"))
            #expect(sent.object("started").number("year") == 2026 && sent.object("started").number("month") == 3)
            #expect(sent.object("finished").number("month") == 4 && sent.object("finished").number("day") == 2)
            #expect(saved.libraryId == 51)
        case .mangabaka:
            #expect(call.method == "PUT" && call.path == "/v1/my/library/42")
            let body = call.json
            #expect(body.string("state") == "completed" && body.flag("is_private") && body.number("rating") == 80)
            #expect(body["progress_chapter"] as? Double == 12.5)
            #expect(body.string("start_date") == "2026-03-01" && body.string("finish_date") == "2026-04-02")
        default:
            #expect(call.method == "PATCH" && call.path.hasSuffix("/me/library/AAAAAAAq"))
            #expect(call.json.number("status") == 2 && call.json.number("rating") == 8)
            #expect(call.json.object("progress").string("number") == "12.5")
        }
    }

    @Test(arguments: [Service.mal, .anilist, .mangabaka])
    func saveClearsADate(_ service: Service) async throws {
        let wire = Wire { Self.saved(service, $0) }
        _ = try await wire.api(service).save(Track(trackerId: service.id, remoteId: 42, title: "Book"))
        let call = try #require(wire.calls.first)
        switch service {
        case .mal: #expect(call.body.contains("finish_date=&") && call.body.contains("start_date=&"))
        case .anilist:
            for key in ["started", "finished"] {
                let day = call.variables.object(key)
                #expect(day.count == 3 && day.values.allSatisfy { $0 is NSNull })
            }
        default: #expect(call.json["start_date"] is NSNull && call.json["finish_date"] is NSNull)
        }
    }

    @Test func rereadingGoesToMyAnimeListAsAFlag() async throws {
        let wire = Wire { _ in (#"{"status":"reading","is_rereading":true,"num_chapters_read":3}"#, 200) }
        let sent = try await wire.api(.mal).save(Track(trackerId: 1, remoteId: 42, title: "Book", lastChapterRead: 3, status: 7))
        #expect(wire.calls.first?.body.contains("is_rereading=true") == true)
        #expect(wire.calls.first?.body.contains("status=reading") == true)
        #expect(sent.status == 7)
    }

    @Test(arguments: [Service.mangabaka, .comick])
    func anEntryThatIsGoneIsAddedBack(_ service: Service) async throws {
        let wire = Wire { $0.method == "PUT" && service == .mangabaka || $0.method == "PATCH" ? ("{}", 404) : ("true", 200) }
        _ = try await wire.api(service).save(Track(trackerId: service.id, remoteId: 42, title: "Book", lastChapterRead: 4))
        #expect(wire.calls.map(\.method) == (service == .mangabaka ? ["PUT", "POST"] : ["PATCH", "PUT"]))
        let body = try #require(wire.calls.last).json
        #expect(!body.values.contains { $0 is NSNull })
        if service == .mangabaka { #expect(body["progress_chapter"] as? Double == 4 && body.string("state") == "reading") }
        else { #expect(body.number("status") == 1 && body.object("progress").string("number") == "4") }
    }

    @Test(arguments: Service.trackers)
    func deleteTakesTheEntryOffTheList(_ service: Service) async throws {
        let wire = Wire { call in
            guard service == .anilist else { return ("", 200) }
            if call.body.contains("DeleteMediaListEntry") { return (#"{"data":{"DeleteMediaListEntry":{"deleted":true}}}"#, 200) }
            return Self.entry(service, listed: true, call)
        }
        try await wire.api(service).delete(Track(trackerId: service.id, remoteId: 42, title: "Book"))
        let call = try #require(wire.calls.last)
        if service == .anilist { #expect(call.variables.number("id") == 51) }
        else {
            #expect(call.method == "DELETE")
            #expect(call.path.hasSuffix(service == .mal ? "/manga/42/my_list_status" : service == .comick ? "/me/library/AAAAAAAq" : "/my/library/42"))
        }
    }

    @Test(arguments: Service.trackers)
    func deletingAnEntryThatIsGoneWorks(_ service: Service) async throws {
        let wire = Wire { service == .anilist ? Self.entry(service, listed: false, $0) : ("{}", 404) }
        try await wire.api(service).delete(Track(trackerId: service.id, remoteId: 42, title: "Book"))
        #expect(wire.calls.count == 1)
    }

    @Test(arguments: [(401, "{}"), (400, #"{"message":"Invalid token"}"#)])
    func aRefusedSignInIsNotAskedAgainOverATransport(_ status: Int, _ body: String) async throws {
        let wire = Wire { _ in (body, status) }
        await #expect {
            _ = try await wire.api(.mal).find(Track(trackerId: Service.mal.id, remoteId: 42, title: "Book"))
        } throws: { error in
            if case TransferError.signIn = error { true } else { false }
        }
        #expect(wire.calls.count == 1)
    }

    @Test @MainActor func everyAccountActionIsCountedWhetherItFailsOrNot() async {
        let flow = SignIn()
        await flow.run(.drive) {}
        #expect(flow.runs == 1 && flow.error == nil && flow.failed == nil)
        await flow.run(.drive) { throw TransferError.signIn }
        #expect(flow.runs == 2 && flow.error != nil && flow.failed == .drive)
    }

    @Test func trackerIdentifiersRoundTrip() throws {
        for id: Int64 in [0, 42, 4_000_000_000, (1 << 48) - 1] {
            let encoded = try TrackerAPI.hid(id)
            #expect(TrackerAPI.remoteID(encoded) == id)
        }
        #expect(TrackerAPI.remoteID("bad") == nil)
        #expect(throws: TransferError.self) { try TrackerAPI.hid(1 << 48) }
    }
}
