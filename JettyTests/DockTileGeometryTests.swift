import XCTest
@testable import Jetty

/// Pins `frameWidth`'s per-kind behaviour directly.
///
/// Deliberately *not* a test that `DockLayout.tileExtent` and `DockTileView.tileWidth`
/// agree: they now call this function, so such a test would compare it with itself and
/// could never fail — the vacuous shape that cost #79 four rounds. Every case below
/// distinguishes one branch of the switch from the others, and each was confirmed by
/// mutating that branch.
final class DockTileGeometryTests: XCTestCase {

    // A factor unlike the clock's resting one, so "used the argument" and "fell through
    // to kind.tileWidthFactor" cannot be confused for each other.
    private let zoomedClock: CGFloat = 3

    func testSeparatorIsAThinGapAlongHorizontalDocksOnly() {
        XCTAssertEqual(DockTileGeometry.frameWidth(kind: .separator, baseSize: 64, edge: .bottom,
                                                   clockWidthFactor: zoomedClock),
                       12, "a horizontal separator is the documented 12pt gap, not a base square")
        // Vertical: the separator spans the dock's width, so it is a full base square.
        XCTAssertEqual(DockTileGeometry.frameWidth(kind: .separator, baseSize: 64, edge: .left,
                                                   clockWidthFactor: zoomedClock),
                       64)
    }

    func testClockUsesTheSuppliedFactorOnHorizontalDocksOnly() {
        XCTAssertEqual(DockTileGeometry.frameWidth(kind: .clock, baseSize: 64, edge: .bottom,
                                                   clockWidthFactor: zoomedClock),
                       64 * zoomedClock)
        // Vertical: a widening clock would overflow the strip, so the factor is ignored
        // and the tile takes its ordinary kind width.
        XCTAssertEqual(DockTileGeometry.frameWidth(kind: .clock, baseSize: 64, edge: .right,
                                                   clockWidthFactor: zoomedClock),
                       64 * DockItemKind.clock.tileWidthFactor)
    }

    func testEveryOtherKindIsItsOwnWidthFactorOnBothAxes() {
        // .application's factor is 1, which alone couldn't catch `default: return
        // baseSize`; .nowPlaying's 2.4 pins that the multiplication actually happens.
        for kind in [DockItemKind.application, .nowPlaying] {
            for edge in [DockEdge.bottom, .top, .left, .right] {
                XCTAssertEqual(DockTileGeometry.frameWidth(kind: kind, baseSize: 64, edge: edge,
                                                           clockWidthFactor: zoomedClock),
                               64 * kind.tileWidthFactor, "edge \(edge), kind \(kind)")
            }
        }
    }

    func testSpacersRunAlongTheDockOnBothAxes() {
        // Horizontal: the spacer's factor is its width, its height the base square.
        XCTAssertEqual(DockLayout.tileExtent(kind: .spacer, baseSize: 64, edge: .bottom).along, 64)
        XCTAssertEqual(DockLayout.tileExtent(kind: .smallSpacer, baseSize: 64, edge: .top).along, 32)
        XCTAssertEqual(DockLayout.tileExtent(kind: .smallSpacer, baseSize: 64, edge: .top).across, 64)
        // Vertical: unlike every other kind (see the next test), the factor still sets
        // the length along the dock, so a small spacer is half a tile tall there.
        for edge in [DockEdge.left, .right] {
            let small = DockLayout.tileExtent(kind: .smallSpacer, baseSize: 64, edge: edge)
            XCTAssertEqual(small.along, 32, "edge \(edge)")
            XCTAssertEqual(small.across, 64, "edge \(edge)")
            XCTAssertEqual(DockTileGeometry.frameWidth(kind: .smallSpacer, baseSize: 64, edge: edge,
                                                       clockWidthFactor: zoomedClock), 64)
            XCTAssertEqual(DockTileGeometry.frameHeight(kind: .smallSpacer, baseSize: 64, edge: edge), 32)
        }
    }

    func testOnlySpacersChangeTheFrameHeight() {
        for kind in [DockItemKind.application, .separator, .clock, .nowPlaying, .shortcut] {
            for edge in [DockEdge.bottom, .left] {
                XCTAssertEqual(DockTileGeometry.frameHeight(kind: kind, baseSize: 64, edge: edge), 64,
                               "edge \(edge), kind \(kind)")
            }
        }
        XCTAssertEqual(DockTileGeometry.frameHeight(kind: .smallSpacer, baseSize: 64, edge: .bottom), 64)
    }

    func testEdgePaddingLandsOnTheEdgeFacingSideOnly() {
        XCTAssertEqual(DockTileGeometry.edgePadding(edge: .bottom, padding: 7),
                       DockTileGeometry.EdgePadding(bottom: 7))
        XCTAssertEqual(DockTileGeometry.edgePadding(edge: .top, padding: 7),
                       DockTileGeometry.EdgePadding(top: 7))
        XCTAssertEqual(DockTileGeometry.edgePadding(edge: .left, padding: 7),
                       DockTileGeometry.EdgePadding(leading: 7))
        XCTAssertEqual(DockTileGeometry.edgePadding(edge: .right, padding: 7),
                       DockTileGeometry.EdgePadding(trailing: 7))
    }

    /// The axis swap is `tileExtent`'s own contribution on top of `frameWidth`, and is
    /// the part a shared implementation does *not* make automatic. The vertical case
    /// uses a kind whose width factor isn't 1, so along and across are distinguishable
    /// — with .separator both would be baseSize and a dropped swap would still pass.
    func testTileExtentSwapsTheAxesByEdge() {
        XCTAssertNotEqual(DockItemKind.clock.tileWidthFactor, 1,
                          "the vertical case below can't detect a dropped axis swap if this is 1")
        let horizontal = DockLayout.tileExtent(kind: .separator, baseSize: 64, edge: .bottom)
        XCTAssertEqual(horizontal.along, 12)
        XCTAssertEqual(horizontal.across, 64)

        let vertical = DockLayout.tileExtent(kind: .clock, baseSize: 64, edge: .left)
        XCTAssertEqual(vertical.along, 64, "along a vertical dock, height is the along axis")
        XCTAssertEqual(vertical.across, 64 * DockItemKind.clock.tileWidthFactor)
    }
}
