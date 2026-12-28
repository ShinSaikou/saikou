import Foundation
import Testing
@testable import Saikou
@testable import SaikouRuntime

private func store(_ url: String) -> Repo {
    Repo(indexUrl: url, name: "Sample", badgeLabel: "S", signingKeyFingerprint: "123",
         website: "https://example.org", isLegacy: false, enabled: true)
}

private func offer(_ pkg: String, _ ids: [String], _ repo: Repo) -> AvailableExtension {
    AvailableExtension(pkgName: pkg, name: pkg, versionName: "1", versionCode: 1, libVersion: "1.6", lang: "all",
                       contentWarning: .safe, repoIndexUrl: repo.indexUrl, apkUrl: "", iconUrl: "",
                       sources: ids.map { AvailableSource(id: $0, name: "Same name", lang: "en", homeUrl: "") })
}

private actor TestHost: CatalogHost, ChapterProvider {
    var catalogs: [Repo]
    let offers: [AvailableExtension]
    var disk: [InstalledExtension] = []
    var live: [Source]
    var added: [String] = []
    var downloaded: [InstallParams] = []
    var requests: [MangaUpdateParams] = []
    private var newKey: String?
    private var unreadable = false

    func changeKeyOnRefresh(_ key: String) { newKey = key }
    func failOffers() { unreadable = true }

    init(catalogs: [Repo] = [], offers: [AvailableExtension] = [], live: [Source] = []) {
        self.catalogs = catalogs
        self.offers = offers
        self.live = live
    }

    func repos() -> [Repo] { catalogs }
    func sources() -> [Source] { live }
    func installedExtensions() -> [InstalledExtension] { disk }
    func availableExtensions(_ params: ListAvailableParams) throws -> [AvailableExtension] {
        if unreadable { throw URLError(.notConnectedToInternet) }
        return offers
    }
    func refreshRepos() -> [String] {
        if let newKey { for i in catalogs.indices { catalogs[i].signingKeyFingerprint = newKey } }
        return []
    }
    func addRepo(url: String) throws -> Repo {
        added.append(url)
        if url.contains("broken") { throw URLError(.notConnectedToInternet) }
        let repo = store(url)
        catalogs.append(repo)
        return repo
    }

    func install(_ params: InstallParams, updating: Bool,
                 progress: (@Sendable (ExtensionProgress) -> Void)?) throws -> InstalledExtension {
        downloaded.append(params)
        if params.pkgName == "broken" { throw URLError(.badServerResponse) }
        let offer = try #require(offers.first { $0.pkgName == params.pkgName })
        let sources = offer.sources.map { Source.restored(id: Int64($0.id)!, name: $0.name) }
        let item = InstalledExtension(pkgName: offer.pkgName, name: offer.name, versionName: "1", versionCode: 1,
                                      libVersion: "1.6", lang: "all", contentWarning: .safe, isTrusted: offer.name != "review",
                                      hasUpdate: false, isObsolete: false, sources: sources)
        disk.append(item)
        if item.isTrusted { live += sources }
        return item
    }

    func mangaUpdate(_ params: MangaUpdateParams) async throws -> MangaUpdate {
        requests.append(params)
        if params.sourceId == "2" { try await Task.sleep(for: .seconds(30)) }
        if params.sourceId == "3" { return MangaUpdate(manga: params.manga, chapters: []) }
        let latest = Chapter(url: "/new", name: "New")
        return MangaUpdate(manga: params.manga, chapters: [latest, latest] + (params.chapters ?? []))
    }
}

@MainActor
@Suite(SharedUpdateMarks())
struct RestoreRefreshTests {
    private func title(_ id: Int64, url: String = "/book", baseline: Bool = true) -> Listing {
        let book = Book(source: .restored(id: id, name: "Same name"), manga: Manga(url: url, title: "Test"))
        return Listing(book: book, chapters: baseline ? [Chapter(url: "/old", name: "Old")] : [], added: .now)
    }

    @Test func extensionSearchChecksPackagesSourcesSitesAndExactIDs() async throws {
        let catalog = Catalog()
        catalog.preferences = SourcePreferences()
        defer { catalog.preferences = SourcePreferences() }
        var source = Source.restored(id: 9007199254740993, name: "Alpha Reader")
        source.baseUrl = "https://alpha.example.org"
        let installed = InstalledExtension(pkgName: "org.test.loaded", name: "First", versionName: "1",
                                           versionCode: 1, libVersion: "1.6", lang: "all", contentWarning: .safe,
                                           isTrusted: true, hasUpdate: true, isObsolete: false, sources: [source])
        let repo = store("https://example.org/index.pb")
        var other = offer("org.test.available", ["9007199254740994", "42"], repo)
        other.name = "Second"
        other.sources[0].name = "Beta Reader"
        other.sources[0].homeUrl = "https://beta.example.org"
        other.sources[1].lang = "ja"
        catalog.available = [other, offer(installed.pkgName, [source.id], repo)]
        catalog.installed = [installed]
        func results(_ term: String) -> (installed: [InstalledExtension], available: [AvailableExtension]) {
            let rows = catalog.groups(for: ExtensionSearch(term)).flatMap(\.rows)
            return (rows.compactMap { if case .installed(let item) = $0 { item } else { nil } },
                    rows.compactMap { if case .offer(let item) = $0 { item } else { nil } })
        }
        for term in [" First  ", "TEST.LOADED", "alpha reader", "ALPHA.EXAMPLE", "9007199254740993"] {
            let result = results(term)
            #expect(result.installed == [installed])
            #expect(result.available.isEmpty)
        }
        for term in ["second", "org.test.available", " BETA READER ", "beta.example", "9007199254740994"] {
            let result = results(term)
            #expect(result.installed.isEmpty)
            #expect(result.available == [other])
        }
        for term in [" ", ", ,", " alpha , 42 , nonsense "] {
            let result = results(term)
            #expect(result.installed == [installed])
            #expect(result.available == [other])
        }
        let partial = results("900719925474099")
        #expect(partial.available.isEmpty && partial.installed.isEmpty)
        catalog.preferences.languages = ["ja"]
        #expect(results("beta").available == [other])
        catalog.preferences.languages = ["de"]
        #expect(results("beta").available.isEmpty)
        var legacy = offer("legacy", [], repo)
        legacy.lang = "de"
        #expect(legacy.languages == ["de"])
    }

    @Test func backupRestoresCatalogAndMatchesByExactID() async throws {
        let item = title(9007199254740993)
        let image = LibraryImage(listings: [item.id: item])
        let old = store("https://example.org/old/index.pb")
        let new = store("https://example.org/new/index.pb")
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let data = try await image.backup(BackupOptions(), BackupParts(catalogs: [
            new, store("https://EXAMPLE.org/new/repo.json"), store("https://user:pass@example.org/"),
            store("https://example.org/token?secret=1"), store("http://example.org/http"),
        ]))
        try data.write(to: file)
        let preview = try await RestorePreview.read(file, into: LibraryImage(), sources: [])
        #expect(preview.catalogs == [new.indexUrl])
        #expect(preview.missing == ["9007199254740993": "Same name"])
        let host = TestHost(catalogs: [old], offers: [
            offer("duplicate", ["9007199254740993"], new), offer("other", ["9007199254740992"], old),
            offer("preferred", ["9007199254740993", "7"], old), offer("added", ["8"], new),
        ])
        let catalog = Catalog()
        var missing = preview.missing
        missing["7"] = "Second language"
        missing["8"] = "Other"
        let addresses = preview.catalogs + ["https://EXAMPLE.org/old/index.min.json"]
        let report = await catalog.restore(addresses: addresses, missing: missing, install: true, host: host)
        #expect(await host.added == [new.indexUrl])
        #expect(report.added == [new.indexUrl])
        #expect(await host.downloaded == [InstallParams(pkgName: "preferred", repoIndexUrl: old.indexUrl)])
        #expect(report.installed == ["preferred"])
        // The backup's own repository offers this one, so it waits for a tap.
        #expect(report.waiting == [.init(package: "added", name: "added", repository: new.indexUrl, title: "Sample")])
        #expect(report.errors.isEmpty && report.notFound.isEmpty)
        let done = await catalog.installWaiting(report, host: host)
        #expect(done.waiting.isEmpty && done.installed == ["preferred", "added"])
        #expect(await host.downloaded.last == InstallParams(pkgName: "added", repoIndexUrl: new.indexUrl))
        #expect(catalog.sources.count == 3)
        _ = await catalog.restore(addresses: addresses, missing: missing, install: true, host: host)
        #expect(await host.added.count == 1)
        #expect(await host.downloaded.count == 2)
        #expect(catalog.busy == nil)
    }

    @Test func aRepositoryWhoseSigningKeyChangedCountsAsNew() async throws {
        let repo = store("https://example.org/index.pb")
        let host = TestHost(catalogs: [repo], offers: [offer("alpha", ["1"], repo)])
        await host.changeKeyOnRefresh("456")
        let report = await Catalog().restore(addresses: [], missing: ["1": "Alpha"], install: true, host: host)
        #expect(await host.downloaded.isEmpty)
        #expect(report.waiting.map(\.package) == ["alpha"])
        #expect(report.notFound.isEmpty)
    }

    @Test func nothingIsInstalledWithoutARepositoryThatWasAlreadyThere() async throws {
        let repo = store("https://example.org/index.pb")
        let host = TestHost(offers: [offer("alpha", ["1"], repo)])
        let report = await Catalog().restore(addresses: [repo.indexUrl], missing: ["1": "Alpha"], install: true, host: host)
        #expect(await host.downloaded.isEmpty)
        #expect(report.added == [repo.indexUrl] && report.waiting.map(\.package) == ["alpha"])
    }

    private func waiting(_ package: String, _ repo: Repo) -> ExtensionReport.Waiting {
        .init(package: package, name: package, repository: repo.indexUrl, title: repo.name)
    }

    /// A saved report can be tapped before anything has read the repositories in this start.
    @Test func waitingOnesAreInstalledAfterAFreshStartOnceTheOffersAreRead() async {
        let repo = store("https://example.org/index.pb")
        let host = TestHost(catalogs: [repo], offers: [offer("alpha", ["1"], repo)])
        let catalog = Catalog()
        #expect(catalog.available.isEmpty)
        var report = ExtensionReport()
        report.waiting = [waiting("alpha", repo)]
        let done = await catalog.installWaiting(report, host: host)
        #expect(await host.downloaded == [InstallParams(pkgName: "alpha", repoIndexUrl: repo.indexUrl)])
        #expect(done.installed == ["alpha"] && done.waiting.isEmpty && done.errors.isEmpty)
        #expect(catalog.busy == nil)
    }

    @Test func aWaitingOneIsNotTakenFromAnotherRepositoryOfTheReport() async {
        let first = store("https://example.org/alpha/index.pb")
        let second = store("https://example.org/beta/index.pb")
        // The first repository no longer offers what it was listed with. The second does.
        let host = TestHost(catalogs: [first, second], offers: [offer("alpha", ["1"], second), offer("beta", ["2"], second)])
        var report = ExtensionReport()
        report.waiting = [waiting("alpha", first), waiting("beta", second)]
        let done = await Catalog().installWaiting(report, host: host)
        #expect(await host.downloaded == [InstallParams(pkgName: "beta", repoIndexUrl: second.indexUrl)])
        #expect(done.installed == ["beta"])
        #expect(done.waiting == [waiting("alpha", first)])
    }

    @Test func waitingOnesStayWithOneErrorWhileTheOffersCannotBeRead() async {
        let repo = store("https://example.org/index.pb")
        let host = TestHost(catalogs: [repo], offers: [offer("alpha", ["1"], repo)])
        await host.failOffers()
        let catalog = Catalog()
        var report = ExtensionReport()
        report.waiting = [waiting("alpha", repo)]
        report.errors = ["Broken"]
        let once = await catalog.installWaiting(report, host: host)
        let twice = await catalog.installWaiting(once, host: host)
        for done in [once, twice] {
            #expect(done.waiting == report.waiting && done.installed.isEmpty && done.failed.isEmpty)
            #expect(done.errors.count == 2 && done.errors.first == "Broken")
            #expect(done.errors.last?.hasPrefix("Repository refresh failed. ") == true)
        }
        #expect(await host.downloaded.isEmpty)
        #expect(catalog.busy == nil)
    }

    @Test func partialFailuresAndUntrustedPackageDoNotBlockTheRest() async throws {
        let repo = store("https://example.org/index.pb")
        let host = TestHost(offers: [offer("broken", ["1"], repo), offer("review", ["2"], repo), offer("ok", ["3"], repo)])
        let catalog = Catalog()
        let missing = ["1": "A", "2": "B", "3": "C", "4": "Unavailable"]
        _ = await catalog.restore(addresses: [repo.indexUrl], missing: missing, install: false, host: host)
        #expect(await host.downloaded.isEmpty)
        let report = await catalog.restore(addresses: ["https://broken.example.org/index.pb"], missing: missing,
                                           install: true, host: host)
        #expect(report.errors.contains { $0.contains("Couldn’t add") })
        #expect(report.errors.contains { $0.contains("Couldn’t install broken") })
        #expect(report.failed == ["broken"])
        #expect(report.installed == ["review", "ok"] && report.untrusted == ["review"])
        #expect(report.notFound == ["Unavailable"])
        #expect(catalog.sources.map(\.id) == ["3"])
        _ = await catalog.restore(addresses: [], missing: missing, install: true, host: host)
        #expect(await host.downloaded.map(\.pkgName) == ["broken", "review", "ok", "broken"])
    }

    @Test func restoresRecentAndroidUpdatesOnImportAndReopen() async throws {
        let path = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: path) }
        let library = Library(folder: path)
        let now = Date.now.millis
        var item = title(1)
        item.added = Date(millis: now - 20_000)
        item.chapters = [Chapter(url: "/recent", name: "New", dateUpload: now - 10_000),
                         Chapter(url: "/old", name: "Old", dateUpload: 1),
                         Chapter(url: "/first", name: "Existing", dateUpload: now - 30_000)]
        item.android = AndroidMetadata(chapters: ["/recent": ChapterMetadata(dateFetch: now - 5_000),
                                                 "/old": ChapterMetadata(dateFetch: now - 5_000),
                                                 "/first": ChapterMetadata(dateFetch: now - 20_000)])
        library.save(item)
        #expect(Library(folder: path).updates().map(\.chapter.url) == ["/recent"])
        let file = path.appending(path: "copy.tachibk")
        try await library.snapshot().backup().write(to: file)
        let preview = try await RestorePreview.read(file, into: LibraryImage(), sources: [])
        #expect(preview.image.listings[item.id]?.updates == ["/recent": Date(millis: now - 5_000)])
    }

    @Test func firstRefreshAfterRestoreFindsOnlyNewChapters() async throws {
        let path = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: path) }
        let library = Library(folder: path)
        library.updateRules = { UpdateRules() }
        let saved = title(1)
        library.save(saved)
        library.save(title(1, url: "/no-baseline", baseline: false))
        library.save(title(4))
        let host = TestHost(live: [.restored(id: 1, name: "Live")])
        await library.refreshAll(host)
        #expect(library.refreshStatus?.total == 3)
        #expect(library.refreshStatus?.completed == 3)
        #expect(library.refreshStatus?.newChapters == 1)
        #expect(library.refreshStatus?.failed == 1)
        #expect(library.refreshStatus?.missingSources == true)
        #expect(library.updates().map(\.chapter.url) == ["/new"])
        #expect(library.updates().first?.book.subtitle == "Live")
        #expect(await host.requests.count == 2)
        #expect(await host.requests.allSatisfy { $0.fetchDetails == false && $0.fetchChapters == true })
        await library.refreshAll(host)
        #expect(library.refreshStatus?.newChapters == 0)
        #expect(Library(folder: path).updates().map(\.chapter.url) == ["/new"])
    }

    @Test func stallsAndEmptyResponsesKeepSavedChaptersAndFinish() async throws {
        let path = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: path) }
        let library = Library(folder: path)
        library.updateRules = { UpdateRules() }
        let host = TestHost(live: [1, 2, 3].map { .restored(id: $0, name: "Source") })
        for item in [title(1), title(2), title(2, url: "/2"), title(2, url: "/3"), title(3)] { library.save(item) }
        await library.refreshAll(host, timeout: .milliseconds(150))
        #expect(!library.refreshing)
        #expect(library.refreshStatus?.completed == 5)
        #expect(library.refreshStatus?.failed == 4)
        #expect(library.failures.count == 4)
        #expect(library.failures.values.contains { $0.reason.contains("timed out") })
        #expect(await host.requests.filter { $0.sourceId == "2" }.count == 2)
        #expect(library.listings[title(3).id]?.chapters.map(\.url) == ["/old"])
        #expect(library.updates().count == 1)
    }

    @Test func stopCancelsInFlightWorkAndAllowsAnotherRun() async throws {
        let path = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: path) }
        let library = Library(folder: path)
        library.updateRules = { UpdateRules() }
        let host = TestHost(live: [.restored(id: 2, name: "Offline")])
        library.save(title(2))
        let run = Task { await library.refreshAll(host) }
        for _ in 0..<100 where await host.requests.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(library.refreshing)
        await library.refreshAll(host)
        library.refreshTask?.cancel()
        await run.value
        #expect(!library.refreshing)
        #expect(library.refreshStatus?.stopped == true)
        #expect(await host.requests.count == 1)
        await library.refreshAll(TestHost())
        #expect(library.refreshStatus?.failed == 1)
        #expect(library.refreshStatus?.stopped == false)
    }
}
