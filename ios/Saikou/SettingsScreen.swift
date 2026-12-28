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
                    link("Library", .collectionsBookmark, "Badges, categories, automatic updates, smart update") { LibraryPreferences() }
                    link("Reader", .chromeReaderMode, "Reading mode, display, navigation") { ReaderPreferences() }
                    link("Downloads", .getApp, "Wi-Fi, new chapters, delete after reading") { DownloadPreferences() }
                    link("Tracking", .sync, "Trackers, progress after reading") { TrackingSettings() }
                    link("Browse", .explore, "Languages, mature sources") { BrowsePreferences() }
                    link("Data", .storage, "Backups, storage usage, cover cache") { StorageScreen() }
                    link("Sync", .cloudSync, "Google Drive or WebDAV, last sync report") { SyncScreen() }
                    link("Security and privacy", .security, "App lock, notifications, hide app preview, incognito") { PrivacyPreferences() }
                    link("Advanced", .code, "Diagnostics, extension runtime, storage") {
                        SettingsPage("Advanced") {
                            OptionLink("Diagnostics", .bugReport) { DiagnosticsScreen() }
                            OptionLink("Extension runtime", .memory) { RuntimeStatusScreen() }
                            OptionLink("Data and storage", .storage) { StorageScreen() }
                        }
                    }
                    link("Experimental", .science, "Features still being tried, off until turned on") { ExperimentsScreen() }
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
    @AppStorage(NewTitles.key) private var defaultCategory = NewTitles.ask
    @AppStorage(ChapterSwipe.leftKey) private var left = ChapterSwipe.bookmark
    @AppStorage(ChapterSwipe.rightKey) private var right = ChapterSwipe.read
    @State private var options = LibraryDisplay.load()
    @State private var rules = UpdateRules.load()
    var body: some View {
        SettingsPage("Library") {
            badge("Show unread badges", "Display unread chapter counts", $options.showUnread)
            badge("Show download badges", "Display available downloaded chapters", $options.showDownloads)
            if !library.shelves.isEmpty { categories }
            ChipRow("Automatic library update", [0, 12, 24, 48], value: $rules.hours, inset: 0) { $0 == 0 ? "Off" : "\($0) h" }
            if rules.hours > 0 {
                Text("iOS chooses the time for it. An update that is due also runs when Saikou is opened.")
                    .font(.footnote).foregroundStyle(.secondary)
                NoticesDenied()
            }
            LastUpdate().font(.subheadline).foregroundStyle(.secondary)
            ChipRow("Automatic updates device restrictions", [
                ("Only on Wi-Fi", $rules.wifi), ("Only on unmetered network", $rules.unmetered), ("When charging", $rules.charging)
            ], inset: 0).disabled(rules.hours == 0)
            CategoryRow("Categories", note: "Entries in excluded categories will not be updated even if they are also in included categories.",
                        rule: $rules.categories)
            Toggle(isOn: $rules.details) {
                Text("Refresh entry details")
                Text("Also fetch cover, description and status on an automatic run").font(.footnote).foregroundStyle(.secondary)
            }
            ChipRow("Smart update", [
                ("Skip entries with unread chapter(s)", $rules.skipUnread), ("Skip unstarted entries", $rules.skipUnstarted),
                ("Skip entries with “Completed” status", $rules.skipCompleted), ("Predict next release time", $rules.skipUndue)
            ], inset: 0)
            swipe("Chapter on swipe to left", $left)
            swipe("Chapter on swipe to right", $right)
            ChipRow("Mark duplicate read chapter as read", [
                ("After reading a chapter", $rules.copiesAfterReading), ("After fetching new chapter", $rules.copiesWhenFound)
            ], inset: 0)
        }
        .onChange(of: options) { _, value in value.save() }
        .onChange(of: rules) { old, value in
            value.save()
            if old.hours == 0, value.hours > 0 { Task { await Notices.shared.allow() } }
            AutomaticUpdate.schedule()
        }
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
    @State private var rules = DownloadRules.load()
    @AppStorage(Downloads.wifiOnly) private var wifiOnly = true
    private static let slots = ["Last read chapter", "Second to last read chapter", "Third to last read chapter",
                                "Fourth to last read chapter", "Fifth to last read chapter"]

    var body: some View {
        SettingsPage("Downloads") {
            Toggle(isOn: $wifiOnly) {
                Text("Only download over Wi-Fi")
                Text("Downloads wait for Wi-Fi. A change applies at once, to downloads running or waiting").font(.footnote).foregroundStyle(.secondary)
            }.onChange(of: wifiOnly) { downloads.review() }
            SliderRow("Pages downloaded at once", 1...15, value: $rules.pages)
            Divider()
            SectionCaption("Delete chapters", accent: true)
            Toggle("After manually marked as read", isOn: $rules.deleteMarked)
            ChipRow("After reading automatically delete", Array(-1..<Self.slots.count), value: $rules.deleteRead, inset: 0) {
                $0 < 0 ? "Disabled" : Self.slots[$0]
            }
            Toggle("Allow deleting bookmarked chapters", isOn: $rules.deleteBookmarked)
            CategoryRow("Excluded categories", note: "Chapters of entries in these categories are only deleted by hand.", keys: $rules.keep)
            Divider()
            Toggle(isOn: $rules.new) {
                Text("Download new chapters")
                Text("Queue the new chapters an update or a refresh finds for library entries").font(.footnote).foregroundStyle(.secondary)
            }
            Toggle(isOn: $rules.skipCopies) {
                Text("Skip downloading duplicate read chapters")
                Text("Leave out a new chapter whose number a read chapter already has").font(.footnote).foregroundStyle(.secondary)
            }.disabled(!rules.new)
            CategoryRow("Categories", note: "Entries in excluded categories will not be downloaded even if they are also in included categories.",
                        rule: $rules.categories).disabled(!rules.new).opacity(rules.new ? 1 : 0.38)
            ChipRow("Auto download while reading", [0, 2, 3, 5, 10], value: $rules.ahead, inset: 0) {
                $0 == 0 ? "Disabled" : "Next \($0) unread chapters"
            }
            Divider()
            OptionLink("Download queue", .getApp) { DownloadQueue() }
            OptionLink("Data and storage", .storage) { StorageScreen() }
        }
        .onChange(of: rules) { old, value in
            value.save()
            if !old.new && value.new || old.ahead == 0 && value.ahead > 0 { Task { await Notices.shared.allow() } }
        }
    }
}

/// Leads to the phone's settings when Saikou may not notify.
private struct NoticesDenied: View {
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    @State private var denied = false

    var body: some View {
        Group {
            if denied {
                Button {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                } label: { OptionRow("Allow notifications", .errorOutline, "Saikou can’t tell you about new chapters. Turn notifications on in the iPhone’s settings") }
                    .buttonStyle(.plain)
            }
        }.task(id: phase) { denied = await Notices.shared.denied() }
    }
}

private struct PrivacyPreferences: View {
    @AppStorage("privacy.hide") private var hide = false
    @AppStorage("privacy.lock") private var lock = false
    @AppStorage(Notices.hiddenKey) private var quiet = false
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
            Toggle("Hide notification content", isOn: $quiet).onChange(of: quiet) { if quiet { Notices.shared.withdraw() } }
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
