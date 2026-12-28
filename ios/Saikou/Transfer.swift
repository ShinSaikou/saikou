import Foundation
import SaikouRuntime
import zlib

extension Date {
    var millis: Int64 {
        let value = (timeIntervalSince1970 * 1000).rounded()
        return Int64(exactly: value) ?? (value > 0 ? .max : .min)
    }
    init(millis: Int64) { self.init(timeIntervalSince1970: Double(millis) / 1000) }
}

enum TransferError: LocalizedError {
    case invalid, tooLarge, incomplete, busy, newer, gap, verify, server(Int), signIn, address, empty, missingClient, message(String)

    var errorDescription: String? {
        switch self {
        case .invalid: "This file or response is damaged or unsupported."
        case .tooLarge: "This file is too large to import on this device."
        case .incomplete: "Some library files couldn’t be read. Resolve the file errors before syncing or restoring."
        case .busy: "Your library changed during the transfer. Try again to include the latest changes."
        case .newer: "Update Saikou to read this newer sync format."
        case .gap: "Some remote sync files are missing. Finish syncing the other device and try again."
        case .verify: "The server didn’t return the file that was uploaded. Check your storage and try again."
        case .server(let code): "The server returned HTTP \(code). Check the account and try again."
        case .signIn: "Sign in again to continue."
        case .address: "Use an HTTPS folder address without a username, password, query or fragment."
        case .empty: "No restorable titles were found."
        case .missingClient: "Enter the OAuth client ID for this service before signing in."
        case .message(let text): text
        }
    }
}

enum Gzip {
    static func transform(_ input: Data, compress: Bool = false) throws -> Data {
        guard input.count <= 256 << 20 else { throw TransferError.tooLarge }
        var stream = z_stream()
        let size = Int32(MemoryLayout<z_stream>.size)
        let code = compress
            ? deflateInit2_(&stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED, 31, 8, Z_DEFAULT_STRATEGY, ZLIB_VERSION, size)
            : inflateInit2_(&stream, 31, ZLIB_VERSION, size)
        guard code == Z_OK else { throw TransferError.invalid }
        defer {
            if compress { deflateEnd(&stream) } else { inflateEnd(&stream) }
        }
        return try input.withUnsafeBytes { bytes in
            stream.next_in = UnsafeMutablePointer(mutating: bytes.bindMemory(to: UInt8.self).baseAddress)
            stream.avail_in = uInt(input.count)
            var output = Data()
            var buffer = [UInt8](repeating: 0, count: 65536)
            while true {
                try Task.checkCancellation()
                let result = buffer.withUnsafeMutableBufferPointer { block in
                    stream.next_out = block.baseAddress
                    stream.avail_out = uInt(block.count)
                    return compress ? deflate(&stream, Z_FINISH) : inflate(&stream, Z_NO_FLUSH)
                }
                output.append(contentsOf: buffer.prefix(buffer.count - Int(stream.avail_out)))
                guard output.count <= 256 << 20 else { throw TransferError.tooLarge }
                if result == Z_STREAM_END && stream.avail_in == 0 { return output }
                guard result == Z_OK else { throw TransferError.invalid }
            }
        }
    }
}

typealias Object = [String: Any]
extension Dictionary where Key == String, Value == Any {
    func number(_ key: String) -> Int64? { (self[key] as? NSNumber)?.int64Value }
    func string(_ key: String) -> String? { self[key] as? String }
    func flag(_ key: String) -> Bool { self[key] as? Bool == true }
    func object(_ key: String) -> Object { self[key] as? Object ?? [:] }
    func rows(_ key: String) -> [Object] { self[key] as? [Object] ?? [] }
}

func jsonObject(_ data: Data) throws -> Object {
    guard let row = try JSONSerialization.jsonObject(with: data) as? Object else { throw TransferError.invalid }
    return row
}

func jsonBytes(_ value: Any) throws -> Data {
    try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes])
}

func nullable<T>(_ value: T?) -> Any { value.map { $0 as Any } ?? NSNull() }

struct Track: Codable, Hashable, Identifiable, Sendable {
    let trackerId: Int
    let remoteId: Int64
    var libraryId: Int64?
    var title: String
    var lastChapterRead: Double = 0
    var totalChapters: Int = 0
    var status: Int = 1
    var score: Double = 0
    var remoteUrl = ""
    var startDate: Int64 = 0
    var finishDate: Int64 = 0
    var `private` = false
    var id: Int { trackerId }
}

struct AndroidMetadata: Codable, Sendable {
    var fields: [String: JSONValue] = [:]
    var deleted: Int64?
    var restored: Int64?
    var chapters: [String: ChapterMetadata] = [:]
    var categoryClock: Int64?
    var categoryKeys: [String]?
}

struct PageNote: Codable, Sendable {
    var text: String
    var date: Int64
}

struct ChapterMetadata: Codable, Sendable {
    var version: Int64 = 0
    var dateFetch: Int64 = 0
    var volume: Double?
    var bookmark = false
    var bookmarkClock: Int64 = 0
    var notes: [Int: PageNote]?
    var notesClock: Int64?
    var deleted: Int64?
    var restored: Int64?
}

struct SyncCategory: Codable, Sendable {
    let key: String
    var name: String
    var order: Int64
    var flags: Int64
    var parent: String?
    var modifiedAt: Int64?
    var deletedAt: Int64?
    var restoredAt: Int64?

    static func key(for name: String) -> String {
        fileKey(name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }
}

extension [String: SyncCategory] {
    func key(for name: String) -> String {
        values.first { $0.active && $0.name == name }?.key ?? SyncCategory.key(for: name)
    }
}

struct LibraryImage: Sendable {
    var listings: [String: Listing] = [:]
    var progress: [String: [String: ReadingPosition]] = [:]
    var categories: [String: SyncCategory] = [:]
    var revision = 0

    func categoryKey(_ name: String) -> String { categories.key(for: name) }

    func stage(beside folder: URL) async throws -> URL {
        let stage = folder.deletingLastPathComponent().appending(path: UUID().uuidString)
        let files = FileManager.default
        try files.createDirectory(at: stage, withIntermediateDirectories: false)
        do {
            let encoder = JSONEncoder()
            try encoder.encode(categories).write(to: stage.appending(path: "categories.json"))
            for (id, value) in listings {
                try Task.checkCancellation()
                guard id == value.id, !id.contains("/") else { throw TransferError.invalid }
                try encoder.encode(value).write(to: stage.appending(path: id + ".json"))
                if let positions = progress[id] {
                    try encoder.encode(positions).write(to: stage.appending(path: "read-" + id + ".json"))
                }
            }
            return stage
        } catch {
            try? files.removeItem(at: stage)
            throw error
        }
    }

    mutating func mergePosition(_ value: ReadingPosition, id: String, url: String) {
        var result = progress[id]?[url] ?? value
        let lhs = result.readModifiedAt ?? 0
        let rhs = value.readModifiedAt ?? 0
        if rhs > lhs || (rhs == lhs && value.finished) { result.finished = value.finished }
        result.readModifiedAt = max(lhs, rhs)
        result.page = max(result.page, value.page)
        result.timeRead = max(result.timeRead ?? 0, value.timeRead ?? 0)
        if let date = value.visited, date > (result.visited ?? .distantPast) { result.visited = date }
        progress[id, default: [:]][url] = result
    }
}

extension Listing {
    mutating func mergeTracks(_ incoming: [Track], clock: Int64?) {
        if let existing = trackersModifiedAt, existing > (clock ?? .min) { return }
        var result = (trackersModifiedAt == clock ? tracks : nil) ?? []
        for track in incoming {
            if let index = result.firstIndex(where: { $0.id == track.id }) {
                if result[index].lastChapterRead < track.lastChapterRead { result[index] = track }
            } else { result.append(track) }
        }
        let old = tracks ?? []
        pendingTracks = pendingTracks?.filter { id, _ in
            guard let prior = old.first(where: { $0.id == id }) else { return false }
            return result.contains { $0.id == id && $0.remoteId == prior.remoteId }
        }
        tracks = result.sorted { $0.id < $1.id }
        trackersModifiedAt = clock
    }
}
