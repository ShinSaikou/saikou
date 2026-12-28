import Foundation
import SaikouRuntime

// A legacy repository can appear both in extension_repos (a directory) and as
// an extension store (its index). Keep the index supplied by the store.
enum CatalogAddress {
    static func index(_ raw: String, legacy: Bool = false) -> String? {
        let address = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: address, encodingInvalidCharacters: false),
              url.scheme?.lowercased() == "https", let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil, url.fragment == nil else { return nil }
        if legacy && !files.contains(url.lastPathComponent) {
            return url.appending(path: "repo.json").absoluteString
        }
        return url.absoluteString
    }

    private static let files = ["repo.json", "index.min.json", "index.json", "index.pb"]

    static func key(_ address: String) -> String {
        guard var url = URLComponents(string: address) else { return address }
        url.host = url.host?.lowercased()
        url.scheme = "https"
        if url.port == 443 { url.port = nil }
        var path = url.percentEncodedPath
        while path.hasSuffix("/") { path.removeLast() }
        if let file = files.first(where: { path.hasSuffix("/" + $0) }) { path.removeLast(file.count + 1) }
        url.percentEncodedPath = path
        return url.string ?? address
    }
}

protocol CatalogHost: Sendable {
    func repos() async throws -> [Repo]
    func sources() async throws -> [Source]
    func installedExtensions() async throws -> [InstalledExtension]
    func availableExtensions(_ params: ListAvailableParams) async throws -> [AvailableExtension]
    func refreshRepos() async throws -> [String]
    func addRepo(url: String) async throws -> Repo
    func install(_ params: InstallParams, updating: Bool,
                 progress: (@Sendable (ExtensionProgress) -> Void)?) async throws -> InstalledExtension
}

extension ExtensionHost: CatalogHost {}

extension Catalog {
    func missingSources(in library: Library) -> [String: String] {
        var missing: [String: String] = [:]
        for item in library.listings.values {
            guard case .online(let source, _) = item.book.origin,
                  source.id != "0", source.id != "6969", !sourceIDs.contains(source.id) else { continue }
            missing[source.id] = source.name
        }
        return missing
    }

    // Only the addresses approved on the restore screen go to repo.add. The runtime
    // fetches the real metadata and verifies packages. Never import trust from a file.
    func restore(addresses: [String], missing: [String: String], install: Bool, host: any CatalogHost) async -> [String] {
        guard busy == nil else { return ["Extensions are busy. Try again in Browse."] }
        busy = "Checking repositories…"
        defer { busy = nil }
        error = nil
        var report: [String] = []
        do {
            let before = try await withHostTimeout(.seconds(15)) { try await host.repos() }
            var known = Set(before.map { CatalogAddress.key($0.indexUrl) })
            if install && !missing.isEmpty && !before.isEmpty {
                busy = "Refreshing repositories…"
                do {
                    let failed = try await withHostTimeout(.seconds(90)) { try await host.refreshRepos() }
                    for url in failed { report.append("Couldn’t refresh \(url). Using cached offers.") }
                } catch { report.append("Repository refresh failed. \(message(error))") }
            }
            var added: [Repo] = []
            for address in addresses {
                try Task.checkCancellation()
                guard let url = CatalogAddress.index(address), known.insert(CatalogAddress.key(url)).inserted else { continue }
                busy = "Adding \(url)…"
                do {
                    let repo = try await withHostTimeout(.seconds(90)) { try await host.addRepo(url: url) }
                    known.insert(CatalogAddress.key(repo.indexUrl))
                    added.append(repo)
                    report.append("Added \(repo.indexUrl)")
                } catch { report.append("Couldn’t add \(url). \(message(error))") }
            }
            try await reload(host, includeOffers: true)
            if install && !missing.isEmpty {
                let jobs = matches(missing: missing, before: before, added: added)
                for (i, offer) in jobs.enumerated() {
                    try Task.checkCancellation()
                    busy = "Installing \(i + 1) of \(jobs.count) · \(offer.name)"
                    let params = InstallParams(pkgName: offer.pkgName, repoIndexUrl: offer.repoIndexUrl)
                    do {
                        let item = try await withHostTimeout(.seconds(120)) {
                            try await host.install(params, updating: false, progress: nil)
                        }
                        report.append("Installed \(item.name)")
                    } catch { report.append("Couldn’t install \(offer.name). \(message(error))") }
                }
                if !jobs.isEmpty { try await reload(host) }
            }
            let remaining = missing.filter { !sourceIDs.contains($0.key) }
            let trust = installed.filter { item in
                !item.isTrusted && (item.sources.contains { remaining[$0.id] != nil } ||
                    available.contains { $0.pkgName == item.pkgName && $0.sources.contains { remaining[$0.id] != nil } })
            }
            if !trust.isEmpty {
                report.append("Review trust in Extensions for " + trust.map(\.name).joined(separator: ", "))
            }
            if !remaining.isEmpty {
                report.append("Missing sources (\(remaining.count)) · " + remaining.values.sorted().joined(separator: ", "))
            } else if !missing.isEmpty { report.append("All sources are available.") }
        } catch { report.append("Extension setup incomplete. \(message(error))") }
        return report
    }

    // Match exact 64-bit IDs, never display names. Prefer the existing catalog with
    // its original key, then newly approved catalogs. Leave on-disk packages alone.
    private func matches(missing: [String: String], before: [Repo], added: [Repo]) -> [AvailableExtension] {
        let onDisk = Set(installed.map(\.pkgName))
        var wanted = Set(missing.keys).subtracting(sourceIDs)
        var packages = Set<String>()
        var jobs: [AvailableExtension] = []
        for candidates in [before, added] {
            let approved = Set(candidates.filter { candidate in
                repos.contains { $0.enabled && $0.indexUrl == candidate.indexUrl &&
                    $0.signingKeyFingerprint == candidate.signingKeyFingerprint }
            }.map(\.indexUrl))
            for offer in available where approved.contains(offer.repoIndexUrl) {
                guard offer.sources.contains(where: { wanted.contains($0.id) }) else { continue }
                wanted.subtract(offer.sources.map(\.id))
                if !onDisk.contains(offer.pkgName) && packages.insert(offer.pkgName).inserted { jobs.append(offer) }
            }
        }
        return jobs
    }
}
