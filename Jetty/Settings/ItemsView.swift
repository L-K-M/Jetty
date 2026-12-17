import SwiftUI
import AppKit
import UniformTypeIdentifiers
import PictKit

/// Manage the dock's pinned items: reorder, remove, and add apps / files / folders /
/// links / shortcuts and the built-in tiles (separator, spacers, clock, Trash, Jetty
/// Menu), and save or load them as a layout file. Running apps that aren't pinned
/// appear automatically and aren't listed here. See PLAN.md §7.
struct ItemsView: View {
    @ObservedObject var store: DockStore
    @State private var selection: Set<UUID> = []

    var body: some View {
        VStack(spacing: 0) {
            List(selection: $selection) {
                ForEach(store.items) { item in
                    row(item).tag(item.id)
                }
                .onMove { store.moveItem(fromOffsets: $0, toOffset: $1) }
                .onDelete { offsets in
                    // Resolve ids *before* mutating — deleting by index while the array
                    // shifts under us would remove the wrong rows on a multi-row delete.
                    let ids = offsets.compactMap { store.items.indices.contains($0) ? store.items[$0].id : nil }
                    ids.forEach { store.removeItem(id: $0) }
                }
            }
            // Make the ⌫ shortcut the footer promises actually work: with no List
            // selection there was nothing for the delete key to act on (F-L8).
            .onDeleteCommand {
                selection.forEach { store.removeItem(id: $0) }
                selection.removeAll()
            }

            Divider()

            HStack {
                Menu("Add") {
                    Button("Application…") { addApplication() }
                    Button("File or Folder…") { addFileOrFolder() }
                    Button("Link…") { addLink() }
                    Button("Shortcut…") { addShortcut() }
                    Divider()
                    Button("Separator") { store.addItem(DockItem(kind: .separator)) }
                    Button("Spacer") { store.addItem(DockItem(kind: .spacer)) }
                    Button("Small Spacer") { store.addItem(DockItem(kind: .smallSpacer)) }
                    Button("Clock") { store.addItem(DockItem(kind: .clock, displayName: "Clock")) }
                    Button("Jetty Menu") { store.addItem(DockItem(kind: .jettyMenu, displayName: "Jetty Menu")) }
                    Button("Running Apps") {
                        // Only one running-apps sentinel — a second would re-emit the whole
                        // running group with duplicate tile ids (F-M1).
                        guard !store.items.contains(where: { $0.kind == .runningApps }) else { return }
                        store.addItem(DockItem(kind: .runningApps, displayName: "Running Apps"))
                    }
                    Button("Trash") { store.addItem(DockItem(kind: .trash, displayName: "Trash")) }
                    Divider()
                    Menu("Info Widget") {
                        Button("Battery") { store.addItem(DockItem(kind: .battery, displayName: "Battery")) }
                        Button("System Monitor") { store.addItem(DockItem(kind: .systemMonitor, displayName: "System Monitor")) }
                        Button("World Clock") { store.addItem(DockItem(kind: .worldClock, displayName: "World Clock")) }
                        Button("Pomodoro") { store.addItem(DockItem(kind: .pomodoro, displayName: "Pomodoro")) }
                        Button("Weather") { store.addItem(DockItem(kind: .weather, displayName: "Weather")) }
                        Button("Now Playing") { store.addItem(DockItem(kind: .nowPlaying, displayName: "Now Playing")) }
                    }
                }
                .frame(width: 100)
                Menu("Layout") {
                    Button("Export…") { exportLayout() }
                    Button("Import…") { importLayout() }
                }
                .frame(width: 100)
                Spacer()
                Text("Drag to reorder · swipe or ⌫ to remove").font(.caption).foregroundStyle(.secondary)
            }
            .padding(10)
        }
    }

    private func row(_ item: DockItem) -> some View {
        HStack(spacing: 10) {
            icon(for: item).frame(width: 22, height: 22)
            Text(displayName(item))
            Spacer()
            Text(item.kind.rawValue).font(.caption).foregroundStyle(.secondary)
        }
        .contextMenu {
            if !item.kind.isLayoutOnly && item.kind != .runningApps {
                Button("Rename…") { renameItem(item) }
                if supportsCustomIcon(item) {
                    Button("Set Custom Icon…") { setCustomIcon(item) }
                }
                if supportsCustomIcon(item) && item.customIconPath != nil {
                    Button("Clear Custom Icon") { store.setCustomIconPath(nil, id: item.id) }
                }
                // Two verbs, named for their scope. "Set Custom Icon…" above changes
                // *this tile*; this changes *the app*, everywhere — Zap's switcher
                // and Top Drawer's drawers included. A change with reach the user
                // didn't ask for is the failure mode worth designing against, and
                // the fix is that the reach is written on the button.
                if let target = sharedIconTarget(item) {
                    Divider()
                    if PictURL.installedAppURL() != nil {
                        Button("Change \(item.displayName)'s Icon Everywhere…") {
                            PictURL.open(selecting: target)
                        }
                    } else {
                        Button("Get Pict to Change Icons Everywhere…") {
                            if let url = PictURL.homepage { NSWorkspace.shared.open(url) }
                        }
                    }
                }
            }
            if item.kind == .folder {
                Menu("Stack Style") {
                    ForEach(FolderStackStyle.allCases) { style in
                        Button {
                            store.setFolderDisplay(style, id: item.id)
                        } label: {
                            Label(style.rawValue.capitalized,
                                  systemImage: (item.folderDisplay ?? .grid) == style ? "checkmark" : "")
                        }
                    }
                }
            }
            Button("Remove", role: .destructive) { store.removeItem(id: item.id) }
        }
    }

    /// Picks an image file to use as a pinned item's icon (MF-7).
    private func setCustomIcon(_ item: DockItem) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        store.setCustomIconPath(url.path, id: item.id)
    }

    /// Prompts for a new display name for a pinned item (MF-7).
    private func renameItem(_ item: DockItem) {
        let alert = NSAlert()
        alert.messageText = "Rename"
        alert.informativeText = "Enter a new name for this dock item."
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")

        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = displayName(item)
        alert.accessoryView = field
        alert.window.initialFirstResponder = field

        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        store.rename(id: item.id, to: name)
    }

    @ViewBuilder
    private func icon(for item: DockItem) -> some View {
        if supportsCustomIcon(item),
           let path = item.customIconPath,
           let image = NSImage(contentsOfFile: path) {
            Image(nsImage: image).resizable().scaledToFit()
        } else {
            defaultIcon(for: item)
        }
    }

    @ViewBuilder
    private func defaultIcon(for item: DockItem) -> some View {
        switch effectiveKind(item) {
        case .separator: Image(systemName: "minus")
        case .spacer, .smallSpacer: Image(systemName: "rectangle.dashed")
        case .shortcut:
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: DockModel.shortcutsBundleID) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().scaledToFit()
            } else {
                Image(systemName: "bolt.fill")
            }
        case .clock: Image(systemName: "clock")
        case .jettyMenu: Image(systemName: "square.grid.2x2.fill")
        case .trash: Image(systemName: "trash")
        case .url: Image(systemName: "globe")
        case .runningApps: Image(systemName: "circle.grid.2x2")
        case .battery: Image(systemName: "battery.100")
        case .systemMonitor: Image(systemName: "gauge.with.dots.needle.50percent")
        case .worldClock: Image(systemName: "globe.americas")
        case .pomodoro: Image(systemName: "timer")
        case .weather: Image(systemName: "cloud.sun")
        case .nowPlaying: Image(systemName: "music.note")
        default:
            if let url = item.url ?? item.bundleIdentifier.flatMap({ NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().scaledToFit()
            } else {
                Image(systemName: "questionmark.app.dashed")
            }
        }
    }

    private func supportsCustomIcon(_ item: DockItem) -> Bool {
        effectiveKind(item).supportsCustomIcon
    }

    /// How the shared store would know this item, or `nil` for the tiles that are
    /// not a thing on disk — separators, the clock, the running-apps strip, the
    /// Trash. Those have nothing for another app to agree with.
    ///
    /// An application becomes an `.application` target so it gets the two-rung
    /// lookup, bundle path before identifier, which is what keeps
    /// site-specific-browser wrappers apart. Must agree with `DockModel.target(for:url:)`
    /// or Settings would offer to change an icon the dock then wouldn't read.
    private func sharedIconTarget(_ item: DockItem) -> IconTarget? {
        // `item.url ?? …forApplication(withBundleIdentifier:)`, matching
        // `DockModel.icon(for:)`. A pinned app is identified by its bundle
        // identifier — `DockItem.identity` is `"app:\(bundleIdentifier)"` — so its
        // persisted URL is genuinely optional, and bailing on nil here left the dock
        // drawing a Pict-sourced icon that Settings offered no way to change.
        guard let url = item.url ?? item.bundleIdentifier.flatMap({
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)
        }) else { return nil }
        switch effectiveKind(item) {
        case .application:
            return .application(bundleURL: url, bundleIdentifier: item.bundleIdentifier)
        case .url:
            return .link(url)
        case .file, .folder:
            return .file(url)
        default:
            return nil
        }
    }

    /// Older documents may persist the user's Trash as an ordinary folder URL. Match
    /// `DockModel`'s normalization so Settings never advertises an ignored custom icon.
    private func effectiveKind(_ item: DockItem) -> DockItemKind {
        if item.kind == .folder, item.url.map(TrashLocations.isTrashURL) == true {
            return .trash
        }
        return item.kind
    }

    private func displayName(_ item: DockItem) -> String {
        if !item.displayName.isEmpty { return item.displayName }
        switch item.kind {
        case .separator: return "Separator"
        case .spacer: return "Spacer"
        case .smallSpacer: return "Small Spacer"
        case .shortcut: return item.shortcutName ?? "Shortcut"
        default: return item.url?.deletingPathExtension().lastPathComponent ?? item.kind.rawValue
        }
    }

    private func addApplication() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        var duplicateIDs: [UUID] = []
        var addedAny = false
        for url in panel.urls {
            var item = DockItem.application(at: url)
            // Skip an app already pinned (by bundle id) so we don't mint a duplicate
            // tile id for the same app (F-M1).
            if let bid = item.bundleIdentifier,
               let existing = store.items.first(where: { $0.kind == .application && $0.bundleIdentifier == bid }) {
                duplicateIDs.append(existing.id)
                continue
            }
            item.bookmark = BookmarkResolver.bookmark(for: url)
            store.addItem(item)
            addedAny = true
        }
        // A silently skipped duplicate made Add look broken (FAB-U5). When *everything*
        // picked was already pinned, highlight the existing rows as the feedback.
        if !addedAny && !duplicateIDs.isEmpty {
            selection = Set(duplicateIDs)
        }
    }

    private func addFileOrFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            var item = DockItem.fromFileURL(url)
            item.bookmark = BookmarkResolver.bookmark(for: url)
            store.addItem(item)
        }
    }

    /// Prompts for a web address and pins it as a `.url` tile (clicking it opens the
    /// link in the default browser). A missing scheme defaults to `https://`.
    private func addLink() {
        let alert = NSAlert()
        alert.messageText = "Add a Link"
        alert.informativeText = "Enter a web address to pin as a dock tile."
        alert.addButton(withTitle: "Add")
        alert.addButton(withTitle: "Cancel")

        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.placeholderString = "https://example.com"
        alert.accessoryView = field
        alert.window.initialFirstResponder = field

        guard alert.runModal() == .alertFirstButtonReturn else { return }

        guard let url = ItemsView.normalizedLinkURL(from: field.stringValue) else { return }
        store.addItem(DockItem.fromLink(url))
    }

    /// Lists the user's shortcuts (off the main thread: the tool takes a moment),
    /// then asks which one to pin. Clicking the tile runs it.
    private func addShortcut() {
        DispatchQueue.global(qos: .userInitiated).async {
            let result = ShortcutsCLI.list()
            DispatchQueue.main.async { chooseShortcut(from: result) }
        }
    }

    private func chooseShortcut(from result: Result<[ShortcutsCLI.Shortcut], ShortcutsCLI.Failure>) {
        let alert = NSAlert()
        let shortcuts: [ShortcutsCLI.Shortcut]
        switch result {
        case .failure(let failure):
            alert.messageText = "Couldn't list your shortcuts"
            alert.informativeText = failure.message
            alert.runModal()
            return
        case .success(let list) where list.isEmpty:
            alert.messageText = "You have no shortcuts yet"
            alert.informativeText = "Make one in the Shortcuts app, then add it here."
            alert.runModal()
            return
        case .success(let list):
            shortcuts = list
        }

        alert.messageText = "Add a Shortcut"
        alert.informativeText = "Clicking the tile runs the shortcut. ⌘-click opens it in Shortcuts."
        alert.addButton(withTitle: "Add")
        alert.addButton(withTitle: "Cancel")
        let popUp = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 280, height: 26), pullsDown: false)
        // One menu item per shortcut, even when two share a name: `addItems(withTitles:)`
        // would merge them and shift every index after the repeat.
        for shortcut in shortcuts {
            popUp.menu?.addItem(withTitle: shortcut.name, action: nil, keyEquivalent: "")
        }
        popUp.selectItem(at: 0)
        alert.accessoryView = popUp

        guard alert.runModal() == .alertFirstButtonReturn,
              shortcuts.indices.contains(popUp.indexOfSelectedItem) else { return }
        store.addItem(DockItem.shortcut(shortcuts[popUp.indexOfSelectedItem]))
    }

    // MARK: Layout files

    /// Saves the dock's items to a file to keep or take to another Mac.
    private func exportLayout() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Jetty Prime Layout.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        // Write where each item is now: its bookmark follows a moved file, but the
        // stored path only catches up when the tile is next used.
        let file = LayoutFile(items: store.items,
                              homeDirectory: FileManager.default.homeDirectoryForCurrentUser.path,
                              currentURL: { BookmarkResolver.resolve($0)?.url })
        do {
            try file.encoded().write(to: url, options: .atomic)
        } catch {
            showAlert("Couldn't export the layout", details: error.localizedDescription)
        }
    }

    /// Replaces the dock's items with a file's, after asking. Paths in the exporter's
    /// home folder move to this user's, and items on disk get fresh bookmarks, as
    /// items added with Add do.
    private func importLayout() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let name = url.lastPathComponent

        let file: LayoutFile
        do {
            file = try LayoutFile.read(Data(contentsOf: url))
        } catch LayoutFile.ReadError.notALayout {
            showAlert("“\(name)” isn't a Jetty Prime layout",
                      details: "Choose a file saved with Layout ▸ Export…")
            return
        } catch {
            showAlert("Couldn't read “\(name)”", details: error.localizedDescription)
            return
        }

        // Emptying the dock is never what an import is for.
        guard !file.items.isEmpty else {
            showAlert("“\(name)” has no items Jetty Prime can use",
                      details: file.skippedItemCount > 0
                          ? "Its items need a newer version of Jetty Prime."
                          : "The layout in the file is empty.")
            return
        }

        let confirm = NSAlert()
        confirm.messageText = "Replace your dock's items?"
        var details = "Your current items will be replaced by the \(Self.itemCount(file.items.count)) "
            + "in “\(name)”. To keep them, export them first."
        switch file.skippedItemCount {
        case 0: break
        case 1: details += " 1 item in the file needs a newer version of Jetty Prime and will be left out."
        case let skipped: details += " \(skipped) items in the file need a newer version of Jetty Prime and will be left out."
        }
        confirm.informativeText = details
        confirm.addButton(withTitle: "Replace")
        confirm.addButton(withTitle: "Cancel")
        guard confirm.runModal() == .alertFirstButtonReturn else { return }

        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let items = file.items(forHomeDirectory: home).map { item -> DockItem in
            guard let url = item.url, url.isFileURL else { return item }
            var copy = item
            copy.bookmark = BookmarkResolver.bookmark(for: url)
            return copy
        }
        selection.removeAll()
        store.setItems(items)
    }

    private static func itemCount(_ count: Int) -> String {
        count == 1 ? "1 item" : "\(count) items"
    }

    private func showAlert(_ message: String, details: String) {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = details
        alert.runModal()
    }

    /// Normalizes user-typed link text into a URL, prepending `https://` when the text
    /// has no real scheme. Detecting the scheme (not just "://") keeps non-hierarchical
    /// links like mailto:/tel: intact instead of mangling them to "https://mailto:…"
    /// (H18) — but `host:port` shapes like `localhost:3000` also match the scheme
    /// grammar, so a scheme only counts when it's followed by `//` or is a known
    /// non-hierarchical scheme (FAB-B14). Pure and static so it's unit-testable.
    static func normalizedLinkURL(from raw: String) -> URL? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        // Non-hierarchical schemes carry no "//" after the colon. Keep this list small:
        // anything else typed with a bare colon is far more likely host:port than an
        // exotic scheme, and https:// is the safer default for a dock tile.
        let nonHierarchicalSchemes: Set<String> = [
            "mailto", "tel", "sms", "facetime", "x-apple.systempreferences",
        ]

        var hasScheme = false
        if let match = text.range(of: #"^[a-zA-Z][a-zA-Z0-9+.\-]*:"#, options: .regularExpression) {
            let scheme = String(text[text.startIndex..<text.index(before: match.upperBound)]).lowercased()
            let rest = text[match.upperBound...]
            // `localhost:3000` / `example.com:8080` reach here with all-digit `rest`
            // (a port, not a scheme body) and fall through to the https:// prepend.
            hasScheme = rest.hasPrefix("//") || nonHierarchicalSchemes.contains(scheme)
        }

        let normalized = hasScheme ? text : "https://\(text)"
        guard let url = URL(string: normalized), url.scheme != nil else { return nil }
        return url
    }
}
