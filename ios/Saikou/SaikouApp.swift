import SwiftUI

@main
struct SaikouApp: App {
    @State private var runtime: RuntimeModel
    @State private var library: Library
    @State private var downloads: Downloads
    @State private var catalog = Catalog()
    @Environment(\.scenePhase) private var phase
    @UIApplicationDelegateAdaptor(ScreenRotation.self) private var rotation

    init() {
        StoredReaderSettings.migrate()
        Rules.migrate()
        // The runtime boots in the background from launch; no screen waits for it.
        let runtime = RuntimeModel()
        runtime.start()
        let library = Library(), downloads = Downloads()
        library.downloads = downloads
        Notices.shared.begin(library)
        AutomaticUpdate.register(library, runtime)
        _runtime = State(initialValue: runtime)
        _library = State(initialValue: library)
        _downloads = State(initialValue: downloads)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .task { await library.sendPendingTracks() }
                .onChange(of: runtime.host != nil, initial: true) { downloads.host = runtime.host }
                .task(id: phase) {
                    guard phase == .active else { return }
                    await AutomaticBackups.runIfDue(library, runtime: runtime)
                    await AutomaticUpdate.run(library, runtime)
                }
                .environment(runtime)
                .environment(library)
                .environment(downloads)
                .environment(catalog)
                .modifier(PrivacyGate())
                .modifier(AppAppearance())
        }
        .onChange(of: phase) { _, value in
            if value == .background { AutomaticUpdate.schedule() }
            if value == .active {
                // The accounts can't be read while the phone is locked.
                TrackerAccounts.shared.reload()
                downloads.resume()
                Task { await library.sendPendingTracks() }
            }
        }
        .backgroundTask(.appRefresh(AutomaticUpdate.short)) { [library, runtime] in
            await AutomaticUpdate.run(library, runtime)
        }
    }
}
