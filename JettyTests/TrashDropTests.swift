import XCTest
@testable import Jetty

final class TrashDropTests: XCTestCase {

    private let file = URL(fileURLWithPath: "/Users/me/Desktop/notes.txt")
    private let stick = URL(fileURLWithPath: "/Volumes/STICK", isDirectory: true)
    private let share = URL(fileURLWithPath: "/Volumes/Projects", isDirectory: true)
    private let startup = URL(fileURLWithPath: "/", isDirectory: true)

    private func kind(_ url: URL) -> TrashDrop.Kind {
        switch url {
        case stick: return .volume(ejectsDisk: true)
        case share: return .volume(ejectsDisk: false)
        case startup: return .startupVolume
        default: return .item
        }
    }

    func testFilesGoToTheTrash() {
        let plan = TrashDrop.plan(for: [file], kind: kind)
        XCTAssertEqual(plan, TrashDrop.Plan(trash: [file], eject: [], refused: false))
    }

    func testVolumesAreEjectedNotTrashed() {
        let plan = TrashDrop.plan(for: [stick, file, share], kind: kind)
        XCTAssertEqual(plan.trash, [file])
        XCTAssertEqual(plan.eject, [TrashDrop.Ejection(url: stick, ejectsDisk: true),
                                    TrashDrop.Ejection(url: share, ejectsDisk: false)])
        XCTAssertFalse(plan.refused)
    }

    func testTheStartupVolumeIsNeverTrashedOrEjected() {
        let plan = TrashDrop.plan(for: [startup, file], kind: kind)
        XCTAssertEqual(plan.trash, [file])
        XCTAssertTrue(plan.eject.isEmpty)
        XCTAssertTrue(plan.refused)
    }
}
