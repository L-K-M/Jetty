import XCTest
@testable import Jetty

final class RunningAppsFilterTests: XCTestCase {

    private func app(_ name: String, _ bundleID: String?, launched: TimeInterval?, pid: pid_t) -> RunningAppInfo {
        RunningAppInfo(bundleIdentifier: bundleID, name: name, isActive: false, pid: pid,
                       launchDate: launched.map { Date(timeIntervalSinceReferenceDate: $0) })
    }

    func testExcludedAppsAreDropped() {
        let running = [app("Mail", "com.apple.mail", launched: 1, pid: 1),
                       app("Music", "com.apple.Music", launched: 2, pid: 2),
                       app("Tool", nil, launched: 3, pid: 3)]
        let filter = RunningAppsFilter(excludedBundleIDs: ["com.apple.Music"], order: .launched)
        // An app without a bundle id can't be excluded, so it always stays.
        XCTAssertEqual(filter.apply(to: running).map(\.name), ["Mail", "Tool"])
    }

    func testOrderOpenedSortsByLaunchDateKeepingUndatedAppsLast() {
        let running = [app("Undated", "a.undated", launched: nil, pid: 1),
                       app("Later", "a.later", launched: 20, pid: 2),
                       app("Earlier", "a.earlier", launched: 10, pid: 3),
                       app("Same time", "a.same", launched: 20, pid: 4)]
        // Apps that tie (or have no date) keep the order macOS listed them in.
        XCTAssertEqual(RunningAppsFilter(order: .launched).apply(to: running).map(\.name),
                       ["Earlier", "Later", "Same time", "Undated"])
    }

    func testNameOrderSortsLikeFinder() {
        let running = [app("Zed", "z", launched: 1, pid: 1),
                       app("app 10", "a10", launched: 2, pid: 2),
                       app("App 2", "a2", launched: 3, pid: 3)]
        // Case-insensitive, and numbers compare by value.
        XCTAssertEqual(RunningAppsFilter(order: .name).apply(to: running).map(\.name),
                       ["App 2", "app 10", "Zed"])
    }
}
