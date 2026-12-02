import Foundation
import Observation
import SaikouRuntime

/// The extension runtime's state, for the UI. The runtime starts in the background; screens show
/// where it is and never wait for it.
@MainActor
@Observable
final class RuntimeModel {
    enum State {
        case starting(since: Date)
        case running(Running)
        case failed(message: String, canRetry: Bool)
    }

    struct Running {
        /// The VM and the host's start.
        var bootDuration: Duration
        var hello: Hello
    }

    private(set) var state: State = .starting(since: .now)
    private(set) var host: ExtensionHost?
    private var starting = false

    /// Starts the runtime unless it runs or is starting.
    func start() {
        if starting || host != nil { return }
        starting = true
        state = .starting(since: .now)
        Task {
            defer { starting = false }
            do {
                let host = try await ExtensionHost.start()
                let hello = try await host.hello()
                // Extension HTTP goes through the app's URLSession.
                try await host.initialize(InitParams(nativeNet: true))
                self.host = host
                state = .running(Running(bootDuration: host.bootDuration, hello: hello))
            } catch {
                let canRetry = (error as? RuntimeError)?.allowsRetry ?? false
                state = .failed(message: error.localizedDescription, canRetry: canRetry)
            }
        }
    }
}
