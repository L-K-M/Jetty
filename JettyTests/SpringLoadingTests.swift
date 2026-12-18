import XCTest
@testable import Jetty

final class SpringLoadingTests: XCTestCase {

    // The setting's meaning is tested on the pure function: on macOS every defaults
    // suite also searches the global domain, so a "never set" staged in a suite would
    // pick up the test Mac's own spring-loading setting.

    func testOnWithTheFallbackDelayUntilTheUserChangesIt() {
        XCTAssertEqual(SpringLoading.delay(enabled: nil, storedDelay: nil), SpringLoading.fallbackDelay)
        XCTAssertEqual(SpringLoading.delay(enabled: true, storedDelay: nil), SpringLoading.fallbackDelay)
    }

    func testTurnedOffInSystemSettings() {
        XCTAssertNil(SpringLoading.delay(enabled: false, storedDelay: 0.2))
    }

    func testOutOfRangeDelaysAreClamped() {
        XCTAssertEqual(SpringLoading.delay(enabled: nil, storedDelay: -1), 0)
        XCTAssertEqual(SpringLoading.delay(enabled: nil, storedDelay: 600), SpringLoading.maximumDelay)
        XCTAssertEqual(SpringLoading.delay(enabled: nil, storedDelay: .infinity), SpringLoading.fallbackDelay)
    }

    /// Reading the setting: both keys are set in the suite's own domain, which is
    /// searched before the global one, so the Mac's setting can't leak in.
    func testReadsTheUsersSettingFromDefaults() {
        let suiteName = "SpringLoadingTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set(true, forKey: SpringLoading.enabledKey)
        defaults.set(Float(0.25), forKey: SpringLoading.delayKey)   // stored as a float
        XCTAssertEqual(SpringLoading.delay(in: defaults) ?? -1, 0.25, accuracy: 0.0001)

        defaults.set(false, forKey: SpringLoading.enabledKey)
        XCTAssertNil(SpringLoading.delay(in: defaults))
    }
}
