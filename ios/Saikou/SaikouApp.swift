import SwiftUI

@main
struct SaikouApp: App {
    @State private var runtime: RuntimeModel

    init() {
        // The runtime boots in the background from launch; no screen waits for it.
        let runtime = RuntimeModel()
        runtime.start()
        _runtime = State(initialValue: runtime)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(runtime)
        }
    }
}
