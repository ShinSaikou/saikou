import Foundation
import SaikouRuntime
import SwiftUI
import UniformTypeIdentifiers

// Field numbers follow the Android backup module's BackupManga, BackupChapter and related models.
private struct Frame {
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
    mutating func chapter(_ index: Int, _ chapter: Chapter, _ detail: ChapterMetadata, _ position: ReadingPosition?) throws {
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
        if let date = position?.visited {
            var history = Frame()
            history.text(1, chapter.url)
            history.number(2, date.millis)
            history.number(3, position?.timeRead ?? 0)
            bytes(104, history.data)
        }
    }

    mutating func track(_ track: Track) {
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
}

extension RuntimeModel {
    func backupCatalogs() async -> [Repo]? {
        guard let host = await readyHost() else { return nil }
        return try? await withHostTimeout(.seconds(15)) { try await host.repos() }
    }
}

extension LibraryImage {
    func backup(catalogs: [Repo] = []) async throws -> Data {
        var archive = Frame()
        // BackupExtensionStore. Do not copy disabled catalogs or credentials into a portable backup.
        for catalog in catalogs where catalog.enabled {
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
        let rows = categories.values.filter(\.active).sorted { ($0.order, $0.name) < ($1.order, $1.name) }
        var orders: [String: Int64] = [:]
        for (index, category) in rows.enumerated() { orders[category.key] = Int64(index + 1) }
        var nameOrders: [String: Int64] = [:]
        for category in rows {
            nameOrders[category.name] = orders[category.key]
            var row = Frame()
            row.text(1, category.name)
            row.number(2, orders[category.key] ?? 0)
            row.number(100, category.flags)
            if let parent = category.parent, let order = orders[parent] { row.number(5000, order) }
            archive.bytes(2, row.data)
        }
        var sources = Set<Int64>()
        for item in listings.values {
            try Task.checkCancellation()
            guard case .online(let source, let manga) = item.book.origin else { continue }
            guard let sourceID = Int64(source.id), !manga.url.isEmpty else { throw TransferError.invalid }
            if sources.insert(sourceID).inserted {
                var row = Frame()
                row.text(1, source.name)
                row.number(2, sourceID)
                archive.bytes(101, row.data)
            }
            var value = Frame()
            value.number(1, sourceID)
            value.text(2, manga.url)
            if case .string(let title) = item.android?.fields["title"], case .string(let custom) = item.android?.fields["titleOverride"] {
                value.text(3, title)
                value.text(800, custom)
            } else { value.text(3, manga.title) }
            value.text(4, manga.artist)
            value.text(5, manga.author)
            if case .string(let text) = item.android?.fields["description"], case .string(let custom) = item.android?.fields["descriptionOverride"] {
                value.text(6, text)
                value.text(804, custom)
            } else { value.text(6, manga.description) }
            for tag in manga.genre?.components(separatedBy: ", ") ?? [] where !tag.isEmpty { value.text(7, tag) }
            value.number(8, Int64(manga.status))
            value.text(9, manga.thumbnailUrl)
            value.number(13, item.added?.millis ?? 0)
            for (index, chapter) in item.chapters.enumerated() {
                var detail = item.android?.chapters[chapter.url] ?? ChapterMetadata()
                if detail.dateFetch == 0 { detail.dateFetch = item.updates[chapter.url]?.millis ?? 0 }
                try value.chapter(index, chapter, detail, progress[item.id]?[chapter.url])
            }
            for name in item.categories ?? [] {
                if let order = nameOrders[name] { value.number(17, order) }
            }
            for track in item.tracks ?? [] { value.track(track) }
            value.number(100, item.added == nil ? 0 : 1)
            value.number(101, item.chapterDisplay.flags)
            value.number(103, item.viewer)
            value.number(105, manga.updateStrategy == "ONLY_FETCH_ONCE" ? 1 : 0)
            if let modified = item.favoriteModifiedAt { value.number(107, modified) }
            if case .string(let notes) = item.android?.fields["notes"] { value.text(110, notes) }
            value.number(111, manga.initialized ? 1 : 0)
            if !manga.memo.isEmpty { value.bytes(112, try JSONEncoder().encode(manga.memo)) }
            archive.bytes(1, value.data)
            guard archive.data.count <= 256 << 20 else { throw TransferError.tooLarge }
        }
        guard !sources.isEmpty else { throw TransferError.empty }
        return try Gzip.transform(archive.data, compress: true)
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

struct BackupScreen: View {
    @Environment(RuntimeModel.self) private var runtime
    @Environment(Library.self) private var library
    @State private var document: BackupDocument?
    @State private var exporting = false
    @State private var omittedCatalogs = false
    @State private var result: String?
    @AppStorage("lastRestore") private var report = ""

    var body: some View {
        SettingsPage("Backup and restore") {
            SectionCaption("Backup")
            let count = library.listings.values.count { !$0.book.isLocal }
            Button {
                library.transferring = true
                Task {
                    defer { library.transferring = false }
                    do {
                        let catalogs = await runtime.backupCatalogs()
                        omittedCatalogs = catalogs == nil
                        document = BackupDocument(bytes: try await library.snapshot().backup(catalogs: catalogs ?? []))
                        exporting = true
                    } catch { result = error.localizedDescription }
                }
            } label: {
                OptionRow("Create backup", .save, "\(count) online titles, chapters, categories, history, notes and tracking links")
            }.disabled(count == 0 || library.transferring)
            Text("Backups include enabled HTTPS repositories without URL credentials or query parameters. Imported comics, downloads, extension packages, preferences and accounts stay on this device.")
                .font(.footnote).foregroundStyle(.secondary).padding(.bottom)
            SectionCaption("Restore")
            OptionLink("Restore backup", .settingsBackupRestore, "Review a backup before merging it") { RestoreScreen() }
            if !report.isEmpty {
                DisclosureGroup("Last restore report") { Text(report).textSelection(.enabled).padding(.vertical) }
            }
            if library.transferring { ProgressView() }
            if let result { Text(result).font(.callout).padding(.vertical) }
        }
        .fileExporter(isPresented: $exporting, document: document, contentType: .data,
                      defaultFilename: "com.shinsaikou_\(Date.now.formatted(.iso8601.year().month().day())).tachibk") { outcome in
            defer { document = nil }
            do {
                result = "Saved \(try outcome.get().lastPathComponent)" +
                    (omittedCatalogs ? " · Repositories unavailable and omitted." : "")
            }
            catch { result = error.localizedDescription }
        }
        .onChange(of: exporting) { _, visible in if !visible { document = nil } }
    }
}
