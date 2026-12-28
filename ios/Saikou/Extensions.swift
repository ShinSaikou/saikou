import SaikouRuntime
import SwiftUI

@MainActor @Observable
final class Catalog {
    var preferences = SourcePreferences.load() { didSet { preferences.save() } }
    var visibleSources: [Source] { sources.filter(preferences.includes) }
    private(set) var sources: [Source] = []
    private(set) var sourceIDs: Set<String> = []
    var repos: [Repo] = []
    var installed: [InstalledExtension] = []
    var available: [AvailableExtension] = []
    private(set) var availableLanguages: [String] = []
    /// Where the icon of each installed package is.
    private(set) var icons: [String: String] = [:]
    /// The installs and updates under way, and those that failed, by package.
    private(set) var installs: [String: InstallState] = [:]
    private var tasks: [String: Task<Void, Never>] = [:]
    var busy: String?
    var error: String?
    var loaded = false

    func reload(_ host: any CatalogHost, includeOffers: Bool = false) async throws {
        let (live, catalogs, packages, offers) = try await withHostTimeout(.seconds(30)) {
            // Offers first: what is installed knows its updates only once the catalogs have been read.
            let offers = includeOffers ? try await host.availableExtensions(ListAvailableParams()) : nil
            let sources = try await host.sources()
            let repos = try await host.repos()
            let installed = try await host.installedExtensions()
            return (sources, repos, installed, offers)
        }
        sources = live
        sourceIDs = Set(live.map(\.id))
        repos = catalogs
        icons = Dictionary(packages.compactMap { item in item.iconPath.map { (item.pkgName, $0) } }, uniquingKeysWith: { $1 })
        preferences.settleLanguages(installed: live)
        installed = packages.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        if let offers {
            available = offers
            availableLanguages = Set(offers.flatMap(\.languages)).sorted()
        }
        loaded = true
    }

    func perform(_ title: String, host: ExtensionHost?, operation: @escaping (ExtensionHost) async throws -> Void) {
        guard let host, busy == nil else { return }
        busy = title
        error = nil
        Task {
            defer { busy = nil }
            do {
                try await operation(host)
                try await reload(host, includeOffers: true)
            } catch {
                self.error = message(error)
                try? await reload(host, includeOffers: true)
            }
        }
    }

    /// Trusting and uninstalling: short, and no reason to hold up the rest of the list.
    func act(host: ExtensionHost?, operation: @escaping (ExtensionHost) async throws -> Void) {
        guard let host else { return }
        error = nil
        Task {
            do { try await operation(host) } catch { self.error = message(error) }
            try? await reload(host, includeOffers: true)
        }
    }

    func uninstall(_ item: InstalledExtension, host: ExtensionHost?) {
        installs[item.pkgName] = nil
        act(host: host) { try await $0.uninstall(pkgName: item.pkgName) }
    }

    func install(_ offer: AvailableExtension, host: ExtensionHost?) {
        install(InstallParams(pkgName: offer.pkgName, repoIndexUrl: offer.repoIndexUrl), updating: false, host: host)
    }

    func update(_ item: InstalledExtension, host: ExtensionHost?) {
        install(InstallParams(pkgName: item.pkgName), updating: true, host: host)
    }

    private func install(_ params: InstallParams, updating: Bool, host: ExtensionHost?) {
        let name = params.pkgName
        guard let host, installs[name]?.active != true else { return }
        installs[name] = InstallState()
        tasks[name] = Task {
            var failure: String?
            do {
                _ = try await host.install(params, updating: updating) { event in
                    Task { @MainActor in self.installs[name]?.phase = event.phase }
                }
            } catch {
                if !Task.isCancelled && (error as? HostError)?.code != .cancelled { failure = message(error) }
            }
            // The row stays busy until the lists know the new version.
            await Task { try? await reload(host, includeOffers: true) }.value
            installs[name] = failure.map { InstallState(failure: $0) }
            tasks[name] = nil
        }
    }

    func cancelInstall(_ name: String, host: ExtensionHost?) {
        tasks[name]?.cancel()
        Task { try? await host?.cancelInstall(pkgName: name) }
    }
}

struct InstallState: Equatable {
    var phase = InstallPhase.queued
    var failure: String?
    var active: Bool { failure == nil }

    var step: String {
        switch phase {
        case .queued: "Pending"
        case .download: "Downloading"
        default: "Installing"
        }
    }
}

struct RuntimeNotice: View {
    @Environment(RuntimeModel.self) private var runtime

    var body: some View {
        switch runtime.state {
        case .starting: ProgressView("Starting sources…")
        case .failed(let reason, let retry):
            ContentUnavailableView {
                Label("Sources unavailable", image: .warning)
            } description: { Text(reason) } actions: {
                if retry { Button("Try again") { runtime.start() } }
            }
        case .running: EmptyView()
        }
    }
}

/// The Extensions screen on its own, for the links that lead to it from outside of Browse.
struct ExtensionsScreen: View {
    @Environment(Catalog.self) private var catalog
    @State private var query = ""
    @State private var searching = false

    var body: some View {
        VStack(spacing: 0) {
            ScreenBar("Extensions", back: true, query: $query, searching: $searching) {
                NavigationLink { LanguageFilter() } label: { Label("Filter", image: .filterList) }.accessibilityLabel("Filter")
                NavigationLink { RepositoriesScreen() } label: { Text("Extension repositories") }
                    .accessibilityLabel("Extension repositories")
            }
            ExtensionList(query: query)
        }.screenSurface()
    }
}

struct ExtensionList: View {
    let query: String
    @Environment(\.palette) private var colors
    @Environment(RuntimeModel.self) private var runtime
    @Environment(Catalog.self) private var catalog
    @Environment(Library.self) private var library
    @State private var installMissing = false
    @State private var report = ""
    @State private var trust: InstalledExtension?
    @State private var uninstall: InstalledExtension?
    @State private var problem: InstalledExtension?
    @State private var details: InstalledExtension?
    @State private var website: Website?
    @State private var repositories = false

    private struct Website: Identifiable { let id: URL }

    var body: some View {
        Group {
            if runtime.host == nil { RuntimeNotice().frame(maxHeight: .infinity) }
            else if !catalog.loaded && catalog.error == nil { ProgressView().frame(maxHeight: .infinity) }
            else { list }
        }
        .task(id: runtime.host != nil) {
            guard let host = runtime.host else { return }
            do { try await catalog.reload(host, includeOffers: true) }
            catch is CancellationError {}
            catch { catalog.error = message(error) }
        }
        .navigationDestination(item: $details) { ExtensionDetails(pkgName: $0.pkgName) }
        .navigationDestination(isPresented: $repositories) { RepositoriesScreen() }
        .sheet(item: $website) { SourceBrowser(url: $0.id) {} }
        .alert("Trust this extension?", isPresented: presented($trust), presenting: trust) { item in
            Button("Cancel", role: .cancel) {}
            Button("Trust") {
                catalog.act(host: runtime.host) { host in
                    _ = try await host.trust(TrustParams(pkgName: item.pkgName, versionCode: item.versionCode,
                                                       signatureHash: item.signatureHash ?? ""))
                }
            }
        } message: { item in
            Text("\(item.name) is signed by a key this app does not know. Install it only if you recognise the signer below. Trusting it lets its code run inside this app.\n\nSigner\n\(item.signatureHash ?? "Unknown")")
        }
        .alert("Uninstall extension", isPresented: presented($uninstall), presenting: uninstall) { item in
            Button("Cancel", role: .cancel) {}
            Button("Uninstall", role: .destructive) { catalog.uninstall(item, host: runtime.host) }
        } message: { Text("Remove \($0.name) and the sources it provides?") }
        .alert("Extension did not load", isPresented: presented($problem), presenting: problem) { item in
            Button("Close", role: .cancel) {}
            Button("Copy the error details") { UIPasteboard.general.string = item.problem }
            Button("Uninstall", role: .destructive) { uninstall = item }
        } message: { Text("Package \($0.pkgName)\n\n\($0.problem ?? "")") }
        .alert("Install missing extensions?", isPresented: $installMissing) {
            Button("Cancel", role: .cancel) {}
            Button("Install") {
                guard let host = runtime.host else { return }
                let missing = catalog.missingSources(in: library)
                Task { report = await catalog.restore(addresses: [], missing: missing, install: true, host: host).joined(separator: "\n") }
            }
        } message: {
            Text("Find extensions for the sources your library needs in your configured repositories. Extensions run on your phone.")
        }
    }

    private var list: some View {
        let search = ExtensionSearch(query)
        let groups = catalog.groups(for: search)
        let missing = search.isEmpty && !catalog.repos.isEmpty ? catalog.missingSources(in: library).count : 0
        return VStack(spacing: 0) {
            if let error = catalog.error { banner(error) { catalog.error = nil } }
            if !report.isEmpty { banner(report) { report = "" } }
            if let busy = catalog.busy {
                HStack(spacing: 12) { ProgressView(); Text(busy).font(.footnote).lineLimit(1); Spacer(minLength: 0) }.padding(.horizontal, 16).padding(.vertical, 8)
            }
            List {
                Group {
                    if missing > 0 && catalog.busy == nil {
                        Button { installMissing = true } label: {
                            HStack(spacing: 16) {
                                Image(.downloadChapter).frame(width: 40)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Install missing extensions").font(.subheadline)
                                    Text("^[\(missing) source](inflect: true) of your library not installed").font(.caption).foregroundStyle(colors.muted)
                                }
                                Spacer(minLength: 0)
                            }.padding(.horizontal, 16).padding(.vertical, 8).contentShape(Rectangle())
                        }.buttonStyle(.plain).modifier(BareRow())
                    }
                    ForEach(groups) { group in
                        header(group).modifier(BareRow())
                        ForEach(group.rows) { row($0).modifier(BareRow()) }
                    }
                    if groups.isEmpty { empty(search).frame(maxWidth: .infinity, minHeight: 380).modifier(BareRow()) }
                }.listRowBackground(colors.surface)
            }
            .listStyle(.plain).scrollContentBackground(.hidden).environment(\.defaultMinListRowHeight, 1)
            .scrollDismissesKeyboard(.immediately).refreshable { await catalog.refresh(runtime.host) }
        }
    }

    private func banner(_ text: String, close: @escaping () -> Void) -> some View {
        HStack(alignment: .top) {
            ScrollView { Text(text).font(.footnote).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 12) }
                .frame(maxHeight: 160).fixedSize(horizontal: false, vertical: true)
            Button("Close", image: .close, action: close).labelStyle(.iconOnly).buttonStyle(.plain).frame(width: 44, height: 44)
        }.padding(.leading, 16).foregroundStyle(colors.onSelection).background(colors.selection)
    }

    @ViewBuilder private func empty(_ search: ExtensionSearch) -> some View {
        if !search.isEmpty { NoResults(title: "No results found") }
        else if catalog.repos.isEmpty {
            VStack(spacing: 20) {
                NoResults(title: "No repositories are configured, so there is nothing to install from.")
                EmptyAction(title: "Add a repository", symbol: .add) { repositories = true }
            }
        } else {
            VStack(spacing: 20) {
                NoResults(title: "Nothing to show yet. Refresh the configured repositories.")
                EmptyAction(title: "Refresh", symbol: .refresh) { Task { await catalog.refresh(runtime.host) } }
            }
        }
    }

    private func header(_ group: ExtensionGroup) -> some View {
        HStack {
            Text(group.title).font(.subheadline.weight(.medium)).foregroundStyle(colors.muted)
                .accessibilityAddTraits(.isHeader).frame(maxWidth: .infinity, alignment: .leading)
            if group.kind == .updates {
                Button("Update all") { for case .installed(let item) in group.rows { catalog.update(item, host: runtime.host) } }
                    .font(.subheadline.weight(.medium)).buttonStyle(.borderedProminent).foregroundStyle(colors.onAccent)
            }
        }.padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 4)
    }

    // MARK: Rows

    private func row(_ row: ExtensionRow) -> some View {
        let state = catalog.installs[row.pkgName]
        let busy = state?.active == true
        return HStack(spacing: 0) {
            HStack(spacing: 16) {
                icon(row, size: busy ? 24 : 40).frame(width: 40, height: 40)
                    .overlay { if busy { ProgressView().controlSize(.large) } }
                VStack(alignment: .leading, spacing: 4) {
                    Text(row.name).font(.subheadline).lineLimit(1)
                    if let failure = state?.failure { Text(failure).font(.caption).foregroundStyle(.red).lineLimit(3) }
                    else { detail(row, state).font(.caption).foregroundStyle(colors.muted).lineLimit(2) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            .press(row.name, held: "Uninstall", tap: { if !busy { open(row) } }, hold: hold(row, busy: busy))
            actions(row, state)
        }
        .labelStyle(.iconOnly).buttonStyle(.plain).padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 8)
    }

    @ViewBuilder private func icon(_ row: ExtensionRow, size: CGFloat) -> some View {
        switch row {
        case .offer(let offer): ExtensionIcon(address: offer.iconUrl, size: size)
        case .installed(let item) where item.problem != nil || !item.isTrusted:
            Image(.dangerous).resizable().scaledToFit().foregroundStyle(.red).frame(width: size * 0.8)
        case .installed(let item): ExtensionIcon(address: item.iconPath, size: size)
        }
    }

    private func detail(_ row: ExtensionRow, _ state: InstallState?) -> Text {
        var parts: [Text] = []
        func add(_ text: String, warning: Bool = false) {
            if !text.isEmpty { parts.append(warning ? Text(text).foregroundStyle(.red) : Text(text)) }
        }
        switch row {
        case .offer(let offer):
            add(offer.versionName)
            add("lib " + offer.libVersion)
            if offer.contentWarning == .nsfw { add("18+", warning: true) }
        case .installed(let item):
            if !item.lang.isEmpty { add(languageName(item.lang)) }
            add(item.versionName)
            if !item.libVersion.isEmpty { add("lib " + item.libVersion) }
            if item.problem != nil { add("Did not load", warning: true) }
            else if !item.isTrusted { add("UNTRUSTED", warning: true) }
            else if item.isObsolete { add("OBSOLETE", warning: true) }
            else if item.contentWarning == .nsfw { add("18+", warning: true) }
        }
        if let state { add(state.step) }
        return parts.dropFirst().reduce(parts.first ?? Text("")) { Text("\($0) • \($1)") }
    }

    @ViewBuilder private func actions(_ row: ExtensionRow, _ state: InstallState?) -> some View {
        Group {
            if state?.active == true {
                Button("Cancel install", image: .close) { catalog.cancelInstall(row.pkgName, host: runtime.host) }
            } else {
                switch row {
                case .offer(let offer):
                    if state == nil, let page = offer.website { Button("Open in WebView", image: .globe) { website = Website(id: page) } }
                    Button(state == nil ? "Install \(offer.name)" : "Retry", image: state == nil ? .getApp : .refresh) {
                        catalog.install(offer, host: runtime.host)
                    }
                case .installed(let item):
                    if item.problem != nil { Button("Details", image: .info) { problem = item } }
                    else if !item.isTrusted { Button("Trust", image: .verifiedUser) { trust = item } }
                    else { Button("Settings", image: .settings) { details = item } }
                    if item.hasUpdate {
                        Button(state == nil ? "Update" : "Retry", image: state == nil ? .getApp : .refresh) {
                            catalog.update(item, host: runtime.host)
                        }
                    }
                }
            }
        }.font(.system(size: 19)).foregroundStyle(colors.ink).frame(width: 46, height: 46).contentShape(Rectangle())
    }

    private func open(_ row: ExtensionRow) {
        switch row {
        case .offer(let offer): catalog.install(offer, host: runtime.host)
        case .installed(let item):
            if item.problem != nil { problem = item } else if !item.isTrusted { trust = item } else { details = item }
        }
    }

    private func hold(_ row: ExtensionRow, busy: Bool) -> (() -> Void)? {
        guard !busy, case .installed(let item) = row else { return nil }
        return { uninstall = item }
    }
}

/// Where extensions come from.
struct RepositoriesScreen: View {
    @Environment(\.palette) private var colors
    @Environment(RuntimeModel.self) private var runtime
    @Environment(Catalog.self) private var catalog
    @State private var address = ""
    @State private var remove: Repo?
    @State private var notice: String?
    @State private var failure: String?

    private var problem: String? {
        let text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: text), ["https", "http"].contains(url.scheme?.lowercased() ?? ""), url.host?.isEmpty == false else {
            return "A repository address starts with http:// or https://"
        }
        let key = CatalogAddress.key(text)
        return catalog.repos.contains { CatalogAddress.key($0.indexUrl) == key } ? "That repository is already configured" : nil
    }

    var body: some View {
        VStack(spacing: 0) {
            ScreenBar("Extension repositories", back: true) {
                Button("Refresh", image: .refresh) { refresh() }.disabled(runtime.host == nil || catalog.busy != nil)
            }
            if runtime.host == nil { RuntimeNotice().frame(maxHeight: .infinity) }
            else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionCaption("Add a repository")
                        TextField("Repository address", text: $address, prompt: Text("Repository address").foregroundStyle(colors.muted)).keyboardType(.URL).textInputAutocapitalization(.never)
                            .autocorrectionDisabled().submitLabel(.done).onSubmit(add).modifier(Outlined()).disabled(catalog.busy != nil)
                        if let failure { Text(failure).font(.footnote).foregroundStyle(.red) }
                        HStack(spacing: 12) {
                            Button("Add", action: add).buttonStyle(.borderedProminent).foregroundStyle(colors.onAccent)
                                .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty || catalog.busy != nil)
                            if let busy = catalog.busy { ProgressView(); Text(busy).font(.footnote).foregroundStyle(colors.muted) }
                        }
                        Text("Add only repositories you trust. Their extensions run on your phone and make network requests.")
                            .font(.footnote).foregroundStyle(colors.muted)
                        if catalog.repos.isEmpty && catalog.loaded { Text("No repositories are configured.").font(.subheadline).padding(.top, 12) }
                        ForEach(catalog.repos, id: \.indexUrl) { repo in
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(repo.name.isEmpty ? repo.badgeLabel : repo.name).font(.subheadline.weight(.medium))
                                    Text(repo.indexUrl).font(.caption).foregroundStyle(colors.muted).lineLimit(3).textSelection(.enabled)
                                }.frame(maxWidth: .infinity, alignment: .leading)
                                Button("Remove") { remove = repo }.font(.subheadline.weight(.medium)).buttonStyle(.plain)
                                    .foregroundStyle(colors.accent).frame(minHeight: 44).disabled(catalog.busy != nil)
                            }.padding(.top, 8)
                        }
                    }.padding(16)
                }.scrollDismissesKeyboard(.immediately)
            }
        }
        .screenSurface().notice($notice)
        .task(id: runtime.host != nil) { if let host = runtime.host { try? await catalog.reload(host, includeOffers: true) } }
        .alert("Remove extension store", isPresented: presented($remove), presenting: remove) { repo in
            Button("Cancel", role: .cancel) {}
            Button("OK", role: .destructive) {
                catalog.perform("Removing…", host: runtime.host) { try await $0.removeRepo(url: repo.indexUrl) }
            }
        } message: { Text("Do you wish to remove the extension store \"\($0.name)\" (\($0.indexUrl))?") }
    }

    private func add() {
        let url = address.trimmingCharacters(in: .whitespacesAndNewlines)
        failure = problem
        guard failure == nil, let host = runtime.host, catalog.busy == nil else { return }
        catalog.busy = "Adding…"
        Task {
            defer { catalog.busy = nil }
            do {
                _ = try await host.addRepo(url: url)
                address = ""
                notice = "Repository added."
                try? await catalog.reload(host, includeOffers: true)
            } catch { failure = message(error) }
        }
    }

    private func refresh() {
        Task {
            catalog.busy = "Refreshing…"
            await catalog.refresh(runtime.host)
            catalog.busy = nil
            notice = catalog.error ?? "Repositories refreshed."
        }
    }
}

/// The frame around a text field, as Android draws it.
struct Outlined: ViewModifier {
    @Environment(\.palette) private var colors
    func body(content: Content) -> some View {
        content.padding(.horizontal, 16).frame(minHeight: 54)
            .overlay { RoundedRectangle(cornerRadius: 4).stroke(colors.muted, lineWidth: 1) }
    }
}

extension Catalog {
    func refresh(_ host: ExtensionHost?) async {
        guard let host else { return }
        do {
            let failed = try await withHostTimeout(.seconds(90)) { try await host.refreshRepos() }
            try await reload(host, includeOffers: true)
            error = failed.isEmpty ? nil : "The repositories could not be refreshed: " + failed.joined(separator: ", ")
        } catch is CancellationError {
        } catch { self.error = message(error) }
    }
}

func presented<T: Sendable>(_ item: Binding<T?>) -> Binding<Bool> {
    Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })
}

func languageName(_ code: String) -> String {
    code == "all" ? "Multiple languages" : code == "other" ? "Other" : Locale.current.localizedString(forLanguageCode: code) ?? code.uppercased()
}
