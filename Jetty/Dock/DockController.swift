import AppKit
import Combine
import KeycapKit

/// The orchestrator: merges pinned + running apps into the shared `DockModel`,
/// resolves each target display's anchor into a `DockPanelController`, forwards
/// pointer moves for auto-hide/reveal, handles tile interactions, the optional
/// hotkeys, and managing (hiding/restoring) the system Dock. See PLAN.md §3.
final class DockController {

    private let store: DockStore
    private let preferences: Preferences
    private let registry: DisplayRegistry
    private let runningApps: RunningAppsModel
    private let systemDock: SystemDockController
    let model = DockModel()

    /// Opens Settings. Clicking Jetty Prime's own tile (shown with **Show Dock icon**)
    /// calls it, as reopening the app does.
    var onOpenSettings: (() -> Void)?

    private let hoverMonitor = EdgeHoverMonitor()
    private let trashMonitor = TrashMonitor()
    private let responsivenessMonitor = AppResponsivenessMonitor()
    private let gameModeMonitor = GameModeMonitor()
    private let minimizedWindows = MinimizedWindowsModel()
    private let handoffMonitor = HandoffItemsMonitor()
    private let reservedSpaceBand = ReservedSpaceBand()
    /// Rechecks Reserve space while it's on (see `updateReservation`).
    private var reservationTimer: Timer?
    /// The pending, debounced switch of the macOS Dock's mode.
    private var systemDockModeWork: DispatchWorkItem?
    private var panels: [String: DockPanelController] = [:]
    private var cancellables = Set<AnyCancellable>()

    /// Jetty's four-character Carbon hotkey signature, `'JETY'`. Keycap takes it
    /// as a parameter so the wire format is unchanged.
    private static let hotkeySignature: OSType = 0x4A45_5459

    private let toggleHotkey = CarbonHotkey(identifier: 1, signature: DockController.hotkeySignature)
    private let menuHotkey = CarbonHotkey(identifier: 2, signature: DockController.hotkeySignature)

    /// Token for the block-based wake observer, so `teardown()` can remove it (otherwise
    /// every start/teardown cycle stacks another live observer) — H24.
    private var wakeObserver: NSObjectProtocol?
    private var trashVolumeObservers: [NSObjectProtocol] = []
    private var trashWork: DispatchWorkItem?
    /// App launch/terminate observers that start and stop the launch bounce.
    private var launchObservers: [NSObjectProtocol] = []
    /// Per bundle id, the give-up timer for a bouncing tile.
    private var launchBounceTimeouts: [String: DispatchWorkItem] = [:]
    /// Per bundle id, the watch on a launching app (see `endLaunchBounceWhenFinished`).
    private var launchObservations: [String: [NSKeyValueObservation]] = [:]
    /// The latest run of each shortcut tile, by backing item id (see `endShortcutBounce`).
    private var shortcutRuns: [UUID: UUID] = [:]
    /// The folder tile a file drag is paused over, and its pending spring-open
    /// (see `handleDropHover`).
    private var springTileID: String?
    private var springWork: DispatchWorkItem?

    /// Last-seen "structural" preference signatures, so a preference mutation only
    /// does the work it actually needs: pure-appearance tweaks (opacity/tint/corner/
    /// magnification-magnitude…) flow to the views via `@ObservedObject` and touch no
    /// panels; only geometry/anchor/tile-set changes rebuild or reconcile (BUG-7).
    private var prefSig: (reconcile: String, model: String, layout: String, hotkeys: String)?

    /// The Jetty Menu launcher (created on first use).
    private lazy var jettyMenu = JettyMenuController(preferences: preferences)
    /// The folder-stack popover (MF-2).
    private lazy var folderStack = FolderStackController(preferences: preferences)
    /// The hover window-peek popover (live previews + raise/minimize).
    private lazy var windowPeek = WindowPeekController(preferences: preferences)
    private var peekWork: DispatchWorkItem?

    init(store: DockStore, preferences: Preferences, registry: DisplayRegistry,
         runningApps: RunningAppsModel, systemDock: SystemDockController) {
        self.store = store
        self.preferences = preferences
        self.registry = registry
        self.runningApps = runningApps
        self.systemDock = systemDock
    }

    // MARK: Lifecycle

    /// True once `start()` ran, so `teardown()` on a never-started controller is a
    /// no-op — a terminating duplicate instance must not restore the system Dock or
    /// touch the shared `isManaging` state on its way out (FAB-B1).
    private var started = false

    func start() {
        started = true
        if !store.loadedFromDisk && store.items.isEmpty { seedDefaultItems() }
        ensureRunningSentinel()
        wireModelCallbacks()
        applyDockIconPreference()
        applySystemDockPreference(.reapply)

        configureTrashMonitoring()
        configureResponsivenessMonitoring()
        configureGameModeMonitoring()
        configureMinimizedWindows()
        configureHandoffMonitoring()
        observe()   // install volume/wake observers before the initial Trash arm/scan
        rebuildModel()
        reconcilePanels()
        prefSig = preferenceSignatures()
        refreshTrashState()   // initial resolution; the watcher keeps it live

        hoverMonitor.onMove = { [weak self] point in
            self?.panels.values.forEach { $0.handleMouseMoved(to: point) }
        }
        hoverMonitor.start()

        registerHotkeys()
    }

    func teardown() {
        guard started else { return }
        started = false
        hoverMonitor.stop()
        trashWork?.cancel(); trashWork = nil
        trashMonitor.stop()
        responsivenessMonitor.stop()
        model.setUnresponsivePIDs([])
        gameModeMonitor.onChange = nil
        gameModeMonitor.stop()
        minimizedWindows.onChange = nil
        minimizedWindows.stop()
        handoffMonitor.onChange = nil
        handoffMonitor.stop()
        LiveSystemStats.shared.setRunning(false)
        peekWork?.cancel(); peekWork = nil
        windowPeek.hide()
        folderStack.close()
        panels.values.forEach { $0.close() }
        panels.removeAll()
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        trashVolumeObservers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        trashVolumeObservers.removeAll()
        launchObservers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        launchObservers.removeAll()
        Array(launchBounceTimeouts.keys).forEach { endLaunchBounce(bundleID: $0) }
        cancellables.removeAll()
        registry.onChange = nil
        trashMonitor.onChange = nil
        systemDockModeWork?.cancel(); systemDockModeWork = nil
        endReservation()
        // Leave the system Dock as the user expects: restore it on quit if we hid it
        // (or showed it for Reserve space).
        if systemDock.isManaging { systemDock.restoreSystemDock() }
    }

    // MARK: Observation

    private func observe() {
        registry.onChange = { [weak self] in
            self?.reconcilePanels()
            // Re-asserts the macOS Dock's mode, and follows a new main display.
            self?.applySystemDockPreference(.reapply)
        }

        runningApps.$apps
            .receive(on: RunLoop.main)
            .sink { [weak self] apps in
                self?.responsivenessMonitor.setApplications(apps)
                self?.rebuildModel()
            }
            .store(in: &cancellables)

        store.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async {
                    self?.rebuildModel()
                    self?.reconcilePanels()
                    // A display's dock edge or on/off state can change what Reserve
                    // space does with the macOS Dock.
                    self?.applySystemDockPreference()
                }
            }
            .store(in: &cancellables)

        preferences.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.applyPreferenceChange() }
            }
            .store(in: &cancellables)

        // The panels make room for a bouncing tile only while one bounces
        // (`DockPanelController.contentSize`). `receive(on:)` comes first so the
        // check reads the stored value; `@Published` emits before it stores.
        Publishers.Merge(model.$launchingBundleIDs.map { _ in () },
                         model.$runningShortcutItemIDs.map { _ in () })
            .receive(on: RunLoop.main)
            .map { [weak self] _ in self?.model.hasLaunchingTiles ?? false }
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in self?.relayoutPanels() }
            .store(in: &cancellables)

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.systemDock.reassertIfManaging()
            self?.responsivenessMonitor.resetAfterWake()
            self?.refreshTrashMonitoring()
        }

        for name in [NSWorkspace.didMountNotification,
                     NSWorkspace.didUnmountNotification,
                     NSWorkspace.didRenameVolumeNotification] {
            let observer = NSWorkspace.shared.notificationCenter.addObserver(
                forName: name, object: nil, queue: .main) { [weak self] _ in
                    self?.refreshTrashMonitoring()
                }
            trashVolumeObservers.append(observer)
        }

        // The launch bounce also covers apps opened elsewhere (Finder, Spotlight) when
        // macOS announces the launch, and stops once the app has finished launching
        // or quit.
        let launchEvents: [(NSNotification.Name, Bool)] = [
            (NSWorkspace.willLaunchApplicationNotification, true),
            (NSWorkspace.didLaunchApplicationNotification, false),
            (NSWorkspace.didTerminateApplicationNotification, false),
        ]
        for (name, launching) in launchEvents {
            let observer = NSWorkspace.shared.notificationCenter.addObserver(
                forName: name, object: nil, queue: .main) { [weak self] note in
                    let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                    if launching {
                        self?.beginLaunchBounce(bundleID: app?.bundleIdentifier)
                    } else {
                        self?.endLaunchBounce(bundleID: app?.bundleIdentifier)
                    }
                }
            launchObservers.append(observer)
        }
    }

    private func applyPreferenceChange() {
        applyDockIconPreference()
        configureGameModeMonitoring()
        configureMinimizedWindows()
        configureHandoffMonitoring()

        // The system-Dock management toggle and Reserve space (cheap, always checked).
        applySystemDockPreference()

        // Only do the expensive work the change actually requires (BUG-7). Each tile
        // already observes `preferences` directly, so pure-appearance edits repaint
        // without recreating anchors or panels.
        let sig = preferenceSignatures()
        defer { prefSig = sig }
        guard let previous = prefSig else { return }   // start() seeded the baseline

        if sig.model != previous.model { rebuildModel() }                 // tile set
        if sig.reconcile != previous.reconcile { reconcilePanels() }      // panel set / anchors
        else if sig.model == previous.model && sig.layout != previous.layout {
            relayoutPanels()                                              // frame size only
        }
        if sig.hotkeys != previous.hotkeys { registerHotkeys() }          // shortcut bindings

        // A dock meant to stay shown (auto-hide off, or Reserve space): make sure every
        // such panel is actually revealed. A panel's
        // reveal state is only seeded at creation, so turning auto-hide off while a
        // dock was hidden re-applied the hidden (click-through) transform forever —
        // edge hover is gated on `autoHide`, and nothing else calls `reveal()`.
        // `reveal()` no-ops when already revealed, so this is idempotent.
        panels.values.forEach { $0.revealIfAlwaysShown(animated: false) }
    }

    /// The subset of preferences that change the dock's structure, split by the work
    /// each tier needs: `reconcile` (which panels exist + their anchors), `model`
    /// (the merged tile set), `layout` (panel frame size), and `hotkeys` (the global
    /// shortcut bindings). Anything not here is pure appearance and needs no work.
    private func preferenceSignatures() -> (reconcile: String, model: String, layout: String, hotkeys: String) {
        let p = preferences
        return (
            reconcile: [p.edge.rawValue, p.alignment.rawValue, String(p.offset),
                        String(p.inset)].joined(separator: "|"),
            model: [String(p.showRunningApps), p.trashIconStyle.rawValue, String(p.trashNeverLooksFull),
                    p.runningAppsOrder.rawValue,
                    p.excludedRunningApps.joined(separator: ","),
                    String(p.showMinimizedWindows), String(p.showHandoffItems)].joined(separator: "|"),
            layout: [String(p.iconSize), String(p.tileSpacing), String(p.magnificationEnabled),
                     String(p.magnification), String(p.autoHide), p.revealTrigger.rawValue,
                     // The face style/zoom, hover labels and the launch bounce all
                     // change the panel's across-axis headroom
                     // (DockPanelController.contentSize), so they must relayout.
                     p.clockFace.rawValue, String(p.clockFaceZoom), String(p.showLabels),
                     String(p.bounceWhileLaunching)].joined(separator: "|"),
            hotkeys: p.toggleHotkey.jsonString + "·" + p.menuHotkey.jsonString
        )
    }

    // MARK: Model

    private func rebuildModel() {
        guard started else { return }
        updateTrashMonitoring()
        model.setTrashIconStyle(preferences.trashIconStyle)
        model.setTrashShowsFull(!preferences.trashNeverLooksFull)
        let showsMinimized = preferences.showMinimizedWindows
        model.rebuild(pinned: store.items, running: runningApps.apps,
                      showRunningApps: preferences.showRunningApps,
                      runningFilter: RunningAppsFilter(excludedBundleIDs: Set(preferences.excludedRunningApps),
                                                       order: preferences.runningAppsOrder),
                      minimizedWindows: showsMinimized ? minimizedWindows.windows : [],
                      windowThumbnails: showsMinimized ? minimizedWindows.thumbnails : [:],
                      handoffItems: preferences.showHandoffItems ? handoffMonitor.items : [])
        relayoutPanels()
        updateLiveStats()
    }

    private func configureTrashMonitoring() {
        trashMonitor.onChange = { [weak self] in
            guard let self else { return }
            self.trashWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.hasTrashItem else { return }
                self.trashWork = nil
                self.refreshTrashState()
            }
            self.trashWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
        }
    }

    // MARK: Trash fullness resolution (see TRASH.md)

    /// The state the model currently renders — kept here so we only rebuild when the
    /// *resolved* state actually flips, not on every resolution pass.
    private var resolvedTrashState: DockModel.TrashState = .unknown
    private var trashResolveInFlight = false
    /// Last resolution start — reveal-triggered resolutions are throttled so a
    /// fidgety pointer can't spam Finder with AppleEvents.
    private var lastTrashResolve: Date = .distantPast

    /// Resolves the Trash's fullness through the tiered pipeline (probe → Finder
    /// Automation → honest default), off the main thread, and republishes the model
    /// only when the state actually changes. Cheap to call liberally: coalesced by
    /// an in-flight flag and (for reveal-driven calls) a short throttle.
    func refreshTrashState(throttle: Bool = false) {
        guard started, hasTrashItem, !trashResolveInFlight else { return }
        if throttle, Date().timeIntervalSince(lastTrashResolve) < 5 { return }
        trashResolveInFlight = true
        lastTrashResolve = Date()
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let probe = DockModel.probeTrashFullness()
            let automation = FinderAutomation.permissionStatus()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.started else { return }
                self.trashResolveInFlight = false
                switch TrashStateResolver.plan(probe: probe,
                                               finderAutomationGranted: automation == .granted) {
                case .useProbe(let state):
                    self.applyResolvedTrashState(state)
                case .askFinder:
                    self.queryFinderTrashCount()
                case .indeterminate:
                    self.applyResolvedTrashState(.unknown)
                }
            }
        }
    }

    private func queryFinderTrashCount() {
        FinderAutomation.trashItemCount { [weak self] count in
            guard let self, self.started else { return }
            self.applyResolvedTrashState(count.map { $0 > 0 ? .full : .empty } ?? .unknown)
        }
    }

    private func applyResolvedTrashState(_ state: DockModel.TrashState) {
        guard state != resolvedTrashState, started, hasTrashItem else { return }
        resolvedTrashState = state
        model.setTrashState(state)
        rebuildModel()
    }

    private func configureResponsivenessMonitoring() {
        responsivenessMonitor.onChange = { [weak self] pids in
            guard let self, self.started else { return }
            self.model.setUnresponsivePIDs(pids)
        }
        responsivenessMonitor.setApplications(runningApps.apps)
        responsivenessMonitor.start()
    }

    private var hasTrashItem: Bool {
        store.items.contains(where: Self.isTrashItem)
    }

    private func updateTrashMonitoring() {
        if started && hasTrashItem {
            trashMonitor.start()
        } else {
            trashWork?.cancel(); trashWork = nil
            trashMonitor.stop()
        }
    }

    private func refreshTrashMonitoring() {
        guard started, hasTrashItem else { return }
        trashMonitor.refresh()
        refreshTrashState()
    }

    /// Runs the shared system sampler only while a panel actually shows a CPU/battery
    /// widget — authoritative state, so the timer can't leak if SwiftUI skips an
    /// ordered-out panel's `onDisappear` (ISSUE-5).
    private func updateLiveStats() {
        let hasWidget = model.tiles.contains { $0.kind == .systemMonitor || $0.kind == .battery }
        LiveSystemStats.shared.setRunning(hasWidget && !panels.isEmpty)
    }

    private func relayoutPanels() {
        panels.values.forEach { $0.layoutForCurrentState() }
    }

    // MARK: Panels

    private func targetUUIDs() -> [String] {
        // Every connected display gets a dock, minus the ones the user turned off in
        // Displays — but never leave *every* display dockless. If disabling would remove
        // all docks (they turned them all off, or the only screen left is a disabled one),
        // the opt-outs are ignored so a dock always exists somewhere.
        return Self.enabledTargets(base: registry.allUUIDs(), disabled: store.document.disabledDisplayUUIDs)
    }

    /// `base` displays minus the user's opt-outs — but never empty: if every target is
    /// disabled, all of `base` is returned so a dock always exists somewhere. Pure, so
    /// the "never left without a dock" guarantee is unit-tested.
    static func enabledTargets(base: [String], disabled: Set<String>) -> [String] {
        let enabled = base.filter { !disabled.contains($0) }
        return enabled.isEmpty ? base : enabled
    }

    private func effectiveAnchor(forUUID uuid: String) -> DockAnchor {
        var anchor = store.anchorOverride(forDisplayUUID: uuid) ?? preferences.defaultAnchor(forDisplayUUID: uuid)
        anchor.displayUUID = uuid
        return anchor
    }

    private func reconcilePanels() {
        let targets = Set(targetUUIDs())

        // Remove panels for displays no longer targeted/connected.
        for (uuid, panel) in panels where !targets.contains(uuid) {
            panel.close()
            panels[uuid] = nil
        }

        for uuid in targets {
            guard let screen = registry.screen(forUUID: uuid) else { continue }
            let anchor = effectiveAnchor(forUUID: uuid)
            if let panel = panels[uuid] {
                panel.update(screen: screen, anchor: anchor)
            } else {
                let panel = DockPanelController(displayUUID: uuid, screen: screen, anchor: anchor,
                                                model: model, preferences: preferences)
                panel.onDropToPin = { [weak self] urls in self?.pinDroppedURLs(urls) }
                // The Trash can must never be staler than the user's last look at
                // the dock (throttled inside) — TRASH.md.
                panel.onReveal = { [weak self] in self?.refreshTrashState(throttle: true) }
                panel.onHidden = { [weak self] in self?.handlePanelHidden(displayUUID: uuid) }
                panels[uuid] = panel
                panel.isHeldHidden = docksHeldHidden
                panel.isGameHeld = gameModeMonitor.isGameModeActive
                panel.showInitial()
                // The pointer may already be resting in the new panel's reveal zone
                // (hot-plug, or a settings change that recreated panels): the edge
                // monitor only fires on *movement*, so seed the current position or
                // the dock would stay hidden until the pointer twitches.
                panel.handleMouseMoved(to: NSEvent.mouseLocation)
            }
        }
        updateReservation()
        updateLiveStats()
    }

    // MARK: Interactions

    private func wireModelCallbacks() {
        model.onOpenTile = { [weak self] tile in self?.open(tile) }
        model.onDropFiles = { [weak self] tile, urls in self?.handleDrop(urls, on: tile) }
        model.onDropHover = { [weak self] tile, targeted in self?.handleDropHover(over: tile, targeted: targeted) }
        model.onRequestContextActions = { [weak self] tile, purpose in
            self?.contextActions(for: tile, purpose: purpose) ?? []
        }
        model.onContextMenuPresentationChanged = { [weak self] displayUUID, presented in
            guard let self else { return }
            self.panels[displayUUID]?.setInteractionHeld(presented)
            // The context menu gates the hover previews: the dwell timer still fires
            // while the menu tracks (GCD main-queue work runs in the event-tracking
            // run-loop mode), so without this a window peek or folder stack pops up
            // *over* the open menu. Close anything open, cancel the pending dwell,
            // and resume normal hover behavior once the menu dismisses.
            self.contextMenuOpen = presented
            if presented {
                self.peekWork?.cancel()
                self.windowPeek.hide()
                self.folderStack.close()
            } else {
                self.scheduleApplyPreview()
            }
        }
        model.onReorder = { [weak self] orderedIDs in self?.reorder(to: orderedIDs) }
        model.onDragOutRemove = { [weak self] id in self?.removeItemWithPoof(id) }
        model.onAddDroppedItems = { [weak self] urls in self?.pinDroppedURLs(urls) }
        model.onHoverTile = { [weak self] uuid, tile, entered in
            self?.handleTileHover(tile, entered: entered, displayUUID: uuid)
        }
        // A popover close can bypass the hover path entirely (outside click, Escape,
        // selection) — always release the dock hold from the popover's own callback.
        windowPeek.onOpenChange = { [weak self] open in if !open { self?.releasePreviewDock() } }
        folderStack.onOpenChange = { [weak self] open in if !open { self?.releasePreviewDock() } }
    }

    // MARK: Hover previews (app windows / folder contents)

    /// The display whose dock is being held revealed while a hover-preview popover
    /// (window peek / folder stack) is open on it. Without the hold, crossing the gap
    /// from tile to popover leaves the dock's hover region and the auto-hide timer
    /// slides the dock away mid-interaction (flicker loop).
    private var previewHeldPanelUUID: String?

    private func holdPreviewDock(uuid: String) {
        guard previewHeldPanelUUID != uuid else { return }
        releasePreviewDock()
        previewHeldPanelUUID = uuid
        panels[uuid]?.setInteractionHeld(true)
    }

    private func releasePreviewDock() {
        guard let uuid = previewHeldPanelUUID else { return }
        previewHeldPanelUUID = nil
        panels[uuid]?.setInteractionHeld(false)
    }

    /// A dock hid or closed: hover previews belong to a *visible* dock. Dismiss any
    /// popover it was holding up, and drop pending hover state that belongs to it —
    /// a SwiftUI hover-exit is not guaranteed once the panel goes click-through or
    /// orders out, so the tile's display is tracked alongside the hover itself.
    private func handlePanelHidden(displayUUID: String) {
        if previewHeldPanelUUID == displayUUID {
            windowPeek.hide()
            folderStack.close()
            releasePreviewDock()   // the popovers' onOpenChange also releases it
        }
        // Drop pending hover state when it belongs to this dock (by attribution, or
        // by the pointer sitting on its display when attribution isn't known — e.g.
        // the exit event was lost as the panel went click-through or ordered out).
        let pointerHere = (panels[displayUUID]?.screen ?? registry.screen(forUUID: displayUUID))
            .map { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? false
        if pointerHere || hoveredPreviewDisplayUUID == displayUUID {
            peekWork?.cancel(); peekWork = nil
            hoveredPreviewTile = nil
            hoveredPreviewDisplayUUID = nil
        }
    }

    /// The tile the pointer is currently over that offers a hover preview (nil → none),
    /// coalesced so that moving between tiles — which fires an exit and an enter in either
    /// order — settles on the latest intent before we act (no flicker-close-then-reopen).
    private var hoveredPreviewTile: DockTile?
    /// The display whose dock reported `hoveredPreviewTile` — pointer position can't
    /// attribute a hover back to its dock once the exit event is lost, so the panel's
    /// own identity is tracked alongside the tile.
    private var hoveredPreviewDisplayUUID: String?

    /// True while a tile's context menu is up. Hover previews are suppressed for the
    /// duration so they can't appear over the menu; the presentation callback
    /// reschedules them when the menu dismisses.
    private var contextMenuOpen = false

    /// The kind of preview a tile shows on hover, or nil if it shows none.
    private enum HoverPreview { case windows, folder }
    private func hoverPreview(for tile: DockTile) -> HoverPreview? {
        switch tile.kind {
        case .application:
            // Not for Jetty Prime's own tile, which opens Settings: raising one of its
            // own windows through Accessibility from the main thread would wait out
            // the timeout, since this thread is the one that answers.
            guard preferences.windowPreviewMode != .off, tile.isRunning, let pid = pid(for: tile),
                  pid != ProcessInfo.processInfo.processIdentifier else { return nil }
            return .windows
        case .folder:
            return liveURL(for: tile) != nil ? .folder : nil
        default:
            return nil
        }
    }

    /// Hover entered/left a tile: show that tile's preview (a running app's windows, or a
    /// folder's contents) after a short dwell. Clicking still opens the tile — a folder
    /// opens in Finder — so both are available. Mirrors the window-peek dwell/grace so
    /// moving into the popover keeps it up.
    private func handleTileHover(_ tile: DockTile, entered: Bool, displayUUID: String) {
        if entered {
            guard hoverPreview(for: tile) != nil else { return }
            hoveredPreviewTile = tile
            hoveredPreviewDisplayUUID = displayUUID
        } else if hoveredPreviewTile?.id == tile.id, hoveredPreviewDisplayUUID == displayUUID {
            hoveredPreviewTile = nil      // only clear when *this* tile is the one we're tracking
            hoveredPreviewDisplayUUID = nil
        }
        scheduleApplyPreview()
    }

    private func scheduleApplyPreview() {
        peekWork?.cancel()
        // Retarget an already-open preview almost immediately; require a short dwell
        // before the first open so a quick pass over the dock doesn't pop one.
        let anyOpen = windowPeek.isOpen || folderStack.isOpen
        let work = DispatchWorkItem { [weak self] in self?.applyPreview() }
        peekWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (anyOpen ? 0.06 : 0.45), execute: work)
    }

    private func applyPreview() {
        guard !contextMenuOpen else { return }
        guard let tile = hoveredPreviewTile, let kind = hoverPreview(for: tile) else {
            windowPeek.scheduleHide()
            folderStack.scheduleHide()
            return
        }
        // Only one preview at a time — switching kinds dismisses the other immediately.
        switch kind {
        case .windows:
            folderStack.close()
            guard let pid = pid(for: tile) else { windowPeek.scheduleHide(); return }
            presentWindowPeek(tile: tile, pid: pid)
        case .folder:
            windowPeek.hide()
            presentFolderStack(for: tile)
        }
    }

    private func presentWindowPeek(tile: DockTile, pid: pid_t) {
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main else { return }
        let uuid = registry.key(for: screen)
        // The popover belongs to a *visible* dock: a stale hover (the exit event can
        // be lost when the panel goes click-through on hide) must not open it over a
        // hidden dock — or over a display with no dock at all.
        guard let panel = panels[uuid], panel.isRevealed else { return }
        let edge = effectiveAnchor(forUUID: uuid).edge
        let dock = panel.revealedDockStripFrame
        // Anchor to the app's icon (not the cursor) so the selector doesn't track the mouse.
        let anchor = tileAnchor(for: tile, edge: edge, dock: dock) ?? mouse
        let name = tile.displayName.isEmpty ? "Windows" : tile.displayName
        windowPeek.show(pid: pid, appName: name, near: anchor, dock: dock,
                        screen: screen, edge: edge, mode: preferences.windowPreviewMode)
        if windowPeek.isOpen { holdPreviewDock(uuid: uuid) }
    }

    /// The screen-space centre of `tile`'s icon along the dock axis, so the peek anchors
    /// to the app rather than the pointer. Mirrors `DockView.tileCenters` plus the
    /// centred slot-stack layout (magnification headroom `extra` + leading padding).
    private func tileAnchor(for tile: DockTile, edge: DockEdge, dock: CGRect) -> CGPoint? {
        let base = CGFloat(preferences.iconSize)
        let spacing = CGFloat(preferences.tileSpacing)
        let clockFactor = DockLayout.clockTileWidthFactor(zoom: CGFloat(preferences.effectiveClockZoom),
                                                          face: preferences.clockFace)
        var cursor: CGFloat = 0
        var centerAlong: CGFloat?
        for t in model.tiles {
            let extent = DockLayout.tileExtent(kind: t.kind, baseSize: base, edge: edge,
                                               clockWidthFactor: clockFactor).along
            if t.id == tile.id { centerAlong = cursor + extent / 2; break }
            cursor += extent + spacing
        }
        guard let centerAlong else { return nil }
        // The same along-axis headroom the panel budgets (widest tile), so the anchor
        // stays aligned with the centered content — keep in sync with `activeGlows`.
        let widest = edge.isHorizontal
            ? DockLayout.widestTileFactor(kinds: model.tiles.map(\.kind), clockWidthFactor: clockFactor) : 1
        let extra = DockLayout.magnificationAlongExtra(iconSize: base,
                                                       magnification: preferences.effectiveMagnification,
                                                       widestFactor: widest)
        let leading = extra / 2 + DockView.padding
        switch edge {
        case .bottom, .top: return CGPoint(x: dock.minX + leading + centerAlong, y: dock.midY)
        case .left, .right: return CGPoint(x: dock.midX, y: dock.maxY - (leading + centerAlong))
        }
    }

    /// The process id behind a running app tile (running-only tiles carry it directly;
    /// pinned-and-running ones resolve it from the bundle id).
    private func pid(for tile: DockTile) -> pid_t? {
        if let pid = tile.pid { return pid }
        if let bundleID = tile.bundleIdentifier,
           let running = runningApps.runningApplication(bundleIdentifier: bundleID) {
            return running.processIdentifier
        }
        return nil
    }

    /// Pins file/folder/app URLs dropped onto the dock strip or the edge drag-sensor,
    /// skipping any already-pinned target so a repeat drop doesn't duplicate a tile.
    private func pinDroppedURLs(_ urls: [URL]) {
        for url in urls where !isAlreadyPinned(url) {
            store.addItem(makePinnedItem(for: url))
        }
    }

    /// Removes a pinned item with the nostalgic Dock "poof" at the pointer (ND-5).
    private func removeItemWithPoof(_ id: UUID) {
        Poof.play(at: NSEvent.mouseLocation)
        store.removeItem(id: id)
    }

    /// Applies a drag-to-reorder: `orderedIDs` is the new order of the reorderable
    /// slots' backing items. Non-reorderable items (e.g. a hidden running-apps
    /// sentinel when running apps are off) keep their positions.
    private func reorder(to orderedIDs: [UUID]) {
        var items = store.items
        let idSet = Set(orderedIDs)
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // A damaged local document or a stale drag must never duplicate one
        // item at the expense of another.
        guard idSet.count == orderedIDs.count, byID.count == items.count,
              idSet.isSubset(of: byID.keys) else { return }
        let movablePositions = items.indices.filter { idSet.contains(items[$0].id) }
        let newMovable = orderedIDs.compactMap { byID[$0] }
        guard newMovable.count == movablePositions.count else { return }
        for (position, item) in zip(movablePositions, newMovable) { items[position] = item }
        store.setItems(items)
    }

    /// The tile's *live* URL — resolved through the store's bookmark (so a moved
    /// file/app is found) with the freshened bookmark persisted (ISSUE-7), falling
    /// back to the tile's stored URL for running-only tiles with no backing item.
    private func liveURL(for tile: DockTile) -> URL? {
        if let id = tile.itemID, let url = store.resolvedURL(forItemID: id) { return url }
        return tile.url
    }

    private func open(_ tile: DockTile) {
        // Prefer the click event's own flags over polling the hardware state, so a
        // quick ⌘-tap still counts even if the key is released before this runs.
        let modifiers = Self.clickModifiers(NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags)
        // A click dismisses any hover-opened folder stack, except on a folder tile,
        // whose own click action decides about its stack.
        if tile.kind != .folder { folderStack.close() }
        switch tile.kind {
        case .application:
            // Jetty Prime's own tile (Show Dock icon): opening Settings is the one
            // useful thing a click can do, as when the app is opened again.
            if let ownBundleID = Bundle.main.bundleIdentifier, tile.bundleIdentifier == ownBundleID,
               let onOpenSettings {
                onOpenSettings()
                return
            }
            performAppClick(preferences[keyPath: AppClickSlot(modifiers).preference], on: tile)
        case .folder:
            performFolderClick(preferences[keyPath: FolderClickSlot(modifiers).preference], on: tile)
        case .file, .url:
            // ⌘-click is the "Show in Finder" shortcut, like the system Dock.
            if modifiers.contains(.command), let url = showInFinderURL(for: tile) {
                revealInFinder(url)
                return
            }
            openItem(tile)
        case .shortcut:
            // ⌘-click opens the shortcut for editing, like ⌘-click shows a file.
            if modifiers.contains(.command) {
                editShortcut(tile)
            } else if let itemID = tile.itemID, shortcutRuns[itemID] != nil {
                // Already running: a double-click must not run it twice. The context
                // menu's Run Shortcut still starts another run on purpose.
                return
            } else {
                runShortcut(tile)
            }
        case .trash:
            AppLauncher.openTrash()
        case .clock:
            openCalendar()
        case .worldClock:
            openClock()
        case .battery:
            openURLString("x-apple.systempreferences:com.apple.preference.battery")
        case .systemMonitor:
            openActivityMonitor()
        case .weather:
            // Honor the offline glyph's "tap to retry" tooltip: while the weather is
            // unavailable, a tap retries the fetch instead of opening the Weather app
            // (FAB-B19). `isUnavailable` matches exactly the state that shows the glyph.
            let weather = WeatherService.shared
            if weather.isUnavailable(latitude: preferences.weatherLatitude,
                                     longitude: preferences.weatherLongitude,
                                     celsius: preferences.weatherUseCelsius) {
                weather.refresh(latitude: preferences.weatherLatitude,
                                longitude: preferences.weatherLongitude,
                                celsius: preferences.weatherUseCelsius)
            } else {
                openWeatherApp()
            }
        case .nowPlaying:
            openMusicApp()
        case .pomodoro:
            PomodoroTimer.shared.tap()
            return   // the timer toggles in place; keep the dock as-is
        case .jettyMenu:
            openJettyMenu(from: tile)
            return   // don't hide the dock; the menu is its own panel
        case .minimizedWindow:
            restoreMinimizedWindows(from: tile, modifiers: modifiers)
        case .handoff:
            continueHandoff(tile)
        case .separator, .spacer, .smallSpacer, .runningApps:
            return
        }
        // Don't hide on click — the dock stays put until the pointer leaves it, then the
        // auto-hide pointer-tracking takes over. Hiding on launch felt abrupt.
    }

    /// The modifiers that choose a click's action, from AppKit's flags.
    private static func clickModifiers(_ flags: NSEvent.ModifierFlags) -> ClickModifiers {
        var modifiers: ClickModifiers = []
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        if flags.contains(.command) { modifiers.insert(.command) }
        return modifiers
    }

    /// Runs an app tile's click action (General ▸ App Clicks) against the app's
    /// current state. A bundle-less running app (no bundle id or app URL) is found
    /// by its PID (ISSUE-1).
    private func performAppClick(_ action: AppClickAction, on tile: DockTile) {
        let running = runningApplication(for: tile)
        let plan = action.plan(isRunning: running != nil, isHidden: running?.isHidden ?? false)
        // The dock panel never activates Jetty Prime, so this is still the app the
        // user was in when they clicked.
        let previous = NSWorkspace.shared.frontmostApplication
        let appURL = self.appURL(for: tile)
        if plan.bringsAppForward, let appURL {
            let name = tile.displayName.isEmpty ? appURL.deletingPathExtension().lastPathComponent : tile.displayName
            RecentAppsStore.shared.record(name: name, bundleID: tile.bundleIdentifier, url: appURL)
        }

        switch plan.primary {
        case .launch:
            guard let appURL else { return }
            let bundleID = tile.bundleIdentifier
            beginLaunchBounce(bundleID: bundleID)
            AppLauncher.launchApplication(at: appURL) { [weak self] app, error in
                // Launch Services answers once the launch has started, often before
                // the app has finished launching.
                guard error == nil, let app else {
                    self?.endLaunchBounce(bundleID: bundleID)
                    return
                }
                self?.endLaunchBounceWhenFinished(app, bundleID: bundleID)
                // Hide only once something actually opened: a launch that failed
                // (a deleted app, an unmounted drive) must not hide the apps around it.
                Self.hide(plan.hiding, previous: previous, keeping: app)
            }
            return
        case .activate(let allWindows):
            if let running { AppLauncher.activate(running, allWindows: allWindows) }
        case .reopen(let allWindows):
            if let running { AppLauncher.reopen(running, allWindows: allWindows) }
        case .hide:
            if let running { AppLauncher.hide(running) }
        case .quit:
            if let running { AppLauncher.quit(running) }
        case .showInFinder:
            if let url = showInFinderURL(for: tile) {
                revealInFinder(url)
            } else if let running {
                // A process with no app bundle has nothing to show in Finder; bring it
                // forward instead, as ⌘-click always did.
                AppLauncher.activate(running)
            }
        case .nothing:
            break
        }

        Self.hide(plan.hiding, previous: previous, keeping: running)
    }

    /// A click action's hiding step (⌥-click's Hide Previous, ⌥⌘-click's Hide Others).
    private static func hide(_ hiding: AppClickPlan.Hiding, previous: NSRunningApplication?,
                             keeping shown: NSRunningApplication?) {
        switch hiding {
        case .none:
            break
        case .previous:
            if let previous { AppLauncher.hidePrevious(previous, keeping: shown) }
        case .others:
            AppLauncher.hideOtherApplications(keeping: shown)
        }
    }

    // MARK: Launch bounce

    /// How long a tile bounces at most, in case an app never reports that it has
    /// finished launching.
    private static let launchBounceTimeout: TimeInterval = 30

    /// Bounces the tiles of the app with `bundleID` until it finishes launching
    /// (Appearance ▸ Bounce apps while they open).
    private func beginLaunchBounce(bundleID: String?) {
        guard preferences.bounceWhileLaunching, let bundleID else { return }
        model.setLaunching(true, bundleID: bundleID)
        launchBounceTimeouts[bundleID]?.cancel()
        let timeout = DispatchWorkItem { [weak self] in self?.endLaunchBounce(bundleID: bundleID) }
        launchBounceTimeouts[bundleID] = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.launchBounceTimeout, execute: timeout)
    }

    private func endLaunchBounce(bundleID: String?) {
        guard let bundleID else { return }
        launchBounceTimeouts.removeValue(forKey: bundleID)?.cancel()
        launchObservations.removeValue(forKey: bundleID)?.forEach { $0.invalidate() }
        model.setLaunching(false, bundleID: bundleID)
    }

    /// Ends the bounce once `app` has finished launching or quit. macOS posts no launch
    /// notifications for menu-bar (LSUIElement) apps, which would otherwise bounce
    /// until the timeout, so this watches the app itself.
    private func endLaunchBounceWhenFinished(_ app: NSRunningApplication, bundleID: String?) {
        guard let bundleID, model.launchingBundleIDs.contains(bundleID) else { return }
        guard !app.isFinishedLaunching, !app.isTerminated else {
            endLaunchBounce(bundleID: bundleID)
            return
        }
        // KVO can report from any thread; the bounce state lives on the main one.
        let end: (NSRunningApplication) -> Void = { [weak self] app in
            guard app.isFinishedLaunching || app.isTerminated else { return }
            DispatchQueue.main.async { self?.endLaunchBounce(bundleID: bundleID) }
        }
        launchObservations.removeValue(forKey: bundleID)?.forEach { $0.invalidate() }
        // `.initial` also covers a launch that finished between the check above and here.
        launchObservations[bundleID] = [
            app.observe(\.isFinishedLaunching, options: [.initial]) { app, _ in end(app) },
            app.observe(\.isTerminated, options: [.initial]) { app, _ in end(app) },
        ]
    }

    // MARK: Shortcuts

    /// Runs a shortcut tile's shortcut in the background. The tile counts as running
    /// (and bounces, if opening apps bounce) for at most `launchBounceTimeout`, and a
    /// failure is shown in an alert.
    private func runShortcut(_ tile: DockTile) {
        guard let arguments = ShortcutsCLI.runArguments(name: tile.shortcutName,
                                                        identifier: tile.shortcutIdentifier) else { return }
        let name = tile.displayName.isEmpty ? (tile.shortcutName ?? "The shortcut") : tile.displayName
        let run = UUID()
        // Tracked whatever the bounce setting: it also stops a double-click running the
        // shortcut twice, and tells VoiceOver the shortcut is running.
        if let itemID = tile.itemID {
            shortcutRuns[itemID] = run
            model.setShortcutRunning(true, itemID: itemID)
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.launchBounceTimeout) { [weak self] in
                self?.endShortcutBounce(itemID: itemID, run: run)
            }
        }
        ShortcutsCLI.run(arguments: arguments) { [weak self] failure in
            if let itemID = tile.itemID { self?.endShortcutBounce(itemID: itemID, run: run) }
            if let failure { self?.reportShortcutFailure(failure, name: name) }
        }
    }

    /// Stops a shortcut tile's bounce, but only for its latest run: an earlier run
    /// that finishes first must not cut a later one's bounce short.
    private func endShortcutBounce(itemID: UUID, run: UUID) {
        guard shortcutRuns[itemID] == run else { return }
        shortcutRuns[itemID] = nil
        model.setShortcutRunning(false, itemID: itemID)
    }

    /// Opens the shortcut in the Shortcuts app (`ShortcutsCLI.editURL`).
    private func editShortcut(_ tile: DockTile) {
        if let url = ShortcutsCLI.editURL(name: tile.shortcutName) { NSWorkspace.shared.open(url) }
    }

    private func reportShortcutFailure(_ failure: ShortcutsCLI.Failure, name: String) {
        let alert = NSAlert()
        alert.messageText = "“\(name)” stopped before it finished"
        alert.informativeText = failure.message
        alert.addButton(withTitle: "OK")
        presentLateAlert(alert)
    }

    /// Shows an alert about something that finished long after the click (a shortcut,
    /// an eject), then hands focus back to the app the user was in: the dock must
    /// never keep it (the panels are non-activating for that reason).
    private func presentLateAlert(_ alert: NSAlert) {
        let previous = NSWorkspace.shared.frontmostApplication
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
        guard let previous, previous.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              !previous.isTerminated else { return }
        AppLauncher.activate(previous, allWindows: false)
    }

    /// The app bundle a tile opens: its live (bookmark-resolved) URL, else the one
    /// Launch Services has for its bundle id.
    private func appURL(for tile: DockTile) -> URL? {
        liveURL(for: tile) ?? tile.bundleIdentifier.flatMap {
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)
        }
    }

    /// Runs a folder tile's click action (General ▸ Folder Clicks).
    private func performFolderClick(_ action: FolderClickAction, on tile: DockTile) {
        switch action {
        case .openInFinder:
            folderStack.close()
            openItem(tile)
        case .showInFinder:
            folderStack.close()
            if let url = showInFinderURL(for: tile) { revealInFinder(url) }
        case .showContents:
            // Keeps a stack that pointing at the folder already opened, rather than
            // rebuilding it.
            presentFolderStack(for: tile)
        case .nothing:
            break
        }
    }

    /// Opens a file, folder or link tile's target in Finder or its default app.
    private func openItem(_ tile: DockTile) {
        if let url = liveURL(for: tile) { NSWorkspace.shared.open(url) }
    }

    /// Shows the folder-stack contents popover for a folder tile (on hover, or from the
    /// context menu), anchored to the tile on the screen it's on and oriented to that
    /// display's dock edge (MF-2).
    private func presentFolderStack(for tile: DockTile) {
        guard let url = liveURL(for: tile) else { return }
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main else { return }
        let uuid = registry.key(for: screen)
        // Same visibility rule as the window-peek: never present over a hidden dock.
        guard let panel = panels[uuid], panel.isRevealed else { return }
        let edge = effectiveAnchor(forUUID: uuid).edge
        // Place the popover clear of the dock strip, anchored to the folder's icon (like
        // the window-peek) so it sits above the tile rather than tracking the cursor.
        let dock = panel.revealedDockStripFrame
        let anchor = tileAnchor(for: tile, edge: edge, dock: dock) ?? mouse
        folderStack.show(folder: url, style: tile.folderDisplay ?? .grid,
                         near: anchor, dock: dock, screen: screen, edge: edge)
        if folderStack.isOpen { holdPreviewDock(uuid: uuid) }
    }

    private func handleDrop(_ urls: [URL], on tile: DockTile) {
        switch tile.kind {
        case .application:
            if let appURL = tile.url ?? tile.bundleIdentifier.flatMap({ NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }) {
                AppLauncher.open(urls, withApplicationAt: appURL)
            }
        case .trash:
            dropOnTrash(urls)
        default:
            // Dropped on a non-app tile → pin the files to the dock, skipping any
            // already-pinned URL so a repeat drop doesn't create duplicate tiles.
            for url in urls where !isAlreadyPinned(url) {
                store.addItem(makePinnedItem(for: url))
            }
        }
    }

    /// Trashes dropped files and ejects dropped volumes, as the macOS Dock does. The
    /// startup volume is refused with a beep.
    private func dropOnTrash(_ urls: [URL]) {
        let plan = TrashDrop.plan(for: urls, kind: VolumeEjector.kind(of:))
        if plan.refused { NSSound.beep() }
        for ejection in plan.eject {
            VolumeEjector.eject(ejection) { [weak self] error in
                if let error { self?.reportEjectFailure(error, volume: ejection.url) }
            }
        }
        if AppLauncher.moveToTrash(plan.trash) > 0 {
            // Our own action changed the Trash — resolve immediately rather
            // than waiting on the vnode watch.
            refreshTrashState()
        }
    }

    private func reportEjectFailure(_ error: Error, volume: URL) {
        let alert = NSAlert()
        alert.messageText = "“\(FileManager.default.displayName(atPath: volume.path))” wasn’t ejected"
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: "OK")
        presentLateAlert(alert)
    }

    /// A file drag entered or left a tile. Pausing on a folder tile opens the folder
    /// in Finder after the system's spring-loading delay (`SpringLoading`), so the
    /// drag can go on into it, as in the macOS Dock.
    private func handleDropHover(over tile: DockTile, targeted: Bool) {
        guard targeted else {
            // Leaving one tile can be reported after entering the next, so only a
            // spring pending for this tile is cancelled.
            if springTileID == tile.id { cancelSpring() }
            return
        }
        cancelSpring()
        guard tile.kind == .folder, let delay = SpringLoading.delay(in: .standard) else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.springWork = nil
            self.springTileID = nil
            self.folderStack.close()
            self.openItem(tile)
        }
        springWork = work
        springTileID = tile.id
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func cancelSpring() {
        springWork?.cancel()
        springWork = nil
        springTileID = nil
    }

    private func makePinnedItem(for url: URL) -> DockItem {
        var item = DockItem.fromFileURL(url)
        item.bookmark = BookmarkResolver.bookmark(for: url)
        return item
    }

    private static func isTrashItem(_ item: DockItem) -> Bool {
        item.kind == .trash || item.url.map(TrashLocations.isTrashURL) == true
    }

    /// Whether a file/folder URL is already pinned (compared by standardized path).
    private func isAlreadyPinned(_ url: URL) -> Bool {
        if TrashLocations.isTrashURL(url) {
            return store.items.contains(where: Self.isTrashItem)
        }
        let target = url.standardizedFileURL
        return store.items.contains { $0.url?.standardizedFileURL == target }
    }

    // MARK: Context menu

    private func contextActions(for tile: DockTile, purpose: DockContextAction.Purpose) -> [DockContextAction] {
        var actions: [DockContextAction] = []
        switch tile.kind {
        case .application:
            let bundleID = tile.bundleIdentifier
            let appURL = tile.url ?? bundleID.flatMap {
                NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)
            }
            let running = runningApplication(for: tile)
            if let running, running.processIdentifier == ProcessInfo.processInfo.processIdentifier {
                // Jetty Prime's own tile (Show Dock icon). Hide would hide every dock, and
                // Force Quit would skip giving the user's macOS Dock settings back.
                actions.append(DockContextAction(title: "Settings…") { [weak self] in self?.onOpenSettings?() })
                actions.append(DockContextAction(title: "Quit Jetty Prime", isDestructive: true) {
                    NSApp.terminate(nil)
                })
                actions.append(.separator)
            } else if let running {
                if purpose == .menu { actions += dockMenuActions(for: running) }
                actions.append(DockContextAction(title: "Show") { AppLauncher.activate(running) })
                actions.append(DockContextAction(title: running.isHidden ? "Unhide" : "Hide") {
                    if running.isHidden { running.unhide() } else { AppLauncher.hide(running) }
                })
                actions.append(DockContextAction(title: "Quit", isDestructive: true) {
                    AppLauncher.quit(running)
                })
                actions.append(forceQuitAction(for: running, name: tile.displayName))
                actions.append(.separator)
            } else {
                actions.append(DockContextAction(title: "Open") { [weak self] in
                    self?.performAppClick(.showAllWindows, on: tile)
                })
            }
            if let itemID = tile.itemID {
                actions.append(DockContextAction(title: "Remove from Dock", isDestructive: true) { [weak self] in
                    self?.removeItemWithPoof(itemID)
                })
            } else if appURL != nil {
                actions.append(DockContextAction(title: "Keep in Dock") { [weak self] in self?.pin(tile) })
            }
            // A running-only tile can be left out for good (Settings ▸ General lists them).
            if tile.itemID == nil, let bundleID {
                actions.append(DockContextAction(title: "Don’t Show When Running") { [weak self] in
                    self?.excludeFromRunningApps(bundleID)
                })
            }
            // Offer the item exactly when Cmd-click could resolve a URL, so both
            // entry points stay symmetric.
            if showInFinderURL(for: tile) != nil {
                // Resolve at click time (bookmark/live URL), like Cmd-click does.
                actions.append(DockContextAction(title: "Show in Finder") { [weak self] in
                    if let url = self?.showInFinderURL(for: tile) {
                        self?.revealInFinder(url)
                    }
                })
            }
        case .file, .folder, .url:
            // Not `open(tile)`: a folder's click action may be set to something else.
            actions.append(DockContextAction(title: tile.kind == .folder ? "Open in Finder" : "Open") { [weak self] in
                self?.openItem(tile)
            })
            if tile.kind == .folder {
                actions.append(DockContextAction(title: "Show Contents") { [weak self] in self?.presentFolderStack(for: tile) })
            }
            if showInFinderURL(for: tile) != nil {
                actions.append(DockContextAction(title: "Show in Finder") { [weak self] in
                    if let url = self?.showInFinderURL(for: tile) {
                        self?.revealInFinder(url)
                    }
                })
            }
            if let itemID = tile.itemID {
                actions.append(.separator)
                actions.append(DockContextAction(title: "Remove from Dock", isDestructive: true) { [weak self] in
                    self?.removeItemWithPoof(itemID)
                })
            }
        case .shortcut:
            actions.append(DockContextAction(title: "Run Shortcut") { [weak self] in self?.runShortcut(tile) })
            actions.append(DockContextAction(title: "Edit in Shortcuts") { [weak self] in self?.editShortcut(tile) })
            if let itemID = tile.itemID {
                actions.append(.separator)
                actions.append(DockContextAction(title: "Remove from Dock", isDestructive: true) { [weak self] in
                    self?.removeItemWithPoof(itemID)
                })
            }
        case .trash:
            actions.append(DockContextAction(title: "Open Trash") { AppLauncher.openTrash() })
            actions.append(DockContextAction(title: "Empty Trash…", isDestructive: true) { [weak self] in
                self?.confirmAndEmptyTrash()
            })
        case .clock:
            actions.append(DockContextAction(title: "Open Calendar") { [weak self] in self?.openCalendar() })
        case .worldClock:
            actions.append(DockContextAction(title: "Open Clock") { [weak self] in self?.openClock() })
        case .battery:
            actions.append(DockContextAction(title: "Open Battery Settings") { [weak self] in
                self?.openURLString("x-apple.systempreferences:com.apple.preference.battery")
            })
        case .systemMonitor:
            actions.append(DockContextAction(title: "Open Activity Monitor") { [weak self] in self?.openActivityMonitor() })
        case .weather:
            actions.append(DockContextAction(title: "Open Weather") { [weak self] in self?.openWeatherApp() })
            // Open-Meteo's CC BY 4.0 terms ask for a linked credit next to its data.
            actions.append(DockContextAction(title: WeatherService.attribution) {
                NSWorkspace.shared.open(WeatherService.attributionURL)
            })
        case .nowPlaying:
            actions.append(DockContextAction(title: "Open Music") { [weak self] in self?.openMusicApp() })
        case .pomodoro:
            actions.append(DockContextAction(title: PomodoroTimer.shared.isRunning ? "Pause" : "Start") {
                PomodoroTimer.shared.tap()
            })
            actions.append(DockContextAction(title: "Reset") { PomodoroTimer.shared.reset() })
        case .jettyMenu:
            actions.append(DockContextAction(title: "Open Jetty Menu") { [weak self] in self?.openJettyMenu(from: tile) })
        case .handoff:
            actions.append(DockContextAction(title: "Open") { [weak self] in self?.continueHandoff(tile) })
        case .minimizedWindow:
            actions.append(DockContextAction(title: "Restore Window") { [weak self] in
                self?.restoreMinimizedWindows(from: tile, modifiers: [])
            })
            if let pid = tile.pid, minimizedWindows.windows.filter({ $0.pid == pid }).count > 1 {
                actions.append(DockContextAction(title: "Restore All Windows of This App") { [weak self] in
                    self?.restoreMinimizedWindows(from: tile, modifiers: [.option])
                })
            }
        case .separator, .spacer, .smallSpacer:
            // Spacers draw nothing and a divider can hide its line, so the dock
            // offers a way to remove one without a trip to Settings.
            if let itemID = tile.itemID {
                actions.append(DockContextAction(title: "Remove from Dock", isDestructive: true) { [weak self] in
                    self?.removeItemWithPoof(itemID)
                })
            }
        case .runningApps:
            break
        }
        return actions
    }

    /// The on-disk target a Cmd-click reveals in Finder — the same URL the context
    /// menu's "Show in Finder" action uses, so both paths stay in sync (apps resolve
    /// through the live/bookmark URL like launching does).
    private func showInFinderURL(for tile: DockTile) -> URL? {
        switch tile.kind {
        case .application:
            if let url = liveURL(for: tile), url.isFileURL { return url }
            return tile.bundleIdentifier.flatMap {
                NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)
            }
        case .file, .folder, .url:
            let url = liveURL(for: tile) ?? tile.url
            return url?.isFileURL == true ? url : nil
        default:
            return nil
        }
    }

    /// Reveals `url` in Finder; if the target was moved/trashed since resolution,
    /// reveals its parent folder instead of failing silently.
    private func revealInFinder(_ url: URL) {
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
            return
        }
        // Target is gone — open its parent folder so the user can see what's
        // still there (activateFileViewerSelecting would select the parent
        // inside its own parent instead of showing its contents).
        let parent = url.deletingLastPathComponent()
        guard FileManager.default.fileExists(atPath: parent.path) else { return }
        NSWorkspace.shared.open(parent, configuration: NSWorkspace.OpenConfiguration(),
                                completionHandler: nil)
    }

    private func runningApplication(for tile: DockTile) -> NSRunningApplication? {
        if let pid = tile.pid {
            return runningApps.runningApplication(pid: pid)
        }
        return tile.bundleIdentifier.flatMap {
            runningApps.runningApplication(bundleIdentifier: $0)
        }
    }

    private func forceQuitAction(for application: NSRunningApplication,
                                 name: String) -> DockContextAction {
        DockContextAction(title: "Force Quit…", isDestructive: true) { [weak self] in
            self?.confirmForceQuit(application, name: name)
        }
    }

    private func confirmForceQuit(_ application: NSRunningApplication, name: String) {
        let appName = name.isEmpty ? (application.localizedName ?? "this app") : name
        let appToRestore = NSWorkspace.shared.frontmostApplication
        var forceQuitAccepted = false
        defer {
            if let appToRestore, !appToRestore.isTerminated,
               !(forceQuitAccepted && appToRestore.processIdentifier == application.processIdentifier) {
                AppLauncher.activate(appToRestore)
            } else if let finder = NSRunningApplication.runningApplications(
                withBundleIdentifier: "com.apple.finder").first {
                AppLauncher.activate(finder)
            }
        }
        let alert = NSAlert()
        alert.messageText = "Force Quit \(appName)?"
        alert.informativeText = "The app will quit immediately. Unsaved changes will be lost."
        alert.addButton(withTitle: "Force Quit")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn, !application.isTerminated else { return }
        guard AppLauncher.forceQuit(application) else {
            let failure = NSAlert()
            failure.messageText = "Could Not Force Quit \(appName)"
            failure.informativeText = "The app may already have quit, or macOS refused the request."
            failure.addButton(withTitle: "OK")
            failure.runModal()
            runningApps.refresh()
            return
        }
        forceQuitAccepted = true
    }

    private func confirmAndEmptyTrash() {
        let alert = NSAlert()
        alert.messageText = "Empty Trash?"
        alert.informativeText = "Are you sure you want to permanently empty the Trash?"
        alert.addButton(withTitle: "Empty Trash")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        PowerCommandRunner.run(.emptyTrash)
    }

    private func excludeFromRunningApps(_ bundleID: String) {
        guard !preferences.excludedRunningApps.contains(bundleID) else { return }
        preferences.excludedRunningApps.append(bundleID)
    }

    private func pin(_ tile: DockTile) {
        guard tile.kind == .application else { return }
        let url = tile.url ?? tile.bundleIdentifier.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
        guard let url else { return }
        // Don't double-pin an app that's already in the dock.
        if let bundleID = tile.bundleIdentifier, store.contains(bundleIdentifier: bundleID) { return }
        // Capture a bookmark (like ItemsView / drag-to-pin do) so the pin tracks the
        // app being moved or renamed, not just its current path.
        var item = DockItem.application(at: url, name: tile.displayName, bundleIdentifier: tile.bundleIdentifier)
        item.bookmark = BookmarkResolver.bookmark(for: url)
        store.addItem(item)
    }

    // MARK: Hotkeys / menu

    /// (Re)registers the user-configurable global hotkeys from preferences. A
    /// disabled or modifier-less binding is unregistered rather than registered, so
    /// the user can turn a shortcut off entirely (MF-6).
    private func registerHotkeys() {
        let toggle = preferences.toggleHotkey
        if toggle.isValid {
            toggleHotkey.onPressed = { [weak self] in self?.toggleAllDocks() }
            toggleHotkey.register(toggle.combo)
        } else {
            toggleHotkey.unregister()
        }

        let menu = preferences.menuHotkey
        if menu.isValid {
            menuHotkey.onPressed = { [weak self] in self?.openJettyMenu() }
            menuHotkey.register(menu.combo)
        } else {
            menuHotkey.unregister()
        }
    }

    /// Global toggle: if *any* panel is revealed, hide them all; otherwise reveal them
    /// all. Toggling each panel independently would swap mixed states (hide the one the
    /// pointer revealed while revealing the rest) — not what the user means (M34).
    func toggleAllDocks() {
        // An explicit toggle ends Hide All Docks.
        if docksHeldHidden {
            showAllDocks()
            return
        }
        if panels.values.contains(where: { $0.isRevealed }) {
            panels.values.forEach { $0.hideForToggle() }
        } else {
            panels.values.forEach { $0.reveal() }
        }
    }

    /// Hide All Docks (menu bar, Shortcuts): every dock stays hidden, even at the
    /// screen edge, until shown again. Not saved, so a relaunch shows the docks.
    private(set) var docksHeldHidden = false

    func setDocksHeldHidden(_ held: Bool) {
        guard held != docksHeldHidden else { return }
        docksHeldHidden = held
        panels.values.forEach { $0.isHeldHidden = held }
        if !held {
            panels.values.forEach { $0.revealIfAlwaysShown() }
        }
    }

    /// Shows every dock now, ending Hide All Docks.
    func showAllDocks() {
        setDocksHeldHidden(false)
        panels.values.forEach { $0.reveal() }
    }

    // MARK: System Dock and Reserve space

    /// Applies Hide the macOS Dock and Reserve space (General) after a launch, a display
    /// change or a settings change, as `SystemDockStep` decides.
    private func applySystemDockPreference(_ occasion: SystemDockStep.Occasion = .settingsChange) {
        systemDockModeWork?.cancel(); systemDockModeWork = nil
        let step = SystemDockStep.next(occasion: occasion, wantsManagement: preferences.manageSystemDock,
                                       desired: desiredSystemDockMode(), isManaging: systemDock.isManaging,
                                       current: systemDock.mode)
        switch step {
        case .keep:
            break
        case .restore:
            systemDock.restoreSystemDock()
        case .manage(let mode):
            systemDock.manage(mode)
        case .manageAfterPause:
            let work = DispatchWorkItem { [weak self] in
                self?.systemDockModeWork = nil
                self?.applySystemDockPreference(.reapply)
            }
            systemDockModeWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
            return
        }
        updateReservation()
    }

    /// Reserve space shows the macOS Dock on the edge of the dock on the main display
    /// (the one with the menu bar, where the macOS Dock sits by default), sized to the
    /// icons. Otherwise, when that dock is at the top, and when that display has no dock,
    /// the macOS Dock is hidden.
    private func desiredSystemDockMode() -> SystemDockMode {
        guard preferences.reserveSpace, let main = NSScreen.screens.first else { return .hidden }
        let mainUUID = registry.key(for: main)
        // No dock on the main display (turned off in Displays): nothing to reserve for.
        guard targetUUIDs().contains(mainUUID),
              let orientation = DockOrientation(edge: effectiveAnchor(forUUID: mainUUID).edge)
        else { return .hidden }
        return .reserving(orientation, tileSize: ReservedSpace.tileSize(forIconSize: preferences.iconSize))
    }

    /// Lays the dock on the display that shows the macOS Dock out in the Dock's strip,
    /// keeps it shown and covers the strip with the band, or undoes all three. While
    /// reserving it rechecks every two seconds, because the macOS Dock takes a moment
    /// to come back after a restart and can move to another display.
    private func updateReservation() {
        guard systemDock.isManaging, case .reserving(let orientation, _) = systemDock.mode else {
            endReservation()
            return
        }
        let displays = registry.allUUIDs().compactMap { uuid -> ReservedSpace.Display? in
            guard let screen = registry.screen(forUUID: uuid) else { return nil }
            return ReservedSpace.Display(id: uuid, frame: screen.frame, visibleFrame: screen.visibleFrame)
        }
        let edge = orientation.edge
        let dockDisplay = ReservedSpace.dockDisplay(among: displays, orientation: orientation)
        for (uuid, panel) in panels {
            guard let dockDisplay, dockDisplay.id == uuid, panel.anchor.edge == edge else {
                panel.reservedLayoutFrame = nil
                continue
            }
            panel.reservedLayoutFrame = ReservedSpace.layoutFrame(of: dockDisplay, edge: edge)
        }
        if let dockDisplay {
            reservedSpaceBand.show(covering: ReservedSpace.strip(of: dockDisplay, edge: edge), edge: edge)
        } else {
            reservedSpaceBand.hide()
        }
        guard reservationTimer == nil else { return }
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.updateReservation() }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        reservationTimer = timer
    }

    private func endReservation() {
        reservationTimer?.invalidate(); reservationTimer = nil
        panels.values.forEach { $0.reservedLayoutFrame = nil }
        reservedSpaceBand.hide()
    }

    // MARK: Minimized windows

    /// Show minimized windows (Settings ▸ Permissions): runs the model only while it's
    /// on. Each change rebuilds the tiles.
    private func configureMinimizedWindows() {
        guard preferences.showMinimizedWindows else {
            minimizedWindows.stop()
            return
        }
        guard !minimizedWindows.isRunning else { return }
        minimizedWindows.onChange = { [weak self] in self?.rebuildModel() }
        minimizedWindows.start()
    }

    /// A click restores the window; ⌥-click restores all of its app's minimized
    /// windows and ⌥⌘-click every minimized window, as in Jetty Pro.
    private func restoreMinimizedWindows(from tile: DockTile, modifiers: ClickModifiers) {
        guard let windowID = tile.windowID, let pid = tile.pid else { return }
        let targets: [MinimizedWindowInfo]
        if modifiers.contains(.option) && modifiers.contains(.command) {
            targets = minimizedWindows.windows
        } else if modifiers.contains(.option) {
            targets = minimizedWindows.windows.filter { $0.pid == pid }
        } else {
            targets = [MinimizedWindowInfo(windowID: windowID, pid: pid, bundleIdentifier: tile.bundleIdentifier,
                                           appName: tile.displayName, title: tile.displayName)]
        }
        // Restore the clicked window last, so it ends up in front.
        let ordered = targets.filter { $0.windowID != windowID } + targets.filter { $0.windowID == windowID }
        for window in ordered {
            WindowActions.unminimize(windowID: window.windowID, pid: window.pid)
        }
        minimizedWindows.scheduleRefresh()
    }

    // MARK: From the macOS Dock

    /// Show Handoff items (Settings ▸ Permissions): polls the macOS Dock only while
    /// it's on. Each change rebuilds the tiles.
    private func configureHandoffMonitoring() {
        guard preferences.showHandoffItems else {
            handoffMonitor.stop()
            return
        }
        guard !handoffMonitor.isRunning else { return }
        handoffMonitor.onChange = { [weak self] in self?.rebuildModel() }
        handoffMonitor.start()
    }

    /// Clicks the macOS Dock's Handoff item, which hands the activity over.
    private func continueHandoff(_ tile: DockTile) {
        let title = tile.displayName
        DispatchQueue.global(qos: .userInitiated).async {
            if !SystemDockReader.pressHandoffItem(titled: title) {
                NSLog("Jetty: the macOS Dock no longer offers Handoff for %@", title)
            }
        }
    }

    /// The app's own Dock menu items, read from the macOS Dock, each section followed
    /// by a separator. Empty unless Settings ▸ Permissions allows it. Reading shows the
    /// Dock's menu for a moment, so only the right-click menu asks.
    private func dockMenuActions(for app: NSRunningApplication) -> [DockContextAction] {
        guard preferences.showDockMenuItems else { return [] }
        var actions: [DockContextAction] = []
        for section in SystemDockReader.dockMenuSections(for: app) {
            for item in section {
                let choose: (() -> Void)? = item.isEnabled ? {
                    DispatchQueue.global(qos: .userInitiated).async {
                        SystemDockReader.pressDockMenuItem(item, for: app)
                    }
                } : nil
                actions.append(DockContextAction(title: item.title, id: "dockmenu-\(item.title)-\(item.occurrence)",
                                                 action: choose))
            }
            actions.append(.separator)
        }
        return actions
    }

    // MARK: Game Mode

    /// Hide during Game Mode (General): runs the monitor only while the option is on.
    private func configureGameModeMonitoring() {
        guard preferences.hideDuringGameMode else {
            gameModeMonitor.stop()   // reports the end, which releases the docks
            return
        }
        guard !gameModeMonitor.isRunning else { return }
        gameModeMonitor.onChange = { [weak self] active in self?.setDocksHeldForGame(active) }
        gameModeMonitor.start()
    }

    /// Holds every dock hidden while a game runs full screen. When the game ends, a
    /// dock that's always shown (auto-hide off) comes back, unless Hide All Docks
    /// still holds it.
    private func setDocksHeldForGame(_ held: Bool) {
        panels.values.forEach { $0.isGameHeld = held }
        if !held {
            panels.values.forEach { $0.revealIfAlwaysShown() }
        }
    }

    // MARK: Dock icon

    /// Show Dock icon (General, Shortcuts). Saved, so it outlasts a relaunch.
    func setShowsDockIcon(_ show: Bool) {
        preferences.showDockIcon = show
    }

    func toggleDockIcon() {
        preferences.showDockIcon.toggle()
    }

    /// Applies Show Dock icon: Jetty Prime switches to the `.regular` policy and lists
    /// itself among the running apps, like any app with a Dock icon.
    private func applyDockIconPreference() {
        let show = preferences.showDockIcon
        guard show != NSApplication.showsDockIcon || show != runningApps.includesOwnApp else { return }
        NSApp.applyDockIconPreference(show)
        runningApps.includesOwnApp = show
    }

    func openJettyMenu() {
        // Open on the screen the pointer is on (where the Jetty button was clicked, or
        // where the menu hotkey was pressed), not always the primary display.
        let point = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) }
            ?? NSScreen.main ?? NSScreen.screens.first
        jettyMenu.toggle(on: screen)
    }

    /// Opens the menu anchored next to the clicked Jetty tile, like a pop-up menu.
    /// The hotkey / status-item paths use `openJettyMenu()`, which centers it.
    private func openJettyMenu(from tile: DockTile) {
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) })
            ?? NSScreen.main else { openJettyMenu(); return }
        let uuid = registry.key(for: screen)
        let edge = effectiveAnchor(forUUID: uuid).edge
        let dock = panels[uuid]?.revealedDockStripFrame ?? CGRect(origin: mouse, size: .zero)
        // Anchor to the tile's icon (not the cursor), mirroring the hover previews.
        let anchor = tileAnchor(for: tile, edge: edge, dock: dock) ?? mouse
        jettyMenu.toggle(on: screen,
                         from: .init(point: anchor, dockFrame: dock, edge: edge))
    }

    private func openCalendar() {
        // Try known Calendar bundle ids, then the on-disk app, so a clock-tile click
        // never silently no-ops if Calendar was replaced/renamed (BUG-6).
        for bundleID in ["com.apple.iCal", "com.apple.Calendar"] {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                AppLauncher.launchApplication(at: url); return
            }
        }
        let path = "/System/Applications/Calendar.app"
        if FileManager.default.fileExists(atPath: path) {
            AppLauncher.launchApplication(at: URL(fileURLWithPath: path))
        }
    }

    /// Opens the system Clock app (world-clock tile), falling back to Calendar.
    private func openClock() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.clock") {
            AppLauncher.launchApplication(at: url)
        } else {
            openCalendar()
        }
    }

    /// Opens Activity Monitor (system-monitor tile).
    private func openActivityMonitor() {
        let path = "/System/Applications/Utilities/Activity Monitor.app"
        if FileManager.default.fileExists(atPath: path) {
            AppLauncher.launchApplication(at: URL(fileURLWithPath: path))
        }
    }

    /// Opens the Weather app (weather tile), falling back to a web forecast.
    private func openWeatherApp() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.weather") {
            AppLauncher.launchApplication(at: url)
        } else {
            openURLString("https://weather.com")
        }
    }

    /// Opens the Music app (now-playing tile).
    private func openMusicApp() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Music") {
            AppLauncher.launchApplication(at: url)
        }
    }

    private func openURLString(_ string: String) {
        if let url = URL(string: string) { NSWorkspace.shared.open(url) }
    }

    // MARK: First-run seed

    private func seedDefaultItems() {
        var items: [DockItem] = []
        let bundleIDs = ["com.apple.finder", "com.apple.Safari", "com.apple.mail", "com.apple.systempreferences"]
        for bundleID in bundleIDs {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                items.append(DockItem.application(at: url, bundleIdentifier: bundleID))
            }
        }
        items.append(DockItem(kind: .separator))
        items.append(DockItem(kind: .runningApps, displayName: "Running Apps"))
        items.append(DockItem(kind: .separator))
        items.append(DockItem(kind: .clock, displayName: "Clock"))
        items.append(DockItem(kind: .jettyMenu, displayName: "Jetty Menu"))
        items.append(DockItem(kind: .trash, displayName: "Trash"))
        store.setItems(items)
    }

    /// Ensures a `.runningApps` sentinel exists so the running-apps cluster is a
    /// reorderable unit. Migrates docs created before the sentinel (its absence made
    /// running apps a non-movable trailing block). Inserts it before the Trash if one
    /// is present, else at the end. No-op once present.
    private func ensureRunningSentinel() {
        guard !store.items.contains(where: { $0.kind == .runningApps }) else { return }
        var items = store.items
        let sentinel = DockItem(kind: .runningApps, displayName: "Running Apps")
        if let trashIndex = items.firstIndex(where: { $0.kind == .trash }) {
            items.insert(sentinel, at: trashIndex)
        } else {
            items.append(sentinel)
        }
        store.setItems(items)
    }
}
