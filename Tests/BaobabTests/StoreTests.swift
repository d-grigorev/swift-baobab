import XCTest
@testable import Baobab

final class StoreTests: XCTestCase {
    private func makeSuite() -> UserDefaults {
        UserDefaults(suiteName: "baobab-tests-\(UUID().uuidString)")!
    }

    // MARK: - RecentStore

    func testRecentStoreKeepsFiveNewestAndDeduplicates() {
        let defaults = makeSuite()
        let store = RecentStore(defaults: defaults)

        for index in 1...7 {
            store.add(url: URL(fileURLWithPath: "/tmp/folder-\(index)"))
        }

        XCTAssertEqual(store.entries.count, RecentStore.maxEntries)
        XCTAssertEqual(store.entries.first?.path, "/tmp/folder-7")
        XCTAssertFalse(store.entries.contains { $0.path == "/tmp/folder-1" })

        // Re-adding an existing path moves it to the front instead of duplicating.
        store.add(url: URL(fileURLWithPath: "/tmp/folder-3"))
        XCTAssertEqual(store.entries.first?.path, "/tmp/folder-3")
        XCTAssertEqual(store.entries.filter { $0.path == "/tmp/folder-3" }.count, 1)
    }

    func testRecentStorePersistsAndClears() {
        let suiteName = "baobab-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!

        let store = RecentStore(defaults: defaults)
        store.add(url: URL(fileURLWithPath: "/tmp/persisted"))
        XCTAssertEqual(store.entries.count, 1)

        let reloaded = RecentStore(defaults: defaults)
        XCTAssertEqual(reloaded.entries.first?.path, "/tmp/persisted")

        reloaded.clear()
        XCTAssertTrue(reloaded.entries.isEmpty)
        XCTAssertTrue(RecentStore(defaults: defaults).entries.isEmpty)

        defaults.removePersistentDomain(forName: suiteName)
    }

    // MARK: - ExclusionsStore

    func testExclusionsStoreAddRemoveAndPersist() {
        let suiteName = "baobab-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!

        let store = ExclusionsStore(defaults: defaults)
        store.add(path: "/Users/me/Virtual Machines")
        store.add(path: "/Users/me/Downloads")
        store.add(path: "/Users/me/Downloads") // duplicate ignored

        XCTAssertEqual(store.paths, ["/Users/me/Downloads", "/Users/me/Virtual Machines"])
        XCTAssertTrue(store.contains(path: "/Users/me/Downloads"))
        XCTAssertEqual(store.asSet.count, 2)

        let reloaded = ExclusionsStore(defaults: defaults)
        XCTAssertEqual(reloaded.paths, store.paths)

        reloaded.remove(path: "/Users/me/Downloads")
        XCTAssertEqual(reloaded.paths, ["/Users/me/Virtual Machines"])

        defaults.removePersistentDomain(forName: suiteName)
    }

    // MARK: - Sorting

    @MainActor
    func testSortingByEachColumn() {
        func make(_ name: String, _ size: Int64, _ elements: Int) -> ScanNode {
            ScanNode(
                name: name, displayName: name,
                path: "/\(name)",
                isDirectory: true, size: size, allocatedSize: size,
                elements: elements, timeModified: nil
            )
        }
        let nodes = [
            make("beta", 10, 3),
            make("alpha", 30, 1),
            make("gamma", 20, 2)
        ]

        let byName = ScanSession.sorted(nodes, by: SortState(key: .name, ascending: true))
        XCTAssertEqual(byName.map(\.displayName), ["alpha", "beta", "gamma"])

        let bySizeDesc = ScanSession.sorted(nodes, by: SortState(key: .size, ascending: false))
        XCTAssertEqual(bySizeDesc.map(\.size), [30, 20, 10])

        let byContents = ScanSession.sorted(nodes, by: SortState(key: .contents, ascending: true))
        XCTAssertEqual(byContents.map(\.elements), [1, 2, 3])
    }

    @MainActor
    func testSortStateToggling() {
        var state = SortState(key: .size, ascending: false)
        XCTAssertEqual(state.toggling(.size), SortState(key: .size, ascending: true))
        XCTAssertEqual(state.toggling(.name), SortState(key: .name, ascending: true))
        XCTAssertEqual(state.toggling(.modified), SortState(key: .modified, ascending: false))

        state = SortState(key: .name, ascending: true)
        XCTAssertEqual(state.toggling(.name), SortState(key: .name, ascending: false))
    }

    // MARK: - Formatting

    func testFormatters() {
        XCTAssertEqual(Format.items(1), "1 item")
        XCTAssertEqual(Format.items(2), "2 items")
        XCTAssertEqual(Format.files(1), "1 file")
        XCTAssertEqual(Format.files(12), "12 files")
        XCTAssertEqual(Format.directories(1), "1 directory")
        XCTAssertEqual(Format.directories(12), "12 directories")
        XCTAssertEqual(Format.percent(0.5), " 50.00%")
        XCTAssertEqual(Format.percent(5), "100.00%", "clamped, never >100%")
        XCTAssertEqual(Format.percent(-1), "  0.00%", "clamped, never <0%")
        XCTAssertEqual(Format.modified(nil), "Unknown")
        XCTAssertEqual(Format.modified(Date()), "Today")
        XCTAssertEqual(Format.modified(Date().addingTimeInterval(-3 * 86_400)), "3 days")
        XCTAssertEqual(Format.modified(Date().addingTimeInterval(-70 * 86_400)), "2 months")
        XCTAssertEqual(Format.modified(Date().addingTimeInterval(-400 * 86_400)), "1 year")
    }

    func testChartKindRoundTrip() {
        XCTAssertEqual(ChartKind(rawValue: "rings"), .rings)
        XCTAssertEqual(ChartKind(rawValue: "treemap"), .treemap)
        XCTAssertNil(ChartKind(rawValue: "pie"))
    }
}
