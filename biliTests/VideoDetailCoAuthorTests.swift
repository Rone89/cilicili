import SwiftUI
import UIKit
import XCTest

@testable import bili

@MainActor final class VideoDetailCoAuthorTests: XCTestCase {
    func testVideoItemDecodesCoAuthorStaffAndMergesSafely() throws {
        let json = """
        {
          "bvid": "BV1coauthor99",
          "aid": 998877,
          "title": "联合投稿测试视频",
          "owner": {
            "mid": 1001,
            "name": "星穹长明",
            "face": "http://i0.hdslb.com/bfs/face/1001.jpg"
          },
          "staff": [
            {
              "mid": 1001,
              "title": "UP主",
              "name": "星穹长明",
              "face": "http://i0.hdslb.com/bfs/face/1001.jpg",
              "follower": 1284000
            },
            {
              "mid": 1002,
              "title": "参演",
              "name": "林间拾光",
              "face": "http://i0.hdslb.com/bfs/face/1002.jpg",
              "follower": 462000
            },
            {
              "mid": 1002,
              "title": "参演",
              "name": "林间拾光",
              "face": "http://i0.hdslb.com/bfs/face/1002.jpg"
            },
            {
              "mid": 1003,
              "title": "",
              "name": "阿澈剪辑室",
              "face": "http://i0.hdslb.com/bfs/face/1003.jpg"
            }
          ]
        }
        """
        let decoded = try JSONDecoder().decode(VideoItem.self, from: Data(json.utf8))
        XCTAssertTrue(decoded.isCoAuthored)
        XCTAssertEqual(decoded.effectiveStaffMembers.map(\.mid), [1001, 1002, 1003])
        XCTAssertEqual(decoded.effectiveStaffMembers[0].displayRole(isPrimary: true), "UP主")
        XCTAssertEqual(decoded.effectiveStaffMembers[1].displayRole(isPrimary: false), "参演")
        XCTAssertEqual(decoded.effectiveStaffMembers[2].displayRole(isPrimary: false), "参演")
        XCTAssertEqual(decoded.effectiveStaffMembers[0].face, "https://i0.hdslb.com/bfs/face/1001.jpg")

        // Merging a seed item (no staff) with full detail preserves staff.
        let seed = VideoItem(
            bvid: "BV1coauthor99", aid: 998877, title: "联合投稿测试视频", pic: nil, desc: nil, duration: 120,
            pubdate: nil, owner: VideoOwner(mid: 1001, name: "星穹长明", face: nil), stat: nil, cid: 555, pages: nil,
            dimension: nil)
        XCTAssertFalse(seed.isCoAuthored)
        let merged = seed.mergingFilledValues(from: decoded)
        XCTAssertTrue(merged.isCoAuthored)
        XCTAssertEqual(merged.effectiveStaffMembers.count, 3)

        // Single-member staff array must NOT be treated as co-authored.
        let singleStaff = VideoItem(
            bvid: "BV1single0001", aid: 1, title: "单人视频", pic: nil, desc: nil, duration: 60, pubdate: nil,
            owner: VideoOwner(mid: 1001, name: "星穹长明", face: nil), stat: nil, cid: 1, pages: nil, dimension: nil,
            staff: [VideoStaffMember(mid: 1001, title: "UP主", name: "星穹长明", face: nil)])
        XCTAssertFalse(singleStaff.isCoAuthored)
        XCTAssertTrue(singleStaff.effectiveStaffMembers.isEmpty)
    }

    func testCoAuthorPolicyOrdersPrimaryFirstAndSuppressesSelfFollow() {
        let members = [
            VideoStaffMember(mid: 2002, title: "参演", name: "参演A", face: nil),
            VideoStaffMember(mid: 2001, title: "", name: "主UP", face: nil),
            VideoStaffMember(mid: 2003, title: "后期", name: "后期B", face: nil),
        ]
        let primary = VideoOwner(mid: 2001, name: "主UP", face: nil)
        let resolved = VideoDetailCoAuthorStripPolicy.resolvedMembers(staff: members, primaryOwner: primary)
        XCTAssertEqual(resolved.map(\.mid), [2001, 2002, 2003])
        XCTAssertEqual(VideoDetailCoAuthorStripPolicy.roleText(for: resolved[0], at: 0, primaryOwnerMID: 2001), "UP主")
        XCTAssertEqual(VideoDetailCoAuthorStripPolicy.roleText(for: resolved[1], at: 1, primaryOwnerMID: 2001), "参演")
        XCTAssertEqual(VideoDetailCoAuthorStripPolicy.roleText(for: resolved[2], at: 2, primaryOwnerMID: 2001), "后期")

        XCTAssertFalse(VideoDetailCoAuthorStripPolicy.showsFollowControls(for: 2001, currentUserMID: 2001))
        XCTAssertTrue(VideoDetailCoAuthorStripPolicy.showsFollowControls(for: 2002, currentUserMID: 2001))
    }

    func testInteractionStateAndConfirmationPreservePerStaffFollowStates() {
        var state = VideoInteractionState(
            isLiked: false, coinCount: 0, isFavorited: false, isFollowing: true,
            staffFollowingByMID: [1001: true, 1002: false, 1003: true])
        XCTAssertTrue(state.isFollowing(mid: 1001, primaryOwnerMID: 1001))
        XCTAssertFalse(state.isFollowing(mid: 1002, primaryOwnerMID: 1001))
        XCTAssertTrue(state.isFollowing(mid: 1003, primaryOwnerMID: 1001))

        let confirmation = VideoDetailInteractionMutationConfirmation(kind: .follow, state: state)
        let refreshed = VideoInteractionState(isLiked: true, coinCount: 1, isFavorited: false, isFollowing: false)
        let reconciled = confirmation.reconciling(refreshed)
        XCTAssertTrue(reconciled.isFollowing)
        XCTAssertEqual(reconciled.staffFollowingByMID[1001], true)
        XCTAssertEqual(reconciled.staffFollowingByMID[1002], false)
        XCTAssertEqual(reconciled.staffFollowingByMID[1003], true)
        XCTAssertTrue(reconciled.isLiked)

        state.staffFollowingByMID.removeAll()
        XCTAssertTrue(state.isFollowing(mid: 1001, primaryOwnerMID: 1001))
        XCTAssertFalse(state.isFollowing(mid: 1002, primaryOwnerMID: 1001))
    }

    func testNativeCoAuthorStripLayoutTopAlignsNameAndScrollsWhenOverflowing() {
        let members = [
            VideoStaffMember(mid: 1001, title: "UP主", name: "星穹长明", face: nil),
            VideoStaffMember(mid: 1002, title: "参演", name: "林间拾光", face: nil),
            VideoStaffMember(mid: 1003, title: "后期", name: "阿澈剪辑室", face: nil),
            VideoStaffMember(mid: 1004, title: "摄影", name: "夜行摄影机Pro", face: nil),
        ]
        var openedOwners: [VideoOwner] = []
        let strip = VideoDetailNativeCoAuthorStripView(frame: CGRect(x: 0, y: 0, width: 390, height: 44))
        let bleedInsets = UIEdgeInsets(top: 0, left: 16, bottom: 0, right: 16)
        strip.configure(
            members: members,
            primaryOwnerMID: 1001,
            currentUserMID: 1004,
            isFollowing: { $0 == 1002 },
            isMutatingFollow: { _ in false },
            avatarSide: VideoDetailCoAuthorStripPolicy.compactAvatarSide,
            horizontalInsets: bleedInsets,
            nameFont: .systemFont(ofSize: 15, weight: .semibold),
            roleFont: .systemFont(ofSize: 12, weight: .regular),
            appTintColor: .systemPink,
            displayScale: 3,
            animated: false,
            onFollowMID: { _ in },
            onOpenSpace: { openedOwners.append($0) }
        )
        strip.layoutIfNeeded()

        XCTAssertEqual(strip.itemCountForTesting, 4)
        XCTAssertNil(strip.layer.mask, "Co-author strip should render edge-to-edge without feather fade mask")
        for index in 0..<4 {
            // Name label top aligns with avatar top; role label bottom aligns with avatar bottom.
            XCTAssertLessThanOrEqual(strip.avatarAndNameTopDeltaForTesting(at: index), 1.0)
            XCTAssertLessThanOrEqual(strip.avatarAndRoleBottomDeltaForTesting(at: index), 1.0)
        }

        // First 3 members have 2 menu actions (space + follow); 4th is current user so only space.
        XCTAssertEqual(strip.avatarMenuForTesting(at: 0)?.children.count, 2)
        XCTAssertEqual(strip.avatarMenuForTesting(at: 0)?.children.last?.title, "关注")
        XCTAssertEqual(strip.avatarMenuForTesting(at: 1)?.children.last?.title, "取消关注")
        XCTAssertEqual(strip.avatarMenuForTesting(at: 3)?.children.count, 1)

        // Tapping right name area opens personal space directly.
        strip.triggerNameTapForTesting(at: 1)
        XCTAssertEqual(openedOwners.map(\.mid), [1002])

        // 4 co-authors exceed 358pt visible width inside 390pt full-bleed strip -> scrollable without fade mask.
        let scrollView = strip.scrollViewForTesting
        XCTAssertEqual(scrollView.contentInset, bleedInsets)
        XCTAssertEqual(scrollView.contentOffset.x, -16, accuracy: 0.5)
        XCTAssertGreaterThan(scrollView.contentSize.width, scrollView.bounds.width - 32 + 1)
        XCTAssertTrue(scrollView.isScrollEnabled)
    }

    func testCoAuthorBatchRelationDecoderHandlesMixedAttributes() throws {
        let json = """
        {
          "1001": { "mid": 1001, "attribute": 2 },
          "1002": { "mid": 1002, "attribute": 6 },
          "1003": { "mid": 1003, "attribute": 0 },
          "1004": { "mid": 1004, "attribute": 128 }
        }
        """
        let decoded = try JSONDecoder().decode([String: UploaderViewerRelation].self, from: Data(json.utf8))
        XCTAssertEqual(decoded["1001"]?.following, true)
        XCTAssertEqual(decoded["1002"]?.following, true)
        XCTAssertEqual(decoded["1003"]?.following, false)
        XCTAssertEqual(decoded["1004"]?.following, false)
    }

    func testWideLayoutStacksCoAuthorRowAboveActionButtonsAndKeepsSingleOwnerOneRow() {
        let primaryOwner = VideoOwner(mid: 1001, name: "星穹长明", face: nil)
        let coAuthorMembers = [
            VideoStaffMember(mid: 1001, title: "UP主", name: "星穹长明", face: nil),
            VideoStaffMember(mid: 1002, title: "参演", name: "林间拾光", face: nil),
            VideoStaffMember(mid: 1003, title: "后期", name: "阿澈剪辑室", face: nil),
            VideoStaffMember(mid: 1004, title: "摄影", name: "夜行摄影机Pro", face: nil),
        ]

        let coAuthorDesc = VideoDetailDescriptionRenderStore()
        var coAuthorSnapshot = coAuthorDesc.snapshot
        coAuthorSnapshot.owner = primaryOwner
        coAuthorSnapshot.staffMembers = coAuthorMembers
        coAuthorSnapshot.hasResolvedDetailMetadata = true
        coAuthorDesc.update(coAuthorSnapshot)

        let singleDesc = VideoDetailDescriptionRenderStore()
        var singleSnapshot = singleDesc.snapshot
        singleSnapshot.owner = primaryOwner
        singleSnapshot.staffMembers = []
        singleSnapshot.hasResolvedDetailMetadata = true
        singleDesc.update(singleSnapshot)

        let interactionStore = VideoDetailInteractionRenderStore()
        let placeholderStore = VideoDetailPlayerPlaceholderRenderStore()

        let makeSpec: (VideoDetailDescriptionRenderStore) -> VideoDetailNativeActionsSpec = { desc in
            VideoDetailNativeActionsSpec(
                descriptionStore: desc,
                interactionStore: interactionStore,
                placeholderStore: placeholderStore,
                aid: 998877,
                showsNetworkDiagnosticsButton: false,
                onFollow: {},
                onFollowMID: { _ in },
                onLike: {},
                onCoin: {},
                onFavorite: {},
                onRepost: {},
                onTripleAction: nil,
                onOpenDanmakuComposer: {},
                onShowNetworkDiagnostics: {},
                onRetryPlayURL: {},
                onNoticeMessage: { _ in }
            )
        }

        // Duo unfolded inner landscape split detail column (~671pt wide, 24pt horizontal inset)
        let wideCoAuthorSpec = makeSpec(coAuthorDesc)
        let wideCoAuthorLayout = VideoDetailNativeActionsLayoutCalculator.measure(
            spec: wideCoAuthorSpec,
            layoutWidth: 671,
            standardHorizontalInset: 24,
            isDuoUnfoldedInnerDisplay: true,
            actionButtonStyle: .plain,
            showsActionCounts: true,
            contentSizeCategory: .large,
            isAccessibilityDynamicType: false,
            activeFallbackMessage: nil,
            activeInteractionMessage: nil)

        XCTAssertTrue(wideCoAuthorLayout.usesWideOwnerStrip)
        XCTAssertTrue(wideCoAuthorLayout.stacksWideOwnerAndActions)
        XCTAssertEqual(
            wideCoAuthorLayout.stripHeight,
            wideCoAuthorLayout.wideOwnerRowHeight + VideoDetailSummarySpacingPolicy.compactOwnerToActions
                + VideoDetailActionStrip.Metrics.rowHeight,
            accuracy: 0.5)

        // Single-UP video on the same wide display stays on a single row.
        let wideSingleLayout = VideoDetailNativeActionsLayoutCalculator.measure(
            spec: makeSpec(singleDesc),
            layoutWidth: 671,
            standardHorizontalInset: 24,
            isDuoUnfoldedInnerDisplay: true,
            actionButtonStyle: .plain,
            showsActionCounts: true,
            contentSizeCategory: .large,
            isAccessibilityDynamicType: false,
            activeFallbackMessage: nil,
            activeInteractionMessage: nil)

        XCTAssertTrue(wideSingleLayout.usesWideOwnerStrip)
        XCTAssertFalse(wideSingleLayout.stacksWideOwnerAndActions)
        XCTAssertEqual(wideSingleLayout.stripHeight, wideSingleLayout.wideOwnerRowHeight, accuracy: 0.5)

        // Verify actual cell frames: Row 1 is full-bleed co-author strip, Row 2 is action buttons below it.
        let dependencies = AppDependencies()
        let env = VideoDetailDetailCellEnvironment(
            dependencies: dependencies, libraryStore: dependencies.libraryStore,
            sessionStore: dependencies.sessionStore, colorScheme: .light, appContentColorScheme: .light,
            appThemeTintColor: .pink, appThemeTintFillColor: .pink, dynamicTypeSize: .large,
            actionButtonStyle: .plain, showsActionCounts: true, videoCoverAspectRatio: .sixteenByNine,
            standardHorizontalInset: 24, isDuoUnfoldedInnerDisplay: true, markRelatedVideoNavigation: nil,
            openVideo: nil, prewarmVideoRoute: nil, openAppURL: nil, openVideoOwnerRoute: nil,
            shouldAllowVideoRouteTap: nil, commentContentOwnerMID: 1001)
        let stateController = VideoDetailNativeActionsStateController()
        let cell = VideoDetailActionsNativeCollectionViewCell(
            frame: CGRect(x: 0, y: 0, width: 671, height: wideCoAuthorLayout.totalHeight))
        cell.configure(
            layout: wideCoAuthorLayout,
            spec: wideCoAuthorSpec,
            environment: env,
            stateController: stateController,
            animatedTransitions: false)
        cell.layoutIfNeeded()

        XCTAssertEqual(cell.coAuthorStripFrameForTesting.minX, 0, accuracy: 0.5)
        XCTAssertEqual(cell.coAuthorStripFrameForTesting.width, 671, accuracy: 0.5)
        XCTAssertEqual(
            cell.coAuthorStripViewForTesting.scrollViewForTesting.contentInset,
            UIEdgeInsets(top: 0, left: 24, bottom: 0, right: 24))
        XCTAssertGreaterThanOrEqual(
            cell.wideActionsFrameInCellForTesting.minY,
            cell.coAuthorStripFrameForTesting.maxY + VideoDetailSummarySpacingPolicy.compactOwnerToActions - 0.5)

        // Duo folded outer display (~466pt wide): full-bleed across the entire screen width even if contentView lags.
        let duoOuterLayout = VideoDetailNativeActionsLayoutCalculator.measure(
            spec: wideCoAuthorSpec,
            layoutWidth: 466,
            standardHorizontalInset: 16,
            isDuoUnfoldedInnerDisplay: false,
            actionButtonStyle: .plain,
            showsActionCounts: true,
            contentSizeCategory: .large,
            isAccessibilityDynamicType: false,
            activeFallbackMessage: nil,
            activeInteractionMessage: nil)
        XCTAssertFalse(duoOuterLayout.usesWideOwnerStrip)
        let duoOuterCell = VideoDetailActionsNativeCollectionViewCell(
            frame: CGRect(x: 0, y: 0, width: 466, height: duoOuterLayout.totalHeight))
        duoOuterCell.configure(
            layout: duoOuterLayout,
            spec: wideCoAuthorSpec,
            environment: env,
            stateController: stateController,
            animatedTransitions: false)
        duoOuterCell.layoutIfNeeded()
        XCTAssertEqual(duoOuterCell.coAuthorStripFrameForTesting.minX, 0, accuracy: 0.5)
        XCTAssertEqual(duoOuterCell.coAuthorStripFrameForTesting.width, 466, accuracy: 0.5)
        XCTAssertEqual(
            duoOuterCell.coAuthorStripViewForTesting.scrollViewForTesting.contentInset,
            UIEdgeInsets(top: 0, left: 16, bottom: 0, right: 16))
    }
}
