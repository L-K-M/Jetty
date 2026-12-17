import Foundation

/// What clicking an app tile does. Every `AppClickSlot` (plain, ⌥, ⇧, ⌘ and ⌥⌘
/// clicks) has its own action, set in General ▸ App Clicks.
enum AppClickAction: String, CaseIterable, Identifiable {
    /// Bring the app forward with every window: Jetty's original click.
    case showAllWindows
    /// Bring the app forward with only its front window.
    case showFrontWindow
    /// Open the running app again, as a Finder double-click does.
    case reopen
    /// Reopen, and bring every window forward: a macOS Dock click.
    case reopenAndShowAllWindows
    /// Hide the app, or show it if it is already hidden.
    case hide
    /// Show the app and hide the one you were in: the macOS Dock's ⌥-click.
    case hidePrevious
    /// Show the app and hide every other app: the macOS Dock's ⌥⌘-click.
    case hideOthers
    case showInFinder
    case quit

    var id: String { rawValue }

    var label: String {
        switch self {
        case .showAllWindows: return "Show all windows"
        case .showFrontWindow: return "Show front window"
        case .reopen: return "Reopen"
        case .reopenAndShowAllWindows: return "Reopen and show all windows"
        case .hide: return "Hide, or show if hidden"
        case .hidePrevious: return "Show and hide the previous app"
        case .hideOthers: return "Show and hide all other apps"
        case .showInFinder: return "Show in Finder"
        case .quit: return "Quit"
        }
    }

    /// What one click does, given the app's state. An app that isn't running opens
    /// for every action except Show in Finder, which reveals it, and Quit, which
    /// never starts the app it was meant to close.
    func plan(isRunning: Bool, isHidden: Bool) -> AppClickPlan {
        guard isRunning else {
            switch self {
            case .showInFinder:
                return AppClickPlan(primary: .showInFinder)
            case .quit:
                return AppClickPlan(primary: .nothing)
            case .hidePrevious:
                return AppClickPlan(primary: .launch, hiding: .previous)
            case .hideOthers:
                return AppClickPlan(primary: .launch, hiding: .others)
            case .showAllWindows, .showFrontWindow, .reopen, .reopenAndShowAllWindows, .hide:
                return AppClickPlan(primary: .launch)
            }
        }

        switch self {
        case .showAllWindows:
            return AppClickPlan(primary: .activate(allWindows: true))
        case .showFrontWindow:
            return AppClickPlan(primary: .activate(allWindows: false))
        case .reopen:
            return AppClickPlan(primary: .reopen(allWindows: false))
        case .reopenAndShowAllWindows:
            return AppClickPlan(primary: .reopen(allWindows: true))
        case .hide:
            // A hidden app comes back instead, so the same click toggles it.
            return AppClickPlan(primary: isHidden ? .activate(allWindows: true) : .hide)
        case .hidePrevious:
            return AppClickPlan(primary: .activate(allWindows: true), hiding: .previous)
        case .hideOthers:
            return AppClickPlan(primary: .activate(allWindows: true), hiding: .others)
        case .showInFinder:
            return AppClickPlan(primary: .showInFinder)
        case .quit:
            return AppClickPlan(primary: .quit)
        }
    }
}

/// The steps one click on an app tile performs, worked out by
/// `AppClickAction.plan(isRunning:isHidden:)`. Kept pure so the rules are
/// unit-testable; `DockController` carries the plan out.
struct AppClickPlan: Equatable {
    /// What happens to the clicked app itself.
    enum Primary: Equatable {
        /// The app isn't running: open it.
        case launch
        /// Bring the running app forward, with every window or only its front one.
        case activate(allWindows: Bool)
        /// Open the running app again through Launch Services, so it gets the
        /// reopen event: an app with no open windows opens one, as it does for a
        /// macOS Dock click.
        case reopen(allWindows: Bool)
        case hide
        case quit
        case showInFinder
        case nothing
    }

    /// Which other apps to hide once the clicked app is on its way forward.
    enum Hiding: Equatable {
        case none
        /// The app that was frontmost when the click happened.
        case previous
        /// Every other app.
        case others
    }

    var primary: Primary
    var hiding: Hiding = .none

    /// Whether the click brings the app forward, so it counts as a recent app in
    /// the Jetty Menu.
    var bringsAppForward: Bool {
        switch primary {
        case .launch, .activate, .reopen: return true
        case .hide, .quit, .showInFinder, .nothing: return false
        }
    }
}
