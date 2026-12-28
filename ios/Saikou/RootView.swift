import SaikouRuntime
import SwiftUI

enum AppTab: String, CaseIterable {
    case library = "Library", updates = "Updates", history = "History", browse = "Browse", more = "More"

    func icon(selected: Bool) -> String {
        "Tab" + rawValue + (selected && self != .more ? "Selected" : "")
    }
}

struct RootView: View {
    @Environment(Library.self) private var library
    @Environment(\.palette) private var colors
    @Environment(Catalog.self) private var catalog
    @Environment(RuntimeModel.self) private var runtime
    @AppStorage("showBadges") private var showBadges = true
    @AppStorage("lastUpdatesSeen") private var seen = 0.0
    @Environment(\.horizontalSizeClass) private var size
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var typing = false
    @State private var tab: AppTab = LaunchOptions.opensRuntimeStatus ? .more : .library
    @State private var opensRuntime = LaunchOptions.opensRuntimeStatus
    @Namespace private var selection
    // Where a notification led.
    @State private var reading: ChapterLink?
    @State private var details: Book?
    @State private var errors = false
    @State private var queue = false
    /// A new one starts the screens over.
    @State private var round = 0

    var body: some View {
        NavigationStack {
            Group {
                if size == .regular {
                    HStack(spacing: 0) {
                        VStack(spacing: 14) { destinations }.frame(width: 92).frame(maxHeight: .infinity)
                            .background(colors.bar.ignoresSafeArea())
                        pages
                    }
                } else {
                    VStack(spacing: 0) {
                        pages
                        // The keyboard would push it up, onto the little room that is left.
                        if !typing {
                            HStack(spacing: 0) { destinations }.padding(.vertical, 10)
                                .background(colors.bar.ignoresSafeArea(edges: .bottom))
                        }
                    }
                }
            }
            .screenSurface()
            .navigationDestination(isPresented: $opensRuntime) { RuntimeStatusScreen() }
            .navigationDestination(isPresented: $queue) { DownloadQueue() }
            .navigationDestination(item: $details) { EntryScreen(book: $0) }
        }
        .id(round)
        .sheet(isPresented: $errors) { UpdateErrors() }
        .fullScreenCover(item: $reading) {
            let book = $0.book
            ReaderScreen(item: library.listing(book), chapter: $0.chapter) { details = book }
        }
        .task(id: Route.shared.turn) { await follow() }
        .task(id: runtime.host != nil) {
            guard let host = runtime.host else { return }
            let events = host.events
            if !catalog.loaded { try? await catalog.reload(host) }
            for await event in events where event == .extensionsChanged { try? await catalog.reload(host) }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in typing = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in typing = false }
        .onChange(of: tab) { old, new in
            if old == .updates || new == .updates { seen = Date.now.timeIntervalSince1970 }
        }
        .alert("Saikou", isPresented: Binding(get: { library.error != nil }, set: { if !$0 { library.error = nil } })) {
            Button("OK") { library.error = nil }
        } message: { Text(library.error ?? "") }
    }

    private var covered: Bool {
        UIApplication.shared.connectedScenes.contains { ($0 as? UIWindowScene)?.keyWindow?.rootViewController?.presentedViewController != nil }
    }

    private func follow() async {
        guard let place = Route.shared.take() else { return }
        // Closes whatever is open, or a second reader would have to open over the first.
        (reading, details, errors, queue) = (nil, nil, false, false)
        round += 1
        for _ in 0..<40 {
            // Another place was asked for meanwhile.
            do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
            if !covered { break }
        }
        switch place {
        case .reader(let link): reading = link
        case .title(let book): details = book
        case .updates: tab = .updates
        case .errors: (tab, errors) = (.updates, true)
        case .queue: queue = true
        }
    }

    private var pages: some View {
        TabView(selection: $tab) {
            Tab(value: AppTab.library) { LibraryScreen { tab = .browse }.toolbar(.hidden, for: .tabBar) }
            Tab(value: AppTab.updates) { UpdatesScreen().toolbar(.hidden, for: .tabBar) }
            Tab(value: AppTab.history) { HistoryScreen().toolbar(.hidden, for: .tabBar) }
            Tab(value: AppTab.browse) { BrowseScreen().toolbar(.hidden, for: .tabBar) }
            Tab(value: AppTab.more) { MoreScreen().toolbar(.hidden, for: .tabBar) }
        }
        .background(colors.surface)
    }

    private func badge(_ item: AppTab) -> Int {
        guard showBadges else { return 0 }
        switch item {
        case .updates where tab != .updates:
            return library.listings.values.reduce(0) { count, listing in
                guard listing.added != nil else { return count }
                if listing.excludedScanlators != nil {
                    return count + listing.chapters.count {
                        listing.includesGroup($0) && (listing.updates[$0.url]?.timeIntervalSince1970 ?? 0) > seen
                    }
                }
                return count + listing.updates.values.count { $0.timeIntervalSince1970 > seen }
            }
        case .browse: return catalog.installed.count(where: \.hasUpdate)
        default: return 0
        }
    }

    private var destinations: some View {
        ForEach(AppTab.allCases, id: \.self) { item in
            let active = tab == item
            let count = badge(item)
            Button {
                tab = item
            } label: {
                VStack(spacing: 4) {
                    Image(item.icon(selected: active))
                        .renderingMode(.template)
                        .flipsForRightToLeftLayoutDirection(item == .library)
                        .foregroundStyle(active ? colors.onSelection : colors.muted)
                        .frame(maxWidth: 58, minHeight: 32)
                        .background {
                            if active { Capsule().fill(colors.selection).matchedGeometryEffect(id: "tab", in: selection) }
                        }
                        .overlay(alignment: .topTrailing) {
                            if count > 0 {
                                Text(count > 99 ? "99+" : String(count)).font(.caption2.bold())
                                    .foregroundStyle(colors.onUnread).padding(.horizontal, 4)
                                    .frame(minWidth: 17, minHeight: 17).background(colors.unread, in: Capsule())
                            }
                        }
                    Text(item.rawValue)
                        .font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7)
                        .foregroundStyle(active ? colors.accent : colors.muted)
                }
                .frame(maxWidth: .infinity, minHeight: 54)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(item.rawValue)
            .accessibilityValue(count > 0 ? "\(count) updates" : "")
            .accessibilityIdentifier("tab." + item.rawValue)
            .accessibilityAddTraits(active ? .isSelected : [])
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.21), value: tab)
    }
}

enum LaunchOptions {
    static var opensRuntimeStatus: Bool {
        UserDefaults.standard.bool(forKey: "SaikouOpenRuntimeStatus")
    }
}
