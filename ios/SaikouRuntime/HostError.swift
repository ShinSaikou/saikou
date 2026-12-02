import Foundation

/// The host's error codes (`ErrorCode` in the runtime's contract). Kept open: a newer host may send a
/// code this app does not know, and it still arrives as its string.
public struct ErrorCode: RawRepresentable, Codable, Hashable, Sendable, CustomStringConvertible {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public init(from decoder: any Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(String.self)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public var description: String { rawValue }

    public static let invalidParams = ErrorCode(rawValue: "INVALID_PARAMS")
    public static let methodNotFound = ErrorCode(rawValue: "METHOD_NOT_FOUND")
    public static let sourceNotFound = ErrorCode(rawValue: "SOURCE_NOT_FOUND")
    public static let notInstalled = ErrorCode(rawValue: "NOT_INSTALLED")
    public static let alreadyInstalled = ErrorCode(rawValue: "ALREADY_INSTALLED")
    public static let notFound = ErrorCode(rawValue: "NOT_FOUND")
    public static let http = ErrorCode(rawValue: "HTTP")
    public static let network = ErrorCode(rawValue: "NETWORK")
    public static let timeout = ErrorCode(rawValue: "TIMEOUT")
    public static let cloudflare = ErrorCode(rawValue: "CLOUDFLARE")
    public static let sourceException = ErrorCode(rawValue: "SOURCE_EXCEPTION")
    public static let unsupportedLib = ErrorCode(rawValue: "UNSUPPORTED_LIB")
    public static let invalidExtension = ErrorCode(rawValue: "INVALID_EXTENSION")
    public static let untrusted = ErrorCode(rawValue: "UNTRUSTED")
    public static let dex2jarFailed = ErrorCode(rawValue: "DEX2JAR_FAILED")
    public static let filterMismatch = ErrorCode(rawValue: "FILTER_MISMATCH")
    public static let cancelled = ErrorCode(rawValue: "CANCELLED")
    public static let `internal` = ErrorCode(rawValue: "INTERNAL")
}

/// An error the host answered a call with (the contract's `RpcErrorDto`). Also the shape of the
/// `error` the app puts in a failed fetch result.
public struct HostError: Error, Codable, Hashable, Sendable, LocalizedError {
    public var code: ErrorCode
    public var message: String
    /// Whether the same call could succeed later.
    public var retryable: Bool
    public var httpStatus: Int?
    public var url: String?
    public var sourceId: String?
    /// A trimmed stack trace, for extension and internal failures.
    public var stack: String?

    public init(code: ErrorCode, message: String, retryable: Bool = false, httpStatus: Int? = nil, url: String? = nil,
                sourceId: String? = nil, stack: String? = nil) {
        self.code = code
        self.message = message
        self.retryable = retryable
        self.httpStatus = httpStatus
        self.url = url
        self.sourceId = sourceId
        self.stack = stack
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        code = try container.decode(ErrorCode.self, forKey: .code)
        message = try container.decode(String.self, forKey: .message)
        retryable = try container.decodeIfPresent(Bool.self, forKey: .retryable) ?? false
        httpStatus = try container.decodeIfPresent(Int.self, forKey: .httpStatus)
        url = try container.decodeIfPresent(String.self, forKey: .url)
        sourceId = try container.decodeIfPresent(String.self, forKey: .sourceId)
        stack = try container.decodeIfPresent(String.self, forKey: .stack)
    }

    public var errorDescription: String? { message }
}

/// A failure on the app's side of the runtime: starting it, or getting a call to and from the host.
public enum RuntimeError: Error, Hashable, Sendable, LocalizedError {
    /// The app bundle lacks part of the runtime (import it and rebuild). No VM was created.
    case notBundled(String)
    /// The runtime could not be prepared (folders, options). No VM was created.
    case preparationFailed(String)
    /// The VM or the host did not start. A VM may exist, and a process can create only one.
    case startFailed(String)
    /// The host is not running, or the request could not be handed to it.
    case sendFailed(method: String)
    /// The host's reply could not be read.
    case malformedReply(method: String, detail: String)

    /// Whether `ExtensionHost.start` may be tried again: only when no VM was created.
    public var allowsRetry: Bool {
        switch self {
        case .notBundled, .preparationFailed: true
        case .startFailed, .sendFailed, .malformedReply: false
        }
    }

    public var errorDescription: String? {
        switch self {
        case .notBundled(let what): "The app bundle has no \(what). Import the runtime and rebuild."
        case .preparationFailed(let detail): "The runtime could not be prepared: \(detail)"
        case .startFailed(let detail): "The runtime did not start: \(detail)"
        case .sendFailed(let method): "\(method) could not be sent to the extension host."
        case .malformedReply(let method, let detail): "The reply to \(method) could not be read: \(detail)"
        }
    }
}
