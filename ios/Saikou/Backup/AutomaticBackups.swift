import Foundation

enum AutomaticBackups {
    static let hoursKey = "automaticBackup.hours", keepKey = "automaticBackup.keep", lastKey = "automaticBackup.last"
    static let usualHours = 12, usualKeep = 4
    static let directory = URL.applicationSupportDirectory.appending(path: "AutomaticBackups", directoryHint: .isDirectory)

    struct File: Identifiable {
        let url: URL
        let date: Date
        let bytes: Int
        var id: URL { url }
        var time: String { date.formatted(date: .abbreviated, time: .shortened) }
        var size: String { bytes.formatted(.byteCount(style: .file)) }
    }

    /// The newest first.
    static func files(in directory: URL = directory) -> [File] {
        let keys: Set<URLResourceKey> = [.creationDateKey, .fileSizeKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys))) ?? []
        return urls.filter { $0.pathExtension == "tachibk" && $0.lastPathComponent.hasPrefix("com.shinsaikou_") }.map { url in
            let values = try? url.resourceValues(forKeys: keys)
            return File(url: url, date: values?.creationDate ?? .distantPast, bytes: values?.fileSize ?? 0)
        }.sorted { $0.date > $1.date }
    }

    static func name(_ date: Date = .now) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HH-mm"
        return "com.shinsaikou_\(formatter.string(from: date)).tachibk"
    }

    static func due(_ defaults: UserDefaults = .standard, now: Date = .now) -> Bool {
        let hours = defaults.object(forKey: hoursKey) as? Int ?? usualHours
        return hours > 0 && now.timeIntervalSince1970 - defaults.double(forKey: lastKey) >= Double(hours) * 3600
    }

    @MainActor static func runIfDue(_ library: Library, runtime: RuntimeModel) async {
        let defaults = UserDefaults.standard
        guard due(defaults), !library.transferring, library.listings.values.contains(where: { !$0.book.isLocal }) else { return }
        library.transferring = true
        defer { library.transferring = false }
        do {
            let backup = try await library.backup(runtime: runtime)
            try Task.checkCancellation()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let destination = directory.appending(path: name())
            try backup.data.write(to: destination, options: [.atomic, .completeFileProtection])
            defaults.set(Date.now.timeIntervalSince1970, forKey: lastKey)
            // One without all of its parts must not push out a complete one.
            guard backup.omitted.isEmpty else { return }
            let keep = defaults.object(forKey: keepKey) as? Int ?? usualKeep
            for file in files().dropFirst(max(2, keep)) where file.url != destination { try FileManager.default.removeItem(at: file.url) }
        } catch is CancellationError {} catch { library.error = error.localizedDescription }
    }
}
