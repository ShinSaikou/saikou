import SaikouRuntime
import SwiftUI

/// Making a backup and restoring one, a tab for each.
struct BackupScreen: View {
    @State var tab = 0
    @State private var saving: (document: BackupDocument, name: String, done: (String) -> Void)?
    @State private var exporting = false
    @State private var failure: String?

    var body: some View {
        VStack(spacing: 0) {
            ScreenBar("Backup", back: true) { EmptyView() }
            TabStrip(labels: ["Create", "Restore"], index: $tab)
            TabView(selection: $tab) {
                CreateBackup(save: save).tag(0)
                RestoreBackup(save: save).tag(1)
            }.tabViewStyle(.page(indexDisplayMode: .never))
        }
        .screenSurface()
        .fileExporter(isPresented: $exporting, document: saving?.document, contentType: .data, defaultFilename: saving?.name) { result in
            switch result {
            case .success(let file): saving?.done(file.lastPathComponent)
            case .failure(let error): failure = error.localizedDescription
            }
            saving = nil
        }
        .alert("Backup failed", isPresented: presented($failure), presenting: failure) { _ in Button("OK") {} } message: { Text($0) }
    }

    private func save(_ data: Data, _ name: String, _ done: @escaping (String) -> Void) {
        (saving, exporting) = ((BackupDocument(bytes: data), name, done), true)
    }
}

/// One tab, laid out like a page of settings.
private struct BackupPage<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) { content }
                .frame(maxWidth: .infinity, alignment: .leading).padding(16).toggleStyle(CheckStyle())
        }
    }
}

private struct WideButton: View {
    let title: String
    let action: () -> Void
    @Environment(\.palette) private var colors

    init(_ title: String, action: @escaping () -> Void) { (self.title, self.action) = (title, action) }

    var body: some View {
        Button(action: action) { Text(title).frame(maxWidth: .infinity, minHeight: 32) }
            .buttonStyle(.borderedProminent).foregroundStyle(colors.onAccent)
    }
}

private struct Working: View {
    let text: String
    var body: some View {
        HStack(spacing: 12) {
            ProgressView()
            Text(text).font(.subheadline)
        }.accessibilityElement(children: .combine)
    }
}

private struct CreateBackup: View {
    let save: (Data, String, @escaping (String) -> Void) -> Void
    @Environment(RuntimeModel.self) private var runtime
    @Environment(Library.self) private var library
    @State private var options = BackupOptions()
    @State private var working = false
    @State private var message: String?

    var body: some View {
        BackupPage {
            InlineNotice("Save your library, reading progress and settings to a file. Keep it somewhere other than this phone.")
            ForEach(BackupOptions.choices, id: \.name) { choice in Toggle(choice.name, isOn: $options[dynamicMember: choice.path]) }
            InlineNotice("Include private settings to carry tracker logins. Leave it off and the file contains none, which looks the same as never having logged in.")
            InlineNotice("Imported comics, downloads and extension packages stay on this device.")
            WideButton("Create backup", action: create).disabled(options.isEmpty || library.transferring)
            if working { Working(text: "Creating backup") }
            if let message { InlineNotice(LocalizedStringKey(message)) }
        }
    }

    private func create() {
        library.transferring = true
        (working, message) = (true, nil)
        Task {
            defer { (library.transferring, working) = (false, false) }
            do {
                let backup = try await library.backup(options, runtime: runtime)
                save(backup.data, "saikou-backup.tachibk") { _ in
                    message = "Backup created" + (backup.omitted.isEmpty ? "" : " without the \(backup.omitted.joined(separator: " and the ")), which couldn’t be read")
                }
            } catch { message = "Backup failed. \(error.localizedDescription)" }
        }
    }
}

private struct RestoreBackup: View {
    let save: (Data, String, @escaping (String) -> Void) -> Void
    @Environment(RuntimeModel.self) private var runtime
    @Environment(Library.self) private var library
    @Environment(Catalog.self) private var catalog
    @Environment(\.palette) private var colors
    @State private var options = RestoreOptions()
    @State private var picking = false
    @State private var check: (file: URL, name: String, contents: RestorePreview)?
    @State private var stage: String?
    @State private var task: Task<Void, Never>?
    @State private var message: String?
    @State private var report = RestoreReport.load()
    @State private var files = AutomaticBackups.files()
    @State private var chosen: AutomaticBackups.File?

    var body: some View {
        BackupPage {
            InlineNotice("Restore a backup file made by Saikou or by another reader that uses .tachibk files, or one of the automatic backups below.")
            ForEach(RestoreOptions.choices, id: \.name) { choice in
                Toggle(isOn: $options[dynamicMember: choice.path]) {
                    Text(choice.name)
                    if let note = choice.note { Text(note).font(.footnote).foregroundStyle(colors.muted) }
                }
            }
            WideButton("Restore backup") { picking = true }.disabled(options.isEmpty || library.transferring)
            if let check { checked(check.file, check.name, check.contents) }
            if let stage {
                Working(text: catalog.busy ?? stage)
                Button("Cancel") { task?.cancel() }.font(.subheadline.weight(.medium)).tint(colors.accent)
            }
            if let message { InlineNotice(LocalizedStringKey(message)) }
            if let waiting = report?.extensions.waiting, !waiting.isEmpty, stage == nil { WaitingExtensions(report: $report) }
            if let report {
                NavigationLink { RestoreReportScreen() } label: {
                    BackupRow(title: "Restore report", detail: "Last restore: " + report.date.formatted(date: .abbreviated, time: .shortened))
                }.buttonStyle(.plain)
            }
            SectionCaption("Automatic backups").padding(.top, 8)
            if files.isEmpty { InlineNotice("No automatic backup yet.") }
            ForEach(files) { file in
                Button { chosen = file } label: { BackupRow(title: file.time, detail: "Automatic backup, " + file.size) }.buttonStyle(.plain)
            }
        }
        .onAppear { (report, files) = (.load(), AutomaticBackups.files()) }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.data]) { result in
            switch result {
            case .success(let file): read(file)
            case .failure(let error): message = error.localizedDescription
            }
        }
        .alert(chosen?.time ?? "", isPresented: presented($chosen), presenting: chosen) { file in
            Button("Restore") { read(file.url) }.disabled(options.isEmpty || library.transferring)
            Button("Save a copy") {
                do { save(try Data(contentsOf: file.url), file.url.lastPathComponent) { message = "Saved \($0)" } }
                catch { message = error.localizedDescription }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Automatic backup, " + $0.size) }
    }

    /// What the file holds that this device lacks, before anything is changed.
    private func checked(_ file: URL, _ name: String, _ contents: RestorePreview) -> some View {
        let known = Set(catalog.repos.map { CatalogAddress.key($0.indexUrl) })
        let repositories = options.repositories ? contents.catalogs.filter { !known.contains(CatalogAddress.key($0)) } : []
        let trackers = contents.trackers.sorted()
        let signedOut = trackers.compactMap(Service.init).filter { TrackerAccounts.shared[$0] == nil }
        return VStack(alignment: .leading, spacing: 8) {
            Text(name).font(.subheadline.weight(.medium))
            Text("^[\(contents.titles) title](inflect: true) with ^[\(contents.chapters) chapter](inflect: true)").font(.subheadline)
            if !contents.missing.isEmpty || !signedOut.isEmpty {
                Text("You may need to install any missing extensions and log in to tracking services afterwards to use them.").font(.subheadline)
            }
            names("Missing sources:", contents.missing.values.sorted())
            names("Trackers not logged into:", signedOut.map(\.name))
            names("Extension repositories to add:", repositories)
            ForEach(trackers.filter { Service(rawValue: $0) == nil }, id: \.self) { Text(RestoreReport.foreign($0)).font(.footnote).foregroundStyle(colors.muted) }
            HStack(spacing: 8) {
                PillButton("Restore") { restore(file) }.disabled(options.isEmpty)
                PillButton("Cancel", outlined: true) {
                    try? FileManager.default.removeItem(at: file)
                    check = nil
                }
            }.padding(.top, 4)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).background(colors.bar, in: .rect(cornerRadius: 12))
    }

    @ViewBuilder private func names(_ title: String, _ names: [String]) -> some View {
        if !names.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.bold))
                ForEach(names, id: \.self) { Text("- " + $0).font(.subheadline) }
            }
        }
    }

    private func run(_ first: String, _ work: @escaping () async throws -> Void) {
        guard !library.transferring else { return }
        library.transferring = true
        (stage, message) = (first, nil)
        task = Task {
            defer { (library.transferring, stage, task) = (false, nil, nil) }
            do { try await work() }
            catch is CancellationError { message = "Restore cancelled" }
            catch { message = error.localizedDescription }
        }
    }

    private func read(_ file: URL) {
        check = nil
        run("Reading the backup file") {
            // The picker lends the file only for a while.
            let copy = URL.temporaryDirectory.appending(path: "restore.tachibk")
            let access = file.startAccessingSecurityScopedResource()
            defer { if access { file.stopAccessingSecurityScopedResource() } }
            try? FileManager.default.removeItem(at: copy)
            try FileManager.default.copyItem(at: file, to: copy)
            let contents = try await RestorePreview.read(copy, into: library.snapshot(), sources: runtime.liveSources())
            check = (copy, file.lastPathComponent, contents)
        }
    }

    private func restore(_ file: URL) {
        check = nil
        run("Reading the backup file") {
            defer { try? FileManager.default.removeItem(at: file) }
            let result = try await library.restore(file, options, runtime: runtime, catalog: catalog) { stage = $0 }
            report = result
            message = result.stopped ? "Restore cancelled" : "Restore complete"
        }
    }
}

private struct BackupRow: View {
    let title: String
    let detail: String
    @Environment(\.palette) private var colors

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
            Text(detail).font(.subheadline).foregroundStyle(colors.muted)
        }.multilineTextAlignment(.leading).frame(maxWidth: .infinity, minHeight: 56, alignment: .leading).contentShape(Rectangle())
    }
}

/// The extensions that only a repository of the backup offers, and the button that installs them.
private struct WaitingExtensions: View {
    @Binding var report: RestoreReport?
    @Environment(RuntimeModel.self) private var runtime
    @Environment(Catalog.self) private var catalog
    @Environment(\.palette) private var colors

    var body: some View {
        let waiting = report?.extensions.waiting ?? []
        VStack(alignment: .leading, spacing: 8) {
            Text("From repositories this backup added").font(.body.weight(.medium))
            Text("Extensions run on your phone and make network requests. Install them only if you trust the repository.")
                .font(.subheadline).foregroundStyle(colors.muted)
            ForEach(Dictionary(grouping: waiting, by: \.repository).sorted { $0.key < $1.key }, id: \.key) { address, rows in
                VStack(alignment: .leading, spacing: 2) {
                    if let title = rows.first?.title, !title.isEmpty { Text(title).font(.subheadline.weight(.medium)) }
                    Text(address).font(.footnote).foregroundStyle(colors.muted).textSelection(.enabled)
                    Text(rows.map(\.name).joined(separator: ", ")).font(.subheadline)
                }
            }
            if let busy = catalog.busy { Working(text: busy) }
            PillButton("Install all") {
                guard let host = runtime.host, var result = report else { return }
                Task {
                    result.extensions = await catalog.installWaiting(result.extensions, host: host)
                    result.save()
                    report = result
                }
            }.disabled(runtime.host == nil || catalog.busy != nil)
        }.padding(.vertical, 4)
    }
}

struct RestoreReportScreen: View {
    @Environment(Catalog.self) private var catalog
    @Environment(RuntimeModel.self) private var runtime
    @Environment(\.palette) private var colors
    @State private var report = RestoreReport.load()
    private let accounts = TrackerAccounts.shared

    var body: some View {
        SettingsPage("Restore report") {
            if let report { contents(report) } else { InlineNotice("No restore has finished on this device yet") }
        }.task(id: runtime.host != nil) { if let host = runtime.host { try? await catalog.reload(host, includeOffers: true) } }
    }

    @ViewBuilder private func contents(_ report: RestoreReport) -> some View {
        let missing = report.missing.filter { !catalog.sourceIDs.contains($0.key) }.values.sorted()
        let signedOut = report.trackers.compactMap(Service.init).filter { accounts[$0] == nil }
        let foreign = report.trackers.filter { Service(rawValue: $0) == nil }
        let extensions = report.extensions
        VStack(alignment: .leading, spacing: 3) {
            Text(report.date.formatted(date: .abbreviated, time: .shortened))
            ForEach(report.counts, id: \.self) { Text($0).font(.subheadline).foregroundStyle(colors.muted) }
        }
        if missing.isEmpty && signedOut.isEmpty && foreign.isEmpty && extensions.waiting.isEmpty && report.errors.isEmpty && extensions.errors.isEmpty {
            InlineNotice("Nothing is missing")
        }
        if !extensions.waiting.isEmpty { WaitingExtensions(report: $report) }
        names("Installed", extensions.installed)
        names("Trust to use", extensions.untrusted, "Trust them in Browse > Extensions if you recognise the signer.")
        names("Not in any extension repository", extensions.notFound)
        names("Repositories that couldn’t be read", extensions.unread)
        if !missing.isEmpty {
            names("Missing sources", missing)
            OptionLink("Open Extensions", .puzzle) { ExtensionsScreen() }
        }
        if !signedOut.isEmpty {
            SectionCaption("Trackers not logged into").padding(.top, 8)
            ForEach(signedOut) { service in
                HStack {
                    Text(service.name)
                    Spacer()
                    NavigationLink("Sign in") { TrackingSettings() }.font(.subheadline.weight(.medium)).foregroundStyle(colors.accent)
                }.frame(minHeight: 44)
            }
        }
        ForEach(foreign, id: \.self) { InlineNotice(LocalizedStringKey(RestoreReport.foreign($0))) }
        if report.groups > 0 {
            InlineNotice("Merged entries aren’t on iOS yet. The backup’s ^[\(report.groups) merged entry](inflect: true) came as separate titles.")
        }
        names("Settings left as they were", report.refused, "This app has nothing like the backup’s value.")
        let errors = report.errors + extensions.errors
        if !errors.isEmpty {
            SectionCaption("Errors").padding(.top, 8)
            ShareLink(item: errors.joined(separator: "\n")) { Text("Export error log") }.font(.subheadline.weight(.medium)).tint(colors.accent)
            ForEach(errors.indices, id: \.self) { Text(errors[$0]).font(.subheadline).textSelection(.enabled) }
        }
    }

    @ViewBuilder private func names(_ title: String, _ names: [String], _ note: String? = nil) -> some View {
        if !names.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                Text(names.joined(separator: ", ")).font(.subheadline).foregroundStyle(colors.muted).textSelection(.enabled)
                if let note { Text(note).font(.footnote).foregroundStyle(colors.muted) }
            }.padding(.vertical, 4)
        }
    }
}

extension RestoreReport {
    static func foreign(_ tracker: Int) -> String { "Tracker \(tracker) is not available in Saikou. Its links are restored and kept." }

    fileprivate var counts: [String] {
        var lines = ["\(added) entries restored, \(merged) merged with entries already in the library, \(failed) could not be restored"]
        if covers > 0 { lines.append(covers == 1 ? "1 custom cover restored" : "\(covers) custom covers restored") }
        if settings > 0 { lines.append(settings == 1 ? "1 app setting restored" : "\(settings) app settings restored") }
        if kept > 0 { lines.append("\(kept) settings that only Android has are kept for your next backup") }
        if sources > 0 { lines.append(sources == 1 ? "Settings of 1 source restored" : "Settings of \(sources) sources restored") }
        if stopped { lines.append("The restore was stopped before it finished") }
        return lines
    }
}
