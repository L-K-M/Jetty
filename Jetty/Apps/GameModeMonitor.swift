import AppKit

/// Watches for Game Mode as `GameModeHeuristic` infers it and reports changes, for
/// Hide during Game Mode (Settings ▸ General).
///
/// It rechecks when another app comes forward, the Space or the displays change, and
/// every two seconds while a game is frontmost, because a game going full screen in
/// its own window posts nothing else. It needs no permission: window bounds and
/// owners come from `CGWindowList`, which withholds only window titles.
final class GameModeMonitor {

    /// Called on the main thread when the inferred state changes.
    var onChange: ((Bool) -> Void)?

    private(set) var isGameModeActive = false

    private static let pollInterval: TimeInterval = 2
    private var workspaceObservers: [NSObjectProtocol] = []
    private var screenObserver: NSObjectProtocol?
    private var pollTimer: Timer?

    var isRunning: Bool { screenObserver != nil }

    func start() {
        guard !isRunning else { return }
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification,
                     NSWorkspace.activeSpaceDidChangeNotification] {
            workspaceObservers.append(workspaceCenter.addObserver(
                forName: name, object: nil, queue: .main) { [weak self] _ in self?.check() })
        }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main) { [weak self] _ in self?.check() }
        check()
    }

    /// Stops watching. Reports the end of Game Mode if it was on, so nothing stays held.
    func stop() {
        workspaceObservers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        workspaceObservers.removeAll()
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
        setPolling(false)
        setActive(false)
    }

    // MARK: Checking

    private func check() {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
            // Jetty Prime itself coming forward (the Jetty Menu) isn't a game, but
            // it also doesn't end a game that is still on screen behind it.
            if NSWorkspace.shared.frontmostApplication == nil { setPolling(false); setActive(false) }
            return
        }
        let info = app.bundleURL.flatMap { Bundle(url: $0)?.infoDictionary }
        let category = info?["LSApplicationCategoryType"] as? String
        guard GameModeHeuristic.isGameCategory(category) else {
            setPolling(false)
            setActive(false)
            return
        }
        setPolling(true)
        setActive(GameModeHeuristic.isGameMode(
            category: category,
            supportsGameMode: info?["LSSupportsGameMode"] as? Bool,
            windowFrames: Self.windowFrames(ownedBy: app.processIdentifier),
            displayFrames: Self.displayFrames()))
    }

    private func setActive(_ active: Bool) {
        guard active != isGameModeActive else { return }
        isGameModeActive = active
        onChange?(active)
    }

    private func setPolling(_ polling: Bool) {
        guard polling != (pollTimer != nil) else { return }
        pollTimer?.invalidate()
        pollTimer = nil
        guard polling else { return }
        let timer = Timer(timeInterval: Self.pollInterval, repeats: true) { [weak self] _ in self?.check() }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    // MARK: Window server data

    /// The on-screen windows of `pid` (any non-negative layer, since a game may raise
    /// its full-screen window above the menu bar), in Quartz global coordinates.
    private static func windowFrames(ownedBy pid: pid_t) -> [CGRect] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        return list.compactMap { info -> CGRect? in
            guard let owner = info[kCGWindowOwnerPID as String] as? NSNumber, owner.int32Value == pid,
                  let layer = info[kCGWindowLayer as String] as? NSNumber, layer.intValue >= 0,
                  let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: boundsDict as CFDictionary) else { return nil }
            return rect
        }
    }

    /// Every active display's bounds, in the same Quartz global coordinates.
    private static func displayFrames() -> [CGRect] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return [] }
        return ids.prefix(Int(count)).map { CGDisplayBounds($0) }
    }
}
