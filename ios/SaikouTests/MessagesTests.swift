import Foundation
import SaikouRuntime
import Testing

/// The Codable types against the contract's JSON shapes.
struct MessagesTests {
    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(type, from: Data(json.utf8))
    }

    @Test func decodesAPageOfEntriesWithMemos() throws {
        let page = try decode(MangasPage.self, """
            {"mangas":[{"url":"/manga/1","title":"First","artist":"A","author":"B","description":"D","genre":"G","status":1,
            "thumbnailUrl":"https://example.org/x.jpg","updateStrategy":"ALWAYS_UPDATE","initialized":true,
            "memo":{"mdId":"b0b7","n":9007199254740993,"f":1.5,"list":[true,null]},"unknown":1},
            {"url":"/manga/2","title":"Second","status":0,"updateStrategy":"ALWAYS_UPDATE","initialized":false,"memo":{}}],
            "hasNextPage":true}
            """)
        #expect(page.mangas.count == 2)
        #expect(page.hasNextPage)
        let first = page.mangas[0]
        #expect(first.memo["n"] == .int(9_007_199_254_740_993))
        #expect(first.memo["f"] == .double(1.5))
        #expect(first.memo["list"] == .array([.bool(true), .null]))
        #expect(page.mangas[1].artist == nil)
        // An entry goes back to the host as it came.
        let again = try JSONDecoder().decode(Manga.self, from: JSONEncoder().encode(first))
        #expect(again == first)
    }

    @Test func roundTripsFilters() throws {
        let json = """
            [{"type":"header","name":"Note"},{"type":"separator","name":""},
            {"type":"select","name":"Status","values":["Any","Ongoing"],"state":1},{"type":"text","name":"Author","state":"Oda"},
            {"type":"checkbox","name":"Adult","state":false},{"type":"tristate","name":"Action","state":2},
            {"type":"group","name":"Genres","state":[{"type":"tristate","name":"Romance","state":1},{"type":"checkbox","name":"Official","state":true}]},
            {"type":"sort","name":"Order","values":["Latest","Popular"],"state":{"index":1,"ascending":true}},
            {"type":"sort","name":"Unsorted","values":["A"]}]
            """
        let filters = try decode([Filter].self, json)
        #expect(filters.count == 9)
        #expect(filters[2] == .select(name: "Status", values: ["Any", "Ongoing"], state: 1))
        #expect(filters[6] == .group(name: "Genres", state: [.tristate(name: "Romance", state: 1), .checkbox(name: "Official", state: true)]))
        #expect(filters[7] == .sort(name: "Order", values: ["Latest", "Popular"], state: SortSelection(index: 1, ascending: true)))
        #expect(filters[8] == .sort(name: "Unsorted", values: ["A"], state: nil))
        #expect(try JSONDecoder().decode([Filter].self, from: JSONEncoder().encode(filters)) == filters)
    }

    @Test func decodesAnInstalledExtension() throws {
        let installed = try decode([InstalledExtension].self, """
            [{"pkgName":"com.example.extension.all.sample","name":"Sample","versionName":"1.4.26","versionCode":26,
            "libVersion":"1.4","lang":"all","contentWarning":"SAFE","repoIndexUrl":"https://example.org/repo.json",
            "signatureHash":"5887aee6","isTrusted":true,"hasUpdate":false,"isObsolete":false,"iconPath":"/data/icons/x.png",
            "sources":[{"id":"7266875667263635239","name":"Sample (1)","lang":"all","pkgName":"com.example.extension.all.sample",
            "supportsLatest":true,"isConfigurable":true,"contentWarning":"SAFE","versionId":1}]}]
            """)
        #expect(installed.first?.sources.first?.id == "7266875667263635239")
        #expect(installed.first?.isTrusted == true)
    }

    @Test func decodesEvents() throws {
        let progress = try decode(HostEvent.self, """
            {"event":"ext.progress","data":{"jobId":"job-1","pkgName":"p","phase":"CONVERT","fraction":0.5}}
            """)
        #expect(progress == .extensionProgress(try decode(ExtensionProgress.self, #"{"jobId":"job-1","pkgName":"p","phase":"CONVERT","fraction":0.5}"#)))
        let toast = try decode(HostEvent.self, #"{"event":"host.toast","data":{"text":"Hello","long":true}}"#)
        #expect(toast == .toast(try decode(HostToast.self, #"{"text":"Hello","long":true}"#)))
        let other = try decode(HostEvent.self, #"{"event":"net.challengeRequired","data":{"challengeId":"c1"}}"#)
        #expect(other == .other(name: "net.challengeRequired", data: .object(["challengeId": .string("c1")])))
    }

    @Test func decodesAnRPCError() throws {
        let error = try decode(HostError.self, """
            {"code":"CLOUDFLARE","message":"Blocked by Cloudflare: timeout","retryable":true,"httpStatus":403,
            "url":"https://example.org/x","sourceId":"7266875667263635239"}
            """)
        #expect(error.code == .cloudflare)
        #expect(error.retryable)
        #expect(error.httpStatus == 403)
        let unknown = try decode(HostError.self, #"{"code":"SOMETHING_NEW","message":"m"}"#)
        #expect(unknown.code.rawValue == "SOMETHING_NEW")
        #expect(!unknown.retryable)
    }
}
