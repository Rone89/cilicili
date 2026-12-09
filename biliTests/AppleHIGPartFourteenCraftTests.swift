import SwiftUI
import XCTest

@testable import bili

final class AppleHIGPartFourteenCraftTests: XCTestCase {
    @MainActor func testOverviewTitleTwoLineLimitDanmakuStatsAndBVIDCopyChipPolicy() {
        XCTAssertEqual(VideoDetailInfoTitleText.resolvedLineLimit(isExpanded: false), 2)
        XCTAssertNil(VideoDetailInfoTitleText.resolvedLineLimit(isExpanded: true))

        XCTAssertEqual(
            VideoDetailOverviewMetadataPolicy.copyableBVIDText(from: "  BV1fK411W7hP "),
            "BV1fK411W7hP")
        XCTAssertNil(VideoDetailOverviewMetadataPolicy.copyableBVIDText(from: "av170001"))
        XCTAssertNil(VideoDetailOverviewMetadataPolicy.copyableBVIDText(from: "   "))

        XCTAssertEqual(
            VideoDetailOverviewMetadataPolicy.bvidBadgeTitle(bvid: "BV1fK411W7hP", isCopied: false),
            "BV1fK411W7hP")
        XCTAssertEqual(
            VideoDetailOverviewMetadataPolicy.bvidBadgeTitle(bvid: "BV1fK411W7hP", isCopied: true),
            "已复制 BV1fK411W7hP")

        XCTAssertNil(VideoDetailOverviewMetadataPolicy.formattedFanBadge(from: "粉丝 -"))
        XCTAssertEqual(
            VideoDetailOverviewMetadataPolicy.formattedFanBadge(from: "268.4万粉丝"),
            "UP主 268.4万粉丝")

        let store = VideoDetailDescriptionRenderStore()
        var snapshot = VideoDetailDescriptionRenderSnapshot()
        snapshot.bvidText = "BV1fK411W7hP"
        snapshot.titleText = "小米 18 Pro 深度评测"
        snapshot.owner = VideoOwner(mid: 99, name: "硬件茶谈", face: nil)
        snapshot.viewCountText = "42.8万"
        snapshot.danmakuCountText = "2618"
        snapshot.publishDateText = "2026-12-08"
        snapshot.fanCountText = "268.4万粉丝"
        snapshot.descriptionText = "这个视频暂时没有简介。"
        store.update(snapshot)

        let presentation = VideoDetailInfoPresentation(store: store, isExpanded: false)
        XCTAssertEqual(presentation.detailMetadataText, "42.8万观看 · 2618弹幕 · 2026-12-08")
        XCTAssertEqual(presentation.metadataText, "硬件茶谈 · 42.8万观看 · 2618弹幕 · 2026-12-08")
        XCTAssertEqual(presentation.bvidText, "BV1fK411W7hP")
        XCTAssertEqual(presentation.fanBadgeText, "UP主 268.4万粉丝")
        XCTAssertFalse(presentation.hasDescriptionContent)
        XCTAssertTrue(presentation.hasExpandedCardContent)
        XCTAssertTrue(
            VideoDetailResolvedInfoContent.canToggleExpansion(allowsCollapse: true, presentation: presentation))
    }

    func testTripleActionPolicyPositiveNoticeClassifierAndCapsuleSkeletonGeometry() {
        XCTAssertFalse(
            VideoDetailTripleActionPolicy.isAlreadyFullyTripled(isLiked: true, coinCount: 1, isFavorited: true))
        XCTAssertTrue(
            VideoDetailTripleActionPolicy.isAlreadyFullyTripled(isLiked: true, coinCount: 2, isFavorited: true))
        XCTAssertEqual(VideoDetailTripleActionPolicy.targetCoinDelta(currentCoinCount: 0), 2)
        XCTAssertEqual(VideoDetailTripleActionPolicy.targetCoinDelta(currentCoinCount: 1), 1)
        XCTAssertEqual(VideoDetailTripleActionPolicy.targetCoinDelta(currentCoinCount: 2), 0)

        XCTAssertTrue(VideoDetailNoticePresentationPolicy.isPositiveConfirmation("已完成一键三连"))
        XCTAssertTrue(VideoDetailNoticePresentationPolicy.isPositiveConfirmation("已更新收藏夹"))
        XCTAssertFalse(VideoDetailNoticePresentationPolicy.isPositiveConfirmation("请先登录后再进行互动操作"))
        XCTAssertFalse(VideoDetailNoticePresentationPolicy.isPositiveConfirmation("网络请求超时"))

        let capsuleLayout = VideoDetailActionCapsuleStripLayout(contentWidth: 350)
        XCTAssertEqual(capsuleLayout.contentGroupWidth, 350, accuracy: 0.5)
    }

    func testCompactEpisodeProgressBadgeFormatter() {
        XCTAssertEqual(
            VideoDetailSelectionPresentationPolicy.compactProgressBadgeText(
                selectedIndex: 2, totalCount: 12, countUnit: "个"),
            "3 / 12 个")
        XCTAssertEqual(
            VideoDetailSelectionPresentationPolicy.compactProgressBadgeText(
                selectedIndex: 0, totalCount: 8, countUnit: "P"),
            "1 / 8 P")
        XCTAssertEqual(
            VideoDetailSelectionPresentationPolicy.compactProgressBadgeText(
                selectedIndex: nil, totalCount: 24, countUnit: "集"),
            "共 24 集")
    }

    func testRelatedVideoDurationBadgeAndPlayCountFormatter() {
        XCTAssertTrue(VideoCompactRelatedMetadataFormatter.showsCoverDurationBadge(for: .related))
        XCTAssertTrue(VideoCompactRelatedMetadataFormatter.showsCoverDurationBadge(for: .search))
        XCTAssertFalse(VideoCompactRelatedMetadataFormatter.showsCoverViewCount(for: .related))
        XCTAssertTrue(VideoCompactRelatedMetadataFormatter.showsCoverViewCount(for: .search))

        XCTAssertEqual(
            VideoCompactRelatedMetadataFormatter.relatedStatsText(viewText: "86.4万", publishTimeText: "3天前"),
            "86.4万播放 · 3天前")
        XCTAssertEqual(
            VideoCompactRelatedMetadataFormatter.relatedStatsText(viewText: "12.1万观看", publishTimeText: "昨天"),
            "12.1万观看 · 昨天")
        XCTAssertEqual(
            VideoCompactRelatedMetadataFormatter.relatedStatsText(viewText: "-", publishTimeText: "1周前"),
            "1周前")
        XCTAssertEqual(
            VideoCompactRelatedMetadataFormatter.relatedStatsText(viewText: "", publishTimeText: ""),
            "")
    }
}
