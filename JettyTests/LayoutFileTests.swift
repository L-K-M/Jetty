import XCTest
@testable import Jetty

final class LayoutFileTests: XCTestCase {

    private func folder(_ path: String) -> DockItem {
        DockItem(kind: .folder, displayName: "Docs", bookmark: Data([1, 2, 3]),
                 url: URL(fileURLWithPath: path, isDirectory: true), folderDisplay: .grid)
    }

    func testRejectsRepeatedItemIDsBeforeImport() throws {
        let item = folder("/Users/alice/Documents")
        var other = item
        other.displayName = "Second"
        let data = try LayoutFile(items: [item, other], homeDirectory: "").encoded()
        XCTAssertThrowsError(try LayoutFile.read(data)) {
            XCTAssertEqual($0 as? LayoutFile.ReadError, .notALayout)
        }
    }

    func testMovesPathsInsideTheHomeFolderOnly() {
        XCTAssertEqual(LayoutFile.movingHome(of: "/Users/alice/Documents", from: "/Users/alice", to: "/Users/bob"),
                       "/Users/bob/Documents")
        XCTAssertEqual(LayoutFile.movingHome(of: "/Users/alice", from: "/Users/alice/", to: "/Users/bob"),
                       "/Users/bob")
        // A sibling whose name merely starts the same is someone else's folder.
        XCTAssertEqual(LayoutFile.movingHome(of: "/Users/alicia/Documents", from: "/Users/alice", to: "/Users/bob"),
                       "/Users/alicia/Documents")
        XCTAssertEqual(LayoutFile.movingHome(of: "/Applications/Safari.app", from: "/Users/alice", to: "/Users/bob"),
                       "/Applications/Safari.app")
        // Unknown home: nothing moves.
        XCTAssertEqual(LayoutFile.movingHome(of: "/Users/alice/Documents", from: "", to: "/Users/bob"),
                       "/Users/alice/Documents")
    }

    func testRoundTripMovesHomePathsAndDropsBookmarks() throws {
        var icon = DockItem(kind: .application, displayName: "Safari",
                            url: URL(fileURLWithPath: "/Applications/Safari.app", isDirectory: true),
                            bundleIdentifier: "com.apple.Safari")
        icon.customIconPath = "/Users/alice/Pictures/safari.png"
        let link = DockItem.fromLink(URL(string: "https://example.com")!)
        let exported = LayoutFile(items: [folder("/Users/alice/Documents"), icon, link, DockItem(kind: .spacer)],
                                  homeDirectory: "/Users/alice")

        let read = try LayoutFile.read(exported.encoded())
        XCTAssertEqual(read.skippedItemCount, 0)
        XCTAssertEqual(read.version, 2, "a spacer needs document version 2")
        let items = read.items(forHomeDirectory: "/Users/bob")

        XCTAssertEqual(items.map(\.kind), [.folder, .application, .url, .spacer])
        XCTAssertEqual(items.map(\.id), exported.items.map(\.id))
        XCTAssertNil(items[0].bookmark, "bookmarks only resolve on the Mac that made them")
        XCTAssertEqual(items[0].url?.path, "/Users/bob/Documents")
        XCTAssertTrue(items[0].url?.hasDirectoryPath ?? false)
        XCTAssertEqual(items[0].folderDisplay, .grid)
        XCTAssertEqual(items[1].url?.path, "/Applications/Safari.app")
        XCTAssertEqual(items[1].customIconPath, "/Users/bob/Pictures/safari.png")
        XCTAssertEqual(items[2].url, URL(string: "https://example.com"))
    }

    /// A pinned folder renamed in Finder keeps working through its bookmark while its
    /// stored path goes stale, so export writes where the item is now.
    func testExportWritesWhereAnItemIsNow() {
        let now = URL(fileURLWithPath: "/Users/alice/Projects/Bar", isDirectory: true)
        let moved = LayoutFile(items: [folder("/Users/alice/Projects/Foo")], homeDirectory: "/Users/alice",
                               currentURL: { _ in now })
        XCTAssertEqual(moved.items.first?.url, now)

        let unknown = LayoutFile(items: [folder("/Users/alice/Projects/Foo")], homeDirectory: "/Users/alice",
                                 currentURL: { _ in nil })
        XCTAssertEqual(unknown.items.first?.url?.path, "/Users/alice/Projects/Foo",
                       "without a current location the stored one is kept")
    }

    func testOtherJSONIsNotALayout() throws {
        let dockJSON = try JSONEncoder().encode(DockDocument(items: [folder("/tmp")]))
        XCTAssertThrowsError(try LayoutFile.read(dockJSON)) { error in
            XCTAssertEqual(error as? LayoutFile.ReadError, .notALayout)
        }
        XCTAssertThrowsError(try LayoutFile.read(Data("not json".utf8)))
    }

    /// Items from a newer version are skipped and counted, not fatal.
    func testUnknownItemKindsAreSkippedAndCounted() throws {
        let json = """
        {"format": "jetty-prime-layout", "version": 9, "homeDirectory": "/Users/alice",
         "items": [{"id": "6B1F3A52-8F1D-4C59-9A61-0D3A5B7C9E11", "kind": "hologram"},
                   {"id": "1E2F3A4B-5C6D-4E7F-8A9B-0C1D2E3F4A5B", "kind": "separator"}]}
        """
        let read = try LayoutFile.read(Data(json.utf8))
        XCTAssertEqual(read.items.map(\.kind), [.separator])
        XCTAssertEqual(read.skippedItemCount, 1)
    }
}
