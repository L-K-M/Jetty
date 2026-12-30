import Foundation

/// A dock's items as a JSON file to keep or take to another Mac (Settings ▸ Items ▸
/// Layout ▸ Export… / Import…). Items are stored by path. A path inside the
/// exporter's home folder moves to the importer's on import, so `~/Documents` stays
/// `~/Documents` for another user. Bookmarks are left out: they only resolve on the
/// Mac that made them. Placement and appearance aren't included. Pure, unit-tested.
struct LayoutFile: Codable, Equatable {
    /// Marks the file as a Jetty Prime layout, so other JSON is refused clearly.
    static let formatName = "jetty-prime-layout"

    var format: String
    /// The `DockDocument` version the items need (`DockDocument.versionNeeded`).
    var version: Int
    /// The exporter's home folder, e.g. "/Users/alice". Empty when unknown.
    var homeDirectory: String
    var items: [DockItem]
    /// Items in the file this build couldn't read (a kind from a newer version). Not
    /// saved; set when reading.
    private(set) var skippedItemCount = 0

    enum ReadError: Error, Equatable {
        case notALayout
    }

    /// `currentURL` says where an item is now. A stored path goes stale when a
    /// pinned file moves (the bookmark follows it), and the bookmark isn't exported,
    /// so the caller resolves it; nil keeps the stored path.
    init(items: [DockItem], homeDirectory: String, currentURL: (DockItem) -> URL? = { $0.url }) {
        format = Self.formatName
        self.items = items.map { item in
            var copy = item
            if let url = currentURL(item) { copy.url = url }
            copy.bookmark = nil
            return copy
        }
        version = DockDocument(items: self.items).versionNeeded
        self.homeDirectory = homeDirectory
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        format = try c.decode(String.self, forKey: .format)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        homeDirectory = try c.decodeIfPresent(String.self, forKey: .homeDirectory) ?? ""
        // Like `DockDocument`: an item this build can't read is skipped, not fatal,
        // and counted so the import can say so.
        let raw = try c.decodeIfPresent([Failable<DockItem>].self, forKey: .items) ?? []
        items = raw.compactMap(\.value)
        skippedItemCount = raw.count - items.count
    }

    private enum CodingKeys: String, CodingKey {
        case format, version, homeDirectory, items
    }

    /// The file's contents, indented with sorted keys so it reads and diffs well.
    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    /// Reads a layout file. Anything that isn't one, including other JSON, throws
    /// `ReadError.notALayout`.
    static func read(_ data: Data) throws -> LayoutFile {
        guard let file = try? JSONDecoder().decode(LayoutFile.self, from: data),
              file.format == formatName,
              Set(file.items.map(\.id)).count == file.items.count else { throw ReadError.notALayout }
        return file
    }

    /// The items to use on this Mac, whose home folder is `home`: file paths and
    /// custom icon paths inside the exporter's home folder move into `home`.
    func items(forHomeDirectory home: String) -> [DockItem] {
        items.map { item in
            var copy = item
            if let url = item.url, url.isFileURL {
                let path = Self.movingHome(of: url.path, from: homeDirectory, to: home)
                if path != url.path {
                    copy.url = URL(fileURLWithPath: path, isDirectory: url.hasDirectoryPath)
                }
            }
            if let icon = item.customIconPath {
                copy.customIconPath = Self.movingHome(of: icon, from: homeDirectory, to: home)
            }
            return copy
        }
    }

    /// `path` with the `oldHome` folder swapped for `newHome` when it lies inside it;
    /// any other path is returned as is. "/Users/al" is not inside "/Users/a".
    static func movingHome(of path: String, from oldHome: String, to newHome: String) -> String {
        let old = oldHome.hasSuffix("/") ? String(oldHome.dropLast()) : oldHome
        let new = newHome.hasSuffix("/") ? String(newHome.dropLast()) : newHome
        guard !old.isEmpty, !new.isEmpty, old != new else { return path }
        if path == old { return new }
        guard path.hasPrefix(old + "/") else { return path }
        return new + path.dropFirst(old.count)
    }
}
