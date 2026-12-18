import XCTest
@testable import Jetty

final class ReservedSpaceTests: XCTestCase {

    // A 1512×982 laptop screen with a 24-point menu bar, and a second display to its
    // right, in AppKit coordinates.
    private let frame = CGRect(x: 0, y: 0, width: 1512, height: 982)
    private let other = CGRect(x: 1512, y: 0, width: 2560, height: 1440)

    private func display(_ id: String, _ frame: CGRect, bottom: CGFloat = 0, left: CGFloat = 0,
                         right: CGFloat = 0, menuBar: CGFloat = 24) -> ReservedSpace.Display {
        let visible = CGRect(x: frame.minX + left, y: frame.minY + bottom,
                             width: frame.width - left - right, height: frame.height - bottom - menuBar)
        return ReservedSpace.Display(id: id, frame: frame, visibleFrame: visible)
    }

    func testOrientationFollowsTheDockEdgeExceptTheTop() {
        XCTAssertEqual(DockOrientation(edge: .bottom), .bottom)
        XCTAssertEqual(DockOrientation(edge: .left), .left)
        XCTAssertEqual(DockOrientation(edge: .right), .right)
        XCTAssertNil(DockOrientation(edge: .top))
        for orientation in DockOrientation.allCases {
            XCTAssertEqual(DockOrientation(edge: orientation.edge), orientation)
        }
    }

    func testFindsTheDisplayWithTheShownDock() {
        let laptop = display("laptop", frame, bottom: 4)       // auto-hidden sliver
        let studio = display("studio", other, bottom: 70)      // shown Dock
        XCTAssertEqual(ReservedSpace.dockDisplay(among: [laptop, studio], orientation: .bottom), studio)
        XCTAssertEqual(ReservedSpace.inset(of: studio, on: .bottom), 70)
    }

    func testASliverOrNoInsetIsNoShownDock() {
        let laptop = display("laptop", frame, bottom: 4)
        XCTAssertNil(ReservedSpace.dockDisplay(among: [laptop], orientation: .bottom))
        XCTAssertNil(ReservedSpace.dockDisplay(among: [], orientation: .bottom))
        // A Dock shown on the left doesn't count for a bottom orientation.
        let left = display("laptop", frame, left: 70)
        XCTAssertNil(ReservedSpace.dockDisplay(among: [left], orientation: .bottom))
        XCTAssertEqual(ReservedSpace.dockDisplay(among: [left], orientation: .left), left)
    }

    func testTheMenuBarIsNeverTheDock() {
        XCTAssertEqual(ReservedSpace.inset(of: display("laptop", frame), on: .top), 0)
    }

    func testTheBottomStripSpansTheWholeWidth() {
        let laptop = display("laptop", frame, bottom: 70)
        XCTAssertEqual(ReservedSpace.strip(of: laptop, edge: .bottom), CGRect(x: 0, y: 0, width: 1512, height: 70))
        XCTAssertEqual(ReservedSpace.layoutFrame(of: laptop, edge: .bottom),
                       CGRect(x: 0, y: 0, width: 1512, height: 958))
    }

    func testSideStripsStopBelowTheMenuBar() {
        let left = display("studio", other, left: 80)
        XCTAssertEqual(ReservedSpace.strip(of: left, edge: .left), CGRect(x: 1512, y: 0, width: 80, height: 1416))
        XCTAssertEqual(ReservedSpace.layoutFrame(of: left, edge: .left),
                       CGRect(x: 1512, y: 0, width: 2560, height: 1416))

        let right = display("studio", other, right: 80)
        XCTAssertEqual(ReservedSpace.strip(of: right, edge: .right), CGRect(x: 3992, y: 0, width: 80, height: 1416))
        XCTAssertEqual(ReservedSpace.layoutFrame(of: right, edge: .right),
                       CGRect(x: 1512, y: 0, width: 2560, height: 1416))
    }

    func testTileSizeFollowsTheIconSizeWithinTheDocksRange() {
        XCTAssertEqual(ReservedSpace.tileSize(forIconSize: 52), 52)
        XCTAssertEqual(ReservedSpace.tileSize(forIconSize: 47.6), 48)
        XCTAssertEqual(ReservedSpace.tileSize(forIconSize: 8), 16)
        XCTAssertEqual(ReservedSpace.tileSize(forIconSize: 200), 128)
        XCTAssertEqual(ReservedSpace.tileSize(forIconSize: .nan), 16)
    }
}
