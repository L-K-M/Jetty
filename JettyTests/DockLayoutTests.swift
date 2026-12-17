import XCTest
#if canImport(CoreGraphics)
import CoreGraphics
#endif
@testable import Jetty

final class DockLayoutTests: XCTestCase {

    private let visible = CGRect(x: 0, y: 0, width: 1000, height: 800)

    func testContentSizeHorizontal() {
        let size = DockLayout.contentSize(tileCount: 5, iconSize: 50, spacing: 8, padding: 10, edge: .bottom)
        XCTAssertEqual(size.width, 5 * 50 + 4 * 8 + 20, accuracy: 0.001)   // 302
        XCTAssertEqual(size.height, 50 + 20, accuracy: 0.001)             // 70
    }

    func testContentSizeVerticalSwapsAxes() {
        let h = DockLayout.contentSize(tileCount: 5, iconSize: 50, spacing: 8, padding: 10, edge: .bottom)
        let v = DockLayout.contentSize(tileCount: 5, iconSize: 50, spacing: 8, padding: 10, edge: .left)
        XCTAssertEqual(v.width, h.height, accuracy: 0.001)
        XCTAssertEqual(v.height, h.width, accuracy: 0.001)
    }

    // MARK: Variable-width tiles (BUG-1)

    func testVariableWidthHorizontalSumsActualExtents() {
        // app(50) + horizontal separator(12) + clock(1.6×50=80), 2 gaps, padding.
        let size = DockLayout.contentSize(tiles: [.application, .separator, .clock],
                                          iconSize: 50, spacing: 8, padding: 10, edge: .bottom)
        // app(50) + separator(12) + clock(50 * 1.6 = 80) + 2 gaps(8) + 2 padding(10) = 178.
        // Written as a literal: the Xcode 26 solver can't type-check the mixed
        // integer/1.6 CGFloat expression "in reasonable time".
        let expectedWidth: CGFloat = 178
        XCTAssertEqual(size.width, expectedWidth, accuracy: 0.001)
        XCTAssertEqual(size.height, 50 + 20, accuracy: 0.001)                            // 70
    }

    func testClockOnlyDockIsWideEnoughNotToClip() {
        let variable = DockLayout.contentSize(tiles: [.clock], iconSize: 50, spacing: 8, padding: 10, edge: .bottom)
        let uniform = DockLayout.contentSize(tileCount: 1, iconSize: 50, spacing: 8, padding: 10, edge: .bottom)
        // The clock is 1.6× wide, so the variable-width panel must be wider than the
        // old uniform assumption (which clipped the clock).
        XCTAssertGreaterThan(variable.width, uniform.width)
        let expectedWidth: CGFloat = 50 * 1.6 + 20   // 100
        XCTAssertEqual(variable.width, expectedWidth, accuracy: 0.001)
    }

    func testVerticalDockWidensAcrossForClock() {
        // On a left/right dock the clock's 1.6× is the *cross* axis (width).
        let size = DockLayout.contentSize(tiles: [.application, .clock],
                                          iconSize: 50, spacing: 8, padding: 10, edge: .left)
        let expectedWidth: CGFloat = 50 * 1.6 + 20   // across fits the clock: 100
        XCTAssertEqual(size.width, expectedWidth, accuracy: 0.001)
        XCTAssertEqual(size.height, 50 + 50 + 8 + 20, accuracy: 0.001)    // both tiles are baseSize tall: 128
    }

    func testUniformTilesMatchLegacyCountAPI() {
        let variable = DockLayout.contentSize(tiles: [.application, .application, .file],
                                              iconSize: 50, spacing: 8, padding: 10, edge: .bottom)
        let legacy = DockLayout.contentSize(tileCount: 3, iconSize: 50, spacing: 8, padding: 10, edge: .bottom)
        XCTAssertEqual(variable.width, legacy.width, accuracy: 0.001)
        XCTAssertEqual(variable.height, legacy.height, accuracy: 0.001)
    }

    func testEmptyTilesFallBackToSingleTile() {
        let empty = DockLayout.contentSize(tiles: [], iconSize: 50, spacing: 8, padding: 10, edge: .bottom)
        let one = DockLayout.contentSize(tileCount: 1, iconSize: 50, spacing: 8, padding: 10, edge: .bottom)
        XCTAssertEqual(empty.width, one.width, accuracy: 0.001)
        XCTAssertEqual(empty.height, one.height, accuracy: 0.001)
    }

    func testBottomCenterIsCentered() {
        let anchor = DockAnchor(edge: .bottom, alignment: .center)
        let frame = DockLayout.revealedFrame(anchor: anchor, contentSize: CGSize(width: 302, height: 70), in: visible)
        XCTAssertEqual(frame.minX, (1000 - 302) / 2, accuracy: 0.001)
        XCTAssertEqual(frame.minY, 0, accuracy: 0.001)
    }

    func testBottomTrailingHugsRight() {
        let anchor = DockAnchor(edge: .bottom, alignment: .trailing)
        let frame = DockLayout.revealedFrame(anchor: anchor, contentSize: CGSize(width: 302, height: 70), in: visible)
        XCTAssertEqual(frame.maxX, 1000, accuracy: 0.001)
    }

    func testBottomLeadingHugsLeft() {
        let anchor = DockAnchor(edge: .bottom, alignment: .leading)
        let frame = DockLayout.revealedFrame(anchor: anchor, contentSize: CGSize(width: 302, height: 70), in: visible)
        XCTAssertEqual(frame.minX, 0, accuracy: 0.001)
    }

    func testInsetLiftsOffEdge() {
        let anchor = DockAnchor(edge: .bottom, alignment: .center, inset: 12)
        let frame = DockLayout.revealedFrame(anchor: anchor, contentSize: CGSize(width: 302, height: 70), in: visible)
        XCTAssertEqual(frame.minY, 12, accuracy: 0.001)
    }

    func testOffsetShiftsAndClamps() {
        let shifted = DockLayout.revealedFrame(
            anchor: DockAnchor(edge: .bottom, alignment: .center, offset: 50),
            contentSize: CGSize(width: 302, height: 70), in: visible)
        XCTAssertEqual(shifted.minX, (1000 - 302) / 2 + 50, accuracy: 0.001)

        // A huge offset can't push the dock off-screen.
        let clamped = DockLayout.revealedFrame(
            anchor: DockAnchor(edge: .bottom, alignment: .center, offset: 9999),
            contentSize: CGSize(width: 302, height: 70), in: visible)
        XCTAssertEqual(clamped.maxX, 1000, accuracy: 0.001)
    }

    func testLeftEdgeAlignmentIsVertical() {
        let size = CGSize(width: 70, height: 302)
        let center = DockLayout.revealedFrame(anchor: DockAnchor(edge: .left, alignment: .center), contentSize: size, in: visible)
        XCTAssertEqual(center.minX, 0, accuracy: 0.001)
        XCTAssertEqual(center.minY, (800 - 302) / 2, accuracy: 0.001)

        // leading == top for a vertical dock.
        let leading = DockLayout.revealedFrame(anchor: DockAnchor(edge: .left, alignment: .leading), contentSize: size, in: visible)
        XCTAssertEqual(leading.maxY, 800, accuracy: 0.001)
        let trailing = DockLayout.revealedFrame(anchor: DockAnchor(edge: .left, alignment: .trailing), contentSize: size, in: visible)
        XCTAssertEqual(trailing.minY, 0, accuracy: 0.001)
    }

    func testHiddenFrameSlidesOffKeepingReveal() {
        let revealed = CGRect(x: 349, y: 0, width: 302, height: 70)
        let hidden = DockLayout.hiddenFrame(edge: .bottom, revealedFrame: revealed, in: visible, reveal: 2)
        XCTAssertEqual(hidden.minX, 349, accuracy: 0.001)        // along-edge unchanged
        XCTAssertEqual(hidden.maxY, visible.minY + 2, accuracy: 0.001)  // only 2pt peeks
    }

    func testDefaultHiddenFrameIsFullyOffScreen() {
        // edgeReveal is 0, so the hidden dock shows no pixels.
        let revealed = CGRect(x: 349, y: 0, width: 302, height: 70)
        let hidden = DockLayout.hiddenFrame(edge: .bottom, revealedFrame: revealed, in: visible)
        XCTAssertLessThanOrEqual(hidden.maxY, visible.minY + 0.001)
    }

    func testSlotExtentAlong() {
        // A single app tile = baseSize; a 2-app running group = 2*base + 1*spacing;
        // the clock is 1.6x wide.
        XCTAssertEqual(DockLayout.slotExtentAlong(tileKinds: [.application], baseSize: 50, spacing: 10, edge: .bottom), 50, accuracy: 0.001)
        XCTAssertEqual(DockLayout.slotExtentAlong(tileKinds: [.application, .application], baseSize: 50, spacing: 10, edge: .bottom), 110, accuracy: 0.001)
        XCTAssertEqual(DockLayout.slotExtentAlong(tileKinds: [.clock], baseSize: 50, spacing: 10, edge: .bottom), 80, accuracy: 0.001)
    }

    func testLiveReorderTarget() {
        let extents = Array(repeating: CGFloat(50), count: 6)   // centers: 25,85,145,205,265,325 (spacing 10)
        // Drag slot 1 right ~2 slots -> 3.
        XCTAssertEqual(DockLayout.liveReorderTarget(slotExtents: extents, spacing: 10, draggedIndex: 1, dragAlong: 125), 3)
        // Drag slot 3 left -> 1.
        XCTAssertEqual(DockLayout.liveReorderTarget(slotExtents: extents, spacing: 10, draggedIndex: 3, dragAlong: -125), 1)
        // Clamp to the ends.
        XCTAssertEqual(DockLayout.liveReorderTarget(slotExtents: extents, spacing: 10, draggedIndex: 4, dragAlong: 9999), 5)
        XCTAssertEqual(DockLayout.liveReorderTarget(slotExtents: extents, spacing: 10, draggedIndex: 2, dragAlong: -9999), 0)
        // Tiny drag stays put.
        XCTAssertEqual(DockLayout.liveReorderTarget(slotExtents: extents, spacing: 10, draggedIndex: 2, dragAlong: 5), 2)
    }

    func testLiveReorderTargetWithWideRunningGroup() {
        // A wide running-apps slot (index 2) between single tiles; dragging the last
        // slot left past the wide group lands before it.
        let extents: [CGFloat] = [50, 50, 160, 50]   // centers (spacing 10): 25, 85, 200, 305
        XCTAssertEqual(DockLayout.liveReorderTarget(slotExtents: extents, spacing: 10, draggedIndex: 3, dragAlong: -250), 1)
    }

    // MARK: Edge-crossing reveal (stacked-display seams)

    func testPointerCrossedEdgeBottomSeam() {
        // Upper display A sits directly above another (A.frame.minY == 0); its bottom dock
        // is centred at the physical edge. A pointer that crossed the seam onto the lower
        // display (y just below 0) over the dock's extent counts as an edge slam. Band 24
        // is the live reveal band (a seam doesn't clamp the cursor, so the band is generous).
        let screenA = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let dock = CGRect(x: 400, y: 0, width: 200, height: 70)
        let crossed = { (p: CGPoint) in
            DockLayout.pointerCrossedEdge(p, screenFrame: screenA, dockFrame: dock, edge: .bottom, band: 24, margin: 16)
        }
        XCTAssertTrue(crossed(CGPoint(x: 500, y: -4)))    // just past the seam, over the dock
        XCTAssertTrue(crossed(CGPoint(x: 500, y: -20)))   // overshoot within the 24pt reveal band
        XCTAssertTrue(crossed(CGPoint(x: 610, y: -1)))    // within the along-extent margin (600+16)
        XCTAssertFalse(crossed(CGPoint(x: 500, y: 4)))    // still inside the screen → handled on-screen
        XCTAssertFalse(crossed(CGPoint(x: 500, y: -30)))  // too far past (deep on the other display)
        XCTAssertFalse(crossed(CGPoint(x: 700, y: -4)))   // past the edge but not over the dock
    }

    func testPointerCrossedEdgeHysteresisBand() {
        // Reveal uses band 24, keep-revealed uses band 36, so a point 30pt past the seam is
        // outside the reveal band but inside the keep band — the dock stays up (no flap).
        let screenA = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let dock = CGRect(x: 400, y: 0, width: 200, height: 70)
        let p = CGPoint(x: 500, y: -30)
        XCTAssertFalse(DockLayout.pointerCrossedEdge(p, screenFrame: screenA, dockFrame: dock, edge: .bottom, band: 24, margin: 16))
        XCTAssertTrue(DockLayout.pointerCrossedEdge(p, screenFrame: screenA, dockFrame: dock, edge: .bottom, band: 36, margin: 16))
    }

    func testPointerCrossedEdgeOtherEdges() {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
        // Top dock: crossing is just ABOVE maxY.
        let topDock = CGRect(x: 400, y: 730, width: 200, height: 70)
        XCTAssertTrue(DockLayout.pointerCrossedEdge(CGPoint(x: 500, y: 810), screenFrame: screen, dockFrame: topDock, edge: .top, band: 24, margin: 16))
        XCTAssertFalse(DockLayout.pointerCrossedEdge(CGPoint(x: 500, y: 796), screenFrame: screen, dockFrame: topDock, edge: .top, band: 24, margin: 16))
        // Right dock: crossing is just RIGHT of maxX.
        let rightDock = CGRect(x: 930, y: 350, width: 70, height: 200)
        XCTAssertTrue(DockLayout.pointerCrossedEdge(CGPoint(x: 1010, y: 450), screenFrame: screen, dockFrame: rightDock, edge: .right, band: 24, margin: 16))
        XCTAssertFalse(DockLayout.pointerCrossedEdge(CGPoint(x: 1010, y: 700), screenFrame: screen, dockFrame: rightDock, edge: .right, band: 24, margin: 16))
    }

    // MARK: Clock face zoom headroom & tile widening

    func testLabelHeadroomCoversOffsetPlusCapsule() {
        // 0.75 × icon toward screen center plus room for the capsule itself.
        XCTAssertEqual(DockLayout.labelHeadroom(iconSize: 52), 55, accuracy: 0.001)
        XCTAssertGreaterThan(DockLayout.labelHeadroom(iconSize: 52), 52 * 0.75)
        XCTAssertLessThan(DockLayout.labelHeadroom(iconSize: 32),
                          DockLayout.labelHeadroom(iconSize: 64))
    }

    func testLaunchBounceHeadroomStacksOnMagnification() {
        let bounce = 52 * DockLayout.launchBounceFactor
        // Unmagnified: just the bounce.
        XCTAssertEqual(DockLayout.launchBounceHeadroom(iconSize: 52, magnification: 1), bounce, accuracy: 0.001)
        // The clicked tile is usually magnified under the pointer, so the bounce
        // rides on top of the magnified icon: 52 × 0.5 + bounce.
        XCTAssertEqual(DockLayout.launchBounceHeadroom(iconSize: 52, magnification: 1.5), 26 + bounce, accuracy: 0.001)
        // Magnification below 1 never shrinks it.
        XCTAssertEqual(DockLayout.launchBounceHeadroom(iconSize: 52, magnification: 0.5), bounce, accuracy: 0.001)
    }

    /// The bounce is a pure function of time since the launch began, so the tile view
    /// can stop it by no longer asking (the `repeatForever` it replaced kept bobbing).
    func testLaunchBounceLiftRisesAndReturnsToRest() {
        let half = DockLayout.launchBounceDuration
        XCTAssertEqual(DockLayout.launchBounceLift(elapsed: 0), 0, accuracy: 0.0001)
        XCTAssertEqual(DockLayout.launchBounceLift(elapsed: half), 1, accuracy: 0.0001)
        XCTAssertEqual(DockLayout.launchBounceLift(elapsed: 2 * half), 0, accuracy: 0.0001)
        XCTAssertEqual(DockLayout.launchBounceLift(elapsed: 3 * half), 1, accuracy: 0.0001)
        // Halfway up, the curve is halfway: it eases rather than jumping.
        XCTAssertEqual(DockLayout.launchBounceLift(elapsed: half / 2), 0.5, accuracy: 0.0001)
        // A clock that steps backwards rests the tile instead of sinking it.
        XCTAssertEqual(DockLayout.launchBounceLift(elapsed: -0.2), 0, accuracy: 0.0001)
        for step in 0...40 {
            let lift = DockLayout.launchBounceLift(elapsed: Double(step) * 0.037)
            XCTAssertGreaterThanOrEqual(lift, 0)
            XCTAssertLessThanOrEqual(lift, 1)
        }
    }

    func testClockZoomHeadroom() {
        // No zoom → no headroom: the face already fits inside the resting strip.
        XCTAssertEqual(DockLayout.clockZoomHeadroom(iconSize: 52, padding: 10, zoom: 1.0), 0, accuracy: 0.001)
        // 160% of a 52pt tile: the face box (52 × 1.6) plus the 0.04 × 52 edge
        // gap pokes 52 × 1.64 − (52 + 10) = 23.28pt past the strip.
        XCTAssertEqual(DockLayout.clockZoomHeadroom(iconSize: 52, padding: 10, zoom: 1.6), 23.28, accuracy: 0.001)
        // Never negative, and it grows with the zoom.
        XCTAssertLessThan(DockLayout.clockZoomHeadroom(iconSize: 52, padding: 10, zoom: 1.2),
                          DockLayout.clockZoomHeadroom(iconSize: 52, padding: 10, zoom: 1.5))
    }

    func testClockZoomHeadroomCompoundsWithMagnification() {
        // A zoomed face still hover-magnifies: 52 × 2.04 × 1.5 − 62 = 97.12.
        XCTAssertEqual(DockLayout.clockZoomHeadroom(iconSize: 52, padding: 10, zoom: 2.0, magnification: 1.5),
                       97.12, accuracy: 0.001)
        // Magnification below 1 never shrinks the headroom.
        XCTAssertEqual(DockLayout.clockZoomHeadroom(iconSize: 52, padding: 10, zoom: 1.6, magnification: 0.5),
                       DockLayout.clockZoomHeadroom(iconSize: 52, padding: 10, zoom: 1.6), accuracy: 0.001)
    }

    func testClockTileWidthFactorWidensOnlyPastTheRestingWidth() {
        // Unzoomed (and mildly zoomed) faces fit the resting 1.6× tile.
        XCTAssertEqual(DockLayout.clockTileWidthFactor(zoom: 1.0), 1.6, accuracy: 0.001)
        XCTAssertEqual(DockLayout.clockTileWidthFactor(zoom: 1.6), 1.6, accuracy: 0.001)
        // Past that the tile tracks the face: 0.92 × zoom + 0.08 slack.
        XCTAssertEqual(DockLayout.clockTileWidthFactor(zoom: 2.5), 2.38, accuracy: 0.001)
        // The face always fits: face(0.92 × zoom) ≤ factor.
        for zoom in stride(from: 1.0, through: 2.5, by: 0.1) {
            XCTAssertGreaterThanOrEqual(DockLayout.clockTileWidthFactor(zoom: CGFloat(zoom)),
                                        CGFloat(0.92 * zoom))
        }
    }

    func testClockTileWidthFactorBudgetsTheLCDLandscapeCase() {
        // Unzoomed the LCD's 1.35:1 case fits the resting 1.6× tile.
        XCTAssertEqual(DockLayout.clockTileWidthFactor(zoom: 1.0, face: .lcd), 1.6, accuracy: 0.001)
        // Past the crossover the tile tracks the case: 1.35 × zoom + 0.08 slack —
        // wider than the analog budget, so the case is never squashed square.
        XCTAssertEqual(DockLayout.clockTileWidthFactor(zoom: 2.5, face: .lcd), 3.455, accuracy: 0.001)
        // The case always fits at full aspect: 1.35 × zoom ≤ factor.
        for zoom in stride(from: 1.0, through: 2.5, by: 0.1) {
            XCTAssertGreaterThanOrEqual(DockLayout.clockTileWidthFactor(zoom: CGFloat(zoom), face: .lcd),
                                        CGFloat(1.35 * zoom))
        }
        // Analog faces are unchanged by the face-aware overload.
        XCTAssertEqual(DockLayout.clockTileWidthFactor(zoom: 2.5, face: .memphis),
                       DockLayout.clockTileWidthFactor(zoom: 2.5), accuracy: 0.001)
    }

    func testWidestTileFactorUsesClockOverride() {
        // Now-playing (2.4×) beats a resting clock…
        XCTAssertEqual(DockLayout.widestTileFactor(kinds: [.application, .clock, .nowPlaying],
                                                   clockWidthFactor: 1.6), 2.4, accuracy: 0.001)
        // …but a fully zoomed clock beats now-playing.
        XCTAssertEqual(DockLayout.widestTileFactor(kinds: [.application, .clock, .nowPlaying],
                                                   clockWidthFactor: 2.5), 2.5, accuracy: 0.001)
        XCTAssertEqual(DockLayout.widestTileFactor(kinds: [], clockWidthFactor: 1.6), 1, accuracy: 0.001)
    }

    func testMagnificationAlongExtraScalesWithWidestTile() {
        // Square tiles: the old (mag − 1) × icon budget.
        XCTAssertEqual(DockLayout.magnificationAlongExtra(iconSize: 52, magnification: 1.5, widestFactor: 1),
                       26, accuracy: 0.001)
        // Wide tiles need proportionally more end-room.
        XCTAssertEqual(DockLayout.magnificationAlongExtra(iconSize: 52, magnification: 1.5, widestFactor: 2.4),
                       62.4, accuracy: 0.001)
        // Magnification off → none.
        XCTAssertEqual(DockLayout.magnificationAlongExtra(iconSize: 52, magnification: 1, widestFactor: 2.4),
                       0, accuracy: 0.001)
    }

    func testContentSizeUsesClockWidthFactor() {
        let resting = DockLayout.contentSize(tiles: [.clock], iconSize: 50, spacing: 8,
                                             padding: 10, edge: .bottom)
        let zoomed = DockLayout.contentSize(tiles: [.clock], iconSize: 50, spacing: 8,
                                            padding: 10, edge: .bottom, clockWidthFactor: 2.0)
        XCTAssertEqual(resting.width, 100, accuracy: 0.001)   // 1.6 × 50 + 20
        XCTAssertEqual(zoomed.width, 120, accuracy: 0.001)    // 2.0 × 50 + 20
        // Vertical docks ignore the widened factor (zoom is off there); the
        // across dimension stays the resting clock width.
        let vertical = DockLayout.contentSize(tiles: [.clock], iconSize: 50, spacing: 8,
                                              padding: 10, edge: .left, clockWidthFactor: 2.0)
        XCTAssertEqual(vertical.width, 50 * 1.6 + 20, accuracy: 0.001)
    }
}
