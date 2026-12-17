import AppKit

extension NSApplication {
    /// True while the user's **Show Dock icon** option is on. Jetty Prime then stays
    /// `.regular` for good, so closing Settings must not drop it to `.accessory`.
    private(set) static var showsDockIcon = false

    /// Applies **Show Dock icon** (Settings ▸ General): `.regular` while it's on. Turned
    /// off, Jetty Prime goes back to `.accessory`, unless a window such as Settings is
    /// still open, which reverts it when it closes.
    func applyDockIconPreference(_ show: Bool) {
        NSApplication.showsDockIcon = show
        if show {
            if activationPolicy() != .regular { setActivationPolicy(.regular) }
        } else {
            revertToAccessoryIfNoOrdinaryWindows(excluding: nil)
        }
    }

    /// Reverts Jetty to its menu-bar agent policy (`.accessory`, no Dock icon),
    /// **unless another ordinary window is still visible** or the user asked for a
    /// Dock icon.
    ///
    /// Jetty is an `.accessory` app; it switches to `.regular` while a titled window
    /// (Settings) is open so that window can take focus, and each such window calls
    /// this when it closes. The guard — ignore the window that's closing
    /// (`excluding`) and stay `.regular` if any other titled, main-capable window
    /// remains — means closing one window while another is still open no longer drops
    /// the Dock presence the open one needs. The borderless, non-activating dock /
    /// Jetty-Menu panels can't become main, so they're never counted.
    func revertToAccessoryIfNoOrdinaryWindows(excluding window: NSWindow?) {
        guard !NSApplication.showsDockIcon else { return }
        // `isVisible` is false for a miniaturized window, but a minimized Settings
        // window still needs the app to stay `.regular` — dropping to `.accessory`
        // removes its Dock thumbnail and strands it off-screen.
        let otherOrdinaryWindowOpen = windows.contains {
            $0 != window && ($0.isVisible || $0.isMiniaturized) && $0.canBecomeMain
        }
        if !otherOrdinaryWindowOpen { setActivationPolicy(.accessory) }
    }
}
