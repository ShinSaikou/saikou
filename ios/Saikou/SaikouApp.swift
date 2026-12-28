import BackgroundTasks
import SwiftUI

enum ChapterRefresh {
    static let identifier = "com.shinsaikou.refresh"

    static func schedule() throws {
        let scheduler = BGTaskScheduler.shared
        scheduler.cancel(taskRequestWithIdentifier: identifier)
        guard UserDefaults.standard.bool(forKey: "refreshChapters") else { return }
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = Date.now.addingTimeInterval(6 * 3600)
        try scheduler.submit(request)
    }

    @MainActor static func run(runtime: RuntimeModel, library: Library) async {
        guard UserDefaults.standard.bool(forKey: "refreshChapters") else { return }
        try? schedule()
        if let host = await runtime.readyHost() { await library.refreshAll(host) }
    }
}

@main
struct SaikouApp: App {
    @State private var runtime: RuntimeModel
    @State private var library = Library()
    @State private var downloads = Downloads()
    @State private var catalog = Catalog()
    @Environment(\.scenePhase) private var phase
    @UIApplicationDelegateAdaptor(ScreenRotation.self) private var rotation

    init() {
        StoredReaderSettings.migrate()
        // The runtime boots in the background from launch; no screen waits for it.
        let runtime = RuntimeModel()
        runtime.start()
        _runtime = State(initialValue: runtime)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .task { await library.sendPendingTracks() }
                .onChange(of: runtime.host != nil, initial: true) { downloads.host = runtime.host }
                .task(id: phase) { if phase == .active { await AutomaticBackups.runIfDue(library, runtime: runtime) } }
                .environment(runtime)
                .environment(library)
                .environment(downloads)
                .environment(catalog)
                .modifier(PrivacyGate())
                .modifier(AppAppearance())
        }
        .onChange(of: phase) { _, value in
            if value == .background && UserDefaults.standard.bool(forKey: "refreshChapters") {
                try? ChapterRefresh.schedule()
            }
            if value == .active {
                // The accounts can't be read while the phone is locked.
                TrackerAccounts.shared.reload()
                Task { await library.sendPendingTracks() }
            }
        }
        .backgroundTask(.appRefresh(ChapterRefresh.identifier)) { [library, runtime] in
            await ChapterRefresh.run(runtime: runtime, library: library)
        }
    }
}
