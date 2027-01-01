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
        ).environmentObject(deps.libraryStore).environment(deps.libraryStore).environmentObject(deps.homeRecommendDiagnosticsStore)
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
            .environmentObject(deps.libraryStore).environment(deps.libraryStore).environmentObject(deps.homeRecommendDiagnosticsStore)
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
    func testDuoInnerLandscapeVideoDetailPushStaysPresentedAndRestoresTabBarOnReturn() async throws {
        final class Driver: ObservableObject {
            @Published var path = NavigationPath()
        }
        struct Host: View {
            @ObservedObject var driver: Driver
            var body: some View {
                TabView {
                    Tab("首页", systemImage: "house") {
                        NavigationStack(path: $driver.path) {
                            ScrollView { Text("Home Root").frame(height: 1200) }
                                .environment(\.isRootTabContent, true)
                                .adaptiveDuoFullscreenChrome(
                                    isHidden: false, statusBarHidden: true, persistentOverlaysHidden: true
                                )
                                .videoDestinations(usesTransparentNavigationBar: true, navigationBarColorScheme: .dark)
                        }
                        .coordinatesRootTabBarTransitions(
                            isDetailPresented: !driver.path.isEmpty, hidesRootTabBar: false)
                        .navigationHistoryStack(path: $driver.path, rootTitle: "首页")
                        .nativeBottomScrollEdgeBlur()
                    }
                    Tab("动态", systemImage: "sparkles") { Text("Dynamic") }
                }
                .tabViewStyle(.tabBarOnly)
                .tabBarMinimizeBehavior(.onScrollDown)
                .environment(\.isDuoUnfoldedInnerDisplay, true)
                .environment(\.isDuoFoldedCoverDisplay, false)
                .environment(\.disablesDuoVerticalBar, false)
                .environment(\.isDuoVerticalBarSupported, true)
                .adaptiveDuoFullscreenChrome(isHidden: false, statusBarHidden: true, persistentOverlaysHidden: true)
            }
        }
        func findNav(in vc: UIViewController?) -> UINavigationController? {
            guard let vc else { return nil }
            if let nav = vc as? UINavigationController { return nav }
            for child in vc.children { if let found = findNav(in: child) { return found } }
            return nil
        }

        let deps = AppDependencies()
        let driver = Driver()
        let view = Host(driver: driver)
            .environmentObject(deps).environmentObject(deps.sessionStore)
            .environmentObject(deps.libraryStore).environment(deps.libraryStore).environmentObject(deps.homeRecommendDiagnosticsStore)
        let window = try makeHostedWindow(rootView: view)
        defer { tearDownWindow(window) }
        await waitUntil(timeout: 2.0) { self.findTabBarController(in: window.rootViewController) != nil }
        let tbc = try XCTUnwrap(findTabBarController(in: window.rootViewController))
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertFalse(tbc.isTabBarHidden)
        let nav = try XCTUnwrap(findNav(in: tbc.selectedViewController))
        XCTAssertEqual(nav.viewControllers.count, 1)

        let seedVideo = RootTabView.seedVideo(bvid: "BV1GJ411x7h7")
        withAnimation(.smooth(duration: 0.30)) { driver.path.append(seedVideo) }
        await waitUntil(timeout: 2.0) { nav.viewControllers.count == 2 && tbc.isTabBarHidden }
        try await Task.sleep(for: .milliseconds(900))
        XCTAssertEqual(nav.viewControllers.count, 2, "进入视频详情页后不得立即自动退回首页")
        XCTAssertEqual(driver.path.count, 1)
        XCTAssertTrue(tbc.isTabBarHidden)

        withAnimation(.smooth(duration: 0.30)) { driver.path.removeLast() }
        await waitUntil(timeout: 2.5) { nav.viewControllers.count == 1 && !tbc.isTabBarHidden }
        XCTAssertEqual(nav.viewControllers.count, 1)
        XCTAssertFalse(tbc.isTabBarHidden, "返回首页后必须恢复右侧/底部 TabBar 可见性")
    }
    func testDuoRealRootTabViewFoldToUnfoldVideoDetailPushStaysPresentedAndRestoresTabBar() async throws {
        func findNav(in vc: UIViewController?) -> UINavigationController? {
            guard let vc else { return nil }
            if let nav = vc as? UINavigationController { return nav }
            for child in vc.children { if let found = findNav(in: child) { return found } }
            return nil
        }

        let deps = AppDependencies()
        let prevOuter = deps.libraryStore.duoOuterBarAxis
        let prevInner = deps.libraryStore.duoInnerBarAxis
        deps.libraryStore.setDuoOuterBarAxis(.vertical)
        deps.libraryStore.setDuoInnerBarAxis(.vertical)
        defer {
            deps.libraryStore.setDuoOuterBarAxis(prevOuter)
            deps.libraryStore.setDuoInnerBarAxis(prevInner)
        }

        let rootView = RootTabView()
            .nativeBottomScrollEdgeBlur()
            .environmentObject(deps)
            .environmentObject(deps.sessionStore)
            .environmentObject(deps.libraryStore).environment(deps.libraryStore)
            .environmentObject(deps.homeRecommendDiagnosticsStore)

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let fullBounds = scene.coordinateSpace.bounds
        guard AdaptiveLayoutPolicy.isDuoDisplay(
            containerSize: fullBounds.size, userInterfaceIdiom: scene.traitCollection.userInterfaceIdiom)
        else {
            throw XCTSkip("Duo fold->unfold geometry transition requires an iPhone Duo simulator")
        }
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 466, height: 678)
        window.rootViewController = UIHostingController(rootView: rootView)
        window.makeKeyAndVisible()
        defer { tearDownWindow(window) }

        await waitUntil(timeout: 3.0) { self.findTabBarController(in: window.rootViewController) != nil }
        let tbc = try XCTUnwrap(findTabBarController(in: window.rootViewController))
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertFalse(tbc.isTabBarHidden, "折叠外屏初始 TabBar 应可见")

        // 1) Push & pop a video while in folded cover geometry (466x678)
        let coverNav = try XCTUnwrap(findNav(in: tbc.selectedViewController))
        let restoredCover = await PictureInPictureRestoreCoordinator.shared.restoreHandler?(
            RootTabView.seedVideo(bvid: "BV1GJ411x7h7")
        )
        XCTAssertEqual(restoredCover, true, "外屏应成功推入视频详情页")
        await waitUntil(timeout: 2.5) { coverNav.viewControllers.count == 2 && tbc.isTabBarHidden }
        try await Task.sleep(for: .milliseconds(800))
        XCTAssertEqual(coverNav.viewControllers.count, 2, "外屏视频详情页应保持展示")
        XCTAssertTrue(tbc.isTabBarHidden)

        coverNav.popViewController(animated: true)
        await waitUntil(timeout: 2.5) { coverNav.viewControllers.count == 1 && !tbc.isTabBarHidden }
        XCTAssertEqual(coverNav.viewControllers.count, 1)
        XCTAssertFalse(tbc.isTabBarHidden, "外屏返回后应恢复 TabBar")

        // 2) Transition window geometry from folded cover (466x678) to unfolded inner landscape (fullBounds)
        window.frame = fullBounds
        window.setNeedsLayout()
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(800))

        // Switch to Dynamic tab (index 1)
        if (tbc.viewControllers?.count ?? 0) > 1 {
            tbc.selectedIndex = 1
        }
        try await Task.sleep(for: .milliseconds(600))
        let innerNav = try XCTUnwrap(findNav(in: tbc.selectedViewController))
        XCTAssertEqual(innerNav.viewControllers.count, 1)
        XCTAssertFalse(tbc.isTabBarHidden, "展开到内屏并切换动态后右侧 TabBar 应可见")

        // 3) Push video after fold->unfold transition
        let restoredInner = await PictureInPictureRestoreCoordinator.shared.restoreHandler?(
            RootTabView.seedVideo(bvid: "BV1RbCgzLEX4")
        )
        XCTAssertEqual(restoredInner, true, "展开态应成功推入视频详情页")
        await waitUntil(timeout: 2.5) { innerNav.viewControllers.count == 2 }
        try await Task.sleep(for: .milliseconds(1200))
        XCTAssertEqual(
            innerNav.viewControllers.count, 2,
            "折展切换后进入视频详情页不得自动退回 (navCount=\(innerNav.viewControllers.count), isTabBarHidden=\(tbc.isTabBarHidden))"
        )
        XCTAssertTrue(tbc.isTabBarHidden)

        innerNav.popViewController(animated: true)
        await waitUntil(timeout: 2.5) { innerNav.viewControllers.count == 1 && !tbc.isTabBarHidden }
        XCTAssertEqual(innerNav.viewControllers.count, 1)
        XCTAssertFalse(tbc.isTabBarHidden, "展开态返回后右侧 TabBar 必须恢复可见")
    }
    func testRootTabBarSelfHealsWhenDetailFlagDesyncsOnEmptyNavigationStack() async throws {
        final class Driver: ObservableObject {
            @Published var isDetailPresented = false
        }
        struct Host: View {
            @ObservedObject var driver: Driver
            var body: some View {
                TabView {
                    Tab("首页", systemImage: "house") {
                        NavigationStack {
                            Text("Home Root")
                        }
                        .coordinatesRootTabBarTransitions(
                            isDetailPresented: driver.isDetailPresented, hidesRootTabBar: false)
                    }
                    Tab("动态", systemImage: "sparkles") {
                        NavigationStack { Text("Dynamic Root") }
                    }
                }
                .tabViewStyle(.tabBarOnly)
            }
        }
        let driver = Driver()
        let window = try makeHostedWindow(rootView: Host(driver: driver))
        defer { tearDownWindow(window) }
        await waitUntil(timeout: 2.0) { self.findTabBarController(in: window.rootViewController) != nil }
        let tbc = try XCTUnwrap(findTabBarController(in: window.rootViewController))
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertFalse(tbc.isTabBarHidden)

        // Simulate a stale/aborted push where isDetailPresented flips true without a pushed view controller.
        driver.isDetailPresented = true
        await waitUntil(timeout: 1.5) { tbc.isTabBarHidden }
        // Post-push settle check must self-heal and restore TabBar visibility once stack remains at root.
        await waitUntil(timeout: 1.5) { !tbc.isTabBarHidden }
        XCTAssertFalse(tbc.isTabBarHidden, "推入中断且导航栈停留在根页时，TabBar 必须自动恢复可见")
    }
    func testFullWidthSelectionSheetMatchesContainerWidthOnRegularDisplay() async throws {
        final class Driver: ObservableObject {
            @Published var isPresented = false
        }
        struct Host: View {
            @ObservedObject var driver: Driver
            let context: AppVideoSheetContext
            var body: some View {
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .appFullWidthVideoSheet(isPresented: $driver.isPresented, context: context, kind: .mediumOrLarge) {
                        VideoDetailCompactSelectionSheet(
                            sectionTitle: "全部分P",
                            items: [
                                VideoDetailCompactSelectionItem(
                                    id: 1, displayTitle: "P1 测试分P", numberLabel: "P1",
                                    durationText: "03:00", badgeText: nil, coverURLString: nil,
                                    isSelected: true, isSelectable: true, selectVideo: nil
                                )
                            ],
                            selectItem: { _ in }
                        )
                    }
            }
        }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let bounds = scene.effectiveGeometry.coordinateSpace.bounds.size
        let context = AppVideoSheetContext(
            adaptiveMode: bounds.width > bounds.height && bounds.width >= 700 ? .twoColumnSplit : .compactStacked,
            horizontalSizeClassIsRegular: bounds.width >= 560,
            usesDuoFoldedHorizontalBounds: false,
            usesFullscreenLayout: false,
            containerWidth: bounds.width,
            containerHeight: bounds.height,
            playerBottomY: 320,
            playerCenterX: bounds.width / 2,
            videoAspectRatio: 16.0 / 9.0
        )
        let driver = Driver()
        let window = try makeHostedWindow(rootView: Host(driver: driver, context: context))
        defer { tearDownWindow(window) }
        try await Task.sleep(for: .milliseconds(250))

        driver.isPresented = true
        await waitUntil(timeout: 2.0) { window.rootViewController?.presentedViewController != nil }
        let presented = try XCTUnwrap(window.rootViewController?.presentedViewController)
        try await Task.sleep(for: .milliseconds(450))
        let presentedWidth = presented.view.bounds.width
        let containerWidth = window.bounds.width
        XCTAssertNotNil(
            presented.sheetPresentationController,
            "选集/分P弹窗必须使用系统原生 UISheetPresentationController 液态玻璃弹窗"
        )
        XCTAssertGreaterThanOrEqual(
            presentedWidth, min(containerWidth - 20, 600),
            "系统原生选集/分P液态玻璃弹窗宽度 \(presentedWidth) 不应被异常压窄（容器宽 \(containerWidth)）"
        )
    }
    func testFullWidthCommentSheetMatchesContainerWidthOnRegularDisplay() async throws {
        struct Item: Identifiable { let id = "comment-1" }
        final class Driver: ObservableObject {
            @Published var item: Item?
        }
        struct Host: View {
            @ObservedObject var driver: Driver
            var body: some View {
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .appFullWidthCommentSheet(item: $driver.item) { _ in
                        NavigationStack {
                            Text("评论列表内容")
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .appNativeSheetRootChrome(title: "评论") {
                                    driver.item = nil
                                }
                        }
                        .commentSheetPresentation()
                    }
            }
        }
        let driver = Driver()
        let window = try makeHostedWindow(rootView: Host(driver: driver))
        defer { tearDownWindow(window) }
        try await Task.sleep(for: .milliseconds(250))

        driver.item = Item()
        await waitUntil(timeout: 2.0) { window.rootViewController?.presentedViewController != nil }
        let presented = try XCTUnwrap(window.rootViewController?.presentedViewController)
        try await Task.sleep(for: .milliseconds(450))
        let presentedWidth = presented.view.bounds.width
        let containerWidth = window.bounds.width
        XCTAssertNotNil(
            presented.sheetPresentationController,
            "评论/回复弹窗必须使用系统原生 UISheetPresentationController 液态玻璃弹窗"
        )
        XCTAssertGreaterThanOrEqual(
            presentedWidth, min(containerWidth - 20, 600),
            "系统原生评论液态玻璃弹窗宽度 \(presentedWidth) 不应被异常压窄（容器宽 \(containerWidth)）"
        )
    }
    func testSplitCommentsSheetAnchorsToTrailingColumnWithNativeLiquidGlass() async throws {
        struct Item: Identifiable { let id = "split-reply-1" }
        final class Driver: ObservableObject {
            @Published var item: Item?
        }
        let sampleComment = try JSONDecoder.bili.decode(
            Comment.self,
            from: Data(
                """
                {
                  "rpid": 9001,
                  "mid": 42,
                  "like": 12,
                  "rcount": 3,
                  "ctime": 1730000000,
                  "member": {"mid": "42", "uname": "测试用户", "avatar": ""},
                  "content": {"message": "这是一条用于验证双栏评论回复弹窗文本宽度的长评论内容，应该完整贴合弹窗可用宽度进行换行，而不会在右侧留出大片空白。"}
                }
                """.utf8))
        let deps = AppDependencies()
        struct Host: View {
            @ObservedObject var driver: Driver
            let context: AppVideoSheetContext
            let sampleComment: Comment
            let deps: AppDependencies
            var body: some View {
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .appFullWidthVideoSheet(
                        item: $driver.item,
                        context: context,
                        kind: .mediumOrLarge,
                        anchorsToSplitCommentsColumn: true
                    ) { _ in
                        NavigationStack {
                            ScrollView {
                                VStack(alignment: .leading, spacing: 0) {
                                    CommentReplyRootView(comment: sampleComment)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 8)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .appNativeSheetRootChrome(title: "评论回复") {
                                driver.item = nil
                            }
                        }
                        .environmentObject(deps)
                        .environmentObject(deps.libraryStore).environment(deps.libraryStore)
                        .environmentObject(deps.sessionStore)
                    }
            }
        }
        let driver = Driver()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let sceneBounds = scene.effectiveGeometry.coordinateSpace.bounds.size
        let context = AppVideoSheetContext(
            adaptiveMode: .twoColumnSplit,
            horizontalSizeClassIsRegular: true,
            usesDuoFoldedHorizontalBounds: false,
            usesFullscreenLayout: false,
            containerWidth: max(sceneBounds.width, 951),
            containerHeight: max(sceneBounds.height, 669),
            playerBottomY: 353,
            playerCenterX: 314,
            videoAspectRatio: 16.0 / 9.0,
            splitCommentsWidth: 323
        )
        let window = try makeHostedWindow(rootView: Host(driver: driver, context: context, sampleComment: sampleComment, deps: deps))
        defer { tearDownWindow(window) }
        try await Task.sleep(for: .milliseconds(250))

        driver.item = Item()
        await waitUntil(timeout: 2.0) { window.rootViewController?.presentedViewController != nil }
        let presented = try XCTUnwrap(window.rootViewController?.presentedViewController)
        try await Task.sleep(for: .milliseconds(450))
        let sheet = try XCTUnwrap(
            presented.sheetPresentationController,
            "双栏评论/回复弹窗必须使用系统原生 UISheetPresentationController 液态玻璃弹窗"
        )
        let frameInWindow = presented.view.convert(presented.view.bounds, to: window)
        XCTAssertTrue(sheet.widthFollowsPreferredContentSizeWhenEdgeAttached)
        XCTAssertFalse(sheet.prefersPageSizing)
        XCTAssertEqual(sheet.largestUndimmedDetentIdentifier, .large)
        XCTAssertEqual(context.resolvedSplitCommentsWidth, 323, accuracy: 0.5)
        #if compiler(>=6.4)
            if #available(iOS 27.0, *) {
                XCTAssertEqual(sheet.preferredPlacement, .trailing)
            }
        #endif
        func findLabels(in view: UIView) -> [BiliInteractiveAttributedLabel] {
            var found: [BiliInteractiveAttributedLabel] = []
            if let label = view as? BiliInteractiveAttributedLabel { found.append(label) }
            for subview in view.subviews { found.append(contentsOf: findLabels(in: subview)) }
            return found
        }
        let labels = findLabels(in: presented.view)
        let bodyLabel = try XCTUnwrap(labels.first, "弹窗内应渲染评论正文标签")
        let bodyFrameInSheet = bodyLabel.convert(bodyLabel.bounds, to: presented.view)
        var chain: [String] = []
        var cursor: UIView? = bodyLabel
        while let current = cursor {
            chain.append("\(type(of: current))(\(Int(current.bounds.width))x\(Int(current.bounds.height)),saR=\(Int(current.safeAreaInsets.right)),lmR=\(Int(current.layoutMargins.right)))")
            if current === presented.view { break }
            cursor = current.superview
        }
        XCTAssertGreaterThanOrEqual(
            bodyLabel.bounds.width, frameInWindow.width - 96,
            "评论正文宽度 \(bodyLabel.bounds.width) 应充分利用弹窗宽度 \(frameInWindow.width)（safeArea=\(presented.view.safeAreaInsets), chain=\(chain.joined(separator: " -> "))）"
        )
        XCTAssertGreaterThanOrEqual(
            bodyFrameInSheet.maxX, presented.view.bounds.width - 24,
            "评论正文右边缘 \(bodyFrameInSheet.maxX) 应延伸至弹窗右侧内边距处（弹窗宽 \(presented.view.bounds.width)）"
        )
        if window.bounds.width >= 700 {
            XCTAssertLessThanOrEqual(
                frameInWindow.width, 323,
                "双栏评论弹窗宽度 \(frameInWindow.width) 不应超过右栏评论区范围（窗口宽 \(window.bounds.width)）"
            )
            XCTAssertGreaterThanOrEqual(
                frameInWindow.minX, window.bounds.width - 323,
                "双栏评论弹窗左边缘 \(frameInWindow.minX) 不应覆盖左侧视频与简介区（窗口宽 \(window.bounds.width)）"
            )
            XCTAssertGreaterThanOrEqual(
                frameInWindow.maxX, window.bounds.width - 10,
                "双栏评论弹窗右边缘 \(frameInWindow.maxX) 不应因 iPad 默认 25pt 留白向左偏移漏出底层评论（窗口宽 \(window.bounds.width)）"
            )
            XCTAssertEqual(
                frameInWindow.midX, window.bounds.width - 323.0 / 2.0, accuracy: 1.5,
                "双栏评论弹窗水平中心 \(frameInWindow.midX) 应严格对齐右栏中心"
            )
            XCTAssertGreaterThanOrEqual(
                frameInWindow.height, window.bounds.height * 0.85,
                "双栏评论弹窗高度 \(frameInWindow.height) 应填满右侧评论区高度（窗口高 \(window.bounds.height)）"
            )
        }
    }
    func testSplitRichCommentComposerFitsWithinDuoCommentsColumnWidth() async throws {
        let deps = AppDependencies()
        struct ComposerHost: View {
            @State var draft = RichCommentDraft()
            let deps: AppDependencies
            var body: some View {
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    RichCommentComposerView(
                        draft: $draft,
                        target: .dynamic,
                        api: deps.api,
                        extras: RichCommentComposerExtras(
                            currentPlaybackSeconds: { 42 },
                            captureVideoFrameJPEGData: { Data([0xFF]) }
                        ),
                        submit: { _, _, _ in },
                        horizontalPadding: 10
                    )
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .environmentObject(deps)
                .environmentObject(deps.libraryStore).environment(deps.libraryStore)
                .environmentObject(deps.sessionStore)
            }
        }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 323, height: 669)
        let host = UIHostingController(rootView: ComposerHost(deps: deps))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { tearDownWindow(window) }
        try await Task.sleep(for: .milliseconds(300))
        host.view.layoutIfNeeded()
        func findSubviews<T: UIView>(of type: T.Type, in view: UIView) -> [T] {
            var result: [T] = []
            if let typed = view as? T { result.append(typed) }
            for sub in view.subviews { result.append(contentsOf: findSubviews(of: type, in: sub)) }
            return result
        }
        let fittedSize = host.sizeThatFits(in: CGSize(width: 323, height: 669))
        XCTAssertLessThanOrEqual(
            fittedSize.width, 323.5,
            "评论输入框整体宽度 \(fittedSize.width) 不得超出 Duo 323pt 右栏宽度")
        let textView = try XCTUnwrap(
            findSubviews(of: RichCommentUIKitTextView.self, in: host.view).first,
            "应挂载评论文本输入视图")
        let textFrame = textView.convert(textView.bounds, to: host.view)
        XCTAssertGreaterThanOrEqual(
            textFrame.minX, 0,
            "评论输入框文本区（\(textFrame)）不得溢出 323pt 右栏左边界被视频窗口裁切")
        XCTAssertLessThanOrEqual(
            textFrame.maxX, 323.5,
            "评论输入框文本区（\(textFrame)）不得溢出 323pt 右栏右边界")
        let horizontalToolScroll = try XCTUnwrap(
            findSubviews(of: UIScrollView.self, in: host.view).first(where: { !($0 is UITextView) }),
            "评论输入框工具按钮栏应使用横向滚动容器")
        let scrollFrame = horizontalToolScroll.convert(horizontalToolScroll.bounds, to: host.view)
        XCTAssertGreaterThanOrEqual(scrollFrame.minX, 0)
        XCTAssertLessThanOrEqual(scrollFrame.maxX, 323.5)
    }
    func testSplitCommentsSheetInsideOuterNavigationPathDoesNotPopDetailOrCrashOnNextPush() async throws {
        struct VideoRoute: Hashable { let bvid: String }
        struct SheetItem: Identifiable {
            let id: Int
            let rootComment: Comment
        }
        final class Driver: ObservableObject {
            @Published var outerPath = NavigationPath()
            @Published var sheetItem: SheetItem?
            let threadStore = VideoDetailCommentThreadRenderStore()
        }
        let sampleComment = try JSONDecoder.bili.decode(
            Comment.self,
            from: Data(
                """
                {
                  "rpid": 9101,
                  "mid": 77,
                  "like": 5,
                  "rcount": 2,
                  "ctime": 1730000000,
                  "member": {"mid": "77", "uname": "楼中楼测试", "avatar": ""},
                  "content": {"message": "测试外层 NavigationPath 与弹窗内 [Comment] NavigationStack 隔离"}
                }
                """.utf8))
        let deps = AppDependencies()
        let splitContext = AppVideoSheetContext(
            adaptiveMode: .twoColumnSplit,
            horizontalSizeClassIsRegular: true,
            usesDuoFoldedHorizontalBounds: false,
            usesFullscreenLayout: false,
            containerWidth: 951,
            containerHeight: 669,
            playerBottomY: 353,
            playerCenterX: 314,
            videoAspectRatio: 16.0 / 9.0,
            splitCommentsWidth: 323
        )
        struct Host: View {
            @ObservedObject var driver: Driver
            let splitContext: AppVideoSheetContext
            let deps: AppDependencies
            var body: some View {
                NavigationStack(path: $driver.outerPath) {
                    Text("首页列表")
                        .navigationDestination(for: VideoRoute.self) { route in
                            Text("视频详情 \(route.bvid)")
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .appFullWidthVideoSheet(
                                    item: $driver.sheetItem,
                                    context: splitContext,
                                    kind: .mediumOrLarge,
                                    anchorsToSplitCommentsColumn: true
                                ) { item in
                                    CommentRepliesSheet(
                                        rootComment: item.rootComment,
                                        store: driver.threadStore,
                                        loadReplies: { _ in },
                                        reloadReplies: { _ in },
                                        loadMoreReplies: { _ in },
                                        loadDialog: { _, _ in },
                                        reloadDialog: { _, _ in },
                                        submitReply: { _, _, _ in }
                                    )
                                    .environmentObject(deps)
                                    .environmentObject(deps.libraryStore).environment(deps.libraryStore)
                                    .environmentObject(deps.sessionStore)
                                }
                        }
                }
                .environmentObject(deps)
                .environmentObject(deps.libraryStore).environment(deps.libraryStore)
                .environmentObject(deps.sessionStore)
            }
        }
        func findNavigationController(in vc: UIViewController?) -> UINavigationController? {
            guard let vc else { return nil }
            if let nav = vc as? UINavigationController { return nav }
            for child in vc.children {
                if let found = findNavigationController(in: child) { return found }
            }
            return nil
        }

        let driver = Driver()
        let window = try makeHostedWindow(rootView: Host(driver: driver, splitContext: splitContext, deps: deps))
        defer { tearDownWindow(window) }
        try await Task.sleep(for: .milliseconds(200))
        let outerNav = try XCTUnwrap(findNavigationController(in: window.rootViewController))

        // 1. 进入视频详情页
        driver.outerPath.append(VideoRoute(bvid: "BVTestVideo1"))
        await waitUntil(timeout: 2.0) { outerNav.viewControllers.count == 2 }
        XCTAssertEqual(driver.outerPath.count, 1)
        XCTAssertEqual(outerNav.viewControllers.count, 2)

        // 2. 唤起分栏评论回复弹窗（内部含 NavigationStack(path: $dialogPath) of [Comment]）：绝不能把外层视频详情页退栈
        driver.sheetItem = SheetItem(id: sampleComment.id, rootComment: sampleComment)
        await waitUntil(timeout: 2.0) {
            window.rootViewController?.presentedViewController != nil || outerNav.presentedViewController != nil
        }
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertEqual(driver.outerPath.count, 1, "唤起分栏评论回复弹窗不得导致外层视频详情页 NavigationPath 退栈")
        XCTAssertEqual(outerNav.viewControllers.count, 2, "唤起分栏评论回复弹窗时外层视频详情页控制器必须保留在栈顶")
        let presented = try XCTUnwrap(
            outerNav.presentedViewController ?? window.rootViewController?.presentedViewController)
        #if compiler(>=6.4)
            if #available(iOS 27.0, *) {
                XCTAssertEqual(presented.sheetPresentationController?.preferredPlacement, .trailing)
            }
        #endif

        // 3. 关闭评论弹窗，返回首页并再次点击进入新视频（或连续 push 下一个视频），绝不能触发 comparisonTypeMismatch 闪退
        driver.sheetItem = nil
        await waitUntil(timeout: 2.0) {
            window.rootViewController?.presentedViewController == nil && outerNav.presentedViewController == nil
        }
        driver.outerPath.removeLast()
        await waitUntil(timeout: 2.0) { outerNav.viewControllers.count == 1 }
        driver.outerPath.append(VideoRoute(bvid: "BVTestVideo2"))
        await waitUntil(timeout: 2.0) { outerNav.viewControllers.count == 2 }
        XCTAssertEqual(driver.outerPath.count, 1)
        XCTAssertEqual(outerNav.viewControllers.count, 2)
    }

    func testSplitPlayerSelectionSpecAdaptsHeightAndGridToItemCountAndDynamicType() {
        let duoContext = AppVideoSheetContext(
            adaptiveMode: .twoColumnSplit,
            horizontalSizeClassIsRegular: true,
            usesDuoFoldedHorizontalBounds: false,
            usesFullscreenLayout: false,
            containerWidth: 951,
            containerHeight: 669,
            playerBottomY: 353,
            playerCenterX: 314,
            videoAspectRatio: 16.0 / 9.0,
            splitCommentsWidth: 323,
            splitPlayerColumnWidth: 628
        )
        let duoShort = AppSheetSizingPolicy.splitPlayerSelectionSpec(context: duoContext, itemCount: 2)
        XCTAssertTrue(duoShort.usesTwoColumnGrid)
        XCTAssertEqual(duoShort.targetWidth, 612, accuracy: 0.5)
        XCTAssertEqual(duoShort.restingHeight, 176, accuracy: 0.5)
        XCTAssertEqual(duoShort.expandedHeight, 300, accuracy: 0.5, "2P 短列表默认收缩至 176pt，第二档不越过视频下方 300pt 以保持底边贴合")

        let duoFour = AppSheetSizingPolicy.splitPlayerSelectionSpec(context: duoContext, itemCount: 4)
        XCTAssertEqual(duoFour.restingHeight, 218, accuracy: 0.5)
        XCTAssertEqual(duoFour.expandedHeight, 300, accuracy: 0.5)

        let duoLong = AppSheetSizingPolicy.splitPlayerSelectionSpec(context: duoContext, itemCount: 24)
        XCTAssertTrue(duoLong.usesTwoColumnGrid)
        XCTAssertEqual(duoLong.restingHeight, 300, accuracy: 0.5, "长合集默认档必须停在视频正下方（<= 669 - 353 - 16）")
        XCTAssertEqual(duoLong.expandedHeight, 548, accuracy: 0.5, "长合集应开放约 82% 屏高的第二档上拉高度")

        let duoA11y = AppSheetSizingPolicy.splitPlayerSelectionSpec(
            context: duoContext,
            itemCount: 24,
            isAccessibilityDynamicType: true
        )
        XCTAssertFalse(duoA11y.usesTwoColumnGrid, "无障碍大字号下应自动回退为单列布局")

        let ipadContext = AppVideoSheetContext(
            adaptiveMode: .twoColumnSplit,
            horizontalSizeClassIsRegular: true,
            usesDuoFoldedHorizontalBounds: false,
            usesFullscreenLayout: false,
            containerWidth: 1194,
            containerHeight: 834,
            playerBottomY: 443,
            playerCenterX: 394,
            videoAspectRatio: 16.0 / 9.0,
            splitCommentsWidth: 406,
            splitPlayerColumnWidth: 788
        )
        let ipadEight = AppSheetSizingPolicy.splitPlayerSelectionSpec(context: ipadContext, itemCount: 8)
        XCTAssertEqual(ipadEight.targetWidth, 772, accuracy: 0.5)
        XCTAssertEqual(ipadEight.restingHeight, 366, accuracy: 0.5)
        XCTAssertEqual(ipadEight.expandedHeight, 462, accuracy: 0.5)

        let ipadLong = AppSheetSizingPolicy.splitPlayerSelectionSpec(context: ipadContext, itemCount: 24)
        XCTAssertEqual(ipadLong.restingHeight, 375, accuracy: 0.5)
        XCTAssertEqual(ipadLong.expandedHeight, 683, accuracy: 0.5)
    }

    func testSplitPlayerSelectionSheetAnchorsBelowPlayerInLeftColumnAndAdaptsHeight() async throws {
        struct Payload: Identifiable {
            let id = UUID()
            let items: [VideoDetailCompactSelectionItem]
        }
        final class Driver: ObservableObject {
            @Published var payload: Payload?
        }
        struct Host: View {
            @ObservedObject var driver: Driver
            let context: AppVideoSheetContext
            var body: some View {
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .appFullWidthVideoSheet(
                        item: $driver.payload,
                        context: context,
                        kind: .mediumOrLarge,
                        anchorsToSplitPlayerColumn: true,
                        splitSelectionItemCount: { $0.items.count }
                    ) { payload in
                        VideoDetailCompactSelectionSheet(
                            sectionTitle: "全部分P",
                            items: payload.items,
                            selectItem: { _ in }
                        )
                    }
            }
        }
        func makeItems(count: Int, selectedIndex: Int) -> [VideoDetailCompactSelectionItem] {
            (1...count).map { idx in
                VideoDetailCompactSelectionItem(
                    id: idx,
                    displayTitle: "第 \(idx) 集 核心内容测试",
                    numberLabel: "P\(idx)",
                    durationText: "06:15",
                    badgeText: nil,
                    coverURLString: nil,
                    isSelected: idx == selectedIndex,
                    isSelectable: true,
                    selectVideo: nil
                )
            }
        }

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let bounds = scene.effectiveGeometry.coordinateSpace.bounds.size
        let splitWidths = AdaptiveLayoutPolicy.videoDetailSplitColumnWidths(totalWidth: max(bounds.width, 951))
        let playerBottomY = (splitWidths.playerColumnWidth * 9.0 / 16.0).rounded(.down)
        let context = AppVideoSheetContext(
            adaptiveMode: .twoColumnSplit,
            horizontalSizeClassIsRegular: true,
            usesDuoFoldedHorizontalBounds: false,
            usesFullscreenLayout: false,
            containerWidth: max(bounds.width, 951),
            containerHeight: max(bounds.height, 669),
            playerBottomY: min(playerBottomY, max(bounds.height, 669) - 260),
            playerCenterX: splitWidths.playerColumnWidth / 2,
            videoAspectRatio: 16.0 / 9.0,
            splitCommentsWidth: splitWidths.contentColumnWidth,
            splitPlayerColumnWidth: splitWidths.playerColumnWidth
        )
        let driver = Driver()
        let window = try makeHostedWindow(rootView: Host(driver: driver, context: context))
        defer { tearDownWindow(window) }
        try await Task.sleep(for: .milliseconds(200))

        // 1. 短列表 (2P)：应贴合左栏底部紧凑收缩，不挡视频也不挡右栏评论
        driver.payload = Payload(items: makeItems(count: 2, selectedIndex: 1))
        await waitUntil(timeout: 2.0) { window.rootViewController?.presentedViewController != nil }
        let shortPresented = try XCTUnwrap(window.rootViewController?.presentedViewController)
        try await Task.sleep(for: .milliseconds(450))
        let shortSheet = try XCTUnwrap(shortPresented.sheetPresentationController)
        XCTAssertFalse(shortSheet.prefersPageSizing)
        XCTAssertTrue(shortSheet.widthFollowsPreferredContentSizeWhenEdgeAttached)
        #if compiler(>=6.4)
            if #available(iOS 27.0, *) {
                XCTAssertEqual(shortSheet.preferredPlacement, .leading)
            }
        #endif
        let shortFrame = shortPresented.view.convert(shortPresented.view.bounds, to: window)
        if window.bounds.width >= 700 && window.bounds.width > window.bounds.height {
            XCTAssertLessThanOrEqual(
                shortFrame.maxX, splitWidths.playerColumnWidth + 4,
                "左栏分P弹窗右缘 \(shortFrame.maxX) 不得侵入右侧评论区（左栏宽 \(splitWidths.playerColumnWidth)）"
            )
            XCTAssertLessThanOrEqual(
                shortFrame.height, 220,
                "2P 短列表弹窗高度 \(shortFrame.height) 应紧凑贴合内容（预期 ~176pt），不应留出半屏空白"
            )
            XCTAssertGreaterThanOrEqual(
                shortFrame.minY, context.playerBottomY,
                "2P 弹窗顶缘 \(shortFrame.minY) 不得遮挡上方视频画面（playerBottomY=\(context.playerBottomY)）"
            )
        }

        driver.payload = nil
        await waitUntil(timeout: 2.0) { window.rootViewController?.presentedViewController == nil }

        // 2. 长合集 (24P)：默认档停在视频正下方不遮挡画面，且具备第二档可上拉高度
        driver.payload = Payload(items: makeItems(count: 24, selectedIndex: 14))
        await waitUntil(timeout: 2.0) { window.rootViewController?.presentedViewController != nil }
        let longPresented = try XCTUnwrap(window.rootViewController?.presentedViewController)
        try await Task.sleep(for: .milliseconds(450))
        let longSheet = try XCTUnwrap(longPresented.sheetPresentationController)
        XCTAssertEqual(longSheet.detents.count, 2, "24P 长合集应具备 [视频下方默认档, 上拉展开档] 两档高度")
        let longRestFrame = longPresented.view.convert(longPresented.view.bounds, to: window)
        if window.bounds.width >= 700 && window.bounds.width > window.bounds.height {
            XCTAssertLessThanOrEqual(
                longRestFrame.maxX, splitWidths.playerColumnWidth + 4,
                "24P 左栏分P弹窗右缘 \(longRestFrame.maxX) 不得遮挡右侧评论区"
            )
            XCTAssertGreaterThanOrEqual(
                longRestFrame.minY, context.playerBottomY - 2,
                "24P 默认档顶缘 \(longRestFrame.minY) 不得遮挡上方视频画面（playerBottomY=\(context.playerBottomY)）"
            )
            XCTAssertLessThanOrEqual(
                longRestFrame.height, context.containerHeight - context.playerBottomY + 4,
                "24P 默认档高度 \(longRestFrame.height) 应收敛在视频下方区域内"
            )
            if let expandedID = longSheet.detents.first(where: { $0.identifier != longSheet.selectedDetentIdentifier })?.identifier {
                longSheet.animateChanges {
                    longSheet.selectedDetentIdentifier = expandedID
                }
                try await Task.sleep(for: .milliseconds(250))
                let longExpandedFrame = longPresented.view.convert(longPresented.view.bounds, to: window)
                XCTAssertGreaterThan(
                    longExpandedFrame.height, longRestFrame.height + 120,
                    "24P 切换至第二档后高度 \(longExpandedFrame.height) 应显著展开（默认档 \(longRestFrame.height)）"
                )
            } else {
                XCTFail("24P 长合集应能找到不同于默认档的展开档位")
            }
        }
    }

    func testRichCommentComposerLayoutPolicyAdaptsAcrossPhoneDuoOuterDuoInnerAndIPad() {
        // 1. 普通 iPhone 竖屏 (393x852 & 440x956)
        let phoneStandard = RichCommentComposerLayoutPolicy.resolve(
            containerSize: CGSize(width: 393, height: 852),
            safeAreaInsets: EdgeInsets(top: 59, leading: 0, bottom: 34, trailing: 0),
            isDuoDisplay: false
        )
        XCTAssertEqual(phoneStandard.cardWidth, 369, accuracy: 0.5)
        XCTAssertEqual(phoneStandard.leadingMargin, 12, accuracy: 0.5)
        XCTAssertEqual(phoneStandard.trailingMargin, 12, accuracy: 0.5)
        XCTAssertEqual(phoneStandard.restingEditorMinHeight, 72, accuracy: 0.5)
        XCTAssertEqual(phoneStandard.deleteButtonTrailingInset, 26, accuracy: 0.5)

        let phoneProMax = RichCommentComposerLayoutPolicy.resolve(
            containerSize: CGSize(width: 440, height: 956),
            safeAreaInsets: EdgeInsets(top: 62, leading: 0, bottom: 34, trailing: 0),
            isDuoDisplay: false
        )
        XCTAssertEqual(phoneProMax.cardWidth, 416, accuracy: 0.5)
        XCTAssertEqual(phoneProMax.leadingMargin, 12, accuracy: 0.5)
        XCTAssertEqual(phoneProMax.trailingMargin, 12, accuracy: 0.5)

        // 2. Duo 折叠外屏 (~486x852，即使存在 76pt 右侧竖栏安全区也必须对称铺满，不被挤压偏左)
        let duoOuter = RichCommentComposerLayoutPolicy.resolve(
            containerSize: CGSize(width: 486, height: 852),
            safeAreaInsets: EdgeInsets(top: 48, leading: 0, bottom: 24, trailing: 76),
            isDuoDisplay: true
        )
        XCTAssertEqual(duoOuter.cardWidth, 458, accuracy: 0.5)
        XCTAssertEqual(duoOuter.leadingMargin, 14, accuracy: 0.5)
        XCTAssertEqual(duoOuter.trailingMargin, 14, accuracy: 0.5)
        XCTAssertEqual(duoOuter.restingEditorMinHeight, 72, accuracy: 0.5)

        // 3. Duo 展开内屏横屏 (951x669)
        let duoInner = RichCommentComposerLayoutPolicy.resolve(
            containerSize: CGSize(width: 951, height: 669),
            safeAreaInsets: EdgeInsets(top: 36, leading: 0, bottom: 20, trailing: 76),
            isDuoDisplay: true
        )
        XCTAssertEqual(duoInner.cardWidth, 560, accuracy: 0.5)
        XCTAssertEqual(duoInner.leadingMargin, 195, accuracy: 0.5)
        XCTAssertEqual(duoInner.trailingMargin, 196, accuracy: 0.5)
        XCTAssertEqual(duoInner.restingEditorMinHeight, 72, accuracy: 0.5)

        // 4. iPad 竖屏 (834x1194) 与横屏 (1194x834)
        let ipadPortrait = RichCommentComposerLayoutPolicy.resolve(
            containerSize: CGSize(width: 834, height: 1194),
            isDuoDisplay: false
        )
        XCTAssertEqual(ipadPortrait.cardWidth, 560, accuracy: 0.5)
        XCTAssertEqual(ipadPortrait.leadingMargin, 137, accuracy: 0.5)

        let ipadLandscape = RichCommentComposerLayoutPolicy.resolve(
            containerSize: CGSize(width: 1194, height: 834),
            isDuoDisplay: false
        )
        XCTAssertEqual(ipadLandscape.cardWidth, 600, accuracy: 0.5)
        XCTAssertEqual(ipadLandscape.leadingMargin, 297, accuracy: 0.5)

        // 5. 普通 iPhone 紧凑横屏 (852x393，保留灵动岛硬件水平安全区并收缩编辑框初始高度)
        let phoneLandscape = RichCommentComposerLayoutPolicy.resolve(
            containerSize: CGSize(width: 852, height: 393),
            safeAreaInsets: EdgeInsets(top: 0, leading: 59, bottom: 21, trailing: 59),
            isDuoDisplay: false
        )
        XCTAssertEqual(phoneLandscape.cardWidth, 560, accuracy: 0.5)
        XCTAssertEqual(phoneLandscape.restingEditorMinHeight, 54, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(phoneLandscape.leadingMargin, 59)
    }

    func testRichCommentComposerFiltersAutoFillMenuAndUnifiesSizeAcrossAllCommentAndReplyEntries() async throws {
        // 1. 验证 AutoFill 气泡菜单项被过滤，同时正常粘贴等操作保留
        var sampleDraft = RichCommentDraft()
        let coordinator = RichCommentTextView.Coordinator(
            draft: Binding(get: { sampleDraft }, set: { sampleDraft = $0 }),
            onFocusChange: { _ in },
            onHeightChange: { _ in }
        )
        let dummyTextView = RichCommentUIKitTextView()
        let autoFillMenu = UIMenu(title: "AutoFill", identifier: .autoFill, children: [
            UIAction(title: "Contacts") { _ in }
        ])
        let onlyAutoFillResult = coordinator.textView(
            dummyTextView,
            editMenuForTextIn: NSRange(location: 0, length: 0),
            suggestedActions: [autoFillMenu]
        )
        XCTAssertNil(onlyAutoFillResult, "仅含 AutoFill 项时应直接抑制气泡弹出，避免遮挡评论输入顶栏")

        let pasteAction = UIAction(title: "粘贴") { _ in }
        let mixedResult = coordinator.textView(
            dummyTextView,
            editMenuForTextIn: NSRange(location: 0, length: 0),
            suggestedActions: [pasteAction, autoFillMenu]
        )
        XCTAssertEqual(mixedResult?.children.count, 1, "保留粘贴等常规编辑操作并剔除 AutoFill 菜单")

        // 2. 验证 ① 点发评论、② 主页点评论回复、③ 查看回复 Sheet 内点回复 三处入口弹出的输入舱宽高完全一致且不再缩成 227pt 小块
        let deps = AppDependencies()
        let sampleComment = try JSONDecoder().decode(
            Comment.self,
            from: Data(
                #"{"rpid":8801,"oid":1,"type":1,"mid":99,"root":0,"parent":0,"count":2,"rcount":2,"ctime":1700000000,"like":12,"member":{"mid":"99","uname":"Von曼施坦因","avatar":""},"content":{"message":"本人就是西澳大学毕业的\n这只短尾矮袋鼠太可爱了"}}"#
                    .utf8
            )
        )
        let replyTarget = DynamicCommentComposerTarget.reply(root: sampleComment, parent: sampleComment)
        XCTAssertEqual(replyTarget.previewText, "本人就是西澳大学毕业的 这只短尾矮袋鼠太可爱了")

        struct SheetItem: Identifiable { let id = "replies-sheet" }
        final class Driver: ObservableObject {
            @Published var mainComposerTarget: DynamicCommentComposerTarget?
            @Published var repliesSheetItem: SheetItem?
            @Published var sheetComposerTarget: DynamicCommentComposerTarget?
            let drafts = RichCommentDraftStore()
            let splitOverlay = VideoDetailSplitColumnOverlayController()
        }
        struct Host: View {
            @ObservedObject var driver: Driver
            let splitContext: AppVideoSheetContext
            let deps: AppDependencies
            var body: some View {
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background {
                        RichCommentComposerPresenter(
                            target: $driver.mainComposerTarget,
                            draft: { driver.drafts.binding(for: $0) },
                            api: deps.api,
                            horizontalPadding: 16,
                            extras: RichCommentComposerExtras(
                                currentPlaybackSeconds: { 18 },
                                captureVideoFrameJPEGData: { Data([0xFF]) }
                            ),
                            submit: { _, _, _ in }
                        )
                        .environment(\.videoDetailSplitColumnOverlay, driver.splitOverlay)
                        .allowsHitTesting(false)
                    }
                    .appFullWidthVideoSheet(
                        item: $driver.repliesSheetItem,
                        context: splitContext,
                        kind: .mediumOrLarge,
                        anchorsToSplitCommentsColumn: true
                    ) { _ in
                        Color.clear
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background {
                                RichCommentComposerPresenter(
                                    target: $driver.sheetComposerTarget,
                                    draft: { driver.drafts.binding(for: $0) },
                                    api: deps.api,
                                    horizontalPadding: 28,
                                    extras: RichCommentComposerExtras(currentPlaybackSeconds: { 18 }),
                                    submit: { _, _, _ in }
                                )
                                .allowsHitTesting(false)
                            }
                    }
            }
        }
        func findTextViews(in view: UIView) -> [RichCommentUIKitTextView] {
            var found: [RichCommentUIKitTextView] = []
            if let tv = view as? RichCommentUIKitTextView { found.append(tv) }
            for sub in view.subviews { found.append(contentsOf: findTextViews(in: sub)) }
            return found
        }
        func topPresentedController(from root: UIViewController?) -> UIViewController? {
            var current = root
            while let next = current?.presentedViewController { current = next }
            return current === root ? nil : current
        }

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let bounds = scene.effectiveGeometry.coordinateSpace.bounds.size
        let splitWidths = AdaptiveLayoutPolicy.videoDetailSplitColumnWidths(totalWidth: max(bounds.width, 951))
        let splitContext = AppVideoSheetContext(
            adaptiveMode: .twoColumnSplit,
            horizontalSizeClassIsRegular: true,
            usesDuoFoldedHorizontalBounds: false,
            usesFullscreenLayout: false,
            containerWidth: max(bounds.width, 951),
            containerHeight: max(bounds.height, 669),
            playerBottomY: 353,
            playerCenterX: splitWidths.playerColumnWidth / 2,
            videoAspectRatio: 16.0 / 9.0,
            splitCommentsWidth: splitWidths.contentColumnWidth,
            splitPlayerColumnWidth: splitWidths.playerColumnWidth
        )
        let driver = Driver()
        driver.splitOverlay.setSplitColumnMode(true)
        let window = try makeHostedWindow(rootView: Host(driver: driver, splitContext: splitContext, deps: deps))
        defer { tearDownWindow(window) }
        try await Task.sleep(for: .milliseconds(200))

        // 入口 ①：主页点击发评论 (.dynamic)
        driver.mainComposerTarget = .dynamic
        await waitUntil(timeout: 2.0) { topPresentedController(from: window.rootViewController) != nil }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(driver.splitOverlay.hasActiveModalCommentComposer, "唤起评论输入舱时应通知分栏容器隐藏底层工具栏")
        let presentedNew = try XCTUnwrap(topPresentedController(from: window.rootViewController))
        presentedNew.view.layoutIfNeeded()
        let newEditor = try XCTUnwrap(findTextViews(in: presentedNew.view).first)
        let newEditorFrame = newEditor.convert(newEditor.bounds, to: window)

        // 入口 ②：主页直接点击某条评论进行回复 (replyTarget)
        driver.mainComposerTarget = replyTarget
        try await Task.sleep(for: .milliseconds(300))
        presentedNew.view.layoutIfNeeded()
        let mainReplyEditor = try XCTUnwrap(findTextViews(in: presentedNew.view).first)
        let mainReplyEditorFrame = mainReplyEditor.convert(mainReplyEditor.bounds, to: window)

        XCTAssertEqual(
            newEditorFrame.width, mainReplyEditorFrame.width, accuracy: 1.0,
            "主页发评论 (\(newEditorFrame.width)) 与主页点评论回复 (\(mainReplyEditorFrame.width)) 宽度必须一致"
        )
        XCTAssertEqual(
            newEditorFrame.height, mainReplyEditorFrame.height, accuracy: 1.0,
            "主页发评论 (\(newEditorFrame.height)) 与主页点评论回复 (\(mainReplyEditorFrame.height)) 初始高度必须一致"
        )
        XCTAssertGreaterThanOrEqual(newEditorFrame.height, 70, "评论编辑框初始高度应达到 3 行 (~72pt)，不再是 44pt 单行")
        if window.bounds.width >= 700 {
            XCTAssertGreaterThanOrEqual(
                newEditorFrame.width, 480,
                "Duo/iPad 横屏下评论编辑区宽度 (\(newEditorFrame.width)) 应扩展至可读宽度，不再被压成 ~199pt 小盒"
            )
        }

        driver.mainComposerTarget = nil
        await waitUntil(timeout: 2.0) { topPresentedController(from: window.rootViewController) == nil }
        XCTAssertFalse(driver.splitOverlay.hasActiveModalCommentComposer)

        // 入口 ③：打开右侧 311pt「查看回复」Sheet 后在弹窗内部点击回复
        driver.repliesSheetItem = SheetItem()
        await waitUntil(timeout: 2.0) { window.rootViewController?.presentedViewController != nil }
        try await Task.sleep(for: .milliseconds(350))
        let repliesSheetVC = try XCTUnwrap(window.rootViewController?.presentedViewController)

        driver.sheetComposerTarget = replyTarget
        await waitUntil(timeout: 2.0) { repliesSheetVC.presentedViewController != nil }
        try await Task.sleep(for: .milliseconds(300))
        let sheetComposerVC = try XCTUnwrap(repliesSheetVC.presentedViewController)
        sheetComposerVC.view.layoutIfNeeded()
        let sheetReplyEditor = try XCTUnwrap(findTextViews(in: sheetComposerVC.view).first)
        let sheetReplyEditorFrame = sheetReplyEditor.convert(sheetReplyEditor.bounds, to: window)

        XCTAssertEqual(
            sheetReplyEditorFrame.width, mainReplyEditorFrame.width, accuracy: 1.0,
            "查看回复弹窗内点回复 (\(sheetReplyEditorFrame.width)) 与主页点评论回复 (\(mainReplyEditorFrame.width)) 宽度必须 100% 一致"
        )
        XCTAssertEqual(
            sheetReplyEditorFrame.height, mainReplyEditorFrame.height, accuracy: 1.0,
            "查看回复弹窗内点回复 (\(sheetReplyEditorFrame.height)) 与主页点评论回复 (\(mainReplyEditorFrame.height)) 高度必须 100% 一致"
        )
    }

    func testStackedBelowVideoSheetsStayBelowTop16x9PlayerOnDuoOuterDuoInnerPortraitAndIPadPortrait() async throws {
        struct FormFactorCase {
            let label: String
            let size: CGSize
            let safeTop: CGFloat
            let safeBottom: CGFloat
            let isRegular: Bool
            let isDuo: Bool
        }
        let cases: [FormFactorCase] = [
            FormFactorCase(
                label: "Duo 外屏 (466x678)",
                size: CGSize(width: 466, height: 678),
                safeTop: 0,
                safeBottom: 21,
                isRegular: false,
                isDuo: true
            ),
            FormFactorCase(
                label: "Duo 内屏竖屏 (669x951)",
                size: CGSize(width: 669, height: 951),
                safeTop: 0,
                safeBottom: 0,
                isRegular: true,
                isDuo: true
            ),
            FormFactorCase(
                label: "iPad 竖屏 (834x1194)",
                size: CGSize(width: 834, height: 1194),
                safeTop: 24,
                safeBottom: 20,
                isRegular: true,
                isDuo: false
            ),
        ]

        // 1. 策略数值校验：三种形态下分P（短/长列表）与评论/评论回复均具备双档且最高不超过 belowVideoHeight
        for item in cases {
            let playerHeight = VideoDetailShellLayout.standardPlayerHeight(forWidth: item.size.width)
            let playerBottomY = item.safeTop + playerHeight
            let context = AppVideoSheetContext(
                adaptiveMode: .compactStacked,
                horizontalSizeClassIsRegular: item.isRegular,
                usesDuoFoldedHorizontalBounds: false,
                usesFullscreenLayout: false,
                containerWidth: item.size.width,
                containerHeight: item.size.height,
                playerBottomY: playerBottomY,
                playerCenterX: item.size.width / 2,
                videoAspectRatio: 16.0 / 9.0,
                bottomSafeAreaInset: item.safeBottom,
                isDuoDisplay: item.isDuo
            )
            let expectedGap: CGFloat =
                if item.isRegular {
                    AppSheetSizingPolicy.regularFloatingBelowVideoGap
                } else if item.isDuo {
                    AppSheetSizingPolicy.duoOuterFloatingBelowVideoGap
                } else {
                    AppSheetSizingPolicy.belowVideoGap
                }
            let belowHeight = try XCTUnwrap(context.belowVideoDetentHeight, "\(item.label) 应解析出 belowVideoDetentHeight")
            XCTAssertEqual(
                belowHeight,
                (item.size.height - playerBottomY - expectedGap).rounded(.down),
                "\(item.label) belowVideoHeight 应紧贴 16:9 播放器下方且不被底层页面 bottomBar safeArea 拉大空隙"
            )

            let shortEpisodeSpec = AppSheetSizingPolicy.stackedBelowVideoSheetSpec(
                kind: .mediumOrLarge,
                belowVideoHeight: belowHeight,
                selectionItemCount: 2
            )
            XCTAssertEqual(shortEpisodeSpec.detents.count, 2, "\(item.label) 2P 分P弹窗必须提供两档高度防止居中浮空")
            XCTAssertLessThan(shortEpisodeSpec.initialHeight, shortEpisodeSpec.maxHeight, "\(item.label) 2P 初始应紧凑贴底")
            XCTAssertEqual(shortEpisodeSpec.maxHeight, belowHeight)

            let longEpisodeSpec = AppSheetSizingPolicy.stackedBelowVideoSheetSpec(
                kind: .mediumOrLarge,
                belowVideoHeight: belowHeight,
                selectionItemCount: 16
            )
            XCTAssertEqual(longEpisodeSpec.detents.count, 2, "\(item.label) 16P 分P弹窗必须提供两档高度防止居中浮空")
            XCTAssertEqual(longEpisodeSpec.initialHeight, belowHeight)
            XCTAssertEqual(longEpisodeSpec.maxHeight, belowHeight)

            let commentSpec = AppSheetSizingPolicy.stackedBelowVideoSheetSpec(
                kind: .mediumOrLarge,
                belowVideoHeight: belowHeight
            )
            XCTAssertEqual(commentSpec.detents.count, 2, "\(item.label) 评论/评论回复弹窗必须提供两档高度防止居中浮空")
            XCTAssertEqual(commentSpec.initialHeight, belowHeight)
            XCTAssertEqual(commentSpec.maxHeight, belowHeight)
        }

        // 评论/回复输入弹窗在 Duo 外屏软键盘升起时自动压缩最大编辑高度，避免上越 16:9 视频底边
        let duoOuterComposer = RichCommentComposerLayoutPolicy.resolve(
            containerSize: CGSize(width: 466, height: 678),
            isDuoDisplay: true,
            availableAboveKeyboardHeight: 408,
            minimumTopY: 262 + 8
        )
        XCTAssertLessThanOrEqual(duoOuterComposer.maxEditorHeight, 56)
        XCTAssertLessThanOrEqual(duoOuterComposer.restingEditorMinHeight, duoOuterComposer.maxEditorHeight)

        // 2. 真实 UIWindow + UISheetPresentationController 实测坐标：顶缘 minY >= playerBottomY，底缘贴底不浮空
        struct EpisodePayload: Identifiable {
            let id = UUID()
            let items: [VideoDetailCompactSelectionItem]
        }
        struct CommentPayload: Identifiable {
            let id = UUID()
        }
        final class Driver: ObservableObject {
            @Published var context: AppVideoSheetContext
            @Published var episodePayload: EpisodePayload?
            @Published var commentPayload: CommentPayload?
            @Published var dialogPath: [Int] = []
            init(context: AppVideoSheetContext) { self.context = context }
        }
        struct Host: View {
            @ObservedObject var driver: Driver
            var body: some View {
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .appFullWidthVideoSheet(
                        item: $driver.episodePayload,
                        context: driver.context,
                        kind: .mediumOrLarge,
                        anchorsToSplitPlayerColumn: true,
                        splitSelectionItemCount: { $0.items.count }
                    ) { payload in
                        VideoDetailCompactSelectionSheet(
                            sectionTitle: "全部分P",
                            items: payload.items,
                            selectItem: { _ in }
                        )
                    }
                    .appFullWidthVideoSheet(
                        item: $driver.commentPayload,
                        context: driver.context,
                        kind: .mediumOrLarge,
                        anchorsToSplitCommentsColumn: true
                    ) { _ in
                        CommentThreadNavigationContainer(
                            path: $driver.dialogPath,
                            onDismiss: { driver.commentPayload = nil },
                            onRefreshRoot: {},
                            onRefreshDestination: { _ in },
                            rootContent: {
                                ScrollView {
                                    VStack(alignment: .leading, spacing: 12) {
                                        ForEach(0..<12, id: \.self) { idx in
                                            Text("评论回复测试内容行 #\(idx + 1)")
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                                .padding(.horizontal, 16)
                                        }
                                    }
                                    .padding(.vertical, 12)
                                }
                            },
                            destinationContent: { dialogID in
                                ScrollView {
                                    VStack(alignment: .leading, spacing: 12) {
                                        ForEach(0..<12, id: \.self) { idx in
                                            Text("查看对话 #\(dialogID) 测试内容行 #\(idx + 1)")
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                                .padding(.horizontal, 16)
                                        }
                                    }
                                    .padding(.vertical, 12)
                                }
                            }
                        )
                    }
            }
        }
        let makeItems: (Int) -> [VideoDetailCompactSelectionItem] = { count in
            (1...count).map { index in
                VideoDetailCompactSelectionItem(
                    id: index,
                    displayTitle: "第 \(index) 集：竖屏不挡 16:9 视频测试",
                    numberLabel: "P\(index)",
                    durationText: "08:20",
                    badgeText: nil,
                    coverURLString: nil,
                    isSelected: index == 1,
                    isSelectable: true,
                    selectVideo: nil
                )
            }
        }

        let connectedWindowScenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = try XCTUnwrap(
            connectedWindowScenes.first { $0.activationState == .foregroundActive }
                ?? connectedWindowScenes.first
        )
        let initialContext = AppVideoSheetContext.defaultCompact
        let driver = Driver(context: initialContext)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: Host(driver: driver))
        window.makeKeyAndVisible()
        defer { tearDownWindow(window) }

        for item in cases {
            window.frame = CGRect(origin: .zero, size: item.size)
            // Duo 折叠外屏 (466x678) 真实物理场景在 iOS 27.1 下报告 verticalSizeClass == .compact
            if item.isDuo && !item.isRegular {
                window.traitOverrides.verticalSizeClass = .compact
            } else {
                window.traitOverrides.verticalSizeClass = .regular
            }
            window.setNeedsLayout()
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(200))

            let actualSize = window.bounds.size
            let playerBottomY = item.safeTop + VideoDetailShellLayout.standardPlayerHeight(forWidth: actualSize.width)
            driver.context = AppVideoSheetContext(
                adaptiveMode: .compactStacked,
                horizontalSizeClassIsRegular: item.isRegular,
                usesDuoFoldedHorizontalBounds: false,
                usesFullscreenLayout: false,
                containerWidth: actualSize.width,
                containerHeight: actualSize.height,
                playerBottomY: playerBottomY,
                playerCenterX: actualSize.width / 2,
                videoAspectRatio: 16.0 / 9.0,
                bottomSafeAreaInset: max(item.safeBottom, window.safeAreaInsets.bottom),
                isDuoDisplay: item.isDuo
            )
            try await Task.sleep(for: .milliseconds(100))

            // A) 分P 弹窗 (12P)
            driver.episodePayload = EpisodePayload(items: makeItems(12))
            await waitUntil(timeout: 2.0) { window.rootViewController?.presentedViewController != nil }
            let episodeVC = try XCTUnwrap(window.rootViewController?.presentedViewController)
            try await Task.sleep(for: .milliseconds(450))
            let episodeFrame = episodeVC.view.convert(episodeVC.view.bounds, to: window)
            XCTAssertGreaterThanOrEqual(
                episodeFrame.minY,
                playerBottomY - 1,
                "\(item.label) 分P弹窗顶缘 \(episodeFrame.minY) 不得覆盖顶部 16:9 视频区域（playerBottomY=\(playerBottomY)）"
            )
            XCTAssertGreaterThanOrEqual(
                episodeFrame.maxY,
                actualSize.height - 40,
                "\(item.label) 分P弹窗底缘 \(episodeFrame.maxY) 必须贴合屏幕底部而非垂直居中浮空（屏幕高 \(actualSize.height)）"
            )

            driver.episodePayload = nil
            await waitUntil(timeout: 2.0) { window.rootViewController?.presentedViewController == nil }

            // B) 评论回复弹窗（根页「评论回复」+ 推入二级页「查看对话」+ 遍历全部档位尝试上拉展开）
            driver.dialogPath = []
            driver.commentPayload = CommentPayload()
            await waitUntil(timeout: 2.0) { window.rootViewController?.presentedViewController != nil }
            let commentVC = try XCTUnwrap(window.rootViewController?.presentedViewController)
            try await Task.sleep(for: .milliseconds(450))
            let commentSheet = try XCTUnwrap(commentVC.sheetPresentationController)
            XCTAssertFalse(
                commentSheet.detents.contains { $0.identifier == .large },
                "\(item.label) 评论回复弹窗不得包含 .large 全屏档位"
            )
            let commentFrame = commentVC.view.convert(commentVC.view.bounds, to: window)
            XCTAssertGreaterThanOrEqual(
                commentFrame.minY,
                playerBottomY - 1,
                "\(item.label) 评论回复弹窗顶缘 \(commentFrame.minY) 不得覆盖顶部 16:9 视频区域（playerBottomY=\(playerBottomY)）"
            )
            XCTAssertLessThanOrEqual(
                commentFrame.minY - playerBottomY,
                22,
                "\(item.label) 评论回复弹窗顶缘 \(commentFrame.minY) 距视频底边 \(playerBottomY) 的间隙不得过大（实测 \(commentFrame.minY - playerBottomY)pt）"
            )
            XCTAssertGreaterThanOrEqual(
                commentFrame.maxY,
                actualSize.height - 40,
                "\(item.label) 评论回复弹窗底缘 \(commentFrame.maxY) 必须贴合屏幕底部而非垂直居中浮空（屏幕高 \(actualSize.height)）"
            )

            // 推入二级页「查看对话」（复现 NavigationStack push 后档位是否被重置为 .large 全屏）
            driver.dialogPath = [101]
            try await Task.sleep(for: .milliseconds(450))
            XCTAssertFalse(
                commentSheet.detents.contains { $0.identifier == .large },
                "\(item.label) 推入「查看对话」后弹窗仍不得出现 .large 全屏档位"
            )
            for detent in commentSheet.detents {
                commentSheet.animateChanges {
                    commentSheet.selectedDetentIdentifier = detent.identifier
                }
                try await Task.sleep(for: .milliseconds(220))
                let expandedDialogFrame = commentVC.view.convert(commentVC.view.bounds, to: window)
                XCTAssertGreaterThanOrEqual(
                    expandedDialogFrame.minY,
                    playerBottomY - 1,
                    "\(item.label) 查看对话切换至最高档位 (\(detent.identifier.rawValue)) 后顶缘 \(expandedDialogFrame.minY) 仍不得覆盖顶部 16:9 视频区域（playerBottomY=\(playerBottomY)）"
                )
            }

            driver.commentPayload = nil
            driver.dialogPath = []
            await waitUntil(timeout: 2.0) { window.rootViewController?.presentedViewController == nil }
        }
    }

    func testLiveRoomPushStaysPresentedWithoutAutoReturnAcrossDuoFoldAndUnfold() async throws {
        func findNav(in vc: UIViewController?) -> UINavigationController? {
            guard let vc else { return nil }
            if let nav = vc as? UINavigationController { return nav }
            for child in vc.children { if let found = findNav(in: child) { return found } }
            return nil
        }
        func countSplitViewControllers(in vc: UIViewController?) -> Int {
            guard let vc else { return 0 }
            let own = (vc is UISplitViewController) ? 1 : 0
            return own + vc.children.reduce(0) { $0 + countSplitViewControllers(in: $1) }
        }

        let deps = AppDependencies()
        let rootView = RootTabView()
            .nativeBottomScrollEdgeBlur()
            .environmentObject(deps)
            .environmentObject(deps.sessionStore)
            .environmentObject(deps.libraryStore).environment(deps.libraryStore)
            .environmentObject(deps.homeRecommendDiagnosticsStore)

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let fullBounds = scene.coordinateSpace.bounds
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 466, height: 678)
        window.rootViewController = UIHostingController(rootView: rootView)
        window.makeKeyAndVisible()
        defer { tearDownWindow(window) }

        await waitUntil(timeout: 3.0) { self.findTabBarController(in: window.rootViewController) != nil }
        let tbc = try XCTUnwrap(findTabBarController(in: window.rootViewController))
        try await Task.sleep(for: .milliseconds(600))

        // 1) 在折叠外屏推入直播间：不得自动退回，且层级中不得出现 UISplitViewController
        let coverNav = try XCTUnwrap(findNav(in: tbc.selectedViewController))
        let pushedCover = await PictureInPictureRestoreCoordinator.shared.restoreLiveRoomHandler?(
            RootTabView.seedLiveRoom(roomID: 21452505)
        )
        XCTAssertEqual(pushedCover, true, "折叠外屏应成功推入直播间")
        await waitUntil(timeout: 2.5) { coverNav.viewControllers.count == 2 && tbc.isTabBarHidden }
        try await Task.sleep(for: .milliseconds(900))
        XCTAssertEqual(coverNav.viewControllers.count, 2, "外屏进入直播间后必须稳定保持展示，不得自动返回")
        XCTAssertEqual(countSplitViewControllers(in: window.rootViewController), 0, "直播间推入不得引入 UISplitViewController")

        coverNav.popViewController(animated: true)
        await waitUntil(timeout: 2.5) { coverNav.viewControllers.count == 1 && !tbc.isTabBarHidden }
        XCTAssertEqual(coverNav.viewControllers.count, 1)

        // 2) 切换到展开内屏（regular 宽度）再推入直播间：依然稳定留在直播间，不发生 inspector 分栏退栈
        window.frame = fullBounds
        window.setNeedsLayout()
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(700))

        let innerNav = try XCTUnwrap(findNav(in: tbc.selectedViewController))
        let pushedInner = await PictureInPictureRestoreCoordinator.shared.restoreLiveRoomHandler?(
            RootTabView.seedLiveRoom(roomID: 22637261)
        )
        XCTAssertEqual(pushedInner, true, "展开内屏应成功推入直播间")
        await waitUntil(timeout: 2.5) { innerNav.viewControllers.count == 2 && tbc.isTabBarHidden }
        try await Task.sleep(for: .milliseconds(1100))
        XCTAssertEqual(
            innerNav.viewControllers.count,
            2,
            "展开内屏进入直播间后必须保持展示，不得自动退回 (navCount=\(innerNav.viewControllers.count))"
        )
        XCTAssertEqual(countSplitViewControllers(in: window.rootViewController), 0, "展开内屏直播间不得嵌套 UISplitViewController")
        XCTAssertTrue(tbc.isTabBarHidden)

        innerNav.popViewController(animated: true)
        await waitUntil(timeout: 2.5) { innerNav.viewControllers.count == 1 && !tbc.isTabBarHidden }
        XCTAssertEqual(innerNav.viewControllers.count, 1)
        XCTAssertFalse(tbc.isTabBarHidden)
    }
    func testSplitColumnSheetCenterXAlignsTrailingCommentsAndLeadingPlayerSheetsOnIPadAndDuo() async throws {
        // 1) 几何公式校验：iPad Pro 13 寸 (1376x1032, 左栏 956 / 右栏 420)
        let ipad13Bounds = CGRect(x: 0, y: 0, width: 1376, height: 1032)
        let ipadTrailingMidX = try XCTUnwrap(
            AppSheetSizingPolicy.splitColumnSheetCenterX(
                containerBounds: ipad13Bounds,
                columnWidth: 420,
                presentedWidth: 408,
                isLeading: false
            )
        )
        XCTAssertEqual(ipadTrailingMidX, 1166.0, accuracy: 0.01)
        XCTAssertEqual(ipadTrailingMidX - 204, 962.0, accuracy: 0.01, "左边缘应在 956pt 分割线右侧 6pt，不压视频")
        XCTAssertEqual(ipadTrailingMidX + 204, 1370.0, accuracy: 0.01, "右边缘应距屏幕右边缘 6pt，不露出底层评论")

        let ipadLeadingMidX = try XCTUnwrap(
            AppSheetSizingPolicy.splitColumnSheetCenterX(
                containerBounds: ipad13Bounds,
                columnWidth: 956,
                presentedWidth: 940,
                isLeading: true
            )
        )
        XCTAssertEqual(ipadLeadingMidX, 478.0, accuracy: 0.01)
        XCTAssertEqual(ipadLeadingMidX - 470, 8.0, accuracy: 0.01)
        XCTAssertEqual(ipadLeadingMidX + 470, 948.0, accuracy: 0.01, "左栏选集弹窗右边缘不得越过 956pt 分割线")

        // 2) 带右侧竖向导航条安全区的锚点视图优先对齐
        let anchoredDuoMidX = try XCTUnwrap(
            AppSheetSizingPolicy.splitColumnSheetCenterX(
                containerBounds: CGRect(x: 0, y: 0, width: 951, height: 669),
                columnWidth: 300,
                presentedWidth: 288,
                isLeading: false,
                anchorFrameInContainer: CGRect(x: 576, y: 0, width: 300, height: 669)
            )
        )
        XCTAssertEqual(anchoredDuoMidX, 726.0, accuracy: 0.01)

        // 3) 真实窗口呈现校验（覆盖当前运行的 iPad Pro 13 寸或 Duo 展开横屏）
        struct ReplyItem: Identifiable { let id = "ipad-split-reply" }
        final class Driver: ObservableObject {
            @Published var replyItem: ReplyItem?
            @Published var showEpisodes = false
        }
        struct Host: View {
            @ObservedObject var driver: Driver
            let context: AppVideoSheetContext
            var body: some View {
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .appFullWidthVideoSheet(
                        item: $driver.replyItem,
                        context: context,
                        kind: .mediumOrLarge,
                        anchorsToSplitCommentsColumn: true
                    ) { _ in
                        NavigationStack {
                            Text("评论回复测试")
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .appNativeSheetRootChrome(title: "评论回复") {
                                    driver.replyItem = nil
                                }
                        }
                    }
                    .appFullWidthVideoSheet(
                        isPresented: $driver.showEpisodes,
                        context: context,
                        kind: .mediumOrLarge,
                        anchorsToSplitPlayerColumn: true,
                        splitSelectionItemCount: 6
                    ) {
                        NavigationStack {
                            Text("分P测试")
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .appNativeSheetRootChrome(title: "选集") {
                                    driver.showEpisodes = false
                                }
                        }
                    }
            }
        }

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let bounds = scene.effectiveGeometry.coordinateSpace.bounds.size
        guard bounds.width >= 700, bounds.width > bounds.height else { return }
        let split = AdaptiveLayoutPolicy.videoDetailSplitColumnWidths(totalWidth: bounds.width)
        let context = AppVideoSheetContext(
            adaptiveMode: .twoColumnSplit,
            horizontalSizeClassIsRegular: true,
            usesDuoFoldedHorizontalBounds: false,
            usesFullscreenLayout: false,
            containerWidth: bounds.width,
            containerHeight: bounds.height,
            playerBottomY: (split.playerColumnWidth * 9 / 16).rounded(),
            playerCenterX: split.playerColumnWidth / 2,
            videoAspectRatio: 16.0 / 9.0,
            splitCommentsWidth: split.contentColumnWidth,
            splitPlayerColumnWidth: split.playerColumnWidth
        )
        let driver = Driver()
        let window = try makeHostedWindow(rootView: Host(driver: driver, context: context))
        defer { tearDownWindow(window) }
        try await Task.sleep(for: .milliseconds(250))

        driver.replyItem = ReplyItem()
        await waitUntil(timeout: 2.0) { window.rootViewController?.presentedViewController != nil }
        let replyPresented = try XCTUnwrap(window.rootViewController?.presentedViewController)
        try await Task.sleep(for: .milliseconds(450))
        let replyFrame = replyPresented.view.convert(replyPresented.view.bounds, to: window)
        let dividerX = split.playerColumnWidth
        XCTAssertGreaterThanOrEqual(replyFrame.minX, dividerX + 4, "右栏评论弹窗左边缘 \(replyFrame.minX) 不得侵入左栏视频区 \(dividerX)")
        XCTAssertGreaterThanOrEqual(replyFrame.maxX, bounds.width - 10, "右栏评论弹窗右边缘 \(replyFrame.maxX) 不得向左偏移漏出底层评论")
        XCTAssertEqual(replyFrame.midX, dividerX + split.contentColumnWidth / 2, accuracy: 1.5)

        driver.replyItem = nil
        await waitUntil(timeout: 2.0) { window.rootViewController?.presentedViewController == nil }

        driver.showEpisodes = true
        await waitUntil(timeout: 2.0) { window.rootViewController?.presentedViewController != nil }
        let episodePresented = try XCTUnwrap(window.rootViewController?.presentedViewController)
        try await Task.sleep(for: .milliseconds(450))
        let episodeFrame = episodePresented.view.convert(episodePresented.view.bounds, to: window)
        XCTAssertGreaterThanOrEqual(episodeFrame.minX, 4)
        XCTAssertLessThanOrEqual(episodeFrame.maxX, dividerX - 4, "左栏选集弹窗右边缘 \(episodeFrame.maxX) 不得越过分割线 \(dividerX)")
        XCTAssertEqual(episodeFrame.midX, dividerX / 2, accuracy: 2.0)
    }
    func testCompactPhoneVideoSheetsUseSingleFixedBelowVideoDetent() async throws {
        // 1) 策略校验：普通竖屏 iPhone（393x852 与 440x956）分P（短/长列表）与评论回复均锁定单一固定高度，不产生第二档 68% 半高
        for size in [CGSize(width: 393, height: 852), CGSize(width: 440, height: 956)] {
            let safeTop: CGFloat = 62
            let playerBottomY = safeTop + VideoDetailShellLayout.standardPlayerHeight(forWidth: size.width)
            let context = AppVideoSheetContext(
                adaptiveMode: .compactStacked,
                horizontalSizeClassIsRegular: false,
                usesDuoFoldedHorizontalBounds: false,
                usesFullscreenLayout: false,
                containerWidth: size.width,
                containerHeight: size.height,
                playerBottomY: playerBottomY,
                playerCenterX: size.width / 2,
                videoAspectRatio: 16.0 / 9.0,
                bottomSafeAreaInset: 34,
                isDuoDisplay: false
            )
            XCTAssertFalse(context.requiresDualDetentForBelowVideoEdgeAttachment)
            let belowHeight = try XCTUnwrap(context.belowVideoDetentHeight)

            for count in [nil, 2, 16] as [Int?] {
                let spec = AppSheetSizingPolicy.stackedBelowVideoSheetSpec(
                    kind: .mediumOrLarge,
                    belowVideoHeight: belowHeight,
                    selectionItemCount: count,
                    requiresDualDetentForEdgeAttachment: context.requiresDualDetentForBelowVideoEdgeAttachment
                )
                XCTAssertEqual(
                    spec.detents.count, 1,
                    "普通 iPhone (\(size)) itemCount=\(String(describing: count)) 应仅有一个固定高度档位，不应出现中间半高档"
                )
                XCTAssertEqual(spec.lowerHeight, belowHeight)
                XCTAssertEqual(spec.maxHeight, belowHeight)
                XCTAssertEqual(spec.initialHeight, belowHeight)
            }
        }

        // 2) 真实 UIWindow + UISheetPresentationController 实测：普通 iPhone 窗口下分P、评论回复及推入查看对话均只有 1 个固定高度档位且紧贴视频下方
        struct EpisodePayload: Identifiable {
            let id = UUID()
            let items: [VideoDetailCompactSelectionItem]
        }
        struct CommentPayload: Identifiable { let id = UUID() }
        final class Driver: ObservableObject {
            @Published var context: AppVideoSheetContext
            @Published var episodePayload: EpisodePayload?
            @Published var commentPayload: CommentPayload?
            @Published var dialogPath: [Int] = []
            init(context: AppVideoSheetContext) { self.context = context }
        }
        struct Host: View {
            @ObservedObject var driver: Driver
            var body: some View {
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .appFullWidthVideoSheet(
                        item: $driver.episodePayload,
                        context: driver.context,
                        kind: .mediumOrLarge,
                        anchorsToSplitPlayerColumn: true,
                        splitSelectionItemCount: { $0.items.count }
                    ) { payload in
                        VideoDetailCompactSelectionSheet(
                            sectionTitle: "全部分P",
                            items: payload.items,
                            selectItem: { _ in }
                        )
                    }
                    .appFullWidthVideoSheet(
                        item: $driver.commentPayload,
                        context: driver.context,
                        kind: .mediumOrLarge,
                        anchorsToSplitCommentsColumn: true
                    ) { _ in
                        CommentThreadNavigationContainer(
                            path: $driver.dialogPath,
                            onDismiss: { driver.commentPayload = nil },
                            onRefreshRoot: {},
                            onRefreshDestination: { _ in },
                            rootContent: {
                                ScrollView {
                                    Text("普通 iPhone 评论回复固定高度测试")
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(16)
                                }
                            },
                            destinationContent: { dialogID in
                                ScrollView {
                                    Text("查看对话 #\(dialogID)")
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(16)
                                }
                            }
                        )
                    }
            }
        }

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let bounds = scene.effectiveGeometry.coordinateSpace.bounds.size
        guard bounds.width < 450, bounds.height > bounds.width else { return }
        let safeTop: CGFloat = 62
        let playerBottomY = safeTop + VideoDetailShellLayout.standardPlayerHeight(forWidth: bounds.width)
        let context = AppVideoSheetContext(
            adaptiveMode: .compactStacked,
            horizontalSizeClassIsRegular: false,
            usesDuoFoldedHorizontalBounds: false,
            usesFullscreenLayout: false,
            containerWidth: bounds.width,
            containerHeight: bounds.height,
            playerBottomY: playerBottomY,
            playerCenterX: bounds.width / 2,
            videoAspectRatio: 16.0 / 9.0,
            bottomSafeAreaInset: 34,
            isDuoDisplay: false
        )
        let driver = Driver(context: context)
        let window = try makeHostedWindow(rootView: Host(driver: driver))
        defer { tearDownWindow(window) }
        try await Task.sleep(for: .milliseconds(250))

        // 验证分P弹窗（2P）仅 1 个固定高度档位且紧贴视频下方
        driver.episodePayload = EpisodePayload(items: (1...2).map { index in
            VideoDetailCompactSelectionItem(
                id: index, displayTitle: "P\(index) 测试", numberLabel: "P\(index)",
                durationText: "05:00", badgeText: nil, coverURLString: nil,
                isSelected: index == 1, isSelectable: true, selectVideo: nil
            )
        })
        await waitUntil(timeout: 2.0) { window.rootViewController?.presentedViewController != nil }
        let episodePresented = try XCTUnwrap(window.rootViewController?.presentedViewController)
        try await Task.sleep(for: .milliseconds(450))
        let episodeSheet = try XCTUnwrap(episodePresented.sheetPresentationController)
        let episodeFrame = episodePresented.view.convert(episodePresented.view.bounds, to: window)
        XCTAssertEqual(episodeSheet.detents.count, 1, "普通 iPhone 分P弹窗应固定单一高度档位")
        XCTAssertGreaterThanOrEqual(episodeFrame.minY, playerBottomY - 1, "分P弹窗顶缘不得覆盖 16:9 视频")
        XCTAssertGreaterThanOrEqual(episodeFrame.maxY, bounds.height - 16, "分P弹窗应贴合屏幕底部不居中浮空")

        driver.episodePayload = nil
        await waitUntil(timeout: 2.0) { window.rootViewController?.presentedViewController == nil }

        // 验证评论回复及推入「查看对话」均仅 1 个固定高度档位且紧贴视频下方
        driver.commentPayload = CommentPayload()
        await waitUntil(timeout: 2.0) { window.rootViewController?.presentedViewController != nil }
        let commentPresented = try XCTUnwrap(window.rootViewController?.presentedViewController)
        try await Task.sleep(for: .milliseconds(450))
        let commentSheet = try XCTUnwrap(commentPresented.sheetPresentationController)
        let commentFrame = commentPresented.view.convert(commentPresented.view.bounds, to: window)
        XCTAssertEqual(commentSheet.detents.count, 1, "普通 iPhone 评论回复弹窗应固定单一高度档位")
        XCTAssertGreaterThanOrEqual(commentFrame.minY, playerBottomY - 1, "评论回复弹窗顶缘不得覆盖 16:9 视频")
        XCTAssertGreaterThanOrEqual(commentFrame.maxY, bounds.height - 16, "评论回复弹窗应贴合屏幕底部不居中浮空")

        driver.dialogPath = [101]
        try await Task.sleep(for: .milliseconds(450))
        let dialogFrame = commentPresented.view.convert(commentPresented.view.bounds, to: window)
        XCTAssertEqual(commentSheet.detents.count, 1, "推入查看对话后仍应保持单一固定高度档位")
        XCTAssertGreaterThanOrEqual(dialogFrame.minY, playerBottomY - 1, "查看对话顶缘不得覆盖 16:9 视频")
    }
    func testAdaptiveVideoPopoverPreservesExpandedContentHeightForListNavigationStackOnDuoPortrait() async throws {
        // 1) 高度策略校验：Duo 外屏 / Duo 内屏竖屏 / iPad 竖屏下均给出充裕具体高度，不塌缩
        let duoInnerMediumHeight = AppSheetSizingPolicy.widePopoverHeight(
            kind: .mediumOrLarge, containerHeight: 951, playerBottomY: 376, bottomSafeAreaInset: 20
        )
        XCTAssertGreaterThanOrEqual(duoInnerMediumHeight, 460)
        XCTAssertLessThanOrEqual(duoInnerMediumHeight, 560)

        let duoInnerShortHeight = AppSheetSizingPolicy.widePopoverHeight(
            kind: .shortContent, containerHeight: 951, playerBottomY: 376, bottomSafeAreaInset: 20
        )
        XCTAssertEqual(duoInnerShortHeight, 360)

        let duoOuterMediumHeight = AppSheetSizingPolicy.widePopoverHeight(
            kind: .mediumOrLarge, containerHeight: 678, playerBottomY: 262, bottomSafeAreaInset: 0
        )
        XCTAssertGreaterThanOrEqual(duoOuterMediumHeight, 330)
        XCTAssertLessThanOrEqual(duoOuterMediumHeight, 400)

        let ipadPortraitMediumHeight = AppSheetSizingPolicy.widePopoverHeight(
            kind: .mediumOrLarge, containerHeight: 1194, playerBottomY: 493, bottomSafeAreaInset: 20
        )
        XCTAssertEqual(ipadPortraitMediumHeight, 560)

        // 2) 真实 UIWindow + UIPopoverPresentationController 实测：NavigationStack { List } 不得塌缩为 ~64pt 标题条
        struct SettingsItem: Identifiable { let id = "playback-settings" }
        final class Driver: ObservableObject {
            @Published var item: SettingsItem?
            @Published var showShort = false
        }
        struct Host: View {
            @ObservedObject var driver: Driver
            let context: AppVideoSheetContext
            var body: some View {
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .appAdaptiveVideoSheet(
                        item: $driver.item,
                        context: context,
                        kind: .mediumOrLarge,
                        handlesInspector: false
                    ) { _ in
                        NavigationStack {
                            List {
                                Section {
                                    Text("定时关闭")
                                    Text("后台播放")
                                }
                                Section {
                                    Text("倍速 1.0x")
                                    Text("清晰度 1080P")
                                    Text("弹幕设置")
                                    Text("解码与播放信息")
                                }
                            }
                            .listStyle(.insetGrouped)
                            .appNativeSheetRootChrome(title: "播放设置") {
                                driver.item = nil
                            }
                        }
                    }
                    .appAdaptiveVideoSheet(
                        isPresented: $driver.showShort,
                        context: context,
                        kind: .shortContent,
                        handlesInspector: false
                    ) {
                        NavigationStack {
                            List {
                                Text("1080P 高清")
                                Text("720P 高清")
                            }
                            .listStyle(.insetGrouped)
                            .appNativeSheetRootChrome(title: "清晰度") {
                                driver.showShort = false
                            }
                        }
                    }
            }
        }

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let bounds = scene.effectiveGeometry.coordinateSpace.bounds.size
        guard bounds.width >= 450, bounds.height > bounds.width else { return }
        let playerBottomY = VideoDetailShellLayout.standardPlayerHeight(forWidth: bounds.width)
        let bottomSafeAreaInset: CGFloat = bounds.width < 540 ? 0 : 20
        let context = AppVideoSheetContext(
            adaptiveMode: .compactStacked,
            horizontalSizeClassIsRegular: bounds.width >= 560,
            usesDuoFoldedHorizontalBounds: bounds.width < 540,
            usesFullscreenLayout: false,
            containerWidth: bounds.width,
            containerHeight: bounds.height,
            playerBottomY: playerBottomY,
            playerCenterX: bounds.width / 2,
            videoAspectRatio: 16.0 / 9.0,
            bottomSafeAreaInset: bottomSafeAreaInset,
            isDuoDisplay: true
        )
        XCTAssertEqual(context.wideMode, .popover)

        let driver = Driver()
        let window = try makeHostedWindow(rootView: Host(driver: driver, context: context))
        defer { tearDownWindow(window) }
        try await Task.sleep(for: .milliseconds(250))

        driver.item = SettingsItem()
        await waitUntil(timeout: 2.0) { window.rootViewController?.presentedViewController != nil }
        let settingsPresented = try XCTUnwrap(window.rootViewController?.presentedViewController)
        try await Task.sleep(for: .milliseconds(450))
        let settingsFrame = settingsPresented.view.convert(settingsPresented.view.bounds, to: window)
        let expectedSettingsHeight = AppSheetSizingPolicy.widePopoverHeight(
            kind: .mediumOrLarge, containerHeight: bounds.height, playerBottomY: playerBottomY,
            bottomSafeAreaInset: bottomSafeAreaInset)
        XCTAssertEqual(
            settingsFrame.height, expectedSettingsHeight, accuracy: 2,
            "播放设置 Popover 高度 \(settingsFrame.height) 应匹配策略高度 \(expectedSettingsHeight)"
        )
        XCTAssertGreaterThanOrEqual(
            settingsFrame.height, 330,
            "播放设置 Popover 高度 \(settingsFrame.height) 不得塌缩为仅含标题栏的细条"
        )
        XCTAssertGreaterThanOrEqual(
            settingsFrame.width, 360,
            "播放设置 Popover 宽度 \(settingsFrame.width) 应匹配预期可读宽度"
        )

        driver.item = nil
        await waitUntil(timeout: 2.0) { window.rootViewController?.presentedViewController == nil }

        driver.showShort = true
        await waitUntil(timeout: 2.0) { window.rootViewController?.presentedViewController != nil }
        let shortPresented = try XCTUnwrap(window.rootViewController?.presentedViewController)
        try await Task.sleep(for: .milliseconds(450))
        let shortFrame = shortPresented.view.convert(shortPresented.view.bounds, to: window)
        let expectedShortHeight = AppSheetSizingPolicy.widePopoverHeight(
            kind: .shortContent, containerHeight: bounds.height, playerBottomY: playerBottomY,
            bottomSafeAreaInset: bottomSafeAreaInset)
        XCTAssertEqual(
            shortFrame.height, expectedShortHeight, accuracy: 2,
            "清晰度/字幕/投币短内容 Popover 高度 \(shortFrame.height) 应匹配策略高度 \(expectedShortHeight)"
        )
        XCTAssertGreaterThanOrEqual(
            shortFrame.height, 260,
            "清晰度/字幕/投币短内容 Popover 高度 \(shortFrame.height) 不得塌缩为标题条"
        )
    }

    func testPlaybackSettingsMatchesCommentSheetFormAndAllSheetsMoveControlsToTopBar() async throws {
        func findNavigationController(in vc: UIViewController?) -> UINavigationController? {
            guard let vc else { return nil }
            if let nav = vc as? UINavigationController { return nav }
            for child in vc.children {
                if let found = findNavigationController(in: child) { return found }
            }
            return nil
        }

        func hasTopBarLeadingControl(in nav: UINavigationController) -> Bool {
            if let item = nav.topViewController?.navigationItem {
                if item.leftBarButtonItem != nil
                    || !(item.leftBarButtonItems ?? []).isEmpty
                    || !item.leadingItemGroups.isEmpty
                {
                    return true
                }
            }
            return containsInteractiveButton(in: nav.navigationBar, leadingSide: true, barMidX: nav.navigationBar.bounds.midX)
        }
        func hasTopBarTrailingControl(in nav: UINavigationController) -> Bool {
            if let item = nav.topViewController?.navigationItem {
                if item.rightBarButtonItem != nil
                    || !(item.rightBarButtonItems ?? []).isEmpty
                    || !item.trailingItemGroups.isEmpty
                {
                    return true
                }
            }
            return containsInteractiveButton(in: nav.navigationBar, leadingSide: false, barMidX: nav.navigationBar.bounds.midX)
        }
        func containsInteractiveButton(in root: UIView, leadingSide: Bool, barMidX: CGFloat) -> Bool {
            var queue: [UIView] = [root]
            while !queue.isEmpty {
                let current = queue.removeFirst()
                let isControl = current is UIControl
                    || current.accessibilityTraits.contains(.button)
                if isControl, !current.isHidden, current.alpha > 0.01, current.bounds.width >= 16, current.bounds.height >= 16 {
                    let frameInBar = current.convert(current.bounds, to: root)
                    if leadingSide ? (frameInBar.midX < barMidX) : (frameInBar.midX > barMidX) {
                        return true
                    }
                }
                queue.append(contentsOf: current.subviews)
            }
            return false
        }

        // 1) 策略校验：Duo 上即便底层页面带 .bottomBar（rootSafeAreaInsets.bottom=83pt），
        //    评论与播放设置弹窗的 belowVideoDetentHeight 仍严格按 regularFloatingBelowVideoGap(50pt) 计算，不产生 ~53pt 顶部大空隙
        let duoInnerPortrait = AppVideoSheetContext(
            adaptiveMode: .compactStacked,
            horizontalSizeClassIsRegular: true,
            usesDuoFoldedHorizontalBounds: false,
            usesFullscreenLayout: false,
            containerWidth: 669,
            containerHeight: 951,
            playerBottomY: 376,
            playerCenterX: 334.5,
            videoAspectRatio: 16.0 / 9.0,
            bottomSafeAreaInset: 83,
            isDuoDisplay: true
        )
        XCTAssertEqual(
            duoInnerPortrait.belowVideoDetentHeight,
            951 - 376 - AppSheetSizingPolicy.regularFloatingBelowVideoGap,
            "Duo 内屏竖屏弹窗高度不应被底层页面 bottomBar safeArea 扣除导致顶部大空隙"
        )

        // 2) 真实 UIWindow 实测：播放设置采用与评论弹窗完全一致的 .appFullWidthVideoSheet 形态，
        //    且根页与推入二级页的关闭/返回/操作按钮全部位于顶部导航栏、底部工具栏隐藏为空
        struct SheetPayload: Identifiable { let id = UUID() }
        final class Driver: ObservableObject {
            @Published var context: AppVideoSheetContext
            @Published var commentItem: SheetPayload?
            @Published var settingsItem: SheetPayload?
            @Published var settingsPath: [String] = []
            init(context: AppVideoSheetContext) { self.context = context }
        }
        struct Host: View {
            @ObservedObject var driver: Driver
            var body: some View {
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .appFullWidthVideoSheet(
                        item: $driver.commentItem,
                        context: driver.context,
                        kind: .mediumOrLarge,
                        anchorsToSplitCommentsColumn: true
                    ) { _ in
                        NavigationStack {
                            List { Text("评论内容") }
                                .appNativeSheetRootChrome(title: "评论回复") {
                                    driver.commentItem = nil
                                } trailing: {
                                    Button("刷新", systemImage: "arrow.clockwise") {}
                                }
                        }
                    }
                    .appFullWidthVideoSheet(
                        item: $driver.settingsItem,
                        context: driver.context,
                        kind: .mediumOrLarge,
                        anchorsToSplitCommentsColumn: true
                    ) { _ in
                        NavigationStack(path: $driver.settingsPath) {
                            List {
                                Section {
                                    Text("快捷开关")
                                    Text("清晰度")
                                    Text("弹幕设置")
                                }
                            }
                            .listStyle(.insetGrouped)
                            .appNativeSheetRootChrome(title: "播放设置") {
                                driver.settingsItem = nil
                            }
                            .navigationDestination(for: String.self) { sub in
                                List { Text("子页内容 \(sub)") }
                                    .appNativeSheetSubpageChrome(title: sub) {
                                        _ = driver.settingsPath.popLast()
                                    }
                            }
                        }
                    }
            }
        }

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let bounds = scene.effectiveGeometry.coordinateSpace.bounds.size
        let isLandscapeSplit = bounds.width >= AdaptiveLayoutPolicy.videoDetailSplitMinWidth
        let playerBottomY = VideoDetailShellLayout.standardPlayerHeight(forWidth: bounds.width)
        let isDuo = AdaptiveLayoutPolicy.isDuoDisplay(
            containerSize: bounds,
            userInterfaceIdiom: UIDevice.current.userInterfaceIdiom
        )
        let isRegular = bounds.width >= 560
        let context = AppVideoSheetContext(
            adaptiveMode: isLandscapeSplit ? .twoColumnSplit : .compactStacked,
            horizontalSizeClassIsRegular: isRegular,
            usesDuoFoldedHorizontalBounds: false,
            usesFullscreenLayout: false,
            containerWidth: bounds.width,
            containerHeight: bounds.height,
            playerBottomY: playerBottomY,
            playerCenterX: bounds.width / 2,
            videoAspectRatio: 16.0 / 9.0,
            splitCommentsWidth: isLandscapeSplit
                ? AdaptiveLayoutPolicy.videoDetailSplitColumnWidths(totalWidth: bounds.width).contentColumnWidth : 0,
            splitPlayerColumnWidth: isLandscapeSplit
                ? AdaptiveLayoutPolicy.videoDetailSplitColumnWidths(totalWidth: bounds.width).playerColumnWidth : 0,
            bottomSafeAreaInset: 20,
            isDuoDisplay: isDuo
        )

        let driver = Driver(context: context)
        let window = try makeHostedWindow(rootView: Host(driver: driver))
        defer { tearDownWindow(window) }
        try await Task.sleep(for: .milliseconds(250))

        // A) 先拉起评论弹窗，记录其真实 frame 与顶部工具栏状态
        driver.commentItem = SheetPayload()
        await waitUntil(timeout: 2.0) { window.rootViewController?.presentedViewController != nil }
        let commentVC = try XCTUnwrap(window.rootViewController?.presentedViewController)
        try await Task.sleep(for: .milliseconds(450))
        let commentFrame = commentVC.view.convert(commentVC.view.bounds, to: window)
        let commentNav = try XCTUnwrap(findNavigationController(in: commentVC))
        XCTAssertTrue(
            commentNav.isToolbarHidden || (commentNav.topViewController?.toolbarItems?.isEmpty ?? true),
            "评论弹窗底部工具栏必须隐藏且无底栏控件"
        )
        XCTAssertTrue(
            hasTopBarLeadingControl(in: commentNav),
            "评论弹窗关闭按钮必须位于顶部导航栏左侧"
        )
        XCTAssertTrue(
            hasTopBarTrailingControl(in: commentNav),
            "评论弹窗刷新按钮必须位于顶部导航栏右侧"
        )

        driver.commentItem = nil
        await waitUntil(timeout: 2.0) { window.rootViewController?.presentedViewController == nil }

        // B) 再拉起播放设置弹窗：必须为原生 UISheetPresentationController 且与评论弹窗 frame 完全一致
        driver.settingsItem = SheetPayload()
        await waitUntil(timeout: 2.0) { window.rootViewController?.presentedViewController != nil }
        let settingsVC = try XCTUnwrap(window.rootViewController?.presentedViewController)
        try await Task.sleep(for: .milliseconds(450))
        let settingsSheet = try XCTUnwrap(
            settingsVC.sheetPresentationController,
            "播放设置必须以与评论弹窗一致的原生 UISheetPresentationController 展示，而非 Popover"
        )
        let settingsFrame = settingsVC.view.convert(settingsVC.view.bounds, to: window)
        XCTAssertEqual(settingsFrame.minY, commentFrame.minY, accuracy: 2.0, "播放设置与评论弹窗顶缘必须一致")
        XCTAssertEqual(settingsFrame.maxY, commentFrame.maxY, accuracy: 2.0, "播放设置与评论弹窗底缘必须一致")
        XCTAssertEqual(settingsFrame.width, commentFrame.width, accuracy: 2.0, "播放设置与评论弹窗宽度必须一致")
        if !isLandscapeSplit {
            XCTAssertGreaterThanOrEqual(settingsFrame.minY, playerBottomY - 1, "播放设置弹窗不得覆盖 16:9 视频")
            XCTAssertLessThanOrEqual(
                settingsFrame.minY - playerBottomY,
                22,
                "播放设置/评论弹窗顶缘 \(settingsFrame.minY) 距视频底边 \(playerBottomY) 间隙应紧贴（实测 \(settingsFrame.minY - playerBottomY)pt）"
            )
        }
        let settingsNav = try XCTUnwrap(findNavigationController(in: settingsVC))
        XCTAssertTrue(
            settingsNav.isToolbarHidden || (settingsNav.topViewController?.toolbarItems?.isEmpty ?? true),
            "播放设置弹窗根页底部工具栏必须隐藏且无底栏控件"
        )
        XCTAssertTrue(
            hasTopBarLeadingControl(in: settingsNav),
            "播放设置根页关闭按钮必须位于顶部导航栏左侧"
        )

        // C) 推入二级设置页：返回按钮位于顶部导航栏左侧、无底部栏，且竖屏下依然保持视频下方限高档位
        driver.settingsPath = ["弹幕设置"]
        try await Task.sleep(for: .milliseconds(450))
        XCTAssertTrue(
            settingsNav.isToolbarHidden || (settingsNav.topViewController?.toolbarItems?.isEmpty ?? true),
            "播放设置二级页底部工具栏必须隐藏且无底栏控件"
        )
        XCTAssertTrue(
            hasTopBarLeadingControl(in: settingsNav),
            "播放设置二级页返回按钮必须位于顶部导航栏左侧"
        )
        if !isLandscapeSplit {
            XCTAssertFalse(
                settingsSheet.detents.contains { $0.identifier == .large },
                "播放设置推入二级页后不得丢失视频下方限高档位"
            )
            let subpageFrame = settingsVC.view.convert(settingsVC.view.bounds, to: window)
            XCTAssertGreaterThanOrEqual(subpageFrame.minY, playerBottomY - 1, "播放设置二级页不得覆盖顶部 16:9 视频")
        }
    }

    func testDuoOuterPlaybackSettingsListMarginsAreSymmetricAndSplitSettingsAnchorBelowPlayer() async throws {
        // 1) 策略校验：Duo 内屏横屏 (951x669) 下设置弹窗应锚定在左侧视频下方简介区（宽度 612pt，默认停靠视频下方，可上拉至 82%）
        let duoSplitWidths = AdaptiveLayoutPolicy.videoDetailSplitColumnWidths(totalWidth: 951)
        let duoPlayerBottomY = (duoSplitWidths.playerColumnWidth * 9.0 / 16.0).rounded(.down) // 353pt
        let duoLandscapeContext = AppVideoSheetContext(
            adaptiveMode: .twoColumnSplit,
            horizontalSizeClassIsRegular: true,
            usesDuoFoldedHorizontalBounds: false,
            usesFullscreenLayout: false,
            containerWidth: 951,
            containerHeight: 669,
            playerBottomY: duoPlayerBottomY,
            playerCenterX: duoSplitWidths.playerColumnWidth / 2,
            videoAspectRatio: 16.0 / 9.0,
            splitCommentsWidth: duoSplitWidths.contentColumnWidth,
            splitPlayerColumnWidth: duoSplitWidths.playerColumnWidth,
            isDuoDisplay: true
        )
        let settingsSpec = AppSheetSizingPolicy.splitPlayerSheetSpec(
            context: duoLandscapeContext,
            kind: .mediumOrLarge,
            selectionItemCount: nil
        )
        XCTAssertFalse(settingsSpec.usesTwoColumnGrid, "通用设置弹窗不应启用选集双列网格")
        XCTAssertEqual(
            settingsSpec.targetWidth,
            (duoSplitWidths.playerColumnWidth - 16).rounded(.down),
            "内屏横屏设置弹窗应使用左侧视频/简介列宽（612pt），而非右侧评论列宽（311pt）"
        )
        XCTAssertEqual(
            settingsSpec.restingHeight,
            669 - duoPlayerBottomY - AppSheetSizingPolicy.splitSelectionBelowPlayerClearance,
            "内屏横屏设置弹窗默认停靠高度应收敛在视频下方简介区，不遮挡顶部 16:9 画面"
        )
        XCTAssertEqual(
            settingsSpec.expandedHeight,
            (669 * AppSheetSizingPolicy.splitSelectionExpandedMaxFraction).rounded(.down),
            "内屏横屏设置弹窗应支持上拉展开至 82% 容器高度"
        )
        let shortSettingsSpec = AppSheetSizingPolicy.splitPlayerSheetSpec(
            context: duoLandscapeContext,
            kind: .shortContent,
            selectionItemCount: nil
        )
        XCTAssertLessThanOrEqual(shortSettingsSpec.restingHeight, 260)
        XCTAssertEqual(shortSettingsSpec.detents.count, 2)

        // 2) 安全区中和器单测：仅中和根 presentedVC，严禁对子级 NavigationController / List 宿主残留负值
        let rootVC = UIViewController()
        let navVC = UINavigationController(rootViewController: UIViewController())
        rootVC.addChild(navVC)
        rootVC.view.addSubview(navVC.view)
        navVC.didMove(toParent: rootVC)
        navVC.additionalSafeAreaInsets.right = -76
        navVC.topViewController?.additionalSafeAreaInsets.right = -76
        AppDuoSheetTrailingSafeAreaNeutralizer.neutralize(presentedVC: rootVC, window: nil, containerView: nil)
        XCTAssertEqual(navVC.additionalSafeAreaInsets.right, 0, "子级 UINavigationController 不得残留负右侧安全区")
        XCTAssertEqual(
            navVC.topViewController?.additionalSafeAreaInsets.right ?? -1,
            0,
            "孙级 List 宿主 VC 不得残留负右侧安全区"
        )

        // 3) 真实 UIWindow 实测：外屏 / 当前模拟器下播放设置 insetGrouped List 左右留白严格对称，且内屏双栏模式锚定 .leading 左栏
        func findCollectionView(in view: UIView) -> UICollectionView? {
            if let cv = view as? UICollectionView { return cv }
            for subview in view.subviews {
                if let found = findCollectionView(in: subview) { return found }
            }
            return nil
        }
        func collectChildAdditionalTrailingInsets(in parent: UIViewController) -> [CGFloat] {
            var values: [CGFloat] = []
            for child in parent.children {
                values.append(child.additionalSafeAreaInsets.right)
                values.append(contentsOf: collectChildAdditionalTrailingInsets(in: child))
            }
            return values
        }

        struct SettingsPayload: Identifiable { let id = UUID() }
        struct TrailingProbePayload: Identifiable { let id = UUID() }
        final class Driver: ObservableObject {
            @Published var context: AppVideoSheetContext
            @Published var settingsItem: SettingsPayload?
            @Published var trailingListItem: TrailingProbePayload?
            @Published var trailingStateTick: Int = 0
            init(context: AppVideoSheetContext) { self.context = context }
        }
        struct Host: View {
            @ObservedObject var driver: Driver
            var body: some View {
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .appFullWidthVideoSheet(
                        item: $driver.settingsItem,
                        context: driver.context,
                        kind: .mediumOrLarge,
                        anchorsToSplitPlayerColumn: true
                    ) { _ in
                        NavigationStack {
                            List {
                                Section {
                                    Text("听视频 · 弹幕 · 稍后再看 · 截图")
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                Section {
                                    Text("播放倍速 · 播放顺序")
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                            .listStyle(.insetGrouped)
                            .appNativeSheetRootChrome(title: "播放设置") {
                                driver.settingsItem = nil
                            }
                        }
                    }
                    .appFullWidthVideoSheet(
                        item: $driver.trailingListItem,
                        context: driver.context,
                        kind: .mediumOrLarge,
                        anchorsToSplitCommentsColumn: true
                    ) { _ in
                        NavigationStack {
                            List {
                                Section {
                                    Text("重叠右侧竖栏安全区对称性测试 #\(driver.trailingStateTick)")
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                            .listStyle(.insetGrouped)
                            .appNativeSheetRootChrome(title: "播放设置") {
                                driver.trailingListItem = nil
                            }
                        }
                    }
            }
        }

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let bounds = scene.effectiveGeometry.coordinateSpace.bounds.size
        let idiom = scene.traitCollection.userInterfaceIdiom
        let isDuo = AdaptiveLayoutPolicy.isDuoDisplay(containerSize: bounds, userInterfaceIdiom: idiom)
        let isDuoOuter = AdaptiveLayoutPolicy.isDuoFoldedCoverDisplay(containerSize: bounds, userInterfaceIdiom: idiom)
        let stackedPlayerBottomY =
            (isDuoOuter ? 0 : scene.windows.first?.safeAreaInsets.top ?? 0)
            + VideoDetailShellLayout.standardPlayerHeight(forWidth: bounds.width)
        let stackedContext = AppVideoSheetContext(
            adaptiveMode: .compactStacked,
            horizontalSizeClassIsRegular: scene.traitCollection.horizontalSizeClass == .regular,
            usesDuoFoldedHorizontalBounds: isDuoOuter,
            usesFullscreenLayout: false,
            containerWidth: bounds.width,
            containerHeight: bounds.height,
            playerBottomY: stackedPlayerBottomY,
            playerCenterX: bounds.width / 2,
            videoAspectRatio: 16.0 / 9.0,
            bottomSafeAreaInset: 20,
            isDuoDisplay: isDuo
        )
        final class VerticalBarHostingController<Content: View>: UIHostingController<Content> {
            #if compiler(>=6.4)
                @available(iOS 27.1, *) override var preferredVerticalBarBehavior: UIVerticalBarBehavior { .automatic }
            #endif
        }
        let driver = Driver(context: stackedContext)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = VerticalBarHostingController(rootView: Host(driver: driver))
        window.makeKeyAndVisible()
        defer { tearDownWindow(window) }
        try await Task.sleep(for: .milliseconds(300))

        // A) 竖屏 / Duo 外屏（真实竖栏宿主）下强校验 List(.insetGrouped) 左右边距对称性
        driver.settingsItem = SettingsPayload()
        await waitUntil(timeout: 2.0) { window.rootViewController?.presentedViewController != nil }
        let stackedPresented = try XCTUnwrap(window.rootViewController?.presentedViewController)
        try await Task.sleep(for: .milliseconds(550))
        stackedPresented.view.layoutIfNeeded()

        for child in stackedPresented.children {
            if let nav = child as? UINavigationController {
                XCTAssertEqual(nav.additionalSafeAreaInsets.right, 0, accuracy: 0.5, "UINavigationController 自身不得叠加负安全区")
                for navChild in nav.children {
                    XCTAssertLessThan(navChild.view.layoutMargins.top, 120, "子页顶部边距不得发生安全区累加异常")
                    for grandRight in collectChildAdditionalTrailingInsets(in: navChild) {
                        XCTAssertGreaterThanOrEqual(
                            grandRight,
                            -0.5,
                            "导航子页内部孙子 VC 的 additionalSafeAreaInsets.right (\(grandRight)) 不得为负值"
                        )
                    }
                }
            } else {
                XCTAssertGreaterThanOrEqual(
                    child.additionalSafeAreaInsets.right,
                    -0.5,
                    "非导航子 VC 的 additionalSafeAreaInsets.right (\(child.additionalSafeAreaInsets.right)) 不得为负值"
                )
            }
        }
        if bounds.height > bounds.width {
            let stackedSheet = try XCTUnwrap(stackedPresented.sheetPresentationController)
            XCTAssertFalse(
                stackedSheet.detents.contains { $0.identifier == .large || $0.identifier == .medium },
                "竖屏/外屏播放设置弹窗不得退化为 [.medium, .large] 系统档位（实测 \(stackedSheet.detents.map(\.identifier.rawValue))）"
            )
            let stackedFrame = stackedPresented.view.convert(stackedPresented.view.bounds, to: window)
            XCTAssertGreaterThanOrEqual(
                stackedFrame.minY,
                stackedPlayerBottomY - 1,
                "外屏播放设置弹窗顶缘 \(stackedFrame.minY) 不得覆盖顶部 16:9 视频（playerBottomY=\(stackedPlayerBottomY)）"
            )
            XCTAssertLessThanOrEqual(
                stackedFrame.minY - stackedPlayerBottomY,
                22,
                "外屏播放设置弹窗顶缘 \(stackedFrame.minY) 距视频底边 \(stackedPlayerBottomY) 间隙不得过大（实测 \(stackedFrame.minY - stackedPlayerBottomY)pt）"
            )
        }
        let collectionView = try XCTUnwrap(
            findCollectionView(in: stackedPresented.view),
            "播放设置 List(.insetGrouped) 必须挂载 UICollectionView"
        )
        collectionView.layoutIfNeeded()
        let cell = try XCTUnwrap(collectionView.visibleCells.first, "播放设置列表应至少渲染一个可见 Cell")
        let sheetWidth = stackedPresented.view.bounds.width
        let cellFrameInSheet = cell.convert(cell.bounds, to: stackedPresented.view)
        let leftInset = cellFrameInSheet.minX
        let rightInset = sheetWidth - cellFrameInSheet.maxX
        let superSafe = stackedPresented.view.superview?.safeAreaInsets ?? .zero
        XCTAssertGreaterThanOrEqual(
            rightInset,
            10,
            "外屏播放设置右侧边距 \(rightInset)pt 过窄（左=\(leftInset)pt，窗宽=\(sheetWidth)pt，winSafe=\(window.safeAreaInsets)，superSafe=\(superSafe)）"
        )
        XCTAssertEqual(
            leftInset,
            rightInset,
            accuracy: 2.5,
            "外屏播放设置 List 内容必须左右居中对称（左=\(leftInset)pt，右=\(rightInset)pt，winSafe=\(window.safeAreaInsets)，superSafe=\(superSafe)）"
        )

        driver.settingsItem = nil
        await waitUntil(timeout: 2.0) { window.rootViewController?.presentedViewController == nil }

        // B) 切换至 Duo 内屏横屏分栏上下文：播放设置必须锚定左侧视频下方（.leading + 左栏宽度 612pt），而非右侧评论列
        driver.context = duoLandscapeContext
        try await Task.sleep(for: .milliseconds(100))
        driver.settingsItem = SettingsPayload()
        await waitUntil(timeout: 2.0) { window.rootViewController?.presentedViewController != nil }
        let splitPresented = try XCTUnwrap(window.rootViewController?.presentedViewController)
        try await Task.sleep(for: .milliseconds(450))
        let splitSheet = try XCTUnwrap(splitPresented.sheetPresentationController)
        #if compiler(>=6.4)
            if #available(iOS 27.0, *) {
                XCTAssertEqual(
                    splitSheet.preferredPlacement,
                    .leading,
                    "Duo 内屏横屏下播放设置必须锚定在左侧视频下方简介区（.leading），不得出现在右侧评论区（.trailing）"
                )
            }
        #endif
        XCTAssertEqual(splitSheet.detents.count, 2, "内屏横屏播放设置应保留 [视频下方默认档, 上拉展开档] 两档高度")
        XCTAssertEqual(
            splitPresented.preferredContentSize.width,
            settingsSpec.targetWidth,
            accuracy: 1.0,
            "内屏横屏播放设置弹窗宽度应匹配左侧视频/简介列（612pt）"
        )
        if bounds.width >= 700 && bounds.width > bounds.height {
            let splitFrame = splitPresented.view.convert(splitPresented.view.bounds, to: window)
            XCTAssertLessThanOrEqual(
                splitFrame.maxX,
                duoSplitWidths.playerColumnWidth + 4,
                "内屏横屏设置弹窗右缘 \(splitFrame.maxX) 不得侵入右侧评论列（左栏宽 \(duoSplitWidths.playerColumnWidth)）"
            )
            XCTAssertGreaterThanOrEqual(
                splitFrame.minY,
                duoPlayerBottomY - 2,
                "内屏横屏设置弹窗默认顶缘 \(splitFrame.minY) 不得遮挡上方 16:9 视频（playerBottomY=\(duoPlayerBottomY)）"
            )
        }

        driver.settingsItem = nil
        await waitUntil(timeout: 2.0) { window.rootViewController?.presentedViewController == nil }

        // C) 在重叠 84pt 右侧竖栏安全区的卡片上实测 List(.insetGrouped) 左右对称性，并验证状态刷新后不回退
        driver.trailingListItem = TrailingProbePayload()
        await waitUntil(timeout: 2.0) { window.rootViewController?.presentedViewController != nil }
        let trailingPresented = try XCTUnwrap(window.rootViewController?.presentedViewController)
        try await Task.sleep(for: .milliseconds(500))
        trailingPresented.view.layoutIfNeeded()
        for child in trailingPresented.children {
            if let nav = child as? UINavigationController {
                XCTAssertEqual(nav.additionalSafeAreaInsets.right, 0, accuracy: 0.5, "UINavigationController 自身不得叠加负安全区")
                for navChild in nav.children {
                    XCTAssertLessThan(navChild.view.layoutMargins.top, 120, "子页顶部边距不得发生安全区累加异常")
                }
            }
        }
        let trailingCV = try XCTUnwrap(findCollectionView(in: trailingPresented.view))
        trailingCV.layoutIfNeeded()
        let trailingCell = try XCTUnwrap(trailingCV.visibleCells.first)
        let trailingSheetW = trailingPresented.view.bounds.width
        let trailingCellFrame = trailingCell.convert(trailingCell.bounds, to: trailingPresented.view)
        let trailingLeft = trailingCellFrame.minX
        let trailingRight = trailingSheetW - trailingCellFrame.maxX
        XCTAssertGreaterThanOrEqual(
            trailingRight,
            10,
            "重叠右侧竖栏安全区时 List 右侧边距 \(trailingRight)pt 过窄（左=\(trailingLeft)pt）"
        )
        XCTAssertEqual(
            trailingLeft,
            trailingRight,
            accuracy: 2.5,
            "重叠右侧竖栏安全区时 List 左右边距必须严格对称（左=\(trailingLeft)pt，右=\(trailingRight)pt）"
        )
        XCTAssertLessThanOrEqual(
            trailingCV.contentSize.width,
            trailingCV.bounds.width + 0.5,
            "补偿右侧边距后不得引入横向滚动（contentW=\(trailingCV.contentSize.width), boundsW=\(trailingCV.bounds.width)）"
        )

        // 模拟用户点击切换设置项触发 SwiftUI 重绘，确认对称边距持久保持不回退
        driver.trailingStateTick += 1
        try await Task.sleep(for: .milliseconds(250))
        trailingPresented.view.layoutIfNeeded()
        trailingCV.layoutIfNeeded()
        let refreshedCell = try XCTUnwrap(trailingCV.visibleCells.first)
        let refreshedFrame = refreshedCell.convert(refreshedCell.bounds, to: trailingPresented.view)
        let refreshedLeft = refreshedFrame.minX
        let refreshedRight = trailingSheetW - refreshedFrame.maxX
        XCTAssertEqual(
            refreshedLeft,
            refreshedRight,
            accuracy: 2.5,
            "SwiftUI 状态刷新后 List 左右边距仍须严格对称（左=\(refreshedLeft)pt，右=\(refreshedRight)pt）"
        )
    }

    func testDuoOuterRealVideoDetailPlaybackSettingsSurvivesFullscreenExitAndStaysBelowVideo() async throws {
        let deps = AppDependencies()
        let prevAxis = deps.libraryStore.duoBarAxis
        deps.libraryStore.setDuoBarAxis(.vertical)
        defer { deps.libraryStore.setDuoBarAxis(prevAxis) }

        func findCollectionView(in view: UIView) -> UICollectionView? {
            if let cv = view as? UICollectionView { return cv }
            for sub in view.subviews {
                if let found = findCollectionView(in: sub) { return found }
            }
            return nil
        }
        func findContainerVC(in vc: UIViewController?) -> VideoDetailSwiftUIContainerViewController? {
            guard let vc else { return nil }
            if let c = vc as? VideoDetailSwiftUIContainerViewController { return c }
            for child in vc.children {
                if let found = findContainerVC(in: child) { return found }
            }
            return nil
        }
        func topPresentedVC(in window: UIWindow) -> UIViewController? {
            var top: UIViewController? = window.rootViewController
            while let p = top?.presentedViewController { top = p }
            return top === window.rootViewController ? nil : top
        }

        let rootView = RootTabView()
            .nativeBottomScrollEdgeBlur()
            .environmentObject(deps)
            .environmentObject(deps.sessionStore)
            .environmentObject(deps.libraryStore).environment(deps.libraryStore)
            .environmentObject(deps.homeRecommendDiagnosticsStore)

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: rootView)
        window.makeKeyAndVisible()
        defer { tearDownWindow(window) }

        await waitUntil(timeout: 3.0) { self.findTabBarController(in: window.rootViewController) != nil }
        try await Task.sleep(for: .milliseconds(400))

        _ = await PictureInPictureRestoreCoordinator.shared.restoreHandler?(
            RootTabView.seedVideo(bvid: "BV1GJ411x7h7")
        )
        await waitUntil(timeout: 5.0) {
            guard let c = findContainerVC(in: window.rootViewController) else { return false }
            return c.contentModel.activePlayerViewModel != nil && c.contentModel.playerFrame.height > 10
        }
        try await Task.sleep(for: .milliseconds(450))
        let containerVC = try XCTUnwrap(findContainerVC(in: window.rootViewController))
        let winSize = window.bounds.size
        guard winSize.height > winSize.width else { return }

        let idiom = window.traitCollection.userInterfaceIdiom
        let isDuo = AdaptiveLayoutPolicy.isDuoDisplay(containerSize: winSize, userInterfaceIdiom: idiom)
        let isDuoOuter = AdaptiveLayoutPolicy.isDuoFoldedCoverDisplay(containerSize: winSize, userInterfaceIdiom: idiom)
        let expectedPlayerBottomY = containerVC.contentModel.playerFrame.maxY

        // 模拟在真实视频页上经历一次原地/横屏全屏舞台激活与退出（此前退出时未重同步，会永久卡死在 usesFullscreenLayout=true / belowH=nil）
        containerVC.contentModel.setFullscreenStageActive(true)
        let stageLayout = containerVC.contentModel.layout(
            in: winSize,
            safeAreaTop: isDuoOuter ? 0 : window.safeAreaInsets.top,
            safeAreaBottom: window.safeAreaInsets.bottom,
            safeAreaLeading: window.safeAreaInsets.left,
            safeAreaTrailing: window.safeAreaInsets.right,
            horizontalSizeClass: window.traitCollection.horizontalSizeClass == .regular ? .regular : .compact,
            rotationCoordinator: containerVC.rotationCoordinator
        )
        containerVC.contentModel.synchronize(layout: stageLayout)
        XCTAssertEqual(
            containerVC.contentModel.videoSheetContext.containerHeight,
            winSize.height,
            accuracy: 2.0,
            "全屏舞台激活期间 containerHeight 必须保持真实容器高度，不得塌缩成 16:9 播放器高度"
        )
        XCTAssertEqual(
            containerVC.contentModel.videoSheetContext.isDuoDisplay,
            isDuo,
            "全屏舞台激活期间不得误判丢失 isDuoDisplay 标志"
        )

        containerVC.contentModel.setFullscreenStageActive(false)
        await waitUntil(timeout: 1.5) {
            !containerVC.contentModel.videoSheetContext.usesFullscreenLayout
                && containerVC.contentModel.videoSheetContext.belowVideoDetentHeight != nil
        }
        XCTAssertFalse(
            containerVC.contentModel.videoSheetContext.usesFullscreenLayout,
            "退出全屏舞台后必须立即恢复 usesFullscreenLayout = false"
        )
        XCTAssertNotNil(
            containerVC.contentModel.videoSheetContext.belowVideoDetentHeight,
            "退出全屏舞台后必须立即恢复视频下方限高 belowVideoDetentHeight"
        )

        guard containerVC.contentModel.activePlayerViewModel != nil else {
            throw XCTSkip("Live Bilibili video detail network fetch unavailable in test environment; fullscreen-exit context recovery already verified")
        }

        containerVC.presentPlayerMoreControls(onDismiss: {})
        await waitUntil(timeout: 2.5) { topPresentedVC(in: window) != nil }
        let presented = try XCTUnwrap(topPresentedVC(in: window))
        await waitUntil(timeout: 2.5) {
            guard presented.view.window != nil else { return false }
            presented.view.layoutIfNeeded()
            let frame = presented.view.convert(presented.view.bounds, to: window)
            return presented.transitionCoordinator == nil && frame.minY > 0.5 && frame.minY < window.bounds.height - 40
        }
        try await Task.sleep(for: .milliseconds(350))
        presented.view.layoutIfNeeded()

        let sheet = try XCTUnwrap(presented.sheetPresentationController)
        let frameInWin = presented.view.convert(presented.view.bounds, to: window)
        XCTAssertFalse(
            sheet.detents.contains { $0.identifier == .medium || $0.identifier == .large },
            "退出全屏后再开播放设置不得退化为 [.medium, .large]（实测 \(sheet.detents.map(\.identifier.rawValue))）"
        )
        XCTAssertGreaterThanOrEqual(
            frameInWin.minY,
            expectedPlayerBottomY - 1,
            "退出全屏后播放设置顶缘 \(frameInWin.minY) 不得覆盖顶部视频（playerBottomY=\(expectedPlayerBottomY)）"
        )
        XCTAssertLessThanOrEqual(
            frameInWin.minY - expectedPlayerBottomY,
            24,
            "退出全屏后播放设置顶缘 \(frameInWin.minY) 距视频底边 \(expectedPlayerBottomY) 不得留出大段空白"
        )

        let collectionView = try XCTUnwrap(findCollectionView(in: presented.view))
        collectionView.layoutIfNeeded()
        let cell = try XCTUnwrap(collectionView.visibleCells.first)
        let cellFrame = cell.convert(cell.bounds, to: presented.view)
        let leftInset = cellFrame.minX
        let rightInset = presented.view.bounds.width - cellFrame.maxX
        XCTAssertGreaterThanOrEqual(rightInset, 10, "播放设置列表右侧边距 \(rightInset)pt 过窄")
        XCTAssertEqual(
            leftInset,
            rightInset,
            accuracy: 2.5,
            "退出全屏后再开播放设置列表左右边距仍须严格对称（左=\(leftInset)pt，右=\(rightInset)pt）"
        )

        containerVC.dismissPlayerMoreControls()
        await waitUntil(timeout: 2.0) { topPresentedVC(in: window) == nil }
    }
    func testPadBottomTabBarPlacementPolicyAndTraitIsolation() throws {
        XCTAssertTrue(RootTabBarPlacementPolicy.usesCompactBottomTabBar(userInterfaceIdiom: .pad))
        XCTAssertFalse(RootTabBarPlacementPolicy.usesCompactBottomTabBar(userInterfaceIdiom: .phone))
        XCTAssertTrue(RootTabBarPlacementPolicy.usesSearchTabRole(in: [.home, .dynamic, .mine, .search]))
        XCTAssertFalse(RootTabBarPlacementPolicy.usesSearchTabRole(in: [.home, .favorites, .watchLater, .messages, .history]))
        XCTAssertTrue(HomeTopBarLayoutPolicy.usesPadInlinePageToolbar(userInterfaceIdiom: .pad, usesDuoVerticalBar: false))
        XCTAssertFalse(HomeTopBarLayoutPolicy.usesPadInlinePageToolbar(userInterfaceIdiom: .pad, usesDuoVerticalBar: true))
        XCTAssertTrue(HomeTopBarLayoutPolicy.usesPadInlinePageToolbar(userInterfaceIdiom: .phone, isDuoUnfoldedInnerDisplay: true, usesDuoVerticalBar: false))
        XCTAssertFalse(HomeTopBarLayoutPolicy.usesPadInlinePageToolbar(userInterfaceIdiom: .phone, isDuoUnfoldedInnerDisplay: true, usesDuoVerticalBar: true))
        XCTAssertTrue(HomeTopBarLayoutPolicy.usesDuoVerticalInnerOverlayPageSwitcher(isDuoUnfoldedInnerDisplay: true, usesDuoVerticalBar: true))
        XCTAssertFalse(HomeTopBarLayoutPolicy.usesDuoVerticalInnerOverlayPageSwitcher(isDuoUnfoldedInnerDisplay: true, usesDuoVerticalBar: false))
        XCTAssertFalse(HomeTopBarLayoutPolicy.usesDuoVerticalInnerOverlayPageSwitcher(isDuoUnfoldedInnerDisplay: false, usesDuoVerticalBar: true))
        XCTAssertFalse(HomeTopBarLayoutPolicy.usesPadInlinePageToolbar(userInterfaceIdiom: .phone, usesDuoVerticalBar: false))
        XCTAssertTrue(HomeTopBarLayoutPolicy.showsPadHiddenTabsToolbarButton(usesPadInlinePageToolbar: true, hiddenTabs: [.dynamic]))
        XCTAssertFalse(HomeTopBarLayoutPolicy.showsPadHiddenTabsToolbarButton(usesPadInlinePageToolbar: true, hiddenTabs: []))
        XCTAssertFalse(HomeTopBarLayoutPolicy.showsPadHiddenTabsToolbarButton(usesPadInlinePageToolbar: false, hiddenTabs: [.dynamic]))
        XCTAssertTrue(
            DynamicTopBarLayoutPolicy.usesPadInlineFeedSwitcher(
                userInterfaceIdiom: .pad, usesDuoVerticalBar: false,
                usesRootNavigationToolbar: true, visibleFeedKindsCount: 5))
        XCTAssertFalse(
            DynamicTopBarLayoutPolicy.usesPadInlineFeedSwitcher(
                userInterfaceIdiom: .pad, usesDuoVerticalBar: false,
                usesRootNavigationToolbar: true, visibleFeedKindsCount: 1))
        XCTAssertFalse(
            DynamicTopBarLayoutPolicy.usesPadInlineFeedSwitcher(
                userInterfaceIdiom: .pad, usesDuoVerticalBar: false,
                usesRootNavigationToolbar: false, visibleFeedKindsCount: 5))
        XCTAssertTrue(
            DynamicTopBarLayoutPolicy.usesPadInlineFeedSwitcher(
                userInterfaceIdiom: .phone, isDuoUnfoldedInnerDisplay: true, usesDuoVerticalBar: false,
                usesRootNavigationToolbar: true, visibleFeedKindsCount: 5))
        XCTAssertFalse(
            DynamicTopBarLayoutPolicy.usesPadInlineFeedSwitcher(
                userInterfaceIdiom: .phone, isDuoUnfoldedInnerDisplay: true, usesDuoVerticalBar: true,
                usesRootNavigationToolbar: true, visibleFeedKindsCount: 5))
        XCTAssertFalse(
            DynamicTopBarLayoutPolicy.usesPadInlineFeedSwitcher(
                userInterfaceIdiom: .phone, isDuoUnfoldedInnerDisplay: false, usesDuoVerticalBar: false,
                usesRootNavigationToolbar: true, visibleFeedKindsCount: 5))
        XCTAssertTrue(
            DynamicTopBarLayoutPolicy.usesDuoVerticalInnerOverlayFeedSwitcher(
                isDuoUnfoldedInnerDisplay: true, usesDuoVerticalBar: true,
                usesRootNavigationToolbar: true, visibleFeedKindsCount: 5))
        XCTAssertFalse(
            DynamicTopBarLayoutPolicy.usesDuoVerticalInnerOverlayFeedSwitcher(
                isDuoUnfoldedInnerDisplay: true, usesDuoVerticalBar: false,
                usesRootNavigationToolbar: true, visibleFeedKindsCount: 5))
        XCTAssertFalse(
            DynamicTopBarLayoutPolicy.usesDuoVerticalInnerOverlayFeedSwitcher(
                isDuoUnfoldedInnerDisplay: false, usesDuoVerticalBar: true,
                usesRootNavigationToolbar: true, visibleFeedKindsCount: 5))
        XCTAssertFalse(
            DynamicTopBarLayoutPolicy.usesDuoVerticalInnerOverlayFeedSwitcher(
                isDuoUnfoldedInnerDisplay: true, usesDuoVerticalBar: true,
                usesRootNavigationToolbar: true, visibleFeedKindsCount: 1))
        XCTAssertEqual(DynamicTopBarLayoutPolicy.floatingTitle(for: .video, usesTopSegmentedSwitcher: true), "动态")
        XCTAssertEqual(DynamicTopBarLayoutPolicy.floatingTitle(for: .video, usesTopSegmentedSwitcher: false), "投稿")
        XCTAssertEqual(PadSegmentedSwitcherLayoutPolicy.minimumSegmentWidth, 78)
        XCTAssertEqual(PadSegmentedSwitcherLayoutPolicy.minimumControlWidth(optionCount: 5), 390)
        XCTAssertEqual(PadSegmentedSwitcherLayoutPolicy.minimumControlWidth(optionCount: 0), 0)

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        defer { tearDownWindow(window) }
        let tabBarController = UITabBarController()
        let childVC = UIViewController()
        tabBarController.viewControllers = [childVC]
        window.rootViewController = tabBarController
        window.makeKeyAndVisible()

        // Non-pad windows must never have traitOverrides mutated.
        window.traitOverrides.userInterfaceIdiom = .phone
        window.traitOverrides.horizontalSizeClass = .regular
        window.updateTraitsIfNeeded()
        RootTabBarPlacementPolicy.syncPadBottomTabBarPlacement(on: tabBarController, window: window)
        XCTAssertFalse(tabBarController.traitOverrides.contains(UITraitHorizontalSizeClass.self))
        XCTAssertFalse(childVC.traitOverrides.contains(UITraitHorizontalSizeClass.self))

        // Full-screen iPad: TabBarController gets .compact while child content restores .regular.
        window.traitOverrides.userInterfaceIdiom = .pad
        window.traitOverrides.horizontalSizeClass = .regular
        window.updateTraitsIfNeeded()
        RootTabBarPlacementPolicy.syncPadBottomTabBarPlacement(on: tabBarController, window: window)
        XCTAssertEqual(tabBarController.traitOverrides.horizontalSizeClass, .compact)
        XCTAssertEqual(childVC.traitOverrides.horizontalSizeClass, .regular)

        // Narrow Split View / Slide Over iPad: remove .regular override so content receives real .compact.
        window.traitOverrides.horizontalSizeClass = .compact
        window.updateTraitsIfNeeded()
        RootTabBarPlacementPolicy.syncPadBottomTabBarPlacement(on: tabBarController, window: window)
        XCTAssertEqual(tabBarController.traitOverrides.horizontalSizeClass, .compact)
        XCTAssertFalse(childVC.traitOverrides.contains(UITraitHorizontalSizeClass.self))
    }
    func testPadBottomTabBarHandlesLandscapeSplitViewAndImmediateDetailPush() async throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else {
            throw XCTSkip("仅在 iPad 模拟器/设备上执行")
        }
        let deps = AppDependencies()
        deps.libraryStore.resetVisibleRootTabs()
        defer { deps.libraryStore.resetVisibleRootTabs() }
        let rootView = RootTabView().nativeBottomScrollEdgeBlur().environmentObject(deps).environmentObject(
            deps.sessionStore
        ).environmentObject(deps.libraryStore).environment(deps.libraryStore).environmentObject(deps.homeRecommendDiagnosticsStore)
        let window = try makeHostedWindow(rootView: rootView)
        defer { tearDownWindow(window) }
        await waitUntil(timeout: 3.0) { self.findTabBarController(in: window.rootViewController) != nil }
        try await Task.sleep(for: .milliseconds(900))
        let tbc = try XCTUnwrap(findTabBarController(in: window.rootViewController))
        XCTAssertEqual(tbc.traitCollection.horizontalSizeClass, .compact)
        XCTAssertFalse(tbc.isTabBarHidden)
        let tabBarFrameInWindow = tbc.tabBar.convert(tbc.tabBar.bounds, to: window)
        XCTAssertGreaterThan(
            tabBarFrameInWindow.midY, window.bounds.height * 0.75,
            "iPad 底部 TabBar 应停靠在底部而非顶部 (frame=\(tabBarFrameInWindow), window=\(window.bounds))")
        if let selected = tbc.selectedViewController {
            XCTAssertEqual(
                selected.traitCollection.horizontalSizeClass, .regular,
                "全屏 iPad 子 Tab 必须保留 .regular")
        }

        // Capture helper (enabled only when manually diagnosing via env var).
        let dumpDir = ProcessInfo.processInfo.environment["BILI_DUMP_IPAD_SHOTS"]
        func dumpShot(_ name: String) {
            guard let dumpDir else { return }
            let renderer = UIGraphicsImageRenderer(bounds: window.bounds)
            let image = renderer.image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            if let data = image.pngData() {
                try? data.write(to: URL(fileURLWithPath: dumpDir).appendingPathComponent("\(name).png"))
            }
        }
        dumpShot("pad-portrait-home")

        // Landscape check (1376×1032 matching iPad Pro 13-inch landscape dimensions).
        let originalFrame = window.frame
        window.frame = CGRect(x: 0, y: 0, width: 1376, height: 1032)
        window.layoutIfNeeded()
        tbc.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(700))
        let landscapeFrame = tbc.tabBar.convert(tbc.tabBar.bounds, to: window)
        XCTAssertEqual(tbc.traitCollection.horizontalSizeClass, .compact)
        XCTAssertGreaterThan(
            landscapeFrame.midY, window.bounds.height * 0.75,
            "iPad 横屏 TabBar 应继续停靠底部 (frame=\(landscapeFrame), window=\(window.bounds))")
        if let selected = tbc.selectedViewController {
            XCTAssertEqual(selected.traitCollection.horizontalSizeClass, .regular)
        }
        dumpShot("pad-landscape-home")
        print("IPAD_LANDSCAPE bounds=\(window.bounds) tabBar=\(landscapeFrame)")

        // Narrow Split View / Slide Over simulation (window .compact).
        window.frame = CGRect(x: 0, y: 0, width: 375, height: min(originalFrame.height, 900))
        window.traitOverrides.horizontalSizeClass = .compact
        window.layoutIfNeeded()
        tbc.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(tbc.traitCollection.horizontalSizeClass, .compact)
        if let selected = tbc.selectedViewController {
            XCTAssertEqual(
                selected.traitCollection.horizontalSizeClass, .compact,
                "窄分屏 iPad 子 Tab 不得卡在 .regular")
            XCTAssertFalse(selected.traitOverrides.contains(UITraitHorizontalSizeClass.self))
        }
        dumpShot("pad-split-compact-home")
        print("IPAD_SPLIT bounds=\(window.bounds) tabBar=\(tbc.tabBar.convert(tbc.tabBar.bounds, to: window))")

        // Restore full-screen regular before testing immediate non-animated detail push & pop.
        window.traitOverrides.remove(UITraitHorizontalSizeClass.self)
        window.frame = originalFrame
        window.layoutIfNeeded()
        tbc.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(400))
        if let selected = tbc.selectedViewController {
            XCTAssertEqual(selected.traitCollection.horizontalSizeClass, .regular)
        }

        // Immediate non-animated push (matching cold-start --start-detail) on a compact-overridden
        // iPad UITabBarController with a .regular child must hide TabBar cleanly and restore on pop.
        let detailDriver = ImmediateDetailDriver()
        let detailHost = ImmediateDetailTestHost(driver: detailDriver)
        let detailWindow = try makeHostedWindow(rootView: detailHost)
        defer { tearDownWindow(detailWindow) }
        await waitUntil(timeout: 2.0) { self.findTabBarController(in: detailWindow.rootViewController) != nil }
        try await Task.sleep(for: .milliseconds(300))
        let detailTBC = try XCTUnwrap(findTabBarController(in: detailWindow.rootViewController))
        XCTAssertEqual(detailTBC.traitCollection.horizontalSizeClass, .compact)
        XCTAssertFalse(detailTBC.isTabBarHidden)
        var tx = Transaction()
        tx.disablesAnimations = true
        withTransaction(tx) { detailDriver.path.append("video") }
        detailWindow.layoutIfNeeded()
        await waitUntil(timeout: 0.4) { detailTBC.isTabBarHidden }
        XCTAssertTrue(detailTBC.isTabBarHidden, "无动画直达详情页后根 TabBar 必须立即隐藏")
        let hiddenSnapshot = detailTBC.isTabBarHidden
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(detailTBC.isTabBarHidden, "详情页稳态期间根 TabBar 不得重新显现")
        withTransaction(tx) { detailDriver.path.removeLast() }
        await waitUntil(timeout: 1.0) { !detailTBC.isTabBarHidden }
        XCTAssertFalse(detailTBC.isTabBarHidden, "返回首页后根 TabBar 必须恢复显示")
        print("IPAD_IMMEDIATE_PUSH hiddenAfterPush=\(hiddenSnapshot) restored=\(!detailTBC.isTabBarHidden)")
    }
    func testRemovingSearchTabRebuildsTabBarControllerInRootTabView() async throws {
        let defaultsKey = "cc.bili.display.visibleRootTabs.v1"
        let savedVisibleTabs = UserDefaults.standard.object(forKey: defaultsKey)
        let deps = AppDependencies()
        deps.libraryStore.resetVisibleRootTabs()
        defer {
            if let savedVisibleTabs {
                UserDefaults.standard.set(savedVisibleTabs, forKey: defaultsKey)
            } else {
                UserDefaults.standard.removeObject(forKey: defaultsKey)
            }
        }
        let rootView = RootTabView().nativeBottomScrollEdgeBlur().environmentObject(deps).environmentObject(
            deps.sessionStore
        ).environmentObject(deps.libraryStore).environment(deps.libraryStore).environmentObject(deps.homeRecommendDiagnosticsStore)
        let window = try makeHostedWindow(rootView: rootView)
        defer { tearDownWindow(window) }
        await waitUntil(timeout: 3.0) { self.findTabBarController(in: window.rootViewController) != nil }
        try await Task.sleep(for: .milliseconds(500))
        let initialTBC = try XCTUnwrap(findTabBarController(in: window.rootViewController))
        if !initialTBC.tabs.isEmpty {
            XCTAssertTrue(initialTBC.tabs.contains { $0 is UISearchTab })
        } else {
            XCTAssertEqual(initialTBC.tabBar.items?.count ?? initialTBC.viewControllers?.count ?? 0, 4)
        }

        deps.libraryStore.setRootTab(.search, isVisible: false)
        await waitUntil(timeout: 2.0) {
            guard let current = self.findTabBarController(in: window.rootViewController) else { return false }
            return current !== initialTBC
        }
        let rebuiltTBC = try XCTUnwrap(findTabBarController(in: window.rootViewController))
        XCTAssertFalse(rebuiltTBC === initialTBC, "移除搜索 Tab 后必须重建 UITabBarController 以清除残留分离槽位")
        if !rebuiltTBC.tabs.isEmpty {
            XCTAssertFalse(rebuiltTBC.tabs.contains { $0 is UISearchTab })
        } else {
            XCTAssertEqual(rebuiltTBC.tabBar.items?.count ?? rebuiltTBC.viewControllers?.count ?? 0, 3)
        }
        if UIDevice.current.userInterfaceIdiom == .pad {
            XCTAssertEqual(rebuiltTBC.traitCollection.horizontalSizeClass, .compact)
            if let selected = rebuiltTBC.selectedViewController {
                XCTAssertEqual(selected.traitCollection.horizontalSizeClass, .regular)
            }
        }
    }
    func testHidingHomeTabStartsOnFirstVisibleBottomTab() async throws {
        let defaultsKey = "cc.bili.display.visibleRootTabs.v1"
        let savedVisibleTabs = UserDefaults.standard.object(forKey: defaultsKey)
        UserDefaults.standard.set(["dynamic", "mine", "search"], forKey: defaultsKey)
        defer {
            if let savedVisibleTabs {
                UserDefaults.standard.set(savedVisibleTabs, forKey: defaultsKey)
            } else {
                UserDefaults.standard.removeObject(forKey: defaultsKey)
            }
        }
        let deps = AppDependencies()
        XCTAssertEqual(deps.libraryStore.visibleRootTabs, [.dynamic, .mine, .search])
        let rootView = RootTabView().nativeBottomScrollEdgeBlur().environmentObject(deps).environmentObject(
            deps.sessionStore
        ).environmentObject(deps.libraryStore).environment(deps.libraryStore).environmentObject(deps.homeRecommendDiagnosticsStore)
        let window = try makeHostedWindow(rootView: rootView)
        defer { tearDownWindow(window) }
        await waitUntil(timeout: 3.0) { self.findTabBarController(in: window.rootViewController) != nil }
        try await Task.sleep(for: .milliseconds(400))
        let tbc = try XCTUnwrap(findTabBarController(in: window.rootViewController))
        let tabCount = !tbc.tabs.isEmpty ? tbc.tabs.count : (tbc.tabBar.items?.count ?? tbc.viewControllers?.count ?? 0)
        XCTAssertEqual(tabCount, 3)
        XCTAssertEqual(tbc.selectedIndex, 0)
        XCTAssertFalse(tbc.isTabBarHidden)
        if !tbc.tabs.isEmpty {
            XCTAssertFalse(tbc.tabs.contains { $0.title == AppTab.home.title || $0.accessibilityLabel == AppTab.home.title })
        } else if let items = tbc.tabBar.items {
            XCTAssertFalse(items.contains { $0.title == AppTab.home.title || $0.accessibilityLabel == AppTab.home.title })
        }
    }
    func testReorderedTabsWithHomeSecondStartsOnFirstVisibleTab() async throws {
        let defaultsKey = "cc.bili.display.visibleRootTabs.v1"
        let savedVisibleTabs = UserDefaults.standard.object(forKey: defaultsKey)
        UserDefaults.standard.set(["dynamic", "home", "mine", "search"], forKey: defaultsKey)
        defer {
            if let savedVisibleTabs {
                UserDefaults.standard.set(savedVisibleTabs, forKey: defaultsKey)
            } else {
                UserDefaults.standard.removeObject(forKey: defaultsKey)
            }
        }
        let deps = AppDependencies()
        XCTAssertEqual(deps.libraryStore.visibleRootTabs, [.dynamic, .home, .mine, .search])
        let rootView = RootTabView().nativeBottomScrollEdgeBlur().environmentObject(deps).environmentObject(
            deps.sessionStore
        ).environmentObject(deps.libraryStore).environment(deps.libraryStore).environmentObject(deps.homeRecommendDiagnosticsStore)
        let window = try makeHostedWindow(rootView: rootView)
        defer { tearDownWindow(window) }
        await waitUntil(timeout: 3.0) { self.findTabBarController(in: window.rootViewController) != nil }
        try await Task.sleep(for: .milliseconds(400))
        let tbc = try XCTUnwrap(findTabBarController(in: window.rootViewController))
        let tabCount = !tbc.tabs.isEmpty ? tbc.tabs.count : (tbc.tabBar.items?.count ?? tbc.viewControllers?.count ?? 0)
        XCTAssertEqual(tabCount, 4)
        XCTAssertEqual(tbc.selectedIndex, 0)
        XCTAssertFalse(tbc.isTabBarHidden)
    }
    private final class ImmediateDetailDriver: ObservableObject { @Published var path: [String] = [] }
    private struct ImmediateDetailTestHost: View {
        @ObservedObject var driver: ImmediateDetailDriver
        var body: some View {
            TabView {
                Tab("首页", systemImage: "house") {
                    NavigationStack(path: $driver.path) {
                        ScrollView { Text("Home").frame(height: 1500) }
                            .navigationDestination(for: String.self) { _ in
                                ScrollView { Text("Detail").frame(height: 1500) }
                            }
                    }.coordinatesRootTabBarTransitions(
                        isDetailPresented: !driver.path.isEmpty, hidesRootTabBar: false
                    ).environment(\.horizontalSizeClass, .regular)
                }
            }.tabViewStyle(.tabBarOnly)
                .environment(\.horizontalSizeClass, .compact)
                .tabBarMinimizeBehavior(.onScrollDown)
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
    func testSearchTabPopRevealRunsAlongsideTransitionAndKeepsBottomSearchVisible() async throws {
        final class Driver: ObservableObject {
            @Published var selectedTab = 0
            @Published var searchPath: [String] = []
            @Published var query = ""
        }
        struct Host: View {
            @ObservedObject var driver: Driver
            var body: some View {
                TabView(selection: $driver.selectedTab) {
                    Tab("首页", systemImage: "house", value: 0) {
                        NavigationStack { ScrollView { Text("Home").frame(height: 1800) } }
                            .coordinatesRootTabBarTransitions(
                                isDetailPresented: false, hidesRootTabBar: false,
                                displayedTabs: [.home, .dynamic, .search])
                    }
                    Tab("动态", systemImage: "safari", value: 1) {
                        NavigationStack { ScrollView { Text("Dynamic").frame(height: 1800) } }
                            .coordinatesRootTabBarTransitions(
                                isDetailPresented: false, hidesRootTabBar: false,
                                displayedTabs: [.home, .dynamic, .search])
                    }
                    Tab(value: 2, role: .search) {
                        NavigationStack(path: $driver.searchPath) {
                            List { Text("Result 1") }
                                .navigationTitle("搜索")
                                .searchable(text: $driver.query, prompt: "搜索视频")
                                .navigationDestination(for: String.self) { item in
                                    ScrollView { Text("Detail \(item)").frame(height: 1800) }
                                }
                                .coordinatesRootTabBarTransitions(
                                    isDetailPresented: !driver.searchPath.isEmpty, hidesRootTabBar: false,
                                    displayedTabs: [.home, .dynamic, .search])
                        }
                    }
                }
                .tabViewSearchActivation(.searchTabSelection)
                .tabViewStyle(.tabBarOnly)
                .tabBarMinimizeBehavior(.onScrollDown)
                .adaptiveDuoFullscreenChrome(isHidden: true, statusBarHidden: false, persistentOverlaysHidden: false)
            }
        }
        let driver = Driver()
        let window = try makeHostedWindow(rootView: Host(driver: driver))
        defer { tearDownWindow(window) }
        await waitUntil(timeout: 3.0) { self.findTabBarController(in: window.rootViewController) != nil }
        try await Task.sleep(for: .milliseconds(450))
        let tbc = try XCTUnwrap(findTabBarController(in: window.rootViewController))

        // Select Search tab -> push detail -> pop detail -> return to Home
        driver.selectedTab = 2
        try await Task.sleep(for: .milliseconds(600))
        driver.searchPath.append("video1")
        await waitUntil(timeout: 2.0) { tbc.isTabBarHidden }
        XCTAssertTrue(tbc.isTabBarHidden)
        try await Task.sleep(for: .milliseconds(450))
        driver.searchPath.removeLast()
        await waitUntil(timeout: 2.5) { !tbc.isTabBarHidden }
        try await Task.sleep(for: .milliseconds(550))
        XCTAssertFalse(tbc.isTabBarHidden)
        XCTAssertEqual(tbc.tabBar.alpha, 1.0, accuracy: 0.01)
        XCTAssertEqual(tbc.tabBarMinimizeBehavior, .onScrollDown)
        XCTAssertNotNil(tbc.value(forKey: "_observingScrollView"))
        let searchTab = tbc.tabs.first { $0 is UISearchTab } as? UISearchTab
        if let searchTab {
            XCTAssertFalse(searchTab.isHidden)
        }

        // Return to Home: auxiliary search button must stay visible and unselected search controller deactivated
        driver.selectedTab = 0
        try await Task.sleep(for: .milliseconds(600))
        tbc.view.layoutIfNeeded()
        tbc.tabBar.layoutIfNeeded()
        XCTAssertFalse(tbc.isTabBarHidden)
        if let searchTab {
            XCTAssertFalse(searchTab.isHidden)
        }
        if let aux = findAuxiliaryView(in: tbc.tabBar) {
            XCTAssertFalse(aux.isHidden, "返回首页后底部搜索按钮容器不得处于隐藏态")
            XCTAssertGreaterThan(aux.alpha, 0.9, "返回首页后底部搜索按钮透明度必须恢复")
            let platters = aux.subviews.filter { String(describing: type(of: $0)).contains("PlatterView") }
            if !platters.isEmpty {
                XCTAssertTrue(
                    platters.contains { !$0.isHidden && $0.alpha > 0.9 },
                    "返回首页后底部搜索按钮至少应有一个胶囊层可见")
            }
        }
        let searchRootVC = searchTab?.viewController ?? tbc.viewControllers?.last
        if let searchNav = searchRootVC.flatMap({ findNavController(in: $0) }),
            let searchController = searchNav.topViewController?.navigationItem.searchController
        {
            XCTAssertFalse(searchController.isActive, "切离搜索 Tab 后未选中的搜索控制器应自动失活")
        }
    }

    func testReconcileSearchTabAuxiliaryVisibilityHealsHiddenSearchTabAndAuxiliaryButton() async throws {
        let defaultsKey = "cc.bili.display.visibleRootTabs.v1"
        let savedVisibleTabs = UserDefaults.standard.object(forKey: defaultsKey)
        let deps = AppDependencies()
        let savedAxis = deps.libraryStore.duoBarAxis
        deps.libraryStore.resetVisibleRootTabs()
        deps.libraryStore.setDuoBarAxis(.horizontal)
        defer {
            deps.libraryStore.setDuoBarAxis(savedAxis)
            if let savedVisibleTabs {
                UserDefaults.standard.set(savedVisibleTabs, forKey: defaultsKey)
            } else {
                UserDefaults.standard.removeObject(forKey: defaultsKey)
            }
        }
        let rootView = RootTabView()
            .nativeBottomScrollEdgeBlur()
            .environmentObject(deps)
            .environmentObject(deps.sessionStore)
            .environmentObject(deps.libraryStore)
            .environment(deps.libraryStore)
            .environmentObject(deps.homeRecommendDiagnosticsStore)
        let window = try makeHostedWindow(rootView: rootView)
        defer { tearDownWindow(window) }
        await waitUntil(timeout: 3.0) { self.findTabBarController(in: window.rootViewController) != nil }
        try await Task.sleep(for: .milliseconds(600))
        let tbc = try XCTUnwrap(findTabBarController(in: window.rootViewController))
        let searchTab = tbc.tabs.first { $0 is UISearchTab } as? UISearchTab
        let aux = findAuxiliaryView(in: tbc.tabBar)

        // 1. Simulate UIKit leaving UISearchTab hidden & auxiliary search button platters hidden/zero-alpha
        searchTab?.isHidden = true
        if let aux {
            aux.isHidden = true
            aux.alpha = 0
            for sub in aux.subviews where String(describing: type(of: sub)).contains("PlatterView") {
                sub.isHidden = true
                sub.alpha = 0
            }
        }

        // Expecting search tab == false must be a no-op
        RootTabBarPlacementPolicy.reconcileSearchTabAuxiliaryVisibility(on: tbc, expectingSearchTab: false)
        if let searchTab {
            XCTAssertTrue(searchTab.isHidden)
        }
        if let aux {
            XCTAssertTrue(aux.isHidden)
        }

        // Expecting search tab == true on settled Home tab must heal both UISearchTab and auxiliary button
        RootTabBarPlacementPolicy.reconcileSearchTabAuxiliaryVisibility(on: tbc, expectingSearchTab: true)
        if let searchTab {
            XCTAssertFalse(searchTab.isHidden, "稳态自愈应恢复被意外隐藏的 UISearchTab")
        }
        if let aux {
            XCTAssertFalse(aux.isHidden, "稳态自愈应恢复被意外隐藏的 _UITabBarAuxiliaryView")
            XCTAssertEqual(aux.alpha, 1.0, accuracy: 0.01)
            let platters = aux.subviews.filter { String(describing: type(of: $0)).contains("PlatterView") }
            XCTAssertTrue(
                platters.contains { !$0.isHidden && $0.alpha > 0.9 },
                "稳态自愈应恢复与当前底栏展开/折叠态匹配的搜索按钮胶囊层")
        }
    }

    private func findAuxiliaryView(in view: UIView, maxDepth: Int = 3) -> UIView? {
        guard maxDepth > 0 else { return nil }
        for sub in view.subviews {
            if String(describing: type(of: sub)).contains("Auxiliary") { return sub }
        }
        for sub in view.subviews {
            if let found = findAuxiliaryView(in: sub, maxDepth: maxDepth - 1) { return found }
        }
        return nil
    }
    private func findNavController(in vc: UIViewController?) -> UINavigationController? {
        guard let vc else { return nil }
        if let nav = vc as? UINavigationController { return nav }
        for child in vc.children { if let found = findNavController(in: child) { return found } }
        return nil
    }
    private func findTabBarController(in viewController: UIViewController?) -> UITabBarController? {
        guard let viewController else { return nil }
        if let tabBarController = viewController as? UITabBarController { return tabBarController }
        for child in viewController.children { if let found = findTabBarController(in: child) { return found } }
        return nil
    }
}
