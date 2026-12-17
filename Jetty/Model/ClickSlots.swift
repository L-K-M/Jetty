import Foundation

// MARK: - Modifiers

/// The modifier keys that choose a tile's click action. A portable mirror of the
/// AppKit flags that matter here, so the slot rules stay pure and testable.
/// Control is left out on purpose: ⌃-click opens the tile's context menu.
struct ClickModifiers: OptionSet {
    let rawValue: Int

    static let option = ClickModifiers(rawValue: 1 << 0)
    static let shift = ClickModifiers(rawValue: 1 << 1)
    static let command = ClickModifiers(rawValue: 1 << 2)
}

// MARK: - App tiles

/// Which configurable click an app tile received. Each slot has its own action in
/// General ▸ App Clicks.
///
/// When several modifiers are held, ⌘ outranks ⌥ and ⇧, ⌥⌘ is a slot of its own
/// (the macOS Dock's Hide Others), and ⌥ outranks ⇧.
enum AppClickSlot: CaseIterable, Identifiable {
    case click
    case optionClick
    case shiftClick
    case commandClick
    case optionCommandClick

    init(_ modifiers: ClickModifiers) {
        if modifiers.contains(.command) {
            self = modifiers.contains(.option) ? .optionCommandClick : .commandClick
        } else if modifiers.contains(.option) {
            self = .optionClick
        } else if modifiers.contains(.shift) {
            self = .shiftClick
        } else {
            self = .click
        }
    }

    var id: Self { self }

    var label: String {
        switch self {
        case .click: return "Click"
        case .optionClick: return "⌥-click"
        case .shiftClick: return "⇧-click"
        case .commandClick: return "⌘-click"
        case .optionCommandClick: return "⌥⌘-click"
        }
    }
}

// MARK: - Folder tiles

/// Which configurable click a folder tile received. Each slot has its own action
/// in General ▸ Folder Clicks. ⌘ outranks ⇧, and ⌥ adds nothing, so an ⌥-click
/// counts as a plain click.
enum FolderClickSlot: CaseIterable, Identifiable {
    case click
    case shiftClick
    case commandClick

    init(_ modifiers: ClickModifiers) {
        if modifiers.contains(.command) {
            self = .commandClick
        } else if modifiers.contains(.shift) {
            self = .shiftClick
        } else {
            self = .click
        }
    }

    var id: Self { self }

    var label: String {
        switch self {
        case .click: return "Click"
        case .shiftClick: return "⇧-click"
        case .commandClick: return "⌘-click"
        }
    }
}
