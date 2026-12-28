import SwiftUI

struct SettingsPage<Content: View>: View {
    let title: String
    let content: Content
    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            ScreenBar(title, back: true) { EmptyView() }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) { content }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(16).toggleStyle(CheckStyle())
            }.scrollDismissesKeyboard(.immediately)
        }.screenSurface()
    }
}

struct OptionRow: View {
    let title: String
    let icon: ImageResource
    let detail: String?
    @ScaledMetric(relativeTo: .body) private var titleSize = 16
    @ScaledMetric(relativeTo: .subheadline) private var detailSize = 14
    @Environment(\.palette) private var colors
    init(_ title: String, _ icon: ImageResource, _ detail: String? = nil) {
        self.title = title
        self.icon = icon
        self.detail = detail
    }
    var body: some View {
        HStack(spacing: 16) {
            Image(icon).foregroundStyle(colors.accent)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: titleSize)).foregroundStyle(colors.ink)
                if let detail { Text(detail).font(.system(size: detailSize)).foregroundStyle(colors.muted) }
            }.multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }.padding(.vertical, 12).frame(minHeight: 56).contentShape(Rectangle())
    }
}

struct OptionLink<Destination: View>: View {
    let title: String
    let row: OptionRow
    let destination: () -> Destination
    init(_ title: String, _ icon: ImageResource, _ detail: String? = nil, @ViewBuilder destination: @escaping () -> Destination) {
        self.title = title
        self.row = OptionRow(title, icon, detail)
        self.destination = destination
    }
    var body: some View {
        NavigationLink(destination: destination, label: { row }).buttonStyle(.plain).accessibilityLabel(title)
    }
}

private struct LogoHeader: View {
    @Environment(\.palette) private var colors
    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 2) {
                RoundedRectangle(cornerRadius: 2)
                VStack(spacing: 2) {
                    RoundedRectangle(cornerRadius: 2)
                    RoundedRectangle(cornerRadius: 2)
                }
            }.frame(width: 59, height: 64)
            Text("v" + (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""))
                .font(.caption).foregroundStyle(colors.muted)
        }.padding(.vertical, 32).frame(maxWidth: .infinity).contentShape(Rectangle())
    }
}

struct MoreScreen: View {
    @Environment(Library.self) private var library
    @Environment(\.palette) private var colors
    @AppStorage("downloadedOnly") private var offline = false
    var body: some View {
        @Bindable var library = library
        VStack(spacing: 0) {
            ScreenBar("More") { EmptyView() }
            ScrollView {
                NavigationLink { AboutScreen() } label: { LogoHeader() }
                    .buttonStyle(.plain).accessibilityLabel("About Saikou")
                Divider()
                VStack(alignment: .leading, spacing: 0) {
                    SectionCaption("Quick controls", accent: true).padding(.vertical, 12)
                    Toggle(isOn: $library.incognito) {
                        OptionRow("Incognito", .glasses, "Do not write reading history for this session")
                    }
                    Toggle(isOn: $offline) {
                        OptionRow("Downloaded only", .cloudOff, "Show downloaded chapters where supported")
                    }
                    SectionCaption("Manage", accent: true).padding(.vertical, 12)
                    OptionLink("Download queue", .getApp, "Chapters waiting to download, and any that failed") {
                        DownloadQueue()
                    }
                    OptionLink("Categories", .label, "Organize library entries") { CategoriesScreen() }
                    OptionLink("Statistics", .queryStats) { StatisticsScreen() }
                    OptionLink("Data and storage", .storage) { StorageScreen() }
                    OptionLink("Extension repositories", .puzzle, "Add or remove trusted indexes") {
                        RepositoriesScreen()
                    }
                    OptionLink("Backup", .settingsBackupRestore, "Create or restore a local backup") { BackupScreen() }
                    OptionLink("Settings", .settings, "Appearance, library, reader and data") { SettingsScreen() }
                    OptionLink("Diagnostics", .bugReport, "Extension runtime and local errors") { DiagnosticsScreen() }
                }.padding(.horizontal, 16).padding(.bottom)
            }
        }.screenSurface()
    }
}

private struct AboutScreen: View {
    var body: some View {
        SettingsPage("About") {
            LogoHeader()
            LabeledContent("Build", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "")
            LabeledContent("System", value: "iOS \(UIDevice.current.systemVersion)")
            Divider()
            OptionLink("Diagnostics", .bugReport) { DiagnosticsScreen() }
            OptionLink("Open source licenses", .description) { LicensesScreen() }
        }
    }
}

struct DiagnosticsScreen: View {
    @Environment(Library.self) private var library
    @Environment(Catalog.self) private var catalog
    var body: some View {
        SettingsPage("Diagnostics") {
            OptionLink("Extension runtime", .memory) { RuntimeStatusScreen() }
            SectionCaption("Current session")
            let errors = [catalog.error, library.trackError, library.lastError].compactMap { $0 }
            if errors.isEmpty { Text("No errors recorded.") }
            ForEach(errors.indices, id: \.self) { Text(errors[$0]).textSelection(.enabled) }
        }
    }
}
