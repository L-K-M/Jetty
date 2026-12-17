import XCTest
@testable import Jetty

final class GameModeHeuristicTests: XCTestCase {

    private let display = CGRect(x: 0, y: 0, width: 1512, height: 982)
    private let second = CGRect(x: 1512, y: 0, width: 2560, height: 1440)

    func testRecognizesTheGameCategoryAndItsSubcategories() {
        XCTAssertTrue(GameModeHeuristic.isGameCategory("public.app-category.games"))
        XCTAssertTrue(GameModeHeuristic.isGameCategory("public.app-category.action-games"))
        XCTAssertTrue(GameModeHeuristic.isGameCategory("public.app-category.role-playing-games"))
        XCTAssertTrue(GameModeHeuristic.isGameCategory("Public.App-Category.Puzzle-Games"))
    }

    func testOtherCategoriesAreNotGames() {
        XCTAssertFalse(GameModeHeuristic.isGameCategory(nil))
        XCTAssertFalse(GameModeHeuristic.isGameCategory(""))
        XCTAssertFalse(GameModeHeuristic.isGameCategory("public.app-category.productivity"))
        XCTAssertFalse(GameModeHeuristic.isGameCategory("public.app-category.entertainment"))
        XCTAssertFalse(GameModeHeuristic.isGameCategory("games"))
        XCTAssertFalse(GameModeHeuristic.isGameCategory("public.app-category.gamesx"))
    }

    func testAGameFillingADisplayIsGameMode() {
        XCTAssertTrue(GameModeHeuristic.isGameMode(category: "public.app-category.games", supportsGameMode: nil,
                                                   windowFrames: [display], displayFrames: [display, second]))
        XCTAssertTrue(GameModeHeuristic.isGameMode(category: "public.app-category.games", supportsGameMode: true,
                                                   windowFrames: [second], displayFrames: [display, second]))
    }

    func testAWindowedGameIsNotGameMode() {
        let window = CGRect(x: 100, y: 100, width: 1280, height: 720)
        XCTAssertFalse(GameModeHeuristic.isGameMode(category: "public.app-category.games", supportsGameMode: nil,
                                                    windowFrames: [window], displayFrames: [display]))
    }

    func testAFullScreenAppThatIsNotAGameIsNotGameMode() {
        XCTAssertFalse(GameModeHeuristic.isGameMode(category: "public.app-category.video", supportsGameMode: nil,
                                                    windowFrames: [display], displayFrames: [display]))
    }

    func testAGameThatOptsOutIsNotGameMode() {
        XCTAssertFalse(GameModeHeuristic.isGameMode(category: "public.app-category.games", supportsGameMode: false,
                                                    windowFrames: [display], displayFrames: [display]))
    }

    func testCoveringAllowsAPointOfRounding() {
        let nearlyFull = CGRect(x: 0.5, y: 0, width: 1511.5, height: 982)
        XCTAssertTrue(GameModeHeuristic.covers(nearlyFull, display: display))
        let short = CGRect(x: 0, y: 0, width: 1512, height: 900)
        XCTAssertFalse(GameModeHeuristic.covers(short, display: display))
        XCTAssertFalse(GameModeHeuristic.covers(display, display: .zero))
    }
}
