import Foundation
#if canImport(LiveryKit)
import LiveryKit
#else
import LiveryCore
#endif
#if canImport(SwiftUI)
import SwiftUI
#endif
// Launch-at-login is the one preference backed by a system service rather than by
// `UserDefaults`, and `SMAppService` is Darwin-only. The property stays on both
// platforms so call sites compile; only the three sites that talk to the service are
// guarded. A Linux autostart backend (an XDG `.desktop` entry) is not this step's job.
#if canImport(ServiceManagement)
import ServiceManagement
#endif

/// User-facing settings, backed by `UserDefaults`.
///
/// An `ObservableObject` so SwiftUI settings views (and the dock) update live. A
/// custom `UserDefaults` can be injected for tests. Numeric values are clamped on
/// write so corrupted storage can't break the UI. Mirrors Zap's `Preferences`.
///
/// Off Darwin, `ObservableObject` and `@Published` resolve to the in-module shim in
/// `Common/ObservationCompat.swift` (JP-02), not Combine — which is why the
/// conformance below needs no platform guard.
final class Preferences: ObservableObject {

    static let shared = Preferences()

    private let defaults: UserDefaults

    // MARK: Defaults

    enum Default {
        // Appearance
        static let material = DockMaterial.liquidGlass
        static let tintHex = "#0A7AFF"
        static let gradientHex = "#3A3A3C"
        static let gradientAngle = 0.0
        static let backgroundOpacity = 0.55
        static let iconSize = 52.0
        static let tileSpacing = 8.0
        static let cornerRadius = 22.0
        static let magnificationEnabled = true
        static let magnification = 1.5
        static let indicatorStyle = IndicatorStyle.dot
        static let indicatorHex = "#FFFFFF"
        /// Foreground color of the Jetty-menu dock glyph. Separate from `tintHex` (the
        /// background tint) so the symbol always contrasts against the glass — using the
        /// background tint for both can never read well. White suits the default dark glass.
        static let glyphHex = "#FFFFFF"
        static let showLabels = false
        static let accentGlow = true
        // Running-app tiles: dim hidden apps (off, as in the macOS Dock) and bounce
        // an app's tile while it opens (on, as in the macOS Dock).
        static let dimHiddenApps = false
        static let bounceWhileLaunching = true
        static let showDividerLines = true
        static let windowPreviewMode = WindowPreviewMode.names
        static let showMinimizedWindows = false
        static let showHandoffItems = false
        static let showDockMenuItems = false
        // Position
        static let edge = DockEdge.bottom
        static let alignment = DockAlignment.center
        static let offset = 0.0
        static let inset = 0.0
        // Behavior
        static let autoHide = true
        static let revealTrigger = RevealTrigger.both
        static let shiftKeepsDockHidden = true
        static let hideDuringGameMode = false
        static let revealDelayMs = 60.0
        static let hideDelayMs = 350.0
        static let hideDistance = 12.0
        static let showRunningApps = true
        static let runningAppsOrder = RunningAppsOrder.launched
        static let excludedRunningApps: [String] = []
        static let manageSystemDock = true
        static let reserveSpace = false
        static let showDockIcon = false
        static let animationMs = 140.0
        // Clicks. Plain, ⇧ and ⌘ keep Jetty's original behaviour; ⌥ and ⌥⌘
        // follow the macOS Dock.
        static let appClickAction = AppClickAction.showAllWindows
        static let appOptionClickAction = AppClickAction.hidePrevious
        static let appShiftClickAction = AppClickAction.showAllWindows
        static let appCommandClickAction = AppClickAction.showInFinder
        static let appOptionCommandClickAction = AppClickAction.hideOthers
        static let folderClickAction = FolderClickAction.openInFinder
        static let folderShiftClickAction = FolderClickAction.showContents
        static let folderCommandClickAction = FolderClickAction.showInFinder
        // Decorations / CRT (Zap-style retro flourishes)
        static let decorationStyle = DecorationStyle.none
        static let decorationPosition = DecorationPosition.topTrailing
        static let decorationOpacity = 1.0
        static let decorationSize = 12.0
        static let crtEnabled = false
        static let crtIntensity = 0.5
        // Trash tile
        static let trashIconStyle = TrashIconStyle.default
        static let trashNeverLooksFull = false
        // Clock widget
        static let clockShowDate = true
        static let clockShowSeconds = false
        static let clockUse24Hour = false
        static let clockShowWeekday = false
        static let clockFace = ClockFaceStyle.digital
        /// Watch-face zoom (1.0–2.5×). The clock tile widens with the face
        /// (`DockLayout.clockTileWidthFactor`) so it never overlaps neighbors.
        static let clockFaceZoom = 1.0
        // System Monitor tile
        static let systemMonitorStyle = SystemMonitorStyle.bars
        static let systemMonitorShowNetwork = true
        // Jetty Menu tile
        static let jettyMenuSymbol = JettyMenuGlyph.fallback
        // Hotkeys
        static let toggleHotkey = HotkeyBinding.defaultToggle
        static let menuHotkey = HotkeyBinding.defaultMenu
        // Info widgets (ND-3)
        static let worldClockTimeZone = "Europe/London"
        static let pomodoroMinutes = 25.0
        static let weatherLatitude = 0.0
        static let weatherLongitude = 0.0
        static let weatherUseCelsius = true
    }

    private enum Key {
        static let material = "material"
        static let tintHex = "tintHex"
        static let gradientHex = "gradientHex"
        static let gradientAngle = "gradientAngle"
        static let backgroundOpacity = "backgroundOpacity"
        static let iconSize = "iconSize"
        static let tileSpacing = "tileSpacing"
        static let cornerRadius = "cornerRadius"
        static let magnificationEnabled = "magnificationEnabled"
        static let magnification = "magnification"
        static let indicatorStyle = "indicatorStyle"
        static let indicatorHex = "indicatorHex"
        static let showLabels = "showLabels"
        static let accentGlow = "accentGlow"
        static let dimHiddenApps = "dimHiddenApps"
        static let bounceWhileLaunching = "bounceWhileLaunching"
        static let showDividerLines = "showDividerLines"
        static let windowPreviewMode = "windowPreviewMode"
        static let showMinimizedWindows = "showMinimizedWindows"
        static let showHandoffItems = "showHandoffItems"
        static let showDockMenuItems = "showDockMenuItems"
        static let edge = "edge"
        static let alignment = "alignment"
        static let offset = "offset"
        static let inset = "inset"
        static let autoHide = "autoHide"
        static let revealTrigger = "revealTrigger"
        static let shiftKeepsDockHidden = "shiftKeepsDockHidden"
        static let hideDuringGameMode = "hideDuringGameMode"
        static let revealDelayMs = "revealDelayMs"
        static let hideDelayMs = "hideDelayMs"
        static let hideDistance = "hideDistance"
        static let showRunningApps = "showRunningApps"
        static let runningAppsOrder = "runningAppsOrder"
        static let excludedRunningApps = "excludedRunningApps"
        static let manageSystemDock = "manageSystemDock"
        static let reserveSpace = "reserveSpace"
        static let showDockIcon = "showDockIcon"
        static let animationMs = "animationMs"
        static let appClickAction = "appClickAction"
        static let appOptionClickAction = "appOptionClickAction"
        static let appShiftClickAction = "appShiftClickAction"
        static let appCommandClickAction = "appCommandClickAction"
        static let appOptionCommandClickAction = "appOptionCommandClickAction"
        static let folderClickAction = "folderClickAction"
        static let folderShiftClickAction = "folderShiftClickAction"
        static let folderCommandClickAction = "folderCommandClickAction"
        static let decorationStyle = "decorationStyle"
        static let decorationPosition = "decorationPosition"
        static let decorationOpacity = "decorationOpacity"
        static let decorationSize = "decorationSize"
        static let crtEnabled = "crtEnabled"
        static let crtIntensity = "crtIntensity"
        static let clockShowDate = "clockShowDate"
        static let clockShowSeconds = "clockShowSeconds"
        static let clockUse24Hour = "clockUse24Hour"
        static let clockShowWeekday = "clockShowWeekday"
        static let clockFace = "clockFace"
        static let clockFaceZoom = "clockFaceZoom"
        static let trashIconStyle = "trashIconStyle"
        static let trashNeverLooksFull = "trashNeverLooksFull"
        /// Legacy pre-face-styles key, read only to migrate old installs.
        static let legacyClockAnalog = "clockAnalog"
        static let systemMonitorStyle = "systemMonitorStyle"
        static let systemMonitorShowNetwork = "systemMonitorShowNetwork"
        static let jettyMenuSymbol = "jettyMenuSymbol"
        static let glyphHex = "glyphHex"
        static let toggleHotkey = "toggleHotkey"
        static let menuHotkey = "menuHotkey"
        static let worldClockTimeZone = "worldClockTimeZone"
        static let pomodoroMinutes = "pomodoroMinutes"
        static let weatherLatitude = "weatherLatitude"
        static let weatherLongitude = "weatherLongitude"
        static let weatherUseCelsius = "weatherUseCelsius"
    }

    // MARK: Appearance

    @Published var material: DockMaterial { didSet { defaults.set(material.rawValue, forKey: Key.material) } }
    @Published var tintHex: String { didSet { defaults.set(tintHex, forKey: Key.tintHex) } }
    @Published var gradientHex: String { didSet { defaults.set(gradientHex, forKey: Key.gradientHex) } }
    @Published var gradientAngle: Double { didSet { defaults.set(gradientAngle, forKey: Key.gradientAngle) } }
    @Published var backgroundOpacity: Double { didSet { defaults.set(backgroundOpacity, forKey: Key.backgroundOpacity) } }
    @Published var iconSize: Double { didSet { defaults.set(iconSize, forKey: Key.iconSize) } }
    @Published var tileSpacing: Double { didSet { defaults.set(tileSpacing, forKey: Key.tileSpacing) } }
    @Published var cornerRadius: Double { didSet { defaults.set(cornerRadius, forKey: Key.cornerRadius) } }
    @Published var magnificationEnabled: Bool { didSet { defaults.set(magnificationEnabled, forKey: Key.magnificationEnabled) } }
    @Published var magnification: Double { didSet { defaults.set(magnification, forKey: Key.magnification) } }
    @Published var indicatorStyle: IndicatorStyle { didSet { defaults.set(indicatorStyle.rawValue, forKey: Key.indicatorStyle) } }
    @Published var indicatorHex: String { didSet { defaults.set(indicatorHex, forKey: Key.indicatorHex) } }
    /// Foreground color of the Jetty-menu dock glyph — independent of the background tint.
    @Published var glyphHex: String { didSet { defaults.set(glyphHex, forKey: Key.glyphHex) } }
    @Published var showLabels: Bool { didSet { defaults.set(showLabels, forKey: Key.showLabels) } }
    @Published var accentGlow: Bool { didSet { defaults.set(accentGlow, forKey: Key.accentGlow) } }
    @Published var dimHiddenApps: Bool { didSet { defaults.set(dimHiddenApps, forKey: Key.dimHiddenApps) } }
    @Published var bounceWhileLaunching: Bool { didSet { defaults.set(bounceWhileLaunching, forKey: Key.bounceWhileLaunching) } }
    /// Off: dividers keep their gap but draw no line (Appearance ▸ Show divider lines).
    @Published var showDividerLines: Bool { didSet { defaults.set(showDividerLines, forKey: Key.showDividerLines) } }
    @Published var windowPreviewMode: WindowPreviewMode { didSet { defaults.set(windowPreviewMode.rawValue, forKey: Key.windowPreviewMode) } }
    /// Shows each minimized window as a tile at the end of the dock (needs
    /// Accessibility; thumbnails need Screen Recording).
    @Published var showMinimizedWindows: Bool { didSet { defaults.set(showMinimizedWindows, forKey: Key.showMinimizedWindows) } }
    /// Shows the macOS Dock's Handoff item (an app in use on a nearby iPhone, iPad or
    /// Mac) as a tile. Read from the macOS Dock, so it needs Accessibility.
    @Published var showHandoffItems: Bool { didSet { defaults.set(showHandoffItems, forKey: Key.showHandoffItems) } }
    /// Adds a running app's own Dock menu items (Safari's New Window, Music's playback
    /// controls) to its tile's menu. Read from the macOS Dock, so it needs Accessibility.
    @Published var showDockMenuItems: Bool { didSet { defaults.set(showDockMenuItems, forKey: Key.showDockMenuItems) } }

    // MARK: Position

    @Published var edge: DockEdge { didSet { defaults.set(edge.rawValue, forKey: Key.edge) } }
    @Published var alignment: DockAlignment { didSet { defaults.set(alignment.rawValue, forKey: Key.alignment) } }
    @Published var offset: Double { didSet { defaults.set(offset, forKey: Key.offset) } }
    @Published var inset: Double { didSet { defaults.set(inset, forKey: Key.inset) } }

    // MARK: Behavior

    @Published var autoHide: Bool { didSet { defaults.set(autoHide, forKey: Key.autoHide) } }
    @Published var revealTrigger: RevealTrigger { didSet { defaults.set(revealTrigger.rawValue, forKey: Key.revealTrigger) } }
    /// Holding Shift keeps an auto-hidden dock from revealing at the edge, so a drag or
    /// selection along the edge doesn't pop it up.
    @Published var shiftKeepsDockHidden: Bool { didSet { defaults.set(shiftKeepsDockHidden, forKey: Key.shiftKeepsDockHidden) } }
    /// Keeps every dock hidden while a game runs full screen, which is when macOS turns
    /// Game Mode on (see `GameModeHeuristic`). The toggle hotkey still shows them.
    @Published var hideDuringGameMode: Bool { didSet { defaults.set(hideDuringGameMode, forKey: Key.hideDuringGameMode) } }
    @Published var revealDelayMs: Double { didSet { defaults.set(revealDelayMs, forKey: Key.revealDelayMs) } }
    @Published var hideDelayMs: Double { didSet { defaults.set(hideDelayMs, forKey: Key.hideDelayMs) } }
    /// How far (points) the pointer may drift from the revealed dock before the
    /// hide countdown starts.
    @Published var hideDistance: Double { didSet { defaults.set(hideDistance, forKey: Key.hideDistance) } }
    @Published var showRunningApps: Bool { didSet { defaults.set(showRunningApps, forKey: Key.showRunningApps) } }
    @Published var runningAppsOrder: RunningAppsOrder { didSet { defaults.set(runningAppsOrder.rawValue, forKey: Key.runningAppsOrder) } }
    /// Bundle ids of apps that never get a tile just for running (a pinned one still shows).
    @Published var excludedRunningApps: [String] { didSet { defaults.set(excludedRunningApps, forKey: Key.excludedRunningApps) } }
    @Published var manageSystemDock: Bool { didSet { defaults.set(manageSystemDock, forKey: Key.manageSystemDock) } }
    /// Keeps windows clear of the dock on the main display by showing the macOS Dock
    /// under it on the same edge (see `ReservedSpace`). Needs `manageSystemDock`.
    @Published var reserveSpace: Bool { didSet { defaults.set(reserveSpace, forKey: Key.reserveSpace) } }
    /// Gives Jetty Prime a Dock icon, a place in the app switcher and a menu bar while
    /// it's active (the `.regular` activation policy). Off, it stays a menu-bar app.
    @Published var showDockIcon: Bool { didSet { defaults.set(showDockIcon, forKey: Key.showDockIcon) } }
    @Published var animationMs: Double { didSet { defaults.set(animationMs, forKey: Key.animationMs) } }

    // MARK: Clicks
    // One action per click slot; `AppClickSlot.preference` and
    // `FolderClickSlot.preference` map each slot to its property.

    @Published var appClickAction: AppClickAction { didSet { defaults.set(appClickAction.rawValue, forKey: Key.appClickAction) } }
    @Published var appOptionClickAction: AppClickAction { didSet { defaults.set(appOptionClickAction.rawValue, forKey: Key.appOptionClickAction) } }
    @Published var appShiftClickAction: AppClickAction { didSet { defaults.set(appShiftClickAction.rawValue, forKey: Key.appShiftClickAction) } }
    @Published var appCommandClickAction: AppClickAction { didSet { defaults.set(appCommandClickAction.rawValue, forKey: Key.appCommandClickAction) } }
    @Published var appOptionCommandClickAction: AppClickAction { didSet { defaults.set(appOptionCommandClickAction.rawValue, forKey: Key.appOptionCommandClickAction) } }
    @Published var folderClickAction: FolderClickAction { didSet { defaults.set(folderClickAction.rawValue, forKey: Key.folderClickAction) } }
    @Published var folderShiftClickAction: FolderClickAction { didSet { defaults.set(folderShiftClickAction.rawValue, forKey: Key.folderShiftClickAction) } }
    @Published var folderCommandClickAction: FolderClickAction { didSet { defaults.set(folderCommandClickAction.rawValue, forKey: Key.folderCommandClickAction) } }

    // MARK: Decorations / CRT

    @Published var decorationStyle: DecorationStyle { didSet { defaults.set(decorationStyle.rawValue, forKey: Key.decorationStyle) } }
    @Published var decorationPosition: DecorationPosition { didSet { defaults.set(decorationPosition.rawValue, forKey: Key.decorationPosition) } }
    @Published var decorationOpacity: Double { didSet { defaults.set(decorationOpacity, forKey: Key.decorationOpacity) } }
    @Published var decorationSize: Double { didSet { defaults.set(decorationSize, forKey: Key.decorationSize) } }
    @Published var crtEnabled: Bool { didSet { defaults.set(crtEnabled, forKey: Key.crtEnabled) } }
    @Published var crtIntensity: Double { didSet { defaults.set(crtIntensity, forKey: Key.crtIntensity) } }

    // MARK: Clock widget

    @Published var clockShowDate: Bool { didSet { defaults.set(clockShowDate, forKey: Key.clockShowDate) } }
    @Published var clockShowSeconds: Bool { didSet { defaults.set(clockShowSeconds, forKey: Key.clockShowSeconds) } }
    @Published var clockUse24Hour: Bool { didSet { defaults.set(clockUse24Hour, forKey: Key.clockUse24Hour) } }
    @Published var clockShowWeekday: Bool { didSet { defaults.set(clockShowWeekday, forKey: Key.clockShowWeekday) } }
    @Published var clockFace: ClockFaceStyle { didSet { defaults.set(clockFace.rawValue, forKey: Key.clockFace) } }
    @Published var clockFaceZoom: Double { didSet { defaults.set(clockFaceZoom, forKey: Key.clockFaceZoom) } }
    @Published var trashIconStyle: TrashIconStyle { didSet { defaults.set(trashIconStyle.rawValue, forKey: Key.trashIconStyle) } }
    /// The Trash tile always shows the empty can, whatever is in the Trash.
    @Published var trashNeverLooksFull: Bool { didSet { defaults.set(trashNeverLooksFull, forKey: Key.trashNeverLooksFull) } }
    @Published var systemMonitorStyle: SystemMonitorStyle { didSet { defaults.set(systemMonitorStyle.rawValue, forKey: Key.systemMonitorStyle) } }
    @Published var systemMonitorShowNetwork: Bool { didSet { defaults.set(systemMonitorShowNetwork, forKey: Key.systemMonitorShowNetwork) } }
    @Published var jettyMenuSymbol: String { didSet { defaults.set(jettyMenuSymbol, forKey: Key.jettyMenuSymbol) } }

    // MARK: Hotkeys

    @Published var toggleHotkey: HotkeyBinding { didSet { defaults.set(toggleHotkey.jsonString, forKey: Key.toggleHotkey) } }
    @Published var menuHotkey: HotkeyBinding { didSet { defaults.set(menuHotkey.jsonString, forKey: Key.menuHotkey) } }

    // MARK: Info widgets

    @Published var worldClockTimeZone: String { didSet { defaults.set(worldClockTimeZone, forKey: Key.worldClockTimeZone) } }
    @Published var pomodoroMinutes: Double { didSet { defaults.set(pomodoroMinutes, forKey: Key.pomodoroMinutes) } }
    // Clamp at the write site (not only in `init`) so a typo like 377.7 in the Settings
    // TextField can't persist an out-of-range coordinate that errors the API all session
    // and then silently snaps to a different wrong value on next launch (F-M9).
    @Published var weatherLatitude: Double {
        didSet {
            let c = Self.clamp(weatherLatitude, -90, 90)
            if c != weatherLatitude { weatherLatitude = c; return }
            defaults.set(weatherLatitude, forKey: Key.weatherLatitude)
        }
    }
    @Published var weatherLongitude: Double {
        didSet {
            let c = Self.clamp(weatherLongitude, -180, 180)
            if c != weatherLongitude { weatherLongitude = c; return }
            defaults.set(weatherLongitude, forKey: Key.weatherLongitude)
        }
    }
    @Published var weatherUseCelsius: Bool { didSet { defaults.set(weatherUseCelsius, forKey: Key.weatherUseCelsius) } }

    // MARK: Launch at login

    /// Backed by `SMAppService`, not `UserDefaults`. Setting it (un)registers the
    /// login item; reading reflects the live service status.
    @Published var launchAtLogin: Bool {
        didSet {
            guard oldValue != launchAtLogin else { return }
            applyLaunchAtLogin(launchAtLogin)
        }
    }

    // MARK: Init

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let d = Default.self

        func string(_ key: String, _ fallback: String) -> String { defaults.string(forKey: key) ?? fallback }
        func double(_ key: String, _ fallback: Double) -> Double { defaults.object(forKey: key) == nil ? fallback : defaults.double(forKey: key) }
        func bool(_ key: String, _ fallback: Bool) -> Bool { defaults.object(forKey: key) == nil ? fallback : defaults.bool(forKey: key) }

        material = DockMaterial(rawValue: string(Key.material, d.material.rawValue)) ?? d.material
        tintHex = string(Key.tintHex, d.tintHex)
        gradientHex = string(Key.gradientHex, d.gradientHex)
        gradientAngle = Self.normalizeAngle(double(Key.gradientAngle, d.gradientAngle))
        backgroundOpacity = Self.clamp(double(Key.backgroundOpacity, d.backgroundOpacity), 0, 1)
        iconSize = Self.clamp(double(Key.iconSize, d.iconSize), 24, 128)
        tileSpacing = Self.clamp(double(Key.tileSpacing, d.tileSpacing), 0, 32)
        cornerRadius = Self.clamp(double(Key.cornerRadius, d.cornerRadius), 0, 40)
        magnificationEnabled = bool(Key.magnificationEnabled, d.magnificationEnabled)
        magnification = Self.clamp(double(Key.magnification, d.magnification), 1, 2.5)
        indicatorStyle = IndicatorStyle(rawValue: string(Key.indicatorStyle, d.indicatorStyle.rawValue)) ?? d.indicatorStyle
        indicatorHex = string(Key.indicatorHex, d.indicatorHex)
        glyphHex = string(Key.glyphHex, d.glyphHex)
        showLabels = bool(Key.showLabels, d.showLabels)
        accentGlow = bool(Key.accentGlow, d.accentGlow)
        dimHiddenApps = bool(Key.dimHiddenApps, d.dimHiddenApps)
        bounceWhileLaunching = bool(Key.bounceWhileLaunching, d.bounceWhileLaunching)
        showDividerLines = bool(Key.showDividerLines, d.showDividerLines)
        windowPreviewMode = WindowPreviewMode(rawValue: string(Key.windowPreviewMode, d.windowPreviewMode.rawValue)) ?? d.windowPreviewMode
        showMinimizedWindows = bool(Key.showMinimizedWindows, d.showMinimizedWindows)
        showHandoffItems = bool(Key.showHandoffItems, d.showHandoffItems)
        showDockMenuItems = bool(Key.showDockMenuItems, d.showDockMenuItems)

        edge = DockEdge(rawValue: string(Key.edge, d.edge.rawValue)) ?? d.edge
        alignment = DockAlignment(rawValue: string(Key.alignment, d.alignment.rawValue)) ?? d.alignment
        offset = Self.clamp(double(Key.offset, d.offset), -600, 600)
        inset = DockAnchor.clampInset(double(Key.inset, d.inset))

        autoHide = bool(Key.autoHide, d.autoHide)
        revealTrigger = RevealTrigger(rawValue: string(Key.revealTrigger, d.revealTrigger.rawValue)) ?? d.revealTrigger
        shiftKeepsDockHidden = bool(Key.shiftKeepsDockHidden, d.shiftKeepsDockHidden)
        hideDuringGameMode = bool(Key.hideDuringGameMode, d.hideDuringGameMode)
        revealDelayMs = Self.clamp(double(Key.revealDelayMs, d.revealDelayMs), 0, 1000)
        hideDelayMs = Self.clamp(double(Key.hideDelayMs, d.hideDelayMs), 0, 2000)
        hideDistance = Self.clamp(double(Key.hideDistance, d.hideDistance), 0, 200)
        showRunningApps = bool(Key.showRunningApps, d.showRunningApps)
        runningAppsOrder = RunningAppsOrder(rawValue: string(Key.runningAppsOrder, d.runningAppsOrder.rawValue)) ?? d.runningAppsOrder
        excludedRunningApps = defaults.stringArray(forKey: Key.excludedRunningApps) ?? d.excludedRunningApps
        manageSystemDock = bool(Key.manageSystemDock, d.manageSystemDock)
        reserveSpace = bool(Key.reserveSpace, d.reserveSpace)
        showDockIcon = bool(Key.showDockIcon, d.showDockIcon)
        animationMs = Self.clamp(double(Key.animationMs, d.animationMs), 0, 600)

        appClickAction = AppClickAction(rawValue: string(Key.appClickAction, d.appClickAction.rawValue)) ?? d.appClickAction
        appOptionClickAction = AppClickAction(rawValue: string(Key.appOptionClickAction, d.appOptionClickAction.rawValue)) ?? d.appOptionClickAction
        appShiftClickAction = AppClickAction(rawValue: string(Key.appShiftClickAction, d.appShiftClickAction.rawValue)) ?? d.appShiftClickAction
        appCommandClickAction = AppClickAction(rawValue: string(Key.appCommandClickAction, d.appCommandClickAction.rawValue)) ?? d.appCommandClickAction
        appOptionCommandClickAction = AppClickAction(rawValue: string(Key.appOptionCommandClickAction, d.appOptionCommandClickAction.rawValue)) ?? d.appOptionCommandClickAction
        folderClickAction = FolderClickAction(rawValue: string(Key.folderClickAction, d.folderClickAction.rawValue)) ?? d.folderClickAction
        folderShiftClickAction = FolderClickAction(rawValue: string(Key.folderShiftClickAction, d.folderShiftClickAction.rawValue)) ?? d.folderShiftClickAction
        folderCommandClickAction = FolderClickAction(rawValue: string(Key.folderCommandClickAction, d.folderCommandClickAction.rawValue)) ?? d.folderCommandClickAction

        decorationStyle = DecorationStyle(rawValue: string(Key.decorationStyle, d.decorationStyle.rawValue)) ?? d.decorationStyle
        decorationPosition = DecorationPosition(rawValue: string(Key.decorationPosition, d.decorationPosition.rawValue)) ?? d.decorationPosition
        decorationOpacity = Self.clamp(double(Key.decorationOpacity, d.decorationOpacity), 0, 1)
        decorationSize = Self.clamp(double(Key.decorationSize, d.decorationSize), 4, 80)
        crtEnabled = bool(Key.crtEnabled, d.crtEnabled)
        crtIntensity = Self.clamp(double(Key.crtIntensity, d.crtIntensity), 0, 1)
        clockShowDate = bool(Key.clockShowDate, d.clockShowDate)
        clockShowSeconds = bool(Key.clockShowSeconds, d.clockShowSeconds)
        clockUse24Hour = bool(Key.clockUse24Hour, d.clockUse24Hour)
        clockShowWeekday = bool(Key.clockShowWeekday, d.clockShowWeekday)
        // Migrate the legacy "Analog face" toggle: an old install with it on gets the
        // matching `.classic` dial; a stored face style always wins (`stored` also
        // maps the retired "swiss" raw value onto Clock Face 2000).
        if let face = defaults.string(forKey: Key.clockFace).flatMap(ClockFaceStyle.stored) {
            clockFace = face
        } else {
            clockFace = bool(Key.legacyClockAnalog, false) ? .classic : d.clockFace
        }
        clockFaceZoom = Self.clamp(double(Key.clockFaceZoom, d.clockFaceZoom), 1.0, 2.5)
        trashIconStyle = TrashIconStyle(rawValue: string(Key.trashIconStyle, d.trashIconStyle.rawValue)) ?? d.trashIconStyle
        trashNeverLooksFull = bool(Key.trashNeverLooksFull, d.trashNeverLooksFull)
        systemMonitorStyle = SystemMonitorStyle(rawValue: string(Key.systemMonitorStyle, d.systemMonitorStyle.rawValue)) ?? d.systemMonitorStyle
        systemMonitorShowNetwork = bool(Key.systemMonitorShowNetwork, d.systemMonitorShowNetwork)
        jettyMenuSymbol = string(Key.jettyMenuSymbol, d.jettyMenuSymbol)
        toggleHotkey = HotkeyBinding.decode(defaults.string(forKey: Key.toggleHotkey), fallback: d.toggleHotkey)
        menuHotkey = HotkeyBinding.decode(defaults.string(forKey: Key.menuHotkey), fallback: d.menuHotkey)
        // A stale/removed IANA identifier must not silently render local time
        // labeled with another city — fall back to the default at load.
        let persistedZone = string(Key.worldClockTimeZone, d.worldClockTimeZone)
        worldClockTimeZone = TimeZone(identifier: persistedZone) != nil ? persistedZone : d.worldClockTimeZone
        pomodoroMinutes = Self.clamp(double(Key.pomodoroMinutes, d.pomodoroMinutes), 1, 180)
        weatherLatitude = Self.clamp(double(Key.weatherLatitude, d.weatherLatitude), -90, 90)
        weatherLongitude = Self.clamp(double(Key.weatherLongitude, d.weatherLongitude), -180, 180)
        weatherUseCelsius = bool(Key.weatherUseCelsius, d.weatherUseCelsius)

        #if canImport(ServiceManagement)
        launchAtLogin = (SMAppService.mainApp.status == .enabled)
        #else
        launchAtLogin = false
        #endif
    }

    // MARK: Derived

    // The hex strings are the stored form and are portable; turning one into a live
    // `Color` is the part that needs SwiftUI. See `RGBA8` in LiveryCore (JP-04).
    #if canImport(SwiftUI)
    var tintColor: Color { Color(hexString: tintHex) }
    var gradientColor: Color { Color(hexString: gradientHex) }
    var indicatorColor: Color { Color(hexString: indicatorHex) }
    /// Foreground color for the Jetty-menu dock glyph (separate from the background tint).
    var glyphColor: Color { Color(hexString: glyphHex) }
    #endif

    /// The effective magnification factor (1.0 when disabled).
    var effectiveMagnification: CGFloat { magnificationEnabled ? CGFloat(magnification) : 1.0 }

    /// The clock's face zoom where it applies: watch faces only — the digital
    /// text never zooms. (Vertical docks additionally ignore the zoom at the
    /// call sites: the face would grow along the dock into its neighbors.)
    var effectiveClockZoom: Double { clockFace == .digital ? 1.0 : clockFaceZoom }

    /// The global default anchor for a display that has no stored override.
    func defaultAnchor(forDisplayUUID uuid: String) -> DockAnchor {
        DockAnchor(displayUUID: uuid, edge: edge, alignment: alignment, offset: offset, inset: inset)
    }

    // MARK: Presets

    /// Captures the current appearance into a named preset (for Export…).
    func currentAppearancePreset(name: String = "My Theme") -> AppearancePreset {
        AppearancePreset(name: name, material: material, tintHex: tintHex, gradientHex: gradientHex,
                         gradientAngle: gradientAngle, backgroundOpacity: backgroundOpacity, iconSize: iconSize,
                         tileSpacing: tileSpacing, cornerRadius: cornerRadius, magnificationEnabled: magnificationEnabled,
                          magnification: magnification, indicatorStyle: indicatorStyle, indicatorHex: indicatorHex,
                          showLabels: showLabels, accentGlow: accentGlow, glyphHex: glyphHex,
                         decorationStyle: decorationStyle.rawValue, decorationPosition: decorationPosition.rawValue,
                         decorationOpacity: decorationOpacity, decorationSize: decorationSize,
                         crtEnabled: crtEnabled, crtIntensity: crtIntensity,
                         clockFace: clockFace, clockFaceZoom: clockFaceZoom,
                         systemMonitorStyle: systemMonitorStyle,
                         systemMonitorShowNetwork: systemMonitorShowNetwork)
    }

    /// Applies a preset's appearance values (leaves position/behavior untouched).
    func apply(_ preset: AppearancePreset) {
        material = preset.material
        tintHex = Self.validHex(preset.tintHex, fallback: Default.tintHex)
        gradientHex = Self.validHex(preset.gradientHex, fallback: Default.gradientHex)
        gradientAngle = Self.normalizeAngle(preset.gradientAngle)
        backgroundOpacity = Self.clamp(preset.backgroundOpacity, 0, 1)
        iconSize = Self.clamp(preset.iconSize, 24, 128)
        tileSpacing = Self.clamp(preset.tileSpacing, 0, 32)
        cornerRadius = Self.clamp(preset.cornerRadius, 0, 40)
        magnificationEnabled = preset.magnificationEnabled
        magnification = Self.clamp(preset.magnification, 1, 2.5)
        indicatorStyle = preset.indicatorStyle
        indicatorHex = Self.validHex(preset.indicatorHex, fallback: Default.indicatorHex)
        glyphHex = Self.validHex(preset.glyphHex, fallback: Default.glyphHex)
        showLabels = preset.showLabels
        accentGlow = preset.accentGlow
        decorationStyle = DecorationStyle(rawValue: preset.decorationStyle) ?? .none
        decorationPosition = DecorationPosition(rawValue: preset.decorationPosition) ?? .topTrailing
        decorationOpacity = Self.clamp(preset.decorationOpacity, 0, 1)
        decorationSize = Self.clamp(preset.decorationSize, 4, 80)
        crtEnabled = preset.crtEnabled
        crtIntensity = Self.clamp(preset.crtIntensity, 0, 1)
        if let clockFace = preset.clockFace { self.clockFace = clockFace }
        if let clockFaceZoom = preset.clockFaceZoom {
            self.clockFaceZoom = Self.clamp(clockFaceZoom, 1, 2.5)
        }
        if let systemMonitorStyle = preset.systemMonitorStyle {
            self.systemMonitorStyle = systemMonitorStyle
        }
        if let systemMonitorShowNetwork = preset.systemMonitorShowNetwork {
            self.systemMonitorShowNetwork = systemMonitorShowNetwork
        }
    }

    // MARK: Launch at login

    /// Re-reads the live service status. A no-op off Darwin, where there is no service
    /// to read and `launchAtLogin` is always false — see `applyLaunchAtLogin`.
    func refreshLaunchAtLoginStatus() {
        #if canImport(ServiceManagement)
        let enabled = (SMAppService.mainApp.status == .enabled)
        if enabled != launchAtLogin {
            // Update the published value without re-triggering registration.
            launchAtLoginSilently(enabled)
        }
        #endif
    }

    private func applyLaunchAtLogin(_ enabled: Bool) {
        #if canImport(ServiceManagement)
        do {
            if enabled {
                if SMAppService.mainApp.status != .enabled { try SMAppService.mainApp.register() }
            } else {
                if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            }
        } catch {
            NSLog("Jetty: launch-at-login \(enabled ? "register" : "unregister") failed: \(error.localizedDescription)")
            launchAtLoginSilently(SMAppService.mainApp.status == .enabled)
        }
        #else
        // No login-item service here yet, so snap the flag back rather than leave the
        // UI claiming an autostart that nothing registered — an XDG `.desktop` backend
        // is a later step. Say so: the Darwin failure path logs, and a setting that
        // silently reverts is worse than one that reverts with a reason.
        // `launchAtLoginSilently` no-ops when the value already matches, so the `didSet`
        // this runs inside settles after one more pass.
        if enabled {
            NSLog("Jetty: launch at login is not implemented on this platform yet; leaving it off.")
        }
        launchAtLoginSilently(false)
        #endif
    }

    private func launchAtLoginSilently(_ value: Bool) {
        // Assigning to the @Published property re-runs didSet, so guard there on
        // oldValue == newValue (it no-ops). This keeps the UI in sync with reality.
        if launchAtLogin != value { launchAtLogin = value }
    }

    // MARK: Helpers

    static func clamp(_ value: Double, _ lower: Double, _ upper: Double) -> Double {
        guard value.isFinite else { return lower }
        return Swift.min(Swift.max(value, lower), upper)
    }

    /// Normalizes an angle into `[0, 360)`, preserving wrap semantics. Guards against a
    /// non-finite or wildly out-of-range value from an imported preset that would
    /// otherwise trap `Int(angle)` in `AngleDial` and brick the Appearance pane (F-H5).
    static func normalizeAngle(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        let mod = value.truncatingRemainder(dividingBy: 360)
        return mod < 0 ? mod + 360 : mod
    }

    /// Returns `hex` only if it parses as a color, else `fallback` — so an imported
    /// preset with a malformed hex can't silently paint the dock transparent (M28).
    static func validHex(_ hex: String, fallback: String) -> String {
        RGBA8(hex: hex) != nil ? hex : fallback
    }
}

// MARK: - Click slots

extension AppClickSlot {
    /// The preference that holds this slot's action.
    var preference: ReferenceWritableKeyPath<Preferences, AppClickAction> {
        switch self {
        case .click: return \Preferences.appClickAction
        case .optionClick: return \Preferences.appOptionClickAction
        case .shiftClick: return \Preferences.appShiftClickAction
        case .commandClick: return \Preferences.appCommandClickAction
        case .optionCommandClick: return \Preferences.appOptionCommandClickAction
        }
    }
}

extension FolderClickSlot {
    /// The preference that holds this slot's action.
    var preference: ReferenceWritableKeyPath<Preferences, FolderClickAction> {
        switch self {
        case .click: return \Preferences.folderClickAction
        case .shiftClick: return \Preferences.folderShiftClickAction
        case .commandClick: return \Preferences.folderCommandClickAction
        }
    }
}
