import SwiftUI
import XCTest

@testable import bili

final class AppleHIGPartFourDynamicArticleLiveTests: XCTestCase {
    @MainActor func testDynamicWaterfallEstimatedHeightScalesWithDynamicTypeSize() throws {
        let item = try JSONDecoder.bili.decode(
            DynamicFeedItem.self,
            from: Data(
                """
                {
                  "id_str": "dyn-ax-1",
                  "type": "DYNAMIC_TYPE_WORD",
                  "modules": {
                    "module_author": {"mid": 100, "name": "极客工坊"},
                    "module_dynamic": {
                      "desc": {"text": "测试大字号模式下的动态瀑布流卡片高度估算与列高平衡"}
                    }
                  }
                }
                """.utf8))
        let largeHeight = DynamicWaterfallLayoutPlanner.estimatedCardHeight(
            for: item, cardWidth: 180, dynamicTypeSize: .large)
        let ax2Height = DynamicWaterfallLayoutPlanner.estimatedCardHeight(
            for: item, cardWidth: 180, dynamicTypeSize: .accessibility2)
        let ax5Height = DynamicWaterfallLayoutPlanner.estimatedCardHeight(
            for: item, cardWidth: 180, dynamicTypeSize: .accessibility5)
        XCTAssertLessThan(largeHeight, ax2Height)
        XCTAssertLessThan(ax2Height, ax5Height)
    }

    func testLiveFeedCategoryPresentationFormatsActiveFilterAndCollapsesAXColumns() throws {
        let groups = try JSONDecoder.bili.decode(
            [LiveAreaGroup].self,
            from: Data(
                """
                [
                  {
                    "id": 2,
                    "name": "网游",
                    "list": [
                      {"id": 86, "parent_id": 2, "name": "英雄联盟", "parent_name": "网游"}
                    ]
                  }
                ]
                """.utf8))
        XCTAssertNil(LiveFeedCategoryPresentation.activeCategoryLabel(selected: nil, categories: groups))
        XCTAssertEqual(
            LiveFeedCategoryPresentation.activeCategoryLabel(
                selected: LiveFeedCategory(parentID: 2), categories: groups),
            "网游")
        XCTAssertEqual(
            LiveFeedCategoryPresentation.activeCategoryLabel(
                selected: LiveFeedCategory(parentID: 2, areaID: 86), categories: groups),
            "网游 · 英雄联盟")
        XCTAssertEqual(LiveFeedCategoryPresentation.effectiveColumnCount(baseColumnCount: 2, isAccessibilitySize: false), 2)
        XCTAssertEqual(LiveFeedCategoryPresentation.effectiveColumnCount(baseColumnCount: 4, isAccessibilitySize: true), 1)
    }

    func testLiveRoomLayoutPolicyAdaptsQuickGridAndDuoAnchorStripClearance() {
        XCTAssertEqual(LiveRoomLayoutPolicy.quickActionColumns(isAccessibilitySize: false), 3)
        XCTAssertEqual(LiveRoomLayoutPolicy.quickActionColumns(isAccessibilitySize: true), 2)
        XCTAssertEqual(LiveRoomLayoutPolicy.anchorStripTrailingPadding(trailingChromeClearance: 0), 16)
        XCTAssertEqual(LiveRoomLayoutPolicy.anchorStripTrailingPadding(trailingChromeClearance: 68), 84)
        XCTAssertEqual(LiveRoomLayoutPolicy.anchorStripTrailingPadding(trailingChromeClearance: -10), 16)
    }

    func testLiveRoomAdaptiveModeUsesTwoColumnSplitOnDuoAndIPadLandscapeUntilFullscreenRequested() {
        let duoLandscape = CGSize(width: 951, height: 669)
        XCTAssertEqual(
            LiveRoomVideoDetailLayoutPolicy.adaptiveMode(
                containerSize: duoLandscape,
                horizontalSizeClass: .regular,
                isUserLandscapeFullscreen: false,
                isPortraitFullscreen: false,
                videoAspectRatio: 16.0 / 9.0
            ),
            .twoColumnSplit
        )
        XCTAssertEqual(
            LiveRoomVideoDetailLayoutPolicy.adaptiveMode(
                containerSize: duoLandscape,
                horizontalSizeClass: .regular,
                isUserLandscapeFullscreen: true,
                isPortraitFullscreen: false,
                videoAspectRatio: 16.0 / 9.0
            ),
            .fullscreen
        )

        let ipadLandscape = CGSize(width: 1194, height: 834)
        XCTAssertTrue(
            LiveRoomVideoDetailLayoutPolicy.usesTwoColumnSplit(
                containerSize: ipadLandscape,
                horizontalSizeClass: .regular,
                isUserLandscapeFullscreen: false,
                isPortraitFullscreen: false,
                videoAspectRatio: 16.0 / 9.0
            )
        )

        let compactPhoneLandscape = CGSize(width: 852, height: 393)
        XCTAssertEqual(
            LiveRoomVideoDetailLayoutPolicy.adaptiveMode(
                containerSize: compactPhoneLandscape,
                horizontalSizeClass: .compact,
                isUserLandscapeFullscreen: false,
                isPortraitFullscreen: false,
                videoAspectRatio: 16.0 / 9.0
            ),
            .fullscreen
        )

        let compactPhonePortrait = CGSize(width: 393, height: 852)
        XCTAssertEqual(
            LiveRoomVideoDetailLayoutPolicy.adaptiveMode(
                containerSize: compactPhonePortrait,
                horizontalSizeClass: .compact,
                isUserLandscapeFullscreen: false,
                isPortraitFullscreen: false,
                videoAspectRatio: 16.0 / 9.0
            ),
            .compactStacked
        )
        XCTAssertEqual(
            LiveRoomVideoDetailLayoutPolicy.adaptiveMode(
                containerSize: compactPhonePortrait,
                horizontalSizeClass: .compact,
                isUserLandscapeFullscreen: false,
                isPortraitFullscreen: true,
                videoAspectRatio: 9.0 / 16.0
            ),
            .fullscreen
        )

        let split = AdaptiveLayoutPolicy.videoDetailSplitColumnWidths(totalWidth: duoLandscape.width)
        let playerHeight = LiveRoomVideoDetailLayoutPolicy.splitPlayerHeight(
            playerColumnWidth: split.playerColumnWidth,
            containerHeight: duoLandscape.height,
            safeAreaTop: 0
        )
        XCTAssertGreaterThanOrEqual(playerHeight, 220)
        XCTAssertLessThanOrEqual(playerHeight, duoLandscape.height - 170)
    }

    @MainActor func testLivePortraitDefaultStandardAspectToggleAndExclusivePanResizePolicy() {
        let defaultsName = "LivePortraitDefaultStandardAspectTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: defaultsName)!
        defer { defaults.removePersistentDomain(forName: defaultsName) }

        let store = LibraryStore(userDefaults: defaults)
        XCTAssertTrue(store.liveRoomPortraitDefaultStandardAspectEnabled)
        store.setLiveRoomPortraitDefaultStandardAspectEnabled(false)
        XCTAssertFalse(LibraryStore(userDefaults: defaults).liveRoomPortraitDefaultStandardAspectEnabled)
        XCTAssertTrue(
            MineSearchCatalog.search("竖屏直播默认 16:9 窗口").contains(where: { $0.route == .detailAndCommentSettings })
        )

        XCTAssertEqual(
            LiveRoomPortraitCollapsePolicy.initialCollapseDelta(
                adaptiveMode: .compactStacked, videoAspectRatio: 9.0 / 16.0, maxCollapse: 310,
                defaultStandardAspectEnabled: true),
            310)
        XCTAssertEqual(
            LiveRoomPortraitCollapsePolicy.initialCollapseDelta(
                adaptiveMode: .compactStacked, videoAspectRatio: 9.0 / 16.0, maxCollapse: 310,
                defaultStandardAspectEnabled: false),
            0)
        XCTAssertEqual(
            LiveRoomPortraitCollapsePolicy.initialCollapseDelta(
                adaptiveMode: .twoColumnSplit, videoAspectRatio: 9.0 / 16.0, maxCollapse: 310,
                defaultStandardAspectEnabled: true),
            0)
        XCTAssertEqual(
            LiveRoomPortraitCollapsePolicy.initialCollapseDelta(
                adaptiveMode: .compactStacked, videoAspectRatio: 16.0 / 9.0, maxCollapse: 0,
                defaultStandardAspectEnabled: true),
            0)

        // Touch inside video player area must never resize the portrait live window (neither expand nor shrink).
        XCTAssertFalse(
            LiveRoomPortraitCollapsePolicy.shouldCaptureVerticalPan(
                adaptiveMode: .compactStacked, maxCollapse: 310, currentCollapseDelta: 310,
                velocity: CGPoint(x: 0, y: 180), isTouchInsidePlayerArea: true, isTouchInsideScrollView: false,
                isScrollViewAtTop: true))
        XCTAssertFalse(
            LiveRoomPortraitCollapsePolicy.shouldCaptureVerticalPan(
                adaptiveMode: .compactStacked, maxCollapse: 310, currentCollapseDelta: 0,
                velocity: CGPoint(x: 0, y: -220), isTouchInsidePlayerArea: true, isTouchInsideScrollView: false,
                isScrollViewAtTop: true))

        // Touch outside player area on anchor strip (non-scroll area): drag down expands from 16:9; drag up shrinks from expanded.
        XCTAssertTrue(
            LiveRoomPortraitCollapsePolicy.shouldCaptureVerticalPan(
                adaptiveMode: .compactStacked, maxCollapse: 310, currentCollapseDelta: 310,
                velocity: CGPoint(x: 0, y: 180), isTouchInsidePlayerArea: false, isTouchInsideScrollView: false,
                isScrollViewAtTop: true))
        XCTAssertFalse(
            LiveRoomPortraitCollapsePolicy.shouldCaptureVerticalPan(
                adaptiveMode: .compactStacked, maxCollapse: 310, currentCollapseDelta: 310,
                velocity: CGPoint(x: 0, y: -180), isTouchInsidePlayerArea: false, isTouchInsideScrollView: false,
                isScrollViewAtTop: true))
        XCTAssertTrue(
            LiveRoomPortraitCollapsePolicy.shouldCaptureVerticalPan(
                adaptiveMode: .compactStacked, maxCollapse: 310, currentCollapseDelta: 0,
                velocity: CGPoint(x: 0, y: -220), isTouchInsidePlayerArea: false, isTouchInsideScrollView: false,
                isScrollViewAtTop: true))
        XCTAssertFalse(
            LiveRoomPortraitCollapsePolicy.shouldCaptureVerticalPan(
                adaptiveMode: .compactStacked, maxCollapse: 310, currentCollapseDelta: 0,
                velocity: CGPoint(x: 0, y: 220), isTouchInsidePlayerArea: false, isTouchInsideScrollView: false,
                isScrollViewAtTop: true))

        // Collapsed at 16:9 + chat at top: drag down expands player exclusively; drag up scrolls older danmaku.
        XCTAssertTrue(
            LiveRoomPortraitCollapsePolicy.shouldCaptureVerticalPan(
                adaptiveMode: .compactStacked, maxCollapse: 310, currentCollapseDelta: 310,
                velocity: CGPoint(x: 0, y: 180), isTouchInsidePlayerArea: false, isTouchInsideScrollView: true,
                isScrollViewAtTop: true))
        XCTAssertFalse(
            LiveRoomPortraitCollapsePolicy.shouldCaptureVerticalPan(
                adaptiveMode: .compactStacked, maxCollapse: 310, currentCollapseDelta: 310,
                velocity: CGPoint(x: 0, y: -180), isTouchInsidePlayerArea: false, isTouchInsideScrollView: true,
                isScrollViewAtTop: true))

        // Chat scrolled down in history: drag down should scroll chat back up first, not expand player.
        XCTAssertFalse(
            LiveRoomPortraitCollapsePolicy.shouldCaptureVerticalPan(
                adaptiveMode: .compactStacked, maxCollapse: 310, currentCollapseDelta: 310,
                velocity: CGPoint(x: 0, y: 180), isTouchInsidePlayerArea: false, isTouchInsideScrollView: true,
                isScrollViewAtTop: false))

        // Expanded portrait player: drag up on chat shrinks player back to 16:9 exclusively; drag down does not capture.
        XCTAssertTrue(
            LiveRoomPortraitCollapsePolicy.shouldCaptureVerticalPan(
                adaptiveMode: .compactStacked, maxCollapse: 310, currentCollapseDelta: 0,
                velocity: CGPoint(x: 0, y: -220), isTouchInsidePlayerArea: false, isTouchInsideScrollView: true,
                isScrollViewAtTop: true))
        XCTAssertFalse(
            LiveRoomPortraitCollapsePolicy.shouldCaptureVerticalPan(
                adaptiveMode: .compactStacked, maxCollapse: 310, currentCollapseDelta: 0,
                velocity: CGPoint(x: 0, y: 220), isTouchInsidePlayerArea: false, isTouchInsideScrollView: true,
                isScrollViewAtTop: true))

        // Horizontal swipe yields to interactive pop; split layout never captures collapse pan.
        XCTAssertFalse(
            LiveRoomPortraitCollapsePolicy.shouldCaptureVerticalPan(
                adaptiveMode: .compactStacked, maxCollapse: 310, currentCollapseDelta: 310,
                velocity: CGPoint(x: 260, y: 40), isTouchInsidePlayerArea: false, isTouchInsideScrollView: true,
                isScrollViewAtTop: true))
        XCTAssertFalse(
            LiveRoomPortraitCollapsePolicy.shouldCaptureVerticalPan(
                adaptiveMode: .twoColumnSplit, maxCollapse: 310, currentCollapseDelta: 0,
                velocity: CGPoint(x: 0, y: -220), isTouchInsidePlayerArea: false, isTouchInsideScrollView: false,
                isScrollViewAtTop: true))
    }
}
