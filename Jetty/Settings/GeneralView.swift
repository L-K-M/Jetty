import SwiftUI
import AppKit
import UniformTypeIdentifiers
import KeycapKit

/// General settings: launch at login, system-Dock management, positioning, and the
/// auto-hide / reveal behavior. Positioning (edge × alignment × offset × inset) is
/// Jetty's headline win over the real Dock. See PLAN.md §5, §10.
struct GeneralView: View {
    @ObservedObject var preferences: Preferences
    let systemDock: SystemDockController

    var body: some View {
        Form {
            Section("App") {
                Toggle("Launch Jetty Prime at login", isOn: $preferences.launchAtLogin)
                Toggle("Show Jetty Prime's icon in the Dock", isOn: $preferences.showDockIcon)
                Text("Jetty Prime then also shows in the app switcher (⌘-Tab) and among your dock's running apps, and has a menu bar while it's active. Click its icon to open Settings. Off, it stays a menu bar app.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("System Dock") {
                Toggle("Hide the macOS Dock while Jetty Prime runs", isOn: $preferences.manageSystemDock)
                Text("Jetty Prime can't remove Apple's Dock (no app can), so it hides it with auto-hide and a long reveal delay. Mission Control and minimize keep working. Use Restore if anything looks off.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Reserve space for the dock", isOn: $preferences.reserveSpace)
                    .disabled(!preferences.manageSystemDock)
                Text("Windows then stay clear of the dock on your main display, as they do of the macOS Dock, and the dock stays shown. macOS doesn't let apps reserve space, so Jetty Prime shows the macOS Dock on the same edge, sized like your icons, and covers it. This works with the dock at the bottom, left or right, not at the top. Restore puts back your Dock's own position and size.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Restore System Dock") {
                    // Clear the management preference *first* (matching the menu-bar item) —
                    // restoring while `manageSystemDock` stays true left `isManaging == false`,
                    // so the very next preference change re-hid the Dock the user just restored.
                    preferences.manageSystemDock = false
                    systemDock.restoreSystemDock()
                }
                // Dead click otherwise: restore only does something while Jetty is
                // actually managing (hiding) the system Dock.
                .disabled(!systemDock.isManaging)
            }

            Section("Position") {
                Picker("Edge", selection: $preferences.edge) {
                    ForEach(DockEdge.allCases) { Text($0.label).tag($0) }
                }
                Picker("Alignment", selection: $preferences.alignment) {
                    ForEach(DockAlignment.allCases) { Text($0.label).tag($0) }
                }
                HStack {
                    Text("Offset")
                    Slider(value: $preferences.offset, in: -600...600)
                    Text("\(Int(preferences.offset))").monospacedDigit().frame(width: 44, alignment: .trailing)
                }
                HStack {
                    Text("Edge inset")
                    Slider(value: $preferences.inset, in: 0...80)
                    Text("\(Int(preferences.inset))").monospacedDigit().frame(width: 44, alignment: .trailing)
                }
            }

            Section("Behavior") {
                Toggle("Auto-hide the dock", isOn: $preferences.autoHide)
                Picker("Reveal with", selection: $preferences.revealTrigger) {
                    ForEach(RevealTrigger.allCases) { Text($0.label).tag($0) }
                }
                .disabled(!preferences.autoHide)
                Toggle("Hold Shift to keep the dock hidden at the edge", isOn: $preferences.shiftKeepsDockHidden)
                    .disabled(!preferences.autoHide || !preferences.revealTrigger.allowsEdgeHover)
                Toggle("Hide the dock during Game Mode", isOn: $preferences.hideDuringGameMode)
                Text("macOS doesn't tell apps when Game Mode is on, so Jetty Prime hides the dock while a game fills a display, which is when macOS turns Game Mode on. The toggle shortcut still shows it.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Text("Reveal delay")
                    Slider(value: $preferences.revealDelayMs, in: 0...600)
                    Text("\(Int(preferences.revealDelayMs)) ms").monospacedDigit().frame(width: 64, alignment: .trailing)
                }
                .disabled(!preferences.autoHide)
                HStack {
                    Text("Hide delay")
                    Slider(value: $preferences.hideDelayMs, in: 0...1500)
                    Text("\(Int(preferences.hideDelayMs)) ms").monospacedDigit().frame(width: 64, alignment: .trailing)
                }
                .disabled(!preferences.autoHide)
                HStack {
                    Text("Hide distance")
                    Slider(value: $preferences.hideDistance, in: 0...100)
                    Text("\(Int(preferences.hideDistance)) pt").monospacedDigit().frame(width: 64, alignment: .trailing)
                }
                .disabled(!preferences.autoHide)
                HStack {
                    Text("Animation")
                    Slider(value: $preferences.animationMs, in: 0...600)
                    Text("\(Int(preferences.animationMs)) ms").monospacedDigit().frame(width: 64, alignment: .trailing)
                }
                // Not gated on autoHide: the animation also drives the hotkey dock
                // toggle, which works with auto-hide off (FAB-U4).
                Toggle("Show running apps that aren't pinned", isOn: $preferences.showRunningApps)
                Picker("Order of running apps", selection: $preferences.runningAppsOrder) {
                    ForEach(RunningAppsOrder.allCases) { Text($0.label).tag($0) }
                }
                .disabled(!preferences.showRunningApps)
                ForEach(preferences.excludedRunningApps, id: \.self) { bundleID in
                    HStack {
                        Text("Never shown: \(Self.appName(forBundleID: bundleID))")
                        Spacer()
                        Button("Show Again") { preferences.excludedRunningApps.removeAll { $0 == bundleID } }
                    }
                }
                Button("Never Show an App While It Runs…") { excludeApps() }
                    .disabled(!preferences.showRunningApps)
                Text("You can also right-click a running app's tile and choose Don’t Show When Running. Apps you pin always show.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("App Clicks") {
                ForEach(AppClickSlot.allCases) { slot in
                    Picker(slot.label, selection: $preferences[dynamicMember: slot.preference]) {
                        ForEach(AppClickAction.allCases) { Text($0.label).tag($0) }
                    }
                }
                Text("Reopen works like a click in the macOS Dock: an app with no open windows opens one. If an app isn't running, every action except Show in Finder and Quit opens it.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Folder Clicks") {
                ForEach(FolderClickSlot.allCases) { slot in
                    Picker(slot.label, selection: $preferences[dynamicMember: slot.preference]) {
                        ForEach(FolderClickAction.allCases) { Text($0.label).tag($0) }
                    }
                }
                Text("Pointing at a folder shows its contents, whatever a click does.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Shortcuts") {
                hotkeyRow("Toggle the dock", binding: $preferences.toggleHotkey)
                hotkeyRow("Open the Jetty Menu", binding: $preferences.menuHotkey)
                Text("Global shortcuts work anywhere and need no permission. Turn one off with its switch, or click its button and press a new combination: it needs ⌘, ⌥ or ⌃ (a function key works alone), and shortcuts macOS reserves, such as ⌘Q or ⇧⌘4, are refused.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    /// Picks apps that never get a tile just for running.
    private func excludeApps() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = true
        panel.prompt = "Never Show"
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            guard let bundleID = Bundle(url: url)?.bundleIdentifier,
                  !preferences.excludedRunningApps.contains(bundleID) else { continue }
            preferences.excludedRunningApps.append(bundleID)
        }
    }

    /// The app's name as Finder shows it, or its bundle id when it isn't installed.
    private static func appName(forBundleID bundleID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return bundleID }
        let name = FileManager.default.displayName(atPath: url.path)
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }

    @ViewBuilder
    private func hotkeyRow(_ title: String, binding: Binding<HotkeyBinding>) -> some View {
        hotkeyControls(title, binding: binding)
        // A shortcut saved by an older Jetty may be one the current rule refuses
        // (Shift-only, or reserved by macOS). It is not registered, so say so
        // rather than leave a switch that looks on but does nothing.
        if binding.wrappedValue.enabled && !binding.wrappedValue.combo.isUsableGlobalHotkey {
            Text("\(binding.wrappedValue.displayString) can't be used as a global shortcut, so Jetty Prime doesn't register it. Record a new one.")
                .font(.caption).foregroundStyle(.orange)
        }
    }

    @ViewBuilder
    private func hotkeyControls(_ title: String, binding: Binding<HotkeyBinding>) -> some View {
        HStack {
            Toggle(title, isOn: Binding(get: { binding.wrappedValue.enabled },
                                        set: { binding.wrappedValue.enabled = $0 }))
            Spacer(minLength: 12)
            // Keycap's recorder works in `KeyCombo`; adapt it to the persisted
            // `HotkeyBinding`, capturing the layout-aware label at record time and
            // keeping the switch's enabled flag. A bare ⌫/⌦ does nothing while
            // recording (`deleteAction: .ignore`) — the switch is how a shortcut
            // is turned off.
            ShortcutRecorder(
                combo: Binding(
                    get: { binding.wrappedValue.combo },
                    set: { newCombo in
                        // `.ignore` means a bare ⌫/⌦ never writes nil, so a nil
                        // here is unexpected; keep the persisted combo rather
                        // than clearing it. The toggle is the only way to turn a
                        // shortcut off.
                        guard let newCombo else { return }
                        binding.wrappedValue = HotkeyBinding(
                            keyCode: newCombo.keyCode,
                            modifiers: newCombo.carbonModifiers,
                            keyLabel: KeyNames.displayName(for: newCombo.keyCode),
                            enabled: binding.wrappedValue.enabled)
                    }),
                deleteAction: .ignore)
                .frame(width: 150, height: 24)
                .disabled(!binding.wrappedValue.enabled)
                .opacity(binding.wrappedValue.enabled ? 1 : 0.4)
        }
    }
}
