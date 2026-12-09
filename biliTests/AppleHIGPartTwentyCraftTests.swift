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
    }

    @MainActor
    func testHomeTopBarAvatarLayoutPolicyAndVerticalCenterAlignmentInNavigationBar() async throws {
        XCTAssertEqual(HomeTopBarAvatarLayoutPolicy.avatarDiameter, 36, accuracy: 0.001)
        XCTAssertTrue(HomeTopBarAvatarLayoutPolicy.separatesFromModeMenuWithSpacer)
        XCTAssertTrue(HomeTopBarAvatarLayoutPolicy.hidesSharedGlassBackground)
        XCTAssertGreaterThan(
            HomeTopBarAvatarLayoutPolicy.borderLineWidth(increasedContrast: true),
            HomeTopBarAvatarLayoutPolicy.borderLineWidth(increasedContrast: false))
        XCTAssertGreaterThan(
            HomeTopBarAvatarLayoutPolicy.borderOpacity(increasedContrast: true),
            HomeTopBarAvatarLayoutPolicy.borderOpacity(increasedContrast: false))

        let deps = AppDependencies()
        let titleState = FeedChromeTitleState()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let root = NavigationStack {
            Color.clear
                .navigationTitle("")
                .toolbarTitleDisplayMode(.inline)
                .toolbar {
                    HomeTopBar(
                        selection: HomePageSelection.menuOrder[0],
                        titleState: titleState,
                        hiddenTabs: [],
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
        .environmentObject(deps.libraryStore)

        let host = UIHostingController(rootView: root)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        let deadline = Date().addingTimeInterval(2.0)
        var resolvedNavBar: UINavigationBar?
        var trailingButtons: [UIView] = []
        while Date() < deadline {
            host.view.layoutIfNeeded()
            if let navBar = findNavigationBar(in: window) {
                navBar.layoutIfNeeded()
                let controls = collectToolbarButtonViews(in: navBar)
                    .filter { $0.bounds.width >= 20 && $0.bounds.height >= 20 && !$0.isHidden && $0.alpha > 0.01 }
                    .sorted {
                        $0.convert($0.bounds, to: window).minX < $1.convert($1.bounds, to: window).minX
                    }
                if controls.count >= 2 {
                    resolvedNavBar = navBar
                    trailingButtons = controls
                    break
                }
            }
            try await Task.sleep(for: .milliseconds(50))
        }

        let navBar = try XCTUnwrap(resolvedNavBar, "应能在 NavigationStack 中找到真实 UINavigationBar")
        XCTAssertGreaterThanOrEqual(
            trailingButtons.count,
            2,
            "顶栏右侧应存在模式切换与头像两枚工具栏按钮，实际=\(trailingButtons.map { $0.convert($0.bounds, to: window) })"
        )
        let trailingGroups = navBar.topItem?.trailingItemGroups ?? []
        let trailingItems = trailingGroups.flatMap(\.barButtonItems) + (navBar.topItem?.rightBarButtonItems ?? [])
        XCTAssertTrue(
            trailingItems.contains(where: \.hidesSharedBackground),
            "方案 A 下独立头像 ToolbarItem 必须启用 sharedBackgroundVisibility(.hidden)（hidesSharedBackground == true），groups=\(trailingGroups.count), items=\(trailingItems)"
        )

        let modeFrame = trailingButtons[trailingButtons.count - 2].convert(
            trailingButtons[trailingButtons.count - 2].bounds, to: window)
        let avatarFrame = trailingButtons[trailingButtons.count - 1].convert(
            trailingButtons[trailingButtons.count - 1].bounds, to: window)

        XCTAssertGreaterThanOrEqual(avatarFrame.width, 35, "独立圆形头像宽度应不小于 36pt，实际：\(avatarFrame)")
        XCTAssertGreaterThanOrEqual(avatarFrame.height, 35, "独立圆形头像高度应不小于 36pt，实际：\(avatarFrame)")
        XCTAssertLessThanOrEqual(
            abs(modeFrame.midY - avatarFrame.midY),
            1.5,
            "顶栏头像垂直中轴线（\(avatarFrame.midY)）必须与左侧模式切换圆钮中轴线（\(modeFrame.midY)）严格对齐；mode=\(modeFrame), avatar=\(avatarFrame)"
        )
        XCTAssertGreaterThan(
            avatarFrame.minX,
            modeFrame.maxX - 1.0,
            "经 ToolbarSpacer(.fixed) 分组后，头像应独立位于模式切换圆钮右侧；mode=\(modeFrame), avatar=\(avatarFrame)"
        )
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
