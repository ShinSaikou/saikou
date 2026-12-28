import Foundation
import SwiftUI

enum AutomaticBackups {
    static let directory = URL.applicationSupportDirectory.appending(path: "AutomaticBackups", directoryHint: .isDirectory)

    static func files() -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return urls.filter { $0.pathExtension == "tachibk" && $0.lastPathComponent.hasPrefix("com.shinsaikou_") }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    @MainActor static func runIfDue(_ library: Library, runtime: RuntimeModel) async {
        let defaults = UserDefaults.standard
        let hours = defaults.integer(forKey: "automaticBackup.hours")
        let last = defaults.double(forKey: "automaticBackup.last")
        guard hours > 0, !library.transferring, library.listings.values.contains(where: { !$0.book.isLocal }),
              Date.now.timeIntervalSince1970 - last >= Double(hours) * 3600 else { return }
        library.transferring = true
        defer { library.transferring = false }
        do {
            let catalogs = await runtime.backupCatalogs()
            let bytes = try await library.snapshot().backup(catalogs: catalogs ?? [])
            try Task.checkCancellation()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let destination = directory.appending(path: "com.shinsaikou_\(Date.now.millis).tachibk")
            try bytes.write(to: destination, options: [.atomic, .completeFileProtection])
            defaults.set(Date.now.timeIntervalSince1970, forKey: "automaticBackup.last")
            let keep = defaults.object(forKey: "automaticBackup.keep") as? Int ?? 4
            for file in files().dropFirst(max(1, keep)) where file != destination {
                try FileManager.default.removeItem(at: file)
            }
        } catch is CancellationError {} catch { library.error = error.localizedDescription }
    }
}

struct SavedBackups: View {
    @State private var files = AutomaticBackups.files()
    var body: some View {
        SettingsPage("Automatic backups") {
            if files.isEmpty { Text("No automatic backups yet.") }
            ForEach(files, id: \.self) { file in
                HStack {
                    OptionLink("Restore backup", .settingsBackupRestore,
                               (try? file.resourceValues(forKeys: [.creationDateKey]).creationDate?.formatted()) ?? file.lastPathComponent) {
                        RestoreScreen(initialFile: file)
                    }
                    ShareLink(item: file) { Label("Export", image: .share).labelStyle(.iconOnly) }
                }
            }
        }
    }
}
