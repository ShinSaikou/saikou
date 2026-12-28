import LocalAuthentication
import SwiftUI

struct SettingsScreen: View {
    @State private var searching = false
    @State private var query = ""
    var body: some View {
        VStack(spacing: 0) {
            ScreenBar("Settings", back: true, query: $query, searching: $searching) { EmptyView() }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    link("Appearance", .palette, "Theme, pure black, date format") { AppearanceScreen() }
                    link("Library", .collectionsBookmark, "Badges, categories, automatic updates") { LibraryPreferences() }
                    link("Reader", .chromeReaderMode, "Reading mode, display, navigation") { ReaderPreferences() }
                    link("Downloads", .getApp, "Download queue, storage, download ahead") { DownloadPreferences() }
                    link("Tracking", .sync, "Trackers, progress after reading") { TrackingSettings() }
                    link("Browse", .explore, "Languages, mature sources") { BrowsePreferences() }
                    link("Data", .storage, "Backups, storage usage, cover cache") { StorageScreen() }
                    link("Sync", .cloudSync, "Google Drive or WebDAV, last sync report") { SyncScreen() }
                    link("Security and privacy", .security, "App lock, hide app preview, incognito") { PrivacyPreferences() }
                    link("Advanced", .code, "Diagnostics, extension runtime, storage") {
                        SettingsPage("Advanced") {
                            OptionLink("Diagnostics", .bugReport) { DiagnosticsScreen() }
                            OptionLink("Extension runtime", .memory) { RuntimeStatusScreen() }
                            OptionLink("Data and storage", .storage) { StorageScreen() }
                        }
                    }
                }.padding(.horizontal, 16)
            }.scrollDismissesKeyboard(.immediately)
        }.screenSurface()
    }
    @ViewBuilder private func link<Content: View>(_ name: String, _ symbol: ImageResource, _ hint: String,
                                                  @ViewBuilder _ page: @escaping () -> Content) -> some View {
        if query.isEmpty || (name + " " + hint).localizedCaseInsensitiveContains(query) {
            OptionLink(name, symbol, hint, destination: page)
        }
    }
}

private struct LibraryPreferences: View {
    @Environment(Library.self) private var library
    @AppStorage("refreshChapters") private var refresh = false
    @AppStorage(NewTitles.key) private var defaultCategory = NewTitles.ask
    @AppStorage(ChapterSwipe.leftKey) private var left = ChapterSwipe.read
    @AppStorage(ChapterSwipe.rightKey) private var right = ChapterSwipe.bookmark
    @State private var options = LibraryDisplay.load()
    var body: some View {
        SettingsPage("Library") {
            badge("Show unread badges", "Display unread chapter counts", $options.showUnread)
            badge("Show download badges", "Display available downloaded chapters", $options.showDownloads)
            if !library.shelves.isEmpty { categories }
            Toggle(isOn: $refresh) {
                Text("Automatic library update")
                Text("iOS chooses when to check for new chapters").font(.footnote).foregroundStyle(.secondary)
            }.onChange(of: refresh) { _, enabled in
                do { try ChapterRefresh.schedule() }
                catch { if enabled { refresh = false; library.error = error.localizedDescription } }
            }
            LastUpdate().font(.subheadline).foregroundStyle(.secondary)
            swipe("Chapter on swipe to right", $right)
            swipe("Chapter on swipe to left", $left)
        }
        .onChange(of: options) { _, value in value.save() }
    }

    private var categories: some View {
        let names = [NewTitles.ask: "Always ask", NewTitles.none: "Default"]
            .merging(library.shelves.map { ($0.key, $0.name) }) { $1 }
        // A category that was deleted asks again.
        let value = Binding { names[defaultCategory] == nil ? NewTitles.ask : defaultCategory } set: { defaultCategory = $0 }
        return ChipRow("Default category", [NewTitles.ask, NewTitles.none] + library.shelves.map(\.key), value: value, inset: 0) { names[$0] ?? "" }
    }

    private func badge(_ title: String, _ detail: String, _ value: Binding<Bool>) -> some View {
        Toggle(isOn: value) {
            Text(title)
            Text(detail).font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func swipe(_ title: String, _ value: Binding<ChapterSwipe>) -> some View {
        ChipRow(title, ChapterSwipe.allCases, value: value, inset: 0, name: \.title)
    }
}

private struct DownloadPreferences: View {
    @Environment(Downloads.self) private var downloads
    @AppStorage("downloadAhead") private var ahead = 0
    @AppStorage(Downloads.wifiOnly) private var wifiOnly = true
    var body: some View {
        SettingsPage("Downloads") {
            Toggle("Only download over Wi-Fi", isOn: $wifiOnly).onChange(of: wifiOnly) { downloads.review() }
            OptionLink("Download queue", .getApp) { DownloadQueue() }
            OptionLink("Data and storage", .storage) { StorageScreen() }
            ChipRow("Auto download while reading", [0, 2, 3, 5, 10], value: $ahead, inset: 0) {
                $0 == 0 ? "Disabled" : "Next \($0) unread chapters"
            }
        }
    }
}

private struct PrivacyPreferences: View {
    @AppStorage("privacy.hide") private var hide = false
    @AppStorage("privacy.lock") private var lock = false
    @Environment(Library.self) private var library
    @State private var checking = false
    var body: some View {
        @Bindable var library = library
        SettingsPage("Security and privacy") {
            Toggle("App lock", isOn: Binding(get: { lock }, set: { enabled in
                checking = true
                Task {
                    defer { checking = false }
                    do {
                        if try await authenticate("Change Saikou app lock") { lock = enabled }
                    } catch { library.error = error.localizedDescription }
                }
            })).disabled(checking)
            Text("Require device authentication when opening Saikou or returning from the background.").font(.footnote)
            Toggle("Hide preview in app switcher", isOn: $hide).disabled(lock)
            Toggle("Incognito", isOn: $library.incognito)
        }
    }
}

@MainActor private func authenticate(_ reason: String) async throws -> Bool {
    let context = LAContext()
    return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
}

struct PrivacyGate: ViewModifier {
    @AppStorage("privacy.hide") private var hide = false
    @AppStorage("privacy.lock") private var lock = false
    @Environment(\.scenePhase) private var phase
    @State private var unlocked = false
    @State private var busy = false
    @State private var failure: String?
    func body(content: Content) -> some View {
        let hidden = (lock && !unlocked) || ((hide || lock) && phase != .active)
        content
            .opacity(hidden ? 0 : 1)
            .allowsHitTesting(!hidden)
            .accessibilityHidden(hidden)
            .background {
                PrivacyWindow(visible: hidden, locked: lock && phase == .active, busy: busy, failure: failure, unlock: unlock)
                    .frame(width: 0, height: 0)
            }
            .onChange(of: phase, initial: true) { _, state in
                if state == .background { unlocked = false }
                if state == .active && lock && !unlocked && failure == nil { unlock() }
            }
            .onChange(of: lock) { _, enabled in unlocked = enabled; failure = nil }
    }

    private func unlock() {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                unlocked = try await authenticate("Open Saikou")
                failure = nil
            } catch { failure = error.localizedDescription }
        }
    }
}

// A sheet or full-screen reader is presented above RootView. Cover the whole scene while locked.
private struct PrivacyWindow: UIViewRepresentable {
    let visible: Bool
    let locked: Bool
    let busy: Bool
    let failure: String?
    let unlock: () -> Void

    final class Anchor: UIView {
        var shield: UIWindow?
        var settings: PrivacyWindow?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            refresh()
        }
        func refresh() {
            guard let settings, settings.visible, let scene = window?.windowScene else {
                shield?.isHidden = true
                shield = nil
                return
            }
            if shield?.windowScene !== scene {
                let overlay = UIWindow(windowScene: scene)
                overlay.windowLevel = .alert + 1
                overlay.backgroundColor = .systemBackground
                shield = overlay
            }
            let view = LockScreen(settings: settings)
            if let controller = shield?.rootViewController as? UIHostingController<LockScreen> {
                controller.rootView = view
            } else { shield?.rootViewController = UIHostingController(rootView: view) }
            shield?.isHidden = false
        }
    }

    private struct LockScreen: View {
        let settings: PrivacyWindow
        var body: some View {
            if settings.locked {
                VStack(spacing: 20) {
                    Button("Unlock Saikou", image: .lock, action: settings.unlock).disabled(settings.busy)
                    if let failure = settings.failure { Text(failure).font(.footnote) }
                }.padding()
            } else { Color(uiColor: .systemBackground).ignoresSafeArea() }
        }
    }
    func makeUIView(context: Context) -> Anchor { Anchor() }
    func updateUIView(_ uiView: Anchor, context: Context) {
        uiView.settings = self
        uiView.refresh()
    }
    static func dismantleUIView(_ uiView: Anchor, coordinator: ()) {
        uiView.settings = nil
        uiView.refresh()
    }
}
