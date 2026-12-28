import Foundation

// The JSON shapes of the host's RPC methods and events (protocol v1), as the runtime's
// contract/fixtures show them. Source ids are 64-bit and always travel as strings. The host omits
// null fields and writes every default, so a field the host declares nullable is optional here and
// every other field is required. Unknown keys are ignored.

/// No parameters, or a result with nothing in it (`{}`).
public struct Empty: Codable, Hashable, Sendable {
    public init() {}
}

// MARK: - host.*

/// `host.hello`.
public struct Hello: Codable, Hashable, Sendable {
    public var protocolVersion: Int
    public var hostVersion: String
    public var libVersionMin: Double
    public var libVersionMax: Double
    /// The VM's name and Java version.
    public var jvm: String
    public var capabilities: [String]
    /// What runs extension code: `js` and `graphics`.
    public var engines: [String: String]
}

/// `host.init` parameters. Left nil, it keeps the host's current setting.
public struct InitParams: Codable, Hashable, Sendable {
    public var userAgent: String?

    public init(userAgent: String? = nil) {
        self.userAgent = userAgent
    }
}

/// Event `host.toast`: an extension showed a toast.
public struct HostToast: Codable, Hashable, Sendable {
    public var text: String
    public var long: Bool
}

// MARK: - repo.*

public struct Repo: Codable, Hashable, Sendable {
    public var indexUrl: String
    public var name: String
    public var badgeLabel: String
    public var signingKeyFingerprint: String
    public var website: String
    public var discord: String?
    public var isLegacy: Bool
    public var enabled: Bool
}

/// `repo.add` and `repo.remove` parameters: the repo's index URL.
public struct RepoURLParams: Codable, Hashable, Sendable {
    public var url: String

    public init(url: String) {
        self.url = url
    }
}

// MARK: - ext.*

public enum ContentWarning: String, Codable, Hashable, Sendable {
    case safe = "SAFE"
    case mixed = "MIXED"
    case nsfw = "NSFW"
}

public struct AvailableSource: Codable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var lang: String
    public var homeUrl: String
}

/// `ext.listAvailable`: an extension a repo offers.
public struct AvailableExtension: Codable, Hashable, Sendable {
    public var pkgName: String
    public var name: String
    public var versionName: String
    public var versionCode: Int64
    public var libVersion: String
    public var lang: String
    public var contentWarning: ContentWarning
    public var repoIndexUrl: String
    public var apkUrl: String
    public var jarUrl: String?
    public var iconUrl: String
    public var sources: [AvailableSource]
}

/// `source.list` and an installed extension's sources.
public struct Source: Codable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var lang: String
    public var pkgName: String
    public var baseUrl: String?
    public var supportsLatest: Bool
    public var isConfigurable: Bool
    public var contentWarning: ContentWarning
    public var versionId: Int?

    public static func restored(id: Int64, name: String) -> Self {
        Self(id: String(id), name: name, lang: "", pkgName: "", baseUrl: nil,
             supportsLatest: false, isConfigurable: false, contentWarning: .mixed, versionId: nil)
    }
}

/// `ext.listInstalled` and `ext.trust`.
public struct InstalledExtension: Codable, Hashable, Sendable {
    public var pkgName: String
    public var name: String
    public var versionName: String
    public var versionCode: Int64
    public var libVersion: String
    public var lang: String
    public var contentWarning: ContentWarning
    public var repoIndexUrl: String?
    public var signatureHash: String?
    public var isTrusted: Bool
    public var hasUpdate: Bool
    public var isObsolete: Bool
    public var iconPath: String?
    /// Why it has no sources, when it could not be loaded.
    public var problem: String?
    public var sources: [Source]
}

public struct ListAvailableParams: Codable, Hashable, Sendable {
    public var lang: String?
    public var includeNsfw: Bool?

    public init(lang: String? = nil, includeNsfw: Bool? = nil) {
        self.lang = lang
        self.includeNsfw = includeNsfw
    }
}

public struct InstallParams: Codable, Hashable, Sendable {
    public var pkgName: String
    public var repoIndexUrl: String?
    /// Diagnostics: convert the APK on the device even when the repo offers a jar.
    public var forceApk: Bool?

    public init(pkgName: String, repoIndexUrl: String? = nil, forceApk: Bool? = nil) {
        self.pkgName = pkgName
        self.repoIndexUrl = repoIndexUrl
        self.forceApk = forceApk
    }
}

/// `ext.uninstall` parameters.
public struct PackageParams: Codable, Hashable, Sendable {
    public var pkgName: String

    public init(pkgName: String) {
        self.pkgName = pkgName
    }
}

public struct TrustParams: Codable, Hashable, Sendable {
    public var pkgName: String
    public var versionCode: Int64
    public var signatureHash: String

    public init(pkgName: String, versionCode: Int64, signatureHash: String) {
        self.pkgName = pkgName
        self.versionCode = versionCode
        self.signatureHash = signatureHash
    }
}

/// `ext.install`: the job whose `ext.progress` events follow.
public struct Job: Codable, Hashable, Sendable {
    public var jobId: String
}

public enum InstallPhase: String, Codable, Hashable, Sendable {
    case queued = "QUEUED"
    case download = "DOWNLOAD"
    case verify = "VERIFY"
    case convert = "CONVERT"
    case load = "LOAD"
    case done = "DONE"
    case failed = "FAILED"
}

/// Event `ext.progress`.
public struct ExtensionProgress: Codable, Hashable, Sendable {
    public var jobId: String
    public var pkgName: String?
    public var phase: InstallPhase
    public var fraction: Double?
    public var error: HostError?
    /// The installed extension, with phase DONE.
    public var `extension`: InstalledExtension?
}

// MARK: - source.*

public struct Manga: Codable, Hashable, Sendable {
    public var url: String
    public var title: String
    public var artist: String?
    public var author: String?
    public var description: String?
    public var genre: String?
    public var status: Int
    public var thumbnailUrl: String?
    public var updateStrategy: String
    public var initialized: Bool
    /// The extension's own data for this entry; send it back unchanged.
    public var memo: [String: JSONValue]

    public init(url: String, title: String, artist: String? = nil, author: String? = nil,
                description: String? = nil, genre: String? = nil, status: Int = 0, thumbnailUrl: String? = nil,
                updateStrategy: String = "ALWAYS_UPDATE", initialized: Bool = true, memo: [String: JSONValue] = [:]) {
        self.url = url
        self.title = title
        self.artist = artist
        self.author = author
        self.description = description
        self.genre = genre
        self.status = status
        self.thumbnailUrl = thumbnailUrl
        self.updateStrategy = updateStrategy
        self.initialized = initialized
        self.memo = memo
    }
}

public struct Chapter: Codable, Hashable, Sendable {
    public var url: String
    public var name: String
    /// Epoch milliseconds, 0 when unknown.
    public var dateUpload: Int64
    /// -1 when unknown.
    public var chapterNumber: Double
    public var scanlator: String?
    public var memo: [String: JSONValue]

    public init(url: String, name: String, dateUpload: Int64 = 0, chapterNumber: Double = -1,
                scanlator: String? = nil, memo: [String: JSONValue] = [:]) {
        self.url = url
        self.name = name
        self.dateUpload = dateUpload
        self.chapterNumber = chapterNumber
        self.scanlator = scanlator
        self.memo = memo
    }

    public static func local(filename: String, title: String) -> Self {
        Self(url: filename, name: title, dateUpload: 0, chapterNumber: 1, scanlator: nil, memo: [:])
    }
}

public struct Page: Codable, Hashable, Sendable {
    public var index: Int
    public var url: String
    public var imageUrl: String?
}

public struct MangasPage: Codable, Hashable, Sendable {
    public var mangas: [Manga]
    public var hasNextPage: Bool
}

/// `source.mangaUpdate`: the entry's details and its chapters.
public struct MangaUpdate: Codable, Hashable, Sendable {
    public var manga: Manga
    public var chapters: [Chapter]
}

/// `source.fetchImage`: the image, saved in the host's cache folder.
public struct ImageFile: Codable, Hashable, Sendable {
    public var path: String
    public var mimeType: String?
    public var size: Int64
}

/// `source.filters` parameters.
public struct SourceIDParams: Codable, Hashable, Sendable {
    public var sourceId: String

    public init(sourceId: String) {
        self.sourceId = sourceId
    }
}

/// `source.popular` and `source.latest` parameters.
public struct BrowseParams: Codable, Hashable, Sendable {
    public var sourceId: String
    public var page: Int

    public init(sourceId: String, page: Int = 1) {
        self.sourceId = sourceId
        self.page = page
    }
}

public struct SearchParams: Codable, Hashable, Sendable {
    public var sourceId: String
    public var page: Int
    public var query: String
    /// The source's filters (from `source.filters`) with the user's choices; nil for its defaults.
    public var filters: [Filter]?

    public init(sourceId: String, page: Int = 1, query: String = "", filters: [Filter]? = nil) {
        self.sourceId = sourceId
        self.page = page
        self.query = query
        self.filters = filters
    }
}

public struct MangaUpdateParams: Codable, Hashable, Sendable {
    public var sourceId: String
    public var manga: Manga
    /// The chapters the app already has, for sources that merge.
    public var chapters: [Chapter]?
    public var fetchDetails: Bool?
    public var fetchChapters: Bool?

    public init(sourceId: String, manga: Manga, chapters: [Chapter]? = nil, fetchDetails: Bool? = nil, fetchChapters: Bool? = nil) {
        self.sourceId = sourceId
        self.manga = manga
        self.chapters = chapters
        self.fetchDetails = fetchDetails
        self.fetchChapters = fetchChapters
    }
}

/// `source.pages` parameters.
public struct ChapterParams: Codable, Hashable, Sendable {
    public var sourceId: String
    public var chapter: Chapter

    public init(sourceId: String, chapter: Chapter) {
        self.sourceId = sourceId
        self.chapter = chapter
    }
}

/// `source.fetchImage` parameters.
public struct PageParams: Codable, Hashable, Sendable {
    public var sourceId: String
    public var page: Page

    public init(sourceId: String, page: Page) {
        self.sourceId = sourceId
        self.page = page
    }
}

// MARK: - Filters

/// One node of a source's filter tree (`source.filters`), keyed by `type` on the wire.
public indirect enum Filter: Codable, Hashable, Sendable {
    case header(name: String)
    case separator(name: String)
    case select(name: String, values: [String], state: Int)
    case text(name: String, state: String)
    case checkbox(name: String, state: Bool)
    /// State 0 ignore, 1 include, 2 exclude.
    case tristate(name: String, state: Int)
    case group(name: String, state: [Filter])
    case sort(name: String, values: [String], state: SortSelection?)

    public var name: String {
        switch self {
        case .header(let name), .separator(let name), .select(let name, _, _), .text(let name, _), .checkbox(let name, _),
             .tristate(let name, _), .group(let name, _), .sort(let name, _, _):
            name
        }
    }

    private enum CodingKeys: String, CodingKey {
        case type, name, values, state
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(String.self, forKey: .type)
        let name = try container.decode(String.self, forKey: .name)
        switch type {
        case "header": self = .header(name: name)
        case "separator": self = .separator(name: name)
        case "select":
            self = .select(name: name, values: try container.decode([String].self, forKey: .values),
                           state: try container.decode(Int.self, forKey: .state))
        case "text": self = .text(name: name, state: try container.decode(String.self, forKey: .state))
        case "checkbox": self = .checkbox(name: name, state: try container.decode(Bool.self, forKey: .state))
        case "tristate": self = .tristate(name: name, state: try container.decode(Int.self, forKey: .state))
        case "group": self = .group(name: name, state: try container.decode([Filter].self, forKey: .state))
        case "sort":
            self = .sort(name: name, values: try container.decode([String].self, forKey: .values),
                         state: try container.decodeIfPresent(SortSelection.self, forKey: .state))
        default:
            throw DecodingError.dataCorruptedError(forKey: .type, in: container, debugDescription: "Unknown filter type \(type)")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        switch self {
        case .header:
            try container.encode("header", forKey: .type)
        case .separator:
            try container.encode("separator", forKey: .type)
        case .select(_, let values, let state):
            try container.encode("select", forKey: .type)
            try container.encode(values, forKey: .values)
            try container.encode(state, forKey: .state)
        case .text(_, let state):
            try container.encode("text", forKey: .type)
            try container.encode(state, forKey: .state)
        case .checkbox(_, let state):
            try container.encode("checkbox", forKey: .type)
            try container.encode(state, forKey: .state)
        case .tristate(_, let state):
            try container.encode("tristate", forKey: .type)
            try container.encode(state, forKey: .state)
        case .group(_, let state):
            try container.encode("group", forKey: .type)
            try container.encode(state, forKey: .state)
        case .sort(_, let values, let state):
            try container.encode("sort", forKey: .type)
            try container.encode(values, forKey: .values)
            try container.encodeIfPresent(state, forKey: .state)
        }
    }
}

public struct SortSelection: Codable, Hashable, Sendable {
    public var index: Int
    public var ascending: Bool

    public init(index: Int, ascending: Bool) {
        self.index = index
        self.ascending = ascending
    }
}

// MARK: - rpc.cancel

struct CancelParams: Codable, Sendable {
    var id: String
}

// MARK: - Events

/// An event from the host.
public enum HostEvent: Decodable, Hashable, Sendable {
    case extensionProgress(ExtensionProgress)
    case toast(HostToast)
    /// `ext.changed`: an extension came or went without anyone asking for it just now.
    case extensionsChanged
    /// Any other event, by name, with its data.
    case other(name: String, data: JSONValue)

    private enum CodingKeys: String, CodingKey {
        case event, data
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let name = try container.decode(String.self, forKey: .event)
        switch name {
        case "ext.progress": self = .extensionProgress(try container.decode(ExtensionProgress.self, forKey: .data))
        case "ext.changed": self = .extensionsChanged
        case "host.toast": self = .toast(try container.decode(HostToast.self, forKey: .data))
        default: self = .other(name: name, data: try container.decodeIfPresent(JSONValue.self, forKey: .data) ?? .null)
        }
    }
}
