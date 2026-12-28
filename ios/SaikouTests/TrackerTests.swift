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

    @Test(arguments: Service.trackers)
    func searchRefreshAndUpdate(_ service: Service) async throws {
        let api = TrackerAPI(service: service) { url, method, data in
            let bytes = data ?? Data()
            let text = String(decoding: bytes, as: UTF8.self)
            let response: String
            switch service {
            case .mal:
                if method == "PUT" {
                    #expect(text.contains("num_chapters_read=12"))
                    #expect(text.contains("status=completed"))
                    response = "{}"
                } else if url.path.hasSuffix("/42") {
                    response = #"{"id":42,"my_list_status":{"status":"reading","num_chapters_read":7}}"#
                } else { response = #"{"data":[{"node":{"id":42,"title":"Book"}}]}"# }
            case .anilist:
                if text.contains("mutation") {
                    let variables = try jsonObject(bytes).object("variables")
                    #expect(variables.number("progress") == 12 && variables.string("status") == "COMPLETED")
                    response = #"{"data":{"SaveMediaListEntry":{"id":51}}}"#
                } else if text.contains("mediaListEntry") {
                    response = #"{"data":{"Media":{"id":42,"mediaListEntry":{"id":51,"progress":7,"status":"CURRENT"}}}}"#
                } else {
                    response = #"{"data":{"Page":{"media":[{"id":42,"title":{"romaji":"Book"}}]}}}"#
                }
            case .mangabaka:
                if method == "PUT" {
                    let payload = try jsonObject(bytes)
                    #expect(payload.flag("is_private") && payload.string("state") == "completed")
                    #expect(payload["progress_chapter"] as? Double == 12.5)
                    #expect(payload.string("start_date") == "2026-03-01")
                    response = "true"
                } else if url.path.hasSuffix("/42") {
                    response = #"{"data":{"state":"reading","is_private":true,"start_date":"2026-03-01","progress_chapter":7}}"#
                } else { response = #"{"data":[{"id":42,"title":"Book"}]}"# }
            case .comick:
                if method == "PATCH" {
                    let payload = try jsonObject(bytes)
                    #expect(payload.number("status") == 2 && payload.object("progress").string("number") == "12.5")
                    response = "{}"
                } else if url.path.hasSuffix("/AAAAAAAq") {
                    response = #"{"data":{"status":1,"progress":{"number":"7"}}}"#
                } else { response = #"{"data":[{"hid":"AAAAAAAq","title":"Book"}]}"# }
            case .drive: throw TransferError.invalid
            }
            return (Data(response.utf8), 200)
        }
        let matches = try await api.search("Book")
        let match = try #require(matches.first)
        #expect(match.title == "Book" && match.remoteId == 42)
        let entry = try await api.lookup(match)
        var track = try #require(entry)
        #expect(track.lastChapterRead == 7 && track.status == 1)
        track.lastChapterRead = 12.5
        track.status = 2
        let sent = try await api.save(track, adding: false)
        #expect(sent.lastChapterRead == (service.wholeChapters ? 12 : 12.5))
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
