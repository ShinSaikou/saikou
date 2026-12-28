import SaikouRuntime
import SwiftUI

/// What is still to be downloaded, and what could not be.
struct DownloadQueue: View {
    @Environment(Downloads.self) private var downloads
    @Environment(RuntimeModel.self) private var runtime
    @Environment(\.palette) private var colors
    @State private var details: Book?

    private var status: String {
        if downloads.paused { return "Not running" }
        if let wait = downloads.wait { return wait.rawValue }
        if downloads.running { return "Downloading" }
        return downloads.jobs.contains { $0.failure == nil } && runtime.host == nil ? "Waiting for the sources to start" : "Not running"
    }

    var body: some View {
        VStack(spacing: 0) {
            ScreenBar("Download queue", back: true) {
                if !downloads.jobs.isEmpty {
                    Button(downloads.paused ? "Start" : "Pause", image: downloads.paused ? .playArrow : .pause) { downloads.paused.toggle() }
                    BarMenu("Queue menu") {
                        if downloads.jobs.contains(where: { $0.failure != nil }) {
                            Button("Retry failed downloads") { downloads.retryFailed() }
                        }
                        Button("Clear queue", role: .destructive) { downloads.clearQueue() }
                    }
                }
            }
            if downloads.jobs.isEmpty {
                NoResults(title: "Nothing is waiting to download").frame(maxHeight: .infinity)
            } else {
                Text(status).font(.subheadline).foregroundStyle(colors.muted)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 8)
                List(downloads.jobs) { job in
                    HStack(spacing: 16) {
                        Cover(book: job.book).frame(width: 48)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(job.book.title).font(.subheadline.weight(.medium)).lineLimit(1)
                            Text(job.chapter.name).font(.caption).foregroundStyle(colors.muted).lineLimit(1)
                            state(job)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        if job.failure != nil {
                            Button("Retry", image: .refresh) { downloads.startNow(job.id) }.frame(width: 44, height: 44)
                        }
                        Button("Cancel download", image: .close) { downloads.cancel(job.id) }.frame(width: 44, height: 44)
                    }
                    .labelStyle(.iconOnly).buttonStyle(.plain).padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 6)
                    .contentShape(Rectangle()).onTapGesture { details = job.book }
                    .listRowBackground(colors.surface).modifier(BareRow())
                }.listStyle(.plain).scrollContentBackground(.hidden)
            }
        }
        .screenSurface()
        .navigationDestination(item: $details) { EntryScreen(book: $0) }
    }

    @ViewBuilder private func state(_ job: Downloads.Job) -> some View {
        if let failure = job.failure { Text("Failed: \(failure)").font(.caption).foregroundStyle(.red).lineLimit(3) }
        else if let value = downloads.progress[job.id] {
            if let count = downloads.pages[job.id] {
                Text("\(Int((value * Double(count)).rounded())) of \(count) pages").font(.caption).monospacedDigit()
                ProgressView(value: value)
            } else { Text("Starting").font(.caption) }
        } else { Text("Queued").font(.caption) }
    }
}

/// The titles with chapters on the phone, and what each of them takes.
struct DownloadedTitles: View {
    private struct Row: Identifiable {
        let id: String
        let item: Listing?
        let count: Int
        var title: String { item?.book.title ?? "Unknown title" }
    }

    @Environment(Library.self) private var library
    @Environment(Downloads.self) private var downloads
    @Environment(\.palette) private var colors
    @State private var sizes: [String: Int64] = [:]
    @State private var removing: Row?

    var body: some View {
        let rows = downloads.counts.filter { $0.value > 0 }.map { Row(id: $0.key, item: library.listings[$0.key], count: $0.value) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        VStack(spacing: 0) {
            ScreenBar("Downloads", back: true) { EmptyView() }
            if rows.isEmpty { NoResults(title: "No chapters are downloaded").frame(maxHeight: .infinity) }
            else {
                List(rows) { row in
                    HStack(spacing: 16) {
                        if let item = row.item { Cover(book: item.book).frame(width: 40) }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(row.title).font(.subheadline.weight(.medium)).lineLimit(1)
                            HStack(spacing: 0) {
                                Text("^[\(row.count) chapter](inflect: true)")
                                if let size = sizes[row.id] { Text(" · " + ByteCountFormatter.string(fromByteCount: size, countStyle: .file)) }
                                if row.item?.added == nil { Text(" · Not in library") }
                            }.font(.caption).foregroundStyle(colors.muted)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        Button("Delete downloads", image: .delete) { removing = row }
                            .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(colors.muted).frame(width: 44, height: 44)
                    }.padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 6)
                    .listRowBackground(colors.surface).modifier(BareRow())
                }.listStyle(.plain).scrollContentBackground(.hidden)
            }
        }
        .screenSurface()
        .task(id: downloads.keys.count) { sizes = await Artwork.shared.downloadSizes() }
        .alert("Delete downloads", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { row in
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { downloads.remove(downloads.keys.filter { $0.hasPrefix(row.id) }, library: library) }
        } message: { Text("Delete the ^[\($0.count) downloaded chapter](inflect: true) of \($0.title) from this device?") }
    }
}

extension Artwork {
    /// What each title's downloads take, by the title's id.
    func downloadSizes() -> [String: Int64] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: Self.downloads, includingPropertiesForKeys: nil)) ?? []
        var sizes: [String: Int64] = [:]
        for folder in folders {
            let pages = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? []
            sizes[String(folder.lastPathComponent.prefix(64)), default: 0] += pages.reduce(0) {
                $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            }
        }
        return sizes
    }
}
