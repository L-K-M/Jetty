import Foundation

/// The macOS Dock's Handoff item: an app in use on a nearby iPhone, iPad or Mac that
/// this Mac can continue (Settings ▸ Permissions ▸ From the macOS Dock). Portable, so
/// the slot merge that places these tiles stays unit-tested; `SystemDockReader` fills
/// it in on macOS.
struct HandoffItemInfo: Equatable {
    /// The Dock item's title. It also finds the item again when the tile is clicked.
    var title: String
    /// The Mac app that continues the activity, when the Dock names one.
    var bundleIdentifier: String?
}
