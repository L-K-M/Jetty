import Foundation

/// Infers macOS Game Mode, which has no public API.
///
/// macOS turns Game Mode on when an app that declares a game category in its
/// `Info.plist` (`LSApplicationCategoryType`) runs full screen, unless the app opts out
/// with `LSSupportsGameMode = false`. This answers the same question from public data:
/// is the frontmost app such a game, and does one of its windows cover a whole
/// display? Pure, so the rule is unit-tested; `GameModeMonitor` gathers the inputs.
enum GameModeHeuristic {

    private static let categoryPrefix = "public.app-category."

    /// The plain game category and its subcategories
    /// (`public.app-category.action-games`, `…puzzle-games`, …).
    static func isGameCategory(_ category: String?) -> Bool {
        guard let category = category?.lowercased(), category.hasPrefix(categoryPrefix) else { return false }
        let name = category.dropFirst(categoryPrefix.count)
        return name == "games" || name.hasSuffix("-games")
    }

    /// Whether `window` covers `display`, allowing `tolerance` points for rounding.
    /// Both rects must be in the same coordinate space (Quartz global coordinates).
    static func covers(_ window: CGRect, display: CGRect, tolerance: CGFloat = 1) -> Bool {
        guard !display.isEmpty else { return false }
        return window.insetBy(dx: -tolerance, dy: -tolerance).contains(display)
    }

    /// True while a game that hasn't opted out of Game Mode has a window over a whole
    /// display. `supportsGameMode` is the app's `LSSupportsGameMode` (nil when unset).
    static func isGameMode(category: String?, supportsGameMode: Bool?,
                           windowFrames: [CGRect], displayFrames: [CGRect]) -> Bool {
        guard isGameCategory(category), supportsGameMode != false else { return false }
        return windowFrames.contains { window in
            displayFrames.contains { covers(window, display: $0) }
        }
    }
}
