import SwiftUI
import XCTest
@testable import bili

@MainActor final class DynamicUPHubTests: XCTestCase {
    func testLayoutPolicyUsesSplitTwoColumnOnlyOnRegularPadLandscape() {
        XCTAssertTrue(
            DynamicUPHubLayoutPolicy.usesSplitTwoColumn(
                containerSize: CGSize(width: 1376, height: 1032),
                horizontalSizeClass: .regular,
                userInterfaceIdiom: .pad))
        XCTAssertTrue(
            DynamicUPHubLayoutPolicy.usesSplitTwoColumn(
                containerSize: CGSize(width: 1133, height: 744),
                horizontalSizeClass: .regular,
                userInterfaceIdiom: .pad))
        XCTAssertFalse(
            DynamicUPHubLayoutPolicy.usesSplitTwoColumn(
                containerSize: CGSize(width: 1032, height: 1376),
                horizontalSizeClass: .regular,
                userInterfaceIdiom: .pad))
        XCTAssertFalse(
            DynamicUPHubLayoutPolicy.usesSplitTwoColumn(
                containerSize: CGSize(width: 700, height: 1000),
                horizontalSizeClass: .regular,
                userInterfaceIdiom: .pad))
        XCTAssertFalse(
            DynamicUPHubLayoutPolicy.usesSplitTwoColumn(
                containerSize: CGSize(width: 1024, height: 768),
                horizontalSizeClass: .compact,
                userInterfaceIdiom: .pad))
        XCTAssertFalse(
            DynamicUPHubLayoutPolicy.usesSplitTwoColumn(
                containerSize: CGSize(width: 951, height: 680),
                horizontalSizeClass: .regular,
                userInterfaceIdiom: .phone))
    }

    func testGridColumnsAndUpdatedPreviewCapScaleByWidth() {
        XCTAssertEqual(DynamicUPHubLayoutPolicy.gridColumnCount(for: 1080, horizontalSizeClass: .regular), 7)
        XCTAssertEqual(DynamicUPHubLayoutPolicy.gridColumnCount(for: 920, horizontalSizeClass: .regular), 6)
        XCTAssertEqual(DynamicUPHubLayoutPolicy.gridColumnCount(for: 760, horizontalSizeClass: .regular), 5)
        XCTAssertEqual(DynamicUPHubLayoutPolicy.gridColumnCount(for: 365, horizontalSizeClass: .compact), 4)
        XCTAssertEqual(DynamicUPHubLayoutPolicy.gridColumnCount(for: 365, horizontalSizeClass: .compact, isAccessibilitySize: true), 2)
        XCTAssertEqual(DynamicUPHubLayoutPolicy.defaultUpdatedPreviewCount(columnCount: 7), 7)
        XCTAssertEqual(DynamicUPHubLayoutPolicy.defaultUpdatedPreviewCount(columnCount: 5), 10)
        XCTAssertEqual(DynamicUPHubLayoutPolicy.defaultUpdatedPreviewCount(columnCount: 4), 8)
    }

    func testPartitionItemsDeduplicatesAcrossSectionsAndSearchMergesBadges() {
        let liveRoom = LiveRoom(
            roomID: 901, title: "春赛复盘", uname: "赵俊日", uid: 1, face: nil,
            cover: nil, keyframe: nil, online: nil, areaName: nil, parentAreaName: nil, liveStatus: 1)
        let portalItems = [
            DynamicTopUploaderStripItem(owner: VideoOwner(mid: 1, name: "赵俊日", face: nil), liveRoom: liveRoom, hasUpdate: true),
            DynamicTopUploaderStripItem(owner: VideoOwner(mid: 2, name: "马督工", face: nil), liveRoom: nil, hasUpdate: true),
            DynamicTopUploaderStripItem(owner: VideoOwner(mid: 2, name: "马督工", face: nil), liveRoom: nil, hasUpdate: false),
            DynamicTopUploaderStripItem(owner: VideoOwner(mid: 3, name: "老番茄", face: nil), liveRoom: nil, hasUpdate: false),
        ]
        let followed = [
            VideoOwner(mid: 1, name: "赵俊日", face: nil),
            VideoOwner(mid: 2, name: "马督工", face: nil),
            VideoOwner(mid: 4, name: "章北海", face: nil),
        ]

        let browse = DynamicUPHubLayoutPolicy.partitionItems(
            portalItems: portalItems, followedOwners: followed, searchQuery: "", searchResults: [])
        XCTAssertEqual(browse.live.map(\.owner.mid), [1])
        XCTAssertTrue(browse.live.first?.hasUpdate == true)
        XCTAssertEqual(browse.updated.map(\.owner.mid), [2])
        XCTAssertEqual(browse.others.map(\.owner.mid), [3, 4])
        XCTAssertEqual(browse.firstPreferredOwner?.mid, 1)

        // Search matches room title locally and preserves portal live/update metadata for server search hits.
        let roomSearch = DynamicUPHubLayoutPolicy.partitionItems(
            portalItems: portalItems, followedOwners: followed, searchQuery: "复盘", searchResults: [])
        XCTAssertEqual(roomSearch.live.map(\.owner.mid), [1])
        XCTAssertTrue(roomSearch.updated.isEmpty)
        XCTAssertTrue(roomSearch.others.isEmpty)

        let serverMerged = DynamicUPHubLayoutPolicy.partitionItems(
            portalItems: portalItems,
            followedOwners: followed,
            searchQuery: "马",
            searchResults: [VideoOwner(mid: 2, name: "马督工", face: nil), VideoOwner(mid: 5, name: "马前卒", face: nil)])
        XCTAssertEqual(serverMerged.updated.map(\.owner.mid), [2])
        XCTAssertEqual(serverMerged.others.map(\.owner.mid), [5])
    }

    func testMakePortalUploaderItemsPreservesHasUpdateAndRespectsLimit() throws {
        let json = """
        {
          "live_users": {
            "count": 1,
            "items": [
              { "mid": 10, "uname": "直播UP", "room_id": 1001, "title": "开播测试" }
            ]
          },
          "up_list": {
            "items": [
              { "mid": 10, "uname": "直播UP", "has_update": true },
              { "mid": 11, "uname": "更新UP", "has_update": true },
              { "mid": 12, "uname": "普通UP", "has_update": false }
            ],
            "has_more": false
          }
        }
        """
        let portal = try JSONDecoder().decode(DynamicPortalData.self, from: Data(json.utf8))
        let all = DynamicFeedLifecycleCoordinator.makePortalUploaderItems(portal: portal, limit: nil)
        XCTAssertEqual(all.map(\.owner.mid), [10, 11, 12])
        XCTAssertTrue(all[0].isLive)
        XCTAssertTrue(all[0].hasUpdate)
        XCTAssertFalse(all[1].isLive)
        XCTAssertTrue(all[1].hasUpdate)
        XCTAssertFalse(all[2].hasUpdate)

        let capped = DynamicFeedLifecycleCoordinator.makePortalUploaderItems(portal: portal, limit: 2)
        XCTAssertEqual(capped.map(\.owner.mid), [10, 11])
    }

    func testPadSplitPaneSafeContentWidthUsesPaneWidthNotWindowWidth() {
        let width = AdaptiveLayoutPolicy.safeContentWidth(
            containerSize: CGSize(width: 1071.5, height: 1032),
            safeAreaInsets: EdgeInsets(),
            windowBoundsSize: CGSize(width: 1376, height: 1032),
            windowSafeAreaInsets: EdgeInsets(),
            userInterfaceIdiom: .pad)
        XCTAssertEqual(width, 1071.5, accuracy: 0.1)
    }

    func testSelectedHeaderCardPolicyCoversSurfaceStackingAndSpaceAffordance() {
        // Single-column white feed uses non-grouped secondarySystemBackground; multi-column grouped feed uses grouped surface.
        XCTAssertFalse(DynamicUPSelectedHeaderPolicy.usesGroupedCardSurface(usesMultiColumnFeed: false))
        XCTAssertTrue(DynamicUPSelectedHeaderPolicy.usesGroupedCardSurface(usesMultiColumnFeed: true))

        // Compact phone with single return-to-UP-list pill stays single-row (even with a live pill).
        XCTAssertFalse(
            DynamicUPSelectedHeaderPolicy.stacksActionsVertically(
                isAccessibilitySize: false, isCompactWidth: true, hasLiveAction: false, trailingActionCount: 1))
        XCTAssertFalse(
            DynamicUPSelectedHeaderPolicy.stacksActionsVertically(
                isAccessibilitySize: false, isCompactWidth: true, hasLiveAction: true, trailingActionCount: 1))
        // Accessibility text sizes or live + 2 trailing pills stack vertically to prevent cramping.
        XCTAssertTrue(
            DynamicUPSelectedHeaderPolicy.stacksActionsVertically(
                isAccessibilitySize: true, isCompactWidth: true, hasLiveAction: false, trailingActionCount: 1))
        XCTAssertTrue(
            DynamicUPSelectedHeaderPolicy.stacksActionsVertically(
                isAccessibilitySize: false, isCompactWidth: true, hasLiveAction: true, trailingActionCount: 2))
        XCTAssertFalse(
            DynamicUPSelectedHeaderPolicy.stacksActionsVertically(
                isAccessibilitySize: false, isCompactWidth: false, hasLiveAction: true, trailingActionCount: 2))

        // Space affordance requires a valid owner MID and navigation action.
        XCTAssertTrue(DynamicUPSelectedHeaderPolicy.showsSpaceAffordance(ownerMID: 12345, hasSpaceAction: true))
        XCTAssertFalse(DynamicUPSelectedHeaderPolicy.showsSpaceAffordance(ownerMID: 0, hasSpaceAction: true))
        XCTAssertFalse(DynamicUPSelectedHeaderPolicy.showsSpaceAffordance(ownerMID: 12345, hasSpaceAction: false))
    }

    func testHoneycombRowPatternPreviewCapAndChunking() {
        let phone = DynamicUPHubLayoutPolicy.honeycombRowPattern(for: 365, horizontalSizeClass: .compact)
        XCTAssertEqual(phone.wide, 4)
        XCTAssertEqual(phone.narrow, 3)

        let phoneA11y = DynamicUPHubLayoutPolicy.honeycombRowPattern(
            for: 365, horizontalSizeClass: .compact, isAccessibilitySize: true)
        XCTAssertEqual(phoneA11y.wide, 3)
        XCTAssertEqual(phoneA11y.narrow, 2)

        let padPortrait = DynamicUPHubLayoutPolicy.honeycombRowPattern(for: 760, horizontalSizeClass: .regular)
        XCTAssertEqual(padPortrait.wide, 5)
        XCTAssertEqual(padPortrait.narrow, 4)

        let padWide = DynamicUPHubLayoutPolicy.honeycombRowPattern(for: 1080, horizontalSizeClass: .regular)
        XCTAssertEqual(padWide.wide, 7)
        XCTAssertEqual(padWide.narrow, 6)

        XCTAssertEqual(DynamicUPHubLayoutPolicy.defaultHoneycombUpdatedPreviewCount(wideCount: 4, narrowCount: 3), 11)
        XCTAssertEqual(DynamicUPHubLayoutPolicy.defaultHoneycombUpdatedPreviewCount(wideCount: 3, narrowCount: 2), 8)
        XCTAssertEqual(DynamicUPHubLayoutPolicy.defaultHoneycombUpdatedPreviewCount(wideCount: 5, narrowCount: 4), 9)
        XCTAssertEqual(DynamicUPHubLayoutPolicy.defaultHoneycombUpdatedPreviewCount(wideCount: 7, narrowCount: 6), 13)

        XCTAssertTrue(DynamicUPHubLayoutPolicy.honeycombRows(from: [Int](), wideCount: 4, narrowCount: 3).isEmpty)
        let rows = DynamicUPHubLayoutPolicy.honeycombRows(from: Array(1...12), wideCount: 4, narrowCount: 3)
        XCTAssertEqual(rows, [[1, 2, 3, 4], [5, 6, 7], [8, 9, 10, 11], [12]])
    }

    func testHoneycombScrollTransitionScaleRespectsIdentityEdgeAndReduceMotion() {
        XCTAssertEqual(
            DynamicUPHubLayoutPolicy.honeycombScrollTransitionScale(phaseValue: 1.0, reduceMotion: true),
            1.0,
            accuracy: 0.0001)
        XCTAssertEqual(
            DynamicUPHubLayoutPolicy.honeycombScrollTransitionScale(phaseValue: 0.0, reduceMotion: false),
            1.0,
            accuracy: 0.0001)

        let topEdge = DynamicUPHubLayoutPolicy.honeycombScrollTransitionScale(phaseValue: -1.0, reduceMotion: false)
        let bottomEdge = DynamicUPHubLayoutPolicy.honeycombScrollTransitionScale(phaseValue: 1.0, reduceMotion: false)
        XCTAssertEqual(topEdge, bottomEdge, accuracy: 0.0001)
        XCTAssertEqual(topEdge, 0.86, accuracy: 0.0001)

        let midTransition = DynamicUPHubLayoutPolicy.honeycombScrollTransitionScale(phaseValue: 0.5, reduceMotion: false)
        XCTAssertGreaterThan(midTransition, topEdge)
        XCTAssertLessThan(midTransition, 1.0)

        XCTAssertEqual(DynamicUPHubDisplayStyle.allCases, [.honeycomb, .grid, .list])
    }

    func testPaginationAutoLoadAndPrefetchPolicies() {
        XCTAssertTrue(
            DynamicUPHubLayoutPolicy.shouldAutoLoadMore(
                isLoading: false, hasMore: true, hasError: false, hasInitialPage: true))
        XCTAssertFalse(
            DynamicUPHubLayoutPolicy.shouldAutoLoadMore(
                isLoading: true, hasMore: true, hasError: false, hasInitialPage: true))
        XCTAssertFalse(
            DynamicUPHubLayoutPolicy.shouldAutoLoadMore(
                isLoading: false, hasMore: false, hasError: false, hasInitialPage: true))
        XCTAssertFalse(
            DynamicUPHubLayoutPolicy.shouldAutoLoadMore(
                isLoading: false, hasMore: true, hasError: true, hasInitialPage: true))
        XCTAssertFalse(
            DynamicUPHubLayoutPolicy.shouldAutoLoadMore(
                isLoading: false, hasMore: true, hasError: false, hasInitialPage: false))

        XCTAssertFalse(DynamicUPHubLayoutPolicy.shouldPrefetchMore(rowIndex: 0, totalRows: 0))
        XCTAssertFalse(DynamicUPHubLayoutPolicy.shouldPrefetchMore(rowIndex: 5, totalRows: 10))
        XCTAssertFalse(DynamicUPHubLayoutPolicy.shouldPrefetchMore(rowIndex: 7, totalRows: 10))
        XCTAssertTrue(DynamicUPHubLayoutPolicy.shouldPrefetchMore(rowIndex: 8, totalRows: 10))
        XCTAssertTrue(DynamicUPHubLayoutPolicy.shouldPrefetchMore(rowIndex: 9, totalRows: 10))
        XCTAssertTrue(DynamicUPHubLayoutPolicy.shouldPrefetchMore(rowIndex: 0, totalRows: 1))
    }

    func testDynamicAndSearchTitleScrollSamplesClampBeyondFadeThreshold() {
        let saturation = FeedChromeTitleState.fadeDistance + 4

        let hubTopA = DynamicUPHubTitleScrollSample.quantized(sum: 10.0, insetsTop: 59)
        let hubTopB = DynamicUPHubTitleScrollSample.quantized(sum: 10.6, insetsTop: 59)
        let hubDeepA = DynamicUPHubTitleScrollSample.quantized(sum: 120, insetsTop: 59)
        let hubDeepB = DynamicUPHubTitleScrollSample.quantized(sum: 6_400, insetsTop: 59)
        XCTAssertNotEqual(hubTopA, hubTopB)
        XCTAssertEqual(hubDeepA, hubDeepB)
        XCTAssertEqual(hubDeepA.sum, saturation)

        let feedTopA = DynamicFeedTitleScrollSample.quantized(sum: 0.2, insetsTop: 59)
        let feedTopB = DynamicFeedTitleScrollSample.quantized(sum: 12.0, insetsTop: 59)
        let feedDeepA = DynamicFeedTitleScrollSample.quantized(sum: 120, insetsTop: 59)
        let feedDeepB = DynamicFeedTitleScrollSample.quantized(sum: 6_400, insetsTop: 59)
        XCTAssertTrue(feedTopA.isAtTop)
        XCTAssertFalse(feedTopB.isAtTop)
        XCTAssertNotEqual(feedTopA, feedTopB)
        XCTAssertEqual(feedDeepA, feedDeepB)
        XCTAssertEqual(feedDeepA.sum, saturation)

        let feedNoTitleA = DynamicFeedTitleScrollSample.quantized(sum: 20, insetsTop: 59, tracksTitle: false)
        let feedNoTitleB = DynamicFeedTitleScrollSample.quantized(sum: 6_400, insetsTop: 59, tracksTitle: false)
        XCTAssertEqual(feedNoTitleA, feedNoTitleB)

        let searchTopA = SearchTitleScrollSample.quantized(sum: 0.2, insetsTop: 59)
        let searchTopB = SearchTitleScrollSample.quantized(sum: 12.0, insetsTop: 59)
        let searchDeepA = SearchTitleScrollSample.quantized(sum: 120, insetsTop: 59)
        let searchDeepB = SearchTitleScrollSample.quantized(sum: 6_400, insetsTop: 59)
        XCTAssertTrue(searchTopA.isAtTop)
        XCTAssertFalse(searchTopB.isAtTop)
        XCTAssertNotEqual(searchTopA, searchTopB)
        XCTAssertEqual(searchDeepA, searchDeepB)
        XCTAssertEqual(searchDeepA.sum, saturation)

        let searchNoTitleA = SearchTitleScrollSample.quantized(sum: 20, insetsTop: 59, tracksTitle: false)
        let searchNoTitleB = SearchTitleScrollSample.quantized(sum: 6_400, insetsTop: 59, tracksTitle: false)
        XCTAssertEqual(searchNoTitleA, searchNoTitleB)
    }
}
