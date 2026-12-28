import Foundation

/// A bounded protobuf reader. Nested frames are slices of the original file, and unknown fields can be
/// skipped without interpreting them.
struct Proto: Sendable {
    var numbers: [Int: [Int64]] = [:]
    var fields: [Int: [Data]] = [:]

    init(_ data: Data) throws {
        var index = data.startIndex
        while index < data.endIndex {
            let tag = try Self.varint(data, &index)
            let key = Int(tag >> 3)
            guard (1...536870911).contains(key) else { throw TransferError.invalid }
            switch tag & 7 {
            case 0:
                numbers[key, default: []].append(Int64(bitPattern: try Self.varint(data, &index)))
            case 1, 5:
                let length = tag & 7 == 1 ? 8 : 4
                guard data.endIndex - index >= length else { throw TransferError.invalid }
                var value: UInt64 = 0
                for offset in 0..<length { value |= UInt64(data[index + offset]) << (8 * offset) }
                numbers[key, default: []].append(Int64(bitPattern: value))
                index += length
            case 2:
                let length = try Self.varint(data, &index)
                guard length <= UInt64(data.endIndex - index) else { throw TransferError.invalid }
                fields[key, default: []].append(data[index..<(index + Int(length))])
                index += Int(length)
            default: throw TransferError.invalid
            }
        }
    }

    private static func varint(_ data: Data, _ index: inout Int) throws -> UInt64 {
        var value: UInt64 = 0
        for shift in stride(from: 0, through: 63, by: 7) {
            guard index < data.endIndex else { throw TransferError.invalid }
            let byte = data[index]
            guard shift != 63 || byte <= 1 else { throw TransferError.invalid }
            index += 1
            value |= UInt64(byte & 127) << shift
            if byte < 128 { return value }
        }
        throw TransferError.invalid
    }

    func ids(_ key: Int) throws -> [Int64] {
        var values = numbers[key] ?? []
        for packed in fields[key] ?? [] {
            var i = packed.startIndex
            while i < packed.endIndex { values.append(Int64(bitPattern: try Self.varint(packed, &i))) }
        }
        return values
    }

    func int(_ key: Int, _ fallback: Int64 = 0) -> Int64 { numbers[key]?.last ?? fallback }
    func decimal(_ key: Int) -> Double {
        let n = Double(Float(bitPattern: UInt32(truncatingIfNeeded: int(key))))
        return n.isFinite ? n : 0
    }
    func string(_ key: Int) -> String? { fields[key]?.last.flatMap { String(data: $0, encoding: .utf8) } }
    func strings(_ key: Int) -> [String] { (fields[key] ?? []).compactMap { String(data: $0, encoding: .utf8) } }
}

/// Writes a protobuf message.
struct Frame {
    var data = Data()
    mutating func varint(_ n: Int64) {
        var value = UInt64(bitPattern: n)
        while value >= 128 {
            data.append(UInt8(value & 127) | 128)
            value >>= 7
        }
        data.append(UInt8(value))
    }
    mutating func number(_ key: Int64, _ n: Int64) {
        varint(key << 3)
        varint(n)
    }
    mutating func decimal(_ key: Int64, _ n: Double) {
        varint(key << 3 | 5)
        withUnsafeBytes(of: Float(n).bitPattern.littleEndian) { data.append(contentsOf: $0) }
    }
    mutating func bytes(_ key: Int64, _ bytes: Data) {
        varint(key << 3 | 2)
        varint(Int64(bytes.count))
        data.append(bytes)
    }
    mutating func text(_ key: Int64, _ string: String?) {
        if let string { bytes(key, Data(string.utf8)) }
    }
}
