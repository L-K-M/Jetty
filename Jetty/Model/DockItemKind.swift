import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// What a dock tile *is*. Apps, files/folders, links and shortcuts are launchable
/// targets; the rest are built-in tiles (a divider, a blank spacer, the Trash, the
/// date/time widget, and the Start-menu-style Jetty Menu button). See PLAN.md §6.
///
/// An older build skips an item whose kind it doesn't know (`DockDocument`'s lossy
/// decode) instead of failing to load the whole dock.
enum DockItemKind: String, Codable {
    case application
    case file
    case folder
    case url
    /// A shortcut from the Shortcuts app, run by `ShortcutsCLI` on click.
    case shortcut
    case separator
    /// Blank gaps: one tile long, or half a tile. Nothing is drawn.
    case spacer
    case smallSpacer
    case trash
    case clock
    case jettyMenu
    /// A sentinel marking *where* the running-but-not-pinned apps appear in the dock.
    /// It renders as the live running-apps cluster (one reorderable unit), so the
    /// user can place pinned items on either side of it (e.g. the clock to its
    /// right). See PLAN.md §6–7.
    case runningApps
    // Live "info" widget tiles — same architecture as the clock (ND-3).
    case battery
    case systemMonitor
    case worldClock
    case pomodoro
    case weather
    case nowPlaying
    // Runtime only: tiles Jetty Prime adds by itself. No dock document stores these.
    /// A minimized window (Settings ▸ Permissions ▸ Minimized windows).
    case minimizedWindow
    /// The macOS Dock's Handoff item (Settings ▸ Permissions ▸ From the macOS Dock).
    case handoff
}

extension DockItemKind {
    /// The tile's along-edge width as a multiple of the base icon size. Wide info
    /// widgets read like the clock; everything else is a square. Separators are a
    /// fixed thin gap and are special-cased by the callers, so their factor is
    /// unused. **Callers go through `DockTileGeometry.frameWidth`, which applies this
    /// factor — one shared rule so panel sizing and rendering never disagree.**
    var tileWidthFactor: CGFloat {
        switch self {
        case .nowPlaying: return 2.4
        case .clock, .systemMonitor, .worldClock, .weather: return 1.6
        case .battery, .pomodoro: return 1.4
        case .smallSpacer: return 0.5
        default: return 1.0
        }
    }

    /// Blank gaps that take up room along the dock and draw nothing. Unlike every
    /// other tile, a spacer's `tileWidthFactor` is its length *along* the dock on
    /// vertical docks too (`DockTileGeometry` handles the axis).
    var isSpacer: Bool {
        self == .spacer || self == .smallSpacer
    }

    /// Dividers and spacers: layout-only tiles with nothing to open, name or hover.
    /// The lowest `DockDocument` version that can hold an item of this kind. Builds up
    /// to 1.8 understand version 1 and drop kinds they don't know, then save over the
    /// file; a version they don't understand makes them read-only instead (FAB-B16).
    var minimumDocumentVersion: Int {
        switch self {
        case .shortcut, .spacer, .smallSpacer: return 2
        default: return 1
        }
    }

    var isLayoutOnly: Bool {
        self == .separator || isSpacer
    }

    /// Tiles Jetty Prime adds by itself from live state. No dock document or layout
    /// file stores one: `DockItem` refuses to decode them.
    var isRuntimeOnly: Bool {
        self == .minimizedWindow || self == .handoff
    }

    /// Built-in live widgets render with their own SwiftUI view (no file icon).
    var isLiveWidget: Bool {
        switch self {
        case .clock, .battery, .systemMonitor, .worldClock, .pomodoro, .weather, .nowPlaying: return true
        default: return false
        }
    }

    /// These tile kinds render `DockTile.icon`. Built-ins and live widgets draw their
    /// own SwiftUI content, so accepting a custom path for them would be misleading.
    var supportsCustomIcon: Bool {
        switch self {
        case .application, .file, .folder, .url, .shortcut: return true
        default: return false
        }
    }
}

/// How a `.folder` tile presents its contents when clicked.
enum FolderStackStyle: String, Codable, CaseIterable, Identifiable {
    case fan, grid, list
    var id: String { rawValue }
}
