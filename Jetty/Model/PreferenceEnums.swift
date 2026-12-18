import Foundation
#if canImport(LiveryKit)
import LiveryKit
#else
import LiveryCore
#endif

/// The dock background material. Glass variants render real Liquid Glass on macOS
/// 26 (with a blur fallback below) — see `PanelBackground`. A typealias to Livery's
/// `PanelMaterial`, which owns the cases and labels; the raw values, and therefore
/// persisted themes, are unchanged.
typealias DockMaterial = PanelMaterial

/// How a running app is marked on its tile.
enum IndicatorStyle: String, Codable, CaseIterable, Identifiable {
    case dot, bar, underline, none
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
}

/// What brings the auto-hidden dock back.
enum RevealTrigger: String, Codable, CaseIterable, Identifiable {
    case edgeHover
    case hotkey
    case both

    var id: String { rawValue }

    var label: String {
        switch self {
        case .edgeHover: return "Pointer at edge"
        case .hotkey: return "Hotkey"
        case .both: return "Either"
        }
    }

    var allowsEdgeHover: Bool { self == .edgeHover || self == .both }
    var allowsHotkey: Bool { self == .hotkey || self == .both }
}

/// How the hover window-peek presents an app's windows.
enum WindowPreviewMode: String, Codable, CaseIterable, Identifiable {
    /// No hover preview at all.
    case off
    /// A list of window names — needs **no** permission (names come from Accessibility
    /// when granted, else a generic "Window N"); clicking raises (or activates the app).
    case names
    /// Live window thumbnails — needs **Screen Recording**.
    case thumbnails

    var id: String { rawValue }

    var label: String {
        switch self {
        case .off: return "Off"
        case .names: return "Window names"
        case .thumbnails: return "Live thumbnails"
        }
    }

    var capturesThumbnails: Bool { self == .thumbnails }
}

/// The order of the running apps that aren't pinned (Settings ▸ General).
enum RunningAppsOrder: String, Codable, CaseIterable, Identifiable {
    /// The order they were opened in, as in the macOS Dock.
    case launched
    /// Alphabetical, as Finder sorts names.
    case name

    var id: String { rawValue }

    var label: String {
        switch self {
        case .launched: return "Order opened"
        case .name: return "Name"
        }
    }
}
