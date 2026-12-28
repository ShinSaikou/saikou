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

    // The runtime fetches the real metadata of each address and verifies the packages. Never import
    // trust from a file. Installs come only from the repositories that were there before: the backup's
    // own ones wait for a tap in the report.
    func restore(addresses: [String], missing: [String: String], install: Bool, host: any CatalogHost) async -> ExtensionReport {
        var report = ExtensionReport()
        guard busy == nil else {
            report.errors.append("Extensions are busy. Try again in Browse.")
            return report
        }
        busy = "Checking repositories…"
        defer { busy = nil }
        error = nil
        do {
            let before = try await withHostTimeout(.seconds(15)) { try await host.repos() }
            var known = Set(before.map { CatalogAddress.key($0.indexUrl) })
            if install && !missing.isEmpty && !before.isEmpty {
                busy = "Refreshing repositories…"
                do { report.unread = try await withHostTimeout(.seconds(90)) { try await host.refreshRepos() } }
                catch { report.errors.append("Repository refresh failed. \(message(error))") }
            }
            for address in addresses {
                try Task.checkCancellation()
                guard let url = CatalogAddress.index(address), known.insert(CatalogAddress.key(url)).inserted else { continue }
                busy = "Adding \(url)…"
                do {
                    let repo = try await withHostTimeout(.seconds(90)) { try await host.addRepo(url: url) }
                    known.insert(CatalogAddress.key(repo.indexUrl))
                    report.added.append(repo.indexUrl)
                } catch { report.errors.append("Couldn’t add \(url). \(message(error))") }
            }
            try await reload(host, includeOffers: true)
            guard install, !missing.isEmpty else { return report }
            var wanted = Set(missing.keys).subtracting(sourceIDs)
            // One whose key has changed since counts as new.
            let own = Set(repos.filter { repo in
                before.contains { $0.indexUrl == repo.indexUrl && $0.signingKeyFingerprint == repo.signingKeyFingerprint }
            }.map(\.indexUrl))
            let jobs = offers(for: &wanted, from: own)
            report.waiting = offers(for: &wanted, from: Set(repos.map(\.indexUrl)).subtracting(own)).map { offer in
                ExtensionReport.Waiting(package: offer.pkgName, name: offer.name, repository: offer.repoIndexUrl,
                                        title: repos.first { $0.indexUrl == offer.repoIndexUrl }?.name ?? "")
            }
            await self.install(jobs, host: host, into: &report)
            if !jobs.isEmpty { try await reload(host) }
            report.notFound = missing.filter { wanted.contains($0.key) }.values.sorted()
            report.untrusted = installed.filter { item in
                let ids = item.sources.map(\.id) + available.filter { $0.pkgName == item.pkgName }.flatMap(\.sources).map(\.id)
                return !item.isTrusted && ids.contains { missing[$0] != nil }
            }.map(\.name)
        } catch { report.errors.append("Extension setup incomplete. \(message(error))") }
        return report
    }

    /// Installs what the report left for a tap.
    func installWaiting(_ report: ExtensionReport, host: any CatalogHost) async -> ExtensionReport {
        guard busy == nil else { return report }
        busy = "Refreshing repositories…"
        defer { busy = nil }
        var report = report
        // The report may be from an earlier start, before any repository was read.
        do { try await reload(host, includeOffers: true) }
        catch {
            let note = "Repository refresh failed. \(message(error))"
            if !report.errors.contains(note) { report.errors.append(note) }
            return report
        }
        // Each from the repository it was listed with, and no other.
        let jobs = available.filter { offer in report.waiting.contains { $0.package == offer.pkgName && $0.repository == offer.repoIndexUrl } }
        report.waiting.removeAll { row in jobs.contains { $0.pkgName == row.package } }
        await install(jobs, host: host, into: &report)
        try? await reload(host, includeOffers: true)
        return report
    }

    private func install(_ jobs: [AvailableExtension], host: any CatalogHost, into report: inout ExtensionReport) async {
        for (i, offer) in jobs.enumerated() where !Task.isCancelled {
            busy = "Installing \(i + 1) of \(jobs.count) · \(offer.name)"
            let params = InstallParams(pkgName: offer.pkgName, repoIndexUrl: offer.repoIndexUrl)
            do {
                let item = try await withHostTimeout(.seconds(120)) { try await host.install(params, updating: false, progress: nil) }
                report.installed.append(item.name)
                if !item.isTrusted, !report.untrusted.contains(item.name) { report.untrusted.append(item.name) }
            } catch {
                report.failed.append(offer.name)
                report.errors.append("Couldn’t install \(offer.name). \(message(error))")
            }
        }
    }

    /// Match exact 64-bit IDs, never display names, and leave the packages alone that are there already.
    private func offers(for wanted: inout Set<String>, from repositories: Set<String>) -> [AvailableExtension] {
        let onDisk = Set(installed.map(\.pkgName)), enabled = Set(repos.filter(\.enabled).map(\.indexUrl))
        var packages = Set<String>()
        var jobs: [AvailableExtension] = []
        for offer in available where enabled.contains(offer.repoIndexUrl) && repositories.contains(offer.repoIndexUrl) {
            guard offer.sources.contains(where: { wanted.contains($0.id) }) else { continue }
            wanted.subtract(offer.sources.map(\.id))
            if !onDisk.contains(offer.pkgName) && packages.insert(offer.pkgName).inserted { jobs.append(offer) }
        }
        return jobs
    }
}

/// What came of the repositories and extensions of a restore.
struct ExtensionReport: Codable, Equatable {
    /// An extension that only a repository of the backup offers.
    struct Waiting: Codable, Equatable {
        let package: String
        let name: String
        let repository: String
        let title: String
    }

    /// The repositories that were added.
    var added: [String] = []
    var installed: [String] = []
    /// Installed, and waiting for their signer to be trusted.
    var untrusted: [String] = []
    /// Sources that no repository has an extension for.
    var notFound: [String] = []
    var failed: [String] = []
    /// Repositories whose list couldn't be fetched again.
    var unread: [String] = []
    var waiting: [Waiting] = []
    var errors: [String] = []

    /// All of it in a few lines, for the list of extensions.
    var summary: String {
        var lines: [String] = []
        func line(_ title: String, _ names: [String]) { if !names.isEmpty { lines.append(title + ": " + names.joined(separator: ", ")) } }
        line("Installed", installed)
        line("Trust to use", untrusted)
        line("Not in any repository", notFound)
        line("Left out, as the repository has another key now", waiting.map(\.name))
        lines += errors
        return lines.isEmpty ? "All sources are available." : lines.joined(separator: "\n")
    }
}
