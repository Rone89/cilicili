import SwiftUI
import UIKit
import XCTest

@testable import bili

final class AppleHIGPartSixteenCraftTests: XCTestCase {
    private func composite(_ foreground: UIColor, over background: UIColor) -> UIColor {
        var fgR: CGFloat = 0
        var fgG: CGFloat = 0
        var fgB: CGFloat = 0
        var fgA: CGFloat = 0
        foreground.getRed(&fgR, green: &fgG, blue: &fgB, alpha: &fgA)
        var bgR: CGFloat = 0
        var bgG: CGFloat = 0
        var bgB: CGFloat = 0
        var bgA: CGFloat = 0
        background.getRed(&bgR, green: &bgG, blue: &bgB, alpha: &bgA)
        return UIColor(
            red: fgR * fgA + bgR * (1 - fgA),
            green: fgG * fgA + bgG * (1 - fgA),
            blue: fgB * fgA + bgB * (1 - fgA),
            alpha: 1)
    }

    func testMinePresentationPolicyAndUnifiedSearchCatalogTitles() {
        XCTAssertEqual(MinePresentationPolicy.minimumInteractiveHitHeight, 44)
        XCTAssertEqual(MinePresentationPolicy.loginCardCornerRadius, 14)
        XCTAssertEqual(MinePresentationPolicy.copyableUIDString(mid: 28_491_032), "28491032")
        XCTAssertNil(MinePresentationPolicy.copyableUIDString(mid: 0))
        XCTAssertNil(MinePresentationPolicy.copyableUIDString(mid: nil))

        XCTAssertEqual(
            MinePresentationPolicy.accountActionChipTitle(accountCount: 1, copiedUID: nil),
            "UID / 切换")
        XCTAssertEqual(
            MinePresentationPolicy.accountActionChipTitle(accountCount: 3, copiedUID: nil),
            "切换 (3)")
        XCTAssertEqual(
            MinePresentationPolicy.accountActionChipTitle(accountCount: 1, copiedUID: "28491032"),
            "已复制 28491032")

        let playbackItem = MineSearchCatalog.items.first { $0.id == "playback-settings" }
        XCTAssertEqual(playbackItem?.title, MineOverlayRoute.playbackSettings.navigationDisplayTitle)
        XCTAssertTrue(MineSearchCatalog.search("播放偏好").contains { $0.id == "playback-settings" })

        let filterItem = MineSearchCatalog.items.first { $0.id == "content-filter-settings" }
        XCTAssertEqual(filterItem?.title, ContentFilterPresentationPolicy.navigationTitle)
        XCTAssertTrue(MineSearchCatalog.search("内容屏蔽").contains { $0.id == "content-filter-settings" })

        let cacheItem = MineSearchCatalog.items.first { $0.id == "cache-settings" }
        XCTAssertEqual(cacheItem?.title, MineOverlayRoute.cacheSettings.navigationDisplayTitle)
        XCTAssertTrue(MineSearchCatalog.search("缓存空间与清理").contains { $0.id == "cache-settings" })
    }

    func testAccountMessageUnreadBadgeContrastAndAvatarHitTargetFloor() {
        XCTAssertEqual(AccountMessagePresentationPolicy.avatarMinimumHitSide, 44)

        let lightBadge = AppThemeTintColor.staticUIColor(hex: AccountMessagePresentationPolicy.unreadBadgeLightHex)
        let darkBadge = AppThemeTintColor.staticUIColor(hex: AccountMessagePresentationPolicy.unreadBadgeDarkHex)
        XCTAssertGreaterThanOrEqual(
            AppThemeTintColor.wcagContrastRatio(between: .white, and: lightBadge), 4.5,
            "浅色模式 11pt 未读红点白字对比度必须达到 WCAG AA 4.5:1")
        XCTAssertGreaterThanOrEqual(
            AppThemeTintColor.wcagContrastRatio(between: .white, and: darkBadge), 4.5,
            "深色模式 11pt 未读红点白字对比度必须达到 WCAG AA 4.5:1")
    }

    func testContentFilterAndUpdateSheetPolicies() {
        XCTAssertEqual(ContentFilterPresentationPolicy.navigationTitle, "内容过滤")
        XCTAssertEqual(ContentFilterPresentationPolicy.minimumDeleteHitSide, 44)
        XCTAssertEqual(ContentFilterPresentationPolicy.minimumViewCountOptionTitle(0), "不过滤")
        XCTAssertEqual(ContentFilterPresentationPolicy.minimumViewCountOptionTitle(5_000), "5000播放")
        XCTAssertEqual(ContentFilterPresentationPolicy.minimumViewCountOptionTitle(10_000), "1.0万播放")
        XCTAssertEqual(ContentFilterPresentationPolicy.minimumViewCountOptionTitle(100_000), "10.0万播放")

        XCTAssertFalse(AppUpdateSheetLayoutPolicy.stacksFooterActionsVertically(isAccessibilitySize: false))
        XCTAssertTrue(AppUpdateSheetLayoutPolicy.stacksFooterActionsVertically(isAccessibilitySize: true))
    }

    func testVideoCoverLegibilityPolicyWCAGContrastOnPureWhiteAndAXWidth() {
        XCTAssertTrue(VideoCoverLegibilityPolicy.usesMicroCapsuleInStandardMode)

        let standardAlpha = VideoCoverLegibilityPolicy.resolvedCapsuleBackingOpacity(forcesHighContrast: false)
        let highContrastAlpha = VideoCoverLegibilityPolicy.resolvedCapsuleBackingOpacity(forcesHighContrast: true)
        let standardOverWhite = composite(UIColor.black.withAlphaComponent(standardAlpha), over: .white)
        let highOverWhite = composite(UIColor.black.withAlphaComponent(highContrastAlpha), over: .white)

        XCTAssertGreaterThanOrEqual(
            AppThemeTintColor.wcagContrastRatio(between: .white, and: standardOverWhite), 5.8,
            "纯白封面上常规暗底微胶囊白字对比度必须稳定 ≥ 5.8:1")
        XCTAssertGreaterThanOrEqual(
            AppThemeTintColor.wcagContrastRatio(between: .white, and: highOverWhite), 14.0,
            "增强对比度/降低透明度模式下实底胶囊白字对比度必须 ≥ 14:1")

        XCTAssertEqual(
            VideoCoverLegibilityPolicy.resolvedBottomScrimOpacity(baseOpacity: 0.58, forcesHighContrast: false),
            0.58, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(
            VideoCoverLegibilityPolicy.resolvedBottomScrimOpacity(baseOpacity: 0.58, forcesHighContrast: true),
            0.78)

        XCTAssertEqual(
            VideoCoverLegibilityPolicy.resolvedDurationMaxWidth(baseMaxWidth: 96, isAccessibilitySize: false), 96)
        XCTAssertNil(
            VideoCoverLegibilityPolicy.resolvedDurationMaxWidth(baseMaxWidth: 96, isAccessibilitySize: true),
            "AX 大字号下不得用 96pt 裁切长视频时长")
    }
}
