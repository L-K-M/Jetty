import Foundation
#if canImport(AppKit)
import AppKit
#endif

/// One pinned entry in the dock. Identity is a `UUID` so items survive rename and
/// reorder. File/folder/app targets are held as security-scoped-ready **bookmarks**
/// (with a plain `url` fallback) so they survive the target moving. See PLAN.md §6.
struct DockItem: Codable, Identifiable, Equatable {
    let id: UUID
    var kind: DockItemKind
    var displayName: String
    var bookmark: Data?
    var url: URL?
    var bundleIdentifier: String?
    var folderDisplay: FolderStackStyle?
    /// Path to a user-chosen image that overrides the default icon (MF-7).
    var customIconPath: String?
    /// For `.shortcut` items: the shortcut's name and, when known, its identifier.
    /// The identifier is what runs, so renaming the shortcut in the Shortcuts app
    /// doesn't break the tile. The name runs it when no identifier is known, opens it
    /// for editing, and is the tile's default label.
    var shortcutName: String?
    var shortcutIdentifier: String?

    init(id: UUID = UUID(),
         kind: DockItemKind,
         displayName: String = "",
         bookmark: Data? = nil,
         url: URL? = nil,
         bundleIdentifier: String? = nil,
         folderDisplay: FolderStackStyle? = nil,
         customIconPath: String? = nil,
         shortcutName: String? = nil,
         shortcutIdentifier: String? = nil) {
        self.id = id
        self.kind = kind
        self.displayName = displayName
        self.bookmark = bookmark
        self.url = url
        self.bundleIdentifier = bundleIdentifier
        self.folderDisplay = folderDisplay
        self.customIconPath = customIconPath
        self.shortcutName = shortcutName
        self.shortcutIdentifier = shortcutIdentifier
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        kind = try c.decode(DockItemKind.self, forKey: .kind)
        // Tiles Jetty Prime adds by itself stand for live state (a minimized window,
        // a Handoff offer) that a saved or imported item can't carry. Refuse one, so
        // the lossy decoders drop it like an unknown kind.
        if kind.isRuntimeOnly {
            throw DecodingError.dataCorruptedError(forKey: .kind, in: c,
                                                   debugDescription: "\(kind.rawValue) tiles are never stored")
        }
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? ""
        bookmark = try c.decodeIfPresent(Data.self, forKey: .bookmark)
        url = try c.decodeIfPresent(URL.self, forKey: .url)
        bundleIdentifier = try c.decodeIfPresent(String.self, forKey: .bundleIdentifier)
        // Tolerant: an unknown folder-display raw value keeps the item (just resets the
        // style) rather than dropping it (ISSUE-8).
        folderDisplay = (try? c.decodeIfPresent(FolderStackStyle.self, forKey: .folderDisplay)) ?? nil
        customIconPath = try c.decodeIfPresent(String.self, forKey: .customIconPath)
        shortcutName = try c.decodeIfPresent(String.self, forKey: .shortcutName)
        shortcutIdentifier = try c.decodeIfPresent(String.self, forKey: .shortcutIdentifier)
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, displayName, bookmark, url, bundleIdentifier, folderDisplay, customIconPath
        case shortcutName, shortcutIdentifier
    }

    /// A stable identity used to dedup a pinned app against the same app appearing
    /// in the running-apps list (match by bundle id when present).
    var dedupKey: String {
        if kind == .application, let bundleIdentifier { return "app:\(bundleIdentifier)" }
        return "item:\(id.uuidString)"
    }

    // MARK: Factories

#if canImport(AppKit)

    /// A pinned application from its on-disk URL (`/Applications/Safari.app`).
    static func application(at url: URL, name: String? = nil, bundleIdentifier: String? = nil) -> DockItem {
        DockItem(kind: .application,
                 displayName: name ?? url.deletingPathExtension().lastPathComponent,
                 url: url,
                 bundleIdentifier: bundleIdentifier ?? Bundle(url: url)?.bundleIdentifier)
    }

    /// A pinned file or folder from a URL.
    static func fromFileURL(_ url: URL) -> DockItem {
        if TrashLocations.isTrashURL(url) {
            return DockItem(kind: .trash, displayName: "Trash")
        }
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
        let kind: DockItemKind = url.pathExtension == "app" ? .application : (isDir.boolValue ? .folder : .file)
        return DockItem(kind: kind,
                        displayName: url.deletingPathExtension().lastPathComponent,
                        url: url,
                        bundleIdentifier: kind == .application ? Bundle(url: url)?.bundleIdentifier : nil,
                        folderDisplay: kind == .folder ? .grid : nil)
    }

#endif

    /// A pinned web/deeplink tile. Portable: `URL` and `String` only, no AppKit —
    /// so it stays available to the Linux build and its tests.
    static func fromLink(_ url: URL, name: String? = nil) -> DockItem {
        DockItem(kind: .url, displayName: name ?? url.host ?? url.absoluteString, url: url)
    }

    /// A pinned shortcut from the Shortcuts app, labelled with its name.
    static func shortcut(_ shortcut: ShortcutsCLI.Shortcut) -> DockItem {
        DockItem(kind: .shortcut, displayName: shortcut.name,
                 shortcutName: shortcut.name, shortcutIdentifier: shortcut.identifier)
    }
}
