import SaikouRuntime
import SwiftUI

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
                DriveSection()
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
