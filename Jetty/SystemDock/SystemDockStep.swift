import Foundation

/// What `DockController` does with the macOS Dock when it starts, when the displays
/// change, or when a setting changes. Pure, so the decision is unit-tested.
enum SystemDockStep: Equatable {
    /// Leave the macOS Dock as it is.
    case keep
    /// Give the user back their own Dock settings.
    case restore
    /// Put the macOS Dock in this mode now.
    case manage(SystemDockMode)
    /// Put it in this mode after a short pause, so dragging the icon-size slider
    /// restarts the macOS Dock once rather than at every step.
    case manageAfterPause(SystemDockMode)

    enum Occasion: Equatable {
        /// Launch or a display change: apply the wanted mode even if it should already
        /// be in place. A crash can leave the macOS Dock as Reserve space set it while
        /// a fresh controller believes it's hidden, and macOS can reset auto-hide.
        /// Applying a mode that is in place costs nothing (`SystemDockController`).
        case reapply
        /// A setting or a display's dock position changed.
        case settingsChange
    }

    static func next(occasion: Occasion, wantsManagement: Bool, desired: SystemDockMode,
                     isManaging: Bool, current: SystemDockMode) -> SystemDockStep {
        guard wantsManagement else { return isManaging ? .restore : .keep }
        if occasion == .reapply { return .manage(desired) }
        guard !isManaging || current != desired else { return .keep }
        guard case .reserving = desired else { return .manage(desired) }
        return .manageAfterPause(desired)
    }
}
