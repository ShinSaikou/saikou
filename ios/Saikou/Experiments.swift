import SwiftUI

/// Features still being tried. Their switches stay on this device.
enum Experiments {
    static let interval = "experimental.interval"
    static let twoPages = "experimental.twoPages"
}

struct ExperimentsScreen: View {
    @Environment(Library.self) private var library
    @AppStorage(Experiments.interval) private var interval = false
    @AppStorage(Experiments.twoPages) private var twoPages = false

    var body: some View {
        SettingsPage("Experimental") {
            InlineNotice("These change how the app works in ways that may not suit every source or device. Each one is off until you turn it on, and turning it off again puts things back as they were.")
            Toggle(isOn: $interval) {
                Text("Custom update interval per entry")
                Text("Lets you set how many days apart an entry is checked, from its Update interval dialog, instead of the estimate from its release dates. The library’s Custom update interval filter finds those entries. The setting stays on this device and is not in backups. Turning this off puts every entry back on its estimate.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Toggle(isOn: $twoPages) {
                Text("Two pages side by side")
                Text("Lets the left to right and right to left paged modes show two pages at once, as a printed book does: in landscape, always or never, as you choose in the reader settings. The first page and wide pages stand alone, wide pages whole rather than split or rotated, and Shift pages in the reader’s menu moves the pairing by one page for that entry. Until a page has loaded its size is a guess, so a pair can change as wide pages turn up. The setting stays on this device and is not in backups.")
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
