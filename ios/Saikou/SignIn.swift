import Network
import SafariServices
import SwiftUI

private struct Browser: UIViewControllerRepresentable, Identifiable {
    let url: URL
    nonisolated var id: URL { url }
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

// Listen only on the phone's loopback interface and only while Safari is showing.
// This is the same registered redirect as the Android clients.
@MainActor @Observable
private final class Callback {
    var browser: Browser?
    var error: String?
    var busy = false
    var connected = false
    private var listener: NWListener?
    private var login: Login?

    func begin(_ request: Login) {
        do {
            let url = try request.address()
            let params = NWParameters.tcp
            params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: 18796)
            let server = try NWListener(using: params)
            server.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    guard let self, self.login?.state == request.state else { return }
                    switch state {
                    case .ready: self.browser = Browser(url: url)
                    case .failed(let reason): self.stop(); self.error = reason.localizedDescription
                    default: break
                    }
                }
            }
            server.newConnectionHandler = { [weak self] connection in
                connection.start(queue: .main)
                Task { @MainActor in self?.receive(connection, buffer: Data()) }
            }
            listener = server
            login = request
            busy = true
            error = nil
            server.start(queue: .main)
        } catch { self.error = error.localizedDescription }
    }

    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, done, error in
            Task { @MainActor in
                guard let self, let login = self.login, let data, error == nil, buffer.count + data.count <= 32768 else {
                    connection.cancel()
                    return
                }
                let bytes = buffer + data
                let request = String(decoding: bytes, as: UTF8.self)
                if !done && !request.contains("\r\n\r\n") { self.receive(connection, buffer: bytes); return }
                let parts = request.components(separatedBy: "\r\n")[0].split(separator: " ")
                guard parts.count == 3, parts[0] == "GET", let url = URLComponents(string: String(parts[1])),
                      url.path == "/callback", request.lowercased().contains("\r\nhost: 127.0.0.1:18796\r\n") else {
                    connection.cancel()
                    return
                }
                var fields: [String: String] = [:]
                for field in url.queryItems ?? [] { fields[field.name] = field.value }
                if login.service == .anilist && fields.isEmpty {
                    self.send(connection, html: "<script>if(location.hash)location.replace('/callback?'+location.hash.slice(1))</script>")
                    return
                }
                guard fields["state"] == login.state else { connection.cancel(); return }
                self.send(connection, html: "Return to Saikou.")
                self.login = nil
                self.listener?.cancel()
                self.listener = nil
                self.browser = nil
                defer { self.busy = false }
                do {
                    try await Accounts.shared.connect(login, response: fields)
                    self.connected = true
                } catch { self.error = error.localizedDescription }
            }
        }
    }

    private func send(_ connection: NWConnection, html: String) {
        let header = "HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nConnection: close\r\n\r\n"
        connection.send(content: Data((header + html).utf8), completion: .contentProcessed { _ in connection.cancel() })
    }

    func stop() {
        guard login != nil else { return }
        listener?.cancel()
        listener = nil
        browser = nil
        login = nil
        busy = false
    }
}

struct AccountSection: View {
    let service: Service
    @State private var callback = Callback()
    @State private var client = ""
    @State private var access = ""

    var body: some View {
        Section {
            if callback.connected {
                Label("Connected", image: .checkCircle).foregroundStyle(.green)
                if service != .drive { AutoTracking(service: service) }
                Button("Disconnect", role: .destructive) {
                    Task {
                        do {
                            try await Accounts.shared.signOut(service)
                            callback.connected = false
                        } catch { callback.error = error.localizedDescription }
                    }
                }
            } else {
                if service != .drive || service.clientID.isEmpty {
                    TextField("OAuth client ID", text: $client).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Text("Registered redirect").font(.caption).foregroundStyle(.secondary)
                    Text(Service.callback).font(.footnote.monospaced()).textSelection(.enabled)
                }
                Button("Sign in with \(service.name)") {
                    let id = client.trimmingCharacters(in: .whitespacesAndNewlines)
                    if service != .drive { UserDefaults.standard.set(id, forKey: service.key + ".client") }
                    callback.begin(Login(service: service, client: id))
                }.disabled(client.isEmpty || callback.busy)
                DisclosureGroup("Use an access token") {
                    SecureField("Access token", text: $access).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Save in Keychain") {
                        Task {
                            do {
                                try await Accounts.shared.useToken(access.trimmingCharacters(in: .whitespacesAndNewlines), for: service)
                                access = ""
                                callback.connected = true
                                callback.error = nil
                            } catch { callback.error = error.localizedDescription }
                        }
                    }.disabled(access.isEmpty || callback.busy)
                }
            }
            if callback.busy { ProgressView() }
            if let error = callback.error { Text(error).foregroundStyle(.red) }
        } header: { Text(service.name) }
        .onAppear { client = service.clientID; callback.connected = service.connected }
        .sheet(item: $callback.browser, onDismiss: { callback.stop() }) { $0.ignoresSafeArea() }
        .onDisappear { callback.stop() }
    }
}

private struct AutoTracking: View {
    let service: Service
    @State private var enabled = false
    var body: some View {
        Toggle("Send finished chapters", isOn: $enabled)
            .onAppear { enabled = service.automatic }
            .onChange(of: enabled) { _, flag in UserDefaults.standard.set(flag, forKey: service.key + ".auto") }
    }
}
