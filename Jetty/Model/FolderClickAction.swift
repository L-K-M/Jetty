import Foundation

/// What clicking a folder tile does. Every `FolderClickSlot` (plain, ⇧ and ⌘
/// clicks) has its own action, set in General ▸ Folder Clicks. Pointing at a
/// folder shows its contents whichever action a click has.
enum FolderClickAction: String, CaseIterable, Identifiable {
    case openInFinder
    case showInFinder
    /// The folder-stack popover that pointing at the folder also shows.
    case showContents
    case nothing

    var id: String { rawValue }

    var label: String {
        switch self {
        case .openInFinder: return "Open in Finder"
        case .showInFinder: return "Show in Finder"
        case .showContents: return "Show contents"
        case .nothing: return "Do nothing"
        }
    }
}
