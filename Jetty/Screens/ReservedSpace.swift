import Foundation

/// Where the macOS Dock sits while Jetty Prime shows it on purpose (Reserve space).
/// The Dock can't sit at the top of the screen, so there is no top orientation.
enum DockOrientation: String, Equatable, CaseIterable {
    case bottom, left, right

    /// The orientation for a Jetty dock on `edge`, or nil for the top edge.
    init?(edge: DockEdge) {
        switch edge {
        case .bottom: self = .bottom
        case .left: self = .left
        case .right: self = .right
        case .top: return nil
        }
    }

    var edge: DockEdge {
        switch self {
        case .bottom: return .bottom
        case .left: return .left
        case .right: return .right
        }
    }
}

/// The geometry of Reserve space. macOS has no API for another app to reserve screen
/// space, but it keeps windows out of its own Dock's strip. So Jetty Prime keeps the
/// macOS Dock shown on the dock's edge, finds the strip it takes from `visibleFrame`,
/// lays its dock out inside that strip and covers the rest of the strip with a band.
/// Pure, so the rules are unit-tested.
enum ReservedSpace {

    /// A display's frames, in AppKit screen coordinates (origin at the bottom left).
    struct Display: Equatable {
        var id: String
        var frame: CGRect
        var visibleFrame: CGRect
    }

    /// Thinner insets are the sliver an auto-hidden Dock keeps (about 4 points) or
    /// rounding, not a shown Dock.
    static let minimumThickness: CGFloat = 12

    /// How far `visibleFrame` stops short of `frame` on `edge`. The top inset is the
    /// menu bar, never the Dock, so it counts as zero.
    static func inset(of display: Display, on edge: DockEdge) -> CGFloat {
        let frame = display.frame
        let visible = display.visibleFrame
        switch edge {
        case .bottom: return visible.minY - frame.minY
        case .left: return visible.minX - frame.minX
        case .right: return frame.maxX - visible.maxX
        case .top: return 0
        }
    }

    /// The display the macOS Dock is shown on: the one with the deepest inset on the
    /// orientation's edge, when that inset is deep enough to be a shown Dock.
    static func dockDisplay(among displays: [Display], orientation: DockOrientation) -> Display? {
        let edge = orientation.edge
        guard let deepest = displays.max(by: { inset(of: $0, on: edge) < inset(of: $1, on: edge) }),
              inset(of: deepest, on: edge) >= minimumThickness else { return nil }
        return deepest
    }

    /// The strip the macOS Dock takes on `display`: the whole length of the edge, below
    /// the menu bar. The band covers exactly this.
    static func strip(of display: Display, edge: DockEdge) -> CGRect {
        let frame = display.frame
        let visible = display.visibleFrame
        switch edge {
        case .bottom:
            return CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: visible.minY - frame.minY)
        case .left:
            return CGRect(x: frame.minX, y: visible.minY, width: visible.minX - frame.minX, height: visible.height)
        case .right:
            return CGRect(x: visible.maxX, y: visible.minY, width: frame.maxX - visible.maxX, height: visible.height)
        case .top:
            return .zero
        }
    }

    /// The area Jetty's dock is laid out in while it covers the strip: the visible
    /// frame grown back over the strip, so the dock sits in the strip and not above it.
    static func layoutFrame(of display: Display, edge: DockEdge) -> CGRect {
        let frame = display.frame
        let visible = display.visibleFrame
        switch edge {
        case .bottom:
            return CGRect(x: visible.minX, y: frame.minY, width: visible.width, height: visible.maxY - frame.minY)
        case .left:
            return CGRect(x: frame.minX, y: visible.minY, width: visible.maxX - frame.minX, height: visible.height)
        case .right:
            return CGRect(x: visible.minX, y: visible.minY, width: frame.maxX - visible.minX, height: visible.height)
        case .top:
            return visible
        }
    }

    /// The macOS Dock's own range for `tilesize`.
    static let tileSizeRange = 16...128

    /// The Dock tile size that makes its strip about as thick as Jetty's dock: the
    /// icon size, within the Dock's range.
    static func tileSize(forIconSize iconSize: Double) -> Int {
        guard iconSize.isFinite else { return tileSizeRange.lowerBound }
        let rounded = Int(iconSize.rounded())
        return min(max(rounded, tileSizeRange.lowerBound), tileSizeRange.upperBound)
    }
}
