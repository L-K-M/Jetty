import XCTest
@testable import Jetty

final class SystemDockStepTests: XCTestCase {

    private let bottom = SystemDockMode.reserving(.bottom, tileSize: 48)

    private func step(_ occasion: SystemDockStep.Occasion, wants: Bool = true, desired: SystemDockMode,
                      isManaging: Bool = true, current: SystemDockMode) -> SystemDockStep {
        SystemDockStep.next(occasion: occasion, wantsManagement: wants, desired: desired,
                            isManaging: isManaging, current: current)
    }

    func testReapplyingPutsTheDockInTheWantedModeEvenIfItShouldAlreadyBe() {
        // A launch after a crash during Reserve space finds the macOS Dock shown in
        // Jetty Prime's layout, while the fresh controller believes it's hidden; macOS
        // can also reset auto-hide. Either way the mode must be applied again.
        XCTAssertEqual(step(.reapply, desired: .hidden, current: .hidden), .manage(.hidden))
        XCTAssertEqual(step(.reapply, desired: bottom, current: bottom), .manage(bottom))
    }

    func testReapplyingReserveSpaceDoesntWait() {
        XCTAssertEqual(step(.reapply, desired: bottom, isManaging: false, current: .hidden), .manage(bottom))
    }

    func testASettingsChangeKeepsAModeAlreadyInPlace() {
        XCTAssertEqual(step(.settingsChange, desired: bottom, current: bottom), .keep)
        XCTAssertEqual(step(.settingsChange, desired: .hidden, current: .hidden), .keep)
    }

    func testSwitchingToReserveSpaceWaitsForTheSliderToSettle() {
        XCTAssertEqual(step(.settingsChange, desired: bottom, current: .hidden), .manageAfterPause(bottom))
        let left = SystemDockMode.reserving(.left, tileSize: 48)
        XCTAssertEqual(step(.settingsChange, desired: left, current: bottom), .manageAfterPause(left))
    }

    func testLeavingReserveSpaceHidesTheDockAtOnce() {
        XCTAssertEqual(step(.settingsChange, desired: .hidden, current: bottom), .manage(.hidden))
    }

    func testTurningManagementOffRestoresOnlyWhatWasManaged() {
        for occasion in [SystemDockStep.Occasion.reapply, .settingsChange] {
            XCTAssertEqual(step(occasion, wants: false, desired: .hidden, current: .hidden), .restore)
            XCTAssertEqual(step(occasion, wants: false, desired: .hidden, isManaging: false, current: .hidden), .keep)
        }
    }
}
