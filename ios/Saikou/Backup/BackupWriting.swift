import Foundation
import SaikouRuntime
import UniformTypeIdentifiers
import SwiftUI

// Field numbers follow the Android backup module's BackupManga, BackupChapter and related models.
extension Frame {
    fileprivate mutating func chapter(_ index: Int, _ chapter: Chapter, _ detail: ChapterMetadata, _ position: ReadingPosition?) throws {
        var row = Frame()
        row.text(1, chapter.url)
        row.text(2, chapter.name)
        row.text(3, chapter.scanlator)
        row.number(4, position?.finished == true ? 1 : 0)
        row.number(5, detail.bookmark ? 1 : 0)
        row.number(6, Int64(position?.page ?? 0))
        row.number(7, detail.dateFetch)
        row.number(8, chapter.dateUpload)
        row.decimal(9, chapter.chapterNumber)
        row.number(10, Int64(index))
        row.number(12, detail.version)
        if !chapter.memo.isEmpty { row.bytes(13, try JSONEncoder().encode(chapter.memo)) }
        if let volume = detail.volume {
            row.varint(5000 << 3 | 1)
            withUnsafeBytes(of: volume.bitPattern.littleEndian) { row.data.append(contentsOf: $0) }
        }
        for (page, note) in detail.notes ?? [:] {
            var value = Frame()
            value.number(1, Int64(page))
            value.text(2, note.text)
            value.number(3, note.date)
            row.bytes(5001, value.data)
        }
        bytes(16, row.data)
    }

    fileprivate mutating func history(_ chapter: Chapter, _ position: ReadingPosition?) {
        guard let position, let date = position.visited else { return }
        var row = Frame()
        row.text(1, chapter.url)
        row.number(2, date.millis)
        row.number(3, position.timeRead ?? 0)
        bytes(104, row.data)
    }

    fileprivate mutating func track(_ track: Track) {
        var row = Frame()
        row.number(1, Int64(track.trackerId))
        row.number(2, track.libraryId ?? 0)
        row.text(4, track.remoteUrl)
        row.text(5, track.title)
        row.decimal(6, track.lastChapterRead)
        row.number(7, Int64(track.totalChapters))
        row.decimal(8, track.score)
        row.number(9, Int64(track.status))
        row.number(10, track.startDate)
        row.number(11, track.finishDate)
        row.number(12, track.private ? 1 : 0)
        row.number(100, track.remoteId)
        bytes(18, row.data)
    }

    /// The details, and what was changed of them by hand under numbers of their own.
    fileprivate mutating func details(_ manga: Manga, _ fields: [String: JSONValue]) {
        let texts: [(Int64, Int64, String, String?)] = [
            (3, 800, "title", manga.title), (4, 801, "artist", manga.artist), (5, 802, "author", manga.author),
            (6, 804, "description", manga.description),
        ]
        for (key, edited, name, shown) in texts {
            guard case .string(let edit) = fields[name + "Override"] else { text(key, shown); continue }
            if case .string(let original) = fields[name] { text(key, original) } else if name == "title" { text(key, shown) }
            text(edited, edit)
        }
        var genres = manga.genre?.components(separatedBy: ", ") ?? []
        if case .array(let edit) = fields["genreOverride"] {
            for tag in edit { if case .string(let tag) = tag { text(805, tag) } }
            genres = []
            if case .array(let original) = fields["genre"] { for tag in original { if case .string(let tag) = tag { genres.append(tag) } } }
        }
        for tag in genres where !tag.isEmpty { text(7, tag) }
        var status = Int64(manga.status)
        if case .int(let edit) = fields["statusOverride"] {
            number(602, edit)
            number(5002, edit)
            status = 0
            if case .int(let original) = fields["status"] { status = original }
        }
        number(8, status)
    }
}

/// What a backup holds next to the library.
struct BackupParts: Sendable {
    var catalogs: [Repo] = []
    var settings: SettingValues = [:]
    /// By the source's id.
    var sources: [String: SettingValues] = [:]
    /// The covers chosen by hand, by the title's id.
    var covers: [String: Data] = [:]
}

extension [String: SyncCategory] {
    /// The categories in their order. A backup numbers them by it, from 1.
    var numbered: [SyncCategory] { values.filter(\.active).sorted { ($0.order, $0.name) < ($1.order, $1.name) } }
}

extension LibraryImage {
    /// Where the settings find the numbers that a backup of this library gives its categories.
    var settingPlace: SettingPlace {
        SettingPlace(categories: Dictionary(uniqueKeysWithValues: categories.numbered.enumerated().map { (Int64($0 + 1), $1.key) }))
    }

    private func started(_ item: Listing) -> Bool {
        progress[item.id]?.values.contains { $0.finished || $0.page > 0 || $0.visited != nil } == true
    }

    func backup(_ options: BackupOptions = BackupOptions(), _ parts: BackupParts = BackupParts()) async throws -> Data {
        var archive = Frame()
        let rows = options.categories ? categories.numbered : []
        var numbers: [String: Int64] = [:], byName: [String: Int64] = [:]
        for (index, category) in rows.enumerated() {
            numbers[category.key] = Int64(index + 1)
            byName[category.name] = Int64(index + 1)
        }
        for category in rows {
            var row = Frame()
            row.text(1, category.name)
            row.number(2, numbers[category.key] ?? 0)
            row.number(3, numbers[category.key] ?? 0)
            row.number(100, category.flags)
            if let parent = category.parent, let number = numbers[parent] { row.number(5000, number) }
            archive.bytes(2, row.data)
        }
        var sources = Set<Int64>(), covers: [Data] = []
        for item in listings.values where options.entries && (item.added != nil || options.outside && started(item)) {
            try Task.checkCancellation()
            guard case .online(let source, let manga) = item.book.origin else { continue }
            guard let sourceID = Int64(source.id), !manga.url.isEmpty else { throw TransferError.invalid }
            if sources.insert(sourceID).inserted {
                var row = Frame()
                row.text(1, source.name)
                row.number(2, sourceID)
                archive.bytes(101, row.data)
            }
            let fields = item.android?.fields ?? [:]
            var value = Frame()
            value.number(1, sourceID)
            value.text(2, manga.url)
            value.details(manga, fields)
            value.text(9, manga.thumbnailUrl)
            value.number(13, item.added?.millis ?? 0)
            for (index, chapter) in item.chapters.enumerated() {
                let position = progress[item.id]?[chapter.url]
                if options.chapters {
                    var detail = item.android?.chapters[chapter.url] ?? ChapterMetadata()
                    if detail.dateFetch == 0 { detail.dateFetch = item.updates[chapter.url]?.millis ?? 0 }
                    try value.chapter(index, chapter, detail, position)
                }
                if options.history { value.history(chapter, position) }
            }
            for name in item.categories ?? [] {
                if let number = byName[name] { value.number(17, number) }
            }
            if options.tracking { for track in item.tracks ?? [] { value.track(track) } }
            value.number(100, item.added == nil ? 0 : 1)
            value.number(101, item.chapterDisplay.flags)
            value.number(103, item.viewer)
            value.number(105, manga.updateStrategy == "ONLY_FETCH_ONCE" ? 1 : 0)
            if let modified = item.favoriteModifiedAt { value.number(107, modified) }
            for group in item.excludedScanlators?.sorted() ?? [] { value.text(108, group) }
            if case .string(let notes) = fields["notes"] { value.text(110, notes) }
            value.number(111, manga.initialized ? 1 : 0)
            if !manga.memo.isEmpty { value.bytes(112, try JSONEncoder().encode(manga.memo)) }
            if case .int(let position) = fields["manualPosition"] { value.number(5000, position) }
            archive.bytes(1, value.data)
            if let image = parts.covers[item.id] {
                var cover = Frame()
                cover.number(1, sourceID)
                cover.text(2, manga.url)
                cover.bytes(3, image)
                covers.append(cover.data)
            }
            guard archive.data.count <= 256 << 20 else { throw TransferError.tooLarge }
        }
        if options.settings { AndroidSettings.file(parts.settings).portable(secrets: options.secrets).write(104, to: &archive) }
        if options.sourceSettings {
            for (id, values) in parts.sources.sorted(by: { $0.key < $1.key }) {
                let values = values.portable(secrets: options.secrets)
                guard !values.isEmpty else { continue }
                var row = Frame()
                row.text(1, "source_" + id)
                values.write(2, to: &row)
                archive.bytes(105, row.data)
            }
        }
        // Do not copy disabled catalogs or credentials into a portable backup.
        for catalog in parts.catalogs where options.repositories && catalog.enabled {
            guard let url = CatalogAddress.index(catalog.indexUrl), URL(string: url)?.query == nil else { continue }
            var row = Frame()
            row.text(1, url)
            row.text(2, catalog.name)
            row.text(3, catalog.badgeLabel)
            row.text(4, catalog.website)
            row.text(5, catalog.signingKeyFingerprint)
            row.text(6, catalog.discord)
            row.number(7, catalog.isLegacy ? 1 : 0)
            archive.bytes(106, row.data)
        }
        for cover in covers { archive.bytes(5001, cover) }
        guard !archive.data.isEmpty else { throw TransferError.message("There is nothing to back up yet.") }
        return try Gzip.transform(archive.data, compress: true)
    }
}

extension RuntimeModel {
    func backupCatalogs() async -> [Repo]? {
        guard let host = await readyHost() else { return nil }
        return try? await withHostTimeout(.seconds(15)) { try await host.repos() }
    }

    /// What the installed sources store, by the source's id. Nil when the engine doesn't answer.
    func sourceSettings() async -> [String: SettingValues]? {
        guard let host = await readyHost() else { return nil }
        let stored: [String: [String: JSONValue]]? = try? await withHostTimeout(.seconds(15)) { try await host.call("settings.read") }
        return stored?.mapValues { $0.compactMapValues(SettingValue.init) }
    }
}

extension Library {
    /// The backup, and what had to be left out of it.
    func backup(_ options: BackupOptions = BackupOptions(), runtime: RuntimeModel) async throws -> (data: Data, omitted: [String]) {
        let image = try snapshot()
        var parts = BackupParts(), omitted: [String] = []
        if options.settings { parts.settings = AndroidSettings.read(image.settingPlace) }
        if options.settings, options.secrets { parts.settings.merge(await Accounts.shared.settings()) { $1 } }
        if options.repositories {
            if let catalogs = await runtime.backupCatalogs() { parts.catalogs = catalogs } else { omitted.append("extension repositories") }
        }
        if options.sourceSettings {
            if let settings = await runtime.sourceSettings() { parts.sources = settings } else { omitted.append("source settings") }
        }
        if options.entries {
            for item in image.listings.values where !item.book.isLocal { parts.covers[item.id] = await Artwork.shared.chosenCover(item.book) }
        }
        return (try await image.backup(options, parts), omitted)
    }
}

struct BackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.data, .commaSeparatedText] }
    let bytes: Data
    init(bytes: Data) { self.bytes = bytes }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw TransferError.invalid }
        bytes = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: bytes)
    }
}
