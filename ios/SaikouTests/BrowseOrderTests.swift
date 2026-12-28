import Foundation
@testable import SaikouRuntime
import Testing
@testable import Saikou

private func source(_ id: Int64, _ name: String, _ lang: String) -> Source {
    var source = Source.restored(id: id, name: name)
    source.lang = lang
    return source
}

@MainActor
struct BrowseOrderTests {
    @Test func preferencesStoredBeforeTheNewKeysKeepPinsAndHiddenSources() throws {
        let data = Data(#"{"hiddenLanguages":["fr"],"hiddenSources":["5"],"pinned":["7"],"hideAdult":true}"#.utf8)
        let stored = try JSONDecoder().decode(SourcePreferences.self, from: data)
        #expect(stored.pinned == ["7"] && stored.hiddenSources == ["5"] && stored.hideAdult)
        #expect(stored.languages == nil && stored.hideSaved == nil && stored.lastUsed == nil)
        #expect(!stored.includes(language: "fr") && stored.includes(language: "de"))
    }

    @Test func languagesSettleOnceAndLeaveOutHiddenOnes() {
        var preferences = SourcePreferences(hiddenLanguages: ["fr"])
        preferences.settleLanguages(installed: [source(1, "Alpha", "fr"), source(2, "Test", "ja")], phone: "de")
        #expect(preferences.languages == ["all", "en", "de", "ja"])
        #expect(preferences.hiddenLanguages.isEmpty)
        preferences.settleLanguages(installed: [source(3, "Test", "es")], phone: "it")
        #expect(preferences.languages == ["all", "en", "de", "ja"])
        preferences.setLanguage("fr", shown: true)
        preferences.setLanguage("ja", shown: false)
        #expect(preferences.languages == ["all", "en", "de", "fr"])
        var bare = SourcePreferences()
        bare.settleLanguages(installed: [], phone: nil)
        #expect(bare.languages == ["all", "en"])
    }

    @Test func sourceSectionsHaveHeadersOnlyWithALastUsedOrPinnedOne() {
        let all = [Source.local, source(1, "beta", "en"), source(2, "Alpha", "fr"), source(3, "Test", "en")]
        func list(_ preferences: SourcePreferences, _ query: String = "") -> [String] {
            SourceSection.list(all, preferences: preferences, query: query)
                .map { ($0.title ?? "-") + ": " + $0.sources.map(\.name).joined(separator: ", ") }
        }
        #expect(list(SourcePreferences()) == ["-: Alpha, beta, Test, Local source"])
        var preferences = SourcePreferences(pinned: ["3", Source.local.id])
        preferences.lastUsed = "2"
        #expect(list(preferences) == ["Last used: Alpha", "Pinned: Test, Local source", "Other: Alpha, beta"])
        // A search that leaves no last used or pinned source has no headers.
        #expect(list(preferences, " BET ") == ["-: beta"])
        #expect(list(preferences, "french") == ["Last used: Alpha", "Other: Alpha"])
        #expect(list(preferences, "nothing").isEmpty)
    }

    @Test func globalSearchAsksPinnedThenLastUsedThenEnglishFirst() {
        var preferences = SourcePreferences(pinned: ["1"])
        preferences.lastUsed = "2"
        let all = [source(6, "Alpha", "de"), source(5, "Test", "fr"), source(4, "beta", "fr"), source(3, "Test", "en"),
                   source(2, "Test", "de"), source(1, "Test", "de")]
        // French sorts before German by the language's name.
        #expect(SearchRun.order(all, preferences: preferences).map(\.id) == ["1", "2", "3", "4", "5", "6"])
    }

    @Test func languageOrderPutsSeveralThenEnglishFirst() {
        #expect(["ja", "en", "de", "all"].sorted(by: Catalog.languageOrder) == ["all", "en", "de", "ja"])
    }

    @Test func extensionGroupsGoFromWhatNeedsADecisionToWhatCanBeInstalled() {
        let stored = UserDefaults.standard.data(forKey: "sources.preferences")
        defer { UserDefaults.standard.set(stored, forKey: "sources.preferences") }
        func installed(_ name: String, trusted: Bool = true, update: Bool = false, obsolete: Bool = false,
                       problem: String? = nil) -> InstalledExtension {
            InstalledExtension(pkgName: name, name: name, versionName: "1", versionCode: 1, libVersion: "1.6",
                               lang: "en", contentWarning: .safe, isTrusted: trusted, hasUpdate: update,
                               isObsolete: obsolete, problem: problem, sources: [])
        }
        func offer(_ name: String, _ lang: String, warning: ContentWarning = .safe) -> AvailableExtension {
            AvailableExtension(pkgName: name, name: name, versionName: "1", versionCode: 1, libVersion: "1.6",
                               lang: lang, contentWarning: warning, repoIndexUrl: "https://example.org/index.pb",
                               apkUrl: "", iconUrl: "", sources: [])
        }
        let catalog = Catalog()
        catalog.preferences = SourcePreferences(languages: ["all", "en", "de"], hideAdult: true)
        catalog.installed = [installed("plain"), installed("old", obsolete: true), installed("review", trusted: false),
                             installed("broken", problem: "Test"), installed("newer", update: true)]
        catalog.available = [offer("zeta", "de"), offer("beta", "en"), offer("Alpha", "en"), offer("multi", "all"),
                             offer("plain", "en"), offer("hidden", "fr"), offer("adult", "en", warning: .nsfw)]
        let groups = catalog.groups(for: ExtensionSearch(""))
        #expect(groups.map(\.kind) == [.updates, .installed, .untrusted, .errors,
                                       .offers("all"), .offers("en"), .offers("de")])
        #expect(groups.map { $0.rows.map(\.name) } == [["newer"], ["old", "plain"], ["review"], ["broken"],
                                                        ["multi"], ["Alpha", "beta"], ["zeta"]])
    }
}
