import Foundation

/// A minimized window, for the tile Jetty Prime shows for it (Settings ▸ Permissions ▸
/// Minimized windows). Portable, so the slot merge that places these tiles stays
/// unit-tested; `MinimizedWindowsModel` fills it in on macOS.
struct MinimizedWindowInfo: Equatable {
    /// The window server's id for the window (`CGWindowID`).
    var windowID: UInt32
    var pid: Int32
    var bundleIdentifier: String?
    var appName: String
    var title: String
}
