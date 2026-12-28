import SwiftUI

struct TrackingSettings: View {
    @Environment(Library.self) private var library
    @Environment(\.palette) private var colors
    @AppStorage(TrackerLink.automatic) private var automatic = true
    @AppStorage(MarkedChapters.key) private var marked = MarkedChapters.always
    @State private var flow = SignIn()
    @State private var leaving: Service?
    private let accounts = TrackerAccounts.shared

    var body: some View {
        SettingsPage("Tracking") {
            HStack(alignment: .top, spacing: 16) {
                Image(.info)
                Text("Saikou sends the chapters you read to the trackers you sign in to. It changes the app’s chapters only when you compare and choose to.")
            }.font(.subheadline).foregroundStyle(colors.muted)
            SectionCaption("Trackers", accent: true).padding(.top, 8)
            ForEach(Service.trackers) { row($0) }
            ForEach(accounts.signedIn) { service in
                let ready = accounts[service]?.expired == false
                NavigationLink { ComparisonScreen(service: service) } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Compare with \(service.name)")
                        Text(ready ? "Find the entries where \(service.name) and the app disagree, and choose which to keep" : "Sign in again to compare")
                            .font(.subheadline).foregroundStyle(colors.muted)
                    }.multilineTextAlignment(.leading).frame(maxWidth: .infinity, minHeight: 56, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(!ready).opacity(ready ? 1 : 0.38)
            }
            SectionCaption("Progress", accent: true).padding(.top, 8)
            Toggle(isOn: $automatic) {
                Text("Update progress after reading")
                Text("A chapter finished in the reader is sent to the entry’s trackers").font(.footnote).foregroundStyle(colors.muted)
            }
            ChipRow("Update progress when marked as read", MarkedChapters.allCases, value: $marked, inset: 0, name: \.rawValue)
            if library.queued > 0 { waiting }
        }
        .signInPage(flow)
        .task { for service in accounts.signedIn where accounts[service]?.name.isEmpty == true { await Accounts.shared.describe(service) } }
        .alert("Sign out of \(leaving?.name ?? "")?", isPresented: Binding(get: { leaving != nil }, set: { if !$0 { leaving = nil } }), presenting: leaving) { service in
            Button("Sign out", role: .destructive) { Task { await flow.run(service) { try await Accounts.shared.signOut(service) } } }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Saikou stops sending your progress to this tracker. Your entries on the tracker stay as they are.")
        }
    }

    private func row(_ service: Service) -> some View {
        let account = accounts[service], signing = flow.service == service
        let status = signing ? "Finish signing in on the page that opened" : account == nil ? "Signed out"
            : account?.expired == true ? "The tracker no longer accepts this device’s sign-in. Sign in again"
            : account?.name.isEmpty == false ? "Signed in as \(account?.name ?? "")" : "Signed in"
        return VStack(alignment: .leading, spacing: 8) {
            Text(service.name).font(.body.weight(.medium)).accessibilityAddTraits(.isHeader)
            Text(status).font(.subheadline).foregroundStyle(account?.expired == true && !signing ? .red : colors.muted)
            HStack(spacing: 8) {
                if signing { PillButton("Cancel", outlined: true) { flow.stop() } }
                else {
                    if account?.expired != false, !service.clientID.isEmpty {
                        PillButton(account == nil ? "Sign in" : "Sign in again") { flow.begin(service) }.disabled(flow.service != nil)
                    }
                    if account != nil { PillButton("Sign out", outlined: true) { leaving = service } }
                }
            }
            if account?.expired != false, !service.builtIn {
                DisclosureGroup("Sign in with your own client") { ManualSignIn(service: service, flow: flow).padding(.top, 8) }.font(.subheadline)
            }
            if let error = flow.error, flow.failed == service { Text(error).font(.subheadline).foregroundStyle(.red) }
        }.padding(.vertical, 4)
    }

    private var waiting: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionCaption("Waiting to be sent", accent: true)
            Text("^[\(library.queued) update](inflect: true)").font(.subheadline)
            if let error = library.trackError { Text(error).font(.footnote).foregroundStyle(colors.muted) }
            PillButton("Send now", outlined: true) { Task { await library.sendPendingTracks() } }.disabled(library.sendingTracks)
        }.padding(.top, 8)
    }
}
