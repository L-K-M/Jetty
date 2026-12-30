import AppKit
import Combine
import Darwin
import PictKit

/// The observable tile/slot list the dock view renders, rebuilt whenever the pinned
/// items or the running-app set changes. The merge itself lives in the portable
/// `DockTileMerge` — a **pure** function over value types, unit-tested without
/// AppKit — and this class adds the part that genuinely needs a colour/image
/// framework: cached icon resolution. See PLAN.md §6–7.
final class DockModel: ObservableObject {

    enum TrashState {
        case empty
        case full
        case unknown
    }

    private enum TrashDirectoryState: String {
        case missing
        case empty
        case full
        case unreadable
    }

    /// Reorderable units (running apps collapse into one slot). The view renders these.
    @Published private(set) var slots: [DockSlot] = []
    /// Flat tiles in render order — used for deterministic panel sizing.
    @Published private(set) var tiles: [DockTile] = []
    /// Best-effort Not Responding state, keyed by exact process identity. This changes
    /// tile overlays only; it must not rebuild or relayout the dock.
    @Published private(set) var unresponsivePIDs = Set<pid_t>()
    /// Bundle ids of apps that are opening, so their tiles bounce until the app
    /// finishes launching. Like `unresponsivePIDs`, this changes tile rendering
    /// only; it must not rebuild or relayout the dock.
    @Published private(set) var launchingBundleIDs = Set<String>()
    /// Shortcut tiles whose shortcut is running, by backing item id, so they bounce
    /// like opening apps. `DockController` decides when a run starts and stops.
    @Published private(set) var runningShortcutItemIDs = Set<UUID>()

    /// `DockModel.`, not `Self.`, and it has to stay that way: a stored property
    /// initializer runs before there is a `self`, so `Self` is the covariant dynamic
    /// type there and the compiler rejects it outright — "covariant 'Self' type
    /// cannot be referenced from a stored property initializer". `final` does not
    /// help. The `Self.` in `invalidateIcons()` below is fine because that one has a
    /// `self` to be relative to.
    private var iconCache = DockModel.makeIconCache()

    /// One definition of the cache's shape. It is built in two places — here and on
    /// invalidation — and two literals drift.
    private static func makeIconCache() -> LRUImageCacheByKey {
        LRUImageCacheByKey(capacity: 256, maxAge: 5 * 60)
    }

    init() {
        // An icon set in Pict (or Zap, or Top Drawer) has to reach the dock without
        // a relaunch. The 5-minute TTL would get there eventually, which is not the
        // same as arriving — so this drops the cache instead.
        //
        // Already on the main queue from either side that fires it: `IconStoreWatcher`
        // hops there before calling back (its `deliver()`), because FSEvents delivers
        // on its own utility queue, and `IconResolver.onIconsResolved` is documented
        // to arrive on main too. Wrapping this in `DispatchQueue.main.async` would
        // only delay the invalidation by a runloop turn.
        JettyIcons.shared.onIconsInvalidated = { [weak self] in
            self?.invalidateIcons()
        }
    }

    /// Drops every cached icon and redraws. Cheap: the tiles themselves are
    /// untouched, so this is a re-resolve rather than a rebuild.
    func invalidateIcons() {
        iconCache = Self.makeIconCache()
        objectWillChange.send()
    }

    /// Where a pinned item is now, by its bookmark. Wired by the DockController.
    var onFindMovedItem: ((_ itemID: UUID) -> URL?)?

    // Interaction callbacks, wired by the DockController.
    var onOpenTile: ((DockTile) -> Void)?
    var onDropFiles: ((DockTile, [URL]) -> Void)?
    /// A file drag entered (true) or left (false) a tile; drives spring-loaded folders.
    var onDropHover: ((DockTile, Bool) -> Void)?
    /// Builds the synthesized right-click menu for a tile (see PLAN.md §7).
    var onRequestContextActions: ((DockTile, DockContextAction.Purpose) -> [DockContextAction])?
    /// Holds auto-hide while a native context menu is tracking outside the dock panel.
    var onContextMenuPresentationChanged: ((String, Bool) -> Void)?
    /// Drag-to-reorder: the new order of the reorderable slots' backing item ids.
    var onReorder: ((_ orderedItemIDs: [UUID]) -> Void)?
    /// Drag-out-to-remove: the backing item id of a tile dragged off the dock (ND-5).
    var onDragOutRemove: ((_ itemID: UUID) -> Void)?
    /// File/folder URLs dropped on the dock strip background (not a specific tile) —
    /// pin them as new items.
    var onAddDroppedItems: (([URL]) -> Void)?
    /// Hover entered/left a tile that shows a preview on hover — a running app (window
    /// peek) or a folder (contents stack). Drives the matching popover. First argument
    /// is the display UUID of the dock that reported it, so the controller can
    /// attribute the hover to a panel even if the exit event is lost on hide.
    var onHoverTile: ((String, DockTile, Bool) -> Void)?

    /// Count of pinned tiles (those with a backing item). Pinned tiles precede
    /// running-only ones in `tiles`. Kept for tests / sizing.
    var pinnedCount: Int { tiles.filter { $0.itemID != nil }.count }

    /// The item ids of the reorderable slots, in render order.
    var reorderableItemIDs: [UUID] { slots.compactMap { $0.itemID } }

    func setUnresponsivePIDs(_ value: Set<pid_t>) {
        if value != unresponsivePIDs { unresponsivePIDs = value }
    }

    func isUnresponsive(pid: pid_t?) -> Bool {
        pid.map(unresponsivePIDs.contains) ?? false
    }

    func setLaunching(_ launching: Bool, bundleID: String) {
        guard launchingBundleIDs.contains(bundleID) != launching else { return }
        if launching {
            launchingBundleIDs.insert(bundleID)
        } else {
            launchingBundleIDs.remove(bundleID)
        }
    }

    func setShortcutRunning(_ running: Bool, itemID: UUID) {
        guard runningShortcutItemIDs.contains(itemID) != running else { return }
        if running {
            runningShortcutItemIDs.insert(itemID)
        } else {
            runningShortcutItemIDs.remove(itemID)
        }
    }

    /// Whether the tile should show as opening: an app that is launching, or a
    /// shortcut that is running.
    func isLaunching(_ tile: DockTile) -> Bool {
        switch tile.kind {
        case .application:
            guard let bundleID = tile.bundleIdentifier else { return false }
            return launchingBundleIDs.contains(bundleID)
        case .shortcut:
            guard let itemID = tile.itemID else { return false }
            return runningShortcutItemIDs.contains(itemID)
        default:
            return false
        }
    }

    /// Whether any tile in the dock is bouncing, so the panel budgets room for the
    /// bounce only while it's needed.
    var hasLaunchingTiles: Bool {
        guard !launchingBundleIDs.isEmpty || !runningShortcutItemIDs.isEmpty else { return false }
        return tiles.contains(where: isLaunching)
    }

    /// The currently resolved Trash fullness, pushed by the controller's
    /// `TrashStateResolver` pipeline (probe → Finder Automation → honest default;
    /// see TRASH.md). `.unknown` renders the empty can by policy. Never probed
    /// synchronously in `rebuild` — that was the old main-thread beach-ball and the
    /// reason the can was stuck (TCC denies enumeration without Full Disk Access).
    private(set) var trashState: TrashState = .unknown

    /// Updates the resolved Trash state; the controller calls `rebuild` afterwards
    /// when it changed.
    func setTrashState(_ state: TrashState) { trashState = state }

    /// The user's chosen Trash tile style (`.default` = the system can), pushed by
    /// the controller from Preferences before each rebuild.
    private(set) var trashIconStyle: TrashIconStyle = .default

    /// Updates the Trash tile style; the controller calls `rebuild` afterwards.
    func setTrashIconStyle(_ style: TrashIconStyle) { trashIconStyle = style }

    /// Off when the Trash should always look empty (Appearance ▸ Trash).
    private(set) var trashShowsFull = true
    func setTrashShowsFull(_ showsFull: Bool) { trashShowsFull = showsFull }

    /// Rebuilds `slots`/`tiles` from the current pinned items + running apps and
    /// resolves icons (cached, bounded — BUG-8).
    func rebuild(pinned: [DockItem], running: [RunningAppInfo], showRunningApps: Bool,
                 runningFilter: RunningAppsFilter = RunningAppsFilter(),
                 minimizedWindows: [MinimizedWindowInfo] = [],
                 windowThumbnails: [UInt32: NSImage] = [:],
                 handoffItems: [HandoffItemInfo] = []) {
        let now = Date().timeIntervalSinceReferenceDate
        let built = DockTileMerge.makeSlots(pinned: pinned, running: running, showRunningApps: showRunningApps,
                                            runningFilter: runningFilter, minimizedWindows: minimizedWindows,
                                            handoffItems: handoffItems)
        slots = built.map { slot in
            DockSlot(id: slot.id, itemID: slot.itemID,
                      tiles: slot.tiles.map { tile in
                          var t = tile
                          if t.kind == .trash {
                              // Policy: `.unknown` renders empty — the Trash is empty
                              // most of the time, and a false full cried wolf
                              // constantly in the old code (41d4b62).
                              t.icon = TrashIconProvider.icon(isFull: trashShowsFull && trashState == .full, style: trashIconStyle)
                          } else {
                              t.icon = icon(for: tile, now: now)
                          }
                          t.thumbnail = tile.windowID.flatMap { windowThumbnails[$0] }
                          return t
                      },
                     isRunningGroup: slot.isRunningGroup)
        }
        tiles = slots.flatMap { $0.tiles }
    }

    // MARK: Icons (bounded LRU — BUG-8)

    private func icon(for tile: DockTile, now: TimeInterval) -> NSImage? {
        if tile.kind == .trash {
            // Handled by `rebuild` directly, from the resolved `trashState` via
            // `TrashIconProvider` (never probed synchronously here — see TRASH.md).
            return nil
        }
        let cacheKey = tile.iconCacheKey
        if let cached = iconCache.value(for: cacheKey, now: now) { return cached }
        // A user-chosen icon overrides the default for any kind (MF-7). This stays
        // the top rung: a per-item choice is more specific than a shared one and was
        // made more deliberately, and two tiles pointing at one app are allowed to
        // differ. So nobody's existing icons change when the shared store arrives.
        if let path = tile.customIconPath, let custom = NSImage(contentsOfFile: path) {
            iconCache.insert(custom, for: cacheKey, now: now)
            return custom
        }
        var image: NSImage?
        switch tile.kind {
        case .application, .file, .folder, .url:
            if let url = currentURL(for: tile) {
                // Rungs 2 and 3, from PictKit: an icon the user set in Pict (or Zap,
                // or Top Drawer), then the bundle's own un-masked artwork. A miss
                // returns nil and warms in the background, so this stays a
                // dictionary lookup on a path that rebuilds the whole dock.
                image = JettyIcons.shared.icon(for: target(for: tile, url: url))
                    ?? NSWorkspace.shared.icon(forFile: url.path)
            } else if let bundleID = tile.bundleIdentifier,
                      let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                image = JettyIcons.shared.icon(for: target(for: tile, url: url))
                    ?? NSWorkspace.shared.icon(forFile: url.path)
            }
        case .minimizedWindow, .handoff:
            // The window's app: a badge on the thumbnail, or the picture itself
            // without Screen Recording. For Handoff, the Mac app that continues.
            if let url = appURL(forBundleID: tile.bundleIdentifier) {
                image = JettyIcons.shared.icon(for: .application(bundleURL: url, bundleIdentifier: tile.bundleIdentifier))
                    ?? NSWorkspace.shared.icon(forFile: url.path)
            } else if let pid = tile.pid {
                image = NSRunningApplication(processIdentifier: pid)?.icon
            }
        case .shortcut:
            // The Shortcuts app's own icon: a shortcut's glyph and colour aren't
            // available through public API. A custom icon (above) can replace it.
            image = appURL(forBundleID: Self.shortcutsBundleID).map { NSWorkspace.shared.icon(forFile: $0.path) }
        case .trash:
            image = nil
        case .separator, .spacer, .smallSpacer, .clock, .jettyMenu, .runningApps,
             .battery, .systemMonitor, .worldClock, .pomodoro, .weather, .nowPlaying:
            image = nil   // rendered with custom views
        }
        if let image { iconCache.insert(image, for: cacheKey, now: now) }
        return image
    }

    /// What a tile stands for on disk. If nothing is left at the stored path, the item
    /// was probably moved, and its bookmark can find it.
    private func currentURL(for tile: DockTile) -> URL? {
        guard let stored = tile.url else { return appURL(forBundleID: tile.bundleIdentifier) }
        guard stored.isFileURL, let id = tile.itemID,
              !FileManager.default.fileExists(atPath: stored.path) else { return stored }
        return onFindMovedItem?(id) ?? stored
    }

    /// How the shared store knows this tile.
    ///
    /// An application is a `.application` target so it gets the two-rung lookup —
    /// bundle path first, identifier second — which is what keeps
    /// site-specific-browser wrappers, all reporting one identifier, told apart.
    /// Everything else is keyed by what it is on disk.
    private func target(for tile: DockTile, url: URL) -> IconTarget {
        switch tile.kind {
        case .application:
            return .application(bundleURL: url, bundleIdentifier: tile.bundleIdentifier)
        case .url:
            return .link(url)
        default:
            return .file(url)
        }
    }

    static let shortcutsBundleID = "com.apple.shortcuts"

    private func appURL(forBundleID bundleID: String?) -> URL? {
        guard let bundleID else { return nil }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
    }

    // MARK: Trash fullness probe (tier 1 — see TRASH.md)

    /// Tier-1 fullness probe: reads ONLY the user's home Trash. One `readdir` —
    /// cheap, and prompt-free: `~/.Trash` is in the Full-Disk-Access class, which
    /// fails with EPERM rather than showing a consent prompt. Per-volume and
    /// network `.Trashes` are deliberately NOT probed: those are in the
    /// Files & Folders class, where a first attempt can trigger a spontaneous
    /// consent prompt (and a hung share could block the caller). Call off the main
    /// thread. `.unknown` here means "couldn't tell" — almost always TCC — and the
    /// resolver escalates to Finder Automation instead of giving up.
    static func probeTrashFullness() -> TrashState {
        switch trashDirectoryState(TrashLocations.userTrashURL()) {
        case .full: return .full
        case .empty, .missing: return .empty
        case .unreadable: return .unknown
        }
    }

    /// Whether the user's Trash is empty. Missing candidate folders are empty; any
    /// readable candidate containing a real entry makes the Trash full. Kept for the
    /// probe's unit tests; the dock tile uses `probeTrashFullness` (home Trash only).
    static func isTrashEmpty(at trashURLs: [URL]) -> Bool {
        trashState(at: trashURLs) != .full
    }

    private static func trashState(at trashURLs: [URL]) -> TrashState {
        var sawUnreadable = false
        for trash in trashURLs {
            switch trashDirectoryState(trash) {
            case .full: return .full
            case .unreadable: sawUnreadable = true
            case .empty, .missing: break
            }
        }
        return sawUnreadable ? .unknown : .empty
    }

    private static func trashDirectoryState(_ trash: URL) -> TrashDirectoryState {
        // `contentsOfDirectory` materializes every name. Trash only needs to know
        // whether one real entry exists, so stop at the first via `readdir` instead.
        guard let dir = opendir(trash.path) else {
            switch errno {
            case ENOENT, ENOTDIR: return .missing
            default: return .unreadable
            }
        }
        defer { closedir(dir) }

        errno = 0
        while let entry = readdir(dir) {
            var dName = entry.pointee.d_name
            let capacity = MemoryLayout.size(ofValue: dName)
            let name = withUnsafePointer(to: &dName) { pointer in
                pointer.withMemoryRebound(to: CChar.self, capacity: capacity) {
                    String(cString: $0)
                }
            }
            if isRealTrashEntry(name) { return .full }
        }
        return errno == 0 ? .empty : .unreadable
    }

    private static func isRealTrashEntry(_ name: String) -> Bool {
        switch name {
        case ".", "..", ".DS_Store", ".localized", "._.DS_Store", "._.localized":
            return false
        default:
            return true
        }
    }
}
