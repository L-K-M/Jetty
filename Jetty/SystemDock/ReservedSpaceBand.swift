import AppKit

/// The opaque strip that covers the macOS Dock while Jetty Prime reserves space
/// through it (Reserve space).
///
/// It sits one window level above the Dock and below Jetty's dock panels, so the Dock
/// can't be seen or clicked, and the clicks it takes go nowhere. It leaves out
/// `.fullScreenAuxiliary`, so it stays off full-screen Spaces, where macOS hides its
/// Dock anyway.
final class ReservedSpaceBand {

    private var panel: NSPanel?

    func show(covering frame: CGRect, edge: DockEdge) {
        guard !frame.isEmpty else { hide(); return }
        let panel = self.panel ?? makePanel()
        self.panel = panel
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        if let view = panel.contentView as? BandView, view.edge != edge { view.edge = edge }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    func hide() {
        panel?.orderOut(nil)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.isOpaque = true
        panel.backgroundColor = .windowBackgroundColor
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.contentView = BandView()
        return panel
    }
}

/// The band's look: the window background, with a hairline on the side that faces the
/// rest of the screen.
private final class BandView: NSView {

    var edge: DockEdge = .bottom {
        didSet { needsDisplay = true }
    }

    override var isOpaque: Bool { true }

    // A click on the band must not activate Jetty Prime or reach the Dock beneath.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {}
    override func rightMouseDown(with event: NSEvent) {}

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
        NSColor.separatorColor.setFill()
        let hairline: NSRect
        switch edge {
        case .bottom: hairline = NSRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1)
        case .left: hairline = NSRect(x: bounds.maxX - 1, y: 0, width: 1, height: bounds.height)
        case .right: hairline = NSRect(x: 0, y: 0, width: 1, height: bounds.height)
        case .top: hairline = NSRect(x: 0, y: 0, width: bounds.width, height: 1)
        }
        hairline.fill()
    }
}
