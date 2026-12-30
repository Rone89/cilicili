import SwiftUI
import XCTest

@testable import bili

final class AppleHIGPartFourteenCraftTests: XCTestCase {
    @MainActor func testOverviewTitleTwoLineLimitDanmakuStatsAndContainerlessDescriptionPolicy() {
        XCTAssertEqual(VideoDetailInfoTitleText.resolvedLineLimit(isExpanded: false), 2)
        XCTAssertNil(VideoDetailInfoTitleText.resolvedLineLimit(isExpanded: true))

        XCTAssertEqual(
            VideoDetailOverviewMetadataPolicy.copyableBVIDText(from: "  BV1fK411W7hP "),
            "BV1fK411W7hP")
        XCTAssertNil(VideoDetailOverviewMetadataPolicy.copyableBVIDText(from: "av170001"))
        XCTAssertNil(VideoDetailOverviewMetadataPolicy.copyableBVIDText(from: "   "))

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

        let singleLineNoDesc = VideoDetailInfoPresentation(store: store, isExpanded: false)
        XCTAssertEqual(singleLineNoDesc.detailMetadataText, "42.8万观看 · 2618弹幕 · 2026-12-08")
        XCTAssertEqual(singleLineNoDesc.metadataText, "硬件茶谈 · 42.8万观看 · 2618弹幕 · 2026-12-08")
        XCTAssertEqual(singleLineNoDesc.copyableBVID, "BV1fK411W7hP")
        XCTAssertFalse(singleLineNoDesc.hasDescriptionContent)
        XCTAssertTrue(singleLineNoDesc.hasExpandedContent)
        XCTAssertTrue(
            VideoDetailResolvedInfoContent.canToggleExpansion(allowsCollapse: true, presentation: singleLineNoDesc))

        snapshot.titleText = "小米 18 Pro 深度评测：从屏幕亮度、能效曲线、影像算法到长期续航表现的全面实测与横评总结报告"
        store.update(snapshot)
        let longTitleNoDesc = VideoDetailInfoPresentation(store: store, isExpanded: false)
        XCTAssertTrue(longTitleNoDesc.hasExpandedContent)
        XCTAssertTrue(
            VideoDetailResolvedInfoContent.canToggleExpansion(allowsCollapse: true, presentation: longTitleNoDesc))

        snapshot.titleText = "简短标题"
        store.update(snapshot)
        let shortTitleNoDesc = VideoDetailInfoPresentation(store: store, isExpanded: false)
        XCTAssertTrue(shortTitleNoDesc.hasExpandedContent)
        XCTAssertTrue(
            VideoDetailResolvedInfoContent.canToggleExpansion(allowsCollapse: true, presentation: shortTitleNoDesc))

        // Without BV ID, description, charging badge, or tags, there is nothing to expand.
        snapshot.bvidText = ""
        store.update(snapshot)
        let emptyMetadata = VideoDetailInfoPresentation(store: store, isExpanded: false)
        XCTAssertNil(emptyMetadata.copyableBVID)
        XCTAssertFalse(emptyMetadata.hasExpandedContent)
        XCTAssertFalse(
            VideoDetailResolvedInfoContent.canToggleExpansion(allowsCollapse: true, presentation: emptyMetadata))

        snapshot.isChargingExclusive = true
        store.update(snapshot)
        let chargingOnly = VideoDetailInfoPresentation(store: store, isExpanded: false)
        XCTAssertTrue(chargingOnly.hasExpandedContent)
        XCTAssertTrue(
            VideoDetailResolvedInfoContent.canToggleExpansion(allowsCollapse: true, presentation: chargingOnly))

        snapshot.isChargingExclusive = false
        snapshot.descriptionText = "包含完整评测参数与时间轴。"
        store.update(snapshot)
        let withDesc = VideoDetailInfoPresentation(store: store, isExpanded: false)
        XCTAssertTrue(withDesc.hasDescriptionContent)
        XCTAssertTrue(withDesc.hasExpandedContent)
        XCTAssertTrue(
            VideoDetailResolvedInfoContent.canToggleExpansion(allowsCollapse: true, presentation: withDesc))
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
