import Foundation
import Synchronization

/// The extension host running in the app's embedded VM.
///
/// `start` boots it once per process (a process can create only one VM); later calls return the
/// same host. Calls go to the host as JSON-RPC and come back as typed values; a failed call throws
/// the host's `HostError`, and cancelling the calling task cancels the call in the host too.
public actor ExtensionHost {
    /// How long the VM and the host took to start.
    public nonisolated let bootDuration: Duration
    public nonisolated let configuration: HostConfiguration
    nonisolated let bridge: HostBridge

    private init(bridge: HostBridge, bootDuration: Duration, configuration: HostConfiguration) {
        self.bridge = bridge
        self.bootDuration = bootDuration
        self.configuration = configuration
    }

    /// The host's events from now on (install progress, toasts). Each access is a new stream that
    /// gets every event; it ends when its consumer stops iterating.
    public nonisolated var events: AsyncStream<HostEvent> {
        bridge.events()
    }

    /// The URLSession side of extension HTTP.
    @_spi(Testing) public nonisolated var network: HostNetwork {
        bridge.network
    }

    // MARK: - Start

    private enum Launch: Sendable {
        case idle
        case starting(Task<ExtensionHost, any Error>)
        case running(ExtensionHost)
        case failed(RuntimeError)
    }

    private static let launch = Mutex<Launch>(.idle)

    /// Starts the VM and the host, off the calling thread, and returns the host. A second call
    /// returns the running host, or joins a start in progress. When a start fails before the VM was
    /// created (`RuntimeError.allowsRetry`), the next call tries again; after that, every call throws
    /// the first failure.
    ///
    /// - Parameter configuration: where the runtime is; nil for the one in the app bundle.
    public static func start(configuration: HostConfiguration? = nil) async throws -> ExtensionHost {
        let task = try launch.withLock { state throws(RuntimeError) -> Task<ExtensionHost, any Error> in
            switch state {
            case .running(let host):
                return Task { host }
            case .starting(let task):
                return task
            case .failed(let error):
                throw error
            case .idle:
                let task = Task<ExtensionHost, any Error>.detached(priority: .userInitiated) {
                    let host: ExtensionHost
                    do {
                        host = try await boot(configuration)
                    } catch let error as RuntimeError {
                        launch.withLock { $0 = error.allowsRetry ? .idle : .failed(error) }
                        throw error
                    }
                    launch.withLock { $0 = .running(host) }
                    return host
                }
                state = .starting(task)
                return task
            }
        }
        return try await task.value
    }

    /// The running host, if `start` has finished.
    public static var running: ExtensionHost? {
        launch.withLock { state in
            if case .running(let host) = state { host } else { nil }
        }
    }

    private static func boot(_ given: HostConfiguration?) async throws(RuntimeError) -> ExtensionHost {
        let configuration = if let given { given } else { try HostConfiguration.bundled() }
        try configuration.createDirectories()
        let options = try configuration.vmOptions()
        let startConfiguration = try configuration.startConfiguration()
        let clock = ContinuousClock()
        let began = clock.now
        try await HostBridge.shared.startVM(options: options, bridgeClass: configuration.bridgeClass, configuration: startConfiguration)
        return ExtensionHost(bridge: HostBridge.shared, bootDuration: clock.now - began, configuration: configuration)
    }

    // MARK: - Calls

    /// Calls `method` with `params` and decodes its result.
    ///
    /// - Throws: `HostError` when the host answers with an error; `CancellationError` when the task
    ///   is cancelled (the host gets `rpc.cancel`); `RuntimeError` when the call can't be sent or
    ///   its reply can't be read.
    public func call<Params: Encodable & Sendable, Result: Decodable & Sendable>(_ method: String, _ params: Params) async throws -> Result {
        let reply = try await bridge.call(method: method) { id in
            do {
                return try HostBridge.encodeRequest(id: id, method: method, params: params)
            } catch {
                throw RuntimeError.malformedReply(method: method, detail: "the request could not be encoded: \(error)")
            }
        }
        let decoded: Reply<Result>
        do {
            decoded = try JSONDecoder().decode(Reply<Result>.self, from: reply)
        } catch {
            throw RuntimeError.malformedReply(method: method, detail: String(describing: error))
        }
        if let error = decoded.error { throw error }
        if let result = decoded.result { return result }
        if let empty = Empty() as? Result { return empty }
        throw RuntimeError.malformedReply(method: method, detail: "no result and no error")
    }

    /// Calls `method` without parameters.
    public func call<Result: Decodable & Sendable>(_ method: String) async throws -> Result {
        try await call(method, Empty())
    }
}

/// A JSON-RPC response: `result` or `error`.
private struct Reply<Result: Decodable>: Decodable {
    var result: Result?
    var error: HostError?
}
