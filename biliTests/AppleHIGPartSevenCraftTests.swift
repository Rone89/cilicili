import SwiftUI
import XCTest

@testable import bili

final class AppleHIGPartSevenCraftTests: XCTestCase {
    func testDanmakuComposerAccessibilityPolicyCoversSendEligibilityColorNamesAndContrast() {
        XCTAssertFalse(DanmakuComposerAccessibilityPolicy.canSend(draftText: "你好", isLoggedIn: false, isSubmitting: false))
        XCTAssertFalse(DanmakuComposerAccessibilityPolicy.canSend(draftText: "   ", isLoggedIn: true, isSubmitting: false))
        XCTAssertFalse(DanmakuComposerAccessibilityPolicy.canSend(draftText: "你好", isLoggedIn: true, isSubmitting: true))
        XCTAssertTrue(DanmakuComposerAccessibilityPolicy.canSend(draftText: "前方高能", isLoggedIn: true, isSubmitting: false))

        for rgb in DanmakuSendStylePreference.presetColors {
            let label = DanmakuComposerAccessibilityPolicy.colorAccessibilityName(for: rgb)
            XCTAssertTrue(label.hasPrefix("弹幕颜色 "), "Expected friendly Chinese name for #\(String(rgb, radix: 16))")
            XCTAssertFalse(label.contains("#"), "Preset color should not speak raw hex: \(label)")
        }
        XCTAssertEqual(DanmakuComposerAccessibilityPolicy.colorAccessibilityName(for: 0x12_34_56), "自定义弹幕颜色 #123456")

        XCTAssertTrue(DanmakuComposerAccessibilityPolicy.usesDarkSwatchCheckmark(for: 0xFF_FF_FF))
        XCTAssertTrue(DanmakuComposerAccessibilityPolicy.usesDarkSwatchCheckmark(for: 0xFF_FF_00))
        XCTAssertFalse(DanmakuComposerAccessibilityPolicy.usesDarkSwatchCheckmark(for: 0x22_22_22))
        XCTAssertFalse(DanmakuComposerAccessibilityPolicy.usesDarkSwatchCheckmark(for: 0xFE_03_02))
        XCTAssertTrue(DanmakuComposerAccessibilityPolicy.usesStackedStyleLabels(isAccessibilitySize: true))
        XCTAssertFalse(DanmakuComposerAccessibilityPolicy.usesStackedStyleLabels(isAccessibilitySize: false))
    }

    func testDanmakuSettingsAccessibilityPolicyClampsPreviewFontAndAdaptsColumns() {
        XCTAssertEqual(
            DanmakuSettingsAccessibilityPolicy.previewSummary(
                isDanmakuEnabled: false, displayAreaTitle: "半屏", fontScale: 1.0, opacity: 0.85),
            "弹幕实时预览：弹幕已关闭")
        XCTAssertEqual(
            DanmakuSettingsAccessibilityPolicy.previewSummary(
                isDanmakuEnabled: true, displayAreaTitle: "半屏", fontScale: 1.0, opacity: 0.85),
            "弹幕实时预览：已开启，半屏，字号 100%，不透明度 85%")

        XCTAssertGreaterThanOrEqual(
            DanmakuSettingsAccessibilityPolicy.previewFontSize(fontScale: 0.7, multiplier: 0.9), 11)
        XCTAssertLessThanOrEqual(
            DanmakuSettingsAccessibilityPolicy.previewFontSize(fontScale: 1.45, multiplier: 1.0), 20)
        XCTAssertEqual(DanmakuSettingsAccessibilityPolicy.typeFilterColumnCount(isAccessibilitySize: false), 2)
        XCTAssertEqual(DanmakuSettingsAccessibilityPolicy.typeFilterColumnCount(isAccessibilitySize: true), 1)
        XCTAssertEqual(
            DanmakuSettingsAccessibilityPolicy.presetPillColumnCount(optionCount: 4, isAccessibilitySize: false), 4)
        XCTAssertEqual(
            DanmakuSettingsAccessibilityPolicy.presetPillColumnCount(optionCount: 4, isAccessibilitySize: true), 2)
    }

    func testAccountMessagePresentationPolicyProvidesTitleInlineMuteAndSwipeEligibility() {
        XCTAssertFalse(AccountMessagePresentationPolicy.commentThreadSheetTitle.isEmpty)
        XCTAssertEqual(AccountMessagePresentationPolicy.commentThreadSheetTitle, "评论详情")
        XCTAssertTrue(AccountMessagePresentationPolicy.showsInlineLikeMutedBadge(isLikeNotificationMuted: true))
        XCTAssertFalse(AccountMessagePresentationPolicy.showsInlineLikeMutedBadge(isLikeNotificationMuted: false))
        XCTAssertTrue(AccountMessagePresentationPolicy.supportsSwipeMuteLike(category: .like, serverID: 42))
        XCTAssertFalse(AccountMessagePresentationPolicy.supportsSwipeMuteLike(category: .like, serverID: nil))
        XCTAssertFalse(AccountMessagePresentationPolicy.supportsSwipeMuteLike(category: .reply, serverID: 42))
    }

    func testCommentShareCardLayoutPolicyAdaptsToNarrowScreensWithoutChangingExportWidth() {
        XCTAssertEqual(CommentShareCardLayoutPolicy.exportCardWidth, 350)
        XCTAssertEqual(CommentShareCardLayoutPolicy.previewCardWidth(containerWidth: 430), 350)
        XCTAssertEqual(CommentShareCardLayoutPolicy.previewCardWidth(containerWidth: 375), 343)
        XCTAssertEqual(CommentShareCardLayoutPolicy.previewCardWidth(containerWidth: 320), 288)
        XCTAssertEqual(CommentShareCardLayoutPolicy.previewCardWidth(containerWidth: 200), 240)
        XCTAssertEqual(CommentShareCardLayoutPolicy.previewCardWidth(containerWidth: 0), 350)
    }

    func testKeywordFilterInputValidationPolicyDetectsDuplicatesAndInvalidRegex() {
        XCTAssertNil(KeywordFilterInputValidationPolicy.validationError(draft: "   ", existing: ["广告"], allowsRegex: true))
        XCTAssertEqual(
            KeywordFilterInputValidationPolicy.validationError(draft: "广告", existing: ["广告"], allowsRegex: false),
            "该屏蔽规则已存在")
        XCTAssertEqual(
            KeywordFilterInputValidationPolicy.validationError(draft: "TEST", existing: ["test"], allowsRegex: true),
            "该屏蔽规则已存在")
        XCTAssertEqual(
            KeywordFilterInputValidationPolicy.validationError(draft: "//", existing: [], allowsRegex: true),
            "正则表达式不能为空")
        XCTAssertEqual(
            KeywordFilterInputValidationPolicy.validationError(draft: "/[abc/", existing: [], allowsRegex: true),
            "正则表达式格式无效")
        XCTAssertNil(
            KeywordFilterInputValidationPolicy.validationError(draft: "/抽奖|转赞/", existing: [], allowsRegex: true))
        XCTAssertNil(
            KeywordFilterInputValidationPolicy.validationError(draft: "/[abc/", existing: [], allowsRegex: false))
    }

    func testPlaybackCDNStatusVisualPolicyProvidesNonColorStatusSymbolsAndInfoTipHitTarget() {
        let healthy = PlaybackCDNStatusVisualPolicy.indicator(
            didSucceed: true, isThrottledThroughput: false, isWeakReference: false, isCandidateCompatible: true)
        XCTAssertEqual(healthy.systemImage, "checkmark.circle.fill")
        XCTAssertEqual(healthy.accessibilityState, "线路畅通")

        let throttled = PlaybackCDNStatusVisualPolicy.indicator(
            didSucceed: true, isThrottledThroughput: true, isWeakReference: false, isCandidateCompatible: true)
        XCTAssertEqual(throttled.systemImage, "tortoise.fill")
        XCTAssertEqual(throttled.accessibilityState, "带宽偏低")

        let weakRef = PlaybackCDNStatusVisualPolicy.indicator(
            didSucceed: true, isThrottledThroughput: false, isWeakReference: true, isCandidateCompatible: true)
        XCTAssertEqual(weakRef.systemImage, "info.circle")

        let failed = PlaybackCDNStatusVisualPolicy.indicator(
            didSucceed: false, isThrottledThroughput: false, isWeakReference: false, isCandidateCompatible: false)
        XCTAssertEqual(failed.systemImage, "exclamationmark.triangle.fill")
        XCTAssertEqual(failed.accessibilityState, "线路异常")

        XCTAssertGreaterThanOrEqual(MineSettingsInfoTip.hitTargetSide, 36)
    }
}
