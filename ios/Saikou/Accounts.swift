import CryptoKit
import Foundation
import Security

enum Vault {
    private static func query(_ name: String) -> Object {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.shinsaikou.accounts",
         kSecAttrAccount as String: name]
    }

    static func read(_ name: String) -> Data? {
        var request = query(name)
        request[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &item) == errSecSuccess else { return nil }
        return item as? Data
    }

    static func save(_ name: String, _ data: Data?) throws {
        var request = query(name)
        let status: OSStatus
        if let data {
            let change: Object = [kSecValueData as String: data,
                                  kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
            let updated = SecItemUpdate(request as CFDictionary, change as CFDictionary)
            if updated == errSecItemNotFound {
                request.merge(change) { _, rhs in rhs }
                status = SecItemAdd(request as CFDictionary, nil)
            } else { status = updated }
        } else {
            status = SecItemDelete(request as CFDictionary)
            if status == errSecItemNotFound { return }
        }
        if status != errSecSuccess { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }
}

enum Service: Int, CaseIterable, Identifiable, Sendable {
    case drive = 0, mal = 1, anilist = 2, mangabaka = 11, comick = 12
    static let trackers = allCases.filter { $0 != .drive }
    var id: Int { rawValue }
    var key: String { "oauth.\(rawValue)" }
    var name: String {
        switch self {
        case .drive: "Google Drive"
        case .mal: "MyAnimeList"
        case .anilist: "AniList"
        case .mangabaka: "MangaBaka"
        case .comick: "Comick"
        }
    }

    var endpoint: String {
        switch self {
        case .drive: "https://accounts.google.com/o/oauth2/v2/auth"
        case .mal: "https://myanimelist.net/v1/oauth2/authorize"
        case .anilist: "https://anilist.co/api/v2/oauth/authorize"
        case .mangabaka: "https://mangabaka.org/auth/oauth2/authorize"
        case .comick: "https://comick.dev/api/auth/oauth2/authorize"
        }
    }
    var tokenURL: String {
        self == .drive ? "https://oauth2.googleapis.com/token" : String(endpoint.dropLast("authorize".count)) + "token"
    }
    static let callback = "http://127.0.0.1:18796/callback"
    static let resource = "https://api.comick.dev/integrations/v1"
    private static let clients: [String: String] = {
        guard let url = Bundle.main.url(forResource: "PersonalClients", withExtension: "plist"),
              let data = try? Data(contentsOf: url) else { return [:] }
        return (try? PropertyListDecoder().decode([String: String].self, from: data)) ?? [:]
    }()
    var clientID: String {
        UserDefaults.standard.string(forKey: key + ".client") ?? Self.clients["\(self)"] ?? ""
    }
    var secret: String? { self == .drive ? Self.clients["secret"] : nil }
    var connected: Bool { Vault.read(key) != nil }
    var automatic: Bool { UserDefaults.standard.bool(forKey: key + ".auto") }
}

struct Login: Sendable {
    let service: Service
    let client: String
    let state = UUID().uuidString
    let verifier = UUID().uuidString + UUID().uuidString

    func address() throws -> URL {
        guard !client.isEmpty else { throw TransferError.missingClient }
        var query = ["client_id": client, "state": state, "response_type": "code", "redirect_uri": Service.callback]
        let hash = Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        query["code_challenge"] = service == .mal ? verifier : hash
        query["code_challenge_method"] = service == .mal ? "plain" : "S256"
        switch service {
        case .drive:
            query["scope"] = "https://www.googleapis.com/auth/drive.appdata"
            query["access_type"] = "offline"
            query["prompt"] = "consent"
        case .anilist: query = ["client_id": client, "state": state, "response_type": "token"]
        case .comick:
            query["scope"] = "library:read library:write offline_access"
            query["resource"] = Service.resource
        case .mangabaka: query["scope"] = "openid profile library.read library.write offline_access"
        case .mal: break
        }
        return try HTTP.url(service.endpoint, query)
    }
}

actor Accounts {
    static let shared = Accounts()
    private struct Grant: Codable, Sendable {
        let access: String
        var refresh: String?
        var expires: Date?
        var client: String?
    }
    private var refreshing: [Service: Task<Grant, Error>] = [:]

    func signOut(_ service: Service) throws {
        refreshing.removeValue(forKey: service)?.cancel()
        try Vault.save(service.key, nil)
        UserDefaults.standard.set(false, forKey: service.key + ".auto")
    }

    func connect(_ login: Login, response: [String: String]) async throws {
        guard response["state"] == login.state else { throw TransferError.signIn }
        let grant: Grant
        if login.service == .anilist {
            guard let access = response["access_token"], !access.isEmpty else { throw TransferError.signIn }
            grant = Grant(access: access, expires: response["expires_in"].flatMap(Double.init).map { Date.now.addingTimeInterval($0) })
        } else {
            guard let code = response["code"], !code.isEmpty else { throw TransferError.signIn }
            grant = try await Self.exchange(login.service, ["grant_type": "authorization_code", "code": code,
                "client_id": login.client, "code_verifier": login.verifier, "redirect_uri": Service.callback])
        }
        try Vault.save(login.service.key, JSONEncoder().encode(grant))
    }

    func useToken(_ access: String, for service: Service) throws {
        guard !access.isEmpty, !access.contains(where: \.isWhitespace) else { throw TransferError.signIn }
        try Vault.save(service.key, JSONEncoder().encode(Grant(access: access)))
    }

    func token(_ service: Service) async throws -> String {
        guard let data = Vault.read(service.key), let grant = try? JSONDecoder().decode(Grant.self, from: data) else {
            throw TransferError.signIn
        }
        guard let date = grant.expires, date.timeIntervalSinceNow < 60 else { return grant.access }
        guard let refresh = grant.refresh, let client = grant.client else { throw TransferError.signIn }
        if let task = refreshing[service] { return try await task.value.access }
        let task = Task {
            let updated = try await Self.exchange(service, ["grant_type": "refresh_token", "refresh_token": refresh, "client_id": client])
            try Task.checkCancellation()
            try Vault.save(service.key, JSONEncoder().encode(updated))
            return updated
        }
        refreshing[service] = task
        defer { refreshing[service] = nil }
        return try await task.value.access
    }

    private static func exchange(_ service: Service, _ input: [String: String]) async throws -> Grant {
        var fields = input
        fields["client_secret"] = service.secret
        if service == .comick { fields["resource"] = Service.resource }
        let data = try await HTTP.send("POST", HTTP.url(service.tokenURL), body: Data(HTTP.form(fields).utf8),
                                       type: "application/x-www-form-urlencoded").0
        let result = try jsonObject(data)
        guard let access = result.string("access_token"), !access.isEmpty else { throw TransferError.signIn }
        return Grant(access: access, refresh: result.string("refresh_token") ?? fields["refresh_token"],
                     expires: result.number("expires_in").map { Date.now.addingTimeInterval(Double($0)) }, client: fields["client_id"])
    }
}
