import Photos
import SaikouRuntime
import SaikouShared
import SwiftUI

/// The parts of a color stored as alpha, red, green and blue, a byte each.
struct FilterColor {
    enum Part: Int, CaseIterable {
        case red = 16, green = 8, blue = 0, alpha = 24
        var title: String { "\(self)".capitalized }
    }

    private(set) var value: Int

    init(_ value: Int) { self.value = value }

    subscript(_ part: Part) -> Int {
        get { value >> part.rawValue & 0xFF }
        set { value = value & ~(0xFF << part.rawValue) | (newValue & 0xFF) << part.rawValue }
    }

    var color: Color {
        Color(red: Double(self[.red]) / 255, green: Double(self[.green]) / 255, blue: Double(self[.blue]) / 255, opacity: Double(self[.alpha]) / 255)
    }
}

// MARK: Reading mode and rotation

/// A grid of choices that takes effect with Apply.
private struct ChoiceSheet<Value: Hashable>: View {
    let title: String
    let values: [Value]
    let name: (Value) -> String
    let icon: (Value) -> String
    /// The title's own choice, nil while it goes by the default.
    let current: Value?
    let apply: (Value?) -> Void
    @State private var picked: Value?
    @State private var height: CGFloat = 320
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var colors

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(colors.muted)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 128), spacing: 8)], spacing: 4) {
                ForEach(values, id: \.self) { value in
                    let on = value == (picked ?? current)
                    Button { picked = value } label: {
                        HStack(spacing: 8) {
                            Image(icon(value))
                            Text(name(value)).font(.subheadline).multilineTextAlignment(.leading).lineLimit(2).minimumScaleFactor(0.8)
                            Spacer(minLength: 0)
                        }
                        .padding(8).frame(minHeight: 48).foregroundStyle(on ? colors.onAccent : colors.muted)
                        .background(on ? colors.accent : colors.raised, in: .rect(cornerRadius: 24)).contentShape(Rectangle())
                    }.accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            HStack {
                if current != nil {
                    Button { choose(nil) } label: {
                        Text("Revert to default").foregroundStyle(colors.accent).padding(.horizontal, 20).frame(minHeight: 40)
                            .overlay { Capsule().stroke(colors.outline, lineWidth: 1) }
                    }
                }
                Spacer()
                Button { choose(picked ?? current) } label: {
                    Label("Apply", image: .done).foregroundStyle(colors.onSelection).padding(.horizontal, 20).frame(minHeight: 40)
                        .background(colors.selection, in: Capsule())
                }
            }.font(.subheadline.weight(.medium)).padding(.top, 6)
        }
        .buttonStyle(.plain).padding(.horizontal, 24).padding(.top, 28).padding(.bottom, 8)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .frame(maxHeight: .infinity, alignment: .top)
        .foregroundStyle(colors.ink).background(colors.bar.ignoresSafeArea())
        .presentationDetents([.height(height)]).presentationDragIndicator(.visible)
    }

    private func choose(_ value: Value?) {
        apply(value)
        dismiss()
    }
}

struct ModeSheet: View {
    let item: Listing
    @Environment(Library.self) private var library

    var body: some View {
        let choice = item.modeBinding(library)
        ChoiceSheet(title: "Reading mode", values: ReadingMode.allCases, name: \.title, icon: \.icon, current: choice.wrappedValue) {
            choice.wrappedValue = $0
        }
    }
}

struct RotationSheet: View {
    let item: Listing
    let tell: (String) -> Void
    @Environment(Library.self) private var library

    var body: some View {
        let choice = item.rotationBinding(library)
        ChoiceSheet(title: "Rotation", values: Rotation.offered, name: \.title, icon: \.icon, current: choice.wrappedValue) {
            choice.wrappedValue = $0
            tell($0?.title ?? "Default")
        }
    }
}

// MARK: The page that is held

struct PageActions: View {
    let item: Listing
    let page: ReaderPage
    let model: ReaderModel
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var colors
    @State private var file: URL?
    @State private var asking = false

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            action("Set as cover", .photo) { asking = true }
            if let file { ShareLink(item: file) { label("Share", .share) } }
            else { label("Share", .share).opacity(0.4) }
            action("Save", .save, save)
            Button { model.send(ReaderEventEditNote(page: page)) } label: { label("Note", .editNote) }
        }
        .buttonStyle(.plain).padding(.horizontal, 16).padding(.top, 28).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .foregroundStyle(colors.ink).background(colors.bar.ignoresSafeArea())
        .presentationDetents([.height(120)]).presentationDragIndicator(.visible)
        .task { file = try? await model.file(page) }
        .alert("Use this image as cover art?", isPresented: $asking) {
            Button("Cancel", role: .cancel) {}
            Button("OK", action: cover)
        }
    }

    private func action(_ title: String, _ symbol: ImageResource, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { label(title, symbol) }.disabled(file == nil).opacity(file == nil ? 0.4 : 1)
    }

    private func label(_ title: String, _ symbol: ImageResource) -> some View {
        VStack(spacing: 6) {
            Image(symbol)
            Text(title).font(.caption.weight(.medium)).multilineTextAlignment(.center)
        }.frame(maxWidth: .infinity, minHeight: 60, alignment: .top).contentShape(Rectangle())
    }

    private func save() {
        guard let file else { return }
        Task { model.notice = await savePicture(file) ? "Picture saved" : "The picture could not be saved" }
        dismiss()
    }

    private func cover() {
        guard let file else { return }
        if library.listings[item.id]?.added == nil {
            model.notice = "Please add the entry to your library before doing this"
        } else {
            Task { model.notice = await library.chooseCover(try? Data(contentsOf: file), for: item.book) ? "Cover updated" : "Couldn’t update the cover" }
        }
        dismiss()
    }
}

/// Puts the picture in the photo library, if the owner lets the app.
func savePicture(_ file: URL) async -> Bool {
    do {
        try await PHPhotoLibrary.shared().performChanges { PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: file) }
        return true
    } catch { return false }
}

// MARK: Settings

/// A setting with a chip for each choice, or for each of several switches.
struct ChipRow<Value: Hashable>: View {
    let title: String
    let values: [Value]
    let inset: CGFloat
    let name: (Value) -> String
    let selected: (Value) -> Bool
    let pick: (Value) -> Void
    @Environment(\.palette) private var colors
    @Environment(\.isEnabled) private var enabled

    init(_ title: String, _ values: [Value], value: Binding<Value>, inset: CGFloat = 24, name: @escaping (Value) -> String) {
        (self.title, self.values, self.inset, self.name) = (title, values, inset, name)
        selected = { $0 == value.wrappedValue }
        pick = { value.wrappedValue = $0 }
    }

    init(_ title: String, _ switches: [(name: String, on: Binding<Bool>)], inset: CGFloat = 24) where Value == Int {
        (self.title, self.inset) = (title, inset)
        values = Array(switches.indices)
        name = { switches[$0].name }
        selected = { switches[$0].on.wrappedValue }
        pick = { switches[$0].on.wrappedValue.toggle() }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(colors.muted)
            TagFlow {
                ForEach(values, id: \.self) { choice in Chip(name(choice), selected: selected(choice)) { pick(choice) } }
            }
        }.opacity(enabled ? 1 : 0.38).padding(.horizontal, inset).padding(.vertical, 8)
            .accessibilityElement(children: .contain).accessibilityLabel(title)
    }
}

/// A setting with a slider and its value at the end of the line.
struct SliderRow: View {
    let title: String
    let range: ClosedRange<Int>
    let step: Int
    let text: (Int) -> String
    @Binding var value: Int
    @Environment(\.palette) private var colors

    init(_ title: String, _ range: ClosedRange<Int>, step: Int = 1, value: Binding<Int>, text: @escaping (Int) -> String = { "\($0)" }) {
        (self.title, self.range, self.step, self.text) = (title, range, step, text)
        _value = value
    }

    var body: some View {
        VStack(spacing: 2) {
            HStack {
                Text(title).font(.subheadline)
                Spacer()
                Text(text(value)).font(.subheadline.monospacedDigit()).padding(.horizontal, 8).padding(.vertical, 1)
                    .background(colors.raised, in: Capsule())
            }.accessibilityHidden(true)
            Slider(value: Binding(get: { Double(value) }, set: { value = Int(($0 / Double(step)).rounded()) * step }),
                   in: Double(range.lowerBound)...Double(range.upperBound))
                .tint(colors.accent).accessibilityLabel(title).accessibilityValue(text(value))
        }
    }
}

/// The settings that can be changed with the page in view.
struct ReaderSheet: View {
    let item: Listing
    let model: ReaderModel
    @Binding var tab: Int
    var stored = StoredReaderSettings()
    @Environment(Library.self) private var library
    @Environment(\.palette) private var colors

    var body: some View {
        OptionsSheet(tabs: ["Reading mode", "General", "Custom filter"], tab: $tab) {
            switch tab {
            case 0: modes
            case 1: general
            default: filter
            }
        }
        .presentationBackgroundInteraction(tab == 2 ? .enabled(upThrough: .medium) : .disabled)
        // The page alone shows what a filter does to it.
        .onChange(of: tab, initial: true) { _, value in
            model.send(value == 2 ? ReaderEventHideMenu.shared : ReaderEventShowMenu.shared)
        }
        .onDisappear { model.send(ReaderEventShowMenu.shared) }
    }

    @ViewBuilder private var modes: some View {
        heading("For this series")
        ChipRow("Reading mode", [nil] + ReadingMode.allCases, value: item.modeBinding(library)) { $0?.title ?? "Default" }
        ChipRow("Rotation", [nil] + Rotation.offered, value: item.rotationBinding(library)) { $0?.title ?? "Default" }
        if (library.listings[item.id] ?? item).readingMode?.isStrip ?? stored.mode.isStrip {
            heading("Long strip")
            taps(stored.$stripZones, stored.$stripInvert)
            SliderRow("Side padding", 0...25, value: stored.$padding) { "\($0)%" }.padding(.horizontal, 24).padding(.vertical, 8)
            SheetRow.check("Crop borders", stored.$stripCrop)
            wide(stored.$stripSplits, stored.$stripSwapsHalves, stored.$stripTurns, stored.$stripTurnsLeft)
            SheetRow.check("Double tap to zoom", stored.$doubleTap)
            SheetRow.check("Disable zoom out", stored.$noZoomOut)
        } else {
            heading("Paged")
            taps(stored.$zones, stored.$invert)
            ChipRow("Scale type", PageScale.allCases, value: stored.$scale, name: \.title)
            ChipRow("Zoom start position", ZoomStart.allCases, value: stored.$start, name: \.title)
            SheetRow.check("Crop borders", stored.$crop)
            SheetRow.check("Automatically zoom into wide images", stored.$zoomsWide)
            SheetRow.check("Pan wide images", stored.$pansWide)
            wide(stored.$splits, stored.$swapsHalves, stored.$turns, stored.$turnsLeft)
            if stored.two { ChipRow("Two pages side by side", TwoPages.allCases, value: stored.$twoPages, name: \.rawValue) }
        }
    }

    @ViewBuilder private func wide(_ split: Binding<Bool>, _ swap: Binding<Bool>, _ turn: Binding<Bool>, _ flip: Binding<Bool>) -> some View {
        SheetRow.check("Split wide pages", split)
        if split.wrappedValue { SheetRow.check("Invert split page placement", swap) }
        SheetRow.check("Rotate wide pages to fit", turn)
        if turn.wrappedValue { SheetRow.check("Flip orientation of rotated wide pages", flip) }
    }

    private func heading(_ text: String) -> some View {
        SectionCaption(text).padding(.horizontal, 24).padding(.top, 10).padding(.bottom, 2)
    }

    @ViewBuilder private func taps(_ zones: Binding<Int>, _ invert: Binding<TapInversion>) -> some View {
        ChipRow("Tap zones", Array(TapZones.names.indices), value: zones) { TapZones.names[$0] }
        if zones.wrappedValue != TapZones.names.count - 1 {
            ChipRow("Invert tap zones", TapInversion.allCases, value: invert, name: \.title)
        }
    }

    @ViewBuilder private var general: some View {
        ChipRow("Background color", ReaderBackground.allCases, value: stored.$background, name: \.title)
        SheetRow.check("Show page number", stored.$number)
        ChipRow("Use vertical chapter navigator in", stored.sideSwitches)
        if stored.side != ReadingModes() {
            SheetRow.check("Place vertical navigator on the left side", stored.$sideLeft)
            SliderRow("Vertical navigator height", 65...100, step: 5, value: stored.$sideHeight).padding(.horizontal, 24).padding(.vertical, 8)
        }
        SheetRow.check("Fullscreen", stored.$fullscreen)
        if stored.fullscreen { SheetRow.check("Show content in cutout area", stored.$cutout) }
        SheetRow.check("Keep screen on", stored.$awake)
        SheetRow.check("Show actions on long tap", stored.$holds)
        SheetRow.check("Always show chapter transition", stored.$advance.negated)
        SheetRow.check("Animate page transitions", stored.$animates)
    }

    @ViewBuilder private var filter: some View {
        SheetRow.check("Custom brightness", stored.$dims)
        if stored.dims { SliderRow("Custom brightness", -75...100, value: stored.$brightness).padding(.horizontal, 24).padding(.vertical, 8) }
        SheetRow.check("Custom color filter", stored.$filters)
        if stored.filters {
            ForEach(FilterColor.Part.allCases, id: \.self) { part in
                SliderRow(part.title, 0...255, value: Binding(get: { FilterColor(stored.filter)[part] }, set: {
                    var color = FilterColor(stored.filter)
                    color[part] = $0
                    stored.filter = color.value
                })).padding(.horizontal, 24).padding(.vertical, 8)
            }
            ChipRow("Color filter blend mode", FilterMode.allCases, value: stored.$filterMode, name: \.title)
        }
        SheetRow.check("Grayscale", stored.$gray)
        SheetRow.check("Inverted", stored.$inverted)
    }
}

extension StoredReaderSettings {
    /// The navigator's place, a switch for each reading mode.
    fileprivate var sideSwitches: [(name: String, on: Binding<Bool>)] {
        ReadingMode.allCases.map { mode in (mode.title, Binding(get: { side[mode] }, set: { side[mode] = $0 })) }
    }
}

extension Binding<Bool> {
    var negated: Binding<Bool> { Binding(get: { !wrappedValue }, set: { wrappedValue = !$0 }) }
}

/// Settings > Reader: the same settings without a chapter open, and the ones for every title.
struct ReaderPreferences: View {
    var stored = StoredReaderSettings()
    @AppStorage(ChapterSkips.readKey) private var skipsRead = false
    @AppStorage(ChapterSkips.filteredKey) private var skipsFiltered = true
    @AppStorage(ChapterSkips.copiesKey) private var skipsCopies = false

    init() {}

    var body: some View {
        SettingsPage("Reader") {
            choice("Default reading mode", ReadingMode.allCases, stored.$mode, \.title)
            choice("Double tap animation speed", [0, 500, 250], stored.$zoomTime) { $0 == 0 ? "No animation" : $0 == 500 ? "Normal" : "Fast" }
            toggle("Show reading mode", "Briefly show current mode when reader is opened", stored.$showsMode)
            toggle("Show tap zones overlay", "Briefly show when reader is opened", stored.$showsZones)
            Toggle("Animate page transitions", isOn: stored.$animates)
            group("Display") {
                choice("Default rotation", Rotation.offered, stored.$rotation, \.title)
                choice("Background color", ReaderBackground.allCases, stored.$background, \.title)
                toggle("Fullscreen", "Hide system bars while reading", stored.$fullscreen)
                Toggle("Show content in cutout area", isOn: stored.$cutout).disabled(!stored.fullscreen)
                toggle("Keep screen on", "Prevent screen sleep while reading", stored.$awake)
                toggle("Show page number", "Display the current page in the reader", stored.$number)
            }
            group("Reading") {
                Toggle("Skip chapters marked read", isOn: $skipsRead)
                Toggle("Skip filtered chapters", isOn: $skipsFiltered)
                Toggle("Skip duplicate chapters", isOn: $skipsCopies)
                Toggle("Always show chapter transition", isOn: stored.$advance.negated)
            }
            group("Paged") {
                taps(stored.$zones, stored.$invert)
                choice("Scale type", PageScale.allCases, stored.$scale, \.title)
                choice("Zoom start position", ZoomStart.allCases, stored.$start, \.title)
                Toggle("Crop borders", isOn: stored.$crop)
                Toggle("Automatically zoom into wide images", isOn: stored.$zoomsWide)
                Toggle("Pan wide images", isOn: stored.$pansWide)
                wide(stored.$splits, stored.$swapsHalves, stored.$turns, stored.$turnsLeft)
                if stored.two { choice("Two pages side by side", TwoPages.allCases, stored.$twoPages, \.rawValue) }
            }
            group("Long strip") {
                taps(stored.$stripZones, stored.$stripInvert)
                SliderRow("Side padding", 0...25, value: stored.$padding) { "\($0)%" }
                choice("Sensitivity for hiding menu on scroll", HideSpeed.allCases, stored.$hideSpeed, \.title)
                Toggle("Crop borders", isOn: stored.$stripCrop)
                wide(stored.$stripSplits, stored.$stripSwapsHalves, stored.$stripTurns, stored.$stripTurnsLeft)
                Toggle("Double tap to zoom", isOn: stored.$doubleTap)
                Toggle("Disable zoom out", isOn: stored.$noZoomOut)
            }
            group("Navigation") {
                ChipRow("Use vertical chapter navigator in", stored.sideSwitches, inset: 0)
                Toggle("Place vertical navigator on the left side", isOn: stored.$sideLeft).disabled(stored.side == ReadingModes())
                if stored.side != ReadingModes() { SliderRow("Vertical navigator height", 65...100, step: 5, value: stored.$sideHeight) }
            }
            group("Actions") { Toggle("Show actions on long tap", isOn: stored.$holds) }
        }
    }

    @ViewBuilder private func wide(_ split: Binding<Bool>, _ swap: Binding<Bool>, _ turn: Binding<Bool>, _ flip: Binding<Bool>) -> some View {
        Toggle("Split wide pages", isOn: split)
        toggle("Invert split page placement", "If the placement of the split wide pages does not match the reading direction", swap)
            .disabled(!split.wrappedValue)
        Toggle("Rotate wide pages to fit", isOn: turn)
        Toggle("Flip orientation of rotated wide pages", isOn: flip).disabled(!turn.wrappedValue)
    }

    @ViewBuilder private func group(_ title: String, @ViewBuilder _ rows: () -> some View) -> some View {
        SectionCaption(title).padding(.top, 8)
        rows()
    }

    private func choice<Value: Hashable>(_ title: String, _ values: [Value], _ value: Binding<Value>, _ name: @escaping (Value) -> String) -> some View {
        ChipRow(title, values, value: value, inset: 0, name: name)
    }

    private func toggle(_ title: String, _ detail: String, _ value: Binding<Bool>) -> some View {
        Toggle(isOn: value) {
            Text(title)
            Text(detail).font(.footnote).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func taps(_ zones: Binding<Int>, _ invert: Binding<TapInversion>) -> some View {
        choice("Tap zones", Array(TapZones.names.indices), zones) { TapZones.names[$0] }
        choice("Invert tap zones", TapInversion.allCases, invert, \.title).disabled(zones.wrappedValue == TapZones.names.count - 1)
    }
}
