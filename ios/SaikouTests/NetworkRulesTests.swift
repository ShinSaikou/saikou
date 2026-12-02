import Foundation
@_spi(Testing) import SaikouRuntime
import Testing

/// The URLSession rules for extension HTTP, without the VM.
struct NetworkRulesTests {
    @Test func dropsHeadersURLSessionOwnsAndAcceptEncoding() {
        let headers = HostNetwork.requestHeaders([
            ["Host", "example.org"], ["Connection", "keep-alive"], ["Content-Length", "12"], ["Keep-Alive", "timeout=5"],
            ["Proxy-Connection", "keep-alive"], ["Upgrade", "h2c"], ["accept-encoding", "gzip, deflate, br, zstd"],
            ["User-Agent", "UA/1"], ["Referer", "https://example.org/"],
        ])
        #expect(headers.map(\.name) == ["User-Agent", "Referer"])
        #expect(headers.map(\.value) == ["UA/1", "https://example.org/"])
    }

    @Test func foldsCookieHeadersIntoOne() {
        let headers = HostNetwork.requestHeaders([["Cookie", "a=1"], ["User-Agent", "UA/1"], ["cookie", "b=2"]])
        #expect(headers.count == 2)
        #expect(headers.last?.name == "Cookie")
        #expect(headers.last?.value == "a=1; b=2")
    }

    @Test func skipsMalformedHeaderPairs() {
        let headers = HostNetwork.requestHeaders([["X-One"], ["X-Two", "2", "extra"], ["X-Three", "3"]])
        #expect(headers.map(\.name) == ["X-Three"])
    }

    @Test func keepsAnExpiresDateInOneCookie() {
        let joined = "id=a3fWa; Expires=Wed, 21 Oct 2026 07:28:00 GMT; Path=/"
        #expect(HostNetwork.splitSetCookie(joined) == [joined])
    }

    @Test func splitsSeveralCookies() {
        let joined = "id=a3fWa; Expires=Wed, 21 Oct 2026 07:28:00 GMT; Secure, cf_clearance=x; Path=/, lang=en"
        #expect(HostNetwork.splitSetCookie(joined) == [
            "id=a3fWa; Expires=Wed, 21 Oct 2026 07:28:00 GMT; Secure",
            "cf_clearance=x; Path=/",
            "lang=en",
        ])
    }

    @Test func stripsEncodingAndLengthAndSplitsCookiesInResponses() throws {
        let response = try #require(HTTPURLResponse(
            url: URL(string: "https://example.org/")!, statusCode: 200, httpVersion: "HTTP/1.1",
            headerFields: [
                "Content-Type": "text/html",
                "Content-Encoding": "br",
                "Content-Length": "120",
                "Set-Cookie": "a=1; Path=/, b=2; Expires=Thu, 01 Jan 2027 00:00:00 GMT",
            ]))
        let headers = HostNetwork.responseHeaders(response)
        let names = Set(headers.map { $0[0].lowercased() })
        #expect(!names.contains("content-encoding"))
        #expect(!names.contains("content-length"))
        #expect(headers.contains(["Content-Type", "text/html"]))
        let cookies = headers.filter { $0[0].lowercased() == "set-cookie" }.map { $0[1] }
        #expect(cookies == ["a=1; Path=/", "b=2; Expires=Thu, 01 Jan 2027 00:00:00 GMT"])
    }

    @Test(arguments: [
        (NSURLErrorTimedOut, "TIMEOUT", true),
        (NSURLErrorCancelled, "CANCELLED", false),
        (NSURLErrorNotConnectedToInternet, "NETWORK", true),
        (NSURLErrorNetworkConnectionLost, "NETWORK", true),
        (NSURLErrorCannotConnectToHost, "NETWORK", true),
        (NSURLErrorCannotFindHost, "NETWORK", true),
        (NSURLErrorDNSLookupFailed, "NETWORK", true),
        (NSURLErrorSecureConnectionFailed, "NETWORK", false),
        (NSURLErrorServerCertificateUntrusted, "NETWORK", false),
        (NSURLErrorBadServerResponse, "NETWORK", false),
        (NSURLErrorAppTransportSecurityRequiresSecureConnection, "NETWORK", false),
    ])
    func mapsURLErrors(code: Int, expected: String, retryable: Bool) {
        let error = HostNetwork.fetchError(NSError(domain: NSURLErrorDomain, code: code))
        #expect(error.code.rawValue == expected)
        #expect(error.retryable == retryable)
        #expect(!error.message.isEmpty)
    }

    @Test func mapsOtherErrorsToNetwork() {
        let error = HostNetwork.fetchError(NSError(domain: NSPOSIXErrorDomain, code: Int(ECONNRESET)))
        #expect(error.code == .network)
        #expect(!error.retryable)
    }

    @Test func usesEnglishStatusPhrases() {
        #expect(HostNetwork.reasonPhrase(200) == "OK")
        #expect(HostNetwork.reasonPhrase(302) == "Found")
        #expect(HostNetwork.reasonPhrase(404) == "Not Found")
        #expect(HostNetwork.reasonPhrase(429) == "Too Many Requests")
        #expect(HostNetwork.reasonPhrase(503) == "Service Unavailable")
        #expect(HostNetwork.reasonPhrase(299) == "")
        #expect(HostNetwork.reasonPhrase(418) == "")
    }
}
