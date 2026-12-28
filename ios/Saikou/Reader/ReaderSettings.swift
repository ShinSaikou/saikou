import SaikouShared
import SwiftUI

/// What is behind the pages. The raw values are Android's.
enum ReaderBackground: Int, CaseIterable {
    case black = 1, gray = 2, white = 0, automatic = 3

    var title: String {
        switch self {
        case .black: "Black"
        case .gray: "Gray"
        case .white: "White"
        case .automatic: "Auto"
        }
    }

    /// `night` says whether the app is in its dark theme, which the automatic one follows.
    func color(night: Bool) -> UIColor {
        switch self {
        case .black: .black
        case .white: .white
        case .gray: Self.dim
        case .automatic: night ? Self.dim : .white
        }
    }

    func isLight(night: Bool) -> Bool { self == .white || (self == .automatic && !night) }

    private static let dim = UIColor(red: 0x20 / 255, green: 0x21 / 255, blue: 0x25 / 255, alpha: 1)
}

/// How a page is fitted to the screen.
enum PageScale: Int, CaseIterable {
    case screen = 1, stretch, width, height, original, smart

    var title: String {
        ["Fit screen", "Stretch", "Fit width", "Fit height", "Original size", "Smart fit"][rawValue - 1]
    }
}

/// The side a page that is wider than the screen starts at.
enum ZoomStart: Int, CaseIterable {
    case automatic = 1, left, right, center

    var title: String { ["Automatic", "Left", "Right", "Center"][rawValue - 1] }

    /// The side for `mode`: a page starts where reading it does.
    func side(_ mode: ReadingMode) -> ZoomStart {
        guard self == .automatic else { return self }
        return switch mode {
        case .leftToRight: .left
        case .rightToLeft: .right
        default: .center
        }
    }
}

/// When two pages show side by side.
enum TwoPages: String, CaseIterable {
    case never = "Never", landscape = "In landscape", always = "Always"

    var shared: TwoPageLayout {
        switch self {
        case .never: .never
        case .landscape: .inLandscape
        case .always: .always
        }
    }
}

/// The reading modes a setting is on for.
struct ReadingModes: RawRepresentable, Equatable {
    var modes: Set<ReadingMode> = []

    init(_ modes: Set<ReadingMode> = []) { self.modes = modes }
    init(rawValue: String) { modes = Set(rawValue.split(separator: ",").compactMap { ReadingMode(rawValue: String($0)) }) }
    var rawValue: String { ReadingMode.allCases.filter(modes.contains).map(\.rawValue).joined(separator: ",") }

    subscript(_ mode: ReadingMode) -> Bool {
        get { modes.contains(mode) }
        set { if newValue { modes.insert(mode) } else { modes.remove(mode) } }
    }
}

/// How fast the strip has to move to put the menu away, in pixels a frame.
enum HideSpeed: Int, CaseIterable {
    case highest = 5, high = 13, low = 31, lowest = 47

    var title: String {
        switch self {
        case .highest: "Highest"
        case .high: "High"
        case .low: "Low"
        case .lowest: "Lowest"
        }
    }
}

/// How the color of the custom filter goes over the page.
enum FilterMode: Int, CaseIterable {
    case normal, multiply, screen, overlay, lighten, darken

    var title: String { ["Default", "Multiply", "Screen", "Overlay", "Dodge / Lighten", "Burn / Darken"][rawValue] }

    var blend: BlendMode { [.normal, .multiply, .screen, .overlay, .lighten, .darken][rawValue] }
}

/// What the viewers go by, for the reading mode in use.
struct ReaderSettings: Equatable {
    var mode = ReadingMode.rightToLeft
    var rotation = Rotation.free
    var background = ReaderBackground.black
    var night = true
    var crop = false
    var gray = false
    var inverted = false
    /// The stored number of a `TapLayout`; 0 fits the reading mode.
    var zones = 0
    var invert = TapInversion.none
    /// Shows the card between two chapters even when the next one is loaded.
    var card = true
    var animates = true
    /// How long a double tap takes to zoom, in milliseconds.
    var zoomTime = 500
    var fullscreen = true
    var cutout = true
    var holds = true
    var tellsMode = true
    /// Shows a wide page as two, or on a long strip its halves one above the other.
    var splits = false
    var swapsHalves = false
    var turns = false
    var turnsLeft = false
    // Paged
    var scale = PageScale.screen
    var start = ZoomStart.automatic
    var zoomsWide = true
    var pansWide = true
    /// Whether two pages may show at all, when they do, and whether the pairs are moved by one page.
    var two = false
    var twoPages = TwoPages.landscape
    var shifted = false
    // Long strip
    var padding = 0
    var hideSpeed = HideSpeed.low
    var doubleTap = true
    var zoomsOut = true

    var light: Bool { background.isLight(night: night) }
    var backdrop: UIColor { background.color(night: night) }

    /// What becomes of wide pages. Turning goes before splitting.
    var wide: WidePages {
        if turns { return .turned(left: turnsLeft) }
        guard splits else { return .whole }
        // On a strip the right half is on top, whichever way the pages are read.
        return mode.isStrip ? .stacked(leftFirst: swapsHalves) : .halves(leftFirst: (mode == .leftToRight) != swapsHalves)
    }
}

/// The reader's settings as the app stores them, for a view to read and change.
@MainActor struct StoredReaderSettings: DynamicProperty {
    @AppStorage("mode") var mode = ReadingMode.rightToLeft
    @AppStorage("reader.rotation") var rotation = Rotation.free
    @AppStorage("reader.zoomTime") var zoomTime = 500
    @AppStorage("reader.showMode") var showsMode = true
    @AppStorage("reader.showZones") var showsZones = false
    /// Set once the tap zones have been shown to someone who opens the reader for the first time.
    @AppStorage("reader.sawZones") var sawZones = false
    @AppStorage("reader.animate") var animates = true
    @AppStorage("reader.background") var background = ReaderBackground.black
    @AppStorage("reader.fullscreen") var fullscreen = true
    @AppStorage("reader.cutout") var cutout = true
    @AppStorage("reader.keepAwake") var awake = false
    @AppStorage("reader.number") var number = true
    @AppStorage("reader.next") var advance = false
    @AppStorage("reader.longTap") var holds = true

    @AppStorage("reader.zones") var zones = 0
    @AppStorage("reader.invert") var invert = TapInversion.none
    @AppStorage("reader.scale") var scale = PageScale.screen
    @AppStorage("reader.zoomStart") var start = ZoomStart.automatic
    @AppStorage("reader.crop") var crop = false
    @AppStorage("reader.zoomWide") var zoomsWide = true
    @AppStorage("reader.panWide") var pansWide = true
    @AppStorage("reader.split") var splits = false
    @AppStorage("reader.splitInvert") var swapsHalves = false
    @AppStorage("reader.turnWide") var turns = false
    @AppStorage("reader.turnWideInvert") var turnsLeft = false
    @AppStorage(Experiments.twoPages) var two = false
    @AppStorage("reader.twoPages") var twoPages = TwoPages.landscape
    /// The titles whose pairs are moved by one page, a line each.
    @AppStorage("reader.twoPagesShifted") private var shifted = ""

    @AppStorage("reader.strip.zones") var stripZones = 0
    @AppStorage("reader.strip.invert") var stripInvert = TapInversion.none
    @AppStorage("reader.strip.crop") var stripCrop = false
    @AppStorage("reader.strip.padding") var padding = 0
    @AppStorage("reader.strip.hide") var hideSpeed = HideSpeed.low
    @AppStorage("reader.strip.doubleTap") var doubleTap = true
    @AppStorage("reader.strip.noZoomOut") var noZoomOut = false
    @AppStorage("reader.strip.split") var stripSplits = false
    @AppStorage("reader.strip.splitInvert") var stripSwapsHalves = false
    @AppStorage("reader.strip.turnWide") var stripTurns = false
    @AppStorage("reader.strip.turnWideInvert") var stripTurnsLeft = false

    /// Where the chapter buttons and the page slider stand at the side of the screen.
    @AppStorage("reader.side") var side = ReadingModes()
    @AppStorage("reader.side.left") var sideLeft = false
    /// How much of the screen between the bars they take, in percent.
    @AppStorage("reader.side.height") var sideHeight = 65

    @AppStorage("reader.dims") var dims = false
    /// From -75, dark, over 0, the device's own brightness, to 100.
    @AppStorage("reader.brightness") var brightness = 0
    @AppStorage("reader.filters") var filters = false
    /// Alpha, red, green and blue, a byte each.
    @AppStorage("reader.filter") var filter = 0
    @AppStorage("reader.filterMode") var filterMode = FilterMode.normal
    @AppStorage("reader.gray") var gray = false
    @AppStorage("reader.inverted") var inverted = false

    /// Moves the pairs of a title by one page, or back.
    func shift(_ id: String) {
        var ids = Set(shifted.split(separator: "\n").map(String.init))
        if ids.remove(id) == nil { ids.insert(id) }
        shifted = ids.sorted().joined(separator: "\n")
    }

    /// The settings for the title `id`, read in `mode` with the screen held by `rotation`.
    func settings(_ id: String, mode: ReadingMode, rotation: Rotation, night: Bool) -> ReaderSettings {
        let strip = mode.isStrip
        return ReaderSettings(
            mode: mode, rotation: rotation, background: background, night: night,
            crop: strip ? stripCrop : crop, gray: gray, inverted: inverted,
            zones: strip ? stripZones : zones, invert: strip ? stripInvert : invert,
            card: !advance, animates: animates, zoomTime: zoomTime, fullscreen: fullscreen, cutout: cutout,
            holds: holds, tellsMode: showsMode,
            splits: strip ? stripSplits : splits, swapsHalves: strip ? stripSwapsHalves : swapsHalves,
            turns: strip ? stripTurns : turns, turnsLeft: strip ? stripTurnsLeft : turnsLeft,
            scale: scale, start: start, zoomsWide: zoomsWide, pansWide: pansWide,
            two: two, twoPages: twoPages, shifted: two && shifted.split(separator: "\n").contains { $0 == id },
            padding: padding, hideSpeed: hideSpeed, doubleTap: doubleTap, zoomsOut: !noZoomOut)
    }

    /// Carries over what earlier versions stored under other names.
    nonisolated static func migrate(_ settings: UserDefaults = .standard) {
        // Once there was only a switch for taps at the edges.
        if let edges = settings.object(forKey: "reader.taps") as? Bool {
            if !edges { settings.set(TapZones.names.count - 1, forKey: "reader.zones") }
            settings.removeObject(forKey: "reader.taps")
        }
        guard settings.integer(forKey: "reader.version") < 2 else { return }
        settings.set(2, forKey: "reader.version")
        if settings.bool(forKey: "reader.white") { settings.set(ReaderBackground.white.rawValue, forKey: "reader.background") }
        settings.removeObject(forKey: "reader.white")
        // Paged and long strip shared these.
        for name in ["zones", "invert", "crop"] {
            if let value = settings.object(forKey: "reader." + name) { settings.set(value, forKey: "reader.strip." + name) }
        }
    }
}

/// Which chapters the reader passes over on its way to the next one.
struct ChapterSkips: Equatable {
    static let readKey = "reader.skipRead", filteredKey = "reader.skipFiltered", copiesKey = "reader.skipDuplicates"
    var read = false
    var filtered = true
    var copies = false

    init(read: Bool = false, filtered: Bool = true, copies: Bool = false) {
        (self.read, self.filtered, self.copies) = (read, filtered, copies)
    }

    init(_ settings: UserDefaults) {
        read = settings.bool(forKey: Self.readKey)
        filtered = settings.object(forKey: Self.filteredKey) == nil || settings.bool(forKey: Self.filteredKey)
        copies = settings.bool(forKey: Self.copiesKey)
    }
}
