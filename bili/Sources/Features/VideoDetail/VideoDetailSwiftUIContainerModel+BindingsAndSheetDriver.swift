import AVKit
import Combine
import CoreGraphics
import SwiftUI
import UIKit

extension VideoDetailSwiftUIContainerModel {
    func bind() {
        viewModel.$detail.dropFirst().receive(on: RunLoop.main).sink { [weak self] detail in
            guard let self else { return }
            let skipsHiddenDetailGate =
                self.viewModel.isPortraitFeedPresentationActive
                && self.viewModel.portraitFeed?.allowsVerticalPaging == true
            if !skipsHiddenDetailGate {
                self.contentUpdateGate.receiveUpdate()
            }
            let ratio =
                VideoDetailInitialVideoGeometry.metadataAspectRatio(for: detail)
                ?? self.surfacePlayerViewModel?.videoAspectRatio
            guard let ratio, ratio.isFinite, ratio > 0.1, abs(self.videoAspectRatio - ratio) > 0.001 else { return }
            self.applyResolvedVideoAspectRatio(ratio)
        }.store(in: &cancellables)
        runtimeSettings.$snapshot.map(\.portraitVideoDefaultStandardAspectEnabled).removeDuplicates().dropFirst()
            .receive(on: RunLoop.main).sink { [weak self] enabled in
                self?.handlePortraitDefaultStandardAspectPreferenceChange(enabled)
            }.store(in: &cancellables)
        viewModel.$selectedCID.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in
            guard let self else { return }
            let skipsHiddenDetailGate =
                self.viewModel.isPortraitFeedPresentationActive
                && self.viewModel.portraitFeed?.allowsVerticalPaging == true
            if !skipsHiddenDetailGate {
                self.contentUpdateGate.receiveUpdate()
            }
        }.store(in: &cancellables)
        viewModel.playbackSession.$activePlayer.receive(on: RunLoop.main).sink { [weak self] player in
            guard let self else { return }
            self.activePlayerViewModel = player
            if let player, !self.viewModel.didTransferToSystemMiniPlayer {
                self.surfacePlayerViewModel = player
                self.isTransferredToSystemMiniPlayer = false
            } else if self.viewModel.didTransferToSystemMiniPlayer {
                self.surfacePlayerViewModel = nil
                self.isTransferredToSystemMiniPlayer = true
            } else if player == nil && self.viewModel.isPlaybackInvalidatedForNavigation
                && !self.viewModel.didTransferToSystemMiniPlayer
            {
                self.surfacePlayerViewModel = nil
                self.isTransferredToSystemMiniPlayer = false
            }
            self.bindVideoAspectRatio(to: player)
            self.bindPlaybackState(
                to: player ?? (self.isTransferredToSystemMiniPlayer ? nil : self.surfacePlayerViewModel))
        }.store(in: &cancellables)
    }
    func bindVideoAspectRatio(to player: PlayerStateViewModel?) {
        aspectRatioCancellables.removeAll()
        guard let player else { return }
        applyPlayerAspectRatioIfNeeded(player.videoAspectRatio)
        player.$videoPresentationSize.receive(on: RunLoop.main).sink { [weak self, weak player] _ in
            guard let self, let player else { return }
            self.applyPlayerAspectRatioIfNeeded(player.videoAspectRatio)
        }.store(in: &aspectRatioCancellables)
    }
    func applyPlayerAspectRatioIfNeeded(_ ratio: CGFloat?) {
        guard let ratio, ratio.isFinite, ratio > 0.1, abs(videoAspectRatio - ratio) > 0.001 else { return }
        let hasMetadata = VideoDetailInitialVideoGeometry.metadataAspectRatio(for: viewModel.detail) != nil
        let orientationDisagrees = (ratio < 0.9) != (videoAspectRatio < 0.9)
        guard !hasMetadata || orientationDisagrees else { return }
        applyResolvedVideoAspectRatio(ratio)
    }

    func applyResolvedVideoAspectRatio(_ ratio: CGFloat) {
        let wasPortrait = videoAspectRatio > 0 && videoAspectRatio < AppSheetSizingPolicy.portraitVideoAspectThreshold
        hasPendingInteractiveCollapseLayoutCommit = false
        boundSplitColumnOverlay?.setVideoSheetContextBroadcastDeferred(false, flushOnEnd: false)
        videoAspectRatio = ratio
        let isNowPortrait = ratio > 0 && ratio < AppSheetSizingPolicy.portraitVideoAspectThreshold
        let isCompact = lastAdaptiveMode == .compactStacked && !lastUsesFullscreenLayout && !isFullscreenStageActive
        if isNowPortrait, !wasPortrait, runtimeSettings.portraitVideoDefaultStandardAspectEnabled {
            let bounds = compactStageBoundsSize
            let minimum = bounds.width > 0 ? minimumPlayerHeight(forWidth: bounds.width) : nil
            currentPlayerHeight = minimum
            if isCompact, isPlaybackActiveSnapshot, bounds.width > 0, bounds.height > 0 {
                let expanded = expandedPlayerHeight(bounds: bounds)
                let minHeight = minimum ?? minimumPlayerHeight(forWidth: bounds.width)
                let maxTravel = max(expanded - minHeight, 0)
                needsInitialPortraitStandardAspectCollapse = maxTravel <= 0.5
                pausedPlayerHeight = nil
                let playingConfig = makeCompactSheetConfig(
                    resting: expanded, minimum: minHeight, width: bounds.width, isPausedCoverMode: false,
                    isCompact: true)
                contentState.sheetDriver.updateConfiguration(playingConfig, targetOuterOffset: maxTravel)
                setInteractiveScrollOffset(maxTravel, for: activeContentTab, updatesLayout: true)
            } else {
                needsInitialPortraitStandardAspectCollapse = true
                pausedPlayerHeight = minimum
            }
        } else {
            currentPlayerHeight = nil
            pausedPlayerHeight = nil
            if !isNowPortrait { needsInitialPortraitStandardAspectCollapse = false }
        }
        refreshVideoSheetContextForAspectRatioChange()
    }

    func handlePortraitDefaultStandardAspectPreferenceChange(_ enabled: Bool) {
        guard enabled else {
            needsInitialPortraitStandardAspectCollapse = false
            return
        }
        guard videoAspectRatio > 0, videoAspectRatio < AppSheetSizingPolicy.portraitVideoAspectThreshold else { return }
        guard contentState.sheetDriver.hasConfiguredLayout else {
            needsInitialPortraitStandardAspectCollapse = true
            return
        }
        let isCompact = lastAdaptiveMode == .compactStacked && !lastUsesFullscreenLayout && !isFullscreenStageActive
        guard isCompact else { return }
        let bounds = compactStageBoundsSize
        guard bounds.width > 0, bounds.height > 0 else {
            needsInitialPortraitStandardAspectCollapse = true
            return
        }
        if isPlaybackActiveSnapshot {
            guard contentState.sheetDriver.outerOffset <= 0.5, interactiveScrollOffset <= 0.5 else { return }
            let expanded = expandedPlayerHeight(bounds: bounds)
            let minimum = minimumPlayerHeight(forWidth: bounds.width)
            let maxTravel = max(expanded - minimum, 0)
            needsInitialPortraitStandardAspectCollapse = maxTravel <= 0.5
            let playingConfig = makeCompactSheetConfig(
                resting: expanded, minimum: minimum, width: bounds.width, isPausedCoverMode: false, isCompact: true)
            contentState.sheetDriver.updateConfiguration(playingConfig, targetOuterOffset: maxTravel)
            setInteractiveScrollOffset(maxTravel, for: activeContentTab, updatesLayout: true)
        } else if contentState.sheetDriver.outerOffset <= 0.5 {
            let minimum = minimumPlayerHeight(forWidth: bounds.width)
            needsInitialPortraitStandardAspectCollapse = true
            pausedPlayerHeight = minimum
            currentPlayerHeight = minimum
            objectWillChange.send()
        }
    }

    func refreshVideoSheetContextForAspectRatioChange() {
        if videoSheetContext.isPortraitFeedPresentationActive,
            videoSheetContext.usesFullscreenLayout,
            videoSheetContext.containerHeight > videoSheetContext.containerWidth
        {
            return
        }
        let nextContext = AppVideoSheetContext(
            adaptiveMode: videoSheetContext.adaptiveMode,
            horizontalSizeClassIsRegular: videoSheetContext.horizontalSizeClassIsRegular,
            usesDuoFoldedHorizontalBounds: videoSheetContext.usesDuoFoldedHorizontalBounds,
            usesFullscreenLayout: videoSheetContext.usesFullscreenLayout,
            containerWidth: videoSheetContext.containerWidth,
            containerHeight: videoSheetContext.containerHeight,
            playerBottomY: videoSheetContext.playerBottomY,
            playerCenterX: videoSheetContext.playerCenterX,
            videoAspectRatio: videoAspectRatio,
            splitCommentsWidth: videoSheetContext.splitCommentsWidth,
            splitPlayerColumnWidth: videoSheetContext.splitPlayerColumnWidth,
            bottomSafeAreaInset: videoSheetContext.bottomSafeAreaInset,
            isDuoDisplay: videoSheetContext.isDuoDisplay,
            isPortraitFeedPresentationActive: videoSheetContext.isPortraitFeedPresentationActive
        )
        let nextStackedHeight = nextContext.belowVideoDetentHeight
        if videoSheetContext != nextContext || stackedBelowPlayerSheetMaxHeight != nextStackedHeight {
            videoSheetContext = nextContext
            stackedBelowPlayerSheetMaxHeight = nextStackedHeight
            onSplitContentGeometryChange?(
                splitContentFrame, isTwoColumnSplitActive, inlineSheetHeightFraction,
                nextStackedHeight, nextContext)
        }
    }
    func bindPlaybackState(to player: PlayerStateViewModel?) {
        playbackStateCancellables.removeAll()
        guard let player else {
            updatePlaybackActivity(false)
            return
        }
        let updatePlaybackState: (Bool, Bool) -> Void = { [weak self] isPlaying, isUserSeeking in
            self?.updatePlaybackActivity(isPlaying || isUserSeeking)
        }
        updatePlaybackState(player.isPlaying, player.isUserSeeking)
        player.$isPlaying.combineLatest(player.$isUserSeeking).removeDuplicates { lhs, rhs in lhs == rhs }.sink {
            isPlaying, isUserSeeking in updatePlaybackState(isPlaying, isUserSeeking)
        }.store(in: &playbackStateCancellables)
    }
    var compactStageBoundsSize: CGSize {
        if let lastCompactStageBoundsSize, lastCompactStageBoundsSize.width > 0, lastCompactStageBoundsSize.height > 0 {
            return lastCompactStageBoundsSize
        }
        return CGSize(width: contentFrame.width, height: contentFrame.height + max(rootSafeAreaInsets.top, 0))
    }
    func resolvedStageBounds(fallback bounds: CGSize) -> CGSize {
        if let lastCompactStageBoundsSize, lastCompactStageBoundsSize.width > 0, lastCompactStageBoundsSize.height > 0,
            abs(lastCompactStageBoundsSize.width - bounds.width) <= 1
        {
            return lastCompactStageBoundsSize
        }
        return bounds
    }
    func expandedPlayerHeight(bounds: CGSize) -> CGFloat {
        VideoDetailShellLayout.expandedPlayerHeight(bounds: bounds, videoAspectRatio: videoAspectRatio)
    }
    func minimumPlayerHeight(forWidth width: CGFloat) -> CGFloat {
        VideoDetailShellLayout.minimumPlayerHeight(
            forWidth: width, isPlaybackActive: isPlaybackActiveForLayout, videoAspectRatio: videoAspectRatio)
    }
    func resolvedPlayerHeight(bounds: CGSize) -> CGFloat {
        VideoDetailShellLayout.resolvedPlayerHeight(
            bounds: bounds, videoAspectRatio: videoAspectRatio, currentPlayerHeight: currentPlayerHeight,
            isPlaybackActive: isPlaybackActiveForLayout)
    }
    func interactiveScrollContentMinimumPlayerHeight(forWidth _: CGFloat) -> CGFloat { 0 }
    func bindSheetDriver() {
        contentState.sheetDriver.onOuterOffsetChange = { [weak self] outerOffset, config in
            self?.handleSheetOuterOffsetChange(outerOffset, configuration: config)
        }
        contentState.sheetDriver.onInteractionSettled = { [weak self] outerOffset, config in
            self?.handleSheetInteractionSettled(outerOffset: outerOffset, configuration: config)
        }
    }
    func updateStatusBarCoveredBySheet(_ isCovered: Bool) {
        guard isStatusBarCoveredBySheet != isCovered else { return }
        isStatusBarCoveredBySheet = isCovered
        onStatusBarCoveredBySheetChange?(isCovered)
    }
    func updatePausedCollapsedToolbarVisible(_ isVisible: Bool) {
        guard isPausedCollapsedToolbarVisible != isVisible else { return }
        isPausedCollapsedToolbarVisible = isVisible
        onPausedCollapsedToolbarVisibilityChange?(isVisible)
    }
    func handleSheetOuterOffsetChange(
        _ outerOffset: CGFloat, configuration: VideoDetailContentSheetConfiguration
    ) {
        guard configuration.isCompactStacked, !rotationCoordinator.isTransitioning,
            !rotationCoordinator.layoutLandscape, !rotationCoordinator.isPortraitFullscreen
        else {
            hasPendingInteractiveCollapseLayoutCommit = false
            boundSplitColumnOverlay?.setVideoSheetContextBroadcastDeferred(false, flushOnEnd: true)
            updateStatusBarCoveredBySheet(false)
            updatePausedCollapsedToolbarVisible(false)
            return
        }
        if configuration.isPausedCoverMode {
            hasPendingInteractiveCollapseLayoutCommit = false
            boundSplitColumnOverlay?.setVideoSheetContextBroadcastDeferred(false, flushOnEnd: false)
            let coverOffset = configuration.coverOffset(forOuterOffset: outerOffset)
            pausedContentCoverState.updateCoverOffset(coverOffset, maxCoverDistance: configuration.maxTravel)
            // Never trigger heavy status bar / navigation bar / RootTabView colorScheme updates mid-120Hz scroll.
            // VideoDetailPausedStatusBarScrimView and VideoDetailPausedCollapsedBarView drive continuous GPU crossfades;
            // status bar style commits cleanly once interaction settles (or synchronously on non-interactive config updates).
            if !contentState.sheetDriver.isActivelyTransitioning {
                let nextCollapsed = configuration.usesCollapsedToolbar(
                    forOuterOffset: outerOffset, currentlyVisible: isPausedCollapsedToolbarVisible)
                updateStatusBarCoveredBySheet(nextCollapsed)
                updatePausedCollapsedToolbarVisible(nextCollapsed)
            }
            #if DEBUG
                if !contentState.sheetDriver.isScrollInteracting
                    || ProcessInfo.processInfo.arguments.contains("--ui-test-video-detail")
                {
                    let logicalVisibleTopY = configuration.sheetTopY(forOuterOffset: outerOffset)
                    publishContentCoverUpdate(
                        contentFrame: contentFrame, coverOffset: coverOffset, visibleTopY: logicalVisibleTopY)
                }
            #endif
            return
        }
        updateStatusBarCoveredBySheet(false)
        updatePausedCollapsedToolbarVisible(false)
        if isInteractiveScrollCollapseActive {
            let isActivelyTransitioning = contentState.sheetDriver.isActivelyTransitioning
            if needsInitialPortraitStandardAspectCollapse, isActivelyTransitioning {
                needsInitialPortraitStandardAspectCollapse = false
            }
            let bounds = compactStageBoundsSize
            let previousHeight = interactivePlayerHeight(forOffset: interactiveScrollOffset, bounds: bounds)
            let nextHeight = interactivePlayerHeight(forOffset: outerOffset, bounds: bounds)
            if isActivelyTransitioning, !isTransferredToSystemMiniPlayer {
                boundSplitColumnOverlay?.setVideoSheetContextBroadcastDeferred(true, flushOnEnd: false)
                setInteractiveScrollOffset(outerOffset, for: activeContentTab, updatesLayout: false)
                hasPendingInteractiveCollapseLayoutCommit = true
                applyInteractivePlayerHeightInUIKit(nextHeight)
            } else {
                boundSplitColumnOverlay?.setVideoSheetContextBroadcastDeferred(false, flushOnEnd: false)
                hasPendingInteractiveCollapseLayoutCommit = false
                setInteractiveScrollOffset(
                    outerOffset, for: activeContentTab, updatesLayout: abs(previousHeight - nextHeight) > 0.5)
            }
            updateCollapsedChrome(bounds: bounds)
        } else {
            hasPendingInteractiveCollapseLayoutCommit = false
            boundSplitColumnOverlay?.setVideoSheetContextBroadcastDeferred(false, flushOnEnd: true)
        }
    }
    func handleSheetInteractionSettled(
        outerOffset: CGFloat, configuration: VideoDetailContentSheetConfiguration
    ) {
        if configuration.isPausedCoverMode {
            commitPausedToolbarStateIfNeeded(outerOffset: outerOffset, configuration: configuration)
            return
        }
        commitInteractiveCollapseLayoutIfNeeded(outerOffset: outerOffset, configuration: configuration)
    }
    func commitInteractiveCollapseLayoutIfNeeded(
        outerOffset: CGFloat, configuration: VideoDetailContentSheetConfiguration
    ) {
        guard configuration.isCompactStacked, !configuration.isPausedCoverMode, !rotationCoordinator.isTransitioning,
            !rotationCoordinator.layoutLandscape, !rotationCoordinator.isPortraitFullscreen
        else {
            hasPendingInteractiveCollapseLayoutCommit = false
            boundSplitColumnOverlay?.setVideoSheetContextBroadcastDeferred(false, flushOnEnd: true)
            return
        }
        guard isInteractiveScrollCollapseActive || hasPendingInteractiveCollapseLayoutCommit else {
            boundSplitColumnOverlay?.setVideoSheetContextBroadcastDeferred(false, flushOnEnd: true)
            return
        }
        let normalizedOffset = max(0, outerOffset)
        let bounds = compactStageBoundsSize
        let targetHeight = interactivePlayerHeight(forOffset: normalizedOffset, bounds: bounds)
        let needsSwiftUILayoutCommit =
            hasPendingInteractiveCollapseLayoutCommit
            ? (playerFrame.height <= 0 || abs(playerFrame.height - targetHeight) > 0.5)
            : (abs(interactiveScrollOffset - normalizedOffset) > 0.5 && abs(playerFrame.height - targetHeight) > 0.5)
        interactiveScrollOffsets[activeContentTab] = normalizedOffset
        interactiveScrollOffset = normalizedOffset
        applyInteractivePlayerHeightInUIKit(targetHeight)
        boundSplitColumnOverlay?.setVideoSheetContextBroadcastDeferred(false, flushOnEnd: true)
        hasPendingInteractiveCollapseLayoutCommit = false
        if needsSwiftUILayoutCommit {
            objectWillChange.send()
        }
        updateCollapsedChrome(bounds: bounds)
    }
    func commitPausedToolbarStateIfNeeded(
        outerOffset: CGFloat, configuration: VideoDetailContentSheetConfiguration
    ) {
        guard configuration.isCompactStacked, configuration.isPausedCoverMode, !rotationCoordinator.isTransitioning,
            !rotationCoordinator.layoutLandscape, !rotationCoordinator.isPortraitFullscreen
        else { return }
        let nextCollapsed = configuration.usesCollapsedToolbar(
            forOuterOffset: outerOffset, currentlyVisible: isPausedCollapsedToolbarVisible)
        updateStatusBarCoveredBySheet(nextCollapsed)
        updatePausedCollapsedToolbarVisible(nextCollapsed)
    }
    func makeCompactSheetConfig(
        resting: CGFloat, minimum: CGFloat, width: CGFloat, isPausedCoverMode: Bool, isCompact: Bool = true
    ) -> VideoDetailContentSheetConfiguration {
        guard isCompact else { return VideoDetailContentSheetConfiguration() }
        let standardHeight = width > 0 ? VideoDetailShellLayout.standardPlayerHeight(forWidth: width) : resting
        return VideoDetailContentSheetConfiguration(
            restingTopY: resting, minimumTopY: minimum, standardPlayerHeight: standardHeight,
            topSafeArea: max(rootSafeAreaInsets.top, 0), isPausedCoverMode: isPausedCoverMode, isCompactStacked: true)
    }
    func sheetConfiguration(for layout: VideoDetailShellLayout) -> VideoDetailContentSheetConfiguration {
        guard layout.adaptiveMode == .compactStacked, !layout.usesFullscreenLayout else {
            return VideoDetailContentSheetConfiguration()
        }
        if !isPlaybackActiveSnapshot {
            let maxResting = layout.contentTopInset ?? layout.playerFrame.height
            let rawResting = pausedPlayerHeight ?? layout.playerFrame.height
            let resting = maxResting > 0 ? min(rawResting, maxResting) : rawResting
            return makeCompactSheetConfig(
                resting: resting, minimum: min(resting, collapsedNavigationBarHeight), width: layout.contentFrame.width,
                isPausedCoverMode: true)
        }
        let expanded = layout.contentTopInset ?? expandedPlayerHeight(bounds: compactStageBoundsSize)
        let minimum =
            isInteractiveScrollCollapseActive ? minimumPlayerHeight(forWidth: layout.contentFrame.width) : expanded
        return makeCompactSheetConfig(
            resting: expanded, minimum: minimum, width: layout.contentFrame.width, isPausedCoverMode: false)
    }
    func resetPausedContentCover(updatesLayout _: Bool) {
        contentState.sheetDriver.cancelActiveAnimation()
        pausedContentCoverState.reset()
        updateStatusBarCoveredBySheet(false)
        updatePausedCollapsedToolbarVisible(false)
        let isCompact = lastAdaptiveMode == .compactStacked && !lastUsesFullscreenLayout && !isFullscreenStageActive
        let isPausedCompact = !isPlaybackActiveSnapshot && isCompact
        let fallbackExpanded =
            compactStageBoundsSize.width > 0 ? expandedPlayerHeight(bounds: compactStageBoundsSize) : playerFrame.height
        let prefersCollapsedResting =
            isCompact && needsInitialPortraitStandardAspectCollapse && prefersPortraitStandardAspectByDefault
            && compactStageBoundsSize.width > 0
        let baseResting: CGFloat =
            if prefersCollapsedResting {
                minimumPlayerHeight(forWidth: compactStageBoundsSize.width)
            } else if fallbackExpanded > 0 {
                min(playerFrame.height > 0 ? playerFrame.height : fallbackExpanded, fallbackExpanded)
            } else {
                playerFrame.height
            }
        let resting = pausedPlayerHeight.map { fallbackExpanded > 0 ? min($0, fallbackExpanded) : $0 } ?? baseResting
        let config = makeCompactSheetConfig(
            resting: resting,
            minimum: isPausedCompact ? min(resting, collapsedNavigationBarHeight) : resting,
            width: contentFrame.width, isPausedCoverMode: isPausedCompact, isCompact: isCompact)
        contentState.sheetDriver.updateConfiguration(config, targetOuterOffset: 0)
        #if DEBUG
            publishContentCoverUpdate(
                contentFrame: contentFrame, coverOffset: 0, visibleTopY: isCompact ? playerFrame.height : 0)
        #endif
    }
    #if DEBUG
        func publishContentCoverUpdate(contentFrame: CGRect, coverOffset: CGFloat, visibleTopY: CGFloat) {
            let coverFrame = CGRect(
                x: contentFrame.minX, y: contentFrame.minY + visibleTopY, width: contentFrame.width,
                height: max(contentFrame.height - visibleTopY, 0))
            let current = contentCoverUpdates.value
            guard
                current.frame != coverFrame || abs(current.coverOffset - coverOffset) > 0.25
                    || abs(current.visibleTopY - visibleTopY) > 0.25
            else { return }
            contentCoverUpdates.send((coverFrame, coverOffset, visibleTopY))
        }
    #endif
    func applyPlayerHeight(forOffset offset: CGFloat, bounds: CGSize) {
        let target = interactivePlayerHeight(forOffset: offset, bounds: bounds)
        guard currentPlayerHeight.map({ abs($0 - target) > 0.5 }) ?? true else { return }
        currentPlayerHeight = target
    }
    func interactivePlayerHeight(forOffset offset: CGFloat, bounds: CGSize) -> CGFloat {
        let expanded = expandedPlayerHeight(bounds: bounds)
        let minimum = minimumPlayerHeight(forWidth: bounds.width)
        let target = max(minimum, min(expanded, expanded - offset))
        if target - minimum <= 0.5 { return minimum }
        if expanded - target <= 0.5 { return expanded }
        return target
    }
    func setInteractiveScrollOffset(
        _ offset: CGFloat, for tab: VideoDetailContentTab, updatesLayout: Bool = true
    ) {
        let normalizedOffset = max(0, offset)
        interactiveScrollOffsets[tab] = normalizedOffset
        guard abs(interactiveScrollOffset - normalizedOffset) > 0.5 else { return }
        if updatesLayout { objectWillChange.send() }
        interactiveScrollOffset = normalizedOffset
    }
    func updatePlaybackActivityForTesting(_ isActive: Bool) { updatePlaybackActivity(isActive) }
    func updatePlaybackActivity(_ isActive: Bool) {
        let wasInteractive = isInteractiveScrollCollapseActive
        guard isPlaybackActiveSnapshot != isActive else { return }
        let activeOffset = max(
            scrollOffsets[activeContentTab] ?? interactiveScrollOffsets[activeContentTab] ?? lastScrollOffset, 0)
        if wasInteractive { lastScrollOffset = interactiveScrollOffset }
        let isCompact = lastAdaptiveMode == .compactStacked && !lastUsesFullscreenLayout && !isFullscreenStageActive
        if !isActive {
            contentState.sheetDriver.cancelActiveAnimation()
            updateStatusBarCoveredBySheet(false)
            updatePausedCollapsedToolbarVisible(false)
            let hadPendingInteractiveCollapse = wasInteractive && hasPendingInteractiveCollapseLayoutCommit
            hasPendingInteractiveCollapseLayoutCommit = false
            boundSplitColumnOverlay?.setVideoSheetContextBroadcastDeferred(false, flushOnEnd: true)
            if isCompact {
                let maxExpanded =
                    compactStageBoundsSize.width > 0
                    ? expandedPlayerHeight(bounds: compactStageBoundsSize) : playerFrame.height
                if hadPendingInteractiveCollapse, compactStageBoundsSize.width > 0 {
                    let liveHeight = interactivePlayerHeight(
                        forOffset: interactiveScrollOffset, bounds: compactStageBoundsSize)
                    pausedPlayerHeight = maxExpanded > 0 ? min(liveHeight, maxExpanded) : liveHeight
                } else if playerFrame.height > 0 {
                    pausedPlayerHeight = maxExpanded > 0 ? min(playerFrame.height, maxExpanded) : playerFrame.height
                } else if let currentPlayerHeight {
                    pausedPlayerHeight = maxExpanded > 0 ? min(currentPlayerHeight, maxExpanded) : currentPlayerHeight
                }
            } else {
                pausedPlayerHeight = nil
            }
            pausedContentCoverState.handlePlaybackPaused()
            isPlaybackActiveSnapshot = false
            let pausedHeight = pausedPlayerHeight ?? playerFrame.height
            let pausedConfig = makeCompactSheetConfig(
                resting: pausedHeight, minimum: min(pausedHeight, collapsedNavigationBarHeight),
                width: contentFrame.width, isPausedCoverMode: true, isCompact: isCompact)
            contentState.sheetDriver.updateConfiguration(pausedConfig, targetOuterOffset: 0)
            #if DEBUG
                publishContentCoverUpdate(
                    contentFrame: contentFrame, coverOffset: 0, visibleTopY: isCompact ? pausedHeight : 0)
            #endif
            return
        }
        hasPendingInteractiveCollapseLayoutCommit = false
        boundSplitColumnOverlay?.setVideoSheetContextBroadcastDeferred(false, flushOnEnd: false)
        let previousCoverOffset = pausedContentCoverState.handlePlaybackResumed()
        let previousPausedHeight = pausedPlayerHeight
        pausedPlayerHeight = nil
        isPlaybackActiveSnapshot = true
        updateStatusBarCoveredBySheet(false)
        updatePausedCollapsedToolbarVisible(false)
        let bounds = compactStageBoundsSize
        let expanded = bounds.width > 0 ? expandedPlayerHeight(bounds: bounds) : playerFrame.height
        let minimum =
            isInteractiveScrollCollapseActive && bounds.width > 0
            ? minimumPlayerHeight(forWidth: bounds.width) : expanded
        let playingConfig = makeCompactSheetConfig(
            resting: expanded, minimum: minimum, width: bounds.width, isPausedCoverMode: false, isCompact: isCompact)
        let targetPlayingOuterOffset: CGFloat
        if isCompact, isInteractiveScrollCollapseActive {
            if activeOffset > 0.5 {
                targetPlayingOuterOffset = playingConfig.maxTravel
                if playingConfig.maxTravel > 0.5 { needsInitialPortraitStandardAspectCollapse = false }
            } else if needsInitialPortraitStandardAspectCollapse, prefersPortraitStandardAspectByDefault {
                targetPlayingOuterOffset = playingConfig.maxTravel
                if bounds.width > 0, playingConfig.maxTravel > 0.5 {
                    needsInitialPortraitStandardAspectCollapse = false
                }
            } else if let previousPausedHeight, previousPausedHeight > 0, bounds.width > 0 {
                targetPlayingOuterOffset = min(max(expanded - previousPausedHeight, 0), playingConfig.maxTravel)
            } else {
                targetPlayingOuterOffset = 0
            }
        } else {
            targetPlayingOuterOffset = 0
        }
        if isCompact,
            contentState.sheetDriver.enqueuePostAnimationConfiguration(
                playingConfig, targetOuterOffset: targetPlayingOuterOffset)
        {
        } else {
            contentState.sheetDriver.cancelActiveAnimation()
            if previousCoverOffset > 0.5, isCompact {
                contentState.sheetDriver.animate(
                    to: 0, nextConfiguration: playingConfig, nextConfigurationOffset: targetPlayingOuterOffset)
            } else {
                contentState.sheetDriver.updateConfiguration(playingConfig, targetOuterOffset: targetPlayingOuterOffset)
            }
        }
        let visibleTopY = isCompact ? playingConfig.sheetTopY(forOuterOffset: targetPlayingOuterOffset) : 0
        #if DEBUG
            publishContentCoverUpdate(contentFrame: contentFrame, coverOffset: 0, visibleTopY: visibleTopY)
        #endif
        if isInteractiveScrollCollapseActive {
            setInteractiveScrollOffset(targetPlayingOuterOffset, for: activeContentTab, updatesLayout: true)
        } else {
            lastScrollOffset = activeOffset
        }
    }
}
