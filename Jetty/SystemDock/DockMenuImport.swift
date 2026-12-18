import Foundation

/// Picks the part of an app's macOS Dock menu worth repeating in its tile's menu
/// (Settings ▸ Permissions ▸ From the macOS Dock). Pure, so the rules are unit-tested;
/// `SystemDockReader` reads the entries through Accessibility on macOS.
///
/// A running app's Dock menu is its windows, then the items the app adds itself
/// (Safari's New Window, Music's playback controls), then the Dock's Options submenu,
/// then the Dock's own section (Show All Windows, Hide, Quit). Titles are localized,
/// so the rules go by position, not by name: the last section is the Dock's own and is
/// left out, and so are submenus, which can't be pressed without keeping the Dock's
/// menu open. Jetty Prime's own items cover both.
enum DockMenuImport {
    /// One entry of the Dock's menu, as Accessibility reports it.
    enum Entry: Equatable {
        case separator
        case item(title: String, isEnabled: Bool, hasSubmenu: Bool)
    }

    /// An item to offer. `occurrence` counts earlier items with the same title in the
    /// whole menu, from 0, so pressing it in a fresh copy of the menu finds the same
    /// item even when two windows share a title.
    struct Item: Equatable {
        var title: String
        var isEnabled: Bool
        var occurrence: Int
    }

    /// The sections to offer, in menu order, with no empty section.
    static func sections(from entries: [Entry]) -> [[Item]] {
        var sections: [[(item: Item, hasSubmenu: Bool)]] = [[]]
        var seenTitles: [String: Int] = [:]
        for entry in entries {
            switch entry {
            case .separator:
                sections.append([])
            case let .item(title, isEnabled, hasSubmenu):
                let occurrence = seenTitles[title, default: 0]
                seenTitles[title] = occurrence + 1
                let item = Item(title: title, isEnabled: isEnabled, occurrence: occurrence)
                sections[sections.count - 1].append((item, hasSubmenu))
            }
        }
        // The last section is the Dock's own: drop it before submenus are taken out,
        // so the Options section, emptied below, can't be mistaken for it.
        let appSections = sections.filter { !$0.isEmpty }.dropLast()
        return appSections
            .map { section in section.filter { !$0.hasSubmenu }.map(\.item) }
            .filter { !$0.isEmpty }
    }
}
