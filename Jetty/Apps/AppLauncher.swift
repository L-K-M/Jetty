import AppKit

/// Launching, activating, and lifecycle control for dock tiles — all via public
/// `NSWorkspace` / `NSRunningApplication`, so the core dock needs **no permission**.
/// See PLAN.md §7.
enum AppLauncher {

    /// Opens a pinned item: launches/activates an app, or opens a file/folder/url.
    static func open(_ item: DockItem) {
        switch item.kind {
        case .application:
            if let bundleID = item.bundleIdentifier,
               let running = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == bundleID }) {
                activate(running)
            } else if let url = resolvedURL(item) {
                launchApplication(at: url)
            }
        case .file, .folder, .url:
            if let url = resolvedURL(item) { NSWorkspace.shared.open(url) }
        case .trash:
            openTrash()
        case .separator, .clock, .jettyMenu, .runningApps,
             .battery, .systemMonitor, .worldClock, .pomodoro, .weather, .nowPlaying:
            break   // non-launchable built-in / widget tiles
        }
    }

    /// Opens the app at `url`. `completion`, if given, runs on the main queue once
    /// Launch Services has started the launch (or failed to); the app may not have
    /// finished launching yet.
    static func launchApplication(at url: URL,
                                  completion: ((NSRunningApplication?, Error?) -> Void)? = nil) {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: config) { app, error in
            guard let completion else { return }
            DispatchQueue.main.async { completion(app, error) }
        }
    }

    /// Brings an already-running app forward without yanking focus more than needed,
    /// with every window or only its front one.
    static func activate(_ app: NSRunningApplication, allWindows: Bool = true) {
        if app.isHidden { app.unhide() }
        var options: NSApplication.ActivationOptions = allWindows ? [.activateAllWindows] : []
        if #unavailable(macOS 14.0) {
            options.insert(.activateIgnoringOtherApps)
        }
        app.activate(options: options)
    }

    /// Opens a running app again through Launch Services, as a Finder double-click
    /// does. The app comes forward and gets the reopen event, so one with no open
    /// windows opens a window or restores a minimized one, as for a macOS Dock click.
    static func reopen(_ app: NSRunningApplication, allWindows: Bool) {
        if allWindows { activate(app, allWindows: true) }
        // The running copy's own bundle, so a moved or duplicate copy isn't launched.
        guard let url = app.bundleURL else {
            activate(app, allWindows: allWindows)
            return
        }
        launchApplication(at: url)
    }

    /// Hides `app`, but never Jetty Prime itself: that would hide every dock panel.
    static func hide(_ app: NSRunningApplication) {
        guard app.processIdentifier != ownProcessID else { return }
        app.hide()
    }

    /// Hides the app the user was in before a click switched apps (the macOS Dock's
    /// ⌥-click), unless it is the app being shown or Jetty Prime itself.
    static func hidePrevious(_ previous: NSRunningApplication, keeping shown: NSRunningApplication?) {
        guard !previous.isTerminated,
              previous.processIdentifier != ownProcessID,
              previous.processIdentifier != shown?.processIdentifier else { return }
        previous.hide()
    }

    /// Hides every other regular app (the macOS Dock's ⌥⌘-click). Not
    /// `NSWorkspace.hideOtherApplications()`: that keeps the calling app, Jetty
    /// Prime, and would hide the app being shown. Jetty Prime itself is skipped
    /// too, because hiding it would hide the dock.
    static func hideOtherApplications(keeping shown: NSRunningApplication?) {
        for app in NSWorkspace.shared.runningApplications
        where app.activationPolicy == .regular
            && !app.isHidden && !app.isTerminated
            && app.processIdentifier != ownProcessID
            && app.processIdentifier != shown?.processIdentifier {
            app.hide()
        }
    }

    static func quit(_ app: NSRunningApplication) { app.terminate() }
    @discardableResult
    static func forceQuit(_ app: NSRunningApplication) -> Bool { app.forceTerminate() }

    /// Opens `files` with the application at `appURL` (drag-a-file-onto-a-tile).
    static func open(_ files: [URL], withApplicationAt appURL: URL) {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.open(files, withApplicationAt: appURL, configuration: config, completionHandler: nil)
    }

    static func openTrash() {
        let trash = (try? FileManager.default.url(for: .trashDirectory, in: .userDomainMask,
                                                  appropriateFor: nil, create: false))
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".Trash")
        NSWorkspace.shared.open(trash)
    }

    /// Moves `urls` to the Trash (the drop-on-Trash action). Returns the count moved.
    @discardableResult
    static func moveToTrash(_ urls: [URL]) -> Int {
        var moved = 0
        for url in urls {
            do { try FileManager.default.trashItem(at: url, resultingItemURL: nil); moved += 1 }
            catch { NSLog("Jetty: trash failed for \(url.lastPathComponent): \(error.localizedDescription)") }
        }
        return moved
    }

    static func resolvedURL(_ item: DockItem) -> URL? {
        BookmarkResolver.resolve(item)?.url
    }

    private static var ownProcessID: pid_t { ProcessInfo.processInfo.processIdentifier }
}
