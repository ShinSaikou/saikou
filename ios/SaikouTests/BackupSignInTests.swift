import Foundation
import Testing
@testable import Saikou

// The fields the Android app's stored token classes have no default for, with their types.
private struct MALShape: Decodable {
    let token_type: String, refresh_token: String, access_token: String
    let expires_in: Int64, created_at: Int64
}
private struct AniListShape: Decodable { let access_token: String; let expires: Int64 }
private struct MangaBakaShape: Decodable { let access_token: String, refresh_token: String; let expires_at: Int64 }
private struct ComickShape: Decodable { let access_token: String, refresh_token: String, scope: String; let expires_at: Int64 }

private let seconds: Int64 = 1_900_000_000
private let expiry = Date(timeIntervalSince1970: TimeInterval(seconds))

struct BackupSignInTests {
    private func written<Shape: Decodable>(_ service: Service, as type: Shape.Type, refresh: String? = "refresh") throws -> Shape {
        let grant = Accounts.Grant(access: "access", refresh: refresh, expires: expiry.addingTimeInterval(0.75))
        let text = try #require(Accounts.token(grant, service))
        return try JSONDecoder().decode(type, from: Data(text.utf8))
    }

    @Test(arguments: [Service.mal, .anilist, .mangabaka, .comick])
    func aSignInKeepsItsTokensAndExpiryThroughTheBackup(_ service: Service) throws {
        // AniList has no refresh token.
        let refresh: String? = service == .anilist ? nil : "refresh"
        let grant = Accounts.Grant(access: "access", refresh: refresh, expires: expiry.addingTimeInterval(0.75))
        let back = try #require(Accounts.token(grant, service).flatMap { Accounts.grant($0, service) })
        #expect(back.access == "access" && back.refresh == refresh && back.expires == expiry)
    }

    @Test func myAnimeListIsWrittenAsAndroidReadsIt() throws {
        let token = try written(.mal, as: MALShape.self)
        #expect(token.token_type == "Bearer" && token.access_token == "access" && token.refresh_token == "refresh")
        // Android adds the two to get the expiry, in seconds.
        #expect(token.created_at + token.expires_in == seconds)
    }

    @Test func aniListIsWrittenInMilliseconds() throws {
        let token = try written(.anilist, as: AniListShape.self, refresh: nil)
        #expect(token.access_token == "access" && token.expires == seconds * 1000)
    }

    @Test func mangaBakaIsWrittenInSeconds() throws {
        let token = try written(.mangabaka, as: MangaBakaShape.self)
        #expect(token.access_token == "access" && token.refresh_token == "refresh" && token.expires_at == seconds)
    }

    @Test func comickIsWrittenInSecondsWithItsScopes() throws {
        let token = try written(.comick, as: ComickShape.self)
        #expect(token.access_token == "access" && token.refresh_token == "refresh" && token.expires_at == seconds)
        #expect(Set(token.scope.split(separator: " ")) == ["library:read", "library:write", "offline_access"])
    }

    @Test(arguments: [
        (Service.mal, #"{"token_type":"Bearer","refresh_token":"refresh","access_token":"access","expires_in":2678400,"created_at":1897321600}"#),
        (.anilist, #"{"access_token":"access","expires":1900000000000}"#),
        (.mangabaka, #"{"access_token":"access","refresh_token":"refresh","expires_at":1900000000}"#),
        (.comick, #"{"access_token":"access","expires_at":1900000000,"refresh_token":"refresh","scope":"library:read"}"#),
    ])
    func aTokenAndroidWroteIsRead(_ service: Service, _ text: String) throws {
        let grant = try #require(Accounts.grant(text, service))
        #expect(grant.access == "access")
        #expect(grant.refresh == (service == .anilist ? nil : "refresh"))
        #expect(grant.expires == expiry)
    }

    /// Such a date could not be written into the next backup, and adding MyAnimeList's two numbers
    /// as whole ones would end the app.
    @Test(arguments: [
        (Service.mal, #""created_at":9223372036854775807,"expires_in":1"#),
        (.anilist, #""expires":9223372036854775807"#),
        (.mangabaka, #""expires_at":9223372036854775807"#),
        (.comick, #""expires_at":9223372036854775807"#),
    ])
    func aTokenExpiringTooFarAheadToBeRealIsRefused(_ service: Service, _ expiry: String) {
        #expect(Accounts.grant(#"{"access_token":"access","refresh_token":"refresh",\#(expiry)}"#, service) == nil)
    }

    @Test(arguments: [Service.mal, .mangabaka, .comick])
    func aSignInWithoutARefreshTokenIsNotWritten(_ service: Service) {
        #expect(Accounts.token(Accounts.Grant(access: "access", expires: expiry), service) == nil)
    }

    @Test func aniListNeedsNoRefreshToken() {
        #expect(Accounts.token(Accounts.Grant(access: "access", expires: expiry), .anilist) != nil)
    }

    @Test(arguments: [Service.mal, .anilist, .mangabaka, .comick])
    func aTokenWithoutAUsableAccessTokenIsRefused(_ service: Service) {
        for text in ["", "{", "[]", #"{"refresh_token":"refresh"}"#, #"{"access_token":"","refresh_token":"refresh"}"#] {
            #expect(Accounts.grant(text, service) == nil, "\(text)")
        }
    }

    @Test(arguments: [
        (Service.mal, #""created_at":0,"expires_in":0"#), (.anilist, #""expires":0"#),
        (.mangabaka, #""expires_at":0"#), (.comick, #""expires_at":0"#),
    ])
    func aZeroOrMissingExpiryGivesNone(_ service: Service, _ zero: String) throws {
        for text in [#"{"access_token":"access",\#(zero)}"#, #"{"access_token":"access"}"#] {
            let grant = try #require(Accounts.grant(text, service))
            #expect(grant.expires == nil, "\(text)")
        }
    }
}
