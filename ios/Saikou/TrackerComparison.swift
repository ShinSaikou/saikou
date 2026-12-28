import SwiftUI

struct TrackerComparison: View {
    let service: Service
    @Environment(Library.self) private var library
    @Environment(\.palette) private var colors
    @State private var remote: [String: Track] = [:]
    @State private var missing: Set<String> = []
    @State private var checking = false
    @State private var error: String?
    @State private var count = 0

    var body: some View {
        let linked = library.favorites.filter { $0.tracks?.contains { $0.id == service.id } == true }
        VStack(spacing: 0) {
            ScreenBar("Compare with \(service.name)", back: true) { EmptyView() }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    Text("Check progress for \(linked.count) linked library entries. Open an entry to review or send changes.")
                        .font(.subheadline).foregroundStyle(colors.muted)
                    if checking {
                        ProgressView(value: Double(count), total: Double(max(1, linked.count)))
                        Button("Stop") { checking = false }
                    } else {
                        Button("Compare progress") { checking = true }.disabled(linked.isEmpty || !service.connected)
                    }
                    if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                    ForEach(linked) { item in
                        if let local = item.tracks?.first(where: { $0.id == service.id }) {
                            NavigationLink { TrackerScreen(service: service, original: item) } label: {
                                HStack(spacing: 16) {
                                    Cover(book: item.book).frame(width: 48)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(item.book.title).font(.body.weight(.medium))
                                        let read = item.chapters.filter { library.position(item.book, $0)?.finished == true }
                                        let highest = max(0, read.map(\.chapterNumber).max() ?? 0)
                                        Text("Library · Ch. \(highest.formatted())")
                                        if missing.contains(item.id) { Text("Missing from account") }
                                        else if let result = remote[item.id], result.remoteId == local.remoteId {
                                            Text("\(service.name) · Ch. \(result.lastChapterRead.formatted()) · \(service.statusName(result.status))")
                                                .foregroundStyle(result.lastChapterRead == highest ? colors.muted : colors.accent)
                                        } else { Text("Last known · Ch. \(local.lastChapterRead.formatted())") }
                                    }.multilineTextAlignment(.leading).font(.subheadline)
                                    Spacer()
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                }.padding()
            }
        }.screenSurface()
        .task(id: checking) {
            guard checking else { return }
            count = 0
            remote = [:]
            missing = []
            error = nil
            let api = TrackerAPI(service: service)
            do {
                for item in linked {
                    try Task.checkCancellation()
                    guard let track = item.tracks?.first(where: { $0.id == service.id }) else { continue }
                    let value = try await api.lookup(track)
                    try Task.checkCancellation()
                    if let value { remote[item.id] = value } else { missing.insert(item.id) }
                    count += 1
                    if count < linked.count { try await Task.sleep(for: .seconds(1)) }
                }
            } catch is CancellationError { return }
            catch { if !Task.isCancelled { self.error = error.localizedDescription } }
            if !Task.isCancelled { checking = false }
        }
    }
}
