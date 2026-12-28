import BackgroundTasks
import UIKit

/// Lets something the reader started go on after the app was left. iOS shows how far it is, with a
/// button to stop it. Where iOS doesn't allow that, the work has the few seconds every app gets.
@MainActor final class BackgroundWork {
    private static var registered: Set<String> = []
    private static var current: [String: BackgroundWork] = [:]
    private static let prefix = "com.shinsaikou.work."

    private let name: String
    private let stop: (_ asked: Bool) -> Void
    private var task: BGContinuedProcessingTask?
    private var grace = UIBackgroundTaskIdentifier.invalid
    private var state: (done: Double, count: Int, title: String, detail: String)
    private var ended = false

    /// `stop` is called when the work can't go on: because it was stopped with iOS's button, or because
    /// the app was left and its few seconds are up. `shown` is for what was asked for: iOS shows nothing else.
    init(_ name: String, title: String, shown: Bool = true, stop: @escaping (_ asked: Bool) -> Void) {
        (self.name, self.stop) = (name, stop)
        state = (0, 1, title, "")
        grace = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            MainActor.assumeIsolated {
                // The other task may still have time.
                if self?.task == nil { self?.expire(asked: false) } else { self?.endGrace() }
            }
        }
        Self.current[name] = self
        guard shown, UIApplication.shared.applicationState == .active else { return }
        let id = Self.prefix + name
        if !Self.registered.contains(id) {
            guard BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: .main, launchHandler: { task in
                nonisolated(unsafe) let task = task
                MainActor.assumeIsolated { Self.launched(task, name) }
            }) else { return }
            Self.registered.insert(id)
        }
        let request = BGContinuedProcessingTaskRequest(identifier: id, title: title, subtitle: "")
        request.strategy = .fail
        try? BGTaskScheduler.shared.submit(request)
    }

    private static func launched(_ task: BGTask, _ name: String) {
        guard let task = task as? BGContinuedProcessingTask, let work = current[name], !work.ended else { return task.setTaskCompleted(success: true) }
        work.task = task
        // iOS says the same when it takes the time away itself. Going on by itself after the button
        // was pressed would be worse than waiting for a tap.
        task.expirationHandler = { Task { @MainActor in work.expire(asked: true) } }
        work.show()
    }

    func update(done: Double, of count: Int, title: String, detail: String) {
        state = (done, count, title, detail)
        show()
    }

    private func show() {
        guard let task else { return }
        // Parts of a chapter count too: work that doesn't move for a while is stopped.
        task.progress.totalUnitCount = Int64(state.count) * 100
        task.progress.completedUnitCount = Int64(state.done * 100)
        if task.title != state.title || task.subtitle != state.detail { task.updateTitle(state.title, subtitle: state.detail) }
    }

    func end() { finish(true) }

    private func expire(asked: Bool) {
        guard !ended else { return }
        finish(false)
        stop(asked)
    }

    private func finish(_ success: Bool) {
        guard !ended else { return }
        ended = true
        if Self.current[name] === self { Self.current[name] = nil }
        task?.setTaskCompleted(success: success)
        task = nil
        endGrace()
    }

    private func endGrace() {
        UIApplication.shared.endBackgroundTask(grace)
        grace = .invalid
    }
}
