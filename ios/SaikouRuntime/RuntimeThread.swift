import Foundation
import Synchronization

/// One long-lived thread with a large stack that runs jobs in order.
///
/// Every call into the VM goes through it: Swift concurrency threads have 512 KB stacks, which only
/// `host.hello` has been measured on, and a single caller means the VM attaches one app thread, not
/// one per cooperative thread. Calls into the VM return quickly (the host replies through the
/// shim's callbacks), so one thread keeps up.
final class RuntimeThread: Sendable {
    static let stackSize = 4 << 20

    private let jobs = Mutex<[@Sendable () -> Void]>([])
    private let ready = DispatchSemaphore(value: 0)

    init(name: String) {
        let thread = Thread { [self] in
            while true {
                ready.wait()
                let job = jobs.withLock { $0.removeFirst() }
                autoreleasepool { job() }
            }
        }
        thread.name = name
        thread.stackSize = Self.stackSize
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    /// Runs `job` after the jobs already queued.
    func run(_ job: @escaping @Sendable () -> Void) {
        jobs.withLock { $0.append(job) }
        ready.signal()
    }

    /// Runs `job` on the thread and returns its result.
    func perform<T: Sendable, E: Error>(_ job: @escaping @Sendable () throws(E) -> T) async throws(E) -> T {
        let result: Result<T, E> = await withCheckedContinuation { continuation in
            run {
                do throws(E) {
                    continuation.resume(returning: .success(try job()))
                } catch {
                    continuation.resume(returning: .failure(error))
                }
            }
        }
        return try result.get()
    }
}
