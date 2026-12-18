import XCTest
@testable import Jetty

final class PreferencesTests: XCTestCase {

    private func freshDefaults() -> UserDefaults {
        let suite = "JettyTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        // Clean up after the test too, so runs don't leave an orphaned
        // JettyTests-<UUID>.plist behind per call (FAB-T1).
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    func testDefaultsApplied() {
        let prefs = Preferences(defaults: freshDefaults())
        XCTAssertEqual(prefs.material, Preferences.Default.material)
        XCTAssertEqual(prefs.edge, .bottom)
        XCTAssertEqual(prefs.iconSize, Preferences.Default.iconSize, accuracy: 0.001)
    }

    func testClampsCorruptStoredValuesOnLoad() {
        let defaults = freshDefaults()
        defaults.set(9999.0, forKey: "iconSize")
        defaults.set(-3.0, forKey: "backgroundOpacity")
        defaults.set(500.0, forKey: "magnification")
        let prefs = Preferences(defaults: defaults)
        XCTAssertEqual(prefs.iconSize, 128, accuracy: 0.001)
        XCTAssertEqual(prefs.backgroundOpacity, 0, accuracy: 0.001)
        XCTAssertEqual(prefs.magnification, 2.5, accuracy: 0.001)
    }

    func testEnumPersistenceRoundTrips() {
        let defaults = freshDefaults()
        let a = Preferences(defaults: defaults)
        a.edge = .right
        a.alignment = .trailing
        a.material = .gradient
        a.indicatorStyle = .bar
        let b = Preferences(defaults: defaults)
        XCTAssertEqual(b.edge, .right)
        XCTAssertEqual(b.alignment, .trailing)
        XCTAssertEqual(b.material, .gradient)
        XCTAssertEqual(b.indicatorStyle, .bar)
    }

    func testApplyPresetUpdatesAppearance() {
        let prefs = Preferences(defaults: freshDefaults())
        let preset = AppearancePreset.builtIns.first { $0.name == "Graphite" }!
        prefs.apply(preset)
        XCTAssertEqual(prefs.material, .solid)
        XCTAssertEqual(prefs.indicatorStyle, .bar)
    }

    func testCaptureThenApplyIsStable() {
        let prefs = Preferences(defaults: freshDefaults())
        prefs.iconSize = 70
        prefs.tintHex = "#112233"
        let captured = prefs.currentAppearancePreset(name: "X")
        let other = Preferences(defaults: freshDefaults())
        other.apply(captured)
        XCTAssertEqual(other.iconSize, 70, accuracy: 0.001)
        XCTAssertEqual(other.tintHex, "#112233")
    }

    func testCaptureThenApplyRestoresWidgetAppearance() {
        let prefs = Preferences(defaults: freshDefaults())
        prefs.clockFace = .jelly
        prefs.clockFaceZoom = 2.2
        prefs.systemMonitorStyle = .scope
        prefs.systemMonitorShowNetwork = false

        let captured = prefs.currentAppearancePreset(name: "Widgets")
        let other = Preferences(defaults: freshDefaults())
        other.apply(captured)

        XCTAssertEqual(other.clockFace, .jelly)
        XCTAssertEqual(other.clockFaceZoom, 2.2, accuracy: 0.001)
        XCTAssertEqual(other.systemMonitorStyle, .scope)
        XCTAssertFalse(other.systemMonitorShowNetwork)
    }

    func testLegacyPresetLeavesWidgetAppearanceUnchanged() throws {
        let legacy = Data(##"{ "material": "solid", "tintHex": "#112233" }"##.utf8)
        let preset = try XCTUnwrap(AppearancePreset.decode(from: legacy))
        let prefs = Preferences(defaults: freshDefaults())
        prefs.clockFace = .memphis
        prefs.clockFaceZoom = 1.8
        prefs.systemMonitorStyle = .gauges
        prefs.systemMonitorShowNetwork = false

        prefs.apply(preset)

        XCTAssertEqual(prefs.clockFace, .memphis)
        XCTAssertEqual(prefs.clockFaceZoom, 1.8, accuracy: 0.001)
        XCTAssertEqual(prefs.systemMonitorStyle, .gauges)
        XCTAssertFalse(prefs.systemMonitorShowNetwork)
    }

    func testImportedClockZoomIsClampedWhenApplied() throws {
        let json = Data(#"{ "clockFaceZoom": 99 }"#.utf8)
        let preset = try XCTUnwrap(AppearancePreset.decode(from: json))
        let prefs = Preferences(defaults: freshDefaults())
        prefs.apply(preset)
        XCTAssertEqual(prefs.clockFaceZoom, 2.5, accuracy: 0.001)
    }

    func testClockFaceDefaultsToDigitalAndRoundTrips() {
        let defaults = freshDefaults()
        let a = Preferences(defaults: defaults)
        XCTAssertEqual(a.clockFace, .digital)
        a.clockFace = .memphis
        let b = Preferences(defaults: defaults)
        XCTAssertEqual(b.clockFace, .memphis)
    }

    func testClockFaceMigratesFromLegacyAnalogToggle() {
        // An old install with "Analog face" on gets the matching classic dial…
        let defaults = freshDefaults()
        defaults.set(true, forKey: "clockAnalog")
        XCTAssertEqual(Preferences(defaults: defaults).clockFace, .classic)
        // …but a stored face style always wins over the legacy flag.
        defaults.set(ClockFaceStyle.face2000.rawValue, forKey: "clockFace")
        XCTAssertEqual(Preferences(defaults: defaults).clockFace, .face2000)
        // Legacy flag off (or absent) stays digital.
        let plain = freshDefaults()
        plain.set(false, forKey: "clockAnalog")
        XCTAssertEqual(Preferences(defaults: plain).clockFace, .digital)
    }

    func testRetiredSwissRawValueMapsToFace2000() {
        let defaults = freshDefaults()
        defaults.set("swiss", forKey: "clockFace")
        XCTAssertEqual(Preferences(defaults: defaults).clockFace, .face2000)
    }

    func testClockFaceZoomClampsAndRoundTrips() {
        let corrupt = freshDefaults()
        corrupt.set(9.0, forKey: "clockFaceZoom")
        XCTAssertEqual(Preferences(defaults: corrupt).clockFaceZoom, 2.5, accuracy: 0.001)
        corrupt.set(0.2, forKey: "clockFaceZoom")
        XCTAssertEqual(Preferences(defaults: corrupt).clockFaceZoom, 1.0, accuracy: 0.001)

        let defaults = freshDefaults()
        let a = Preferences(defaults: defaults)
        XCTAssertEqual(a.clockFaceZoom, 1.0, accuracy: 0.001)   // default: no zoom
        a.clockFaceZoom = 1.4
        XCTAssertEqual(Preferences(defaults: defaults).clockFaceZoom, 1.4, accuracy: 0.001)
    }

    func testDefaultAnchorReflectsPosition() {
        let prefs = Preferences(defaults: freshDefaults())
        prefs.edge = .top
        prefs.alignment = .leading
        let anchor = prefs.defaultAnchor(forDisplayUUID: "U")
        XCTAssertEqual(anchor.displayUUID, "U")
        XCTAssertEqual(anchor.edge, .top)
        XCTAssertEqual(anchor.alignment, .leading)
    }

    // MARK: Clicks

    func testClickDefaultsKeepJettyBehaviourAndFollowTheMacOSDock() {
        let prefs = Preferences(defaults: freshDefaults())
        // Plain, ⇧ and ⌘ clicks behave as they did before click actions existed.
        XCTAssertEqual(prefs[keyPath: AppClickSlot.click.preference], .showAllWindows)
        XCTAssertEqual(prefs[keyPath: AppClickSlot.shiftClick.preference], .showAllWindows)
        XCTAssertEqual(prefs[keyPath: AppClickSlot.commandClick.preference], .showInFinder)
        // ⌥ and ⌥⌘ match the macOS Dock.
        XCTAssertEqual(prefs[keyPath: AppClickSlot.optionClick.preference], .hidePrevious)
        XCTAssertEqual(prefs[keyPath: AppClickSlot.optionCommandClick.preference], .hideOthers)
        XCTAssertEqual(prefs[keyPath: FolderClickSlot.click.preference], .openInFinder)
        XCTAssertEqual(prefs[keyPath: FolderClickSlot.shiftClick.preference], .showContents)
        XCTAssertEqual(prefs[keyPath: FolderClickSlot.commandClick.preference], .showInFinder)
    }

    func testEachClickSlotPersistsItsOwnAction() {
        let defaults = freshDefaults()
        let a = Preferences(defaults: defaults)
        // A different non-default action per slot, so a slot wired to the wrong
        // property shows up.
        let appActions: [AppClickSlot: AppClickAction] = [
            .click: .quit,
            .optionClick: .hide,
            .shiftClick: .reopen,
            .commandClick: .showFrontWindow,
            .optionCommandClick: .reopenAndShowAllWindows,
        ]
        let folderActions: [FolderClickSlot: FolderClickAction] = [
            .click: .nothing,
            .shiftClick: .showInFinder,
            .commandClick: .showContents,
        ]
        XCTAssertEqual(appActions.count, AppClickSlot.allCases.count)
        XCTAssertEqual(folderActions.count, FolderClickSlot.allCases.count)
        for (slot, action) in appActions { a[keyPath: slot.preference] = action }
        for (slot, action) in folderActions { a[keyPath: slot.preference] = action }

        let b = Preferences(defaults: defaults)
        for (slot, action) in appActions { XCTAssertEqual(b[keyPath: slot.preference], action, "\(slot)") }
        for (slot, action) in folderActions { XCTAssertEqual(b[keyPath: slot.preference], action, "\(slot)") }
    }

    func testUnknownClickActionFallsBackToTheDefault() {
        let defaults = freshDefaults()
        defaults.set("launchRockets", forKey: "appClickAction")
        defaults.set("launchRockets", forKey: "folderShiftClickAction")
        let prefs = Preferences(defaults: defaults)
        XCTAssertEqual(prefs.appClickAction, Preferences.Default.appClickAction)
        XCTAssertEqual(prefs.folderShiftClickAction, Preferences.Default.folderShiftClickAction)
    }

    // MARK: Hidden and opening apps

    func testHiddenAndLaunchingDefaultsMatchTheMacOSDock() {
        let prefs = Preferences(defaults: freshDefaults())
        XCTAssertFalse(prefs.dimHiddenApps)
        XCTAssertTrue(prefs.bounceWhileLaunching)
    }

    func testHiddenAndLaunchingTogglesRoundTrip() {
        let defaults = freshDefaults()
        let a = Preferences(defaults: defaults)
        a.dimHiddenApps = true
        a.bounceWhileLaunching = false
        let b = Preferences(defaults: defaults)
        XCTAssertTrue(b.dimHiddenApps)
        XCTAssertFalse(b.bounceWhileLaunching)
    }

    // MARK: Dividers

    func testDividerLinesShowByDefaultAndCanBeHidden() {
        let defaults = freshDefaults()
        let a = Preferences(defaults: defaults)
        XCTAssertTrue(a.showDividerLines)
        a.showDividerLines = false
        XCTAssertFalse(Preferences(defaults: defaults).showDividerLines)
    }

    func testRunningAppsOrderAndExclusionsPersist() {
        let defaults = freshDefaults()
        let a = Preferences(defaults: defaults)
        XCTAssertEqual(a.runningAppsOrder, .launched)
        XCTAssertEqual(a.excludedRunningApps, [])
        a.runningAppsOrder = .name
        a.excludedRunningApps = ["com.apple.Music"]
        let b = Preferences(defaults: defaults)
        XCTAssertEqual(b.runningAppsOrder, .name)
        XCTAssertEqual(b.excludedRunningApps, ["com.apple.Music"])
    }

    func testMinimizedWindowsAreOffByDefaultAndPersist() {
        let defaults = freshDefaults()
        let a = Preferences(defaults: defaults)
        XCTAssertFalse(a.showMinimizedWindows)
        a.showMinimizedWindows = true
        XCTAssertTrue(Preferences(defaults: defaults).showMinimizedWindows)
    }

    func testMacOSDockItemsAreOffByDefaultAndPersist() {
        let defaults = freshDefaults()
        let a = Preferences(defaults: defaults)
        XCTAssertFalse(a.showHandoffItems)
        XCTAssertFalse(a.showDockMenuItems)
        a.showHandoffItems = true
        a.showDockMenuItems = true
        let b = Preferences(defaults: defaults)
        XCTAssertTrue(b.showHandoffItems)
        XCTAssertTrue(b.showDockMenuItems)
    }

    func testReserveSpaceIsOffByDefaultAndPersists() {
        let defaults = freshDefaults()
        let a = Preferences(defaults: defaults)
        XCTAssertFalse(a.reserveSpace)
        a.reserveSpace = true
        XCTAssertTrue(Preferences(defaults: defaults).reserveSpace)
    }

    func testDockIconIsOffByDefaultAndPersists() {
        let defaults = freshDefaults()
        let a = Preferences(defaults: defaults)
        XCTAssertFalse(a.showDockIcon)
        a.showDockIcon = true
        XCTAssertTrue(Preferences(defaults: defaults).showDockIcon)
    }

    func testHidingDuringGameModeIsOffByDefaultAndPersists() {
        let defaults = freshDefaults()
        let a = Preferences(defaults: defaults)
        XCTAssertFalse(a.hideDuringGameMode)
        a.hideDuringGameMode = true
        XCTAssertTrue(Preferences(defaults: defaults).hideDuringGameMode)
    }

    func testShiftKeepsTheDockHiddenByDefault() {
        let defaults = freshDefaults()
        let a = Preferences(defaults: defaults)
        XCTAssertTrue(a.shiftKeepsDockHidden)
        a.shiftKeepsDockHidden = false
        XCTAssertFalse(Preferences(defaults: defaults).shiftKeepsDockHidden)
    }

    func testTrashCanShowFullByDefault() {
        let defaults = freshDefaults()
        let a = Preferences(defaults: defaults)
        XCTAssertFalse(a.trashNeverLooksFull)
        a.trashNeverLooksFull = true
        XCTAssertTrue(Preferences(defaults: defaults).trashNeverLooksFull)
    }
}
