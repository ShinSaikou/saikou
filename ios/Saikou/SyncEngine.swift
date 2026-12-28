import CryptoKit
import Foundation
import SaikouRuntime

protocol SyncStore: Sendable {
    func list() async throws -> Set<String>
    func get(_ path: String) async throws -> Data
    func put(_ path: String, data: Data) async throws
}

struct SyncState: Codable, Sendable {
    var device = UUID().uuidString.lowercased()
    var cursors: [String: Int64] = [:]
    var hashes: [String: Data] = [:]
    var lastSync: Date?
}

struct SyncRun: Sendable {
    static let root = "saikou-sync/v1/"
    let store: any SyncStore
    let sources: [Source]
    var image: LibraryImage
    var state: SyncState
    var received = 0
    var sent = 0

    private struct Step {
        let start: Int64
        let end: Int64
        let paths: [String]
        var export: String?
    }

    mutating func sync(upload: Bool) async throws {
        let paths = try await store.list()
        var snapshots: [(Int64, String, String)] = []
        var devices: [String: [Step]] = [:]
        var incomplete: [String: Int64] = [:]
        for path in paths where path.hasPrefix(Self.root) {
            let tail = String(path.dropFirst(Self.root.count))
            if let m = tail.wholeMatch(of: /snapshot-([1-9][0-9]*)-([a-zA-Z0-9-]+)\.jsonl\.gz/), let gen = Int64(m.1) {
                snapshots.append((gen, String(m.2), path))
            } else if let m = tail.wholeMatch(of: /devices\/([a-zA-Z0-9-]+)\/(0|[1-9][0-9]*)-([1-9][0-9]*)\.jsonl\.gz/),
                      let after = Int64(m.2), let last = Int64(m.3), after < last {
                devices[String(m.1), default: []].append(Step(start: after, end: last, paths: [path]))
            } else if let m = tail.wholeMatch(of: /devices\/([a-zA-Z0-9-]+)\/full-([a-zA-Z0-9-]+)\/done\.json/) {
                let id = String(m.1)
                let done = try jsonObject(await store.get(path))
                try SyncDocument.check(done)
                guard let last = done.number("lastSeq"), last >= 0, let count = done.number("parts"),
                      (1...100_000).contains(count) else { throw TransferError.invalid }
                let parts = (1...count).map { String(path.dropLast(9)) + "part-\($0).jsonl.gz" }
                if parts.allSatisfy(paths.contains) {
                    devices[id, default: []].append(Step(start: -1, end: last, paths: parts, export: String(m.2)))
                } else { incomplete[id] = max(last, incomplete[id] ?? -1) }
            }
        }
        // A missing installation's old cursor cannot be reused on a different, empty account.
        if devices.isEmpty && snapshots.isEmpty && incomplete.isEmpty { state = SyncState() }
        var ownEnd = devices[state.device]?.map(\.end).max() ?? -1
        if let (generation, id, path) = snapshots.min(by: { $0.0 == $1.0 ? $0.1 < $1.1 : $0.0 > $1.0 }) {
            let doc = try SyncDocument(await store.get(path))
            let scope = doc.header.object("scope")
            guard doc.header.string("deviceId") == id, scope.string("kind") == "snapshot",
                  scope.number("generation") == generation, let covers = scope["covers"] as? [String: Int64] else {
                throw TransferError.invalid
            }
            ownEnd = max(ownEnd, covers[state.device] ?? -1)
            if covers.contains(where: { state.cursors[$0.key, default: -1] < $0.value }) {
                try doc.apply(to: &image, sources: sources)
                received += 1
                state.cursors.merge(covers, uniquingKeysWith: max)
            }
        }
        for id in Set(devices.keys).union(incomplete.keys).sorted() {
            var cursor = state.cursors[id] ?? -1
            let steps = devices[id] ?? []
            while let next = steps.filter({ $0.start <= cursor && cursor < $0.end }).min(by: {
                $0.end == $1.end ? $0.start > $1.start : $0.end < $1.end
            }) {
                for (i, path) in next.paths.enumerated() {
                    let doc = try SyncDocument(await store.get(path))
                    let scope = doc.header.object("scope")
                    guard doc.header.string("deviceId") == id else { throw TransferError.invalid }
                    if let export = next.export {
                        guard scope.string("kind") == "export", scope.string("exportId") == export,
                              scope.number("part") == Int64(i + 1) else { throw TransferError.invalid }
                    } else {
                        guard scope.string("kind") == "segment", scope.number("afterSeq") == next.start,
                              scope.number("lastSeq") == next.end else { throw TransferError.invalid }
                    }
                    try doc.apply(to: &image, sources: sources)
                    received += 1
                }
                cursor = next.end
            }
            guard (incomplete[id] ?? -1) <= cursor, steps.allSatisfy({ $0.end <= cursor }) else { throw TransferError.gap }
            state.cursors[id] = cursor
        }
        if upload {
            if ownEnd < (state.cursors[state.device] ?? -1) { state.device = UUID().uuidString.lowercased() }
            try await push(after: state.cursors[state.device] ?? -1)
        }
        state.lastSync = .now
    }

    private func publish(_ path: String, _ bytes: Data) async throws {
        try Task.checkCancellation()
        try await store.put(path, data: bytes)
        guard try await store.get(path) == bytes else { throw TransferError.verify }
    }

    private mutating func push(after: Int64) async throws {
        let prefix = Self.root + "devices/" + state.device + "/"
        let export = UUID().uuidString.lowercased()
        let categories = try image.categoryRows()
        var batch = categories
        var part = 0
        var seq = after
        let ids = image.listings.keys.sorted()
        for (index, id) in ids.enumerated() {
            try Task.checkCancellation()
            guard let item = image.listings[id] else { continue }
            let rows = try image.rows(for: item)
            let hash = Data(SHA256.hash(data: rows.data))
            if !rows.data.isEmpty && (after == -1 || state.hashes[id] != hash) {
                state.hashes[id] = hash
                batch.data.append(rows.data)
                batch.counts.merge(rows.counts, uniquingKeysWith: +)
                sent += 1
            }
            let count = batch.counts["manga"] ?? 0
            guard count > 0, batch.data.count >= 3 << 20 || count >= 5000 || index == ids.count - 1 else { continue }
            part += 1
            if after == -1 {
                let data = try batch.compressed(device: state.device, scope: ["kind": "export", "exportId": export, "part": part])
                try await publish(prefix + "full-\(export)/part-\(part).jsonl.gz", data)
            } else {
                guard seq <= Int64.max - Int64(count) else { throw TransferError.invalid }
                let last = seq + Int64(count)
                let data = try batch.compressed(device: state.device, scope: [
                    "kind": "segment", "afterSeq": seq, "lastSeq": last, "rawRows": count,
                ])
                try await publish(prefix + "\(seq)-\(last).jsonl.gz", data)
                seq = last
            }
            batch = categories
        }
        if after == -1 && part > 0 {
            seq = 0
            try await publish(prefix + "full-\(export)/done.json", jsonBytes(["format": 4, "parts": part, "lastSeq": seq]))
        }
        state.cursors[state.device] = seq
    }
}
