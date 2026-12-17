import XCTest
@testable import Jetty


/// FAB-B16: the store must stamp the version its content needs on everything it
/// writes (`DockDocument.versionNeeded`), and must never overwrite a file written by
/// a *newer* build (whose content it can only decode lossily).
final class StoreVersionTests: XCTestCase {

    private var dir: URL!
    private var fileURL: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("JettyStoreVersionTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = dir.appendingPathComponent("dock.json")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private func versionField(of url: URL) throws -> Int? {
        let data = try Data(contentsOf: url)
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        return object?["version"] as? Int
    }

    // MARK: A newer file is never destructively downgraded

    func testHigherVersionFileIsReadOnlyAndNeverOverwritten() throws {
        // A file claiming a future version, as a newer build would have written it.
        let future = DockDocument(version: DockDocument.currentVersion + 1,
                                  items: [DockItem(kind: .application,
                                                   displayName: "Future App",
                                                   bundleIdentifier: "com.example.future")])
        let originalBytes = try JSONEncoder().encode(future)
        try originalBytes.write(to: fileURL)

        let store = DockStore(fileURL: fileURL, debounce: 0.01)
        XCTAssertTrue(store.loadedFromDisk)
        XCTAssertTrue(store.isReadOnly)
        XCTAssertEqual(store.document.version, DockDocument.currentVersion + 1)

        // Mutate + force a flush: the guard must skip the write entirely.
        store.addItem(DockItem(kind: .application, displayName: "Old Build App"))
        store.setItems(store.items + [DockItem(kind: .file, displayName: "Doc")])
        store.flush()

        let bytesAfter = try Data(contentsOf: fileURL)
        XCTAssertEqual(bytesAfter, originalBytes,
                       "a higher-version file must not be rewritten by an older build")
        // The `.bak` rotation must not run either — it would evict the real newer backup.
        let bak = fileURL.appendingPathExtension("bak")
        XCTAssertFalse(FileManager.default.fileExists(atPath: bak.path))
        // In-memory edits still work for the session.
        XCTAssertEqual(store.items.count, 3)
    }

    // MARK: Normal saves stamp the version truthfully

    func testNormalSaveWritesTheVersionItsContentNeeds() throws {
        let store = DockStore(fileURL: fileURL, debounce: 0.01)
        XCTAssertFalse(store.loadedFromDisk)
        XCTAssertFalse(store.isReadOnly)

        store.addItem(DockItem(kind: .application, displayName: "Safari",
                               bundleIdentifier: "com.apple.Safari"))
        store.flush()

        XCTAssertEqual(try versionField(of: fileURL), 1)
        let decoded = try XCTUnwrap(DockStore.load(from: fileURL))
        XCTAssertEqual(decoded.version, 1)
        XCTAssertEqual(decoded.items.count, 1)
    }

    func testSaveUpgradesAnOlderVersionStamp() throws {
        // A file from a (hypothetical) older schema keeps loading normally…
        let old = DockDocument(version: 0,
                               items: [DockItem(kind: .file, displayName: "Notes")])
        try JSONEncoder().encode(old).write(to: fileURL)

        let store = DockStore(fileURL: fileURL, debounce: 0.01)
        XCTAssertTrue(store.loadedFromDisk)
        XCTAssertFalse(store.isReadOnly, "older versions stay writable — behavior unchanged")

        // …and the first save stamps what this build actually wrote.
        store.addItem(DockItem(kind: .file, displayName: "More Notes"))
        store.flush()

        XCTAssertEqual(try versionField(of: fileURL), 1)
        let decoded = try XCTUnwrap(DockStore.load(from: fileURL))
        XCTAssertEqual(decoded.version, 1)
        XCTAssertEqual(decoded.items.count, 2)
    }

    // MARK: Item kinds an older build doesn't know raise the stamp

    /// Builds up to 1.8 drop item kinds they don't know when they load, then save
    /// over the file on quit, so a shortcut or spacer would be lost for good after a
    /// downgrade. Stamping a version they don't understand makes them read-only.
    func testShortcutsAndSpacersStampAVersionOlderBuildsWontOverwrite() throws {
        let store = DockStore(fileURL: fileURL, debounce: 0.01)
        store.addItem(DockItem(kind: .spacer))
        store.flush()
        XCTAssertGreaterThan(try XCTUnwrap(try versionField(of: fileURL)), 1)

        store.setItems([DockItem.shortcut(ShortcutsCLI.Shortcut(name: "Backup", identifier: nil))])
        store.flush()
        XCTAssertGreaterThan(try XCTUnwrap(try versionField(of: fileURL)), 1)
    }

    /// A dock with only the kinds older builds know keeps version 1, so going back
    /// to an older build leaves it editable.
    func testPlainDocksKeepTheVersionOlderBuildsCanEdit() throws {
        let store = DockStore(fileURL: fileURL, debounce: 0.01)
        store.addItem(DockItem(kind: .separator))
        store.addItem(DockItem(kind: .application, displayName: "Safari", bundleIdentifier: "com.apple.Safari"))
        store.flush()
        XCTAssertEqual(try versionField(of: fileURL), 1)
        XCTAssertFalse(DockStore(fileURL: fileURL, debounce: 0.01).isReadOnly)
    }
}
