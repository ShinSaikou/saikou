import SaikouRuntime
import SwiftUI

/// What a swipe on a chapter does. Settings > Library picks one for each side.
enum ChapterSwipe: String, CaseIterable {
    case none, bookmark, read, download

    static let rightKey = "swipe.right", leftKey = "swipe.left"

    var title: String {
        switch self {
        case .none: "Disabled"
        case .bookmark: "Bookmark chapter"
        case .read: "Mark as read"
        case .download: "Download"
        }
    }
}

/// How far a chapter's download has come.
enum DownloadState: Equatable {
    case none, queued, running(Double), done, failed

    @MainActor init(_ key: String, _ downloads: Downloads) {
        if downloads.keys.contains(key) { self = .done }
        else if let value = downloads.progress[key] { self = .running(value) }
        else if let job = downloads.job(key) { self = job.failure == nil ? .queued : .failed }
        else { self = .none }
    }

    var title: String {
        switch self {
        case .none: "Download"
        case .queued: "Queued for download"
        case .running: "Downloading"
        case .done: "Downloaded"
        case .failed: "Download failed"
        }
    }
}

/// The circle at the end of a chapter: a tap downloads, and holding it downloads before the others.
struct DownloadControl: View {
    let item: Listing
    let chapter: Chapter
    @Environment(Library.self) private var library
    @Environment(Downloads.self) private var downloads
    @Environment(\.palette) private var colors

    var body: some View {
        let key = Artwork.key(item.book, chapter)
        let state = DownloadState(key, downloads)
        Group {
            switch state {
            case .none, .failed:
                symbol(state).press(state.title, held: "Start downloading now", tap: { downloads.start(item, chapter, library: library) }, hold: {
                    downloads.start(item, chapter, library: library)
                    downloads.startNow(key)
                })
            case .queued, .running:
                Menu {
                    if state == .queued { Button("Start downloading now") { downloads.startNow(key) } }
                    Button("Cancel") { downloads.cancel(key) }
                } label: { symbol(state) }
            case .done:
                Menu {
                    Button("Delete", role: .destructive) { downloads.remove(key, library: library) }
                } label: { symbol(state) }
            }
        }.buttonStyle(.plain).menuIndicator(.hidden).accessibilityLabel(state.title)
    }

    private func symbol(_ state: DownloadState) -> some View {
        Group {
            switch state {
            case .none: Image(.downloadChapter).foregroundStyle(colors.muted.opacity(0.78))
            case .failed: Image(.errorOutline).foregroundStyle(.red)
            case .done: Image(.checkCircle).foregroundStyle(colors.muted)
            case .queued: Image(.arrowDownward).icon(16).foregroundStyle(colors.muted)
                    .frame(width: 22, height: 22).overlay { Circle().stroke(colors.outline, lineWidth: 2) }
            case .running(let value):
                Image(.arrowDownward).icon(16).foregroundStyle(colors.muted)
                    .frame(width: 22, height: 22).overlay {
                        Circle().stroke(colors.outline, lineWidth: 2)
                        Circle().trim(from: 0, to: max(0.03, value)).stroke(colors.muted, lineWidth: 2).rotationEffect(.degrees(-90))
                    }
            }
        }.frame(width: 44, height: 44).contentShape(Rectangle())
    }
}

/// A chapter's name after the dot of an unread one and the flag of a marked one.
struct ChapterMark: View {
    let text: String
    let read: Bool
    let marked: Bool
    @Environment(\.palette) private var colors

    var body: some View {
        HStack(spacing: 5) {
            if !read { Circle().fill(colors.accent).frame(width: 7, height: 7) }
            if marked { Image(.bookmarkFilled).icon(14).foregroundStyle(colors.accent) }
            Text(text).lineLimit(1).opacity(read ? 0.38 : 1)
        }
    }
}

extension ReadingPosition {
    /// The page a chapter was left at, for one that was not finished.
    var reached: String? { !finished && page > 0 ? "Page: \(page + 1)" : nil }
}

extension View {
    /// A short message at the bottom that goes away by itself.
    func notice(_ text: Binding<String?>) -> some View { modifier(Snack(text: text)) }
}

private struct Snack: ViewModifier {
    @Binding var text: String?

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if let text {
                SnackBar(text: text)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .onTapGesture { withAnimation { self.text = nil } }
                    .task(id: text) {
                        AccessibilityNotification.Announcement(text).post()
                        try? await Task.sleep(for: .seconds(4))
                        if !Task.isCancelled { withAnimation { self.text = nil } }
                    }
            }
        }.animation(.easeOut(duration: 0.2), value: text)
    }
}
