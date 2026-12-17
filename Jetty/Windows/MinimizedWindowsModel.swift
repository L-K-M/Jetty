import AppKit
import ApplicationServices

/// The minimized windows the dock shows as tiles (Settings ▸ Permissions ▸ Minimized
/// windows), each with a thumbnail when Screen Recording is granted.
///
/// Minimized windows are listed through Accessibility (`kAXMinimizedAttribute`), so
/// without it the list stays empty. An `AXObserver` per app reports a window being
/// minimized or restored as it happens, and the whole list is re-read every 20 seconds
/// to catch what the notifications miss (a minimized window closed, an app granted
/// Accessibility later). Jetty Prime doesn't intercept ⌘M: macOS still minimizes
/// windows toward its hidden Dock, and the tile appears when the minimize finishes.
final class MinimizedWindowsModel {

    /// Called on the main thread when the windows or their thumbnails change.
    var onChange: (() -> Void)?

    private(set) var windows: [MinimizedWindowInfo] = []
    private(set) var thumbnails: [UInt32: NSImage] = [:]

    private static let refreshInterval: TimeInterval = 20
    private let scanQueue = DispatchQueue(label: "ch.lkmc.Jetty.minimized-windows", qos: .utility)
    private var observers: [pid_t: AXObserver] = [:]
    private var workspaceObservers: [NSObjectProtocol] = []
    private var refreshTimer: Timer?
    private var pendingRefresh: DispatchWorkItem?
    /// Bumped on every scan and on stop, so a slow scan can't publish stale results.
    private var generation = 0
    /// Windows whose thumbnail was already tried since the last periodic refresh.
    private var thumbnailAttempts = Set<UInt32>()

    var isRunning: Bool { refreshTimer != nil }

    deinit {
        onChange = nil
        stop()
    }

    func start() {
        guard !isRunning else { return }
        let timer = Timer(timeInterval: Self.refreshInterval, repeats: true) { [weak self] _ in
            self?.thumbnailAttempts.removeAll()
            self?.refresh()
        }
        timer.tolerance = 2
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer

        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification,
                     NSWorkspace.didTerminateApplicationNotification] {
            workspaceObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.scheduleRefresh()
            })
        }
        refresh()
    }

    func stop() {
        refreshTimer?.invalidate()
        refreshTimer = nil
        pendingRefresh?.cancel()
        pendingRefresh = nil
        workspaceObservers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        workspaceObservers.removeAll()
        Array(observers.keys).forEach(removeObserver(for:))
        generation += 1
        thumbnailAttempts.removeAll()
        let hadContent = !windows.isEmpty || !thumbnails.isEmpty
        windows = []
        thumbnails = [:]
        if hadContent { onChange?() }
    }

    /// Re-reads the list shortly, coalescing a burst of notifications into one scan.
    func scheduleRefresh() {
        guard isRunning else { return }
        pendingRefresh?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.refresh() }
        pendingRefresh = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    // MARK: Scanning

    private func refresh() {
        pendingRefresh = nil
        guard isRunning else { return }
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        syncObservers(with: apps)
        guard AXIsProcessTrusted() else {
            publish([], generation: generation)
            return
        }
        generation += 1
        let scan = generation
        let targets = apps.map { (pid: $0.processIdentifier, bundleID: $0.bundleIdentifier,
                                  name: $0.localizedName ?? "App") }
        scanQueue.async { [weak self] in
            var found: [MinimizedWindowInfo] = []
            for app in targets {
                for window in WindowActions.minimizedWindows(forPID: app.pid) {
                    found.append(MinimizedWindowInfo(windowID: window.id, pid: app.pid,
                                                     bundleIdentifier: app.bundleID,
                                                     appName: app.name, title: window.title))
                }
            }
            DispatchQueue.main.async { self?.publish(found, generation: scan) }
        }
    }

    /// Keeps windows already shown in their places and adds new ones at the end, so
    /// tiles don't jump around between scans.
    private func publish(_ found: [MinimizedWindowInfo], generation scan: Int) {
        guard scan == generation, isRunning else { return }
        let byID = Dictionary(found.map { ($0.windowID, $0) }, uniquingKeysWith: { first, _ in first })
        let kept = windows.compactMap { byID[$0.windowID] }
        let keptIDs = Set(kept.map(\.windowID))
        let added = found.filter { !keptIDs.contains($0.windowID) }
        let updated = kept + added
        let liveIDs = Set(updated.map(\.windowID))
        let prunedThumbnails = thumbnails.filter { liveIDs.contains($0.key) }
        guard updated != windows || prunedThumbnails.count != thumbnails.count else {
            captureMissingThumbnails()
            return
        }
        windows = updated
        thumbnails = prunedThumbnails
        onChange?()
        captureMissingThumbnails()
    }

    private func captureMissingThumbnails() {
        let missing = windows.map(\.windowID).filter { thumbnails[$0] == nil && !thumbnailAttempts.contains($0) }
        guard !missing.isEmpty, CGPreflightScreenCaptureAccess() else { return }
        thumbnailAttempts.formUnion(missing)
        let scan = generation
        Task { [weak self] in
            let images = await WindowThumbnailer.images(forWindowIDs: missing)
            guard !images.isEmpty else { return }
            DispatchQueue.main.async {
                guard let self, self.isRunning, scan == self.generation else { return }
                let liveIDs = Set(self.windows.map(\.windowID))
                for (id, image) in images where liveIDs.contains(id) {
                    self.thumbnails[id] = NSImage(cgImage: image, size: .zero)
                }
                self.onChange?()
            }
        }
    }

    // MARK: Accessibility observers

    /// One observer per regular app, for minimize and restore. Apps that quit lose
    /// theirs; apps that couldn't get one (no Accessibility yet) are retried on the
    /// next scan.
    private func syncObservers(with apps: [NSRunningApplication]) {
        let pids = Set(apps.map(\.processIdentifier))
        for pid in observers.keys where !pids.contains(pid) { removeObserver(for: pid) }
        guard AXIsProcessTrusted() else { return }
        for pid in pids where observers[pid] == nil { addObserver(for: pid) }
    }

    private func addObserver(for pid: pid_t) {
        var created: AXObserver?
        guard AXObserverCreate(pid, minimizedWindowsObserverCallback, &created) == .success,
              let observer = created else { return }
        let app = AXUIElementCreateApplication(pid)
        // Registering talks to the app; a hung one must not stall the main thread.
        AXUIElementSetMessagingTimeout(app, 0.5)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        var added = false
        for notification in [kAXWindowMiniaturizedNotification, kAXWindowDeminiaturizedNotification] {
            if AXObserverAddNotification(observer, app, notification as CFString, refcon) == .success {
                added = true
            }
        }
        guard added else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        observers[pid] = observer
    }

    private func removeObserver(for pid: pid_t) {
        guard let observer = observers.removeValue(forKey: pid) else { return }
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }
}

/// Runs on the main run loop, where the observers' sources are added.
private func minimizedWindowsObserverCallback(_ observer: AXObserver, _ element: AXUIElement,
                                              _ notification: CFString, _ refcon: UnsafeMutableRawPointer?) {
    guard let refcon else { return }
    Unmanaged<MinimizedWindowsModel>.fromOpaque(refcon).takeUnretainedValue().scheduleRefresh()
}
