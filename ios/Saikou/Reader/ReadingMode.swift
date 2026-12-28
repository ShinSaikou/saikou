import SaikouShared
import SwiftUI

/// The raw values are what the app stores.
enum ReadingMode: String, CaseIterable {
    case leftToRight = "Left to right"
    case rightToLeft = "Right to left"
    case vertical = "Vertical"
    case strip = "Long strip"
    case continuous = "Long strip with gaps"

    var title: String { isStrip ? rawValue : "Paged (\(rawValue.lowercased()))" }
    var isStrip: Bool { self == .strip || self == .continuous }

    var icon: String {
        switch self {
        case .leftToRight: "ReaderLeftToRight"
        case .rightToLeft: "ReaderRightToLeft"
        case .vertical: "ReaderVertical"
        case .strip: "ReaderStrip"
        case .continuous: "ReaderStripGaps"
        }
    }

    var shared: SaikouShared.ReadingMode {
        switch self {
        case .rightToLeft: .rightToLeft
        case .leftToRight: .leftToRight
        case .vertical: .vertical
        case .strip: .webtoon
        case .continuous: .continuousVertical
        }
    }

    init(_ mode: SaikouShared.ReadingMode) {
        self = Self.allCases.first { $0.shared == mode } ?? .rightToLeft
    }

    /// The mode in the low bits of an entry's viewer flags, the same ones Android stores; nil for the default.
    init?(flags: Int64) {
        let mode = SaikouShared.ReadingMode.companion.fromFlags(flags: flags)
        guard mode != .default_ else { return nil }
        self.init(mode)
    }

    var flags: Int64 { Int64(shared.flagValue) }
}

/// Which way the screen may turn while reading. The raw values are Android's, bits 3 to 5 of an
/// entry's viewer flags.
enum Rotation: Int, CaseIterable {
    case free = 0x08, portrait = 0x10, landscape = 0x18, lockedPortrait = 0x20, lockedLandscape = 0x28, reversePortrait = 0x30

    static let mask: Int64 = 0x38

    /// An iPhone never turns upside down.
    @MainActor static var offered: [Rotation] {
        allCases.filter { $0 != .reversePortrait || UIDevice.current.userInterfaceIdiom == .pad }
    }

    var title: String {
        switch self {
        case .free: "Free"
        case .portrait: "Portrait"
        case .landscape: "Landscape"
        case .lockedPortrait: "Locked portrait"
        case .lockedLandscape: "Locked landscape"
        case .reversePortrait: "Reverse portrait"
        }
    }

    var icon: String {
        switch self {
        case .free: "RotateFree"
        case .portrait, .reversePortrait: "RotatePortrait"
        case .landscape: "RotateLandscape"
        case .lockedPortrait: "RotateLockPortrait"
        case .lockedLandscape: "RotateLockLandscape"
        }
    }

    var shared: ReaderOrientation { ReaderOrientation.companion.fromFlags(flags: Int64(rawValue)) }

    @MainActor fileprivate var allowed: UIInterfaceOrientationMask? {
        switch self {
        case .free: nil
        case .portrait: UIDevice.current.userInterfaceIdiom == .pad ? [.portrait, .portraitUpsideDown] : .portrait
        case .landscape: .landscape
        case .lockedPortrait: .portrait
        case .lockedLandscape: .landscapeRight
        case .reversePortrait: .portraitUpsideDown
        }
    }
}

/// Holds the screen the way the reader asks for. The system asks the app's delegate.
@MainActor final class ScreenRotation: NSObject, UIApplicationDelegate {
    private static var held: UIInterfaceOrientationMask?

    static func hold(_ rotation: Rotation) {
        guard held != rotation.allowed else { return }
        held = rotation.allowed
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows {
                var top = window.rootViewController
                while let controller = top {
                    controller.setNeedsUpdateOfSupportedInterfaceOrientations()
                    top = controller.presentedViewController
                }
            }
            // Without this the screen would only follow the next time the device is turned.
            if let held { scene.requestGeometryUpdate(.iOS(interfaceOrientations: held)) }
        }
    }

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Self.held ?? (UIDevice.current.userInterfaceIdiom == .pad ? .all : .allButUpsideDown)
    }
}

/// Which way the tap zones are mirrored.
enum TapInversion: String, CaseIterable {
    case none, horizontal, vertical, both

    var title: String { rawValue.capitalized }

    var shared: TappingInvertMode {
        switch self {
        case .none: .none
        case .horizontal: .horizontal
        case .vertical: .vertical
        case .both: .both
        }
    }
}

/// The names of the tap layouts, by the number stored for each.
enum TapZones {
    static let names = ["Default", "L shaped", "Kindle-ish", "Edge", "Right and Left", "Disabled"]
}
