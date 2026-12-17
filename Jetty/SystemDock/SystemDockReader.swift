import AppKit
import ApplicationServices

/// Reads the macOS Dock through Accessibility, for the two things only it knows: the
/// Handoff item, and the items each app adds to its Dock menu. No public API offers
/// either. Opt-in (Settings ▸ Permissions ▸ From the macOS Dock) and fail-closed:
/// without Accessibility, or when the Dock isn't laid out as expected, every call
/// returns nothing and does nothing.
///
/// The Dock's tree is its app element, an `AXList`, and one `AXDockItem` per tile, told
/// apart by subrole (`AXApplicationDockItem` for an app). The Handoff tile's subrole
/// isn't documented, so any subrole with "handoff" in it counts. An app tile's menu
/// opens with `AXShowMenu` and appears as the tile's `AXMenu` child; it shows on screen
/// until it closes, which is why menus are only read for a right-click.
///
/// Safe to call off the main thread. Every message to the Dock is bounded, so a busy
/// Dock can't hang Jetty Prime for long.
enum SystemDockReader {

    private static let dockBundleIdentifier = "com.apple.dock"
    private static let applicationTileSubrole = "AXApplicationDockItem"
    /// Per message. The Dock answers in milliseconds when it's well.
    private static let messagingTimeout: Float = 0.25
    /// How long a tile's menu gets to appear after `AXShowMenu`.
    private static let menuAppearanceTimeout: TimeInterval = 0.5
    /// How long to keep watching for a menu that appeared too late, to close it. The
    /// Dock waits for a busy app's answer before it shows the app's menu.
    private static let lateMenuTimeout: TimeInterval = 6

    // MARK: Handoff

    /// The Handoff items the macOS Dock shows now: usually none, at most one per device.
    static func handoffItems() -> [HandoffItemInfo] {
        dockTiles().compactMap { tile in
            guard isHandoff(tile), let title = string(kAXTitleAttribute, of: tile), !title.isEmpty else { return nil }
            let bundleID = url(of: tile).flatMap { Bundle(url: $0)?.bundleIdentifier }
            return HandoffItemInfo(title: title, bundleIdentifier: bundleID)
        }
    }

    /// Continues the Handoff item titled `title`, as clicking it in the macOS Dock does.
    @discardableResult
    static func pressHandoffItem(titled title: String) -> Bool {
        guard let tile = dockTiles().first(where: { isHandoff($0) && string(kAXTitleAttribute, of: $0) == title })
        else { return false }
        return AXUIElementPerformAction(tile, kAXPressAction as CFString) == .success
    }

    // MARK: Dock menus

    /// The items `app` adds to its macOS Dock menu, in sections (see `DockMenuImport`).
    /// Opens and closes the Dock's menu for the app, so call it for a right-click only.
    static func dockMenuSections(for app: NSRunningApplication) -> [[DockMenuImport.Item]] {
        guard !isThisProcess(app), let tile = applicationTile(for: app) else { return [] }
        let entries = withOpenMenu(of: tile) { menu in (menuEntries(of: menu), closedMenu: false) }
        return entries.map(DockMenuImport.sections(from:)) ?? []
    }

    /// Chooses `item` in `app`'s macOS Dock menu, opening the menu again to reach it.
    @discardableResult
    static func pressDockMenuItem(_ item: DockMenuImport.Item, for app: NSRunningApplication) -> Bool {
        guard !isThisProcess(app), let tile = applicationTile(for: app) else { return false }
        let pressed = withOpenMenu(of: tile) { menu -> (Bool, closedMenu: Bool) in
            let matches = children(of: menu).filter { string(kAXTitleAttribute, of: $0) == item.title }
            guard matches.indices.contains(item.occurrence) else { return (false, closedMenu: false) }
            // Choosing an item closes the menu, like a click would.
            let pressed = AXUIElementPerformAction(matches[item.occurrence], kAXPressAction as CFString) == .success
            return (pressed, closedMenu: pressed)
        }
        return pressed ?? false
    }

    /// Opens `tile`'s menu, hands it to `body`, then closes it unless `body` says it
    /// already did. Nil when the menu doesn't appear.
    private static func withOpenMenu<T>(of tile: AXUIElement,
                                        _ body: (AXUIElement) -> (T, closedMenu: Bool)) -> T? {
        // The Dock may not answer until its menu closes again, so this can time out
        // with the menu open. What counts is whether the menu appears.
        _ = AXUIElementPerformAction(tile, kAXShowMenuAction as CFString)
        guard let menu = waitForMenu(of: tile, timeout: menuAppearanceTimeout) else {
            NSLog("Jetty: the macOS Dock's menu didn't open in time")
            // It may still appear, after the menu that asked for it has gone without its
            // items. Close it then rather than leave it on screen.
            DispatchQueue.global(qos: .utility).async {
                if let late = waitForMenu(of: tile, timeout: lateMenuTimeout) {
                    AXUIElementPerformAction(late, kAXCancelAction as CFString)
                }
            }
            return nil
        }
        let (result, closedMenu) = body(menu)
        if !closedMenu, AXUIElementPerformAction(menu, kAXCancelAction as CFString) != .success {
            NSLog("Jetty: couldn't close the macOS Dock's menu")
        }
        return result
    }

    private static func waitForMenu(of tile: AXUIElement, timeout: TimeInterval) -> AXUIElement? {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if let menu = children(of: tile).first(where: { role(of: $0) == kAXMenuRole }) { return menu }
            usleep(20_000)
        } while Date() < deadline
        return nil
    }

    /// A menu's entries. Separators are untitled items; a submenu is an item with a
    /// menu inside.
    private static func menuEntries(of menu: AXUIElement) -> [DockMenuImport.Entry] {
        children(of: menu).compactMap { element in
            guard role(of: element) == kAXMenuItemRole else { return nil }
            guard let title = string(kAXTitleAttribute, of: element), !title.isEmpty else { return .separator }
            let isEnabled = (value(kAXEnabledAttribute, of: element) as? Bool) ?? true
            let hasSubmenu = children(of: element).contains { role(of: $0) == kAXMenuRole }
            return .item(title: title, isEnabled: isEnabled, hasSubmenu: hasSubmenu)
        }
    }

    // MARK: The Dock's tiles

    private static func dockTiles() -> [AXUIElement] {
        guard AXIsProcessTrusted(),
              let dock = NSRunningApplication.runningApplications(withBundleIdentifier: dockBundleIdentifier).first
        else { return [] }
        let app = AXUIElementCreateApplication(dock.processIdentifier)
        guard let list = children(of: app).first(where: { role(of: $0) == kAXListRole }) else { return [] }
        return children(of: list)
    }

    /// `app`'s tile, by its bundle's location, else by name. Running apps always have
    /// one, even while the macOS Dock is hidden.
    private static func applicationTile(for app: NSRunningApplication) -> AXUIElement? {
        let tiles = dockTiles().filter { string(kAXSubroleAttribute, of: $0) == applicationTileSubrole }
        if let bundlePath = app.bundleURL?.resolvingSymlinksInPath().path,
           let tile = tiles.first(where: { url(of: $0)?.resolvingSymlinksInPath().path == bundlePath }) {
            return tile
        }
        guard let name = app.localizedName else { return nil }
        return tiles.first { string(kAXTitleAttribute, of: $0) == name }
    }

    /// Jetty Prime's own Dock menu can't be read from its main thread: the Dock asks
    /// this process for the menu's items, and the thread that would answer is waiting.
    private static func isThisProcess(_ app: NSRunningApplication) -> Bool {
        app.processIdentifier == ProcessInfo.processInfo.processIdentifier
    }

    private static func isHandoff(_ tile: AXUIElement) -> Bool {
        string(kAXSubroleAttribute, of: tile)?.range(of: "handoff", options: .caseInsensitive) != nil
    }

    // MARK: Attributes

    private static func children(of element: AXUIElement) -> [AXUIElement] {
        (value(kAXChildrenAttribute, of: element) as? [AXUIElement]) ?? []
    }

    private static func role(of element: AXUIElement) -> String? {
        string(kAXRoleAttribute, of: element)
    }

    private static func string(_ attribute: String, of element: AXUIElement) -> String? {
        value(attribute, of: element) as? String
    }

    private static func url(of element: AXUIElement) -> URL? {
        let raw = value(kAXURLAttribute, of: element)
        if let url = raw as? URL { return url }
        return (raw as? String).flatMap { URL(string: $0) }
    }

    private static func value(_ attribute: String, of element: AXUIElement) -> CFTypeRef? {
        // Per element: a timeout set on the app element isn't documented to carry over
        // to the elements read from it.
        AXUIElementSetMessagingTimeout(element, messagingTimeout)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value
    }
}
