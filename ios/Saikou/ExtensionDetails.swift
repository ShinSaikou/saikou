import SaikouRuntime
import SwiftUI

struct ExtensionDetails: View {
    let pkgName: String
    @Environment(Catalog.self) private var catalog
    @Environment(RuntimeModel.self) private var runtime
    @Environment(\.palette) private var colors
    @State private var removing = false
    @State private var settings: Source?
    @State private var website: Website?

    private struct Website: Identifiable { let id: URL }

    var body: some View {
        VStack(spacing: 0) {
            ScreenBar("Extension", back: true) { EmptyView() }
            if let item = catalog.installed.first(where: { $0.pkgName == pkgName }) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        header(item)
                        actions(item)
                        if !item.sources.isEmpty { sources(item) }
                    }
                }
            } else { NoResults(title: "That extension is no longer installed.").frame(maxHeight: .infinity) }
        }
        .screenSurface()
        .navigationDestination(item: $settings) { SourceSettings(source: $0) }
        .sheet(item: $website) { SourceBrowser(url: $0.id) {} }
        .alert("Uninstall extension", isPresented: $removing) {
            Button("Cancel", role: .cancel) {}
            Button("Uninstall", role: .destructive) {
                if let item = catalog.installed.first(where: { $0.pkgName == pkgName }) { catalog.uninstall(item, host: runtime.host) }
            }
        } message: { Text("Remove this extension and the sources it provides?") }
    }

    private func header(_ item: InstalledExtension) -> some View {
        HStack(alignment: .center, spacing: 16) {
            ExtensionIcon(address: item.iconPath, size: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(.title3)
                Group {
                    Text("Package \(item.pkgName)")
                    Text("Version \(item.versionName)")
                    Text("Library \(item.libVersion)")
                    if let hash = item.signatureHash { Text("Signer \(hash.prefix(16))") }
                    if item.isObsolete { Text("OBSOLETE").foregroundStyle(.red) }
                    if item.contentWarning == .nsfw { Text("18+").foregroundStyle(.red) }
                }.font(.caption).foregroundStyle(colors.muted)
            }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
        }.padding(16)
    }

    private func actions(_ item: InstalledExtension) -> some View {
        let state = catalog.installs[pkgName]
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if item.hasUpdate {
                    Button("Update") { catalog.update(item, host: runtime.host) }.buttonStyle(.borderedProminent).foregroundStyle(colors.onAccent)
                }
                Button("Uninstall") { removing = true }.buttonStyle(.bordered)
                if let state, state.active { ProgressView(); Text(state.step).font(.footnote) }
            }.disabled(state?.active == true)
            if let failure = state?.failure { Text(failure).font(.footnote).foregroundStyle(.red) }
        }.padding(.horizontal, 16).padding(.bottom, 8)
    }

    @ViewBuilder private func sources(_ item: InstalledExtension) -> some View {
        HStack(spacing: 16) {
            SectionCaption("Sources").frame(maxWidth: .infinity, alignment: .leading)
            Button("Enable all") { for source in item.sources { catalog.show(source, true) } }
            Button("Disable all") { for source in item.sources { catalog.show(source, false) } }
        }.font(.subheadline.weight(.medium)).buttonStyle(.plain).foregroundStyle(colors.accent).padding(.horizontal, 16).frame(minHeight: 48)
        ForEach(item.sources, id: \.id) { source in
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(source.name).font(.subheadline.weight(.medium))
                    Text(languageName(source.lang)).font(.caption).foregroundStyle(colors.muted)
                }.frame(maxWidth: .infinity, alignment: .leading).accessibilityHidden(true)
                if source.isConfigurable {
                    Button("Settings", image: .settings) { settings = source }.frame(width: 44, height: 44)
                }
                if let page = source.website {
                    Button("Open in WebView", image: .globe) { website = Website(id: page) }.frame(width: 44, height: 44)
                }
                Toggle("Show \(source.name), \(languageName(source.lang))", isOn: Binding(
                    get: { !catalog.preferences.hiddenSources.contains(source.id) },
                    set: { catalog.show(source, $0) })).labelsHidden().padding(.leading, 8)
            }.labelStyle(.iconOnly).buttonStyle(.plain).padding(.horizontal, 16).frame(minHeight: 60)
        }
    }
}
