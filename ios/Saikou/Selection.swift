import SwiftUI

/// The rows picked in a list, by the rules of the Android app's `longPressSelection`.
struct Selection<ID: Hashable>: Equatable {
    private(set) var ids: Set<ID> = []

    var active: Bool { !ids.isEmpty }
    func contains(_ id: ID) -> Bool { ids.contains(id) }

    mutating func toggle(_ id: ID) {
        if !ids.insert(id).inserted { ids.remove(id) }
    }

    /// Holding rows picks them, and all between them and the picked ones when they lie outside of
    /// those. Holding rows that are picked already drops them.
    mutating func hold(_ held: [ID], in order: [ID]) {
        if ids.isSuperset(of: held) { return ids.subtract(held) }
        let places = held.compactMap(order.firstIndex(of:))
        guard let start = places.min(), let end = places.max() else { return }
        if let first = order.firstIndex(where: ids.contains), let last = order.lastIndex(where: ids.contains) {
            if end < first { ids.formUnion(order[end..<first]) }
            else if start > last { ids.formUnion(order[last...start]) }
        }
        ids.formUnion(places.map { order[$0] })
    }
    mutating func hold(_ id: ID, in order: [ID]) { hold([id], in: order) }

    mutating func pick(_ all: [ID]) { ids.formUnion(all) }
    mutating func invert(in all: [ID]) { ids = Set(all).subtracting(ids) }
    mutating func clear() { ids = [] }
    /// Forgets the rows that have left the list.
    mutating func keep(_ all: some Sequence<ID>) { ids.formIntersection(all) }
}

extension Set {
    /// Its members in the order they have on screen.
    func sorted(by order: [Element]) -> [Element] {
        var left = self
        return order.filter { left.remove($0) != nil }
    }
}

extension View {
    /// Acts on a tap, and on being held. A button would take the tap away from the hold. `held` says
    /// what holding does, for VoiceOver.
    @ViewBuilder func press(_ label: String, held: String = "Select", tap: @escaping () -> Void, hold: (() -> Void)?) -> some View {
        let base = contentShape(Rectangle()).onTapGesture(perform: tap)
        if let hold {
            let act = { UIImpactFeedbackGenerator(style: .medium).impactOccurred(); hold() }
            base.onLongPressGesture(minimumDuration: 0.35, perform: act)
                .accessibilityElement(children: .ignore).accessibilityLabel(label).accessibilityAddTraits(.isButton)
                .accessibilityAction(.default, tap).accessibilityAction(named: Text(held), hold)
        } else {
            base.accessibilityElement(children: .ignore).accessibilityLabel(label).accessibilityAddTraits(.isButton)
                .accessibilityAction(.default, tap)
        }
    }
}

/// Takes the place of a screen's bar while rows are picked.
struct SelectionBar<Actions: View>: View {
    let count: Int
    let close: () -> Void
    @ViewBuilder let actions: Actions
    @Environment(\.palette) private var colors

    var body: some View {
        HStack(spacing: 0) {
            Button("Close selection", image: .arrowBack, action: close)
            Text("\(count) selected").font(.title2).lineLimit(1).minimumScaleFactor(0.7)
                .padding(.leading, 6).foregroundStyle(colors.ink).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            actions
        }
        .labelStyle(BarIconStyle()).buttonStyle(.plain).menuIndicator(.hidden)
        .foregroundStyle(colors.muted).padding(.horizontal, 4).frame(minHeight: 64)
        .background(colors.raised.ignoresSafeArea(edges: .top))
    }
}

/// The row of icons under a list while rows are picked.
struct SelectionActions<Actions: View>: View {
    @ViewBuilder let actions: Actions
    @Environment(\.palette) private var colors

    var body: some View {
        HStack(spacing: 0) {
            Group { actions }.frame(maxWidth: .infinity)
        }
        .labelStyle(BarIconStyle()).buttonStyle(.plain).foregroundStyle(colors.muted)
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(colors.raised.ignoresSafeArea(edges: .bottom))
    }
}

// MARK: Dates

enum DayText {
    static let formats = ["", "MM/dd/yy", "dd/MM/yy", "yyyy-MM-dd", "dd MMM yyyy", "MMM dd, yyyy"]
    nonisolated(unsafe) private static let formatters = NSCache<NSString, DateFormatter>()

    static func date(_ date: Date, format: String) -> String {
        if let saved = formatters.object(forKey: format as NSString) { return saved.string(from: date) }
        let formatter = DateFormatter()
        if format.isEmpty { formatter.dateStyle = .short; formatter.timeStyle = .none } else { formatter.dateFormat = format }
        formatters.setObject(formatter, forKey: format as NSString)
        return formatter.string(from: date)
    }

    /// Within a week a day is told by its distance from today, as on Android; further off by its date.
    static func relative(_ day: Date, format: String, now: Date = .now, calendar: Calendar = .current) -> String {
        let past = calendar.dateComponents([.day], from: calendar.startOfDay(for: day), to: calendar.startOfDay(for: now)).day ?? 0
        return switch past {
        case 0: "Today"
        case 1: "Yesterday"
        case 2..<7: "\(past) days ago"
        case -1: "Tomorrow"
        case -7 ..< -1: "In \(-past) days"
        default: date(day, format: format)
        }
    }
}

/// Dates the way Settings > Appearance asks for them.
struct DayStyle: DynamicProperty {
    static let relativeKey = "relativeDates", formatKey = "dateFormat"
    @AppStorage(relativeKey) private var relative = true
    @AppStorage(formatKey) private var format = ""

    func callAsFunction(_ date: Date) -> String {
        relative ? DayText.relative(date, format: format) : DayText.date(date, format: format)
    }
}

// MARK: Sheets

/// A sheet with tabs and no bar: it closes by dragging it down or by tapping outside of it.
struct OptionsSheet<Content: View>: View {
    let tabs: [String]
    @Binding var tab: Int
    @ViewBuilder let content: Content
    @Environment(\.palette) private var colors

    var body: some View {
        VStack(spacing: 0) {
            TabStrip(labels: tabs, index: $tab).padding(.top, 20)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) { content }.padding(.vertical, 8)
            }.scrollBounceBehavior(.basedOnSize)
        }
        .buttonStyle(.plain).foregroundStyle(colors.ink).background(colors.bar.ignoresSafeArea())
        .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
    }
}

/// One choice of a sheet, with the box, circle or arrow in front of it.
struct SheetRow: View {
    let title: String
    let symbol: ImageResource?
    var active = false
    var note: String?
    let action: () -> Void
    @Environment(\.palette) private var colors
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 24) {
                Image(symbol ?? .radioButtonUnchecked)
                    .foregroundStyle(active ? colors.accent : colors.muted).opacity(symbol == nil ? 0 : 1)
                Text(title).font(.subheadline.weight(.medium))
                Spacer(minLength: 0)
                if let note { Text(note).font(.caption).foregroundStyle(colors.muted) }
            }.padding(.horizontal, 24).frame(minHeight: 46).contentShape(Rectangle())
        }.opacity(enabled ? 1 : 0.4)
    }

    /// Cycles through any, only and without.
    static func rule(_ title: String, _ value: Binding<UpdateRule>, forced: Bool = false) -> some View {
        let shown = forced ? .include : value.wrappedValue
        let symbol: ImageResource = switch shown {
        case .any: .checkBoxOutlineBlank
        case .include: .checkBox
        case .exclude: .disabledByDefault
        }
        return SheetRow(title: title, symbol: symbol, active: shown != .any) {
            value.wrappedValue = value.wrappedValue == .any ? .include : value.wrappedValue == .include ? .exclude : .any
        }.disabled(forced).accessibilityValue(shown.rawValue)
    }

    static func check(_ title: String, _ value: Binding<Bool>) -> some View {
        SheetRow(title: title, symbol: value.wrappedValue ? .checkBox : .checkBoxOutlineBlank, active: value.wrappedValue) {
            value.wrappedValue.toggle()
        }.accessibilityAddTraits(value.wrappedValue ? .isSelected : [])
    }

    static func radio(_ title: String, _ selected: Bool, action: @escaping () -> Void) -> some View {
        SheetRow(title: title, symbol: selected ? .radioButtonChecked : .radioButtonUnchecked, active: selected, action: action)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// `descending` is nil for the keys the list isn't sorted by.
    static func sort(_ title: String, descending: Bool?, action: @escaping () -> Void) -> some View {
        SheetRow(title: title, symbol: descending.map { $0 ? .arrowDownward : .arrowUpward }, active: true, action: action)
            .accessibilityValue(descending.map { $0 ? "Descending" : "Ascending" } ?? "")
    }
}

/// A switch on a settings page: a check box in front of its name.
struct CheckStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View { Row(toggle: configuration) }

    private struct Row: View {
        let toggle: Configuration
        @Environment(\.palette) private var colors
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            Button { toggle.isOn.toggle() } label: {
                HStack(spacing: 24) {
                    Image(toggle.isOn ? .checkBox : .checkBoxOutlineBlank).foregroundStyle(toggle.isOn ? colors.accent : colors.muted)
                    VStack(alignment: .leading, spacing: 4) { toggle.label }.multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }.frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain).opacity(enabled ? 1 : 0.38)
            .accessibilityRepresentation { Toggle(isOn: toggle.$isOn) { toggle.label }.toggleStyle(.switch) }
        }
    }
}

/// A choice that looks like Android's filter chip.
struct Chip: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    @Environment(\.palette) private var colors

    init(_ title: String, selected: Bool, action: @escaping () -> Void) {
        self.title = title
        self.selected = selected
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title).font(.subheadline.weight(.medium)).padding(.horizontal, 16).frame(minHeight: 32)
                .foregroundStyle(selected ? colors.onSelection : colors.muted)
                .background(selected ? colors.selection : .clear, in: .rect(cornerRadius: 8))
                .overlay { RoundedRectangle(cornerRadius: 8).stroke(selected ? .clear : colors.outline, lineWidth: 1) }
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }
}
