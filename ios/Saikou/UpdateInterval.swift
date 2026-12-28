import SwiftUI

/// Why and when a title is checked, and with the experimental switch on, how often.
struct UpdateInterval: View {
    let item: Listing
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var colors
    @AppStorage(Experiments.interval) private var choosing = false
    private var day = DayStyle()

    init(item: Listing) { self.item = item }

    /// A chosen interval stays changeable after the switch is off.
    private var offered: Bool {
        guard item.added != nil, case .online(_, let manga) = item.book.origin else { return false }
        return (choosing || item.rhythm?.chosen == true) && library.updateRules().skipUndue && manga.updateStrategy != "ONLY_FETCH_ONCE"
    }

    var body: some View {
        let cadence = library.cadence(item)
        VStack(alignment: .leading, spacing: 0) {
            Text("Update interval").font(.title2).padding(.top, 28).padding(.bottom, 12).accessibilityAddTraits(.isHeader)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    Text(cadence.text)
                    if let rhythm = cadence.rhythm {
                        let next = day(max(rhythm.next, Calendar.current.startOfDay(for: .now)))
                        if case .predicted = cadence { Text("Next release: \(next)") } else { Text("Next check: \(next)") }
                    }
                    if let note = cadence.note(saved: item.added != nil) { Text(note) }
                    if offered {
                        ChipRow("Check every", [nil] + Rhythm.choices, value: Binding {
                            item.rhythm.flatMap { $0.chosen ? $0.days : nil }
                        } set: { library.check(item, every: $0) }, inset: 0) { $0.map { $0 == 1 ? "1 day" : "\($0) days" } ?? "Automatic" }
                    }
                }.font(.subheadline).foregroundStyle(colors.muted).frame(maxWidth: .infinity, alignment: .leading)
            }.scrollBounceBehavior(.basedOnSize)
            HStack {
                Spacer(minLength: 0)
                Button("Close") { dismiss() }
            }.font(.subheadline.weight(.medium)).foregroundStyle(colors.accent).frame(minHeight: 60)
        }
        .padding(.horizontal, 24).buttonStyle(.plain).foregroundStyle(colors.ink).background(colors.bar.ignoresSafeArea())
        .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
    }
}
