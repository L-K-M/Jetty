import XCTest
import AppKit
@testable import Jetty

@MainActor
final class DockModelTests: XCTestCase {

    private func finderItem() -> DockItem {
        DockItem(kind: .application, displayName: "Finder", bundleIdentifier: "com.apple.finder")
    }

    func testPinnedCountCountsOnlyPinnedTiles() {
        let model = DockModel()
        model.rebuild(pinned: [finderItem(), DockItem(kind: .separator)],
                      running: [RunningAppInfo(bundleIdentifier: "com.apple.Safari", name: "Safari", isActive: true, pid: 2)],
                      showRunningApps: true)
        XCTAssertEqual(model.tiles.count, 3)   // finder + separator + safari (running-only)
        XCTAssertEqual(model.pinnedCount, 2)   // only finder + separator are reorderable
    }

    func testDisabledDisplaysAreDroppedButNeverAll() {
        let a = "uuid-A", b = "uuid-B"
        // One of two displays disabled → only the other hosts a dock.
        XCTAssertEqual(DockController.enabledTargets(base: [a, b], disabled: [b]), [a])
        // The sole remaining display is the disabled one → it still gets a dock (never
        // left without one).
        XCTAssertEqual(DockController.enabledTargets(base: [b], disabled: [b]), [b])
        // Every display disabled → all fall back on, rather than zero docks.
        XCTAssertEqual(Set(DockController.enabledTargets(base: [a, b], disabled: [a, b])), Set([a, b]))
        // None disabled → unchanged.
        XCTAssertEqual(DockController.enabledTargets(base: [a, b], disabled: []), [a, b])
    }

    func testTrashEmptinessCountsHiddenItems() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("JettyTrashTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        XCTAssertTrue(DockModel.isTrashEmpty(at: [folder]))

        try Data().write(to: folder.appendingPathComponent(".DS_Store"))
        try Data().write(to: folder.appendingPathComponent(".localized"))
        try Data().write(to: folder.appendingPathComponent("._.DS_Store"))
        try Data().write(to: folder.appendingPathComponent("._.localized"))
        XCTAssertTrue(DockModel.isTrashEmpty(at: [folder]))

        try Data().write(to: folder.appendingPathComponent(".hidden-file"))
        XCTAssertFalse(DockModel.isTrashEmpty(at: [folder]))
    }

    func testTrashTileAlwaysHasAnIcon() {
        // Whatever the resolved state, the tile must render a real trash can
        // (CoreTypes artwork, or the SF Symbol fallback) — never nil, never a
        // generic folder (TRASH.md).
        let model = DockModel()
        for state in [DockModel.TrashState.empty, .full, .unknown] {
            model.setTrashState(state)
            model.rebuild(pinned: [DockItem(kind: .trash, displayName: "Trash")],
                          running: [], showRunningApps: false)
            let tile = model.tiles.first { $0.kind == .trash }
            XCTAssertNotNil(tile?.icon, "state \(state)")
        }
    }

    /// The click finds a moved folder by its bookmark, so the icon has to as well.
    func testAMovedFolderKeepsItsIcon() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("JettyMoved-\(UUID().uuidString)", isDirectory: true)
        let stored = root.appendingPathComponent("Reports", isDirectory: true)
        let moved = root.appendingPathComponent("Archive", isDirectory: true)
        try FileManager.default.createDirectory(at: stored, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DockStore(fileURL: root.appendingPathComponent("dock.json"), debounce: 0)
        store.setItems([DockItem(kind: .folder, displayName: "Reports",
                                 bookmark: BookmarkResolver.bookmark(for: stored), url: stored)])
        try FileManager.default.moveItem(at: stored, to: moved)

        let model = DockModel()
        model.onFindMovedItem = { store.locatedURL(forItemID: $0) }
        model.rebuild(pinned: store.items, running: [], showRunningApps: false)

        func picture(_ image: NSImage?) throws -> Data { try XCTUnwrap(image?.tiffRepresentation) }
        let shown = try picture(model.tiles.first?.icon)
        XCTAssertEqual(shown, try picture(NSWorkspace.shared.icon(forFile: moved.path)))
        XCTAssertNotEqual(shown, try picture(NSWorkspace.shared.icon(forFile: stored.path)))
    }

    func testTrashResolverPlan() {
        // A definitive probe always wins (Full Disk Access present).
        XCTAssertEqual(TrashStateResolver.plan(probe: .full, finderAutomationGranted: false),
                       .useProbe(.full))
        XCTAssertEqual(TrashStateResolver.plan(probe: .empty, finderAutomationGranted: true),
                       .useProbe(.empty))
        // A denied probe escalates to Finder only when Automation is consented —
        // never a passive consent prompt.
        XCTAssertEqual(TrashStateResolver.plan(probe: .unknown, finderAutomationGranted: true),
                       .askFinder)
        XCTAssertEqual(TrashStateResolver.plan(probe: .unknown, finderAutomationGranted: false),
                       .indeterminate)
    }

    func testLaunchingStateMatchesAppTilesByBundleID() {
        let model = DockModel()
        let safari = DockTile(id: "app:com.apple.Safari", kind: .application, displayName: "Safari",
                              bundleIdentifier: "com.apple.Safari", url: nil, itemID: nil,
                              isRunning: false, isActive: false)
        XCTAssertFalse(model.isLaunching(safari))
        model.setLaunching(true, bundleID: "com.apple.Safari")
        XCTAssertTrue(model.isLaunching(safari))
        // Only app tiles bounce, whatever bundle id they carry.
        var folder = safari
        folder.kind = .folder
        XCTAssertFalse(model.isLaunching(folder))
        model.setLaunching(false, bundleID: "com.apple.Safari")
        XCTAssertFalse(model.isLaunching(safari))
        XCTAssertTrue(model.launchingBundleIDs.isEmpty)
    }

    /// The panel makes room for a bounce only while a tile in it bounces: the room is
    /// transparent but still takes clicks, so it must not stay.
    func testLaunchRoomOnlyWhileATileBounces() {
        let model = DockModel()
        let safari = DockItem(kind: .application, displayName: "Safari", bundleIdentifier: "com.apple.Safari")
        model.rebuild(pinned: [finderItem(), safari], running: [], showRunningApps: false)
        XCTAssertFalse(model.hasLaunchingTiles)
        // An app with no tile in this dock is opening: nothing here bounces.
        model.setLaunching(true, bundleID: "com.example.Unpinned")
        XCTAssertFalse(model.hasLaunchingTiles)
        model.setLaunching(true, bundleID: "com.apple.Safari")
        XCTAssertTrue(model.hasLaunchingTiles)
        model.setLaunching(false, bundleID: "com.apple.Safari")
        XCTAssertFalse(model.hasLaunchingTiles)
    }

    func testRunningShortcutsShowAsLaunchingByItemID() {
        let model = DockModel()
        let itemID = UUID()
        let shortcut = DockTile(id: "item:\(itemID.uuidString)", kind: .shortcut, displayName: "Backup",
                                bundleIdentifier: nil, url: nil, itemID: itemID,
                                isRunning: false, isActive: false, shortcutName: "Backup")
        XCTAssertFalse(model.isLaunching(shortcut))
        model.setShortcutRunning(true, itemID: itemID)
        XCTAssertTrue(model.isLaunching(shortcut))
        // Another shortcut tile isn't affected.
        var other = shortcut
        other.itemID = UUID()
        XCTAssertFalse(model.isLaunching(other))
        model.setShortcutRunning(false, itemID: itemID)
        XCTAssertFalse(model.isLaunching(shortcut))
        XCTAssertTrue(model.runningShortcutItemIDs.isEmpty)
    }

    /// A running shortcut's tile bounces too, so the panel makes room for it.
    func testLaunchRoomWhileAShortcutRuns() {
        let model = DockModel()
        let item = DockItem.shortcut(ShortcutsCLI.Shortcut(name: "Backup", identifier: nil))
        model.rebuild(pinned: [item], running: [], showRunningApps: false)
        XCTAssertFalse(model.hasLaunchingTiles)
        model.setShortcutRunning(true, itemID: item.id)
        XCTAssertTrue(model.hasLaunchingTiles)
        model.setShortcutRunning(false, itemID: item.id)
        XCTAssertFalse(model.hasLaunchingTiles)
    }

    /// Hide All Docks lasts until an explicit toggle or Show All Docks ends it; the
    /// edge and Shift never do (verified by hand, see REVIEW.md).
    func testExplicitShowEndsHideAllDocks() throws {
        let suite = "JettyTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("JettyHideAll-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let controller = DockController(
            store: DockStore(fileURL: folder.appendingPathComponent("dock.json"), debounce: 0),
            preferences: Preferences(defaults: defaults), registry: DisplayRegistry(),
            runningApps: RunningAppsModel(), systemDock: SystemDockController(ourDefaults: defaults))
        XCTAssertFalse(controller.docksHeldHidden)
        controller.setDocksHeldHidden(true)
        XCTAssertTrue(controller.docksHeldHidden)
        controller.toggleAllDocks()
        XCTAssertFalse(controller.docksHeldHidden)
        controller.setDocksHeldHidden(true)
        controller.showAllDocks()
        XCTAssertFalse(controller.docksHeldHidden)
    }
}
