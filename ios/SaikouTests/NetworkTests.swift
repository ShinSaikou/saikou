import Foundation
import ImageIO
@_spi(Testing) import SaikouRuntime
import Testing

// The repo and the extension come from the environment, so the repository names no source:
// SAIKOU_TEST_REPO_URL (an extension repo index), SAIKOU_TEST_PACKAGE (a package in it) and,
// optionally, SAIKOU_TEST_LANG (the source's language, "en" by default). Pass them to xcodebuild
// with the TEST_RUNNER_ prefix.
private let environment = ProcessInfo.processInfo.environment
private let repoIndexURL = environment["SAIKOU_TEST_REPO_URL"] ?? ""
private let packageName = environment["SAIKOU_TEST_PACKAGE"] ?? ""
private let sourceLang = environment["SAIKOU_TEST_LANG"] ?? "en"
private let networkTestsOn = !repoIndexURL.isEmpty && !packageName.isEmpty

/// The reader's path against a real source, over the network: repo, install, popular, details,
/// pages, the first and the last image, and a cancelled image. Runs only when SAIKOU_TEST_REPO_URL and
/// SAIKOU_TEST_PACKAGE are set.
@Suite(.serialized, .enabled(if: networkTestsOn, "set SAIKOU_TEST_REPO_URL and SAIKOU_TEST_PACKAGE"), .timeLimit(.minutes(10)))
struct NetworkTests {
    @Test func walksTheReadersPath() async throws {
        let walk = try await SourceWalk.shared.result()
        #expect(!walk.pages.isEmpty)
        let attributes = try FileManager.default.attributesOfItem(atPath: walk.image.path)
        let size = try #require(attributes[.size] as? Int64)
        #expect(size > 0)
        #expect(size == walk.image.size)
        // The last page too: sources that put pages back together or write their own often do it there.
        for (name, image) in [("first", walk.image), ("last", walk.last)] {
            let file = URL(filePath: image.path)
            let data = try Data(contentsOf: file)
            let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
            let decoded = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil), "the \(name) page decodes")
            print("NETWORK \(name) page: \(decoded.width)x\(decoded.height)")
            Attachment.record(data, named: "\(name)-page.\(file.pathExtension.isEmpty ? "img" : file.pathExtension)")
        }
        for (step, seconds) in walk.times {
            print("NETWORK \(step.padding(toLength: 22, withPad: " ", startingAt: 0)) \(String(format: "%6.2f", seconds)) s")
        }
        print("NETWORK footprint after the image: \(memoryFootprint().map { $0 >> 20 } ?? 0) MB")
    }

    /// Cancelling the task of a `source.fetchImage` whose request is in flight: the task gets
    /// CancellationError, the host calls fetchCancel, and the URLSession task ends cancelled.
    @Test func cancellingATaskCancelsItsRequest() async throws {
        let walk = try await SourceWalk.shared.result()
        let host = try await ExtensionHost.start()
        // A page the walk did not fetch.
        let page = walk.pages.count > 1 ? walk.pages[1] : walk.pages[0]
        let clock = ContinuousClock()
        let began = clock.now
        host.network.holdNextFetch(seconds: 3)
        let fetch = Task { try await host.fetchImage(PageParams(sourceId: walk.sourceId, page: page)) }
        // Cancel once the request is out (it is then held for 3 s), so a slow start of the call
        // cannot keep the request from being made.
        guard await waitUntil(seconds: 10, { host.network.heldFetch != nil }) else {
            fetch.cancel()
            Issue.record("the fetchImage call made no HTTP request within 10 s")
            return
        }
        fetch.cancel()
        await #expect(throws: CancellationError.self) { try await fetch.value }
        print("NETWORK cancelled image: CancellationError after \((clock.now - began).seconds) s")

        let held = try #require(host.network.heldFetch)
        // The host polls its calls for cancellation every 100 ms, so fetchCancel can come later.
        let ended = await waitUntil(seconds: 5) { host.network.heldFetch?.endedCancelled == true }
        let final = host.network.heldFetch
        #expect(final?.cancelRequested == true, "fetchCancel for the held fetch \(held.id)")
        #expect(ended, "the URLSession task for fetch \(held.id) ended with NSURLErrorCancelled")
        print("NETWORK cancelled image: fetch \(held.id) cancelled, task ended cancelled after \((clock.now - began).seconds) s")
    }
}

private func waitUntil(seconds: Double, _ condition: @Sendable () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + .seconds(seconds)
    while ContinuousClock.now < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(50))
    }
    return condition()
}

/// The walk runs once per test process; both tests use its result.
actor SourceWalk {
    static let shared = SourceWalk()

    struct Result: Sendable {
        var sourceId: String
        var pages: [Page]
        var image: ImageFile
        var last: ImageFile
        var times: [(String, Double)]
    }

    private var walk: Task<Result, any Error>?

    func result() async throws -> Result {
        if walk == nil { walk = Task { try await Self.walk() } }
        return try await walk!.value
    }

    private static func walk() async throws -> Result {
        var times: [(String, Double)] = []
        func measure<T>(_ step: String, _ body: () async throws -> T) async throws -> T {
            let clock = ContinuousClock()
            let began = clock.now
            let value = try await body()
            let (whole, attoseconds) = (clock.now - began).components
            times.append((step, Double(whole) + Double(attoseconds) / 1e18))
            return value
        }

        let host = try await ExtensionHost.start()
        try await host.initialize(InitParams(userAgent: HostConfiguration.userAgent))
        // Start clean: an earlier run on this simulator left the repo and the extension behind.
        if try await host.installedExtensions().contains(where: { $0.pkgName == packageName }) {
            try await measure("ext.uninstall (old)") { try await host.uninstall(pkgName: packageName) }
        }
        // The host may store the index it was sent to, so match the folder of the given URL.
        let repoFolder = repoIndexURL.split(separator: "/", omittingEmptySubsequences: false).dropLast().joined(separator: "/") + "/"
        for repo in try await host.repos() where repo.indexUrl == repoIndexURL || repo.indexUrl.hasPrefix(repoFolder) {
            try await measure("repo.remove (old)") { try await host.removeRepo(url: repo.indexUrl) }
        }

        let repo = try await measure("repo.add") { try await host.addRepo(url: repoIndexURL) }
        #expect(try await host.repos().contains(repo))
        let available = try await measure("ext.listAvailable") { try await host.availableExtensions() }
        #expect(available.contains { $0.pkgName == packageName })

        let installed = try await measure("ext.install") {
            try await host.install(InstallParams(pkgName: packageName, repoIndexUrl: repo.indexUrl)) { progress in
                print("NETWORK install phase \(progress.phase.rawValue)")
            }
        }
        if !installed.isTrusted {
            let trusted = try await measure("ext.trust") {
                try await host.trust(TrustParams(pkgName: packageName, versionCode: installed.versionCode, signatureHash: installed.signatureHash ?? ""))
            }
            #expect(trusted.isTrusted)
        }
        let sources = try await measure("source.list") { try await host.sources() }
        let source = try #require(sources.first { $0.pkgName == packageName && $0.lang == sourceLang } ?? sources.first { $0.pkgName == packageName })

        let popular = try await measure("source.popular p1") { try await host.popular(BrowseParams(sourceId: source.id, page: 1)) }
        #expect(!popular.mangas.isEmpty)
        // Some entries have no chapters to read here (licensed, or hosted elsewhere): take the first
        // one that has pages.
        for (index, manga) in popular.mangas.prefix(5).enumerated() {
            let suffix = index == 0 ? "" : " (entry \(index + 1))"
            let update = try await measure("source.mangaUpdate\(suffix)") {
                try await host.mangaUpdate(MangaUpdateParams(sourceId: source.id, manga: manga))
            }
            guard let chapter = update.chapters.last else { continue }
            let pages: [Page]
            do {
                pages = try await measure("source.pages\(suffix)") { try await host.pages(ChapterParams(sourceId: source.id, chapter: chapter)) }
            } catch let error as HostError {
                print("NETWORK \(manga.title): no pages (\(error.code): \(error.message))")
                continue
            }
            guard let first = pages.first else { continue }
            let image = try await measure("source.fetchImage") { try await host.fetchImage(PageParams(sourceId: source.id, page: first)) }
            print("NETWORK \(source.name) (\(source.lang)): \(popular.mangas.count) entries; \(update.manga.title): \(update.chapters.count) chapters, \(pages.count) pages; image \(image.mimeType ?? "?") \(image.size) bytes")
            let last = try await measure("source.fetchImage last") {
                try await host.fetchImage(PageParams(sourceId: source.id, page: pages[pages.count - 1]))
            }
            return Result(sourceId: source.id, pages: pages, image: image, last: last, times: times)
        }
        throw HostError(code: .notFound, message: "None of the first popular entries had pages")
    }
}
