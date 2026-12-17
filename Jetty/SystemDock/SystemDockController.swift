import Foundation

/// How Jetty Prime runs the macOS Dock while it manages it.
enum SystemDockMode: Equatable {
    /// Auto-hidden behind a long reveal delay: the default.
    case hidden
    /// Shown on one edge at a fixed size with magnification off, so macOS keeps
    /// windows out of its strip (Reserve space). Jetty's dock and a band cover it.
    case reserving(DockOrientation, tileSize: Int)
}

/// Hides (and restores) the **real** macOS Dock so Jetty's dock can take its place.
///
/// There is no public API to disable the Dock, and injecting into it requires
/// disabling SIP — both off-limits. The proven, SIP-safe, reversible approach every
/// shipping replacement uses is to set the Dock to auto-hide with a *very large*
/// reveal delay, so it stays alive (Mission Control / Spaces / minimize keep
/// working) but is effectively off-screen. We re-assert on launch/wake because
/// macOS — especially Tahoe — can reset or glitch auto-hide, and we keep a clean
/// one-click restore. See PLAN.md §0, §10.
///
/// For Reserve space it shows the Dock instead, on a fixed edge and size
/// (`SystemDockMode.reserving`), and restores the user's own edge, size and
/// magnification with everything else.
final class SystemDockController {

    private let dockDefaults: UserDefaults?
    private let ourDefaults: UserDefaults
    private let restartDockProcess: () -> Void
    private let largeDelay = 1000.0

    /// The Dock settings Reserve space changes besides `autohide`.
    private enum LayoutKey {
        static let orientation = "orientation"
        static let tileSize = "tilesize"
        static let magnification = "magnification"
        static let all = [orientation, tileSize, magnification]
    }

    private enum Key {
        static let isManaging = "SystemDock.isManaging"
        static let priorAutohide = "SystemDock.priorAutohide"
        static let capturedPrior = "SystemDock.capturedPrior"
        static let hadPriorDelay = "SystemDock.hadPriorDelay"
        static let priorDelay = "SystemDock.priorDelay"
        static let hadPriorTimeModifier = "SystemDock.hadPriorTimeModifier"
        static let priorTimeModifier = "SystemDock.priorTimeModifier"
        /// Set once the user's own orientation, tile size and magnification are saved
        /// in `priorLayout` (only those that were set), before Reserve space changes them.
        static let capturedLayout = "SystemDock.capturedLayout"
        static let priorLayout = "SystemDock.priorLayout"
    }

    /// `dockDefaults` and `restartDock` are injectable so tests can run the capture and
    /// restore logic against a scratch domain without restarting the real Dock.
    init(ourDefaults: UserDefaults = .standard,
         dockDefaults: UserDefaults? = UserDefaults(suiteName: "com.apple.dock"),
         restartDock: (() -> Void)? = nil) {
        self.ourDefaults = ourDefaults
        self.dockDefaults = dockDefaults
        self.restartDockProcess = restartDock ?? SystemDockController.killDock
    }

    /// Whether Jetty currently manages (hides, or shows for Reserve space) the system
    /// Dock.
    var isManaging: Bool { ourDefaults.bool(forKey: Key.isManaging) }

    /// The mode last applied by `manage(_:)`; `reassertIfManaging()` keeps it.
    private(set) var mode: SystemDockMode = .hidden

    /// Puts the system Dock in `mode`, capturing the user's own settings first, and
    /// restarts it once, only when its settings differ from the mode's.
    func manage(_ mode: SystemDockMode) {
        guard let dockDefaults else { return }
        captureUserSettings(from: dockDefaults)
        if case .reserving = mode { captureUserLayout(from: dockDefaults) }
        self.mode = mode
        if apply(mode, to: dockDefaults) { restartDock() }
        ourDefaults.set(true, forKey: Key.isManaging)
    }

    /// Hides the system Dock (auto-hide + huge reveal delay) and restarts it once to
    /// apply — skipping both when the defaults already hold our values. Captures the
    /// user's prior auto-hide setting so `restore()` is faithful.
    func hideSystemDock() {
        manage(.hidden)
    }

    /// Saves the user's auto-hide setting, delay and time modifier the first time
    /// Jetty changes them.
    private func captureUserSettings(from dockDefaults: UserDefaults) {
        if !ourDefaults.bool(forKey: Key.capturedPrior) {
            ourDefaults.set(dockDefaults.bool(forKey: "autohide"), forKey: Key.priorAutohide)
            // Capture the user's own auto-hide delay / time-modifier (if any) so a
            // custom Dock reveal speed is restored rather than wiped (GI-2).
            if let delay = dockDefaults.object(forKey: "autohide-delay") as? Double {
                ourDefaults.set(true, forKey: Key.hadPriorDelay)
                ourDefaults.set(delay, forKey: Key.priorDelay)
            }
            if let tm = dockDefaults.object(forKey: "autohide-time-modifier") as? Double {
                ourDefaults.set(true, forKey: Key.hadPriorTimeModifier)
                ourDefaults.set(tm, forKey: Key.priorTimeModifier)
            }
            ourDefaults.set(true, forKey: Key.capturedPrior)
        }
    }

    /// Saves the user's own orientation, tile size and magnification (those that are
    /// set) before Reserve space first changes them.
    private func captureUserLayout(from dockDefaults: UserDefaults) {
        guard !ourDefaults.bool(forKey: Key.capturedLayout) else { return }
        var prior: [String: Any] = [:]
        for key in LayoutKey.all {
            if let value = dockDefaults.object(forKey: key) { prior[key] = value }
        }
        ourDefaults.set(prior, forKey: Key.priorLayout)
        ourDefaults.set(true, forKey: Key.capturedLayout)
    }

    /// Puts the user's own orientation, tile size and magnification back (removing a
    /// key they never set) and forgets them. Answers whether anything was written.
    @discardableResult
    private func restoreUserLayout(to dockDefaults: UserDefaults) -> Bool {
        guard ourDefaults.bool(forKey: Key.capturedLayout) else { return false }
        let prior = ourDefaults.dictionary(forKey: Key.priorLayout) ?? [:]
        for key in LayoutKey.all {
            if let value = prior[key] {
                dockDefaults.set(value, forKey: key)
            } else {
                dockDefaults.removeObject(forKey: key)
            }
        }
        ourDefaults.removeObject(forKey: Key.priorLayout)
        ourDefaults.set(false, forKey: Key.capturedLayout)
        return true
    }

    /// Writes `mode`'s settings where they differ. Answers whether the Dock needs a
    /// restart. Skipping the writes and the restart when the defaults already hold
    /// the mode's values is the normal case on every launch after the first (FAB-B5).
    private func apply(_ mode: SystemDockMode, to dockDefaults: UserDefaults) -> Bool {
        switch mode {
        case .hidden:
            // Back from Reserve space: the user's own edge, size and magnification.
            let restoredLayout = restoreUserLayout(to: dockDefaults)
            let hidden = dockDefaults.bool(forKey: "autohide")
            let delay = dockDefaults.double(forKey: "autohide-delay")
            let timeModifier = dockDefaults.double(forKey: "autohide-time-modifier")
            let drifted = !hidden || delay < largeDelay - 1 || timeModifier != 0
            if drifted {
                dockDefaults.set(true, forKey: "autohide")
                dockDefaults.set(largeDelay, forKey: "autohide-delay")
                dockDefaults.set(0.0, forKey: "autohide-time-modifier")
            }
            guard drifted || restoredLayout else { return false }
            synchronizeDockDefaults()
            return true

        case .reserving(let orientation, let tileSize):
            let shown = !dockDefaults.bool(forKey: "autohide")
            let currentOrientation = dockDefaults.string(forKey: LayoutKey.orientation) ?? DockOrientation.bottom.rawValue
            let currentSize = dockDefaults.double(forKey: LayoutKey.tileSize)
            let magnified = dockDefaults.bool(forKey: LayoutKey.magnification)
            let delay = dockDefaults.double(forKey: "autohide-delay")
            guard !shown || currentOrientation != orientation.rawValue
                    || abs(currentSize - Double(tileSize)) >= 0.5 || magnified
                    || delay < largeDelay - 1 else { return false }
            dockDefaults.set(false, forKey: "autohide")
            // Moot while the Dock is shown, but macOS still hides it over full-screen
            // apps; the same long delay as `.hidden`, whichever mode came first.
            dockDefaults.set(largeDelay, forKey: "autohide-delay")
            dockDefaults.set(orientation.rawValue, forKey: LayoutKey.orientation)
            dockDefaults.set(Double(tileSize), forKey: LayoutKey.tileSize)
            dockDefaults.set(false, forKey: LayoutKey.magnification)
            synchronizeDockDefaults()
            return true
        }
    }

    /// Re-applies the current mode without restarting the Dock unless its settings
    /// drifted — call on launch, wake, and screen changes to survive Tahoe's auto-hide
    /// glitches.
    func reassertIfManaging() {
        guard isManaging, let dockDefaults else { return }
        if apply(mode, to: dockDefaults) { restartDock() }
    }

    /// Restores the system Dock to the user's prior state (removes the long delay,
    /// restores their auto-hide setting) and restarts it.
    func restoreSystemDock() {
        guard let dockDefaults else { return }
        // If we never captured prior state, we never hid the Dock — writing
        // `autohide = false` and removing the delay keys here would clobber the
        // user's *own* settings. Just clear our bookkeeping and leave the Dock
        // (and its process) untouched (FAB-B4).
        guard ourDefaults.bool(forKey: Key.capturedPrior) else {
            ourDefaults.set(false, forKey: Key.isManaging)
            ourDefaults.set(false, forKey: Key.hadPriorDelay)
            ourDefaults.set(false, forKey: Key.hadPriorTimeModifier)
            mode = .hidden
            if restoreUserLayout(to: dockDefaults) {
                synchronizeDockDefaults()
                restartDock()
            }
            return
        }
        let priorAutohide = ourDefaults.object(forKey: Key.priorAutohide) as? Bool ?? false
        // Restore the user's own delay / time-modifier if they had one; otherwise
        // remove ours so the Dock returns to system defaults (GI-2).
        if ourDefaults.bool(forKey: Key.hadPriorDelay) {
            dockDefaults.set(ourDefaults.double(forKey: Key.priorDelay), forKey: "autohide-delay")
        } else {
            dockDefaults.removeObject(forKey: "autohide-delay")
        }
        if ourDefaults.bool(forKey: Key.hadPriorTimeModifier) {
            dockDefaults.set(ourDefaults.double(forKey: Key.priorTimeModifier), forKey: "autohide-time-modifier")
        } else {
            dockDefaults.removeObject(forKey: "autohide-time-modifier")
        }
        dockDefaults.set(priorAutohide, forKey: "autohide")
        restoreUserLayout(to: dockDefaults)
        mode = .hidden
        ourDefaults.set(false, forKey: Key.isManaging)
        ourDefaults.set(false, forKey: Key.capturedPrior)
        ourDefaults.set(false, forKey: Key.hadPriorDelay)
        ourDefaults.set(false, forKey: Key.hadPriorTimeModifier)
        synchronizeDockDefaults()
        restartDock()
    }

    private func synchronizeDockDefaults() {
        _ = dockDefaults?.synchronize()
    }

    private func restartDock() {
        restartDockProcess()
    }

    /// `killall Dock` — launchd respawns it within ~1s with the new settings. Called
    /// only to *apply* a defaults change, never as an ongoing strategy. (This does
    /// not disturb ⌘-Tab, which is handled at the loginwindow level.)
    private static func killDock() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        process.arguments = ["Dock"]
        do { try process.run() } catch { NSLog("Jetty: killall Dock failed: \(error.localizedDescription)") }
    }
}
