import SwiftUI
import UIKit
import XCTest

@testable import bili

@MainActor final class P2UIDeduplicationTests: XCTestCase {
    // MARK: - 1. Comment Reply Thread Presentation Policy

    func testCommentReplyThreadPresentationPolicyBlockedMIDsAndTotals() {
        let mids = CommentReplyThreadPresentationPolicy.blockedMIDs(from: [Int64(101), Int64(202), Int64(101)])
        XCTAssertEqual(mids, [101, 202])

        XCTAssertEqual(CommentReplyThreadPresentationPolicy.totalReplyCount(rootReplyCount: 12, loadedCount: 4), 12)
        XCTAssertEqual(CommentReplyThreadPresentationPolicy.totalReplyCount(rootReplyCount: 3, loadedCount: 8), 8)
        XCTAssertEqual(CommentReplyThreadPresentationPolicy.totalReplyCount(rootReplyCount: nil, loadedCount: 5), 5)
    }

    func testCommentReplyThreadPresentationPolicyDelaysAndTreeSnapshot() {
        XCTAssertEqual(CommentReplyThreadPresentationPolicy.anchorScrollDelayMilliseconds(isLoaded: true), 180)
        XCTAssertEqual(CommentReplyThreadPresentationPolicy.anchorScrollDelayMilliseconds(isLoaded: false), 120)
        XCTAssertEqual(CommentReplyThreadPresentationPolicy.dialogFocusScrollDelayMilliseconds(isLoaded: true), 140)
        XCTAssertEqual(CommentReplyThreadPresentationPolicy.dialogFocusScrollDelayMilliseconds(isLoaded: false), 90)

        let failed = CommentReplyThreadPresentationPolicy.treeStateSnapshot(
            replyCount: 3, hasMoreReplies: true, hasFoldCard: false, state: .failed("err"))
        XCTAssertEqual(failed.loadedCount, 3)
        XCTAssertTrue(failed.hasMore)
        XCTAssertFalse(failed.hasFoldCard)
        XCTAssertTrue(failed.isFailed)

        let loaded = CommentReplyThreadPresentationPolicy.treeStateSnapshot(
            replyCount: 7, hasMoreReplies: false, hasFoldCard: true, state: .loaded)
        XCTAssertEqual(loaded.loadedCount, 7)
        XCTAssertFalse(loaded.hasMore)
        XCTAssertTrue(loaded.hasFoldCard)
        XCTAssertFalse(loaded.isFailed)

        XCTAssertTrue(CommentReplyThreadPresentationPolicy.shouldTriggerDialogFocusScroll(
            focusReplyID: 42, replyIDs: [10, 42, 99]))
        XCTAssertFalse(CommentReplyThreadPresentationPolicy.shouldTriggerDialogFocusScroll(
            focusReplyID: 42, replyIDs: [10, 99]))
    }

    // MARK: - 2. Home Feed Press Visual Style

    func testHomeFeedPressVisualStylesPreserveDistinctCellValues() {
        XCTAssertEqual(HomeFeedPressVisualStyle.videoCard.pressedAlpha, 0.94, accuracy: 0.0001)
        XCTAssertEqual(HomeFeedPressVisualStyle.videoCard.pressedScale, 0.985, accuracy: 0.0001)
        XCTAssertEqual(HomeFeedPressVisualStyle.videoCard.duration, 0.12, accuracy: 0.0001)

        XCTAssertEqual(HomeFeedPressVisualStyle.markerCard.pressedAlpha, 0.88, accuracy: 0.0001)
        XCTAssertEqual(HomeFeedPressVisualStyle.markerCard.pressedScale, 0.98, accuracy: 0.0001)
        XCTAssertEqual(HomeFeedPressVisualStyle.markerCard.duration, 0.14, accuracy: 0.0001)
    }

    // MARK: - 3. App Video Sheet Resolution

    func testAppVideoSheetResolutionSplitCommentsAndSplitPlayer() {
        let splitContext = AppVideoSheetContext(
            adaptiveMode: .twoColumnSplit,
            horizontalSizeClassIsRegular: true,
            usesDuoFoldedHorizontalBounds: false,
            usesFullscreenLayout: false,
            containerWidth: 1024,
            containerHeight: 768,
            playerBottomY: 360,
            playerCenterX: 300,
            videoAspectRatio: 16.0 / 9.0,
            splitCommentsWidth: 380,
            splitPlayerColumnWidth: 644
        )
        let commentsRes = AppVideoSheetResolution.resolve(
            context: splitContext,
            kind: .detailContent,
            shortContentFraction: 0.45,
            customDetents: nil,
            hasSelectedDetent: false,
            anchorsToSplitCommentsColumn: true,
            anchorsToSplitPlayerColumn: false,
            selectionItemCount: nil
        )
        XCTAssertTrue(commentsRes.usesSplitCommentsSheet)
        XCTAssertFalse(commentsRes.usesSplitPlayerSheet)
        XCTAssertNil(commentsRes.stackedBelowSpec)
        XCTAssertNil(commentsRes.portraitMaxFraction)
        XCTAssertEqual(commentsRes.detents, [.large])
        XCTAssertEqual(commentsRes.interactionDetent, .large)
        XCTAssertEqual(commentsRes.splitSheetWidth, 368, accuracy: 0.5)
        XCTAssertEqual(commentsRes.splitSheetHeight ?? 0, 752, accuracy: 0.5)

        let playerRes = AppVideoSheetResolution.resolve(
            context: splitContext,
            kind: .mediumOrLarge,
            shortContentFraction: 0.45,
            customDetents: nil,
            hasSelectedDetent: false,
            anchorsToSplitCommentsColumn: false,
            anchorsToSplitPlayerColumn: true,
            selectionItemCount: 6
        )
        XCTAssertFalse(playerRes.usesSplitCommentsSheet)
        XCTAssertTrue(playerRes.usesSplitPlayerSheet)
        XCTAssertNil(playerRes.stackedBelowSpec)
        XCTAssertNil(playerRes.portraitMaxFraction)
    }

    func testAppVideoSheetResolutionCompactStackedBelowAndSelectedDetent() {
        let compactContext = AppVideoSheetContext(
            adaptiveMode: .compactStacked,
            horizontalSizeClassIsRegular: false,
            usesDuoFoldedHorizontalBounds: false,
            usesFullscreenLayout: false,
            containerWidth: 393,
            containerHeight: 852,
            playerBottomY: 280,
            playerCenterX: 196.5,
            videoAspectRatio: 16.0 / 9.0
        )
        let stackedRes = AppVideoSheetResolution.resolve(
            context: compactContext,
            kind: .detailContent,
            shortContentFraction: 0.45,
            customDetents: nil,
            hasSelectedDetent: false,
            anchorsToSplitCommentsColumn: true,
            anchorsToSplitPlayerColumn: false,
            selectionItemCount: nil
        )
        XCTAssertFalse(stackedRes.usesSplitCommentsSheet)
        XCTAssertNotNil(stackedRes.belowHeight)
        XCTAssertNotNil(stackedRes.stackedBelowSpec)

        let selectedDetentRes = AppVideoSheetResolution.resolve(
            context: compactContext,
            kind: .detailContent,
            shortContentFraction: 0.45,
            customDetents: nil,
            hasSelectedDetent: true,
            anchorsToSplitCommentsColumn: true,
            anchorsToSplitPlayerColumn: false,
            selectionItemCount: nil
        )
        XCTAssertNil(selectedDetentRes.stackedBelowSpec)
    }

    // MARK: - 4. Video Detail Expanded Content Layout Parity

    func testExpandedContentLayoutMatchesBetweenInfoAndExpandedDescriptionCalculators() {
        let store = VideoDetailDescriptionRenderStore()
        var snapshot = VideoDetailDescriptionRenderSnapshot()
        snapshot.hasResolvedDetailMetadata = true
        snapshot.titleText = "测试标题"
        snapshot.descriptionText = "第一行简介 00:30\n第二行简介，用于校验布局高度严格一致。"
        snapshot.isChargingExclusive = true
        store.update(snapshot)

        let infoLayout = VideoDetailNativeInfoLayoutCalculator.measure(
            store: store,
            isExpanded: true,
            defaultExpanded: false,
            omitsExpandedContent: false,
            layoutWidth: 393,
            standardHorizontalInset: 16,
            isDuoUnfoldedInnerDisplay: false,
            contentSizeCategory: .large,
            appThemeTintColor: .systemBlue,
            timestampDurationLimitSeconds: 180
        )
        let descLayout = VideoDetailNativeExpandedDescriptionLayoutCalculator.measure(
            store: store,
            layoutWidth: 393,
            standardHorizontalInset: 16,
            contentSizeCategory: .large,
            appThemeTintColor: .systemBlue,
            timestampDurationLimitSeconds: 180
        )

        XCTAssertTrue(infoLayout.showsExpandedContent)
        XCTAssertTrue(descLayout.hasContent)
        XCTAssertEqual(infoLayout.showsChargingChip, descLayout.showsChargingChip)
        XCTAssertEqual(infoLayout.chargingChipWidth, descLayout.chargingChipWidth, accuracy: 0.001)
        XCTAssertEqual(infoLayout.chargingChipHeight, descLayout.chargingChipHeight, accuracy: 0.001)
        XCTAssertEqual(infoLayout.showsDescription, descLayout.showsDescription)
        XCTAssertEqual(infoLayout.descriptionHeight, descLayout.descriptionHeight, accuracy: 0.001)
        XCTAssertEqual(
            infoLayout.descriptionY - (infoLayout.headerHeight + VideoDetailNativeInfoLayoutCalculator.headerExpandedSpacing),
            descLayout.descriptionY - VideoDetailNativeExpandedDescriptionLayoutCalculator.topPadding,
            accuracy: 0.001
        )
        XCTAssertEqual(
            infoLayout.descriptionAttributedText?.string,
            descLayout.descriptionAttributedText?.string
        )
        XCTAssertEqual(
            infoLayout.chargingChipHeight + VideoDetailExpandedContentLayoutCalculator.chipDescriptionSpacing,
            descLayout.descriptionY,
            accuracy: 0.001
        )
    }

    func testExpandedContentLayoutClampsChargingChipAndHandlesEmptyContent() {
        let traits = UITraitCollection(preferredContentSizeCategory: .large)
        let captionFont = UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: traits)
        let narrow = VideoDetailExpandedContentLayoutCalculator.measure(
            isChargingExclusive: true,
            hasDescriptionContent: false,
            descriptionText: "",
            startY: 10,
            contentWidth: 30,
            captionFont: captionFont,
            contentSizeCategory: .large,
            appThemeTintColor: .systemBlue,
            timestampDurationLimitSeconds: nil
        )
        XCTAssertTrue(narrow.showsChargingChip)
        XCTAssertFalse(narrow.showsDescription)
        XCTAssertEqual(narrow.chargingChipWidth, 30, accuracy: 0.001)
        XCTAssertEqual(narrow.endY, 10 + narrow.chargingChipHeight, accuracy: 0.001)

        let empty = VideoDetailExpandedContentLayoutCalculator.measure(
            isChargingExclusive: false,
            hasDescriptionContent: false,
            descriptionText: "",
            startY: 12,
            contentWidth: 320,
            captionFont: captionFont,
            contentSizeCategory: .large,
            appThemeTintColor: .systemBlue,
            timestampDurationLimitSeconds: nil
        )
        XCTAssertFalse(empty.showsChargingChip)
        XCTAssertFalse(empty.showsDescription)
        XCTAssertEqual(empty.endY, 12, accuracy: 0.001)
    }

    // MARK: - 5. Video Detail Action Strip Handlers

    func testVideoDetailActionStripHandlersWireActionsAndHaptics() async {
        var events: [String] = []
        let handlers = VideoDetailActionStripHandlers.make(
            onToggleFollow: {
                events.append("follow")
                return true
            },
            onToggleLike: {
                events.append("like")
                return false
            },
            onPerformTriple: {
                events.append("triple")
                return true
            },
            onRetryPlayURL: {
                events.append("retry")
            },
            onShowFavoriteFolders: {
                events.append("favorite")
            },
            onShowCoinPicker: {
                events.append("coin")
            },
            onOpenDanmakuComposer: {
                events.append("danmaku")
            },
            onNoticeMessage: { message in
                events.append("notice:\(message)")
            },
            lightHaptic: { events.append("haptic:light") },
            mediumHaptic: { events.append("haptic:medium") },
            successHaptic: { events.append("haptic:success") }
        )

        handlers.onCoin()
        handlers.onFavorite()
        handlers.onOpenDanmakuComposer?()
        handlers.onNoticeMessage("ok")
        XCTAssertEqual(events, ["haptic:medium", "coin", "haptic:light", "favorite", "danmaku", "notice:ok"])

        events.removeAll()
        handlers.onFollow()
        handlers.onLike()
        handlers.onTripleAction()
        handlers.onRetryPlayURL()
        try? await Task.sleep(for: .milliseconds(50))

        XCTAssertTrue(events.contains("follow"))
        XCTAssertTrue(events.contains("like"))
        XCTAssertTrue(events.contains("triple"))
        XCTAssertTrue(events.contains("retry"))
        XCTAssertEqual(events.filter { $0 == "haptic:success" }.count, 2)
    }

    // MARK: - 6. Floating Glass Notice Policy

    func testFloatingGlassNoticePolicyValues() {
        XCTAssertEqual(FloatingGlassNoticePolicy.systemImage(isSuccess: true), "checkmark.circle.fill")
        XCTAssertEqual(FloatingGlassNoticePolicy.systemImage(isSuccess: false), "exclamationmark.triangle.fill")
        XCTAssertEqual(FloatingGlassNoticePolicy.autoDismissSeconds(isSuccess: true), 2.4, accuracy: 0.001)
        XCTAssertEqual(FloatingGlassNoticePolicy.autoDismissSeconds(isSuccess: false), 4.2, accuracy: 0.001)

        XCTAssertTrue(FloatingGlassNoticePolicy.shouldAutoDismiss(
            isVoiceOverRunning: false, isSwitchControlRunning: false))
        XCTAssertFalse(FloatingGlassNoticePolicy.shouldAutoDismiss(
            isVoiceOverRunning: true, isSwitchControlRunning: false))
        XCTAssertFalse(FloatingGlassNoticePolicy.shouldAutoDismiss(
            isVoiceOverRunning: false, isSwitchControlRunning: true))
    }

    // MARK: - 7. Account Library Toolbar Policy

    func testAccountLibraryToolbarPolicyRefreshDisabled() {
        XCTAssertTrue(AccountLibraryToolbarPolicy.isRefreshDisabled(isLoggedIn: false, isLoading: false))
        XCTAssertTrue(AccountLibraryToolbarPolicy.isRefreshDisabled(isLoggedIn: false, isLoading: true))
        XCTAssertTrue(AccountLibraryToolbarPolicy.isRefreshDisabled(isLoggedIn: true, isLoading: true))
        XCTAssertFalse(AccountLibraryToolbarPolicy.isRefreshDisabled(isLoggedIn: true, isLoading: false))
    }
}
