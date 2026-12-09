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
}
