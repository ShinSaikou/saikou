import Foundation

// Typed wrappers for the host methods the app uses. Each is one `call`; see `ExtensionHost.call`
// for what they throw.
extension ExtensionHost {
    // MARK: host.*

    public func hello() async throws -> Hello {
        try await call("host.hello")
    }

    public func initialize(_ params: InitParams) async throws {
        let _: Empty = try await call("host.init", params)
    }

    // MARK: repo.*

    public func addRepo(url: String) async throws -> Repo {
        try await call("repo.add", RepoURLParams(url: url))
    }

    public func repos() async throws -> [Repo] {
        try await call("repo.list")
    }

    public func refreshRepos() async throws -> [String] {
        struct Refresh: Decodable, Sendable {
            let failedRepos: [String]
        }
        let result: Refresh = try await call("repo.refresh")
        return result.failedRepos
    }

    /// - Parameter url: the repo's `indexUrl`.
    public func removeRepo(url: String) async throws {
        let _: Empty = try await call("repo.remove", RepoURLParams(url: url))
    }

    // MARK: ext.*

    public func availableExtensions(_ params: ListAvailableParams = ListAvailableParams()) async throws -> [AvailableExtension] {
        try await call("ext.listAvailable", params)
    }

    public func installedExtensions() async throws -> [InstalledExtension] {
        try await call("ext.listInstalled")
    }

    /// Starts an install (`ext.install`) and returns its job; `ext.progress` events follow on
    /// `events`. `install(_:progress:)` waits for the end instead.
    public func startInstall(_ params: InstallParams) async throws -> Job {
        try await call("ext.install", params)
    }

    /// Installs an extension and waits for the job to end. `progress` gets each of its events.
    ///
    /// - Returns: the installed extension.
    /// - Throws: the job's `HostError` when it fails; `CancellationError` when the task is cancelled
    ///   (the host's job keeps running).
    public func install(_ params: InstallParams, updating: Bool = false,
                        progress: (@Sendable (ExtensionProgress) -> Void)? = nil) async throws -> InstalledExtension {
        // Subscribe first: the job's events can arrive before ext.install returns its id.
        let events = self.events
        let job: Job
        if updating {
            job = try await call("ext.update", PackageParams(pkgName: params.pkgName))
        } else {
            job = try await startInstall(params)
        }
        for await event in events {
            guard case .extensionProgress(let update) = event, update.jobId == job.jobId else { continue }
            progress?(update)
            switch update.phase {
            case .done:
                if let installed = update.extension { return installed }
                let all = try await installedExtensions()
                if let installed = all.first(where: { $0.pkgName == params.pkgName }) { return installed }
                throw HostError(code: .notInstalled, message: "\(params.pkgName) finished installing but is not installed")
            case .failed:
                throw update.error ?? HostError(code: .internal, message: "Installing \(params.pkgName) failed")
            default:
                continue
            }
        }
        try Task.checkCancellation()
        throw HostError(code: .internal, message: "The host's events ended during the install of \(params.pkgName)")
    }

    /// Stops an install or update, which then ends as cancelled.
    public func cancelInstall(pkgName: String) async throws {
        let _: Empty = try await call("ext.cancelInstall", PackageParams(pkgName: pkgName))
    }

    public func trust(_ params: TrustParams) async throws -> InstalledExtension {
        try await call("ext.trust", params)
    }

    public func uninstall(pkgName: String) async throws {
        let _: Empty = try await call("ext.uninstall", PackageParams(pkgName: pkgName))
    }

    // MARK: source.*

    /// The sources of every trusted installed extension.
    public func sources() async throws -> [Source] {
        try await call("source.list")
    }

    public func popular(_ params: BrowseParams) async throws -> MangasPage {
        try await call("source.popular", params)
    }

    public func latest(_ params: BrowseParams) async throws -> MangasPage {
        try await call("source.latest", params)
    }

    public func search(_ params: SearchParams) async throws -> MangasPage {
        try await call("source.search", params)
    }

    public func filters(sourceId: String) async throws -> [Filter] {
        try await call("source.filters", SourceIDParams(sourceId: sourceId))
    }

    public func mangaUpdate(_ params: MangaUpdateParams) async throws -> MangaUpdate {
        try await call("source.mangaUpdate", params)
    }

    /// The address of a title's page on its source's website.
    public func mangaURL(sourceId: String, manga: Manga) async throws -> String {
        try await call("source.mangaUrl", MangaUpdateParams(sourceId: sourceId, manga: manga))
    }

    /// The address of a chapter's page on its source's website.
    public func chapterURL(_ params: ChapterParams) async throws -> String {
        try await call("source.chapterUrl", params)
    }

    public func pages(_ params: ChapterParams) async throws -> [Page] {
        try await call("source.pages", params)
    }

    /// Downloads a page's image into the host's cache folder.
    public func fetchImage(_ params: PageParams) async throws -> ImageFile {
        try await call("source.fetchImage", params)
    }

    public func fetchCover(sourceId: String, url: String) async throws -> ImageFile {
        try await call("source.fetchCover", ["sourceId": sourceId, "url": url])
    }
}
