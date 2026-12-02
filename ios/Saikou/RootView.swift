import SwiftUI

enum AppTab: Hashable {
    case library, updates, history, browse, more
}

/// The app's sections: a tab bar on iPhone, a sidebar on iPad.
struct RootView: View {
    @State private var tab: AppTab = LaunchOptions.opensRuntimeStatus ? .more : .library

    var body: some View {
        TabView(selection: $tab) {
            Tab("Library", systemImage: "books.vertical", value: AppTab.library) {
                PlaceholderScreen(title: "Library", message: "Your library will show here.")
            }
            Tab("Updates", systemImage: "bell", value: AppTab.updates) {
                PlaceholderScreen(title: "Updates", message: "New chapters of your entries will show here.")
            }
            Tab("History", systemImage: "clock.arrow.circlepath", value: AppTab.history) {
                PlaceholderScreen(title: "History", message: "Chapters you read will show here.")
            }
            Tab("Browse", systemImage: "safari", value: AppTab.browse) {
                PlaceholderScreen(title: "Browse", message: "Sources and extensions will show here.")
            }
            Tab("More", systemImage: "ellipsis.circle", value: AppTab.more) {
                MoreScreen()
            }
        }
        .tabViewStyle(.sidebarAdaptable)
    }
}

/// A section that has no screen yet.
struct PlaceholderScreen: View {
    let title: LocalizedStringResource
    let message: LocalizedStringResource

    var body: some View {
        NavigationStack {
            Text(message)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .navigationTitle(Text(title))
        }
    }
}

enum MoreRoute: Hashable {
    case runtime
}

struct MoreScreen: View {
    @State private var path: [MoreRoute] = LaunchOptions.opensRuntimeStatus ? [.runtime] : []

    var body: some View {
        NavigationStack(path: $path) {
            List {
                NavigationLink(value: MoreRoute.runtime) {
                    Label("Extension runtime", systemImage: "cpu")
                }
            }
            .navigationTitle("More")
            .navigationDestination(for: MoreRoute.self) { route in
                switch route {
                case .runtime: RuntimeStatusScreen()
                }
            }
        }
    }
}

/// Launch arguments for checking a screen without tapping to it, such as
/// `-SaikouOpenRuntimeStatus YES` (read through the arguments domain of UserDefaults).
enum LaunchOptions {
    static var opensRuntimeStatus: Bool {
        UserDefaults.standard.bool(forKey: "SaikouOpenRuntimeStatus")
    }
}
