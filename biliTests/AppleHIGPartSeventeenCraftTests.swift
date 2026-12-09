import SwiftUI
import UIKit
import XCTest

@testable import bili

final class AppleHIGPartSeventeenCraftTests: XCTestCase {
    func testSearchPoliciesMeetHitTargetFloorsOrderSemanticsAndApprovedTradeOff() {
        XCTAssertEqual(SearchFilterAndRoutePolicy.minimumControlHeight, 44)
        XCTAssertEqual(SearchFilterAndRoutePolicy.minimumToolbarControlSide, 44)
        XCTAssertEqual(
            SearchFilterAndRoutePolicy.orderAccessibilityValue(supportsOrder: true, selectedOrderTitle: "最多播放"),
            "最多播放")
        XCTAssertEqual(
            SearchFilterAndRoutePolicy.orderAccessibilityValue(supportsOrder: false, selectedOrderTitle: "默认排序"),
            "当前类型不支持排序")

        XCTAssertEqual(SearchPresentationPolicy.minimumChipHeight, 44)
        XCTAssertTrue(SearchPresentationPolicy.showsVideoCoverDurationBadge)
        XCTAssertTrue(SearchPresentationPolicy.showsHotSearchRankNumbers)
        XCTAssertTrue(SearchPresentationPolicy.isTopHotSearchRank(1))
        XCTAssertTrue(SearchPresentationPolicy.isTopHotSearchRank(3))
        XCTAssertFalse(SearchPresentationPolicy.isTopHotSearchRank(0))
        XCTAssertFalse(SearchPresentationPolicy.isTopHotSearchRank(4))

        XCTAssertEqual(SearchLiveBadgePolicy.statusTitle(isLive: true), "直播中")
        XCTAssertEqual(SearchLiveBadgePolicy.statusTitle(isLive: false), "未开播")
        XCTAssertFalse(SearchLiveBadgePolicy.stacksMetaVertically(isAccessibilitySize: false))
        XCTAssertTrue(SearchLiveBadgePolicy.stacksMetaVertically(isAccessibilitySize: true))
    }

    func testUploaderSpacePoliciesMeetHitTargetAndAXTwoByTwoStatGrid() {
        XCTAssertEqual(UploaderSpaceLayoutPolicy.minimumInteractiveHeight, 44)
        XCTAssertEqual(UploaderSpaceLayoutPolicy.statGridColumnCount(isAccessibilitySize: false), 4)
        XCTAssertEqual(UploaderSpaceLayoutPolicy.statGridColumnCount(isAccessibilitySize: true), 2)
    }

    func testAccountLibraryUnreadBadgeWCAGAAContrastAndRowPresentationPolicy() {
        XCTAssertEqual(AccountLibraryPresentationPolicy.minimumControlSide, 44)
        XCTAssertTrue(AccountLibraryPresentationPolicy.showsCoverDurationMicroCapsule)

        let dynamicBadge = AccountLibraryPresentationPolicy.unreadBadgeBackgroundUIColor()
        let lightTraits = UITraitCollection(userInterfaceStyle: .light)
        let darkTraits = UITraitCollection(userInterfaceStyle: .dark)
        let lightHighTraits = UITraitCollection(traitsFrom: [
            lightTraits, UITraitCollection(accessibilityContrast: .high),
        ])
        let darkHighTraits = UITraitCollection(traitsFrom: [
            darkTraits, UITraitCollection(accessibilityContrast: .high),
        ])

        XCTAssertGreaterThanOrEqual(
            AppThemeTintColor.wcagContrastRatio(between: .white, and: dynamicBadge.resolvedColor(with: lightTraits)),
            4.5, "浅色模式媒体库未读红点白字对比度必须达到 WCAG AA 4.5:1")
        XCTAssertGreaterThanOrEqual(
            AppThemeTintColor.wcagContrastRatio(between: .white, and: dynamicBadge.resolvedColor(with: darkTraits)),
            4.5, "深色模式媒体库未读红点白字对比度必须达到 WCAG AA 4.5:1")
        XCTAssertGreaterThanOrEqual(
            AppThemeTintColor.wcagContrastRatio(between: .white, and: dynamicBadge.resolvedColor(with: lightHighTraits)),
            6.0, "增强对比度浅色未读红点应进一步提升对比度")
        XCTAssertGreaterThanOrEqual(
            AppThemeTintColor.wcagContrastRatio(between: .white, and: dynamicBadge.resolvedColor(with: darkHighTraits)),
            5.0, "增强对比度深色未读红点应进一步提升对比度")

        XCTAssertEqual(
            AccountLibraryPresentationPolicy.resumeProgressLabel(resumeTime: 252, totalDuration: 750),
            "看到 04:12 / 12:30")
        XCTAssertEqual(
            AccountLibraryPresentationPolicy.resumeProgressLabel(resumeTime: 252, totalDuration: nil),
            "看到 04:12")
        XCTAssertEqual(
            AccountLibraryPresentationPolicy.resumeProgressLabel(resumeTime: 252, totalDuration: 120),
            "看到 04:12")

        XCTAssertTrue(
            AccountLibraryPresentationPolicy.showsAddToWatchLaterContextAction(isWatchLaterList: false, aid: 1001))
        XCTAssertFalse(
            AccountLibraryPresentationPolicy.showsAddToWatchLaterContextAction(isWatchLaterList: true, aid: 1001))
        XCTAssertFalse(
            AccountLibraryPresentationPolicy.showsAddToWatchLaterContextAction(isWatchLaterList: false, aid: nil))
    }
}
