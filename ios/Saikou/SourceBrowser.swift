import SaikouRuntime
import SwiftUI
import WebKit

private struct SessionCookies: Codable, Sendable {
    struct Cookie: Codable, Sendable {
        var name: String
        var value: String
        var domain: String
        var path: String
        var expiresAt: Int64?
        var secure: Bool
        var httpOnly: Bool
        var hostOnly: Bool
    }
    let url: String
    let cookies: [Cookie]
}

extension URL {
    /// An address the app's browser opens: HTTPS, with no sign-in in it.
    init?(website address: String) {
        guard let url = URL(string: address), url.scheme == "https", url.host != nil,
              url.user == nil, url.password == nil else { return nil }
        self = url
    }
}

// A disposable browser for one source. Only an explicit tap shares that site's session.
@MainActor
private final class SourceSession: NSObject, WKNavigationDelegate, ObservableObject {
    let web: WKWebView
    let origin: URL
    @Published var problem: String?
    @Published var loaded = false

    init(origin: URL) {
        self.origin = origin
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        web = WKWebView(frame: .zero, configuration: config)
        // The site's check gives its pass to this name, so sources must go by the same one.
        web.customUserAgent = HostConfiguration.userAgent
        super.init()
        web.navigationDelegate = self
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url, url.scheme == "https",
              action.targetFrame?.isMainFrame == false || url.host == origin.host else {
            if action.targetFrame?.isMainFrame == true { problem = "This link leaves the source website." }
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loaded = webView.url?.host == origin.host && webView.url?.scheme == "https"
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        problem = error.localizedDescription
    }

    func share(with host: ExtensionHost) async throws {
        guard let domain = origin.host, loaded else { throw TransferError.address }
        let all = await web.configuration.websiteDataStore.httpCookieStore.allCookies()
        let selected = all.compactMap { cookie -> SessionCookies.Cookie? in
            // A check's pass is often made out to the whole site, ".example.com" for "www.example.com".
            let owner = cookie.domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
            guard domain.lowercased() == owner || domain.lowercased().hasSuffix("." + owner) else { return nil }
            return SessionCookies.Cookie(name: cookie.name, value: cookie.value, domain: owner, path: cookie.path,
                expiresAt: cookie.expiresDate?.millis, secure: true, httpOnly: cookie.isHTTPOnly,
                hostOnly: !cookie.domain.hasPrefix("."))
        }
        guard !selected.isEmpty else { problem = "No session found. Finish verification on the source first."; return }
        let _: Empty = try await host.call("net.cookies.set", SessionCookies(url: origin.absoluteString, cookies: selected))
        problem = nil
    }
}

private struct SessionView: UIViewRepresentable {
    let session: SourceSession
    func makeUIView(context: Context) -> WKWebView {
        session.web.load(URLRequest(url: session.origin))
        return session.web
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

struct SourceBrowser: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(RuntimeModel.self) private var runtime
    @StateObject private var session: SourceSession
    let retry: () -> Void
    @State private var confirm = false

    init(url: URL, retry: @escaping () -> Void) {
        _session = StateObject(wrappedValue: SourceSession(origin: url))
        self.retry = retry
    }

    var body: some View {
        NavigationStack {
            VStack {
                if let problem = session.problem { Text(problem).font(.footnote).foregroundStyle(.secondary) }
                SessionView(session: session)
            }
            .navigationTitle(session.origin.host ?? "Source")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Use session") { confirm = true }.disabled(!session.loaded)
                }
            }
            .confirmationDialog("Share this site's session with the extension runtime?", isPresented: $confirm, titleVisibility: .visible) {
                Button("Share and retry") {
                    guard let host = runtime.host else { return }
                    Task {
                        do {
                            try await session.share(with: host)
                            if session.problem == nil { dismiss(); retry() }
                        } catch { session.problem = error.localizedDescription }
                    }
                }
            } message: {
                Text("Installed extensions can use this site's cookies. Continue only if you trust them.")
            }
        }
    }
}
