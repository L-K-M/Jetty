import SwiftUI
import AppKit
import CoreGraphics
import Combine
import KeycapKit

/// Reports the optional permissions used by Jetty's *later* power features. The core
/// dock needs none of these — this pane exists so the window-peeking / live-preview
/// milestones have a home and users understand the trade-offs. See PLAN.md §12.
struct PermissionsView: View {
    @ObservedObject var preferences: Preferences
    @State private var accessibilityTrusted = AccessibilityAuthorizer.isTrusted
    @State private var screenRecordingGranted = CGPreflightScreenCaptureAccess()
    @State private var finderAutomationGranted = FinderAutomation.permissionStatus() == .granted

    var body: some View {
        Form {
            Section("Core dock") {
                Label("The dock, launching, indicators, positioning, the clock, and the Jetty Menu need no permissions.",
                      systemImage: "checkmark.seal")
                    .foregroundStyle(.green)
            }

            Section("Finder Automation — for the live Trash can") {
                statusRow(granted: finderAutomationGranted)
                Text("Finder owns the Trash's contents, and macOS doesn't let apps enumerate it without Full Disk Access. With this consent Jetty Prime can ask Finder how many items are in the Trash and keep the dock's can truthful. Without it, the can always shows empty.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button("Request…") {
                        FinderAutomation.requestAccess { _ in refresh() }
                    }
                    Button("Open Settings") { FinderAutomation.openAutomationSettings() }
                }
            }

            Section("Window previews") {
                Picker("Hovering an app's tile shows", selection: $preferences.windowPreviewMode) {
                    ForEach(WindowPreviewMode.allCases) { Text($0.label).tag($0) }
                }
                Text(modeExplanation)
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Minimized windows") {
                Toggle("Show minimized windows in the dock", isOn: $preferences.showMinimizedWindows)
                Text("Each minimized window gets a tile at the end of the dock, before the Trash. Click it to restore the window, ⌥-click to restore all of that app's windows, ⌥⌘-click to restore every one. Needs Accessibility to find the windows; with Screen Recording too, the tile shows a picture of the window instead of its app's icon. macOS still animates minimizing toward its hidden Dock.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("From the macOS Dock") {
                Toggle("Show Handoff items in the dock", isOn: $preferences.showHandoffItems)
                Toggle("Add apps’ own Dock menu items to their menus", isOn: $preferences.showDockMenuItems)
                Text("Handoff and an app’s own Dock menu items are only available from the macOS Dock, so Jetty Prime reads them from it, even while it’s hidden. Both need Accessibility. A Handoff item, an app you’re using on your iPhone, iPad or another Mac, gets a tile near the end of the dock: click it to pick up where you left off. An app’s own Dock menu items, such as Safari’s New Window, appear at the top of its tile’s menu. To read them, Jetty Prime opens the macOS Dock’s menu for a moment, so you may see it flash.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Accessibility — for window controls & app health") {
                statusRow(granted: accessibilityTrusted)
                Text("Lets Jetty Prime read window titles, raise/minimize a specific window, list and restore minimized windows, read Handoff and Dock menu items from the macOS Dock, and show a best-effort Not Responding badge after repeated bounded checks. Jetty Prime never requests this permission solely for app-health checks. Without it, Force Quit remains available from an app's context menu.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button("Request…") { AccessibilityAuthorizer.prompt(); refresh() }
                    Button("Open Settings") { AccessibilityAuthorizer.openSystemSettings() }
                }
            }

            Section("Screen Recording — only for window pictures") {
                statusRow(granted: screenRecordingGranted)
                Text("Required only by the “Live thumbnails” preview mode and for pictures of minimized windows. The default “Window names” mode never uses it.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button("Request…") { CGRequestScreenCaptureAccess(); refresh() }
                    Button("Open Settings") { openScreenRecordingSettings() }
                }
            }

            Section {
                Button("Refresh") { refresh() }
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: refresh)
        // Poll so granting a permission in System Settings reflects here without a
        // manual refresh — at a gentler 5 s cadence than the old 2 s (M25).
        .onReceive(Timer.publish(every: 5, on: .main, in: .common).autoconnect()) { _ in refresh() }
    }

    private var modeExplanation: String {
        switch preferences.windowPreviewMode {
        case .off: return "No preview appears when you hover an app."
        case .names: return "Shows a list of the app's window names — needs no Screen Recording. Click a name to raise that window (with Accessibility) or to bring the app forward."
        case .thumbnails: return "Shows live thumbnails of the app's windows — needs Screen Recording. Click a thumbnail to raise it, or the corner button to minimize."
        }
    }

    private func statusRow(granted: Bool) -> some View {
        Label(granted ? "Granted" : "Not granted",
              systemImage: granted ? "checkmark.circle.fill" : "xmark.circle")
            .foregroundStyle(granted ? .green : .secondary)
    }

    private func refresh() {
        accessibilityTrusted = AccessibilityAuthorizer.isTrusted
        screenRecordingGranted = CGPreflightScreenCaptureAccess()
        finderAutomationGranted = FinderAutomation.permissionStatus() == .granted
    }

    private func openScreenRecordingSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }
}
