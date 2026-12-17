import AppIntents

// Shortcuts actions for Show Dock icon (Settings ▸ General). Each one changes the
// saved setting, as the toggle in Settings does, so it outlasts a relaunch.

struct ShowDockIconIntent: AppIntent {
    static var title: LocalizedStringResource = "Show Dock Icon"
    static var description = IntentDescription(
        "Shows Jetty Prime's icon in the Dock and the app switcher, and gives it a menu bar while it's active.")

    @MainActor
    func perform() async throws -> some IntentResult {
        try DockIntentTarget.running().setShowsDockIcon(true)
        return .result()
    }
}

struct HideDockIconIntent: AppIntent {
    static var title: LocalizedStringResource = "Hide Dock Icon"
    static var description = IntentDescription(
        "Removes Jetty Prime's icon from the Dock and the app switcher, so it runs from the menu bar only.")

    @MainActor
    func perform() async throws -> some IntentResult {
        try DockIntentTarget.running().setShowsDockIcon(false)
        return .result()
    }
}

struct ToggleDockIconIntent: AppIntent {
    static var title: LocalizedStringResource = "Toggle Dock Icon"
    static var description = IntentDescription(
        "Shows Jetty Prime's Dock icon if it's hidden, and hides it if it's showing.")

    @MainActor
    func perform() async throws -> some IntentResult {
        try DockIntentTarget.running().toggleDockIcon()
        return .result()
    }
}
