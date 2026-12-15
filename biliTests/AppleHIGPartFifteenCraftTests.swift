import SwiftUI
import XCTest

@testable import bili

final class AppleHIGPartFifteenCraftTests: XCTestCase {
    func testHomeTopBannerPolicyModeIconsAndSingleColumnTwoLineLimit() {
        XCTAssertEqual(HomeSingleColumnTitlePolicy.defaultLineLimit, 2)
        XCTAssertEqual(HomeTopBannerPresentationPolicy.minimumHitHeight, 44)
        XCTAssertEqual(
            HomeTopBannerPresentationPolicy.autoDismissSeconds(
                canUndo: false, isAssistiveTechnologyRunning: false),
            3.2, accuracy: 0.01)
        XCTAssertEqual(
            HomeTopBannerPresentationPolicy.autoDismissSeconds(
                canUndo: true, isAssistiveTechnologyRunning: false),
            4.5, accuracy: 0.01)
        XCTAssertEqual(
            HomeTopBannerPresentationPolicy.autoDismissSeconds(
                canUndo: false, isAssistiveTechnologyRunning: true),
            7.0, accuracy: 0.01)

        XCTAssertEqual(HomePageSelection.feed(.recommend).toolbarSystemImage, "square.grid.2x2")
        XCTAssertEqual(HomePageSelection.dailyPicks.toolbarSystemImage, "sparkles")
        XCTAssertEqual(HomePageSelection.feed(.popular).toolbarSystemImage, "chart.line.uptrend.xyaxis")
        XCTAssertEqual(HomePageSelection.live.toolbarSystemImage, "dot.radiowaves.left.and.right")
        XCTAssertEqual(HomePageSelection.feed(.recommend).menuSystemImage, "wand.and.stars.inverse")
        XCTAssertEqual(HomePageSelection.dailyPicks.menuSystemImage, "sparkles")
        XCTAssertEqual(HomePageSelection.feed(.popular).menuSystemImage, "chart.line.uptrend.xyaxis")
        XCTAssertEqual(HomePageSelection.live.menuSystemImage, "dot.radiowaves.left.and.right")
    }

    @MainActor func testHomeVideoCardContextMenuPolicyCoversRecommendAndPopularModesAndPreviewRadii() {
        XCTAssertEqual(HomeVideoCardContextMenuPolicy.previewCornerRadius(for: .borderedSingleColumn), 20)
        XCTAssertEqual(HomeVideoCardContextMenuPolicy.previewCornerRadius(for: .singleColumn), 16)
        XCTAssertEqual(HomeVideoCardContextMenuPolicy.previewCornerRadius(for: .borderedDoubleColumn), 16)
        XCTAssertEqual(HomeVideoCardContextMenuPolicy.previewCornerRadius(for: .doubleColumn), 15)

        let popularVideo = VideoItem(
            bvid: " BV1fK411W7hP ", aid: 170001, title: "小米 18 Pro 深度体验", pic: nil, desc: nil,
            duration: 860, pubdate: nil, owner: VideoOwner(mid: 42, name: "硬件茶谈", face: nil),
            stat: nil, cid: 1, pages: nil, dimension: nil)
        XCTAssertEqual(HomeVideoCardContextMenuPolicy.normalizedBVID(for: popularVideo), "BV1fK411W7hP")
        XCTAssertEqual(
            HomeVideoCardContextMenuPolicy.shareURL(for: popularVideo)?.absoluteString,
            "https://www.bilibili.com/video/BV1fK411W7hP")

        let avOnlyVideo = VideoItem(
            bvid: "", aid: 170001, title: "远古投稿", pic: nil, desc: nil,
            duration: 120, pubdate: nil, owner: nil, stat: nil, cid: 1, pages: nil, dimension: nil)
        XCTAssertNil(HomeVideoCardContextMenuPolicy.normalizedBVID(for: avOnlyVideo))
        XCTAssertEqual(
            HomeVideoCardContextMenuPolicy.shareURL(for: avOnlyVideo)?.absoluteString,
            "https://www.bilibili.com/video/av170001")

        let cardActions = HomeVideoCardMenuActions(
            canAddWatchLater: false,
            addToWatchLater: { _ in },
            openOwnerSpace: { _ in },
            onCopyText: { _, _ in })
        XCTAssertTrue(
            HomeVideoCardContextMenuPolicy.hasAnyMenuAction(
                for: popularVideo, cardMenuActions: cardActions, recommendationFeedback: nil),
            "热门模式下即使无推荐负反馈元数据，也必须提供正向快捷上下文菜单")
    }

    func testDynamicCommentHeaderCountInjectionAndActionBarAccessibilityPolicy() {
        XCTAssertEqual(DynamicActionBarAccessibilityPolicy.likeSystemImage(isLiked: false), "hand.thumbsup")
        XCTAssertEqual(DynamicActionBarAccessibilityPolicy.likeSystemImage(isLiked: true), "hand.thumbsup.fill")

        XCTAssertEqual(DynamicActionBarAccessibilityPolicy.shareAccessibilityLabel(count: nil), "分享动态")
        XCTAssertEqual(DynamicActionBarAccessibilityPolicy.shareAccessibilityLabel(count: 0), "分享动态")
        XCTAssertEqual(DynamicActionBarAccessibilityPolicy.shareAccessibilityLabel(count: 186), "分享动态，186 次转发")

        XCTAssertEqual(DynamicActionBarAccessibilityPolicy.commentAccessibilityLabel(count: 0), "评论")
        XCTAssertEqual(DynamicActionBarAccessibilityPolicy.commentAccessibilityLabel(count: 328), "评论，328 条")

        XCTAssertEqual(
            DynamicActionBarAccessibilityPolicy.likeAccessibilityLabel(isLiked: false, count: 0), "点赞")
        XCTAssertEqual(
            DynamicActionBarAccessibilityPolicy.likeAccessibilityLabel(isLiked: true, count: 12_400), "已点赞，1.2万")

        XCTAssertEqual(
            DynamicActionBarAccessibilityPolicy.noticeDurationSeconds(isAssistiveTechnologyRunning: false),
            2.8, accuracy: 0.01)
        XCTAssertEqual(
            DynamicActionBarAccessibilityPolicy.noticeDurationSeconds(isAssistiveTechnologyRunning: true),
            5.0, accuracy: 0.01)

        let dynamicHeaderPlaceholder = CommentComposerAccessPolicy.resolvedComposerPlaceholder(
            replyCountText: BiliFormatters.compactCount(328), isInputDisabled: false)
        XCTAssertEqual(dynamicHeaderPlaceholder, "328条评论，加入评论大军……")
    }

    func testLiveFeedBadgeContextMenuAndLiveRoomAXOnlineAndRoomIDCopyPolicy() {
        XCTAssertTrue(LiveFeedCardPresentationPolicy.showsTopLeadingLiveBadge)
        XCTAssertEqual(LiveFeedCardPresentationPolicy.liveBadgeTitle, "直播中")
        XCTAssertEqual(LiveFeedCardPresentationPolicy.categoryResetMinHitHeight, 44)
        XCTAssertEqual(
            LiveFeedCardPresentationPolicy.shareURL(roomID: 21_452_505)?.absoluteString,
            "https://live.bilibili.com/21452505")
        XCTAssertNil(LiveFeedCardPresentationPolicy.shareURL(roomID: 0))
        XCTAssertEqual(LiveFeedCardPresentationPolicy.roomIDText(roomID: 21_452_505), "21452505")
        XCTAssertNil(LiveFeedCardPresentationPolicy.roomIDText(roomID: -1))

        XCTAssertEqual(LiveRoomLayoutPolicy.minimumInteractiveControlHeight, 44)
        XCTAssertFalse(LiveRoomLayoutPolicy.showsOnlineCountBelowAnchorName(isAccessibilitySize: false))
        XCTAssertTrue(LiveRoomLayoutPolicy.showsOnlineCountBelowAnchorName(isAccessibilitySize: true))
        XCTAssertEqual(
            LiveRoomLayoutPolicy.roomIDCopyBadgeText(roomID: 21_452_505, didCopy: false), "21452505")
        XCTAssertEqual(
            LiveRoomLayoutPolicy.roomIDCopyBadgeText(roomID: 21_452_505, didCopy: true), "已复制 21452505")
    }
}
