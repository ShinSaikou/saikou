import BackgroundTasks
import Network
import UIKit

/// The library update that runs on its own. iOS decides when the app may work in the background, so
/// an update that is due also runs when the app is opened, and one that was cut short goes on later.
@MainActor enum AutomaticUpdate {
    static let short = "com.shinsaikou.refresh", long = "com.shinsaikou.update"

    static func due(_ rules: UpdateRules, _ defaults: UserDefaults = .standard) -> Date? {
        guard rules.hours > 0 else { return nil }
        if Library.interrupted { return .distantPast }
        return Date(timeIntervalSince1970: defaults.double(forKey: Library.lastUpdate) + Double(rules.hours) * 3600)
    }

    /// Whether the phone is connected the way the settings ask for.
    static func allowed(_ rules: UpdateRules, _ path: NWPath) -> Bool {
        path.status == .satisfied && !(rules.wifi && path.usesInterfaceType(.cellular)) && !(rules.unmetered && path.isExpensive)
    }

    private static func powered(_ rules: UpdateRules) -> Bool {
        let device = UIDevice.current
        device.isBatteryMonitoringEnabled = true
        defer { device.isBatteryMonitoringEnabled = false }
        let plugged = device.batteryState == .charging || device.batteryState == .full
        return plugged || !rules.charging && !ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    /// Has to be called before the app has launched.
    static func register(_ library: Library, _ runtime: RuntimeModel) {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: long, using: .main) { task in
            nonisolated(unsafe) let task = task
            MainActor.assumeIsolated {
                let work = Task {
                    await run(library, runtime)
                    task.setTaskCompleted(success: !Library.interrupted)
                }
                task.expirationHandler = { work.cancel() }
            }
        }
    }

    /// Asks iOS for the next run: a short one, and a long one for when the phone isn't used.
    static func schedule() {
        let scheduler = BGTaskScheduler.shared
        for id in [short, long] { scheduler.cancel(taskRequestWithIdentifier: id) }
        let rules = UpdateRules.load()
        guard let date = due(rules) else { return }
        let request = BGProcessingTaskRequest(identifier: long)
        request.requiresNetworkConnectivity = true
        request.requiresExternalPower = rules.charging
        for request in [BGAppRefreshTaskRequest(identifier: short), request] {
            request.earliestBeginDate = max(date, .now)
            try? scheduler.submit(request)
        }
    }

    static func run(_ library: Library, _ runtime: RuntimeModel) async {
        let rules = UpdateRules.load()
        defer { schedule() }
        guard let date = due(rules), date <= .now, powered(rules), let path = await library.downloads?.network(), allowed(rules, path),
              let host = await runtime.readyHost() else { return }
        await library.refreshAll(host, automatic: true)
    }
}
