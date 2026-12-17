import XCTest
@testable import Jetty

final class SpringLoadingTests: XCTestCase {

    private var suiteName = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "SpringLoadingTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        super.tearDown()
    }

    func testOnWithTheFallbackDelayUntilTheUserChangesIt() {
        XCTAssertEqual(SpringLoading.delay(in: defaults), SpringLoading.fallbackDelay)
    }

    func testTurnedOffInSystemSettings() {
        defaults.set(false, forKey: SpringLoading.enabledKey)
        defaults.set(0.2, forKey: SpringLoading.delayKey)
        XCTAssertNil(SpringLoading.delay(in: defaults))
    }

    func testUsesTheUsersDelay() {
        defaults.set(true, forKey: SpringLoading.enabledKey)
        defaults.set(Float(0.25), forKey: SpringLoading.delayKey)   // stored as a float
        XCTAssertEqual(SpringLoading.delay(in: defaults) ?? -1, 0.25, accuracy: 0.0001)
    }

    func testOutOfRangeDelaysAreClamped() {
        defaults.set(-1.0, forKey: SpringLoading.delayKey)
        XCTAssertEqual(SpringLoading.delay(in: defaults), 0)
        defaults.set(600.0, forKey: SpringLoading.delayKey)
        XCTAssertEqual(SpringLoading.delay(in: defaults), SpringLoading.maximumDelay)
    }
}
