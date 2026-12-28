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
final class SignIn {
    fileprivate var browser: Browser?
    private(set) var error: String?
    /// The service whose page is open.
    private(set) var service: Service?
    /// The service that `error` is about.
    private(set) var failed: Service?
    /// Goes up whenever something was done with an account.
    private(set) var runs = 0
    private var listener: NWListener?
    private var login: Login?

    func begin(_ service: Service, client: String? = nil) {
        stop()
        begin(Login(service: service, client: client ?? service.clientID))
    }

    private func begin(_ request: Login) {
        service = request.service
        error = nil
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
                    case .failed(let reason): self.stop(); self.failed = request.service; self.fail(reason)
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
            server.start(queue: .main)
        } catch { fail(error) }
    }

    private func fail(_ error: Error) {
        self.error = error.localizedDescription
        failed = service ?? failed
        service = nil
    }

    /// Runs what belongs to the account of `service`, and says what went wrong.
    func run(_ service: Service, _ action: () async throws -> Void) async {
        error = nil
        do { try await action() } catch { failed = service; fail(error) }
        runs += 1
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
                await self.run(login.service) { try await Accounts.shared.connect(login, response: fields) }
                self.service = nil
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
        service = nil
    }
}

extension View {
    /// Shows the service's page while `flow` waits for the answer.
    func signInPage(_ flow: SignIn) -> some View {
        @Bindable var flow = flow
        return sheet(item: $flow.browser, onDismiss: { flow.stop() }) { $0.ignoresSafeArea() }.onDisappear { flow.stop() }
    }
}

/// For builds that come without a client ID, and for tokens made on the service's website.
struct ManualSignIn: View {
    let service: Service
    let flow: SignIn
    @State private var client = ""
    @State private var access = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("OAuth client ID", text: $client)
            Text("Registered redirect: \(Text(Service.callback).font(.footnote.monospaced()))").font(.footnote).textSelection(.enabled)
            Button("Sign in with \(service.name)") {
                let id = client.trimmingCharacters(in: .whitespacesAndNewlines)
                UserDefaults.standard.set(id, forKey: service.key + ".client")
                flow.begin(service, client: id)
            }.disabled(client.isEmpty || flow.service != nil)
            SecureField("Access token", text: $access)
            Button("Save in Keychain") {
                Task {
                    await flow.run(service) { try await Accounts.shared.useToken(access.trimmingCharacters(in: .whitespacesAndNewlines), for: service) }
                    if flow.error == nil { access = "" }
                }
            }.disabled(access.isEmpty)
        }
        .textInputAutocapitalization(.never).autocorrectionDisabled().textFieldStyle(.roundedBorder)
        .onAppear { client = service.clientID }
    }
}

struct DriveSection: View {
    @State private var flow = SignIn()
    @State private var connected = Service.drive.connected

    var body: some View {
        Section {
            if connected {
                Label("Connected", image: .checkCircle).foregroundStyle(.green)
                Button("Disconnect", role: .destructive) { Task { await flow.run(.drive) { try await Accounts.shared.signOut(.drive) } } }
            } else if Service.drive.clientID.isEmpty { ManualSignIn(service: .drive, flow: flow).buttonStyle(.borderless) }
            else {
                Button("Sign in with Google Drive") { flow.begin(.drive) }.disabled(flow.service != nil)
                if !Service.drive.builtIn {
                    DisclosureGroup("Sign in with your own client") { ManualSignIn(service: .drive, flow: flow).buttonStyle(.borderless) }
                }
            }
            if flow.service != nil { ProgressView() }
            if let error = flow.error { Text(error).foregroundStyle(.red) }
        } header: { Text("Google Drive") }
        .signInPage(flow).onChange(of: flow.runs) { look() }
    }

    private func look() { connected = Service.drive.connected }
}
