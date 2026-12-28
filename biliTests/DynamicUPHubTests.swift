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
}
