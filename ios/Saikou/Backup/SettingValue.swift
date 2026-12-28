import Foundation
import SaikouRuntime

/// A setting as a backup holds it, with the type Android gave it.
enum SettingValue: Hashable, Codable, Sendable {
    case int(Int32), long(Int64), float(Float), string(String), bool(Bool), set(Set<String>)

    private static let names = "eu.kanade.tachiyomi.data.backup.models."

    /// Reads the message that names the type and holds the value.
    init?(_ bytes: Data) {
        guard let outer = try? Proto(bytes), let name = outer.string(1), name.hasPrefix(Self.names),
              let inner = outer.fields[2]?.last, let value = try? Proto(inner) else { return nil }
        switch name.dropFirst(Self.names.count) {
        case "IntPreferenceValue": self = .int(Int32(truncatingIfNeeded: value.int(1)))
        case "LongPreferenceValue": self = .long(value.int(1))
        case "FloatPreferenceValue": self = .float(Float(value.decimal(1)))
        case "StringPreferenceValue": self = .string(value.string(1) ?? "")
        case "BooleanPreferenceValue": self = .bool(value.int(1) != 0)
        case "StringSetPreferenceValue": self = .set(Set(value.strings(1)))
        default: return nil
        }
    }

    var bytes: Data {
        var value = Frame(), name: String
        switch self {
        case .int(let n): value.number(1, Int64(n)); name = "Int"
        case .long(let n): value.number(1, n); name = "Long"
        case .float(let n): value.decimal(1, Double(n)); name = "Float"
        case .string(let text): value.text(1, text); name = "String"
        case .bool(let on): value.number(1, on ? 1 : 0); name = "Boolean"
        case .set(let all): for text in all.sorted() { value.text(1, text) }; name = "StringSet"
        }
        var outer = Frame()
        outer.text(1, Self.names + name + "PreferenceValue")
        outer.bytes(2, value.data)
        return outer.data
    }

    /// The way the extension engine stores a source's settings.
    init?(_ json: JSONValue) {
        switch json {
        case .bool(let on): self = .bool(on)
        case .string(let text): self = .string(text)
        case .array(let all):
            self = .set(Set(all.compactMap { if case .string(let text) = $0 { text } else { nil } }))
        case .object(let typed):
            switch typed.first {
            case ("int", .int(let n))?: self = .int(Int32(truncatingIfNeeded: n))
            case ("long", .int(let n))?: self = .long(n)
            case ("float", .string(let text))?:
                guard let n = Float(text), n.isFinite else { return nil }
                self = .float(n)
            default: return nil
            }
        case .null, .int, .double: return nil
        }
    }

    var json: JSONValue {
        switch self {
        case .int(let n): .object(["int": .int(Int64(n))])
        case .long(let n): .object(["long": .int(n)])
        case .float(let n): .object(["float": .string("\(n)")])
        case .string(let text): .string(text)
        case .bool(let on): .bool(on)
        case .set(let all): .array(all.sorted().map(JSONValue.string))
        }
    }
}

/// Settings by name.
typealias SettingValues = [String: SettingValue]

extension SettingValues {
    /// Reads the settings in `frames`. The ones of a type this app doesn't know are left out.
    init(_ frames: [Data]) {
        self.init()
        for frame in frames {
            guard let row = try? Proto(frame), let key = row.string(1), let bytes = row.fields[2]?.last,
                  let value = SettingValue(bytes) else { continue }
            self[key] = value
        }
    }

    /// Writes them under the field number `key`, in the order of their names.
    func write(_ key: Int64, to message: inout Frame) {
        for (name, value) in sorted(by: { $0.key < $1.key }) {
            var row = Frame()
            row.text(1, name)
            row.bytes(2, value.bytes)
            message.bytes(key, row.data)
        }
    }

    /// Android stores what belongs to one device under this name, and never in a backup.
    static let deviceOnly = "__APP_STATE_"
    /// Sign-ins and other secrets.
    static let secret = "__PRIVATE_"

    func portable(secrets: Bool) -> Self {
        filter { !$0.key.hasPrefix(Self.deviceOnly) && (secrets || !$0.key.hasPrefix(Self.secret)) }
    }
}
