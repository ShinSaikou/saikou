import CryptoKit
import Foundation
import Observation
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
    /// Whether the build brought the client to sign in with.
    var builtIn: Bool { Self.clients["\(self)"]?.isEmpty == false }
    var secret: String? { self == .drive ? Self.clients["secret"] : nil }
    var connected: Bool { Vault.read(key) != nil }
    /// The service no longer accepts the sign-in.
    var expired: Bool { UserDefaults.standard.bool(forKey: key + ".expired") }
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
        /// Stays the same when the token is renewed, and changes with every sign-in.
        var login: String?
    }
    /// What a request is made with.
    struct Pass: Equatable, Sendable {
        let access: String
        fileprivate let login: String?
    }
    private var refreshing: [Service: Task<Grant, Error>] = [:]

    private func stored(_ service: Service) -> Grant? {
        Vault.read(service.key).flatMap { try? JSONDecoder().decode(Grant.self, from: $0) }
    }

    private func store(_ grant: Grant?, for service: Service) async throws {
        try Vault.save(service.key, grant.map { try JSONEncoder().encode($0) })
        for detail in [".expired", ".name", ".scale"] where grant == nil || detail == ".expired" {
            UserDefaults.standard.removeObject(forKey: service.key + detail)
        }
        await TrackerAccounts.shared.reload()
    }

    func signOut(_ service: Service) async throws {
        refreshing.removeValue(forKey: service)?.cancel()
        let grant = stored(service)
        try await store(nil, for: service)
        // Signing out works offline too. The service forgets the sign-in when it hears of it.
        guard service == .mangabaka, let token = grant?.refresh, let client = grant?.client else { return }
        let form = HTTP.form(["token": token, "token_type_hint": "refresh_token", "client_id": client])
        Task { _ = try? await HTTP.send("POST", HTTP.url("https://mangabaka.org/auth/oauth2/revoke"), body: Data(form.utf8),
                                        type: "application/x-www-form-urlencoded") }
    }

    /// The service refused the sign-in. It stays, so that the entries still show whose they are.
    func expire(_ service: Service, _ pass: Pass) async {
        // Someone may have signed in again since.
        guard stored(service).map(Self.pass) == pass else { return }
        UserDefaults.standard.set(true, forKey: service.key + ".expired")
        await TrackerAccounts.shared.reload()
    }

    /// Asks for the account's name and its way of scoring, which the sign-in itself doesn't tell.
    func describe(_ service: Service) async {
        guard service != .drive, service.connected, !service.expired,
              let profile = try? await TrackerAPI(service: service).profile() else { return }
        UserDefaults.standard.set(profile.name, forKey: service.key + ".name")
        UserDefaults.standard.set(profile.scale, forKey: service.key + ".scale")
        await TrackerAccounts.shared.reload()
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
        try await signIn(grant, to: login.service)
    }

    func useToken(_ access: String, for service: Service) async throws {
        guard !access.isEmpty, !access.contains(where: \.isWhitespace) else { throw TransferError.signIn }
        try await signIn(Grant(access: access), to: service)
    }

    private func signIn(_ grant: Grant, to service: Service) async throws {
        var grant = grant
        grant.login = UUID().uuidString
        refreshing.removeValue(forKey: service)?.cancel()
        try await store(grant, for: service)
        await describe(service)
    }

    private static func pass(_ grant: Grant) -> Pass { Pass(access: grant.access, login: grant.login) }

    func token(_ service: Service) async throws -> String { try await pass(service).access }

    /// What to make a request with. After a refusal this is a renewed one of the same sign-in, so
    /// that a request is never made again for another account.
    func pass(_ service: Service, refused: Pass? = nil) async throws -> Pass {
        guard let grant = stored(service), !service.expired, refused == nil || refused?.login == grant.login else { throw TransferError.signIn }
        if let refused { if refused.access != grant.access { return Self.pass(grant) } }
        else { guard let date = grant.expires, date.timeIntervalSinceNow < 60 else { return Self.pass(grant) } }
        guard let refresh = grant.refresh, let client = grant.client else {
            await expire(service, Self.pass(grant))
            throw TransferError.signIn
        }
        if let task = refreshing[service] { return Self.pass(try await task.value) }
        let task = Task {
            var updated = try await Self.exchange(service, ["grant_type": "refresh_token", "refresh_token": refresh, "client_id": client])
            updated.login = grant.login
            try Task.checkCancellation()
            try await store(updated, for: service)
            return updated
        }
        refreshing[service] = task
        defer { refreshing[service] = nil }
        do { return Self.pass(try await task.value) }
        catch TransferError.server(let status) where [400, 401].contains(status) {
            await expire(service, Self.pass(grant))
            throw TransferError.signIn
        }
    }

    private static func exchange(_ service: Service, _ input: [String: String]) async throws -> Grant {
        var fields = input
        fields["client_secret"] = service.secret
        if service == .comick { fields["resource"] = Service.resource }
        let data = try await HTTP.send("POST", HTTP.url(service.tokenURL), body: Data(HTTP.form(fields).utf8),
                                       type: "application/x-www-form-urlencoded").0
        let result = try jsonObject(data)
        guard let access = result.string("access_token"), !access.isEmpty else { throw TransferError.signIn }
        // Comick lets people leave permissions out.
        if service == .comick, input["code"] != nil,
           result.string("refresh_token") == nil || result.string("scope")?.contains("library:write") != true {
            throw TransferError.message("Comick needs your permission to change your library and to stay signed in. Sign in again and allow both.")
        }
        return Grant(access: access, refresh: result.string("refresh_token") ?? fields["refresh_token"],
                     expires: result.number("expires_in").map { Date.now.addingTimeInterval(Double($0)) }, client: fields["client_id"])
    }
}

/// Who is signed in where, for the screens to follow.
@MainActor @Observable
final class TrackerAccounts {
    struct Account: Equatable {
        var name: String
        var scale: String?
        var expired: Bool
    }

    static let shared = TrackerAccounts()
    private var all: [Service: Account] = [:]

    init() { reload() }

    subscript(_ service: Service) -> Account? { all[service] }
    var signedIn: [Service] { Service.trackers.filter { all[$0] != nil } }

    func reload() {
        let defaults = UserDefaults.standard
        let current = Dictionary(uniqueKeysWithValues: Service.trackers.filter(\.connected).map { service in
            (service, Account(name: defaults.string(forKey: service.key + ".name") ?? "",
                              scale: defaults.string(forKey: service.key + ".scale"), expired: service.expired))
        })
        if current != all { all = current }
    }
}
