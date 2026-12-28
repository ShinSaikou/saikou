import Foundation
import SaikouRuntime

/// What came of the last restore.
struct RestoreReport: Codable, Equatable {
    static let key = "restore.report"

    var date = Date.now
    var added = 0
    var merged = 0
    var failed = 0
    var covers = 0
    /// Titles that are one of several sources on Android, and separate ones here.
    var groups = 0
    var settings = 0
    /// Settings only Android has. They wait for the next backup.
    var kept = 0
    /// Settings whose value this app doesn't have.
    var refused: [String] = []
    /// How many sources got their settings back.
    var sources = 0
    /// Sources of the backup without an extension here, by id.
    var missing: [String: String] = [:]
    var trackers: [Int] = []
    var extensions = ExtensionReport()
    var errors: [String] = []
    var stopped = false

    static func load(_ defaults: UserDefaults = .standard) -> Self? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Self.self, from: $0) }
    }

    func save(_ defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }
}

private struct SourceSettingsParams: Encodable, Sendable { let settings: [String: [String: JSONValue]] }
private struct SourceSettingsResult: Decodable, Sendable { let imported: Int }

extension RuntimeModel {
    func liveSources() async -> [Source] {
        guard let host = await readyHost() else { return [] }
        return (try? await withHostTimeout(.seconds(15)) { try await host.sources() }) ?? []
    }

    fileprivate func restore(_ settings: [String: SettingValues]) async throws -> Int {
        guard let host = await readyHost() else { throw ComicError.unavailable }
        let params = SourceSettingsParams(settings: settings.mapValues { $0.portable(secrets: true).mapValues(\.json) })
        let result: SourceSettingsResult = try await withHostTimeout(.seconds(30)) { try await host.call("settings.write", params) }
        return result.imported
    }
}

extension Library {
    /// Merges a backup into the library, and takes its settings and extensions along. When it throws,
    /// nothing has changed. `stage` hears what is going on.
    func restore(_ file: URL, _ options: RestoreOptions, runtime: RuntimeModel, catalog: Catalog,
                 stage: (String) -> Void) async throws -> RestoreReport {
        stage("Reading the backup file")
        let preview = try await RestorePreview.read(file, into: snapshot(), sources: runtime.liveSources(), options: options)
        if options.entries || options.categories {
            stage("Library entries")
            try await commit(preview.image)
        }
        var report = RestoreReport(added: preview.titles - preview.merged, merged: preview.merged, failed: preview.skipped,
                                   groups: preview.groups, missing: preview.missing, trackers: preview.trackers.sorted())
        if preview.invalidCatalogs > 0 {
            report.errors.append("Repositories without a valid HTTPS address, left out: \(preview.invalidCatalogs)")
        }
        for cover in preview.covers where !Task.isCancelled {
            guard await !Artwork.shared.hasChosenCover(cover.book) else { continue }
            if await chooseCover(cover.image, for: cover.book) { report.covers += 1 }
            else { report.errors.append("The cover of \(cover.book.title) could not be read") }
        }
        if !preview.settings.isEmpty {
            stage("App settings")
            let outcome = AndroidSettings.restore(preview.settings, to: SettingPlace(categories: preview.numbers))
            (report.settings, report.kept, report.refused) = (outcome.applied, outcome.kept, outcome.refused)
            catalog.preferences = .load()
            AutomaticUpdate.schedule()
            downloads?.review()
            if Notices.hidden { Notices.shared.withdraw() }
            await Accounts.shared.restore(preview.settings)
        }
        if !preview.sourceSettings.isEmpty, !Task.isCancelled {
            stage("Source settings")
            do {
                report.sources = try await runtime.restore(preview.sourceSettings)
                let lost = preview.sourceSettings.count - report.sources
                if lost > 0 { report.errors.append("Source settings that could not be stored: \(lost). Restore them again.") }
            } catch { report.errors.append("Source settings: " + message(error)) }
        }
        let install = options.install && !preview.missing.isEmpty
        if !preview.catalogs.isEmpty || install, !Task.isCancelled {
            stage("Extensions")
            if let host = await runtime.readyHost() {
                report.extensions = await catalog.restore(addresses: preview.catalogs, missing: preview.missing, install: install, host: host)
            } else { report.errors.append("Extensions: " + ComicError.unavailable.localizedDescription) }
        }
        report.stopped = Task.isCancelled
        report.save()
        return report
    }
}
