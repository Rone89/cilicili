import SwiftUI
import XCTest

@testable import bili

final class AppleHIGPartElevenCraftTests: XCTestCase {
    func testVideoDetailSelectionPresentationPolicyUnifiesCountsAdaptsAXCoverAndValues() {
        XCTAssertEqual(
            VideoDetailSelectionPresentationPolicy.resolvedSheetTitle(sectionTitle: "全部分P", itemCount: 24),
            "全部分P（24）")
        XCTAssertEqual(
            VideoDetailSelectionPresentationPolicy.resolvedSheetTitle(sectionTitle: "全部分P", itemCount: 0),
            "全部分P")

        let standardCover = VideoDetailSelectionPresentationPolicy.singleColumnCoverSize(isAccessibilitySize: false)
        let axCover = VideoDetailSelectionPresentationPolicy.singleColumnCoverSize(isAccessibilitySize: true)
        XCTAssertEqual(standardCover, CGSize(width: 108, height: 61))
        XCTAssertLessThan(axCover.width, standardCover.width)
        XCTAssertEqual(VideoDetailSelectionPresentationPolicy.metadataLineLimit(isAccessibilitySize: false), 1)
        XCTAssertEqual(VideoDetailSelectionPresentationPolicy.metadataLineLimit(isAccessibilitySize: true), 3)

        XCTAssertEqual(
            VideoDetailSelectionPresentationPolicy.rowAccessibilityValue(isSelected: true, isSelectable: true),
            "当前播放")
        XCTAssertEqual(
            VideoDetailSelectionPresentationPolicy.rowAccessibilityValue(isSelected: false, isSelectable: true),
            "")
        XCTAssertEqual(
            VideoDetailSelectionPresentationPolicy.rowAccessibilityValue(isSelected: false, isSelectable: false),
            "暂不可播放")
    }

    func testVideoDetailNoticeAndCoinPoliciesExtendDurationAndExplainMaxedCoins() {
        XCTAssertTrue(VideoDetailNoticePresentationPolicy.supportsTapToDismiss)
        XCTAssertEqual(
            VideoDetailNoticePresentationPolicy.displayDurationSeconds(
                isVoiceOverRunning: false, isSwitchControlRunning: false),
            4.0)
        XCTAssertEqual(
            VideoDetailNoticePresentationPolicy.displayDurationSeconds(
                isVoiceOverRunning: true, isSwitchControlRunning: false),
            7.0)
        XCTAssertEqual(
            VideoDetailNoticePresentationPolicy.displayDurationSeconds(
                isVoiceOverRunning: false, isSwitchControlRunning: true),
            7.0)

        XCTAssertEqual(
            VideoDetailCoinAccessibilityPolicy.coinAccessibilityValue(badgeText: "3180", userCoinCount: 0),
            "3180")
        XCTAssertEqual(
            VideoDetailCoinAccessibilityPolicy.coinAccessibilityValue(badgeText: "3182", userCoinCount: 2),
            "3182，已投满 2 枚")
        XCTAssertEqual(
            VideoDetailCoinAccessibilityPolicy.coinAccessibilityValue(badgeText: nil, userCoinCount: 2),
            "已投满 2 枚")
    }

    func testVideoListenQueueAndSearchResultAccessibilityPoliciesFormatHeadersAndSemanticStats() {
        XCTAssertEqual(
            VideoListenQueuePresentationPolicy.sectionHeaderTitle(
                sourceTitle: "UP 主投稿", currentIndex: 1, totalCount: 25),
            "来源：UP 主投稿 · 第 2 / 25 项")
        XCTAssertEqual(
            VideoListenQueuePresentationPolicy.sectionHeaderTitle(
                sourceTitle: "当前视频", currentIndex: nil, totalCount: 0),
            "来源：当前视频")
        XCTAssertFalse(VideoListenQueuePresentationPolicy.shouldAutoScrollToCurrent(currentIndex: nil))
        XCTAssertFalse(VideoListenQueuePresentationPolicy.shouldAutoScrollToCurrent(currentIndex: 2))
        XCTAssertTrue(VideoListenQueuePresentationPolicy.shouldAutoScrollToCurrent(currentIndex: 3))

        XCTAssertNil(SearchResultAccessibilityFormatter.metadataStatLabel(prefix: "阅读", valueText: "-"))
        XCTAssertNil(SearchResultAccessibilityFormatter.metadataStatLabel(prefix: "阅读", valueText: " "))
        XCTAssertEqual(
            SearchResultAccessibilityFormatter.metadataStatLabel(prefix: "阅读", valueText: "1.2万"),
            "阅读 1.2万")
    }

    func testDiagnosticsOverlayHitTargetAndZoomyPreviewAccessibilityPoliciesMeetHIG() {
        XCTAssertTrue(PlaybackNetworkDiagnosticsPresentationPolicy.showsStickyTrailingCopyButton)
        XCTAssertEqual(PlaybackNetworkDiagnosticsPresentationPolicy.copyButtonTitle(isCopied: false), "复制")
        XCTAssertEqual(PlaybackNetworkDiagnosticsPresentationPolicy.copyButtonTitle(isCopied: true), "已复制")
        XCTAssertEqual(PlaybackNetworkDiagnosticsPresentationPolicy.copyRowTitle(isCopied: false), "复制诊断信息")
        XCTAssertEqual(PlaybackNetworkDiagnosticsPresentationPolicy.copyRowTitle(isCopied: true), "已复制诊断信息")

        XCTAssertGreaterThanOrEqual(PlayerPerformanceOverlayHitTargetPolicy.copyButtonMinTouchSide, 44)

        XCTAssertEqual(
            ZoomyPreviewAccessibilityPolicy.accessibilityLabel(
                currentIndex: 0, totalCount: 1, isAnimatedGIF: false, isLiveImage: false, isFailed: true),
            "图片加载失败")
        XCTAssertEqual(
            ZoomyPreviewAccessibilityPolicy.accessibilityLabel(
                currentIndex: 1, totalCount: 9, isAnimatedGIF: true, isLiveImage: false, isFailed: false),
            "GIF 动图，第 2 张（共 9 张）")
        XCTAssertEqual(
            ZoomyPreviewAccessibilityPolicy.accessibilityLabel(
                currentIndex: 0, totalCount: 1, isAnimatedGIF: false, isLiveImage: true, isFailed: false),
            "实况图片")
        XCTAssertEqual(ZoomyPreviewAccessibilityPolicy.accessibilityHint(canOpenViewer: true), "轻点全屏查看")
        XCTAssertEqual(ZoomyPreviewAccessibilityPolicy.accessibilityHint(canOpenViewer: false), "")
    }
}
