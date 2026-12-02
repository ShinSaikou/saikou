import Foundation
import Synchronization
import os

/// Serves the extension host's HTTP requests with URLSession.
///
/// The host's OkHttp owns redirects, cookies, caching and authentication, so URLSession does none of
/// them: it makes exactly the request the host describes and hands back exactly what came back,
/// body decoded. The rules, from the runtime spike:
/// - redirects are never followed (OkHttp follows them, so every hop gets the cookie jar);
/// - no cookies, no URLCache, no credential storage;
/// - headers URLSession owns are dropped from requests, and so is Accept-Encoding (extensions that
///   copy a browser's headers ask for zstd, which URLSession can't decode);
/// - Content-Encoding and Content-Length are dropped from responses (the body is already decoded);
/// - joined Set-Cookie values are split again;
/// - the status phrase is the standard English one, and failures map to the host's error codes;
/// - a request the host no longer needs (`fetchCancel`) is cancelled.
public final class HostNetwork: Sendable {
    /// Hands a fetch result to the host: the fetch id, the result's JSON and the raw body.
    typealias Deliver = @Sendable (_ id: Int64, _ meta: Data, _ body: Data?) -> Void

    private let session: URLSession
    private let deliver: Deliver
    /// The task serving each fetch id, so a cancel can find it. Added before resume, removed when the
    /// task completes.
    private let tasks = Mutex<[Int64: URLSessionDataTask]>([:])
    private let probe = Mutex<Probe>(Probe())
    private static let log = Logger(subsystem: "com.shinsaikou", category: "network")

    init(deliver: @escaping Deliver) {
        self.deliver = deliver
        session = Self.makeSession()
    }

    static func makeSession() -> URLSession {
        // An ephemeral session still caches responses in memory, and every image would stay there.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCredentialStorage = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpMaximumConnectionsPerHost = 6
        return URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }

    // MARK: - Requests

    /// The host's request `id`: `meta` is the `net.fetch` JSON without its body.
    func fetch(id: Int64, meta: Data, body: Data?) {
        guard let described = try? JSONDecoder().decode(FetchRequest.self, from: meta), let url = URL(string: described.url) else {
            let failure = HostError(code: .network, message: "The app could not read the request's URL")
            deliver(id, Self.resultJSON(FetchResult(id: String(id), error: failure)), nil)
            return
        }
        var request = URLRequest(url: url)
        request.httpMethod = described.method ?? "GET"
        request.httpShouldHandleCookies = false
        if let timeout = described.timeoutMillis, timeout > 0 {
            request.timeoutInterval = Double(timeout) / 1000
        }
        for (name, value) in Self.requestHeaders(described.headers) {
            request.addValue(value, forHTTPHeaderField: name)
        }
        request.httpBody = body
        let replyId = described.id ?? String(id)
        let task = session.dataTask(with: request) { [self] data, response, error in
            tasks.withLock { _ = $0.removeValue(forKey: id) }
            let result: FetchResult
            var answer: Data?
            if let error {
                result = FetchResult(id: replyId, error: Self.fetchError(error))
                if Self.isCancellation(error) {
                    probe.withLock { if $0.held?.id == id { $0.held?.endedCancelled = true } }
                }
            } else if let http = response as? HTTPURLResponse {
                result = FetchResult(id: replyId, code: http.statusCode, message: Self.reasonPhrase(http.statusCode),
                                     headers: Self.responseHeaders(http))
                answer = data.flatMap { $0.isEmpty ? nil : $0 }
            } else {
                result = FetchResult(id: replyId, error: HostError(code: .network, message: "The server's answer was not HTTP"))
            }
            deliver(id, Self.resultJSON(result), answer)
        }
        tasks.withLock { $0[id] = task }
        if let delay = takeHold(id: id, url: url) {
            // Test only: a cancelled task stays cancelled, so this resume is then a no-op.
            DispatchQueue.global().asyncAfter(deadline: .now() + delay) { task.resume() }
        } else {
            task.resume()
        }
    }

    /// The host no longer needs fetch `id`: stop its request. Its completion still answers the host,
    /// with CANCELLED, which the host then ignores.
    func cancel(id: Int64) {
        let task = tasks.withLock { $0[id] }
        task?.cancel()
        probe.withLock { if $0.held?.id == id { $0.held?.cancelRequested = true } }
        if task == nil { Self.log.debug("fetch \(id) cancelled after it finished") }
    }

    // MARK: - Rules

    /// Header names URLSession owns (setting them is undefined behaviour), plus Accept-Encoding: left
    /// alone, URLSession asks only for what it decodes (gzip, deflate, br).
    static let droppedRequestHeaders: Set<String> = ["host", "connection", "content-length", "keep-alive", "proxy-connection", "upgrade",
                                                     "accept-encoding"]

    /// The request's headers as URLSession should get them: the dropped names removed, malformed
    /// pairs skipped, and several Cookie headers folded into one with "; " (a comma would join them
    /// into one cookie).
    @_spi(Testing) public static func requestHeaders(_ pairs: [[String]]) -> [(name: String, value: String)] {
        var headers: [(name: String, value: String)] = []
        var cookies: [String] = []
        var cookieName = "Cookie"
        for pair in pairs {
            guard pair.count == 2 else { continue }
            let lower = pair[0].lowercased()
            if droppedRequestHeaders.contains(lower) { continue }
            if lower == "cookie" {
                if cookies.isEmpty { cookieName = pair[0] }
                cookies.append(pair[1])
            } else {
                headers.append((pair[0], pair[1]))
            }
        }
        if !cookies.isEmpty { headers.append((cookieName, cookies.joined(separator: "; "))) }
        return headers
    }

    /// The response's headers for the host: Content-Encoding and Content-Length dropped, Set-Cookie
    /// split back into one header per cookie.
    @_spi(Testing) public static func responseHeaders(_ response: HTTPURLResponse) -> [[String]] {
        var headers: [[String]] = []
        for (key, value) in response.allHeaderFields {
            guard let name = key as? String, let value = value as? String else { continue }
            switch name.lowercased() {
            case "content-encoding", "content-length":
                continue
            case "set-cookie":
                headers += splitSetCookie(value).map { [name, $0] }
            default:
                headers.append([name, value])
            }
        }
        return headers
    }

    /// HTTPURLResponse joins repeated headers with ", ". A Set-Cookie value can hold ", " inside an
    /// Expires date, so the joined text is split only where the next part starts a new name=value.
    @_spi(Testing) public static func splitSetCookie(_ joined: String) -> [String] {
        let boundary = #/, (?=[^ ;,=]+=)/#
        return joined.split(separator: boundary, omittingEmptySubsequences: false).map(String.init)
    }

    /// The status line's reason phrase, as OkHttp would report it. URLSession doesn't expose the
    /// server's phrase, and `localizedString(forStatusCode:)` is a localized description ("no error"
    /// for 200), so common codes get their standard English phrase and the rest an empty one, which
    /// is what OkHttp itself reports over HTTP/2.
    @_spi(Testing) public static func reasonPhrase(_ code: Int) -> String {
        switch code {
        case 200: "OK"
        case 201: "Created"
        case 204: "No Content"
        case 206: "Partial Content"
        case 301: "Moved Permanently"
        case 302: "Found"
        case 303: "See Other"
        case 304: "Not Modified"
        case 307: "Temporary Redirect"
        case 308: "Permanent Redirect"
        case 400: "Bad Request"
        case 401: "Unauthorized"
        case 403: "Forbidden"
        case 404: "Not Found"
        case 405: "Method Not Allowed"
        case 408: "Request Timeout"
        case 409: "Conflict"
        case 410: "Gone"
        case 429: "Too Many Requests"
        case 500: "Internal Server Error"
        case 502: "Bad Gateway"
        case 503: "Service Unavailable"
        case 504: "Gateway Timeout"
        default: ""
        }
    }

    /// The fetch result's `error` for a failed task. The host turns the code into its exception:
    /// TIMEOUT into SocketTimeoutException, CANCELLED into IOException("Canceled"), anything else
    /// into IOException(message). `retryable` says whether the same request could succeed later.
    @_spi(Testing) public static func fetchError(_ error: any Error) -> HostError {
        let error = error as NSError
        var code = ErrorCode.network
        // Bad URL, TLS and certificate errors, ATS, decoding errors, a bad server response.
        var retryable = false
        if error.domain == NSURLErrorDomain {
            switch error.code {
            case NSURLErrorTimedOut:
                code = .timeout
                retryable = true
            case NSURLErrorCancelled:
                code = .cancelled
            case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost, NSURLErrorCannotConnectToHost,
                 NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed, NSURLErrorInternationalRoamingOff, NSURLErrorCallIsActive,
                 NSURLErrorDataNotAllowed:
                // The connection, not the request.
                retryable = true
            default:
                break
            }
        }
        return HostError(code: code, message: error.localizedDescription, retryable: retryable)
    }

    static func isCancellation(_ error: any Error) -> Bool {
        let error = error as NSError
        return error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled
    }

    static func resultJSON(_ result: FetchResult) -> Data {
        (try? JSONEncoder().encode(result)) ?? Data(#"{"id":"\#(result.id)","code":0,"message":"","headers":[]}"#.utf8)
    }

    // MARK: - Test hooks

    /// What happened to the fetch held back by `holdNextFetch`.
    @_spi(Testing) public struct HeldFetch: Sendable {
        public var id: Int64
        public var url: URL
        /// The host called fetchCancel for it.
        public var cancelRequested = false
        /// Its URLSession task ended with NSURLErrorCancelled.
        public var endedCancelled = false
    }

    struct Probe {
        var holdNext: Double?
        var held: HeldFetch?
    }

    /// Test only: the next request starts `seconds` late, so a test can cancel it in flight.
    @_spi(Testing) public func holdNextFetch(seconds: Double) {
        probe.withLock { $0 = Probe(holdNext: seconds, held: nil) }
    }

    /// Test only: the fetch `holdNextFetch` held back, once there is one.
    @_spi(Testing) public var heldFetch: HeldFetch? {
        probe.withLock { $0.held }
    }

    private func takeHold(id: Int64, url: URL) -> Double? {
        probe.withLock { probe in
            guard let delay = probe.holdNext else { return nil }
            probe.holdNext = nil
            probe.held = HeldFetch(id: id, url: url)
            return delay
        }
    }
}

/// The host's `net.fetch` metadata (the body travels separately).
struct FetchRequest: Decodable {
    var id: String?
    var url: String
    var method: String?
    var headers: [[String]]
    var timeoutMillis: Int64?
}

/// The app's answer (`net.fetchResult` without the body).
struct FetchResult: Encodable {
    var id: String
    var code = 0
    var message = ""
    var headers: [[String]] = []
    var error: HostError?
}

/// Never follows a redirect: the 3xx goes back to the host, whose OkHttp follows it.
private final class NoRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        nil
    }
}
