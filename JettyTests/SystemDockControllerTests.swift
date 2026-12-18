import XCTest
@testable import Jetty

/// Runs the hide, Reserve space and restore logic against scratch defaults domains,
/// with the Dock restart counted instead of performed.
final class SystemDockControllerTests: XCTestCase {

    private var suiteNames: [String] = []
    private var restarts = 0

    override func tearDown() {
        suiteNames.forEach { UserDefaults.standard.removePersistentDomain(forName: $0) }
        suiteNames.removeAll()
        super.tearDown()
    }

    private func scratchDefaults() -> UserDefaults {
        let name = "JettyTests.SystemDock.\(UUID().uuidString)"
        suiteNames.append(name)
        return UserDefaults(suiteName: name)!
    }

    private func controller(dock: UserDefaults, ours: UserDefaults) -> SystemDockController {
        SystemDockController(ourDefaults: ours, dockDefaults: dock, restartDock: { [unowned self] in
            self.restarts += 1
        })
    }

    func testHidingCapturesAndRestoresTheUsersSettings() {
        let dock = scratchDefaults(), ours = scratchDefaults()
        dock.set(false, forKey: "autohide")
        dock.set(0.5, forKey: "autohide-delay")
        let systemDock = controller(dock: dock, ours: ours)

        systemDock.hideSystemDock()
        XCTAssertTrue(dock.bool(forKey: "autohide"))
        XCTAssertEqual(dock.double(forKey: "autohide-delay"), 1000)
        XCTAssertTrue(systemDock.isManaging)
        XCTAssertEqual(restarts, 1)

        systemDock.reassertIfManaging()
        XCTAssertEqual(restarts, 1, "no drift, no restart")

        systemDock.restoreSystemDock()
        XCTAssertFalse(dock.bool(forKey: "autohide"))
        XCTAssertEqual(dock.double(forKey: "autohide-delay"), 0.5)
        XCTAssertNil(dock.object(forKey: "autohide-time-modifier"))
        XCTAssertFalse(systemDock.isManaging)
        XCTAssertEqual(restarts, 2)
    }

    func testReservingShowsTheDockOnTheEdgeAndRestoreBringsBackTheUsersLayout() {
        let dock = scratchDefaults(), ours = scratchDefaults()
        dock.set(true, forKey: "autohide")
        dock.set("left", forKey: "orientation")
        dock.set(64.0, forKey: "tilesize")
        dock.set(true, forKey: "magnification")
        let systemDock = controller(dock: dock, ours: ours)

        systemDock.manage(.reserving(.bottom, tileSize: 52))
        XCTAssertFalse(dock.bool(forKey: "autohide"))
        XCTAssertEqual(dock.string(forKey: "orientation"), "bottom")
        XCTAssertEqual(dock.double(forKey: "tilesize"), 52)
        XCTAssertFalse(dock.bool(forKey: "magnification"))
        XCTAssertEqual(systemDock.mode, .reserving(.bottom, tileSize: 52))
        XCTAssertEqual(restarts, 1)

        systemDock.manage(.reserving(.bottom, tileSize: 52))
        XCTAssertEqual(restarts, 1, "already in place, no restart")

        systemDock.restoreSystemDock()
        XCTAssertTrue(dock.bool(forKey: "autohide"))
        XCTAssertEqual(dock.string(forKey: "orientation"), "left")
        XCTAssertEqual(dock.double(forKey: "tilesize"), 64)
        XCTAssertTrue(dock.bool(forKey: "magnification"))
        XCTAssertEqual(systemDock.mode, .hidden)
        XCTAssertEqual(restarts, 2)
    }

    func testTurningReserveSpaceOffHidesTheDockAndRemovesKeysTheUserNeverSet() {
        let dock = scratchDefaults(), ours = scratchDefaults()
        let systemDock = controller(dock: dock, ours: ours)

        systemDock.manage(.reserving(.right, tileSize: 40))
        XCTAssertEqual(dock.string(forKey: "orientation"), "right")

        systemDock.manage(.hidden)
        XCTAssertNil(dock.object(forKey: "orientation"))
        XCTAssertNil(dock.object(forKey: "tilesize"))
        XCTAssertNil(dock.object(forKey: "magnification"))
        XCTAssertTrue(dock.bool(forKey: "autohide"))
        XCTAssertEqual(dock.double(forKey: "autohide-delay"), 1000)
        XCTAssertEqual(restarts, 2)

        systemDock.manage(.hidden)
        XCTAssertEqual(restarts, 2, "nothing left to change")
    }

    func testReassertRepairsADriftedReservation() {
        let dock = scratchDefaults(), ours = scratchDefaults()
        let systemDock = controller(dock: dock, ours: ours)
        systemDock.manage(.reserving(.bottom, tileSize: 48))

        dock.set(true, forKey: "autohide")   // macOS turned auto-hide back on
        systemDock.reassertIfManaging()
        XCTAssertFalse(dock.bool(forKey: "autohide"))
        XCTAssertEqual(restarts, 2)
    }

    func testALaterLaunchRestoresTheLayoutCapturedBefore() {
        let dock = scratchDefaults(), ours = scratchDefaults()
        dock.set("left", forKey: "orientation")
        controller(dock: dock, ours: ours).manage(.reserving(.bottom, tileSize: 48))

        // A new instance (after a crash or relaunch) still knows the user's layout.
        let relaunched = controller(dock: dock, ours: ours)
        XCTAssertTrue(relaunched.isManaging)
        relaunched.restoreSystemDock()
        XCTAssertEqual(dock.string(forKey: "orientation"), "left")
        XCTAssertNil(dock.object(forKey: "tilesize"))
    }

    func testALaunchAfterACrashDuringReserveSpaceHidesTheDockInTheUsersLayout() {
        let dock = scratchDefaults(), ours = scratchDefaults()
        dock.set("left", forKey: "orientation")
        controller(dock: dock, ours: ours).manage(.reserving(.bottom, tileSize: 48))

        // The crashed instance restored nothing; the next launch wants the Dock hidden.
        let relaunched = controller(dock: dock, ours: ours)
        relaunched.manage(.hidden)
        XCTAssertTrue(dock.bool(forKey: "autohide"))
        XCTAssertEqual(dock.string(forKey: "orientation"), "left")
        XCTAssertNil(dock.object(forKey: "tilesize"))
        XCTAssertEqual(relaunched.mode, .hidden)
    }

    func testMovingAReservationKeepsTheLayoutCapturedFirst() {
        let dock = scratchDefaults(), ours = scratchDefaults()
        dock.set("left", forKey: "orientation")
        dock.set(64.0, forKey: "tilesize")
        let systemDock = controller(dock: dock, ours: ours)
        systemDock.manage(.reserving(.bottom, tileSize: 48))
        systemDock.manage(.reserving(.right, tileSize: 40))
        XCTAssertEqual(dock.string(forKey: "orientation"), "right")

        systemDock.restoreSystemDock()
        XCTAssertEqual(dock.string(forKey: "orientation"), "left")
        XCTAssertEqual(dock.double(forKey: "tilesize"), 64)
    }

    func testReserveSpaceSetsTheLongRevealDelayWhicheverModeCameFirst() {
        // Moot while the Dock is shown, but macOS still hides it over full-screen apps,
        // so the delay mustn't depend on whether Jetty Prime hid the Dock first.
        let dock = scratchDefaults(), ours = scratchDefaults()
        dock.set(0.2, forKey: "autohide-delay")
        let systemDock = controller(dock: dock, ours: ours)
        systemDock.manage(.reserving(.bottom, tileSize: 48))
        XCTAssertEqual(dock.double(forKey: "autohide-delay"), 1000)

        systemDock.restoreSystemDock()
        XCTAssertEqual(dock.double(forKey: "autohide-delay"), 0.2)
    }

    func testRestoringWithoutHidingLeavesTheDockAlone() {
        let dock = scratchDefaults(), ours = scratchDefaults()
        dock.set(true, forKey: "autohide")
        controller(dock: dock, ours: ours).restoreSystemDock()
        XCTAssertTrue(dock.bool(forKey: "autohide"))
        XCTAssertEqual(restarts, 0)
    }
}
