import XCTest
@testable import Jetty

final class DockMenuImportTests: XCTestCase {

    private func item(_ title: String, enabled: Bool = true, submenu: Bool = false) -> DockMenuImport.Entry {
        .item(title: title, isEnabled: enabled, hasSubmenu: submenu)
    }

    func testKeepsTheAppsSectionsAndDropsTheDocksOwn() {
        let entries: [DockMenuImport.Entry] = [
            item("Start Page"), item("Apple"), .separator,
            item("New Window"), item("New Private Window"), .separator,
            item("Options", submenu: true), .separator,
            item("Show All Windows"), item("Hide"), item("Quit"),
        ]
        let sections = DockMenuImport.sections(from: entries)
        XCTAssertEqual(sections.map { $0.map(\.title) }, [["Start Page", "Apple"], ["New Window", "New Private Window"]])
    }

    func testKeepsDisabledItemsAsTheyAre() {
        let entries: [DockMenuImport.Entry] = [
            item("Now Playing", enabled: false), item("Pause"), .separator,
            item("Show All Windows"), item("Quit"),
        ]
        let sections = DockMenuImport.sections(from: entries)
        XCTAssertEqual(sections.first?.map(\.isEnabled), [false, true])
    }

    func testCountsRepeatedTitlesAcrossTheWholeMenu() {
        let entries: [DockMenuImport.Entry] = [
            item("Untitled"), item("Untitled"), .separator,
            item("Untitled"), .separator,
            item("Quit"),
        ]
        let items = DockMenuImport.sections(from: entries).flatMap { $0 }
        XCTAssertEqual(items.map(\.occurrence), [0, 1, 2])
    }

    func testAMenuWithOnlyTheDocksItemsOffersNothing() {
        let entries: [DockMenuImport.Entry] = [
            item("Options", submenu: true), .separator,
            item("Show All Windows"), item("Hide"), item("Quit"),
        ]
        XCTAssertEqual(DockMenuImport.sections(from: entries), [])
        XCTAssertEqual(DockMenuImport.sections(from: []), [])
    }

    func testStraySeparatorsLeaveNoEmptySections() {
        let entries: [DockMenuImport.Entry] = [
            .separator, item("New Window"), .separator, .separator,
            item("Quit"), .separator,
        ]
        XCTAssertEqual(DockMenuImport.sections(from: entries).map { $0.map(\.title) }, [["New Window"]])
    }
}
