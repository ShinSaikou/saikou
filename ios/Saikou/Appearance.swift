import SwiftUI

enum ThemeMode: String, CaseIterable {
    case system = "System", light = "Light", dark = "Dark"

    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

struct Theme: Identifiable {
    let name: String
    let light: [UInt32]
    let dark: [UInt32]
    var id: String { name }

    // Roles from presentation-core's Android color schemes, in the order listed by Palette.
    static let all: [Theme] = [
        Theme(name: "Saikou",
              light: [0xC43B20, 0xFFFFFF, 0xFFDBD1, 0x3E0A00, 0xC43B20, 0xFFFFFF, 0xFFDBD1, 0x3E0A00, 0x006E1B, 0xFFFFFF, 0xFCFAF8, 0x1C1B1A, 0x514946, 0xF1EEEB, 0xECE8E5, 0xD5CDC9],
              dark:  [0xFFB4A1, 0x601400, 0x872A12, 0xFFDBD1, 0xFFB4A1, 0x601400, 0x872A12, 0xFFDBD1, 0x7ADC77, 0x003909, 0x141312, 0xE6E2DF, 0xD3C8C3, 0x1F1D1C, 0x2A2726, 0x4F4744]),
        Theme(name: "Catppuccin",
              light: [0x8839EF, 0xDCE0E8, 0x8839EF, 0xDCE0E8, 0x7287FD, 0xDCE0E8, 0xCDD0DA, 0x8839EF, 0x40A02B, 0xDCE0E8, 0xE6E9EF, 0x4C4F69, 0x4C4F69, 0xEFF1F5, 0xEFF1F5, 0xACB0BE],
              dark:  [0xCBA6F7, 0x11111B, 0xCBA6F7, 0x11111B, 0xB4BEFE, 0x11111B, 0x313244, 0xCBA6F7, 0xA6E3A1, 0x11111B, 0x181825, 0xCDD6F4, 0xCDD6F4, 0x1E1E2E, 0x1E1E2E, 0x585B70]),
        Theme(name: "Green Apple",
              light: [0x005927, 0xFFFFFF, 0x188140, 0xFFFFFF, 0x005927, 0xFFFFFF, 0x97f7a9, 0x000000, 0x9D0012, 0xFFFFFF, 0xF6FBF2, 0x181D18, 0x3F493F, 0xEAEFE6, 0xE4EAE1, 0xBECABC],
              dark:  [0x7ADB8F, 0x003917, 0x017737, 0xFFFFFF, 0x7ADB8F, 0x003917, 0x017737, 0xFFFFFF, 0xFFB3AC, 0x680008, 0x0F1510, 0xDFE4DB, 0xBECABC, 0x1C211C, 0x262B26, 0x3F493F]),
        Theme(name: "Lavender",
              light: [0x6D41C8, 0xFFFFFF, 0x7B46AF, 0x130038, 0x7B46AF, 0xEDE2FF, 0xC9B0E6, 0x7B46AF, 0xEDE2FF, 0x7B46AF, 0xEDE2FF, 0x1D1A22, 0x4A4453, 0xE4D5F8, 0xEADCFD, 0xCBC3D6],
              dark:  [0xA177FF, 0x3D0090, 0xA177FF, 0xFFFFFF, 0xA177FF, 0xFFFFFF, 0x423271, 0xA177FF, 0xCDBDFF, 0x360096, 0x111129, 0xE7E0EC, 0xCBC3D6, 0x1D193B, 0x241f41, 0x4A4453]),
        Theme(name: "Midnight Dusk",
              light: [0xBB0054, 0xFFFFFF, 0xFFD9E1, 0x3F0017, 0xBB0054, 0xFFFFFF, 0xEFBAD4, 0xD1377C, 0x006638, 0xFFFFFF, 0xFFFBFF, 0x1C1B1F, 0x524346, 0xF9E6F1, 0xFCF3F8, 0xCAC4D0],
              dark:  [0xF02475, 0xFFFFFF, 0xBD1C5C, 0xFFFFFF, 0xF02475, 0x16151D, 0x66183C, 0xF02475, 0x55971C, 0x16151D, 0x16151D, 0xE5E1E5, 0xD6C1C4, 0x281624, 0x2D1C2A, 0x49454F]),
        Theme(name: "Monochrome",
              light: [0x000000, 0xFFFFFF, 0x000000, 0xFFFFFF, 0x000000, 0xFFFFFF, 0x888888, 0xFFFFFF, 0x888888, 0xFFFFFF, 0xFFFFFF, 0x000000, 0x000000, 0xFFFFFF, 0xFFFFFF, 0x000000],
              dark:  [0xFFFFFF, 0x000000, 0xFFFFFF, 0x000000, 0xFFFFFF, 0x000000, 0x777777, 0x000000, 0x777777, 0xFFFFFF, 0x000000, 0xFFFFFF, 0xFFFFFF, 0x000000, 0x000000, 0xFFFFFF]),
        Theme(name: "Nord",
              light: [0x5E81AC, 0x000000, 0x5E81AC, 0x000000, 0x81A1C1, 0x2E3440, 0x91B4D7, 0x2E3440, 0x88C0D0, 0x2E3440, 0xE5E9F0, 0x2E3440, 0x2E3440, 0xDAE0EA, 0xE9EDF3, 0xD8DEE9],
              dark:  [0x88C0D0, 0x2E3440, 0x88C0D0, 0x2E3440, 0x81A1C1, 0x2E3440, 0x506275, 0x88C0D0, 0x5E81AC, 0x000000, 0x2E3440, 0xECEFF4, 0xECEFF4, 0x414C5C, 0x4E5766, 0x90939a]),
        Theme(name: "Strawberry",
              light: [0xA10833, 0xFFFFFF, 0xD53855, 0xFFFFFF, 0xA10833, 0xFFFFFF, 0xD53855, 0xF6EAED, 0x5F441D, 0xFFFFFF, 0xFAFAFA, 0x261819, 0x594042, 0xF6EAED, 0xFFF0F0, 0xE1BEC0],
              dark:  [0xFFB2B8, 0x67001D, 0xD53855, 0xFFFFFF, 0xED4A65, 0x201A1A, 0x91002A, 0xFFFFFF, 0xE8C08E, 0x201A1A, 0x201A1A, 0xF7DCDD, 0xE1BEC0, 0x322727, 0x3C2F2F, 0x594042]),
        Theme(name: "Tako",
              light: [0x66577E, 0xF3B375, 0x66577E, 0xF3B375, 0x66577E, 0xF3B375, 0xC8BED0, 0x66577E, 0xF3B375, 0x574360, 0xF7F5FF, 0x1B1B22, 0x49454E, 0xE8E0EB, 0xEEE6F1, 0xCAC4D0],
              dark:  [0xF3B375, 0x38294E, 0xF3B375, 0x38294E, 0xF3B375, 0x38294E, 0x5C4D4B, 0xF3B375, 0x66577E, 0xF3B375, 0x21212E, 0xE3E0F2, 0xCBC4CE, 0x2A2A3C, 0x303044, 0x49454F]),
        Theme(name: "Teal & Turquoise",
              light: [0x008080, 0xFFFFFF, 0x008080, 0xFFFFFF, 0x008080, 0xFFFFFF, 0xCFE5E4, 0x008080, 0xFF7F7F, 0x000000, 0xFAFAFA, 0x050505, 0x050505, 0xEBF3F1, 0xF0F8F6, 0xCAC4D0],
              dark:  [0x40E0D0, 0x000000, 0x40E0D0, 0x000000, 0x40E0D0, 0x000000, 0x18544E, 0x40E0D0, 0xBF1F2F, 0xFFFFFF, 0x202125, 0xDFDEDA, 0xDFDEDA, 0x233133, 0x28383A, 0x49454F]),
        Theme(name: "Tidal Wave",
              light: [0x006780, 0xffffff, 0xB4D4DF, 0x001f28, 0x006780, 0xffffff, 0x9AE1FF, 0x001f28, 0x92f7bc, 0x001c3b, 0xfdfbff, 0x001c3b, 0x40484c, 0xe8eff5, 0xedf4fA, 0xCAC4D0],
              dark:  [0x5ed4fc, 0x003544, 0x004d61, 0xb8eaff, 0x5ed4fc, 0x003544, 0x004d61, 0xb8eaff, 0x92f7bc, 0x001c3b, 0x001c3b, 0xd5e3ff, 0xbfc8cc, 0x082b4b, 0x093257, 0x49454F]),
        Theme(name: "Tokyo Night",
              light: [0x2E7DE9, 0xFFFFFF, 0x92A6D5, 0x15386A, 0x007197, 0xFFFFFF, 0xA9C6D3, 0x006A83, 0x9854F1, 0xFFFFFF, 0xE1E2E7, 0x3760BF, 0x6172B0, 0xC1C9DF, 0xC4C8DA, 0xA8AECB],
              dark:  [0x82AAFF, 0x1B1D2B, 0x444A73, 0x9AB8FF, 0x86E1FC, 0x1B1D2B, 0x444A73, 0xB2EBFF, 0xC099FF, 0x1B1D2B, 0x222436, 0xC8D3F5, 0x828BB8, 0x2D304B, 0x363B5D, 0x444A73]),
        Theme(name: "Yin & Yang",
              light: [0x000000, 0xFFFFFF, 0x000000, 0xFFFFFF, 0x000000, 0xFFFFFF, 0xDDDDDD, 0x0C0C0C, 0xFFFFFF, 0x000000, 0xFDFDFD, 0x222222, 0x515151, 0xE8E8E8, 0xECECEC, 0xCAC4D0],
              dark:  [0xFFFFFF, 0x5A5A5A, 0xFFFFFF, 0x000000, 0xFFFFFF, 0x5A5A5A, 0x717171, 0xE4E4E4, 0x000000, 0xFFFFFF, 0x1E1E1E, 0xE6E6E6, 0xD1D1D1, 0x313131, 0x383838, 0x49454F]),
        Theme(name: "Yotsuba",
              light: [0xAE3200, 0xFFFFFF, 0xFFDBCF, 0x3B0A00, 0xAE3200, 0xFFFFFF, 0xEBCDC2, 0x3B0A00, 0x6B5E2F, 0xFFFFFF, 0xFCFCFC, 0x211A18, 0x53433F, 0xF6EBE7, 0xFAF4F2, 0xCAC4D0],
              dark:  [0xFFB59D, 0x5F1600, 0x862200, 0xFFDBCF, 0xFFB59D, 0x5F1600, 0x862200, 0xFFDBCF, 0xD7C68D, 0x3A2F05, 0x211A18, 0xEDE0DD, 0xD8C2BC, 0x332723, 0x413531, 0x49454F]),
    ]

    static func named(_ name: String) -> Theme { all.first { $0.name == name } ?? all[0] }
}

struct Palette {
    let accent, onAccent, container, onContainer: Color
    let unread, onUnread, selection, onSelection: Color
    let download, onDownload: Color
    let surface, ink, muted, bar, raised, outline: Color

    init(_ theme: Theme, scheme: ColorScheme, black: Bool = false) {
        let c = (scheme == .dark ? theme.dark : theme.light).map { rgb in
            Color(red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
        }
        let pure = scheme == .dark && black
        (accent, onAccent, container, onContainer) = (c[0], c[1], c[2], c[3])
        (unread, onUnread, selection, onSelection) = (c[4], c[5], c[6], c[7])
        (download, onDownload) = (c[8], c[9])
        (surface, ink, muted) = (pure ? .black : c[10], c[11], c[12])
        (bar, raised, outline) = (pure ? .black : c[13], c[14], c[15])
    }
}

extension EnvironmentValues {
    @Entry var palette = Palette(Theme.all[0], scheme: .light)
}

struct AppAppearance: ViewModifier {
    @AppStorage("appTheme") private var theme = "Saikou"
    @AppStorage("themeMode") private var mode = ThemeMode.system
    @AppStorage("blackTheme") private var black = false
    @Environment(\.colorScheme) private var system

    func body(content: Content) -> some View {
        let colors = Palette(Theme.named(theme), scheme: mode.scheme ?? system, black: black)
        content
            .environment(\.palette, colors)
            .tint(colors.accent)
            .preferredColorScheme(mode.scheme)
    }
}

struct AppearanceScreen: View {
    @AppStorage("showBadges") private var badges = true
    @AppStorage("appTheme") private var theme = "Saikou"
    @AppStorage("themeMode") private var mode = ThemeMode.system
    @AppStorage("blackTheme") private var black = false
    @AppStorage(DayStyle.relativeKey) private var relative = true
    @AppStorage(DayStyle.formatKey) private var format = ""
    @Environment(\.colorScheme) private var system
    @Environment(\.palette) private var colors

    var body: some View {
        SettingsPage("Appearance") {
            SectionCaption("Theme")
            ChipRow("Theme mode", ThemeMode.allCases, value: $mode, inset: 0, name: \.rawValue)
            Toggle("Pure black in dark mode", isOn: $black)
            Toggle("Navigation badges", isOn: $badges)
            SectionCaption("Display").padding(.top, 8)
            ChipRow("Date format", DayText.formats, value: $format, inset: 0) {
                ($0.isEmpty ? "Default" : $0) + " (\(DayText.date(.now, format: $0)))"
            }
            Toggle(isOn: $relative) {
                Text("Relative timestamps")
                Text("\"Today\" instead of \"\(DayText.date(.now, format: format))\"").font(.footnote).foregroundStyle(colors.muted)
            }
            SectionCaption("App theme").padding(.top, 8)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 106), spacing: 14)], spacing: 20) {
                ForEach(Theme.all) { choice in
                    let p = Palette(choice, scheme: mode.scheme ?? system, black: black)
                    Button {
                        withAnimation(.easeOut(duration: 0.18)) { theme = choice.name }
                    } label: {
                        VStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Circle().fill(p.accent).frame(width: 24, height: 24)
                                    Spacer()
                                    if theme == choice.name {
                                        Image(.checkCircle).foregroundStyle(p.accent)
                                    }
                                }
                                Capsule().fill(p.ink).frame(width: 62, height: 5)
                                Capsule().fill(p.muted.opacity(0.6)).frame(width: 44, height: 4)
                                HStack {
                                    Capsule().fill(p.selection).frame(width: 32, height: 16)
                                    Spacer()
                                    Circle().fill(p.download).frame(width: 12, height: 12)
                                }.padding(9).background(p.bar, in: .rect(cornerRadius: 10))
                            }
                            .padding(10).background(p.surface, in: .rect(cornerRadius: 16))
                            .overlay { RoundedRectangle(cornerRadius: 16).stroke(theme == choice.name ? colors.accent : colors.outline, lineWidth: theme == choice.name ? 3 : 1) }
                            Text(choice.name).font(.subheadline).lineLimit(1).minimumScaleFactor(0.75)
                        }
                    }.buttonStyle(.plain)
                    .accessibilityLabel(choice.name)
                    .accessibilityAddTraits(theme == choice.name ? .isSelected : [])
                }
            }
        }
    }
}

struct ScreenBar<Actions: View>: View {
    let title: String
    var back: Bool
    var query: Binding<String>?
    var searching: Binding<Bool>?
    var prompt: String?
    /// Takes the place of going back.
    var leave: (() -> Void)?
    let actions: Actions
    @Environment(\.palette) private var colors
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool

    init(_ title: String, back: Bool = false, query: Binding<String>? = nil, searching: Binding<Bool>? = nil,
         prompt: String? = nil, leave: (() -> Void)? = nil, @ViewBuilder actions: () -> Actions) {
        self.title = title
        self.back = back
        self.leave = leave
        self.query = query
        self.searching = searching
        self.prompt = prompt
        self.actions = actions()
    }

    var body: some View {
        HStack(spacing: 0) {
            if let query, let searching, searching.wrappedValue {
                Button("Close search", image: .arrowBack) {
                    query.wrappedValue = ""
                    searching.wrappedValue = false
                }
                TextField(prompt ?? "Search \(title.lowercased())", text: query)
                    .focused($focused).onAppear { focused = true }
                    .textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.search)
                    .font(.body).padding(.leading, 6)
                if !query.wrappedValue.isEmpty {
                    Button("Clear", image: .close) { query.wrappedValue = "" }
                }
            } else {
                if back { Button("Back", image: .arrowBack) { if let leave { leave() } else { dismiss() } } }
                Text(title).font(.title2).lineLimit(1).truncationMode(.tail)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.leading, back ? 6 : 12).foregroundStyle(colors.ink)
                Spacer(minLength: 4)
                if let searching, query != nil { Button("Search", image: .search) { searching.wrappedValue = true } }
                actions
            }
        }
        .labelStyle(BarIconStyle())
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .foregroundStyle(colors.muted)
        .padding(.horizontal, 4)
        .frame(minHeight: 64)
        .background(colors.surface)
    }
}

struct BarIconStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.icon.frame(width: 46, height: 46).contentShape(Rectangle())
            .accessibilityRepresentation { configuration.title }
    }
}

/// The three dots at the end of a bar.
struct BarMenu<Items: View>: View {
    let title: String
    let items: Items

    init(_ title: String, @ViewBuilder items: () -> Items) {
        self.title = title
        self.items = items()
    }

    var body: some View {
        Menu {
            // With the bar's icon style, VoiceOver would read the names of the icons.
            Group { items }.labelStyle(.titleAndIcon)
        } label: { Label(title, image: .moreVert) }
    }
}

/// A line that explains the settings around it.
struct InlineNotice: View {
    let text: LocalizedStringKey
    @Environment(\.palette) private var colors
    init(_ text: LocalizedStringKey) { self.text = text }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Image(.info)
            Text(text)
        }.font(.subheadline).foregroundStyle(colors.muted)
    }
}

struct SectionCaption: View {
    let title: String
    let accent: Bool
    @Environment(\.palette) private var colors
    init(_ title: String, accent: Bool = false) { (self.title, self.accent) = (title, accent) }
    var body: some View {
        Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(accent ? colors.accent : colors.muted)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct ScreenSurface: ViewModifier {
    @Environment(\.palette) private var colors
    func body(content: Content) -> some View {
        content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .foregroundStyle(colors.ink).background(colors.surface.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
    }
}

extension Image {
    /// A Material icon at another size than its own 24 points.
    func icon(_ size: CGFloat) -> some View { resizable().scaledToFit().frame(width: size, height: size) }
}

extension View {
    func screenSurface() -> some View { modifier(ScreenSurface()) }
}

struct NoResults: View {
    let title: String
    @State private var face = ["(˘･_･˘)", "ಥ_ಥ", "Σ(ಠ_ಠ)", "(╥﹏╥)", "(¬_¬)", "(・・?)", "┐(´д｀)┌"].randomElement() ?? "(・・?)"
    @Environment(\.palette) private var colors
    var body: some View {
        VStack(spacing: 18) {
            Text(face).font(.system(size: 45)).minimumScaleFactor(0.7).lineLimit(1).accessibilityHidden(true)
            Text(title).font(.subheadline).multilineTextAlignment(.center)
        }.foregroundStyle(colors.muted).padding(.horizontal, 32)
    }
}

struct EmptyAction: View {
    let title: String
    let symbol: ImageResource
    let action: () -> Void
    @Environment(\.palette) private var colors

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(symbol)
                Text(title).font(.subheadline.weight(.medium))
            }.foregroundStyle(colors.accent).frame(minWidth: 90, minHeight: 62)
        }.buttonStyle(.plain)
    }
}
