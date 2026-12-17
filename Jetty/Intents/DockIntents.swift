import AppIntents

// Shortcuts actions that show and hide Jetty Prime's docks, matching the menu-bar
// items. They run inside the app, so they need no Automation permission.

/// Where the intents reach the docks. `AppDelegate` sets it once the docks are up.
enum DockIntentTarget {
    static weak var controller: DockController?

    @MainActor
    static func running() throws -> DockController {
        guard let controller else { throw DockIntentError.notRunning }
        return controller
    }
}

enum DockIntentError: Error, CustomLocalizedStringResourceConvertible {
    case notRunning

    var localizedStringResource: LocalizedStringResource {
        "Jetty Prime's docks haven't started yet."
    }
}

struct HideAllDocksIntent: AppIntent {
    static var title: LocalizedStringResource = "Hide All Docks"
    static var description = IntentDescription(
        "Keeps every Jetty Prime dock hidden, even at the screen edge, until you show them again.")

    @MainActor
    func perform() async throws -> some IntentResult {
        try DockIntentTarget.running().setDocksHeldHidden(true)
        return .result()
    }
}

struct ShowAllDocksIntent: AppIntent {
    static var title: LocalizedStringResource = "Show All Docks"
    static var description = IntentDescription(
        "Shows every Jetty Prime dock now. Ends Hide All Docks.")

    @MainActor
    func perform() async throws -> some IntentResult {
        try DockIntentTarget.running().showAllDocks()
        return .result()
    }
}

struct ToggleDocksIntent: AppIntent {
    static var title: LocalizedStringResource = "Toggle Docks"
    static var description = IntentDescription(
        "Shows the docks if they're hidden, and hides them if they're showing, like Toggle Dock in the menu bar.")

    @MainActor
    func perform() async throws -> some IntentResult {
        try DockIntentTarget.running().toggleAllDocks()
        return .result()
    }
}
