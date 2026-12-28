import Foundation

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

enum HTTP {
    static let session = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)

    static func send(_ method: String, _ url: URL, authorization: String? = nil, body: Data? = nil,
                     type: String? = nil, headers: [String: String] = [:], allow: Set<Int> = []) async throws -> (Data, Int) {
        guard url.scheme == "https" else { throw TransferError.address }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = method
        request.httpBody = body
        request.setValue(authorization, forHTTPHeaderField: "Authorization")
        request.setValue(type, forHTTPHeaderField: "Content-Type")
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        let (bytes, response) = try await session.data(for: request)
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw TransferError.invalid }
        guard (200...299).contains(status) || allow.contains(status) else { throw TransferError.server(status) }
        return (bytes, status)
    }

    static func form(_ fields: [String: String]) -> String {
        let safe = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return fields.sorted { $0.key < $1.key }.map {
            $0.key + "=" + ($0.value.addingPercentEncoding(withAllowedCharacters: safe) ?? "")
        }.joined(separator: "&")
    }

    static func url(_ base: String, _ query: [String: String] = [:]) throws -> URL {
        guard let url = URL(string: base + (query.isEmpty ? "" : "?" + form(query))) else { throw TransferError.address }
        return url
    }
}

private final class DAVListing: NSObject, XMLParserDelegate {
    var hrefs: [String] = []
    private var current: String?

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String]) {
        if elementName == "href" { current = "" }
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) { current?.append(string) }
    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        if elementName == "href", let current {
            hrefs.append(current.trimmingCharacters(in: .whitespacesAndNewlines))
            self.current = nil
        }
    }

    static func children(_ data: Data, of folder: URL) throws -> Set<String> {
        let delegate = DAVListing()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        guard parser.parse(), !delegate.hrefs.isEmpty else { throw TransferError.invalid }
        let prefix = folder.pathComponents
        return Set(delegate.hrefs.compactMap { href in
            guard let url = URL(string: href, relativeTo: folder)?.absoluteURL, url.host == folder.host,
                  url.pathComponents.dropLast().elementsEqual(prefix),
                  url.lastPathComponent.wholeMatch(of: /[a-zA-Z0-9-][a-zA-Z0-9.-]*/) != nil else { return nil }
            return url.lastPathComponent
        })
    }
}

actor WebDAVStore: SyncStore {
    let base: URL
    private let auth: String
    private var folders: Set<String> = []

    init(address: String, username: String, password: String) throws {
        guard let url = URL(string: address), url.scheme == "https", url.host != nil, url.user == nil,
              url.password == nil, url.query == nil, url.fragment == nil, !username.contains(":") else {
            throw TransferError.address
        }
        base = url
        auth = "Basic " + Data("\(username):\(password)".utf8).base64EncodedString()
    }

    func list() async throws -> Set<String> {
        var queue = [SyncRun.root]
        var result: Set<String> = []
        while let path = queue.popLast() {
            let folder = base.appending(path: path, directoryHint: .isDirectory)
            let (bytes, code) = try await HTTP.send("PROPFIND", folder, authorization: auth,
                body: Data(#"<propfind xmlns="DAV:"><prop><resourcetype/></prop></propfind>"#.utf8),
                type: "application/xml", headers: ["Depth": "1"], allow: [404])
            if code == 404 && path == SyncRun.root { return [] }
            guard code == 207 else { throw TransferError.server(code) }
            for child in try DAVListing.children(bytes, of: folder) {
                let name = path + child
                if name == SyncRun.root + "devices" ||
                    name.wholeMatch(of: /saikou-sync\/v1\/devices\/[a-zA-Z0-9-]+(\/full-[a-zA-Z0-9-]+)?/) != nil {
                    queue.append(name + "/")
                } else { result.insert(name) }
            }
        }
        return result
    }

    func get(_ path: String) async throws -> Data {
        try await HTTP.send("GET", base.appending(path: path), authorization: auth).0
    }

    func put(_ path: String, data: Data) async throws {
        var prefix = ""
        for part in path.split(separator: "/").dropLast() {
            prefix += part + "/"
            if folders.contains(prefix) { continue }
            _ = try await HTTP.send("MKCOL", base.appending(path: prefix), authorization: auth, allow: [405])
            folders.insert(prefix)
        }
        _ = try await HTTP.send("PUT", base.appending(path: path), authorization: auth, body: data,
                                type: "application/octet-stream", headers: ["If-None-Match": "*"])
    }
}

actor DriveStore: SyncStore {
    private let endpoint = "https://www.googleapis.com/drive/v3/"
    private var ids: [String: String] = [:]

    private func request(_ url: URL, body: Data? = nil, type: String? = nil) async throws -> Data {
        let token = try await Accounts.shared.token(.drive)
        return try await HTTP.send(body == nil ? "GET" : "POST", url, authorization: "Bearer " + token,
                                   body: body, type: type).0
    }

    func identity() async throws -> String {
        let data = try await request(HTTP.url(endpoint + "about", ["fields": "user(permissionId)"]))
        guard let id = try jsonObject(data).object("user").string("permissionId") else { throw TransferError.invalid }
        return id
    }

    func list() async throws -> Set<String> {
        var query = ["spaces": "appDataFolder", "q": "trashed = false", "pageSize": "1000",
                     "fields": "nextPageToken,files(id,name,createdTime)"]
        var newest: [String: String] = [:]
        ids.removeAll()
        repeat {
            let data = try await request(HTTP.url(endpoint + "files", query))
            let page = try jsonObject(data)
            guard let files = page["files"] as? [Object] else { throw TransferError.invalid }
            for file in files {
                guard let name = file.string("name"), name.hasPrefix(SyncRun.root),
                      let id = file.string("id"), let time = file.string("createdTime") else { continue }
                if time + id > newest[name, default: ""] {
                    newest[name] = time + id
                    ids[name] = id
                }
            }
            query["pageToken"] = page.string("nextPageToken")
        } while query["pageToken"] != nil
        return Set(ids.keys)
    }

    func get(_ path: String) async throws -> Data {
        guard let id = ids[path] else { throw TransferError.gap }
        return try await request(HTTP.url(endpoint + "files/" + id, ["alt": "media"]))
    }

    func put(_ path: String, data: Data) async throws {
        guard ids[path] == nil else { throw TransferError.busy }
        let boundary = UUID().uuidString
        var body = Data("--\(boundary)\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n".utf8)
        body.append(try jsonBytes(["name": path, "parents": ["appDataFolder"]]))
        body.append(Data("\r\n--\(boundary)\r\nContent-Type: application/octet-stream\r\n\r\n".utf8))
        body.append(data)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        let url = try HTTP.url("https://www.googleapis.com/upload/drive/v3/files", ["uploadType": "multipart", "fields": "id"])
        let result = try await request(url, body: body, type: "multipart/related; boundary=" + boundary)
        guard let id = try jsonObject(result).string("id") else { throw TransferError.invalid }
        ids[path] = id
    }
}
