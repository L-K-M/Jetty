import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// A single dock tile: app/file icon (or a built-in widget), a running indicator,
/// an optional hover label, magnification scaling, and a file-drop target. Pointer
/// state is reported up to `DockView`, which drives the magnification curve.
struct DockTileView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let tile: DockTile
    @ObservedObject var preferences: Preferences
    let baseSize: CGFloat
    let scale: CGFloat
    let isHovered: Bool
    let isUnresponsive: Bool
    /// The app is opening (`DockModel.isLaunching`), so the tile bounces
    /// (Appearance ▸ Bounce apps while they open).
    var isLaunching: Bool = false
    /// The edge this dock is anchored to (from the panel's anchor, not the global
    /// preference) so per-display docks with different edges lay out correctly (BUG-4).
    let edge: DockEdge
    /// Whether the clock tile may apply its face zoom. Off in the overflow-scroll
    /// state, where the scroll viewport would clip the oversize face (the same
    /// reason magnification is suspended there).
    var allowsClockZoom: Bool = true
    /// Whether an opening app may bounce out of the strip. Off in the overflow-scroll
    /// state for the same reason as `allowsClockZoom`; the tile pulses instead.
    var allowsLaunchBounce: Bool = true
    /// Whether this tile has its own file-drop action (app opens files, Trash deletes).
    /// Other tiles still let the dock background pin drops, but don't show as targets.
    var acceptsFileDrop: Bool = false

    var onTap: () -> Void
    var onHoverChanged: (Bool) -> Void
    var onDropURLs: ([URL]) -> Void
    /// A file drag entered or left the tile (whether or not it takes the drop).
    var onDropTargetChanged: (Bool) -> Void = { _ in }
    var contextActions: (DockContextAction.Purpose) -> [DockContextAction]
    var onContextMenuPresentationChanged: (Bool) -> Void

    @State private var isDropTargeted = false
    @State private var isPrimaryPressed = false
    @State private var actionPulse = false
    @State private var dropAcceptedPulse = false
    /// When this tile started showing as opening; the bounce (or pulse) is a function
    /// of the time since. Nil while the tile isn't opening.
    @State private var launchStart: Date?

    var body: some View {
        visual
            // Reclaim the dead strip between the icon and the screen edge as part of the
            // tap target so a click slammed to the very edge still hits the icon above
            // it (Fitts' law). `DockView` drops its matching edge-side padding, so the
            // dock's overall size is unchanged.
            .padding(edgeInsets)
            .contentShape(Rectangle())
            .onHover { onHoverChanged($0) }
            .onTapGesture {
                pulseAction()
                onTap()
            }
            .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                loadURLs(from: providers)
                return true
            }
            .overlay { dropHighlight }
            .overlay { actionHighlight }
            .overlay {
                DockContextMenuSource(
                    edge: edge,
                    dockThickness: baseSize + 2 * DockView.padding,
                    actions: { contextActions(.menu) },
                    onPresentationChanged: onContextMenuPresentationChanged,
                    onPrimaryPressChanged: { pressed in
                        isPrimaryPressed = isActionable && pressed
                    })
                    .accessibilityHidden(true)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityLabel)
            .accessibilityValue(accessibilityValue)
            .accessibilityAddTraits(tile.kind.isLayoutOnly ? [] : .isButton)
            .accessibilityActions {
                ForEach(contextActions(.accessibility).filter { !$0.isSeparator }) { action in
                    Button(role: action.isDestructive ? .destructive : nil) {
                        action.action?()
                    } label: {
                        Text(action.title)
                    }
                }
            }
            .help(isUnresponsive ? "\(tile.displayName) - Not Responding" : tile.displayName)
            // Track the pointer with almost no lag so magnification feels immediate
            // even on fast moves (a long spring made the icon visibly trail the cursor).
            .animation(.interactiveSpring(response: 0.10, dampingFraction: 0.9), value: scale)
            .animation(.easeOut(duration: 0.2), value: isHovered)
            .animation(reduceMotion ? nil : .spring(response: 0.2, dampingFraction: 0.65),
                       value: actionPulse)
            .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.55),
                       value: dropAcceptedPulse)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isDropTargeted)
            .onAppear { launchStart = showsLaunch ? Date() : nil }
            .onChange(of: showsLaunch) { launching in launchStart = launching ? Date() : nil }
            .onChange(of: isDropTargeted) { targeted in onDropTargetChanged(targeted) }
    }

    /// The icon (or widget) with its magnification scale, indicator, and label. The
    /// active-app glow is drawn by `DockView` *inside* the clipped glass strip (so it
    /// can't bloom past the dock's edges), not here on the icon.
    private var visual: some View {
        // The bounce is computed from the time since the launch began, redrawn each
        // frame only while the tile is opening. Not a `repeatForever` animation:
        // setting the value back doesn't reliably cancel one (newer SwiftUI runs the
        // new animation alongside the repeating one), so the icon kept bobbing after
        // the app had opened. Nothing here outlives the launch.
        TimelineView(.animation(minimumInterval: nil, paused: launchStart == nil)) { timeline in
            let lift = launchLift(at: timeline.date)
            content
                .opacity(iconOpacity(lift: lift))
                .frame(width: tileWidth, height: tileHeight)
                .scaleEffect(scale, anchor: scaleAnchor)
                .scaleEffect(isPrimaryPressed && !reduceMotion ? 0.94 : 1,
                             anchor: scaleAnchor)
                // The indicator and label overlays below stay put: only the icon bounces.
                .offset(launchBounceOffset(lift: lift))
                // Settle back to rest when the launch ends instead of snapping mid-bounce.
                .animation(.easeOut(duration: 0.15), value: launchStart == nil)
                .brightness(isPrimaryPressed ? -0.10 : 0)
                // Behind the icon, not over it: an overlay darkened the icon and drew
                // the stroke across its edges (the system Dock's pressed look sits
                // *under* the icon). The `brightness` dim above keeps the feedback.
                .background { pressedHighlight }
                .overlay(alignment: .topTrailing) { unresponsiveBadge }
                .overlay(alignment: indicatorAlignment) { indicator }
                .overlay(alignment: labelAlignment) { label }
        }
    }

    /// Padding added on the edge-facing side only, turning the gap between the icon and
    /// the screen edge into hittable tap area (Fitts' law).
    private var edgeInsets: EdgeInsets {
        let p = DockTileGeometry.edgePadding(edge: edge, padding: DockView.padding)
        return EdgeInsets(top: p.top, leading: p.leading, bottom: p.bottom, trailing: p.trailing)
    }

    /// VoiceOver label per tile kind (BUG-9).
    private var accessibilityLabel: String {
        switch tile.kind {
        case .separator: return "Separator"
        case .spacer, .smallSpacer: return "Spacer"
        case .clock: return "Clock"
        case .battery: return "Battery"
        case .systemMonitor: return "System monitor"
        case .worldClock: return "World clock"
        case .pomodoro: return "Pomodoro timer"
        case .weather: return "Weather"
        case .nowPlaying: return "Now playing"
        case .jettyMenu: return "Jetty Menu"
        case .trash: return "Trash"
        case .minimizedWindow: return "Minimized window: \(tile.displayName)"
        case .handoff: return "Handoff: \(tile.displayName)"
        default: return tile.displayName.isEmpty ? "Dock item" : tile.displayName
        }
    }

    private var accessibilityValue: String {
        if tile.kind == .shortcut { return isLaunching ? "Running" : "" }
        guard tile.kind == .application else { return "" }
        if isLaunching { return "Opening" }
        guard tile.isRunning else { return "" }
        var states = ["Running"]
        if tile.isHidden { states.append("Hidden") }
        if isUnresponsive { states.append("Not Responding") }
        return states.joined(separator: ", ")
    }

    private var isActionable: Bool {
        !tile.kind.isLayoutOnly && tile.kind != .runningApps
    }

    @ViewBuilder
    private var pressedHighlight: some View {
        if isPrimaryPressed {
            RoundedRectangle(cornerRadius: max(8, baseSize * 0.20), style: .continuous)
                .fill(Color.black.opacity(0.14))
                .overlay {
                    RoundedRectangle(cornerRadius: max(8, baseSize * 0.20), style: .continuous)
                        .stroke(Color.white.opacity(0.34), lineWidth: 1)
                }
                .padding(1)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var unresponsiveBadge: some View {
        if tile.kind == .application && isUnresponsive {
            Image(systemName: "exclamationmark.circle.fill")
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, .red)
                .font(.system(size: max(12, baseSize * 0.28), weight: .bold))
                .offset(x: 2, y: -2)
                .help("Not Responding")
                .accessibilityHidden(true)
        }
    }

    // MARK: Hidden and opening apps

    /// Whether to show this tile as opening: the app is launching (or the shortcut
    /// is running) and the bounce is turned on.
    private var showsLaunch: Bool {
        isLaunching && preferences.bounceWhileLaunching
    }

    /// Opening apps bounce, unless Reduce Motion is on or the overflow-scroll
    /// viewport would clip the bounce: then the icon pulses in place instead.
    private var bouncesWhileLaunching: Bool {
        showsLaunch && allowsLaunchBounce && !reduceMotion
    }

    private func iconOpacity(lift: CGFloat) -> Double {
        if showsLaunch && !bouncesWhileLaunching { return 1 - (1 - Self.dimmedOpacity) * Double(lift) }
        if tile.kind == .application && tile.isHidden && preferences.dimHiddenApps { return Self.dimmedOpacity }
        return 1
    }

    private static let dimmedOpacity = 0.45

    /// How far through a bounce the tile is at `date` (`DockLayout.launchBounceLift`).
    private func launchLift(at date: Date) -> CGFloat {
        guard let launchStart else { return 0 }
        return DockLayout.launchBounceLift(elapsed: date.timeIntervalSince(launchStart))
    }

    /// Toward screen center, up to `DockLayout.launchBounceFactor` of the icon size; the
    /// panel budgets the room for it (`DockLayout.launchBounceHeadroom`).
    private func launchBounceOffset(lift: CGFloat) -> CGSize {
        guard bouncesWhileLaunching else { return .zero }
        let height = baseSize * DockLayout.launchBounceFactor * lift
        switch edge {
        case .bottom: return CGSize(width: 0, height: -height)
        case .top: return CGSize(width: 0, height: height)
        case .left: return CGSize(width: height, height: 0)
        case .right: return CGSize(width: -height, height: 0)
        }
    }


    // MARK: Content per kind

    @ViewBuilder
    private var content: some View {
        switch tile.kind {
        case .separator where preferences.showDividerLines:
            Rectangle()
                .fill(Color.primary.opacity(0.18))
                .frame(width: edge.isHorizontal ? 1 : baseSize * 0.5,
                       height: edge.isHorizontal ? baseSize * 0.5 : 1)
        case .separator, .spacer, .smallSpacer:
            Color.clear
        case .clock:
            ClockWidgetView(preferences: preferences, height: baseSize, edge: edge,
                            allowsZoom: allowsClockZoom)
        case .battery:
            BatteryWidgetView(height: baseSize, tint: preferences.tintColor)
        case .systemMonitor:
            SystemMonitorWidgetView(height: baseSize, tint: preferences.tintColor,
                                    style: preferences.systemMonitorStyle,
                                    showNetwork: preferences.systemMonitorShowNetwork)
        case .worldClock:
            WorldClockWidgetView(preferences: preferences, height: baseSize)
        case .pomodoro:
            PomodoroWidgetView(height: baseSize, tint: preferences.tintColor)
        case .weather:
            WeatherWidgetView(preferences: preferences, height: baseSize, tint: preferences.tintColor)
        case .nowPlaying:
            NowPlayingWidgetView(height: baseSize, tint: preferences.tintColor)
        case .jettyMenu:
            Image(systemName: JettyMenuGlyph.resolved(preferences.jettyMenuSymbol))
                .resizable().scaledToFit().padding(baseSize * 0.18)
                .foregroundStyle(preferences.glyphColor)
        case .minimizedWindow:
            minimizedWindowImage
        case .handoff:
            handoffImage
        default:
            iconImage
        }
    }

    /// A minimized window, as in the macOS Dock: a picture of the window with its app's
    /// icon in the corner. Without Screen Recording, the app's icon with a window badge.
    @ViewBuilder
    private var minimizedWindowImage: some View {
        let badge = baseSize * 0.42
        if let thumbnail = tile.thumbnail {
            Image(nsImage: thumbnail).resizable().scaledToFit()
                .padding(baseSize * 0.08)
                .shadow(color: .black.opacity(0.3), radius: 1.5, y: 1)
                .overlay(alignment: .bottomTrailing) {
                    if let icon = tile.icon {
                        Image(nsImage: icon).resizable().scaledToFit().frame(width: badge, height: badge)
                    }
                }
        } else {
            iconImage
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "macwindow")
                        .resizable().scaledToFit()
                        .frame(width: badge * 0.6, height: badge * 0.6)
                        .padding(3)
                        .background(Circle().fill(.regularMaterial))
                }
        }
    }

    /// A Handoff offer, as in the macOS Dock: the app with a device badge.
    private var handoffImage: some View {
        let badge = baseSize * 0.42
        return iconImage
            .overlay(alignment: .topTrailing) {
                Image(systemName: "iphone")
                    .resizable().scaledToFit()
                    .frame(width: badge * 0.6, height: badge * 0.6)
                    .padding(3)
                    .background(Circle().fill(.regularMaterial))
            }
    }

    @ViewBuilder
    private var iconImage: some View {
        if let icon = tile.icon {
            Image(nsImage: icon).resizable().scaledToFit().padding(2)
        } else {
            Image(systemName: fallbackSymbol).resizable().scaledToFit()
                .padding(baseSize * 0.2).foregroundStyle(.secondary)
        }
    }

    private var fallbackSymbol: String {
        switch tile.kind {
        case .trash: return "trash"
        case .folder: return "folder.fill"
        case .url: return "globe"
        case .file: return "doc.fill"
        case .shortcut: return "bolt.fill"
        case .handoff: return "laptopcomputer.and.iphone"
        default: return "app.dashed"
        }
    }

    // MARK: Running indicator

    @ViewBuilder
    private var indicator: some View {
        if tile.isRunning && tile.kind == .application {
            switch preferences.indicatorStyle {
            case .dot:
                Circle().fill(preferences.indicatorColor)
                    .frame(width: 4, height: 4).padding(2)
            case .bar:
                RoundedRectangle(cornerRadius: 1).fill(preferences.indicatorColor)
                    .frame(width: edge.isHorizontal ? baseSize * 0.4 : 3,
                           height: edge.isHorizontal ? 3 : baseSize * 0.4)
                    .padding(1)
            case .underline:
                RoundedRectangle(cornerRadius: 1).fill(preferences.indicatorColor)
                    .frame(width: edge.isHorizontal ? baseSize * 0.6 : 2,
                           height: edge.isHorizontal ? 2 : baseSize * 0.6)
            case .none:
                EmptyView()
            }
        }
    }

    private var indicatorAlignment: Alignment {
        switch edge {
        case .bottom: return .bottom
        case .top: return .top
        case .left: return .leading
        case .right: return .trailing
        }
    }

    // MARK: Hover label

    /// The label floats toward screen center (never toward the screen edge, where it
    /// would leave the panel and be clipped): above a bottom dock, below a top dock,
    /// and beside a vertical dock — matching the system Dock (BUG: clipped labels).
    private var labelAlignment: Alignment {
        switch edge {
        case .bottom: return .top
        case .top: return .bottom
        case .left: return .trailing
        case .right: return .leading
        }
    }

    private var labelOffset: CGSize {
        let d = baseSize * DockLayout.hoverLabelOffsetFactor
        switch edge {
        case .bottom: return CGSize(width: 0, height: -d)
        case .top: return CGSize(width: 0, height: d)
        case .left: return CGSize(width: d, height: 0)
        case .right: return CGSize(width: -d, height: 0)
        }
    }

    @ViewBuilder
    private var label: some View {
        if isHovered && preferences.showLabels && !tile.displayName.isEmpty
            && !tile.kind.isLayoutOnly && tile.kind != .clock {
            Text(tile.displayName)
                .font(.caption2)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(.thinMaterial, in: Capsule())
                .fixedSize()
                .offset(labelOffset)
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private var dropHighlight: some View {
        if isDropTargeted && acceptsFileDrop {
            if tile.kind == .trash {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.red.opacity(0.24))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(Color.red, lineWidth: 3)
                    }
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "arrow.down")
                            .font(.system(size: max(10, baseSize * 0.22), weight: .bold))
                            .foregroundStyle(.white)
                            .padding(max(4, baseSize * 0.08))
                            .background(Color.red, in: Circle())
                            .overlay(Circle().stroke(.white.opacity(0.9), lineWidth: 1))
                            .padding(2)
                    }
                    .shadow(color: .red.opacity(0.45), radius: 8)
                    .allowsHitTesting(false)
            } else {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(preferences.tintColor.opacity(0.18))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(preferences.tintColor, lineWidth: 2)
                    }
                    .allowsHitTesting(false)
            }
        }
    }

    @ViewBuilder
    private var actionHighlight: some View {
        if tile.kind == .trash, actionPulse || dropAcceptedPulse {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(dropAcceptedPulse ? Color.red : preferences.tintColor,
                        lineWidth: dropAcceptedPulse ? 4 : 2)
                .padding(3)
                .opacity(reduceMotion ? 1 : 0.9)
                .allowsHitTesting(false)
        }
    }

    private func pulseAction() {
        guard tile.kind == .trash else { return }
        actionPulse = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { actionPulse = false }
    }

    private func pulseDropAccepted() {
        guard tile.kind == .trash else { return }
        dropAcceptedPulse = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { dropAcceptedPulse = false }
    }

    // MARK: Geometry

    private var tileWidth: CGFloat {
        // One rule, shared with `DockLayout.tileExtent`, so panel sizing and rendering
        // cannot drift. All this half decides is *which* clock factor to hand it: the
        // zoomed one normally, but the resting one while overflow-scrolling, where the
        // face renders unzoomed (`allowsClockZoom` is false) and a zoom-wide tile would
        // be a slab of empty glass around a 1× face.
        DockTileGeometry.frameWidth(
            kind: tile.kind, baseSize: baseSize, edge: edge,
            clockWidthFactor: DockLayout.clockTileWidthFactor(
                zoom: allowsClockZoom ? CGFloat(preferences.effectiveClockZoom) : 1,
                face: preferences.clockFace))
    }

    /// One rule with `DockLayout.tileExtent`, like `tileWidth`: `baseSize`, except a
    /// spacer's length on a vertical dock.
    private var tileHeight: CGFloat {
        DockTileGeometry.frameHeight(kind: tile.kind, baseSize: baseSize, edge: edge)
    }

    private var scaleAnchor: UnitPoint {
        switch edge {
        case .bottom: return .bottom
        case .top: return .top
        case .left: return .leading
        case .right: return .trailing
        }
    }

    private func loadURLs(from providers: [NSItemProvider]) {
        var urls: [URL] = []
        let group = DispatchGroup()
        let lock = NSLock()
        for provider in providers {
            group.enter()
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                if let url {
                    lock.lock()
                    urls.append(url)
                    lock.unlock()
                }
                group.leave()
            }
        }
        group.notify(queue: .main) {
            if !urls.isEmpty {
                onDropURLs(urls)
                pulseDropAccepted()
            }
        }
    }
}
