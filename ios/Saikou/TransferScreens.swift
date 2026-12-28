import SaikouRuntime
import SwiftUI
import UniformTypeIdentifiers

struct RestoreScreen: View {
    var initialFile: URL? = nil
    @Environment(Library.self) private var library
    @Environment(RuntimeModel.self) private var runtime
    @State private var picking = false
    @State private var preview: RestorePreview?
    @State private var message: String?
    @AppStorage("lastRestore") private var report = ""
    @Environment(Catalog.self) private var catalog
    @State private var restoreCatalogs = true
    @State private var installExtensions = true
    @State private var confirming = false

    var body: some View {
        Form {
            Section {
                Button("Choose backup", image: .folder) { picking = true }.disabled(library.transferring)
            } footer: {
                Text("Choose a Saikou or compatible .tachibk backup in Files. Review the contents before merging with your library.")
            }
            if library.transferring { ProgressView(catalog.busy ?? "Processing backup…") }
            if let preview {
                Section("Backup contents") {
                    LabeledContent("Titles", value: String(preview.titles))
                    LabeledContent("Chapters", value: String(preview.chapters))
                    if preview.skipped > 0 { LabeledContent("Skipped entries", value: String(preview.skipped)) }
                    if !preview.missing.isEmpty {
                        DisclosureGroup("\(preview.missing.count) missing sources") {
                            ForEach(preview.missing.keys.sorted(), id: \.self) { id in
                                Text(preview.missing[id] ?? id)
                            }
                        }
                    }
                    if preview.invalidCatalogs > 0 {
                        LabeledContent("Invalid or non-HTTPS repositories skipped", value: String(preview.invalidCatalogs))
                    }
                }
                let addresses = newCatalogs(preview)
                if !addresses.isEmpty || !preview.missing.isEmpty {
                    Section {
                        if !addresses.isEmpty {
                            Toggle("Restore extension repositories", isOn: $restoreCatalogs)
                            ForEach(addresses, id: \.self) { url in
                                Text(url).font(.footnote).textSelection(.enabled)
                            }
                        }
                        if !preview.missing.isEmpty {
                            Toggle("Install missing extensions", isOn: $installExtensions)
                        }
                    } header: { Text("Extensions") }
                    footer: {
                        Text("Only add repositories you trust. Saikou matches extensions by source ID and keeps installed packages. You may need to review signing fingerprints in Browse.")
                    }.disabled(library.transferring)
                }
                Section {
                    Button("Merge into library") {
                        if restoreCatalogs && !addresses.isEmpty { confirming = true }
                        else { merge(preview, addresses: []) }
                    }
                    .disabled(library.transferring || catalog.busy != nil)
                    .alert("Add repositories from this backup?", isPresented: $confirming) {
                        Button(installExtensions && !preview.missing.isEmpty ? "Add and install" : "Add repositories") {
                            merge(preview, addresses: addresses)
                        }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("Extensions run on your phone and make network requests. Continue only if you trust these repositories.\n\n" + addresses.joined(separator: "\n"))
                    }
                    Button("Cancel", role: .cancel) { self.preview = nil }.disabled(library.transferring)
                } footer: {
                    Text("Keeps existing books. Restores reading progress, history, categories and tracking links.")
                }
            }
            if let message { Section { Text(message).textSelection(.enabled) } }
            NavigationLink("Manage extensions") { ExtensionsScreen() }
        }
        .navigationTitle("Restore backup")
        .task { if let initialFile, preview == nil, message == nil { await read(initialFile) } }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.data]) { result in
            do {
                let url = try result.get()
                Task { await read(url) }
            } catch { message = error.localizedDescription }
        }
    }

    private func newCatalogs(_ preview: RestorePreview) -> [String] {
        let known = Set(catalog.repos.map { CatalogAddress.key($0.indexUrl) })
        return preview.catalogs.filter { !known.contains(CatalogAddress.key($0)) }
    }

    private func merge(_ preview: RestorePreview, addresses: [String]) {
        guard !library.transferring else { return }
        let install = installExtensions && !preview.missing.isEmpty
        library.transferring = true
        Task {
            defer { library.transferring = false }
            do {
                // A failed download must never undo a successful library merge.
                try await library.commit(preview.image)
                self.preview = nil
                var lines = ["Restored \(preview.titles) titles and \(preview.chapters) chapters."]
                if preview.skipped > 0 { lines.append("Skipped entries · \(preview.skipped)") }
                if preview.invalidCatalogs > 0 { lines.append("Skipped repositories · \(preview.invalidCatalogs)") }
                if !addresses.isEmpty || install {
                    if let host = await runtime.readyHost() {
                        lines += await catalog.restore(addresses: addresses, missing: preview.missing, install: install, host: host)
                    } else { lines.append(ComicError.unavailable.localizedDescription) }
                } else if !preview.missing.isEmpty {
                    lines.append("Missing sources · " + preview.missing.values.sorted().joined(separator: ", "))
                }
                report = lines.joined(separator: "\n")
                message = report
            } catch { message = error.localizedDescription }
        }
    }

    private func read(_ url: URL) async {
        library.transferring = true
        defer { library.transferring = false }
        preview = nil
        message = nil
        restoreCatalogs = true
        installExtensions = true
        do {
            var sources: [Source] = []
            if let host = await runtime.readyHost() {
                sources = (try? await withHostTimeout(.seconds(15)) { try await host.sources() }) ?? []
            }
            preview = try await RestorePreview.read(url, into: library.snapshot(), sources: sources)
        } catch { message = error.localizedDescription }
    }
}

struct SyncScreen: View {
    @Environment(Library.self) private var library
    @Environment(RuntimeModel.self) private var runtime
    @AppStorage("sync.drive") private var drive = true
    @AppStorage("sync.folder") private var address = ""
    @AppStorage("sync.user") private var username = ""
    @AppStorage("sync.last") private var last = 0.0
    @State private var password = ""
    @State private var message: String?

    private var key: String { "dav." + fileKey(address + "\n" + username) }

    var body: some View {
        Form {
            Section {
                Picker("Storage", selection: $drive) {
                    Text("Google Drive").tag(true)
                    Text("WebDAV").tag(false)
                }.pickerStyle(.segmented)
            } footer: { Text("Use the same account and folder as Saikou on Android.") }
            if drive {
                AccountSection(service: .drive)
            } else {
                Section {
                    TextField("HTTPS folder URL", text: $address).keyboardType(.URL)
                    TextField("Username", text: $username)
                    SecureField(Vault.read(key) == nil ? "Password" : "Password saved in Keychain", text: $password)
                    if Vault.read(key) != nil {
                        Button("Forget password", role: .destructive) {
                            do { try Vault.save(key, nil); password = ""; message = "Password removed." }
                            catch { message = error.localizedDescription }
                        }
                    }
                } header: { Text("WebDAV") }
                footer: { Text("Enter the parent folder of saikou-sync. Use an app password if your server requires one.") }
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .onChange(of: key) { password = "" }
            }
            Section {
                if library.transferring { ProgressView("Updating library…") }
                else {
                    Button("Download changes", image: .download) { sync(upload: false) }
                    Button("Sync now", image: .sync) { sync(upload: true) }
                }
                if let message { Text(message) }
                if last > 0 { LabeledContent("Last transfer", value: Date(timeIntervalSince1970: last).formatted()) }
            } footer: {
                Text("Download changes merges Android data into this device. Sync now also uploads online titles, chapter progress, history and tracking links. Comic files, downloads and credentials stay on this device.")
            }
        }
        .disabled(library.transferring)
        .onChange(of: drive) { message = nil }
        .navigationTitle("Sync")
    }

    private func sync(upload: Bool) {
        guard !library.transferring else { return }
        library.transferring = true
        message = nil
        Task {
            defer { library.transferring = false }
            do {
                let store: any SyncStore
                let identity: String
                if drive {
                    let backend = DriveStore()
                    identity = "drive." + fileKey(try await backend.identity())
                    store = backend
                } else {
                    let value = password.isEmpty ? Vault.read(key).flatMap { String(data: $0, encoding: .utf8) } ?? "" : password
                    store = try WebDAVStore(address: address, username: username, password: value)
                    identity = key
                    if !password.isEmpty { try Vault.save(key, Data(value.utf8)); password = "" }
                }
                let folder = URL.applicationSupportDirectory.appending(path: "Sync", directoryHint: .isDirectory)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let file = folder.appending(path: identity + ".json")
                let state = FileManager.default.fileExists(atPath: file.path)
                    ? try JSONDecoder().decode(SyncState.self, from: Data(contentsOf: file)) : SyncState()
                let sources = (try? await runtime.host?.sources()) ?? []
                var run = SyncRun(store: store, sources: sources, image: try library.snapshot(), state: state)
                try await run.sync(upload: upload)
                if run.received > 0 { try await library.commit(run.image) }
                try JSONEncoder().encode(run.state).write(to: file, options: .atomic)
                last = Date.now.timeIntervalSince1970
                message = "Merged \(run.received) files. Sent \(run.sent) titles."
            } catch { message = error.localizedDescription }
        }
    }
}
