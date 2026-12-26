import SwiftUI
import UIKit
import XCTest

@testable import bili

final class AppleHIGPartTwentyCraftTests: XCTestCase {
    func testHomeTopBarUnreadAndMarkerPaginationPolicies() {
        let lightTraits = UITraitCollection(userInterfaceStyle: .light)
        let darkTraits = UITraitCollection(userInterfaceStyle: .dark)
        XCTAssertEqual(
            HomeTopBarUnreadPolicy.unreadDotUIColor().resolvedColor(with: lightTraits),
            AccountMessagePresentationPolicy.unreadBadgeBackgroundUIColor().resolvedColor(with: lightTraits))
        XCTAssertEqual(
            HomeTopBarUnreadPolicy.unreadDotUIColor().resolvedColor(with: darkTraits),
            AccountMessagePresentationPolicy.unreadBadgeBackgroundUIColor().resolvedColor(with: darkTraits))

        XCTAssertEqual(HomeTopBarUnreadPolicy.messagesMenuTitle(unreadBadgeText: nil), "消息")
        XCTAssertEqual(HomeTopBarUnreadPolicy.messagesMenuTitle(unreadBadgeText: "  "), "消息")
        XCTAssertEqual(HomeTopBarUnreadPolicy.messagesMenuTitle(unreadBadgeText: "5"), "消息（5）")
        XCTAssertEqual(HomeTopBarUnreadPolicy.messagesMenuTitle(unreadBadgeText: "99+"), "消息（99+）")

        XCTAssertEqual(
            HomeTopBarUnreadPolicy.avatarAccessibilityValue(isLoggedIn: false, unreadBadgeText: "5"), "未登录")
        XCTAssertEqual(
            HomeTopBarUnreadPolicy.avatarAccessibilityValue(isLoggedIn: true, unreadBadgeText: "5"), "有 5 条未读消息")
        XCTAssertEqual(
            HomeTopBarUnreadPolicy.avatarAccessibilityValue(isLoggedIn: true, unreadBadgeText: nil), "全部已读")

        XCTAssertTrue(HomeFeedMarkerAndPaginationPolicy.keepsDoubleColumnGridCard)
        XCTAssertEqual(HomeFeedMarkerAndPaginationPolicy.doubleColumnCardTitle, "上次看到这里")
        XCTAssertEqual(HomeFeedMarkerAndPaginationPolicy.doubleColumnCardSubtitle, "轻点获取新推荐")
        XCTAssertGreaterThanOrEqual(HomeFeedMarkerAndPaginationPolicy.retryFooterMinimumHeight, 44)
        XCTAssertFalse(HomeFeedMarkerAndPaginationPolicy.stacksSingleColumnMarkerText(isAccessibilitySize: false))
        XCTAssertTrue(HomeFeedMarkerAndPaginationPolicy.stacksSingleColumnMarkerText(isAccessibilitySize: true))
    }

    func testDynamicLiveStripAndUPSelectorPolicies() {
        XCTAssertTrue(DynamicLiveStripPresentationPolicy.keepsTapNavigationWithContextFilter)
        XCTAssertTrue(DynamicLiveStripPresentationPolicy.usesDotAndTextLiveBadge)
        XCTAssertGreaterThanOrEqual(DynamicLiveStripPresentationPolicy.upSelectorRowMinimumHeight, 44)
        XCTAssertEqual(DynamicLiveStripPresentationPolicy.itemWidth(isAccessibilitySize: false), 64)
        XCTAssertEqual(DynamicLiveStripPresentationPolicy.itemWidth(isAccessibilitySize: true), 86)
        XCTAssertEqual(DynamicLiveStripPresentationPolicy.nameLineLimit(isAccessibilitySize: false), 1)
        XCTAssertEqual(DynamicLiveStripPresentationPolicy.nameLineLimit(isAccessibilitySize: true), 2)
    }

    func testDynamicWaterfallCardAndContentLayerBadgePolicies() {
        XCTAssertGreaterThanOrEqual(DynamicWaterfallCardPresentationPolicy.footerControlMinimumSize, 44)
        XCTAssertGreaterThanOrEqual(DynamicWaterfallCardPresentationPolicy.footerTapVerticalExpansion, 10)
        XCTAssertEqual(DynamicGridCardMetrics.videoAspectRatio, 16.0 / 9.0, accuracy: 0.0001)
        XCTAssertLessThanOrEqual(
            DynamicGridCardMetrics.metadataRowHeight(for: .large), 20,
            "动态页网格/瀑布流底栏应采用紧凑单行高度对齐首页有边框卡片，避免 44pt 硬撑导致底部大块空白")
        XCTAssertTrue(DynamicWaterfallCardPresentationPolicy.usesMicroCapsuleCoverBadges)
        XCTAssertTrue(DynamicWaterfallCardPresentationPolicy.usesDotAndTextLiveBadge)
        XCTAssertEqual(
            DynamicWaterfallCardPresentationPolicy.cardAccessibilityLabel(
                authorName: "影视飓风", headline: "实测画质", badgeText: "1/6", durationText: "12:30"),
            "影视飓风，1/6，实测画质，时长 12:30")
        XCTAssertEqual(
            DynamicWaterfallCardPresentationPolicy.cardAccessibilityLabel(
                authorName: "未知用户", headline: " ", badgeText: nil, durationText: nil),
            "动态卡片")

        XCTAssertFalse(DynamicContentLayerBadgePolicy.usesLiquidGlassOnContentImages)
        XCTAssertEqual(DynamicContentLayerBadgePolicy.backingOpacity(forcesHighContrast: false), 0.62, accuracy: 0.001)
        XCTAssertEqual(DynamicContentLayerBadgePolicy.backingOpacity(forcesHighContrast: true), 0.88, accuracy: 0.001)
        XCTAssertGreaterThan(
            DynamicContentLayerBadgePolicy.strokeOpacity(forcesHighContrast: true),
            DynamicContentLayerBadgePolicy.strokeOpacity(forcesHighContrast: false))
        XCTAssertGreaterThanOrEqual(DynamicActionBarAccessibilityPolicy.noticeMinimumHitHeight, 44)
        XCTAssertFalse(
            VideoCoverPlayBadgeVisibilityPolicy.showsPlayBadge(showsDurationBadge: true),
            "开启封面时长显示并展示时长徽标时，视频动态封面不应再显示冗余播放图标")
        XCTAssertTrue(
            VideoCoverPlayBadgeVisibilityPolicy.showsPlayBadge(showsDurationBadge: false),
            "未显示封面时长时应保留播放图标以区分视频动态")
    }

    @MainActor
    func testHomeTopBarLeadingTitleSwitcherAndAppStoreGlassAvatarInNavigationBar() async throws {
        XCTAssertEqual(HomeTopBarAvatarLayoutPolicy.glassDiameter, 44, accuracy: 0.001)
        XCTAssertEqual(HomeTopBarAvatarLayoutPolicy.avatarDiameter, 34, accuracy: 0.001)
        XCTAssertTrue(HomeTopBarAvatarLayoutPolicy.usesSystemLiquidGlassPlatter)
        XCTAssertTrue(HomeTopBarAvatarLayoutPolicy.usesNativeBarButtonItemBadge)
        XCTAssertTrue(HomeTopBarAvatarLayoutPolicy.opensMessagesDirectly)
        XCTAssertNil(HomeTopBarAvatarLayoutPolicy.normalizedUnreadBadgeText("50", isLoggedIn: false))
        XCTAssertNil(HomeTopBarAvatarLayoutPolicy.normalizedUnreadBadgeText("  ", isLoggedIn: true))
        XCTAssertEqual(HomeTopBarAvatarLayoutPolicy.normalizedUnreadBadgeText("50", isLoggedIn: true), "50")
        XCTAssertEqual(HomeTopBarAvatarLayoutPolicy.normalizedUnreadBadgeText("99+", isLoggedIn: true), "99+")
        XCTAssertGreaterThan(
            HomeTopBarAvatarLayoutPolicy.borderLineWidth(increasedContrast: true),
            HomeTopBarAvatarLayoutPolicy.borderLineWidth(increasedContrast: false))
        XCTAssertGreaterThan(
            HomeTopBarAvatarLayoutPolicy.borderOpacity(increasedContrast: true),
            HomeTopBarAvatarLayoutPolicy.borderOpacity(increasedContrast: false))

        XCTAssertGreaterThanOrEqual(RootTitleSwitcherPolicy.minimumHitHeight, 44)
        XCTAssertTrue(RootTitleSwitcherPolicy.usesSystemGlassWhenScrolled)
        XCTAssertEqual(
            RootTitleSwitcherPolicy.compactPillHeight,
            HomeTopBarAvatarLayoutPolicy.glassDiameter,
            accuracy: 0.001,
            "滚动后左上切换器液态玻璃胶囊高度必须与右侧同心玻璃头像外径严格一致（44pt）")
        XCTAssertEqual(RootTitleSwitcherPolicy.restingOpacity(for: 0), 1.0, accuracy: 0.001)
        XCTAssertEqual(RootTitleSwitcherPolicy.compactPillOpacity(for: 0), 0.0, accuracy: 0.001)
        XCTAssertEqual(RootTitleSwitcherPolicy.restingOpacity(for: 1), 0.0, accuracy: 0.001)
        XCTAssertEqual(RootTitleSwitcherPolicy.compactPillOpacity(for: 1), 1.0, accuracy: 0.001)

        let deps = AppDependencies()
        let titleState = FeedChromeTitleState()
        let root = NavigationStack {
            Color.clear
                .navigationTitle("")
                .toolbarTitleDisplayMode(.inline)
                .toolbar {
                    HomeTopBar(
                        selection: HomePageSelection.menuOrder[0],
                        titleState: titleState,
                        hiddenTabs: [.dynamic, .mine, .search],
                        actions: .none,
                        liveViewModel: nil,
                        usesDuoVerticalBar: false,
                        onRefreshLive: {},
                        onSelect: { _ in }
                    )
                }
        }
        .environmentObject(deps)
        .environmentObject(deps.sessionStore)
        .environmentObject(deps.libraryStore).environment(deps.libraryStore)
        .environment(\.disablesDuoVerticalBar, true)
        .adaptiveDuoFullscreenChrome(isHidden: true, statusBarHidden: false, persistentOverlaysHidden: false)

        let host = UIHostingController(rootView: root)
        let window = await makeTestWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        let deadline = Date().addingTimeInterval(2.0)
        var resolvedNavBar: UINavigationBar?
        var barButtons: [UIView] = []
        while Date() < deadline {
            host.view.layoutIfNeeded()
            if let navBar = findNavigationBar(in: window) {
                navBar.layoutIfNeeded()
                let controls = visibleToolbarControls(in: navBar)
                    .sorted {
                        $0.convert($0.bounds, to: window).minX < $1.convert($1.bounds, to: window).minX
                    }
                if controls.count >= 2 {
                    resolvedNavBar = navBar
                    barButtons = controls
                    break
                }
            }
            try await Task.sleep(for: .milliseconds(50))
        }

        let navBar = try XCTUnwrap(resolvedNavBar, "应能在 NavigationStack 中找到真实 UINavigationBar")
        XCTAssertEqual(
            barButtons.count,
            2,
            "首页顶栏在推荐模式下应仅有左上标题切换器与右上单颗玻璃头像两枚控件，实际=\(barButtons.map { $0.convert($0.bounds, to: window) })"
        )

        let leadingGroups = navBar.topItem?.leadingItemGroups ?? []
        let leadingItems = leadingGroups.flatMap(\.barButtonItems) + (navBar.topItem?.leftBarButtonItems ?? [])
        XCTAssertEqual(leadingItems.count, 1, "首页左上角必须放置一枚标题切换器 ToolbarItem")
        XCTAssertTrue(
            leadingItems.contains(where: \.hidesSharedBackground),
            "顶部静止态左上角大标题切换器应隐藏共享背景胶囊（hidesSharedBackground == true）"
        )

        let trailingGroups = navBar.topItem?.trailingItemGroups ?? []
        let trailingItems = trailingGroups.flatMap(\.barButtonItems) + (navBar.topItem?.rightBarButtonItems ?? [])
        XCTAssertEqual(trailingItems.count, 1, "推荐模式下右上角应仅保留 1 颗原生系统液态玻璃头像按钮")
        XCTAssertFalse(
            trailingItems.contains(where: \.hidesSharedBackground),
            "右上角头像 ToolbarItem 应交由系统原生 Liquid Glass 承载（hidesSharedBackground == false），避免触发 .automatic 退化为 .hard"
        )

        let leadingTitleFrame = barButtons[0].convert(barButtons[0].bounds, to: window)
        let avatarFrame = barButtons[1].convert(barButtons[1].bounds, to: window)

        XCTAssertLessThan(leadingTitleFrame.maxX, window.bounds.midX, "标题切换器应位于导航栏左半区：\(leadingTitleFrame)")
        XCTAssertGreaterThan(avatarFrame.minX, window.bounds.midX, "玻璃头像按钮应位于导航栏右半区：\(avatarFrame)")
        XCTAssertGreaterThanOrEqual(avatarFrame.width, 34, "系统原生液态玻璃头像宽度应不小于 34pt，实际：\(avatarFrame)")
        XCTAssertGreaterThanOrEqual(avatarFrame.height, 34, "系统原生液态玻璃头像高度应不小于 34pt，实际：\(avatarFrame)")
        XCTAssertLessThanOrEqual(
            abs(leadingTitleFrame.midY - avatarFrame.midY),
            1.5,
            "左上标题切换器（\(leadingTitleFrame.midY)）应与右上玻璃头像（\(avatarFrame.midY)）严格水平中轴对齐"
        )

        // 模拟用户下滑超过紧凑胶囊阈值，验证左上切换器同步切入系统原生 Liquid Glass（hidesSharedBackground == false）
        titleState.update(scrollSum: 44, insetsTop: 106, isRefreshing: false, tracksRefreshInsetInflation: false)
        XCTAssertTrue(titleState.isCompactPillActive)
        let scrolledDeadline = Date().addingTimeInterval(1.5)
        var leadingUsesSystemGlassAfterScroll = false
        while Date() < scrolledDeadline {
            host.view.layoutIfNeeded()
            navBar.layoutIfNeeded()
            let updatedLeading = (navBar.topItem?.leadingItemGroups ?? []).flatMap(\.barButtonItems)
                + (navBar.topItem?.leftBarButtonItems ?? [])
            if !updatedLeading.isEmpty && !updatedLeading.contains(where: \.hidesSharedBackground) {
                leadingUsesSystemGlassAfterScroll = true
                break
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(leadingUsesSystemGlassAfterScroll, "下滑后左上角紧凑胶囊必须切入系统原生 Liquid Glass（hidesSharedBackground == false）")
    }

    @MainActor
    func testHiddenRootPagesUseUnifiedLeadingTitleSwitcherInNavigationBar() async throws {
        let titleState = FeedChromeTitleState()
        let switcher = RootHiddenPageSwitcher(
            currentPage: .dynamic, pages: [.home, .dynamic, .mine, .search], onSelect: { _ in })

        let hiddenRoot = NavigationStack {
            Text("动态内容")
                .navigationTitle("")
                .toolbarTitleDisplayMode(.inline)
                .rootFloatingFeedTitle(AppTab.dynamic.title, state: titleState, accessibilityID: "dynamic.feed.title")
        }
        .environment(\.rootHiddenPageSwitcher, switcher)
        .environment(\.disablesDuoVerticalBar, true)
        .adaptiveDuoFullscreenChrome(isHidden: true, statusBarHidden: false, persistentOverlaysHidden: false)

        let host = UIHostingController(rootView: hiddenRoot)
        let window = await makeTestWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        let deadline = Date().addingTimeInterval(2.0)
        var resolvedNavBar: UINavigationBar?
        while Date() < deadline {
            host.view.layoutIfNeeded()
            if let navBar = findNavigationBar(in: window) {
                navBar.layoutIfNeeded()
                let leadingItems = (navBar.topItem?.leadingItemGroups ?? []).flatMap(\.barButtonItems)
                    + (navBar.topItem?.leftBarButtonItems ?? [])
                if leadingItems.first?.customView?.window === window {
                    resolvedNavBar = navBar
                    break
                }
            }
            try await Task.sleep(for: .milliseconds(50))
        }

        let navBar = try XCTUnwrap(resolvedNavBar, "隐藏根页应渲染真实 UINavigationBar")
        let leadingItems = (navBar.topItem?.leadingItemGroups ?? []).flatMap(\.barButtonItems)
            + (navBar.topItem?.leftBarButtonItems ?? [])
        let trailingItems = (navBar.topItem?.trailingItemGroups ?? []).flatMap(\.barButtonItems)
            + (navBar.topItem?.rightBarButtonItems ?? [])
        XCTAssertEqual(leadingItems.count, 1, "隐藏后的动态页应在左上角提供统一标题切换器")
        XCTAssertTrue(leadingItems.contains(where: \.hidesSharedBackground), "隐藏页左上标题切换器应隐藏共享背景胶囊")
        XCTAssertTrue(trailingItems.isEmpty, "隐藏根页不再在右上角塞入额外的页面切换器按钮")
        let switcherView = try XCTUnwrap(leadingItems.first?.customView, "标题切换器应有实际挂载的视图")
        XCTAssertTrue(switcherView.window === window)
        let switcherFrame = switcherView.convert(switcherView.bounds, to: window)
        XCTAssertLessThan(switcherFrame.maxX, window.bounds.midX, "隐藏页切换器应位于左上角：\(switcherFrame)")
        XCTAssertLessThan(switcherFrame.midY, window.bounds.midY, "隐藏页切换器应位于顶部：\(switcherFrame)")
        XCTAssertGreaterThanOrEqual(switcherFrame.height, 35, "隐藏页切换器应满足导航行高：\(switcherFrame)")
    }

    @MainActor
    func testHomeTopBarSystemGlassAvatarRendersUnclippedNumericBadgeInNavigationBar() async throws {
        let keychain = KeychainStore.inMemory(service: "cc.bili.tests.topbar-badge.\(UUID().uuidString)")
        try keychain.save("test-session", for: "SESSDATA")
        try keychain.save("test-access", for: "ACCESS_KEY")
        try keychain.save(
            "buvid3=test-buvid; DedeUserID=1001; SESSDATA=test-session; bili_jct=test-csrf",
            for: "LOGIN_COOKIE_HEADER")
        try keychain.save(LoginCredentialKind.appSMS.rawValue, for: "LOGIN_CREDENTIAL_KIND")
        let sessionStore = SessionStore(keychain: keychain)
        defer { try? sessionStore.logout() }
        XCTAssertTrue(sessionStore.isLoggedIn)

        let titleState = FeedChromeTitleState()
        titleState.update(scrollSum: 44, insetsTop: 106, isRefreshing: false, tracksRefreshInsetInflation: false)
        let root = NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                VStack(spacing: 12) {
                    RoundedRectangle(cornerRadius: 16).fill(Color.red.opacity(0.65)).frame(height: 180)
                    RoundedRectangle(cornerRadius: 16).fill(Color.blue.opacity(0.55)).frame(height: 180)
                    Spacer()
                }
                .padding(.horizontal, 16)
            }
            .navigationTitle("")
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    HomeTitleSwitcherMenu(
                        selection: HomePageSelection.menuOrder[0],
                        titleState: titleState,
                        hiddenTabs: [.dynamic, .mine, .search],
                        usesToolbarOpticalLeadingInset: false,
                        usesSystemGlassCompactPill: true,
                        onSelect: { _ in },
                        onOpenRootPage: { _ in }
                    )
                }
                ToolbarItem(placement: .topBarTrailing) {
                    HomeTopBarProfileButtonContent(
                        unreadBadgeText: "50",
                        usesVerticalBar: false,
                        action: {},
                        onOpenMessages: {}
                    )
                }
            }
        }
        .environmentObject(sessionStore)
        .environment(\.disablesDuoVerticalBar, true)
        .adaptiveDuoFullscreenChrome(isHidden: true, statusBarHidden: false, persistentOverlaysHidden: false)

        let host = UIHostingController(rootView: root)
        let window = await makeTestWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 420))
        window.overrideUserInterfaceStyle = .dark
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        let deadline = Date().addingTimeInterval(2.0)
        var resolvedNavBar: UINavigationBar?
        var barButtons: [UIView] = []
        while Date() < deadline {
            host.view.layoutIfNeeded()
            if let navBar = findNavigationBar(in: window) {
                navBar.layoutIfNeeded()
                let controls = visibleToolbarControls(in: navBar)
                    .sorted {
                        $0.convert($0.bounds, to: window).minX < $1.convert($1.bounds, to: window).minX
                    }
                if controls.count >= 2 {
                    resolvedNavBar = navBar
                    barButtons = controls
                    break
                }
            }
            try await Task.sleep(for: .milliseconds(50))
        }

        let navBar = try XCTUnwrap(resolvedNavBar)
        let trailingItems = (navBar.topItem?.trailingItemGroups ?? []).flatMap(\.barButtonItems)
            + (navBar.topItem?.rightBarButtonItems ?? [])
        let leadingItems = (navBar.topItem?.leadingItemGroups ?? []).flatMap(\.barButtonItems)
            + (navBar.topItem?.leftBarButtonItems ?? [])
        XCTAssertEqual(leadingItems.count, 1)
        XCTAssertEqual(trailingItems.count, 1)
        XCTAssertFalse(trailingItems.contains(where: \.hidesSharedBackground))
        XCTAssertNil(trailingItems.first?.menu, "右上角头像应改为直接进入消息页的原生按钮，不再弹 Menu 触发角标形变延迟")
        XCTAssertEqual(trailingItems.first?.badge?.stringValue, "50", "未读数字角标必须直接绑定到原生 UIBarButtonItem.badge 以免变半透明或在菜单变形时被玻璃蒙版切割")
        XCTAssertEqual(barButtons.count, 2)
        let leadingFrame = barButtons[0].convert(barButtons[0].bounds, to: window)
        let trailingFrame = barButtons[1].convert(barButtons[1].bounds, to: window)
        XCTAssertGreaterThanOrEqual(trailingFrame.height, 34, "右上角直达消息头像视图高度应不小于 34pt：\(trailingFrame)")
        XCTAssertLessThanOrEqual(abs(leadingFrame.midY - trailingFrame.midY), 1.5)
    }

    @MainActor
    private func makeTestWindow(frame: CGRect) async -> UIWindow {
        let deadline = Date().addingTimeInterval(3.0)
        while Date() < deadline {
            if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
                let window = UIWindow(windowScene: scene)
                window.frame = frame
                return window
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return UIWindow(frame: frame)
    }

    @MainActor
    private func findNavigationBar(in view: UIView) -> UINavigationBar? {
        if let navBar = view as? UINavigationBar { return navBar }
        for subview in view.subviews {
            if let match = findNavigationBar(in: subview) { return match }
        }
        return nil
    }

    @MainActor
    private func visibleToolbarControls(in navBar: UINavigationBar) -> [UIView] {
        let controls = collectToolbarItemViews(in: navBar).filter { view in
            guard view.bounds.width >= 20, view.bounds.height >= 20 else { return false }
            let frame = view.convert(view.bounds, to: navBar)
            guard navBar.bounds.contains(CGPoint(x: frame.midX, y: frame.midY)) else { return false }
            var ancestor: UIView? = view
            while let current = ancestor {
                if current.isHidden || current.alpha <= 0.01 { return false }
                if current === navBar { return true }
                ancestor = current.superview
            }
            return false
        }
        // UIKit can expose both a custom view and its enclosing control for
        // the same item. Keep the outer view for overlapping representations.
        let largestFirst = controls.sorted {
            $0.bounds.width * $0.bounds.height > $1.bounds.width * $1.bounds.height
        }
        var distinct: [UIView] = []
        for control in largestFirst {
            let frame = control.convert(control.bounds, to: navBar)
            let covered = distinct.contains { existing in
                let other = existing.convert(existing.bounds, to: navBar)
                let overlap = frame.intersection(other)
                return !overlap.isNull && overlap.width * overlap.height >= 0.9 * frame.width * frame.height
            }
            if !covered { distinct.append(control) }
        }
        return distinct
    }

    @MainActor
    private func collectToolbarItemViews(in navBar: UINavigationBar) -> [UIView] {
        var result = collectToolbarButtonViews(in: navBar)
        let items =
            (navBar.topItem?.leadingItemGroups ?? []).flatMap(\.barButtonItems)
            + (navBar.topItem?.leftBarButtonItems ?? [])
            + (navBar.topItem?.trailingItemGroups ?? []).flatMap(\.barButtonItems)
            + (navBar.topItem?.rightBarButtonItems ?? [])
        for item in items {
            guard let customView = item.customView, customView.window != nil else { continue }
            let alreadyCovered = result.contains { existing in
                existing === customView || customView.isDescendant(of: existing) || existing.isDescendant(of: customView)
            }
            if !alreadyCovered {
                result.append(customView)
            }
        }
        return result
    }

    @MainActor
    private func collectToolbarButtonViews(in view: UIView) -> [UIView] {
        var result: [UIView] = []
        if view is UIControl {
            result.append(view)
            return result
        }
        for subview in view.subviews {
            result.append(contentsOf: collectToolbarButtonViews(in: subview))
        }
        return result
    }
}
