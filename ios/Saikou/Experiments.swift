import SwiftUI

/// Features still being tried. Their switches stay on this device.
enum Experiments {
    static let interval = "experimental.interval"
}

struct ExperimentsScreen: View {
    @Environment(Library.self) private var library
    @AppStorage(Experiments.interval) private var interval = false

    var body: some View {
        SettingsPage("Experimental") {
            InlineNotice("These change how the app works in ways that may not suit every source or device. Each one is off until you turn it on, and turning it off again puts things back as they were.")
            Toggle(isOn: $interval) {
                Text("Custom update interval per entry")
                Text("Lets you set how many days apart an entry is checked, from its Update interval dialog, instead of the estimate from its release dates. The library’s Custom update interval filter finds those entries. The setting stays on this device and is not in backups. Turning this off puts every entry back on its estimate.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .onChange(of: interval) {
            guard !interval else { return }
            for item in library.listings.values { library.check(item, every: nil) }
            // One that couldn't be saved still goes by its own days, so the switch stays on for another try.
            interval = library.listings.values.contains { $0.rhythm?.chosen == true }
        }
    }
}
