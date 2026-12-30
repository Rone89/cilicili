import SwiftUI
import UIKit
import XCTest

@testable import bili

final class NavigationHistoryTests: XCTestCase {
    @MainActor func testActualStackHistoryExcludesCurrentAndOrdersNearestFirst() {
        let (history, navigation, pages) = makeStack(["首页", "A", "B", "C"])
        withExtendedLifetime(navigation) {
            XCTAssertEqual(history.entries.map(\.title), ["B", "A", "首页"])
            XCTAssertEqual(history.entries.map(\.depth), [2, 1, 0])
            XCTAssertEqual(history.entries.map(\.id), [pages[2], pages[1], pages[0]].map(ObjectIdentifier.init))
        }
    }
    @MainActor func testPopMutatesOnlyPathSuffixAndRetainsOriginalRouteValues() {
        let (history, navigation, _) = makeStack(["首页", "A", "B", "C"])
        let original = [UUID(), UUID(), UUID()]
        var path = NavigationPath(original)
        let context = NavigationHistoryContext(
            controller: history, path: Binding(get: { path }, set: { path = $0 }), rootTitle: "首页")
        withExtendedLifetime(navigation) {
            context.pop(to: history.entries[0])
            XCTAssertEqual(path, NavigationPath(Array(original.prefix(2))))
        }
    }
    @MainActor func testMultiLevelPopUsesDepthAndKeepsOriginalPrefix() {
        let (history, navigation, _) = makeStack(["首页", "A", "B", "C"])
        let original = [UUID(), UUID(), UUID()]
        var path = NavigationPath(original)
        let context = NavigationHistoryContext(
            controller: history, path: Binding(get: { path }, set: { path = $0 }), rootTitle: "首页")
        withExtendedLifetime(navigation) {
            context.pop(to: history.entries[1])
            XCTAssertEqual(path, NavigationPath([original[0]]))
        }
    }
    @MainActor func testRootPopAndShortTap() {
        let (history, navigation, _) = makeStack(["首页", "A", "B"])
        var path = NavigationPath([1, 2])
        let context = NavigationHistoryContext(
            controller: history, path: Binding(get: { path }, set: { path = $0 }), rootTitle: "首页")
        withExtendedLifetime(navigation) {
            context.pop(to: history.entries.last!)
            XCTAssertTrue(path.isEmpty)
            context.popOne()
            XCTAssertTrue(path.isEmpty)
            path.append(1)
            context.popOne()
            XCTAssertTrue(path.isEmpty)
        }
    }
    @MainActor func testDuplicateTitlesHaveDistinctIdentityAndDepth() {
        let (history, navigation, _) = makeStack(["首页", "同名", "同名", "C"])
        withExtendedLifetime(navigation) {
            let entries = history.entries
            XCTAssertEqual(entries[0].title, entries[1].title)
            XCTAssertNotEqual(entries[0].id, entries[1].id)
            XCTAssertEqual(history.removalCount(to: entries[0], pathDepth: 3), 1)
            XCTAssertEqual(history.removalCount(to: entries[1], pathDepth: 3), 2)
        }
    }
    @MainActor func testFullTitleAndMixedHistoryArePreserved() {
        let longTitle = String(repeating: "这是一个完整标题", count: 30)
        let (history, navigation, _) = makeStack(["搜索", "搜索结果", "某 UP 主空间", longTitle, "B"])
        withExtendedLifetime(navigation) {
            XCTAssertEqual(history.entries.map(\.title), [longTitle, "某 UP 主空间", "搜索结果", "搜索"])
        }
    }
    @MainActor func testStaleSelectionCannotPopReplacementAtSameDepth() {
        let (history, navigation, _) = makeStack(["首页", "A", "B", "C"])
        let oldEntry = history.entries[0]
        navigation.setViewControllers(
            [UIViewController(), UIViewController(), UIViewController(), UIViewController()], animated: false)
        XCTAssertNil(history.removalCount(to: oldEntry, pathDepth: 3))
    }
    @MainActor func testMismatchedControllerStackDoesNotInventHistory() {
        let (history, navigation, _) = makeStack(["首页", "A", "B"])
        withExtendedLifetime(navigation) {
            history.refresh(pathDepth: 4, rootTitle: "首页")
            XCTAssertTrue(history.entries.isEmpty)
        }
    }
    @MainActor func testSystemPopRefreshRemovesDepartedEntries() {
        let (history, navigation, _) = makeStack(["首页", "A", "B", "C"])
        navigation.popViewController(animated: false)
        history.refresh(pathDepth: 2, rootTitle: "首页")
        XCTAssertEqual(history.entries.map(\.title), ["A", "首页"])
    }
    @MainActor func testMixedNavigationPathAndDestinationLinkStackBuildsHistoryAndPopsCorrectly() {
        let root = UIViewController()
        let settingsLevel2 = UIViewController()
        let settingsLevel3 = UIViewController()
        settingsLevel3.navigationItem.title = "视频默认画质"
        let settingsLevel4 = UIViewController()
        settingsLevel4.navigationItem.title = "四级页面"
        let navigation = UINavigationController()
        navigation.setViewControllers([root, settingsLevel2, settingsLevel3, settingsLevel4], animated: false)

        let history = NavigationHistoryController()
        history.register(title: "我的", controller: root, in: navigation)
        history.register(title: "播放设置", controller: settingsLevel2, in: navigation)
        history.refresh(pathDepth: 1, rootTitle: "我的")

        XCTAssertEqual(history.entries.map(\.title), ["视频默认画质", "播放设置", "我的"])
        XCTAssertEqual(history.entries.map(\.depth), [2, 1, 0])

        let level2Route = UUID()
        var path = NavigationPath([level2Route])
        let context = NavigationHistoryContext(
            controller: history, path: Binding(get: { path }, set: { path = $0 }), rootTitle: "我的")

        // Popping to a destination-link level or the NavigationPath top must pop UIKit without shrinking path.
        context.pop(to: history.entries[1])
        XCTAssertEqual(path.count, 1)
        XCTAssertEqual(navigation.viewControllers.count, 2)
        XCTAssertTrue(navigation.topViewController === settingsLevel2)

        // Pushing a level-3 destination link again and popping to root ("我的") shrinks NavigationPath.
        navigation.setViewControllers([root, settingsLevel2, settingsLevel3], animated: false)
        history.refresh(pathDepth: 1, rootTitle: "我的")
        XCTAssertEqual(history.entries.map(\.title), ["播放设置", "我的"])
        context.pop(to: history.entries[1])
        XCTAssertTrue(path.isEmpty)
    }
    @MainActor func testMixedStackPopOneAndBlankTitleFallback() {
        let root = UIViewController()
        let level2 = UIViewController()
        level2.navigationItem.title = "   "
        level2.title = "开发者诊断"
        let level3 = UIViewController()
        let navigation = UINavigationController()
        navigation.setViewControllers([root, level2, level3], animated: false)

        let history = NavigationHistoryController()
        history.register(title: "我的", controller: root, in: navigation)
        history.refresh(pathDepth: 1, rootTitle: "我的")
        XCTAssertEqual(history.entries.map(\.title), ["开发者诊断", "我的"])

        var path = NavigationPath([UUID()])
        let context = NavigationHistoryContext(
            controller: history, path: Binding(get: { path }, set: { path = $0 }), rootTitle: "我的")
        context.popOne()
        XCTAssertEqual(path.count, 1)
        XCTAssertEqual(navigation.viewControllers.count, 2)
        XCTAssertTrue(navigation.topViewController === level2)
    }
    @MainActor func testHistoryMetadataDoesNotRetainNavigationController() {
        let history = NavigationHistoryController()
        weak var weakNavigation: UINavigationController?
        autoreleasepool {
            let root = UIViewController()
            let navigation = UINavigationController(rootViewController: root)
            weakNavigation = navigation
            history.register(title: "首页", controller: root, in: navigation)
        }
        XCTAssertNil(weakNavigation)
        XCTAssertNil(history.navigationController)
    }
    @MainActor func testLegacyExperimentPreferenceIsRemoved() {
        let suite = "HistoryBackTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let legacyKey = "cc.bili.videoDetail.bottomHistoryBackButtonExperimentEnabled.v1"
        defaults.set(false, forKey: legacyKey)
        _ = LibraryStore(userDefaults: defaults)
        XCTAssertNil(defaults.object(forKey: legacyKey))
    }
    @MainActor private func makeStack(_ titles: [String]) -> (
        NavigationHistoryController, UINavigationController, [UIViewController]
    ) {
        let pages = titles.map { _ in UIViewController() }
        let navigation = UINavigationController()
        navigation.setViewControllers(pages, animated: false)
        let history = NavigationHistoryController()
        for (page, title) in zip(pages, titles) { history.register(title: title, controller: page, in: navigation) }
        history.refresh(pathDepth: pages.count - 1, rootTitle: titles[0])
        return (history, navigation, pages)
    }
}
