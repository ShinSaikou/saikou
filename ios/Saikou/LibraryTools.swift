import SwiftUI
import UniformTypeIdentifiers
import SaikouRuntime

struct StatisticsScreen: View {
    @Environment(Library.self) private var library
    @Environment(Downloads.self) private var downloads
    @Environment(\.palette) private var colors
    var body: some View {
        let items = library.favorites
        let chapterCount = items.reduce(0) { $0 + $1.chapters.count }
        let read = chapterCount - items.reduce(0) { $0 + library.unread($1) }
        let chapters = items.reduce(0) { $0 + downloads.counts[$1.id, default: 0] }
        let seconds = items.reduce(0.0) { time, item in
            time + item.chapters.reduce(0.0) { $0 + Double(max(0, library.position(item.book, $1)?.timeRead ?? 0)) / 1000 }
        }
        let duration = seconds > 0 ? Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2)) : "None"
        let tracks = items.flatMap { $0.tracks ?? [] }
        let scores = tracks.compactMap { track in Service(rawValue: track.id)?.outOfTen(track.score) }.filter { $0 > 0 }
        let mean = scores.isEmpty ? "N/A" : String(format: "%.1f", scores.reduce(0, +) / Double(scores.count))
        let completed = items.count { item in
            if case .online(_, let manga) = item.book.origin { return manga.status == 2 }
            return library.unread(item) == 0
        }
        let started = items.count { library.lastRead($0) != nil || library.unread($0) < $0.chapters.count }
        SettingsPage("Statistics") {
            card("Overview", [("\(items.count)", "In library"), (duration, "Read duration"), ("\(completed)", "Completed entries")],
                 icons: [.collectionsBookmark, .schedule, .localLibrary])
            card("Entries", [("\(items.count { !$0.book.isLocal })", "In global update"), ("\(started)", "Started"),
                             ("\(items.count { $0.book.isLocal })", "Local")])
            card("Chapters", [("\(chapterCount)", "Total"), ("\(read)", "Read"), ("\(chapters)", "Downloaded")])
            card("Trackers", [("\(items.count { $0.tracks?.isEmpty == false })", "Tracked entries"), (mean, "Mean score"),
                              ("\(Set(tracks.map(\.id)).count)", "Used")])
        }
    }

    private func card(_ heading: String, _ values: [(String, String)], icons: [ImageResource] = []) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(heading).font(.subheadline.weight(.medium)).padding(.leading, 16)
            HStack(alignment: .top, spacing: 5) {
                ForEach(values.indices, id: \.self) { i in
                    VStack(spacing: 10) {
                        Text(values[i].0).font(icons.isEmpty ? .subheadline.bold() : .title2.bold())
                            .lineLimit(1).minimumScaleFactor(0.6)
                        Text(values[i].1).font(icons.isEmpty ? .caption : .subheadline)
                            .foregroundStyle(colors.muted).multilineTextAlignment(.center)
                        if !icons.isEmpty { Image(icons[i]).foregroundStyle(colors.accent).padding(.top, 6) }
                    }.frame(maxWidth: .infinity)
                }
            }.padding(.horizontal, 12).padding(.vertical, 18)
            .background(colors.bar, in: .rect(cornerRadius: 28))
        }.padding(.bottom, 4)
    }
}

extension Artwork {
    func diskUsage() -> (covers: Int64, pages: Int64, downloads: Int64) {
        func size(_ folder: URL) -> Int64 {
            let paths = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey])
            var bytes: Int64 = 0
            while let url = paths?.nextObject() as? URL {
                bytes += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            }
            return bytes
        }
        return (size(URL.cachesDirectory.appending(path: "Covers")), size(URL.cachesDirectory.appending(path: "Pages")),
                size(Self.downloads))
    }
}

struct StorageScreen: View {
    @Environment(Library.self) private var library
    @Environment(Downloads.self) private var downloads
    @Environment(\.palette) private var colors
    @State private var usage: (covers: Int64, pages: Int64, downloads: Int64)?
    @State private var clear = false
    @State private var remove = false
    @State private var document: BackupDocument?
    @State private var exporting = false
    @AppStorage(AutomaticBackups.hoursKey) private var hours = AutomaticBackups.usualHours
    @AppStorage(AutomaticBackups.keepKey) private var keep = AutomaticBackups.usualKeep
    @AppStorage(AutomaticBackups.lastKey) private var last = 0.0
    private func bytes(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }
    private var unused: [String] {
        let favorites = Set(library.favorites.map(\.id))
        return downloads.keys.filter { $0.count == 129 && !favorites.contains(String($0.prefix(64))) }
    }

    var body: some View {
        SettingsPage("Data and storage") {
            SectionCaption("Storage location")
            Text("Local comics and automatic backups are stored inside Saikou. Deleting the app removes them. Export a copy to Files for safekeeping.")
                .font(.subheadline)
            ChipRow("Automatic backup interval", [0, 6, 12, 24, 48, 168], value: $hours, inset: 0) {
                $0 == 0 ? "Off" : $0 == 168 ? "Weekly" : "\($0) h"
            }
            if hours > 0 {
                Text("When the app is opened and the interval has passed.").font(.footnote)
                SliderRow("Automatic backups to keep", 2...10, value: $keep)
            }
            OptionLink("Create backup", .settingsBackupRestore, "Create or restore a local backup") { BackupScreen() }
            OptionLink("Automatic backups", .folder, last == 0 ? "Never backed up" : "Last automatically backed up: " +
                Date(timeIntervalSince1970: last).formatted(date: .abbreviated, time: .shortened)) { BackupScreen(tab: 1) }
            Button {
                document = BackupDocument(bytes: library.csv())
                exporting = true
            } label: { OptionRow("Export library list", .tableChart, "A CSV file with each title, author and artist") }
            Divider()
            SectionCaption("Storage usage")
            if let usage {
                LabeledContent("Downloads", value: bytes(usage.downloads))
                LabeledContent("Cover cache", value: bytes(usage.covers))
                LabeledContent("Pages read online", value: bytes(usage.pages))
            } else { ProgressView() }
            OptionLink("Manage downloads", .getApp, "\(downloads.keys.count) chapters") { DownloadedTitles() }
            Button("Clear image cache") { clear = true }
            if unused.isEmpty { LabeledContent("Downloads outside the library", value: "None") }
            else { Button("Remove downloads outside the library (\(unused.count))", role: .destructive) { remove = true } }
        }
        .task(id: downloads.keys.count) { usage = await Artwork.shared.diskUsage() }
        .fileExporter(isPresented: $exporting, document: document, contentType: .commaSeparatedText, defaultFilename: "Saikou-library.csv") {
            if case .failure(let error) = $0 { library.error = error.localizedDescription }
            document = nil
        }
        .confirmationDialog("Clear cached covers and pages?", isPresented: $clear, titleVisibility: .visible) {
            Button("Clear cache", role: .destructive) {
                Task {
                    do { try await Artwork.shared.clearCaches(); usage = await Artwork.shared.diskUsage() }
                    catch { library.error = error.localizedDescription }
                }
            }
        }
        .confirmationDialog("Remove \(unused.count) downloaded chapters outside the library?", isPresented: $remove, titleVisibility: .visible) {
            Button("Remove downloads", role: .destructive) {
                guard (try? library.snapshot()) != nil else { library.error = TransferError.incomplete.localizedDescription; return }
                for key in unused { downloads.remove(key, library: library) }
            }
        }
    }
}

extension Library {
    func csv() -> Data {
        func quoted(_ text: String?) -> String {
            var value = text ?? ""
            if let first = value.trimmingCharacters(in: .whitespacesAndNewlines).first, "=+-@".contains(first) { value = "'" + value }
            return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        var result = "Title,Author,Artist\r\n"
        for item in favorites {
            var author: String?
            var artist: String?
            if case .online(_, let manga) = item.book.origin { author = manga.author; artist = manga.artist }
            result += [quoted(item.book.title), quoted(author), quoted(artist)].joined(separator: ",") + "\r\n"
        }
        return Data(result.utf8)
    }
}
