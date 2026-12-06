import Combine
import SwiftUI
import UIKit
import XCTest

@testable import bili

@MainActor final class RootTabBarVisibilityTests: XCTestCase {
    func testSingleVisibleRootTabHidesTabBarAndMultiTabRestoresIt() async throws {
        let deps = AppDependencies()
        deps.libraryStore.resetVisibleRootTabs()
        defer { deps.libraryStore.resetVisibleRootTabs() }
        let rootView = RootTabView().nativeBottomScrollEdgeBlur().environmentObject(deps).environmentObject(
            deps.sessionStore
        ).environmentObject(deps.libraryStore).environmentObject(deps.homeRecommendDiagnosticsStore)
        let window = try makeHostedWindow(rootView: rootView)
        defer { tearDownWindow(window) }
        try await Task.sleep(for: .milliseconds(600))
        let initialTBC = try XCTUnwrap(findTabBarController(in: window.rootViewController))
        XCTAssertFalse(initialTBC.isTabBarHidden)
        for tab in AppTab.defaultVisibleTabs where tab != .home { deps.libraryStore.setRootTab(tab, isVisible: false) }
        await waitUntil(timeout: 2.0) {
            self.findTabBarController(in: window.rootViewController)?.isTabBarHidden ?? true
        }
        if let singleTBC = findTabBarController(in: window.rootViewController) {
            XCTAssertTrue(singleTBC.isTabBarHidden)
        }
        deps.libraryStore.resetVisibleRootTabs()
        await waitUntil(timeout: 2.0) {
            self.findTabBarController(in: window.rootViewController)?.isTabBarHidden == false
        }
        let restoredTBC = try XCTUnwrap(findTabBarController(in: window.rootViewController))
        XCTAssertFalse(restoredTBC.isTabBarHidden)
    }
    func testNestedDetailPushAndPopPreservesTabBarVisibilityLifecycle() async throws {
        final class Driver: ObservableObject { @Published var path: [String] = [] }
        struct Host: View {
            @ObservedObject var driver: Driver
            var body: some View {
                TabView {
                    Tab("首页", systemImage: "house") {
                        NavigationStack(path: $driver.path) {
                            ScrollView { Text("Root").frame(height: 2000) }.navigationDestination(for: String.self) {
                                value in if value == "level1" { Text("Level 1") } else { Text("Level 2") }
                            }
                        }.coordinatesRootTabBarTransitions(
                            isDetailPresented: !driver.path.isEmpty, hidesRootTabBar: false)
                    }
                }.tabBarMinimizeBehavior(.onScrollDown)
            }
        }
        let driver = Driver()
        let window = try makeHostedWindow(rootView: Host(driver: driver))
        defer { tearDownWindow(window) }
        await waitUntil(timeout: 2.0) { self.findTabBarController(in: window.rootViewController) != nil }
        let tabBarController = try XCTUnwrap(findTabBarController(in: window.rootViewController))
        XCTAssertFalse(tabBarController.isTabBarHidden)
        XCTAssertEqual(tabBarController.tabBarMinimizeBehavior, .onScrollDown)
        driver.path.append("level1")
        await waitUntil(timeout: 2.0) { tabBarController.isTabBarHidden }
        XCTAssertTrue(tabBarController.isTabBarHidden)
        driver.path.append("level2")
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertTrue(tabBarController.isTabBarHidden)
        driver.path.removeLast()
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertTrue(tabBarController.isTabBarHidden)
        driver.path.removeLast()
        await waitUntil(timeout: 2.0) { !tabBarController.isTabBarHidden }
        XCTAssertFalse(tabBarController.isTabBarHidden)
        XCTAssertEqual(tabBarController.tabBarMinimizeBehavior, .onScrollDown)
    }
    func testDetailPopRevealsTabBarDuringTransitionInsteadOfSnappingAfterCompletion() async throws {
        final class Driver: ObservableObject { @Published var path: [String] = [] }
        struct Host: View {
            @ObservedObject var driver: Driver
            var body: some View {
                TabView {
                    Tab("首页", systemImage: "house") {
                        NavigationStack(path: $driver.path) {
                            ScrollView { Text("Root").frame(height: 2000) }.navigationDestination(for: String.self) {
                                _ in ScrollView { Text("Detail").frame(height: 2000) }
                            }
                        }.coordinatesRootTabBarTransitions(
                            isDetailPresented: !driver.path.isEmpty, hidesRootTabBar: false)
                    }
                }.tabBarMinimizeBehavior(.onScrollDown)
            }
        }
        let driver = Driver()
        let window = try makeHostedWindow(rootView: Host(driver: driver))
        defer { tearDownWindow(window) }
        await waitUntil(timeout: 2.0) { self.findTabBarController(in: window.rootViewController) != nil }
        let tbc = try XCTUnwrap(findTabBarController(in: window.rootViewController))
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertNotNil(tbc.value(forKey: "_observingScrollView"))
        driver.path.append("detail")
        await waitUntil(timeout: 2.0) { tbc.isTabBarHidden }
        XCTAssertTrue(tbc.isTabBarHidden)
        try await Task.sleep(for: .milliseconds(450))
        driver.path.removeLast()
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertFalse(tbc.isTabBarHidden, "返回转场开始后即应由 setTabBarHidden 恢复，不等到转场结束才闪现")
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertFalse(tbc.isTabBarHidden)
        XCTAssertEqual(tbc.tabBar.alpha, 1.0, accuracy: 0.01)
        XCTAssertEqual(tbc.tabBarMinimizeBehavior, .onScrollDown)
        XCTAssertNotNil(
            tbc.value(forKey: "_observingScrollView"),
            "不混用 .toolbarVisibility(.hidden, for: .tabBar) 时，返回后必须完整保留 _observingScrollView")
    }
    func testSearchTabDeferredPopRevealRestoresTabBarCleanly() async throws {
        final class Driver: ObservableObject {
            @Published var path: [String] = []
            @Published var query = ""
            @Published var selectedTab = 1
        }
        struct Host: View {
            @ObservedObject var driver: Driver
            var body: some View {
                TabView(selection: $driver.selectedTab) {
                    Tab("首页", systemImage: "house", value: 0) { Text("Home") }
                    Tab("搜索", systemImage: "magnifyingglass", value: 1, role: .search) {
                        NavigationStack(path: $driver.path) {
                            ScrollView { Text("Search Root").frame(height: 2000) }.navigationTitle("搜索").searchable(
                                text: $driver.query, prompt: "搜索视频"
                            ).navigationDestination(for: String.self) { _ in
                                ScrollView { Text("Video Detail").frame(height: 2000) }
                            }
                        }.coordinatesRootTabBarTransitions(
                            isDetailPresented: !driver.path.isEmpty, hidesRootTabBar: false)
                    }
                }.tabBarMinimizeBehavior(.onScrollDown)
            }
        }
        let driver = Driver()
        let window = try makeHostedWindow(rootView: Host(driver: driver))
        defer { tearDownWindow(window) }
        await waitUntil(timeout: 2.0) { self.findTabBarController(in: window.rootViewController) != nil }
        let tbc = try XCTUnwrap(findTabBarController(in: window.rootViewController))
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertFalse(tbc.isTabBarHidden)
        driver.path.append("detail")
        await waitUntil(timeout: 2.0) { tbc.isTabBarHidden }
        XCTAssertTrue(tbc.isTabBarHidden)
        try await Task.sleep(for: .milliseconds(450))
        driver.path.removeLast()
        await waitUntil(timeout: 2.5) { !tbc.isTabBarHidden }
        XCTAssertFalse(tbc.isTabBarHidden)
        XCTAssertEqual(tbc.tabBar.alpha, 1.0, accuracy: 0.01)
        XCTAssertEqual(tbc.tabBarMinimizeBehavior, .onScrollDown)
    }
    func testDuoInnerLandscapeMineSecondaryReturnKeepsTopInsetAndTrailingNeutralizationSteady() async throws {
        final class Driver: ObservableObject {
            @Published var path = NavigationPath()
            @Published var searchText = ""
        }
        struct Host: View {
            @ObservedObject var driver: Driver
            @ObservedObject var holder: MineViewModelHolder
            @EnvironmentObject var deps: AppDependencies
            @FocusState var isMineSearchFocused: Bool
            var body: some View {
                TabView {
                    Tab("首页", systemImage: "house") { Text("Home") }
                    Tab("我的", systemImage: "person.crop.circle") {
                        NavigationStack(path: $driver.path) {
                            MineView(
                                holder: holder, searchText: $driver.searchText, isSearchFocused: $isMineSearchFocused,
                                hasBackButton: !driver.path.isEmpty,
                                onOpenRoute: { route in withAnimation(.smooth(duration: 0.30)) { driver.path.append(route) } }
                            )
                            .environment(\.isRootTabContent, true)
                            .adaptiveDuoFullscreenChrome(
                                isHidden: false, statusBarHidden: true, persistentOverlaysHidden: true
                            )
                            .toolbarBackground(.hidden, for: .navigationBar)
                            .navigationTitle("")
                            .navigationHistoryTitle("我的")
                            .toolbarTitleDisplayMode(.inline)
                            .navigationDestination(for: MineOverlayRoute.self) { route in
                                RootMineNavigationDestination(
                                    route: route, holder: holder, libraryStore: deps.libraryStore,
                                    sessionStore: deps.sessionStore, api: deps.api
                                )
                                .adaptiveDuoFullscreenChrome(
                                    isHidden: false, statusBarHidden: true, persistentOverlaysHidden: true
                                )
                                .navigationHistoryTitle(route.navigationDisplayTitle)
                            }
                        }
                        .coordinatesRootTabBarTransitions(
                            isDetailPresented: !driver.path.isEmpty, hidesRootTabBar: false)
                        .navigationHistoryStack(path: $driver.path, rootTitle: "我的")
                        .nativeBottomScrollEdgeBlur()
                    }
                }
                .tabViewStyle(.tabBarOnly)
                .tabBarMinimizeBehavior(.onScrollDown)
                .environment(\.isDuoUnfoldedInnerDisplay, true)
                .environment(\.isDuoFoldedCoverDisplay, false)
                .environment(\.disablesDuoVerticalBar, false)
                .environment(\.isDuoVerticalBarSupported, true)
                .adaptiveDuoFullscreenChrome(isHidden: false, statusBarHidden: true, persistentOverlaysHidden: true)
                .background {
                    StatusBarStyleBridge(
                        style: .default, isHidden: true, disablesVerticalBar: false, hidesHomeIndicator: true
                    ).frame(width: 0, height: 0).allowsHitTesting(false)
                }
            }
        }
        func findNav(in vc: UIViewController?) -> UINavigationController? {
            guard let vc else { return nil }
            if let nav = vc as? UINavigationController { return nav }
            for child in vc.children { if let found = findNav(in: child) { return found } }
            return nil
        }
        func findCollectionView(in view: UIView?) -> UICollectionView? {
            guard let view else { return nil }
            if let cv = view as? UICollectionView { return cv }
            for sub in view.subviews { if let found = findCollectionView(in: sub) { return found } }
            return nil
        }
        let deps = AppDependencies()
        let holder = MineViewModelHolder()
        holder.configure(api: deps.api, sessionStore: deps.sessionStore, accountMessageService: deps.accountMessageService)
        let driver = Driver()
        let view = Host(driver: driver, holder: holder)
            .environmentObject(deps).environmentObject(deps.sessionStore)
            .environmentObject(deps.libraryStore).environmentObject(deps.homeRecommendDiagnosticsStore)
        let window = try makeHostedWindow(rootView: view)
        defer { tearDownWindow(window) }
        await waitUntil(timeout: 2.0) { self.findTabBarController(in: window.rootViewController) != nil }
        let tbc = try XCTUnwrap(findTabBarController(in: window.rootViewController))
        tbc.selectedIndex = 1
        try await Task.sleep(for: .milliseconds(700))
        let nav = try XCTUnwrap(findNav(in: tbc.selectedViewController))
        let rootVC = try XCTUnwrap(nav.viewControllers.first)
        let cv = try XCTUnwrap(findCollectionView(in: rootVC.view))
        let baselineTopInset = cv.adjustedContentInset.top
        let baselineCellY = try XCTUnwrap(
            cv.visibleCells.sorted { $0.frame.minY < $1.frame.minY }.first.map { $0.convert($0.bounds, to: window).minY }
        )
        let baselineAdditionalRight = rootVC.additionalSafeAreaInsets.right
        XCTAssertGreaterThanOrEqual(baselineTopInset, RootFloatingFeedTitleLayout.inlineTopSafeAreaPadding)

        withAnimation(.smooth(duration: 0.30)) { driver.path.append(MineOverlayRoute.interfaceSettings) }
        try await Task.sleep(for: .milliseconds(550))
        withAnimation(.smooth(duration: 0.30)) { driver.path.removeLast() }

        for _ in 0..<14 {
            try await Task.sleep(for: .milliseconds(50))
            XCTAssertEqual(cv.adjustedContentInset.top, baselineTopInset, accuracy: 0.5)
            XCTAssertEqual(rootVC.additionalSafeAreaInsets.right, baselineAdditionalRight, accuracy: 0.5)
            if let firstCell = cv.visibleCells.sorted(by: { $0.frame.minY < $1.frame.minY }).first {
                XCTAssertEqual(firstCell.convert(firstCell.bounds, to: window).minY, baselineCellY, accuracy: 0.5)
            }
        }
    }
    private func waitUntil(timeout: TimeInterval, condition: @escaping () -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(50))
        }
    }
    private func makeHostedWindow<Content: View>(rootView: Content) throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: rootView)
        window.makeKeyAndVisible()
        return window
    }
    private func tearDownWindow(_ window: UIWindow) {
        window.isHidden = true
        window.rootViewController = nil
    }
    private func findTabBarController(in viewController: UIViewController?) -> UITabBarController? {
        guard let viewController else { return nil }
        if let tabBarController = viewController as? UITabBarController { return tabBarController }
        for child in viewController.children { if let found = findTabBarController(in: child) { return found } }
        return nil
    }
}
