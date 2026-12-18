import AppKit
import Combine

/// Tracks the set of "ordinary" running apps (the ones a Dock shows) and keeps it
/// live via `NSWorkspace` notifications. Permission-free — this is the backbone of
/// Jetty's running-app tiles and indicators. See PLAN.md §7.
final class RunningAppsModel: ObservableObject {

    @Published private(set) var apps: [RunningAppInfo] = []

    /// Lists Jetty Prime itself, which happens only while **Show Dock icon** is on.
    /// Otherwise it's left out, including while Settings briefly makes it `.regular`.
    var includesOwnApp = false {
        didSet { if includesOwnApp != oldValue { refresh() } }
    }

    private let workspace: NSWorkspace
    private var observers: [NSObjectProtocol] = []

    init(workspace: NSWorkspace = .shared) {
        self.workspace = workspace
        refresh()
        observe()
    }

    deinit { observers.forEach { workspace.notificationCenter.removeObserver($0) } }

    private func observe() {
        let nc = workspace.notificationCenter
        let names: [NSNotification.Name] = [
            NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification,
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.didDeactivateApplicationNotification,
            NSWorkspace.didHideApplicationNotification,
            NSWorkspace.didUnhideApplicationNotification,
        ]
        for name in names {
            let token = nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.refresh()
            }
            observers.append(token)
        }
    }

    /// Live `NSRunningApplication`s by bundle id, rebuilt with `apps` so lookups
    /// (activate/hide/quit) are O(1) instead of re-scanning `runningApplications`
    /// on every call during activation storms (GI-5).
    private var indexByBundle: [String: NSRunningApplication] = [:]
    private var indexByPID: [pid_t: NSRunningApplication] = [:]

    /// Rebuilds the snapshot from `runningApplications`, keeping only `.regular`
    /// (Dock-worthy) apps. Jetty itself is listed only with `includesOwnApp`, whatever
    /// its policy reads at that moment (a policy switch can land after this runs).
    func refresh() {
        let ownBundleID = Bundle.main.bundleIdentifier
        let includesOwnApp = self.includesOwnApp
        let regular = workspace.runningApplications.filter { app in
            if let ownBundleID, app.bundleIdentifier == ownBundleID {
                return includesOwnApp && app.processIdentifier == ProcessInfo.processInfo.processIdentifier
            }
            return app.activationPolicy == .regular
        }
        // Dedup by bundle id: macOS can list two `.regular` instances of one app (a
        // relaunch/activation race, a bundle that spawns a second regular process). Two
        // infos with the same bundle id would mint two tiles with the same `DockTile.id`,
        // which desyncs the magnification's id-keyed center map from the rendered tiles
        // (the trailing icon then stops zooming). Apps without a bundle id keep their
        // unique pid-based id.
        //
        // Representative policy: the FIRST instance wins, in both the published
        // snapshot and `indexByBundle` (built in the same pass), so the process a
        // tile renders is the same one activate/hide/quit act on (F-M12).
        var index: [String: NSRunningApplication] = [:]
        var pidIndex: [pid_t: NSRunningApplication] = [:]
        var snapshot: [RunningAppInfo] = []
        snapshot.reserveCapacity(regular.count)
        for app in regular {
            if let bundleID = app.bundleIdentifier {
                guard index[bundleID] == nil else { continue }
                index[bundleID] = app
            }
            pidIndex[app.processIdentifier] = app
            snapshot.append(RunningAppInfo(bundleIdentifier: app.bundleIdentifier,
                                           name: app.localizedName ?? "App",
                                           isActive: app.isActive,
                                           pid: app.processIdentifier,
                                           launchDate: app.launchDate,
                                           isHidden: app.isHidden))
        }
        indexByBundle = index
        indexByPID = pidIndex
        // Equality gate (F-P4): skip the publish when nothing changed and spare
        // downstream a full rebuild + relayout. `RunningAppInfo`'s synthesized `==`
        // compares every stored field (bundleIdentifier, name, isActive, pid,
        // launchDate, isHidden), so activate/deactivate, hide/unhide and relaunches
        // propagate.
        if snapshot != apps { apps = snapshot }
    }

    /// The live `NSRunningApplication` for a bundle id (for activate/hide/quit).
    func runningApplication(bundleIdentifier: String) -> NSRunningApplication? {
        indexByBundle[bundleIdentifier] ?? workspace.runningApplications.first { $0.bundleIdentifier == bundleIdentifier }
    }

    func runningApplication(pid: pid_t) -> NSRunningApplication? {
        indexByPID[pid]
    }
}
