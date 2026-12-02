import Foundation
internal import SaikouJVM
import Synchronization
import os

/// The app's side of the shim: starts the VM, sends calls, and receives replies, events and HTTP
/// requests through the shim's C callbacks.
///
/// There is one per process (the shim holds one set of callbacks, and the VM can be created once),
/// and it is never freed: the callbacks' context points at it for the life of the process.
final class HostBridge: Sendable {
    static let shared = HostBridge()

    let network: HostNetwork
    private let thread = RuntimeThread(name: "saikou-runtime")
    private let pending = Mutex<[Int64: PendingCall]>([:])
    private let subscribers = Mutex<Subscribers>(Subscribers())
    private let nextId = Atomic<Int64>(1)
    private static let log = Logger(subsystem: "com.shinsaikou", category: "runtime")

    private enum PendingCall {
        /// The id is taken; the request is not sent yet.
        case reserved
        /// Sent; the caller waits for the reply.
        case waiting(CheckedContinuation<Data, any Error>, method: String)
        /// The caller's task was cancelled before the request was sent: it never will be.
        case cancelledEarly
    }

    private struct Subscribers {
        var next: UInt64 = 0
        var streams: [UInt64: AsyncStream<HostEvent>.Continuation] = [:]
    }

    private init() {
        network = HostNetwork { id, meta, body in
            HostBridge.deliverFetchResult(id: id, meta: meta, body: body)
        }
    }

    // MARK: - Start

    /// Boots the VM and starts the host, on the runtime thread. Blocks that thread until the host
    /// runs or fails.
    func startVM(options: [String], bridgeClass: String, configuration: Data) async throws(RuntimeError) {
        try await thread.perform { () throws(RuntimeError) in
            let callbacks = self.callbacks()
            // The shim copies every argument.
            let strings = options.map { strdup($0) }
            defer { strings.forEach { free($0) } }
            if strings.contains(where: { $0 == nil }) { throw .preparationFailed("out of memory") }
            let pointers = strings.map { UnsafePointer($0) }
            let errorSize = 1024
            let error = UnsafeMutablePointer<CChar>.allocate(capacity: errorSize)
            defer { error.deallocate() }
            error.initialize(to: 0)
            let status = pointers.withUnsafeBufferPointer { optionList in
                configuration.withUnsafeBytes { config in
                    sk_jvm_start(nil, optionList.baseAddress, Int32(optionList.count), bridgeClass,
                                 config.bindMemory(to: UInt8.self).baseAddress, config.count, callbacks, error, errorSize)
                }
            }
            switch status {
            case 0: return
            // Nothing was created and the shim accepts another start.
            case -2: throw .preparationFailed(String(cString: error))
            default: throw .startFailed(String(cString: error))
            }
        }
    }

    private func callbacks() -> sk_jvm_callbacks {
        // They run on the VM's threads, which have no autorelease pool of their own.
        sk_jvm_callbacks(
            context: Unmanaged.passUnretained(self).toOpaque(),
            complete: { context, id, bytes, length in
                autoreleasepool {
                    HostBridge.from(context).complete(id: id, reply: Data(bytes: bytes, length: length))
                }
            },
            emit: { context, bytes, length in
                autoreleasepool {
                    HostBridge.from(context).emit(Data(bytes: bytes, length: length))
                }
            },
            fetch: { context, id, meta, metaLength, body, bodyLength in
                autoreleasepool {
                    // The body is ours to free: Data takes it.
                    let request = body.map { Data(bytesNoCopy: $0, count: bodyLength, deallocator: .free) }
                    HostBridge.from(context).network.fetch(id: id, meta: Data(bytes: meta, length: metaLength), body: request)
                }
            },
            fetch_cancel: { context, id in
                autoreleasepool {
                    HostBridge.from(context).network.cancel(id: id)
                }
            }
        )
    }

    private static func from(_ context: UnsafeMutableRawPointer?) -> HostBridge {
        Unmanaged<HostBridge>.fromOpaque(context!).takeUnretainedValue()
    }

    // MARK: - Calls

    /// Sends `method` and returns the host's reply. Cancelling the task sends `rpc.cancel` and throws
    /// `CancellationError` at once; the host's own reply is then dropped.
    func call(method: String, request makeRequest: (_ id: Int64) throws -> Data) async throws -> Data {
        let id = nextId.wrappingAdd(1, ordering: .relaxed).oldValue
        let request = try makeRequest(id)
        pending.withLock { $0[id] = .reserved }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                send(id: id, method: method, request: request, continuation: continuation)
            }
        } onCancel: {
            cancel(id: id)
        }
    }

    private func send(id: Int64, method: String, request: Data, continuation: CheckedContinuation<Data, any Error>) {
        let send = pending.withLock { calls -> Bool in
            guard case .reserved = calls[id] else {
                calls[id] = nil
                return false
            }
            calls[id] = .waiting(continuation, method: method)
            return true
        }
        guard send else {
            continuation.resume(throwing: CancellationError())
            return
        }
        thread.run { [self] in
            if !Self.sendToVM(id: id, request: request) {
                fail(id: id, with: RuntimeError.sendFailed(method: method))
            }
        }
    }

    private func cancel(id: Int64) {
        let continuation = pending.withLock { calls -> CheckedContinuation<Data, any Error>? in
            switch calls[id] {
            case .reserved:
                calls[id] = .cancelledEarly
                return nil
            case .waiting(let continuation, _):
                calls[id] = nil
                return continuation
            case .cancelledEarly, nil:
                return nil
            }
        }
        guard let continuation else { return }
        continuation.resume(throwing: CancellationError())
        // The host answers rpc.cancel; nobody waits for that reply, so it is dropped.
        let cancelId = nextId.wrappingAdd(1, ordering: .relaxed).oldValue
        guard let request = try? Self.encodeRequest(id: cancelId, method: "rpc.cancel", params: CancelParams(id: String(id))) else { return }
        thread.run {
            if !Self.sendToVM(id: cancelId, request: request) { Self.log.error("rpc.cancel for call \(id) could not be sent") }
        }
    }

    private func fail(id: Int64, with error: any Error) {
        let continuation = pending.withLock { calls -> CheckedContinuation<Data, any Error>? in
            guard case .waiting(let continuation, _) = calls[id] else { return nil }
            calls[id] = nil
            return continuation
        }
        continuation?.resume(throwing: error)
    }

    private func complete(id: Int64, reply: Data) {
        let continuation = pending.withLock { calls -> CheckedContinuation<Data, any Error>? in
            guard case .waiting(let continuation, _) = calls[id] else { return nil }
            calls[id] = nil
            return continuation
        }
        continuation?.resume(returning: reply)
    }

    static func encodeRequest<Params: Encodable>(id: Int64, method: String, params: Params) throws -> Data {
        try JSONEncoder().encode(RPCRequest(id: String(id), method: method, params: params))
    }

    private static func sendToVM(id: Int64, request: Data) -> Bool {
        request.withUnsafeBytes { bytes in
            sk_jvm_call(id, bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count) == 0
        }
    }

    // MARK: - Events

    /// A new stream of the host's events from now on. Each subscriber gets every event.
    func events() -> AsyncStream<HostEvent> {
        let (stream, continuation) = AsyncStream.makeStream(of: HostEvent.self, bufferingPolicy: .bufferingNewest(256))
        let key = subscribers.withLock { subscribers in
            let key = subscribers.next
            subscribers.next += 1
            subscribers.streams[key] = continuation
            return key
        }
        continuation.onTermination = { [weak self] _ in
            self?.subscribers.withLock { _ = $0.streams.removeValue(forKey: key) }
        }
        return stream
    }

    private func emit(_ bytes: Data) {
        let event: HostEvent
        do {
            event = try JSONDecoder().decode(HostEvent.self, from: bytes)
        } catch {
            Self.log.error("an event could not be read: \(String(describing: error), privacy: .public)")
            return
        }
        let streams = subscribers.withLock { Array($0.streams.values) }
        for stream in streams { stream.yield(event) }
    }

    // MARK: - HTTP

    /// Queues a fetch result in the shim, which takes a malloc'd copy of the body.
    private static func deliverFetchResult(id: Int64, meta: Data, body: Data?) {
        var meta = meta
        var copy: UnsafeMutablePointer<UInt8>?
        if let body, !body.isEmpty {
            copy = malloc(body.count)?.bindMemory(to: UInt8.self, capacity: body.count)
            if let copy {
                body.copyBytes(to: copy, count: body.count)
            } else {
                let failure = HostError(code: .internal, message: "Out of memory: a \(body.count)-byte response could not be kept", retryable: true)
                meta = HostNetwork.resultJSON(FetchResult(id: String(id), error: failure))
            }
        }
        let length = copy == nil ? 0 : body?.count ?? 0
        let status = meta.withUnsafeBytes { bytes in
            sk_jvm_fetch_result(id, bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count, copy, length)
        }
        if status != 0 { log.error("fetch \(id): the result could not be queued") }
    }
}

private struct RPCRequest<Params: Encodable>: Encodable {
    var id: String
    var method: String
    var params: Params
}

private extension Data {
    /// A copy of bytes the shim lends for the duration of a callback.
    init(bytes: UnsafePointer<UInt8>?, length: Int) {
        if let bytes, length > 0 {
            self.init(bytes: bytes, count: length)
        } else {
            self.init()
        }
    }
}
