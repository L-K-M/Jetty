import Foundation

/// Which running apps that aren't pinned get a tile, and in what order (Settings ▸
/// General). It never touches a pinned app: an excluded app that is pinned still
/// shows, with its running dot. Pure, unit-tested; `DockTileMerge` applies it.
struct RunningAppsFilter: Equatable {
    /// Bundle ids that never get a running-only tile.
    var excludedBundleIDs: Set<String> = []
    var order: RunningAppsOrder = .launched

    /// `running` without the excluded apps, in `order`. Apps that tie, and apps macOS
    /// gives no launch date, keep the order they came in.
    func apply(to running: [RunningAppInfo]) -> [RunningAppInfo] {
        let kept = running.enumerated().filter { _, info in
            guard let bundleID = info.bundleIdentifier else { return true }
            return !excludedBundleIDs.contains(bundleID)
        }
        let sorted = kept.sorted { a, b in
            switch order {
            case .launched:
                // No launch date sorts after every dated app.
                let first = a.element.launchDate ?? .distantFuture
                let second = b.element.launchDate ?? .distantFuture
                if first != second { return first < second }
            case .name:
                let comparison = a.element.name.localizedStandardCompare(b.element.name)
                if comparison != .orderedSame { return comparison == .orderedAscending }
            }
            return a.offset < b.offset
        }
        return sorted.map(\.element)
    }
}
