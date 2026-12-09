import SwiftUI
import XCTest

@testable import bili

final class AppleHIGPartNineteenCraftTests: XCTestCase {
    func testAuthPresentationPolicyMeetsHitTargetAndAXStackingContracts() {
        XCTAssertEqual(AuthPresentationPolicy.minimumButtonHeight, 44)
        XCTAssertFalse(AuthPresentationPolicy.stacksQRCodePrimaryActionsVertically(isAccessibilitySize: false))
        XCTAssertTrue(AuthPresentationPolicy.stacksQRCodePrimaryActionsVertically(isAccessibilitySize: true))
    }

    func testResourceCachePresentationPolicyUnifiesTitleAndComputesNonOverflowingSegmentWidths() {
        XCTAssertTrue(ResourceCachePresentationPolicy.offersUserCategoryClearActions)
        XCTAssertEqual(ResourceCachePresentationPolicy.navigationTitle(isDeveloperMode: false), "缓存管理")
        XCTAssertEqual(ResourceCachePresentationPolicy.navigationTitle(isDeveloperMode: true), "资源缓存管理")

        let empty = ResourceCacheCategoryBreakdown(imageBytes: 0, videoBytes: 0, otherBytes: 0)
        let emptyWidths = ResourceCachePresentationPolicy.segmentWidths(totalWidth: 300, spacing: 2, breakdown: empty)
        XCTAssertEqual(emptyWidths.image, 0)
        XCTAssertEqual(emptyWidths.video, 0)
        XCTAssertEqual(emptyWidths.other, 0)

        let skewed = ResourceCacheCategoryBreakdown(imageBytes: 1_000_000, videoBytes: 500_000, otherBytes: 1)
        let widths = ResourceCachePresentationPolicy.segmentWidths(totalWidth: 300, spacing: 2, breakdown: skewed)
        XCTAssertGreaterThan(widths.image, 0)
        XCTAssertGreaterThan(widths.video, 0)
        XCTAssertGreaterThan(widths.other, 0)
        XCTAssertLessThanOrEqual(
            widths.image + widths.video + widths.other + 4, 300.01,
            "三段缓存柱状图总宽加间距不得超出容器宽度导致截断")
    }

    func testPrivacyAndGlobalFoundationPoliciesCoverAllStatusStatesAndAccessibilityFloors() {
        XCTAssertEqual(MinePrivacyPresentationPolicy.navigationTitle, "隐私设置")
        XCTAssertTrue(MinePrivacyPresentationPolicy.showsTopStatusSummary)

        let standard = MinePrivacyPresentationPolicy.statusSummary(incognito: false, guestRecommend: false)
        let incognitoOnly = MinePrivacyPresentationPolicy.statusSummary(incognito: true, guestRecommend: false)
        let guestOnly = MinePrivacyPresentationPolicy.statusSummary(incognito: false, guestRecommend: true)
        let both = MinePrivacyPresentationPolicy.statusSummary(incognito: true, guestRecommend: true)
        XCTAssertFalse(standard.isProtected)
        XCTAssertTrue(incognitoOnly.isProtected)
        XCTAssertTrue(guestOnly.isProtected)
        XCTAssertTrue(both.isProtected)
        XCTAssertEqual(Set([standard.title, incognitoOnly.title, guestOnly.title, both.title]).count, 4)

        XCTAssertEqual(ContentStateSurfacePolicy.minimumRetryButtonHeight, 44)
        XCTAssertEqual(
            ContentStateSurfacePolicy.surfaceOpacity(highContrast: false, reduceTransparency: false),
            0.78, accuracy: 0.001)
        XCTAssertEqual(
            ContentStateSurfacePolicy.surfaceOpacity(highContrast: true, reduceTransparency: false),
            1.0, accuracy: 0.001)
        XCTAssertEqual(
            ContentStateSurfacePolicy.surfaceOpacity(highContrast: false, reduceTransparency: true),
            1.0, accuracy: 0.001)

        XCTAssertEqual(VideoDetailNoticePresentationPolicy.minimumNoticeHeight, 44)
    }
}
