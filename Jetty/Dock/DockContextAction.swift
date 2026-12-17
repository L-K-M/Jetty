import Foundation

/// One entry in a dock tile's synthesized right-click menu, built from
/// `NSRunningApplication`/`NSWorkspace`. An app's own Dock menu items are only
/// reachable through the macOS Dock, so the right-click menu repeats them only when
/// Settings ▸ Permissions ▸ From the macOS Dock allows it (`SystemDockReader`).
/// See PLAN.md §7.
struct DockContextAction: Identifiable {
    /// Stable across menu rebuilds (the menu is rebuilt on every right-click), so
    /// SwiftUI's `ForEach` keeps identity/animation continuity. Defaults to the
    /// title — titles are unique within any one menu; if two same-titled actions
    /// ever share a menu, pass an explicit disambiguating `id`.
    let id: String
    let title: String
    var isDestructive: Bool = false
    /// A separator is rendered when `title` is empty and `action` is nil.
    var action: (() -> Void)?

    init(title: String, isDestructive: Bool = false, id: String? = nil,
         action: (() -> Void)? = nil) {
        self.id = id ?? title
        self.title = title
        self.isDestructive = isDestructive
        self.action = action
    }

    /// A fresh separator. Each instance mints its own id so a menu with two
    /// separators never has duplicate `Identifiable` ids.
    static var separator: DockContextAction {
        DockContextAction(title: "", id: "separator-\(UUID().uuidString)")
    }

    var isSeparator: Bool { title.isEmpty && action == nil }
}

extension DockContextAction {
    /// Who asks for a tile's actions. The right-click menu can add items that take a
    /// moment to gather and briefly show the macOS Dock's menu (`SystemDockReader`);
    /// VoiceOver's action list is rebuilt on every redraw, so it only gets the rest.
    enum Purpose {
        case menu
        case accessibility
    }
}
