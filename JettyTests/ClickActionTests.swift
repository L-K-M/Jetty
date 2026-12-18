import XCTest
@testable import Jetty

/// The pure click rules: which slot a modifier combination picks, and what each
/// app action does for a running, hidden or closed app.
final class ClickActionTests: XCTestCase {

    // MARK: Slots

    func testAppSlotFollowsModifierPrecedence() {
        let cases: [(ClickModifiers, AppClickSlot)] = [
            ([], .click),
            ([.option], .optionClick),
            ([.shift], .shiftClick),
            ([.command], .commandClick),
            ([.option, .command], .optionCommandClick),
            // ⌘ outranks ⇧, ⌥ outranks ⇧, and ⌥⌘ wins over everything.
            ([.shift, .command], .commandClick),
            ([.option, .shift], .optionClick),
            ([.option, .shift, .command], .optionCommandClick),
        ]
        for (modifiers, expected) in cases {
            XCTAssertEqual(AppClickSlot(modifiers), expected, "modifiers \(modifiers.rawValue)")
        }
    }

    func testFolderSlotTreatsOptionAsAPlainClick() {
        let cases: [(ClickModifiers, FolderClickSlot)] = [
            ([], .click),
            ([.option], .click),
            ([.shift], .shiftClick),
            ([.option, .shift], .shiftClick),
            ([.command], .commandClick),
            ([.shift, .command], .commandClick),
            ([.option, .command], .commandClick),
        ]
        for (modifiers, expected) in cases {
            XCTAssertEqual(FolderClickSlot(modifiers), expected, "modifiers \(modifiers.rawValue)")
        }
    }

    func testLabelsAreUnique() {
        XCTAssertEqual(Set(AppClickAction.allCases.map(\.label)).count, AppClickAction.allCases.count)
        XCTAssertEqual(Set(FolderClickAction.allCases.map(\.label)).count, FolderClickAction.allCases.count)
        XCTAssertEqual(Set(AppClickSlot.allCases.map(\.label)).count, AppClickSlot.allCases.count)
        XCTAssertEqual(Set(FolderClickSlot.allCases.map(\.label)).count, FolderClickSlot.allCases.count)
    }

    // MARK: Running apps

    func testRunningAppPlans() {
        let expected: [AppClickAction: AppClickPlan] = [
            .showAllWindows: AppClickPlan(primary: .activate(allWindows: true)),
            .showFrontWindow: AppClickPlan(primary: .activate(allWindows: false)),
            .reopen: AppClickPlan(primary: .reopen(allWindows: false)),
            .reopenAndShowAllWindows: AppClickPlan(primary: .reopen(allWindows: true)),
            .hide: AppClickPlan(primary: .hide),
            .hidePrevious: AppClickPlan(primary: .activate(allWindows: true), hiding: .previous),
            .hideOthers: AppClickPlan(primary: .activate(allWindows: true), hiding: .others),
            .showInFinder: AppClickPlan(primary: .showInFinder),
            .quit: AppClickPlan(primary: .quit),
        ]
        XCTAssertEqual(expected.count, AppClickAction.allCases.count, "every action needs an expectation")
        for action in AppClickAction.allCases {
            XCTAssertEqual(action.plan(isRunning: true, isHidden: false), expected[action], "\(action)")
        }
    }

    func testHideShowsAnAppThatIsAlreadyHidden() {
        XCTAssertEqual(AppClickAction.hide.plan(isRunning: true, isHidden: true),
                       AppClickPlan(primary: .activate(allWindows: true)))
    }

    func testOtherActionsIgnoreWhetherTheAppIsHidden() {
        for action in AppClickAction.allCases where action != .hide {
            XCTAssertEqual(action.plan(isRunning: true, isHidden: true),
                           action.plan(isRunning: true, isHidden: false), "\(action)")
        }
    }

    // MARK: Apps that aren't running

    func testClosedAppOpensForEveryActionButShowInFinderAndQuit() {
        for action in AppClickAction.allCases {
            let primary = action.plan(isRunning: false, isHidden: false).primary
            switch action {
            case .showInFinder: XCTAssertEqual(primary, .showInFinder)
            case .quit: XCTAssertEqual(primary, .nothing, "Quit must never start the app")
            default: XCTAssertEqual(primary, .launch, "\(action)")
            }
        }
    }

    func testHidingStillAppliesWhenTheAppLaunches() {
        XCTAssertEqual(AppClickAction.hidePrevious.plan(isRunning: false, isHidden: false).hiding, .previous)
        XCTAssertEqual(AppClickAction.hideOthers.plan(isRunning: false, isHidden: false).hiding, .others)
        XCTAssertEqual(AppClickAction.showAllWindows.plan(isRunning: false, isHidden: false).hiding, .none)
    }

    // MARK: Recents

    func testOnlyClicksThatBringTheAppForwardCountAsRecent() {
        XCTAssertTrue(AppClickPlan(primary: .launch).bringsAppForward)
        XCTAssertTrue(AppClickPlan(primary: .activate(allWindows: false)).bringsAppForward)
        XCTAssertTrue(AppClickPlan(primary: .reopen(allWindows: true)).bringsAppForward)
        XCTAssertFalse(AppClickPlan(primary: .hide).bringsAppForward)
        XCTAssertFalse(AppClickPlan(primary: .quit).bringsAppForward)
        XCTAssertFalse(AppClickPlan(primary: .showInFinder).bringsAppForward)
        XCTAssertFalse(AppClickPlan(primary: .nothing).bringsAppForward)
    }
}
