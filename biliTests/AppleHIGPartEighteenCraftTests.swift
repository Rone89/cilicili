import SwiftUI
import UIKit
import XCTest

@testable import bili

final class AppleHIGPartEighteenCraftTests: XCTestCase {
    func testPrivateMessageUnreadBadgesMeetWCAGAAContrastForBothNormalAndMutedSessions() {
        XCTAssertEqual(PrivateMessageSessionPresentationPolicy.minimumInteractiveHeight, 44)
        XCTAssertTrue(PrivateMessageSessionPresentationPolicy.usesMutedGrayUnreadBadge)

        let normalBadge = PrivateMessageSessionPresentationPolicy.unreadBadgeBackgroundUIColor(isMuted: false)
        let mutedBadge = PrivateMessageSessionPresentationPolicy.unreadBadgeBackgroundUIColor(isMuted: true)

        let light = UITraitCollection(userInterfaceStyle: .light)
        let dark = UITraitCollection(userInterfaceStyle: .dark)
        let lightHigh = UITraitCollection(traitsFrom: [light, UITraitCollection(accessibilityContrast: .high)])
        let darkHigh = UITraitCollection(traitsFrom: [dark, UITraitCollection(accessibilityContrast: .high)])

        for (label, traits) in [("浅色", light), ("深色", dark), ("浅色强对比", lightHigh), ("深色强对比", darkHigh)] {
            let resolvedNormal = normalBadge.resolvedColor(with: traits)
            let resolvedMuted = mutedBadge.resolvedColor(with: traits)
            XCTAssertGreaterThanOrEqual(
                AppThemeTintColor.wcagContrastRatio(between: .white, and: resolvedNormal), 4.5,
                "\(label)普通私信未读红点必须达到 WCAG AA 4.5:1")
            XCTAssertGreaterThanOrEqual(
                AppThemeTintColor.wcagContrastRatio(between: .white, and: resolvedMuted), 4.5,
                "\(label)免打扰私信深灰未读胶囊必须达到 WCAG AA 4.5:1")
            XCTAssertNotEqual(resolvedNormal, resolvedMuted, "\(label)下免打扰灰点应与普通红点明显区分")
        }
    }

    func testSettingsAndPlaybackPoliciesMeetHitTargetPreviewAndInlineAV1Contracts() {
        XCTAssertEqual(MineSettingsPresentationPolicy.minimumControlHeight, 44)
        XCTAssertEqual(MineSettingsInfoTip.hitTargetSide, 44)
        XCTAssertTrue(MineSettingsPresentationPolicy.showsManualFontSizePreview)
        XCTAssertEqual(MineSettingsPresentationPolicy.subtitleLineLimit(isAccessibilitySize: false), 1)
        XCTAssertEqual(MineSettingsPresentationPolicy.subtitleLineLimit(isAccessibilitySize: true), 2)
        XCTAssertTrue(PlaybackDiagnosticsPresentationPolicy.usesInlineAV1HardwareProbeDetail)
    }

    func testComposerViewerAndArticlePoliciesMeetHitTargetRemoveBottomDotsAndEstimateReadingTime() {
        XCTAssertFalse(ZoomyViewerInteractionPolicy.showsBottomDotPageIndicator)
        XCTAssertEqual(ZoomyViewerInteractionPolicy.minimumControlSide, 44)

        XCTAssertEqual(RichCommentComposerTouchPolicy.minimumToolControlSide, 44)
        XCTAssertEqual(RichCommentComposerTouchPolicy.minimumCloseButtonHeight, 44)

        XCTAssertEqual(ArticleDetailPresentationPolicy.minimumInteractiveHeight, 44)
        XCTAssertNil(ArticleDetailPresentationPolicy.estimatedReadingMinutes(wordCount: nil))
        XCTAssertNil(ArticleDetailPresentationPolicy.estimatedReadingMinutes(wordCount: 0))
        XCTAssertEqual(ArticleDetailPresentationPolicy.estimatedReadingMinutes(wordCount: 150), 1)
        XCTAssertEqual(ArticleDetailPresentationPolicy.estimatedReadingMinutes(wordCount: 1_680), 5)
        XCTAssertEqual(
            ArticleDetailPresentationPolicy.wordCountAndReadingTimeSummary(wordCount: 1_680),
            "1680 字 · 约 5 分钟阅读")
    }
}
