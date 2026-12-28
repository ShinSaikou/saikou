import Foundation
import SaikouRuntime
import Testing

/// The VM and the host, offline. Every test shares the process's one host (the app may have
/// started it already).
@Suite(.serialized, .timeLimit(.minutes(3)))
struct RuntimeTests {
    @Test func bootsOncePerProcess() async throws {
        let host = try await ExtensionHost.start()
        #expect(host.bootDuration > .zero)
        let again = try await ExtensionHost.start()
        #expect(again === host)
        #expect(ExtensionHost.running === host)
        print("RUNTIME boot \(host.bootDuration.seconds) s, footprint \(memoryFootprint().map { $0 >> 20 } ?? 0) MB")
    }

    @Test func saysHello() async throws {
        let host = try await ExtensionHost.start()
        let hello = try await host.hello()
        #expect(hello.protocolVersion == 1)
        #expect(hello.jvm.contains("OpenJ9"))
        #expect(hello.libVersionMin <= hello.libVersionMax)
        #expect(!hello.hostVersion.isEmpty)
        print("RUNTIME hello: host \(hello.hostVersion), \(hello.jvm), lib \(hello.libVersionMin) to \(hello.libVersionMax), engines \(hello.engines)")
    }

    @Test func initializesWithNativeNetworking() async throws {
        let host = try await ExtensionHost.start()
        try await host.initialize(InitParams(userAgent: HostConfiguration.userAgent))
    }

    @Test func throwsTheHostsErrors() async throws {
        let host = try await ExtensionHost.start()
        let unknown = await #expect(throws: HostError.self) {
            let _: Empty = try await host.call("no.suchMethod")
        }
        #expect(unknown?.code == .methodNotFound)
        let invalid = await #expect(throws: HostError.self) {
            let _: MangasPage = try await host.call("source.popular", Empty())
        }
        #expect(invalid?.code == .invalidParams)
        let missing = await #expect(throws: HostError.self) {
            _ = try await host.popular(BrowseParams(sourceId: "1"))
        }
        #expect(missing?.code == .sourceNotFound)
    }

    @Test func aCancelledTaskSendsNothing() async throws {
        let host = try await ExtensionHost.start()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await host.hello()
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        // The host still answers the next call.
        _ = try await host.hello()
    }
}

extension Duration {
    var seconds: String {
        let (whole, attoseconds) = components
        return String(format: "%.2f", Double(whole) + Double(attoseconds) / 1e18)
    }
}
