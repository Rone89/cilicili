import SwiftUI
import XCTest

@testable import bili

final class AppleHIGPartTwelveCraftTests: XCTestCase {
    @MainActor func testClearGlassLegibilityAndSeekPreviewFormatterProvideDimmingDeltaAndFineScrubHints() {
        XCTAssertEqual(PlayerClearGlassLegibilityPolicy.dimmingBackingOpacity, 0.35, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(PlayerClearGlassLegibilityPolicy.reducedTransparencyBackingOpacity, 0.80)
        XCTAssertGreaterThanOrEqual(PlayerClearGlassLegibilityPolicy.reducedTransparencyBorderOpacity, 0.35)

        XCTAssertNil(PlayerSeekPreviewFormatter.formattedDelta(currentTime: 120.2, anchorTime: 120.1))
        XCTAssertEqual(PlayerSeekPreviewFormatter.formattedDelta(currentTime: 258, anchorTime: 240), "+00:18")
        XCTAssertEqual(PlayerSeekPreviewFormatter.formattedDelta(currentTime: 175, anchorTime: 240), "-01:05")
        XCTAssertEqual(PlayerSeekPreviewFormatter.formattedDelta(currentTime: 3723, anchorTime: 0), "+1:02:03")

        XCTAssertNil(PlayerSeekPreviewFormatter.fineScrubHint(for: 1.0))
        XCTAssertEqual(PlayerSeekPreviewFormatter.fineScrubHint(for: 0.5), "精细拖动 · 0.5× 半速定位")
        XCTAssertEqual(PlayerSeekPreviewFormatter.fineScrubHint(for: 0.25), "逐帧微调 · 0.25× 精确定位")

        let model = PlayerSeekPreviewModel()
        model.beginScrub(api: nil, context: nil, source: .nativeProgress, progress: 0.20, duration: 600)
        model.updateScrub(progress: 0.25, duration: 600)
        model.updateFineScrubScale(0.5)
        XCTAssertEqual(model.presentation?.deltaText, "+00:30")
        XCTAssertEqual(model.presentation?.fineScrubHintText, "精细拖动 · 0.5× 半速定位")
        model.endScrub()
        XCTAssertNil(model.presentation)
    }

    func testSponsorBlockSkipNoticeAndFeedbackPolicySupportAutoDismissAndAssistiveExtension() {
        let notice = SponsorBlockSkipNotice(
            segmentID: "seg-1",
            categoryTitle: "赞助",
            fromTime: 84.0,
            toTime: 102.2
        )
        XCTAssertEqual(notice.skippedSeconds, 18)
        XCTAssertEqual(notice.displayText, "已跳过赞助（18秒）")
        XCTAssertEqual(notice.undoActionTitle, "撤回")
        XCTAssertEqual(notice.accessibilityAnnouncement, "已跳过赞助 18 秒，可轻点撤回")

        let fallbackNotice = SponsorBlockSkipNotice(
            segmentID: "seg-2",
            categoryTitle: "   ",
            fromTime: 10.0,
            toTime: 10.1
        )
        XCTAssertEqual(fallbackNotice.skippedSeconds, 1)
        XCTAssertEqual(fallbackNotice.displayText, "已跳过空降片段（1秒）")

        XCTAssertEqual(
            PlayerSponsorBlockSkipFeedbackPolicy.autoDismissDuration(isAssistiveTechnologyActive: false),
            5.0)
        XCTAssertEqual(
            PlayerSponsorBlockSkipFeedbackPolicy.autoDismissDuration(isAssistiveTechnologyActive: true),
            8.0)
    }

    func testCollapsedHeaderFormatterAndPinnedProgressBarExpandMetrics() {
        XCTAssertNil(VideoDetailCollapsedHeaderFormatter.progressSubtitle(currentTime: 0.2, duration: 728))
        XCTAssertNil(VideoDetailCollapsedHeaderFormatter.progressSubtitle(currentTime: 120, duration: nil))
        XCTAssertNil(VideoDetailCollapsedHeaderFormatter.progressSubtitle(currentTime: 120, duration: 0))
        XCTAssertEqual(
            VideoDetailCollapsedHeaderFormatter.progressSubtitle(currentTime: 258, duration: 728),
            "已看至 04:18 / 12:08")

        XCTAssertEqual(VideoDetailPinnedProgressBar.visibleHeight, 3)
        XCTAssertEqual(VideoDetailPinnedProgressBar.expandedVisibleHeight, 7)
        XCTAssertGreaterThan(VideoDetailPinnedProgressBar.expandedVisibleHeight, VideoDetailPinnedProgressBar.visibleHeight)
    }

    func testCommentHeaderTouchTargetsDisabledAccessPolicyAndFooterFailureRetryState() {
        XCTAssertGreaterThanOrEqual(CommentHeaderMetrics.controlMinHeight, 44)
        XCTAssertEqual(VideoDetailToolbarSegmentedPickerView.toolbarWidth, 180)

        XCTAssertEqual(
            CommentComposerAccessPolicy.resolvedDisabledPlaceholder(rootText: nil),
            "当前评论区暂不支持发表评论")
        XCTAssertEqual(
            CommentComposerAccessPolicy.resolvedDisabledPlaceholder(rootText: "  UP 主已关闭评论  "),
            "UP 主已关闭评论")
        XCTAssertNil(CommentComposerAccessPolicy.normalizedCountText("   "))
        XCTAssertEqual(CommentComposerAccessPolicy.normalizedCountText(" 1.2万 "), "1.2万")

        let unlockedSnapshot = VideoDetailCommentsRenderSnapshot(inputDisable: false, inputDisableText: nil)
        let lockedSnapshot = VideoDetailCommentsRenderSnapshot(inputDisable: true, inputDisableText: "UP 主精选评论")
        XCTAssertNotEqual(unlockedSnapshot.changeSignature, lockedSnapshot.changeSignature)

        let foldCard = CommentFoldCard(bottomText: "展开被折叠评论", pageSize: 20, offset: "fold-1")
        XCTAssertEqual(
            CommentListFooterDisplayState.resolve(
                loadMoreState: .failed("网络超时"),
                hasMoreComments: true,
                foldCard: foldCard,
                isLoadingFoldedComments: false),
            .failedMore("网络超时"))
    }
}
