import XCTest

@testable import bili

@MainActor final class DynamicFeedTabConfigurationTests: XCTestCase {
    private func makeUserDefaults() -> UserDefaults {
        let suiteName = "cc.bili.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        addTeardownBlock { UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName) }
        return defaults
    }
    func testDefaultConfigurationKeepsAllKindsInDefaultOrder() {
        let store = LibraryStore(userDefaults: makeUserDefaults())
        XCTAssertEqual(store.visibleDynamicFeedKinds, DynamicFeedKind.defaultOrder)
        XCTAssertEqual(store.visibleDynamicFeedKinds, [.all, .video, .pgc, .article, .up])
    }
    func testStoredConfigurationNormalizesUnknownAndDuplicateValues() {
        let defaults = makeUserDefaults()
        defaults.set(["video", "unknown", "video", "up"], forKey: "cc.bili.display.visibleDynamicFeedKinds.v1")
        let store = LibraryStore(userDefaults: defaults)
        // Unknown values drop, duplicates collapse; kinds missing from the
        // stored list stay hidden.
        XCTAssertEqual(store.visibleDynamicFeedKinds, [.video, .up])
    }
    func testEmptyStoredConfigurationFallsBackToDefaultOrder() {
        let defaults = makeUserDefaults()
        defaults.set([], forKey: "cc.bili.display.visibleDynamicFeedKinds.v1")
        XCTAssertEqual(LibraryStore(userDefaults: defaults).visibleDynamicFeedKinds, DynamicFeedKind.defaultOrder)
        defaults.set(["unknown"], forKey: "cc.bili.display.visibleDynamicFeedKinds.v1")
        XCTAssertEqual(LibraryStore(userDefaults: defaults).visibleDynamicFeedKinds, DynamicFeedKind.defaultOrder)
    }
    func testHidingKindKeepsRemainingOrderAndPersistsAcrossInstances() {
        let defaults = makeUserDefaults()
        let store = LibraryStore(userDefaults: defaults)
        store.setDynamicFeedTab(.video, isVisible: false)
        XCTAssertEqual(store.visibleDynamicFeedKinds, [.all, .pgc, .article, .up])
        XCTAssertEqual(LibraryStore(userDefaults: defaults).visibleDynamicFeedKinds, [.all, .pgc, .article, .up])
    }
    func testCannotHideLastVisibleKind() {
        let defaults = makeUserDefaults()
        let store = LibraryStore(userDefaults: defaults)
        for kind in DynamicFeedKind.defaultOrder where kind != .article {
            store.setDynamicFeedTab(kind, isVisible: false)
        }
        XCTAssertEqual(store.visibleDynamicFeedKinds, [.article])
        store.setDynamicFeedTab(.article, isVisible: false)
        XCTAssertEqual(store.visibleDynamicFeedKinds, [.article])
        XCTAssertEqual(LibraryStore(userDefaults: defaults).visibleDynamicFeedKinds, [.article])
    }
    func testShowingHiddenKindInsertsByDefaultOrder() {
        let defaults = makeUserDefaults()
        let store = LibraryStore(userDefaults: defaults)
        store.setDynamicFeedTab(.pgc, isVisible: false)
        store.setDynamicFeedTab(.all, isVisible: false)
        store.setDynamicFeedTab(.up, isVisible: false)
        XCTAssertEqual(store.visibleDynamicFeedKinds, [.video, .article])
        // .all sits before .video and .pgc before .article in the default order.
        store.setDynamicFeedTab(.pgc, isVisible: true)
        XCTAssertEqual(store.visibleDynamicFeedKinds, [.video, .pgc, .article])
        store.setDynamicFeedTab(.all, isVisible: true)
        XCTAssertEqual(store.visibleDynamicFeedKinds, [.all, .video, .pgc, .article])
    }
    func testMoveUpdatesOrderAndPersists() {
        let defaults = makeUserDefaults()
        let store = LibraryStore(userDefaults: defaults)
        // Move the trailing "UP" segment to the front — the same IndexSet/offset
        // contract SwiftUI's native .onMove delivers.
        store.moveDynamicFeedKinds(fromOffsets: IndexSet(integer: 4), toOffset: 0)
        XCTAssertEqual(store.visibleDynamicFeedKinds, [.up, .all, .video, .pgc, .article])
        XCTAssertEqual(
            LibraryStore(userDefaults: defaults).visibleDynamicFeedKinds, [.up, .all, .video, .pgc, .article])
    }
    func testResetRestoresDefaultOrder() {
        let defaults = makeUserDefaults()
        let store = LibraryStore(userDefaults: defaults)
        store.setDynamicFeedTab(.all, isVisible: false)
        store.moveDynamicFeedKinds(fromOffsets: IndexSet(integer: 0), toOffset: 3)
        XCTAssertNotEqual(store.visibleDynamicFeedKinds, DynamicFeedKind.defaultOrder)
        store.resetDynamicFeedTabs()
        XCTAssertEqual(store.visibleDynamicFeedKinds, DynamicFeedKind.defaultOrder)
        XCTAssertEqual(LibraryStore(userDefaults: defaults).visibleDynamicFeedKinds, DynamicFeedKind.defaultOrder)
    }
    func testNormalizedVisibleKindsNeverReturnsEmptyList() {
        XCTAssertEqual(DynamicFeedKind.normalizedVisibleKinds(nil), DynamicFeedKind.defaultOrder)
        XCTAssertEqual(DynamicFeedKind.normalizedVisibleKinds([]), DynamicFeedKind.defaultOrder)
        XCTAssertEqual(DynamicFeedKind.normalizedVisibleKinds(["unknown"]), DynamicFeedKind.defaultOrder)
        XCTAssertEqual(DynamicFeedKind.normalizedVisibleKinds(["all", "all", "unknown"]), [.all])
    }

    func testDynamicFeedLayoutModeVisibilityHidingFallbackAndPersistence() {
        let defaults = makeUserDefaults()
        let store = LibraryStore(userDefaults: defaults)
        XCTAssertEqual(store.visibleDynamicFeedLayoutModes, [.list, .waterfall, .uniformGrid])

        // 设为瀑布流后隐藏瀑布流：默认样式与当前样式应自动回退到首个可见样式（经典列表）
        store.setDynamicFeedDefaultLayoutMode(.waterfall)
        XCTAssertEqual(store.dynamicFeedDefaultLayoutMode, .waterfall)
        XCTAssertEqual(store.dynamicFeedLayoutMode, .waterfall)

        store.setDynamicFeedLayoutMode(.waterfall, isVisible: false)
        XCTAssertEqual(store.visibleDynamicFeedLayoutModes, [.list, .uniformGrid])
        XCTAssertEqual(store.dynamicFeedDefaultLayoutMode, .list)
        XCTAssertEqual(store.dynamicFeedLayoutMode, .list)

        // 再隐藏等高网格：仅剩经典列表，且最后一项不可再被隐藏
        store.setDynamicFeedLayoutMode(.uniformGrid, isVisible: false)
        XCTAssertEqual(store.visibleDynamicFeedLayoutModes, [.list])
        store.setDynamicFeedLayoutMode(.list, isVisible: false)
        XCTAssertEqual(store.visibleDynamicFeedLayoutModes, [.list], "至少应保留一种动态布局样式")

        // 尝试切到已隐藏样式时保持在可见样式
        store.setDynamicFeedLayoutMode(.waterfall)
        XCTAssertEqual(store.dynamicFeedLayoutMode, .list)

        // 重新从 UserDefaults 加载保持一致
        let reloaded = LibraryStore(userDefaults: defaults)
        XCTAssertEqual(reloaded.visibleDynamicFeedLayoutModes, [.list])
        XCTAssertEqual(reloaded.dynamicFeedDefaultLayoutMode, .list)
        XCTAssertEqual(reloaded.dynamicFeedLayoutMode, .list)

        let runtimeSnapshot = DynamicRuntimeSettingsSnapshot(libraryStore: reloaded)
        XCTAssertEqual(runtimeSnapshot.visibleDynamicFeedLayoutModes, [.list])

        // 重新启用与恢复默认按 canonical 顺序排布
        store.setDynamicFeedLayoutMode(.uniformGrid, isVisible: true)
        XCTAssertEqual(store.visibleDynamicFeedLayoutModes, [.list, .uniformGrid])
        store.resetDynamicFeedLayoutModes()
        XCTAssertEqual(store.visibleDynamicFeedLayoutModes, DynamicFeedLayoutMode.defaultOrder)
        XCTAssertEqual(
            LibraryStore(userDefaults: defaults).visibleDynamicFeedLayoutModes,
            DynamicFeedLayoutMode.defaultOrder
        )
    }
}
