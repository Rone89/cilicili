import AVKit
import Combine
import CoreGraphics
import SwiftUI
import UIKit

@MainActor final class VideoDetailSwiftUIContainerModel: ObservableObject {
    let viewModel: VideoDetailViewModel
    let runtimeSettings: VideoDetailRuntimeSettingsStore
    let rotationCoordinator: PlaybackRotationCoordinator
    let contentUpdateGate: VideoDetailContentUpdateGate
    let contentState = VideoDetailShellContentView.State()
    @Published var activePlayerViewModel: PlayerStateViewModel?
    @Published var surfacePlayerViewModel: PlayerStateViewModel?
    @Published var isTransferredToSystemMiniPlayer = false
    @Published var videoAspectRatio: CGFloat
    @Published var currentPlayerHeight: CGFloat?
    var lastScrollOffset: CGFloat = 0
    @Published var isCollapsedChromeActive = false
    @Published var isPlaybackActiveSnapshot = false
    @Published var isBareSurfaceTransitionActive = false
    @Published var retainsChromeDuringBareSurfaceTransition = false
    @Published var isFullscreenStageActive = false
    @Published var pageColorScheme: ColorScheme?
    weak var activeSurfaceHost: VideoDetailShellSurfaceHost?
    weak var boundSplitColumnOverlay: VideoDetailSplitColumnOverlayController?
    var hasPendingInteractiveCollapseLayoutCommit = false
    var onActiveSurfaceHostDismantled: ((VideoDetailShellSurfaceHost) -> Void)?
    var pausedContentCoverState = VideoDetailPausedContentCoverState()
    var isStatusBarCoveredBySheet = false
    var isPausedCollapsedToolbarVisible = false
    var collapsedNavigationBarHeight: CGFloat = VideoDetailShellLayout.pausedCollapsedBarHeight
    var pausedPlayerHeight: CGFloat?
    var playerFrame = CGRect.zero
    var contentFrame = CGRect.zero
    var splitContentFrame = CGRect.zero
    var isTwoColumnSplitActive = false
    var inlineSheetHeightFraction: CGFloat = 0.94
    var stackedBelowPlayerSheetMaxHeight: CGFloat?
    var videoSheetContext: AppVideoSheetContext = .defaultCompact
    var lastHorizontalSizeClass: UserInterfaceSizeClass?
    var hasActiveInlineOverlay = false
    var lastAdaptiveMode: VideoDetailAdaptiveMode = .compactStacked
    var lastUsesFullscreenLayout = false
    var lastUsesDuoFoldedHorizontalBounds = false
    var lastHidesBottomToolbarForInlineOverlay = false
    var onSplitContentGeometryChange: ((CGRect, Bool, CGFloat, CGFloat?, AppVideoSheetContext) -> Void)?
    var onInlineOverlayBottomToolbarHiddenChange: ((Bool) -> Void)?
    var onStatusBarCoveredBySheetChange: ((Bool) -> Void)?
    var onPausedCollapsedToolbarVisibilityChange: ((Bool) -> Void)?
    #if DEBUG
        let playerFrameUpdates = CurrentValueSubject<CGRect, Never>(.zero)
        let contentCoverUpdates = CurrentValueSubject<
            (frame: CGRect, coverOffset: CGFloat, visibleTopY: CGFloat), Never
        >((.zero, 0, 0))
    #endif
    @Published var navigationHistory: NavigationHistoryContext?
    @Published var usesVerticalRailInTwoColumnSplit = false
    var pendingUsesVerticalRailInTwoColumnSplit: Bool?
    var isVerticalRailUpdateScheduled = false
    @Published var rootSafeAreaInsets = UIEdgeInsets.zero
    var lastEmbeddedSafeAreaInsets: UIEdgeInsets?
    var interactiveScrollOffset: CGFloat = 0
    var cancellables = Set<AnyCancellable>()
    var playbackStateCancellables = Set<AnyCancellable>()
    var aspectRatioCancellables = Set<AnyCancellable>()
    var scrollOffsets: [VideoDetailContentTab: CGFloat] = [:]
    var interactiveScrollOffsets: [VideoDetailContentTab: CGFloat] = [:]
    var visitedContentTabs: Set<VideoDetailContentTab>
    var activeContentTab: VideoDetailContentTab
    var pendingInteractiveTab: VideoDetailContentTab?
    var pendingInteractiveTabOffset: CGFloat = 0
    var isBackgroundRenderFreezeActive = false
    var layoutSynchronizationScheduled = false
    var pendingLayout: VideoDetailShellLayout?
    var lastSynchronizedLayout: VideoDetailShellLayout?
    var lastEmbeddedContentSize: CGSize?
    var lastCompactStageBoundsSize: CGSize?
    var needsInitialPortraitStandardAspectCollapse = false
    init(
        viewModel: VideoDetailViewModel, initialVideo: VideoItem, runtimeSettings: VideoDetailRuntimeSettingsStore,
        rotationCoordinator: PlaybackRotationCoordinator, initialContentTab: VideoDetailContentTab
    ) {
        self.viewModel = viewModel
        self.runtimeSettings = runtimeSettings
        self.rotationCoordinator = rotationCoordinator
        contentUpdateGate = VideoDetailContentUpdateGate()
        let isTransferred = viewModel.didTransferToSystemMiniPlayer
        let initialPlayerViewModel = isTransferred ? nil : viewModel.playbackSession.activePlayer
        videoAspectRatio =
            VideoDetailInitialVideoGeometry.metadataAspectRatio(for: initialVideo)
            ?? VideoDetailInitialVideoGeometry.metadataAspectRatio(for: viewModel.detail) ?? initialPlayerViewModel?
            .videoAspectRatio ?? VideoDetailInitialVideoGeometry.defaultAspectRatio
        isTransferredToSystemMiniPlayer = isTransferred
        activePlayerViewModel = initialPlayerViewModel
        surfacePlayerViewModel = initialPlayerViewModel
        visitedContentTabs = [initialContentTab]
        activeContentTab = initialContentTab
        needsInitialPortraitStandardAspectCollapse =
            runtimeSettings.portraitVideoDefaultStandardAspectEnabled
            && videoAspectRatio > 0
            && videoAspectRatio < AppSheetSizingPolicy.portraitVideoAspectThreshold
        bind()
        bindVideoAspectRatio(to: initialPlayerViewModel)
        bindPlaybackState(to: initialPlayerViewModel)
        bindSheetDriver()
    }
    var prefersPortraitStandardAspectByDefault: Bool {
        runtimeSettings.portraitVideoDefaultStandardAspectEnabled
            && videoAspectRatio > 0
            && videoAspectRatio < AppSheetSizingPolicy.portraitVideoAspectThreshold
    }
    func updatePageColorScheme(_ colorScheme: ColorScheme) {
        contentState.sheetDriver.setPageColorScheme(colorScheme)
        if pageColorScheme != colorScheme { pageColorScheme = colorScheme }
    }
    func updateNavigationHistory(_ history: NavigationHistoryContext?) {
        guard navigationHistory?.controller !== history?.controller else { return }
        navigationHistory = history
    }
    var isInteractiveScrollCollapseActive: Bool {
        VideoDetailShellLayout.supportsInteractiveCollapse(
            videoAspectRatio: videoAspectRatio, isPlaybackActive: isPlaybackActiveSnapshot)
    }
    var pausedContentCoverOffset: CGFloat { pausedContentCoverState.coverOffset }
    var visiblePlayerFrame: CGRect {
        guard pausedContentCoverOffset > 0.5 else { return playerFrame }
        return CGRect(
            x: playerFrame.minX, y: playerFrame.minY, width: playerFrame.width,
            height: max(playerFrame.height - pausedContentCoverOffset, 0))
    }
    func contentVisibleTopY(for layout: VideoDetailShellLayout) -> CGFloat {
        guard layout.adaptiveMode == .compactStacked, !layout.usesFullscreenLayout else { return 0 }
        let minimumTopY = min(layout.playerFrame.height, collapsedNavigationBarHeight)
        let maxCover = max(layout.playerFrame.height - minimumTopY, 0)
        let coverOffset = min(pausedContentCoverState.coverOffset, maxCover)
        return max(layout.playerFrame.height - coverOffset, minimumTopY)
    }
    func updateCollapsedNavigationBarHeight(_ height: CGFloat) {
        let clamped = min(max(height, 40), 64)
        guard abs(collapsedNavigationBarHeight - clamped) > 0.5 else { return }
        collapsedNavigationBarHeight = clamped
        guard lastAdaptiveMode == .compactStacked, !lastUsesFullscreenLayout, !isPlaybackActiveSnapshot,
            !contentState.sheetDriver.isAnimating
        else { return }
        let resting = pausedPlayerHeight ?? playerFrame.height
        guard resting > 0 else { return }
        let standardHeight =
            contentFrame.width > 0 ? VideoDetailShellLayout.standardPlayerHeight(forWidth: contentFrame.width) : resting
        let previousConfig = contentState.sheetDriver.configuration
        let wasFullyCollapsed =
            previousConfig.maxTravel > 0.5 && contentState.sheetDriver.outerOffset >= previousConfig.maxTravel - 1
        let nextConfig = VideoDetailContentSheetConfiguration(
            restingTopY: resting, minimumTopY: min(resting, collapsedNavigationBarHeight),
            standardPlayerHeight: standardHeight, topSafeArea: max(rootSafeAreaInsets.top, 0), isPausedCoverMode: true,
            isCompactStacked: true)
        contentState.sheetDriver.updateConfiguration(
            nextConfig, targetOuterOffset: wasFullyCollapsed ? nextConfig.maxTravel : nil)
    }
    func resumePlaybackFromCollapsedHeader() {
        let player = activePlayerViewModel ?? surfacePlayerViewModel
        player?.playFromUserInteraction()
        if !contentState.sheetDriver.isAnimating, contentState.sheetDriver.outerOffset > 0.5 {
            contentState.sheetDriver.animate(to: 0, duration: 0.24)
        }
    }
    func expandPausedPlayerFromCollapsedHeader() { contentState.sheetDriver.animate(to: 0, duration: 0.24) }
    func setSecondaryContentMounted(_ mounted: Bool) {
        guard contentState.mountsSecondaryContent != mounted else { return }
        contentState.mountsSecondaryContent = mounted
    }
    func setBackgroundRenderFreezeActive(_ active: Bool) {
        isBackgroundRenderFreezeActive = active
        setContentUpdatesDeferred(false)
    }
    func bindSplitColumnOverlay(_ overlay: VideoDetailSplitColumnOverlayController) {
        boundSplitColumnOverlay = overlay
        overlay.resolveLatestVideoSheetContext = { [weak self] in
            self?.resolvedLiveVideoSheetContext()
        }
        let shouldDefer =
            isInteractiveScrollCollapseActive && contentState.sheetDriver.isActivelyTransitioning
            && !isTransferredToSystemMiniPlayer
        overlay.setVideoSheetContextBroadcastDeferred(shouldDefer, flushOnEnd: false)
    }
    func unbindSplitColumnOverlay(_ overlay: VideoDetailSplitColumnOverlayController) {
        guard boundSplitColumnOverlay === overlay else { return }
        boundSplitColumnOverlay = nil
        overlay.resolveLatestVideoSheetContext = nil
        overlay.setVideoSheetContextBroadcastDeferred(false, flushOnEnd: false)
    }
    func resolvedLiveVideoSheetContext() -> AppVideoSheetContext? {
        guard isInteractiveScrollCollapseActive,
            lastAdaptiveMode == .compactStacked,
            !lastUsesFullscreenLayout,
            !isFullscreenStageActive,
            videoSheetContext.containerWidth > 0,
            videoSheetContext.containerHeight > 0
        else { return nil }
        let bounds = compactStageBoundsSize
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        let liveHeight = interactivePlayerHeight(forOffset: interactiveScrollOffset, bounds: bounds)
        let playerOriginY = playerFrame.height > 0 ? playerFrame.minY : max(rootSafeAreaInsets.top, 0)
        let livePlayerBottomY = playerOriginY + liveHeight
        guard hasPendingInteractiveCollapseLayoutCommit
            || abs(livePlayerBottomY - videoSheetContext.playerBottomY) > 0.5
        else { return nil }
        return AppVideoSheetContext(
            adaptiveMode: videoSheetContext.adaptiveMode,
            horizontalSizeClassIsRegular: videoSheetContext.horizontalSizeClassIsRegular,
            usesDuoFoldedHorizontalBounds: videoSheetContext.usesDuoFoldedHorizontalBounds,
            usesFullscreenLayout: videoSheetContext.usesFullscreenLayout,
            containerWidth: videoSheetContext.containerWidth,
            containerHeight: videoSheetContext.containerHeight,
            playerBottomY: livePlayerBottomY,
            playerCenterX: videoSheetContext.playerCenterX,
            videoAspectRatio: videoAspectRatio,
            splitCommentsWidth: videoSheetContext.splitCommentsWidth,
            splitPlayerColumnWidth: videoSheetContext.splitPlayerColumnWidth,
            bottomSafeAreaInset: videoSheetContext.bottomSafeAreaInset,
            isDuoDisplay: videoSheetContext.isDuoDisplay,
            isPortraitFeedPresentationActive: videoSheetContext.isPortraitFeedPresentationActive
        )
    }
    func applyInteractivePlayerHeightInUIKit(_ height: CGFloat) {
        guard let host = activeSurfaceHost, !host.isTornDown, !host.isContentLoanedToFullscreenStage else { return }
        let targetHeight = max(height, 0)
        guard abs(host.frame.height - targetHeight) > 0.01 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let superview = host.superview, superview.clipsToBounds {
            superview.clipsToBounds = false
        }
        var nextFrame = host.frame
        nextFrame.size.height = targetHeight
        host.frame = nextFrame
        host.layoutIfNeeded()
        CATransaction.commit()
    }
    func resetPortraitEmbeddedGeometry() {
        currentPlayerHeight = nil
        pausedPlayerHeight = nil
        interactiveScrollOffset = 0
        hasPendingInteractiveCollapseLayoutCommit = false
        boundSplitColumnOverlay?.setVideoSheetContextBroadcastDeferred(false, flushOnEnd: true)
        needsInitialPortraitStandardAspectCollapse = prefersPortraitStandardAspectByDefault
        resetPausedContentCover(updatesLayout: false)
        if let lastEmbeddedSafeAreaInsets { applyRootSafeAreaInsetsWithoutAnimation(lastEmbeddedSafeAreaInsets) }
    }
    func beginSystemRotation(toLandscape: Bool) {
        isBareSurfaceTransitionActive = true
        retainsChromeDuringBareSurfaceTransition = true
        contentState.suppressesInteractiveContentActions = true
        hasPendingInteractiveCollapseLayoutCommit = false
        boundSplitColumnOverlay?.setVideoSheetContextBroadcastDeferred(false, flushOnEnd: true)
        if toLandscape { resetPausedContentCover(updatesLayout: false) } else { resetPortraitEmbeddedGeometry() }
    }
    func finishSystemRotation() { recoverStableLayout() }
    func setFullscreenStageActive(_ active: Bool) {
        guard isFullscreenStageActive != active else { return }
        isFullscreenStageActive = active
        hasPendingInteractiveCollapseLayoutCommit = false
        boundSplitColumnOverlay?.setVideoSheetContextBroadcastDeferred(false, flushOnEnd: true)
        if active {
            pausedPlayerHeight = nil
            resetPausedContentCover(updatesLayout: false)
        } else {
            resetPortraitEmbeddedGeometry()
        }
        if let lastSynchronizedLayout {
            if !active {
                synchronize(layout: lastSynchronizedLayout)
            } else {
                scheduleLayoutSynchronization(lastSynchronizedLayout)
            }
        }
    }
    func recoverStableLayout() {
        isBareSurfaceTransitionActive = false
        retainsChromeDuringBareSurfaceTransition = false
        contentState.suppressesInteractiveContentActions = false
        if !isFullscreenStageActive, videoSheetContext.usesFullscreenLayout,
            let lastSynchronizedLayout, !lastSynchronizedLayout.usesFullscreenLayout
        {
            scheduleLayoutSynchronization(lastSynchronizedLayout)
        }
    }
    func prepareForInPlaceFullscreenPortraitExit() {
        resetPortraitEmbeddedGeometry()
        if let lastSynchronizedLayout, !lastSynchronizedLayout.usesFullscreenLayout {
            scheduleLayoutSynchronization(lastSynchronizedLayout)
        }
    }
    func canApplySafeAreaInsets(_ insets: UIEdgeInsets, isPortraitContainer: Bool) -> Bool {
        guard !rotationCoordinator.layoutLandscape, !rotationCoordinator.isPortraitFullscreen, isPortraitContainer
        else { return false }
        if rotationCoordinator.isTransitioning, insets.top <= 0,
            rootSafeAreaInsets.top > 0 || (lastEmbeddedSafeAreaInsets?.top ?? 0) > 0
        {
            return false
        }
        return true
    }
    func applySafeAreaInsetsIfAppropriate(_ insets: UIEdgeInsets, isPortraitContainer: Bool) {
        guard canApplySafeAreaInsets(insets, isPortraitContainer: isPortraitContainer) else { return }
        lastEmbeddedSafeAreaInsets = insets
        applyRootSafeAreaInsetsWithoutAnimation(insets)
    }
    func applyRootSafeAreaInsetsWithoutAnimation(_ insets: UIEdgeInsets) {
        guard rootSafeAreaInsets != insets || contentState.bottomInset != insets.bottom else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            if rootSafeAreaInsets != insets { rootSafeAreaInsets = insets }
            if contentState.bottomInset != insets.bottom { contentState.bottomInset = insets.bottom }
        }
    }
    func setContentUpdatesDeferred(_ deferred: Bool) {
        let shouldDefer = deferred || isBackgroundRenderFreezeActive
        viewModel.setContentRenderUpdatesDeferred(shouldDefer)
        viewModel.setPlaybackRenderUpdatesDeferred(shouldDefer)
        contentUpdateGate.setUpdatesDeferred(shouldDefer)
    }
    func layout(
        in size: CGSize, safeAreaTop: CGFloat, safeAreaBottom: CGFloat = 0, safeAreaLeading: CGFloat = 0,
        safeAreaTrailing: CGFloat = 0, horizontalSizeClass: UserInterfaceSizeClass? = nil,
        rotationCoordinator: PlaybackRotationCoordinator
    ) -> VideoDetailShellLayout {
        lastHorizontalSizeClass = horizontalSizeClass
        let effectiveIsLandscape =
            (isFullscreenStageActive && rotationCoordinator.isInPlaceFullscreen)
            ? false
            : rotationCoordinator.layoutLandscape
        // The portrait player keeps the page laid out fullscreen even while the rotation stage borrows the
        // surface or a pop gesture runs, so it returns to the same frame it left.
        let effectiveIsPortraitFullscreen =
            viewModel.isPortraitFeedPresentationActive
            || (isFullscreenStageActive ? false : rotationCoordinator.isPortraitFullscreen)
        let targetMode = AdaptiveLayoutPolicy.videoDetailMode(
            containerSize: size, horizontalSizeClass: horizontalSizeClass,
            isFullscreenActive: effectiveIsLandscape || effectiveIsPortraitFullscreen,
            adaptiveEnabled: true)
        let effectiveCompactBounds = size
        let isFullscreenLayoutActive = effectiveIsLandscape || effectiveIsPortraitFullscreen || isFullscreenStageActive
        if targetMode == .compactStacked, !isFullscreenLayoutActive { lastCompactStageBoundsSize = effectiveCompactBounds }
        let effectivePlayerHeight: CGFloat?
        let appliesPendingInitialPortraitCollapse =
            targetMode == .compactStacked && !isFullscreenLayoutActive
            && needsInitialPortraitStandardAspectCollapse && prefersPortraitStandardAspectByDefault
        if targetMode == .compactStacked {
            if isPlaybackActiveForLayout {
                if isInteractiveScrollCollapseActive {
                    let resolvedOffset: CGFloat
                    if appliesPendingInitialPortraitCollapse {
                        let expanded = expandedPlayerHeight(bounds: effectiveCompactBounds)
                        let minimum = minimumPlayerHeight(forWidth: effectiveCompactBounds.width)
                        resolvedOffset = max(interactiveScrollOffset, max(expanded - minimum, 0))
                    } else {
                        resolvedOffset = interactiveScrollOffset
                    }
                    effectivePlayerHeight = interactivePlayerHeight(
                        forOffset: resolvedOffset, bounds: effectiveCompactBounds)
                } else {
                    effectivePlayerHeight = currentPlayerHeight
                }
            } else {
                let maxExpandedHeight = expandedPlayerHeight(bounds: effectiveCompactBounds)
                let defaultHeight =
                    appliesPendingInitialPortraitCollapse
                    ? minimumPlayerHeight(forWidth: effectiveCompactBounds.width) : maxExpandedHeight
                let clampedPausedHeight = pausedPlayerHeight.map { min($0, maxExpandedHeight) }
                effectivePlayerHeight = clampedPausedHeight ?? currentPlayerHeight ?? defaultHeight
            }
        } else {
            effectivePlayerHeight = currentPlayerHeight
        }
        let layout = VideoDetailShellLayout.resolve(
            bounds: CGRect(origin: .zero, size: size), safeAreaTop: safeAreaTop, safeAreaBottom: safeAreaBottom,
            safeAreaLeading: safeAreaLeading, safeAreaTrailing: safeAreaTrailing, videoAspectRatio: videoAspectRatio,
            currentPlayerHeight: effectivePlayerHeight, isPlaybackActive: isPlaybackActiveForLayout,
            isLandscape: effectiveIsLandscape,
            isPortraitFullscreen: effectiveIsPortraitFullscreen,
            fullscreenContentFrameSize: lastEmbeddedContentSize, horizontalSizeClass: horizontalSizeClass)
        if !layout.usesFullscreenLayout {
            lastEmbeddedContentSize = layout.contentFrame.size
            let initialSheetConfig = sheetConfiguration(for: layout)
            let initialOuterOffset: CGFloat =
                (appliesPendingInitialPortraitCollapse && !initialSheetConfig.isPausedCoverMode)
                ? initialSheetConfig.maxTravel : 0
            contentState.sheetDriver.configureInitialLayoutIfNeeded(
                initialSheetConfig, initialOuterOffset: initialOuterOffset)
        }
        return layout
    }
    func storedInteractiveScrollOffset(for tab: VideoDetailContentTab) -> CGFloat { interactiveScrollOffsets[tab] ?? 0 }
    func synchronize(layout: VideoDetailShellLayout) {
        lastSynchronizedLayout = layout
        #if DEBUG
            if playerFrame != layout.playerFrame {
                print(
                    "[VideoDetailGeometry] coordinates=SwiftUI-root playerFrame=\(layout.playerFrame) "
                        + "contentFrame=\(layout.contentFrame) safeArea=\(rootSafeAreaInsets)")
            }
        #endif
        if playerFrame != layout.playerFrame {
            playerFrame = layout.playerFrame
            #if DEBUG
                playerFrameUpdates.send(playerFrame)
            #endif
        }
        if contentFrame != layout.contentFrame { contentFrame = layout.contentFrame }
        let visibleTopY = contentVisibleTopY(for: layout)
        if !contentState.sheetDriver.isAnimating {
            let nextConfig = sheetConfiguration(for: layout)
            var targetOuterOffset: CGFloat?
            if layout.adaptiveMode == .compactStacked, !layout.usesFullscreenLayout,
                needsInitialPortraitStandardAspectCollapse, prefersPortraitStandardAspectByDefault
            {
                if isPlaybackActiveSnapshot, isInteractiveScrollCollapseActive, nextConfig.maxTravel > 0.5 {
                    needsInitialPortraitStandardAspectCollapse = false
                    targetOuterOffset = nextConfig.maxTravel
                    if abs(interactiveScrollOffset - nextConfig.maxTravel) > 0.5 {
                        interactiveScrollOffset = nextConfig.maxTravel
                    }
                    interactiveScrollOffsets[activeContentTab] = nextConfig.maxTravel
                } else if !isPlaybackActiveSnapshot, layout.contentFrame.width > 0 {
                    pausedPlayerHeight = minimumPlayerHeight(forWidth: layout.contentFrame.width)
                }
            }
            contentState.sheetDriver.updateConfiguration(nextConfig, targetOuterOffset: targetOuterOffset)
            let nextCollapsed = nextConfig.usesCollapsedToolbar(
                forOuterOffset: contentState.sheetDriver.outerOffset, currentlyVisible: isPausedCollapsedToolbarVisible)
            updateStatusBarCoveredBySheet(nextCollapsed)
            updatePausedCollapsedToolbarVisible(nextCollapsed)
        }
        #if DEBUG
            let maxCover = max(layout.playerFrame.height - collapsedNavigationBarHeight, 0)
            publishContentCoverUpdate(
                contentFrame: layout.contentFrame, coverOffset: min(pausedContentCoverState.coverOffset, maxCover),
                visibleTopY: visibleTopY)
        #endif
        let isCompactFullscreenStageSheet =
            isFullscreenStageActive && layout.adaptiveMode == .compactStacked
            && (layout.playerFrame.width > layout.playerFrame.height
                || layout.contentFrame.width > layout.contentFrame.height
                || videoAspectRatio < AppSheetSizingPolicy.portraitVideoAspectThreshold)
        let effectiveSheetUsesFullscreen = layout.usesFullscreenLayout || isCompactFullscreenStageSheet
        let containerWidth = max(layout.contentFrame.maxX, layout.playerFrame.maxX)
        let containerHeight = layout.usesFullscreenLayout ? layout.playerFrame.maxY : layout.contentFrame.maxY
        let isDuoDisplay = AdaptiveLayoutPolicy.isDuoDisplay(
            containerSize: CGSize(width: containerWidth, height: containerHeight),
            userInterfaceIdiom: UIDevice.current.userInterfaceIdiom
        )
        let windowBottomSafeAreaInset =
            UIApplication.shared.playbackDetailForegroundKeyWindow?.safeAreaInsets.bottom
            ?? min(max(rootSafeAreaInsets.bottom, 0), 34)
        let isPortraitFeedSheetActive =
            viewModel.isPortraitFeedPresentationActive
            && !isFullscreenStageActive
            && containerHeight > containerWidth
        let nextVideoSheetContext = AppVideoSheetContext(
            adaptiveMode: layout.adaptiveMode,
            horizontalSizeClassIsRegular: lastHorizontalSizeClass == .regular && containerWidth >= 560,
            usesDuoFoldedHorizontalBounds: layout.usesDuoFoldedHorizontalBounds,
            usesFullscreenLayout: effectiveSheetUsesFullscreen,
            containerWidth: containerWidth,
            containerHeight: containerHeight,
            playerBottomY: layout.playerFrame.maxY,
            playerCenterX: layout.playerFrame.midX,
            videoAspectRatio: videoAspectRatio,
            splitCommentsWidth: layout.adaptiveMode == .twoColumnSplit ? layout.contentFrame.width : 0,
            splitPlayerColumnWidth: layout.adaptiveMode == .twoColumnSplit ? layout.playerFrame.width : 0,
            bottomSafeAreaInset: max(windowBottomSafeAreaInset, 0),
            isDuoDisplay: isDuoDisplay,
            isPortraitFeedPresentationActive: isPortraitFeedSheetActive
        )
        let nextStackedBelowPlayerHeight = nextVideoSheetContext.belowVideoDetentHeight
        let nextInlineFrame: CGRect
        let nextInlineActive: Bool
        let nextInlineHeightFraction: CGFloat
        if layout.adaptiveMode == .twoColumnSplit, !layout.usesFullscreenLayout {
            nextInlineFrame = layout.contentFrame
            nextInlineActive = true
            nextInlineHeightFraction = 0.94
        } else {
            nextInlineFrame = .zero
            nextInlineActive = false
            nextInlineHeightFraction = 0.94
        }
        let geometryChanged =
            splitContentFrame != nextInlineFrame || isTwoColumnSplitActive != nextInlineActive
            || abs(inlineSheetHeightFraction - nextInlineHeightFraction) > 0.005
            || stackedBelowPlayerSheetMaxHeight != nextStackedBelowPlayerHeight
            || videoSheetContext != nextVideoSheetContext
        if geometryChanged {
            splitContentFrame = nextInlineFrame
            isTwoColumnSplitActive = nextInlineActive
            inlineSheetHeightFraction = nextInlineHeightFraction
            stackedBelowPlayerSheetMaxHeight = nextStackedBelowPlayerHeight
            videoSheetContext = nextVideoSheetContext
            onSplitContentGeometryChange?(
                nextInlineFrame, nextInlineActive, nextInlineHeightFraction,
                nextStackedBelowPlayerHeight, nextVideoSheetContext)
        }
        lastAdaptiveMode = layout.adaptiveMode
        lastUsesFullscreenLayout = layout.usesFullscreenLayout
        lastUsesDuoFoldedHorizontalBounds = layout.usesDuoFoldedHorizontalBounds
        updateBottomToolbarVisibility()
        let targetBottomInset =
            (layout.adaptiveMode == .twoColumnSplit && !usesVerticalRailInTwoColumnSplit)
            ? max(rootSafeAreaInsets.bottom, 20) : rootSafeAreaInsets.bottom
        if abs(contentState.bottomInset - targetBottomInset) > 0.5 { contentState.bottomInset = targetBottomInset }
        guard let contentTopInset = layout.contentTopInset else { return }
        guard abs(contentState.topInset - contentTopInset) > 0.5 else { return }
        contentState.topInset = contentTopInset
    }
    func updateUsesVerticalRailInTwoColumnSplit(_ enabled: Bool) {
        let current = pendingUsesVerticalRailInTwoColumnSplit ?? usesVerticalRailInTwoColumnSplit
        guard current != enabled else { return }
        pendingUsesVerticalRailInTwoColumnSplit = enabled
        guard !isVerticalRailUpdateScheduled else { return }
        isVerticalRailUpdateScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isVerticalRailUpdateScheduled = false
            guard let latest = self.pendingUsesVerticalRailInTwoColumnSplit else { return }
            self.pendingUsesVerticalRailInTwoColumnSplit = nil
            guard self.usesVerticalRailInTwoColumnSplit != latest else { return }
            self.usesVerticalRailInTwoColumnSplit = latest
            if self.lastAdaptiveMode == .twoColumnSplit {
                let targetBottomInset = latest ? self.rootSafeAreaInsets.bottom : max(self.rootSafeAreaInsets.bottom, 20)
                if abs(self.contentState.bottomInset - targetBottomInset) > 0.5 {
                    self.contentState.bottomInset = targetBottomInset
                }
            }
        }
    }
    func setHasActiveInlineOverlay(_ active: Bool) {
        guard hasActiveInlineOverlay != active else { return }
        hasActiveInlineOverlay = active
        updateBottomToolbarVisibility()
    }
    func updateBottomToolbarVisibility() {
        let hidesForInlineOverlay =
            ((lastAdaptiveMode == .compactStacked && !lastUsesDuoFoldedHorizontalBounds)
                || lastAdaptiveMode == .twoColumnSplit)
            && hasActiveInlineOverlay
        let shouldHide = lastUsesFullscreenLayout || hidesForInlineOverlay
        if contentState.hidesBottomToolbar != shouldHide { contentState.hidesBottomToolbar = shouldHide }
        if lastHidesBottomToolbarForInlineOverlay != hidesForInlineOverlay {
            lastHidesBottomToolbarForInlineOverlay = hidesForInlineOverlay
            onInlineOverlayBottomToolbarHiddenChange?(hidesForInlineOverlay)
        }
    }
    func scheduleLayoutSynchronization(_ layout: VideoDetailShellLayout) {
        pendingLayout = layout
        guard !layoutSynchronizationScheduled else { return }
        layoutSynchronizationScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.layoutSynchronizationScheduled = false
            guard let layout = self.pendingLayout else { return }
            self.pendingLayout = nil
            self.synchronize(layout: layout)
        }
    }
    func handleSelectedTabChange(
        _ tab: VideoDetailContentTab, bounds: CGSize, rotationCoordinator: PlaybackRotationCoordinator
    ) {
        activeContentTab = tab
        guard !rotationCoordinator.isTransitioning, !rotationCoordinator.layoutLandscape,
            !rotationCoordinator.isPortraitFullscreen
        else { return }
        if isInteractiveScrollCollapseActive {
            if contentState.sheetDriver.configuration.isCompactStacked {
                pendingInteractiveTab = nil
                pendingInteractiveTabOffset = 0
                visitedContentTabs.insert(tab)
                lastScrollOffset = max(scrollOffsets[tab] ?? 0, 0)
                updateCollapsedChrome(bounds: bounds)
                return
            }
            let targetOffset: CGFloat
            if pendingInteractiveTab == tab {
                targetOffset = pendingInteractiveTabOffset
            } else {
                targetOffset = prepareInteractiveTabChange(to: tab, bounds: bounds)
            }
            contentState.requestScrollAdjustment(tab: tab, offset: targetOffset)
            return
        }
        if !isPlaybackActiveSnapshot {
            visitedContentTabs.insert(tab)
            let preservedOffset = max(scrollOffsets[tab] ?? 0, 0)
            lastScrollOffset = preservedOffset
            updateCollapsedChrome(bounds: bounds)
            return
        }
        if visitedContentTabs.contains(tab) {
            if let preservedOffset = scrollOffsets[tab] {
                lastScrollOffset = preservedOffset
                if preservedOffset <= 0.5 {
                    currentPlayerHeight = nil
                } else {
                    applyPlayerHeight(forOffset: preservedOffset, bounds: bounds)
                }
                contentState.requestScrollAdjustment(tab: tab, offset: preservedOffset)
                updateCollapsedChrome(bounds: bounds)
            }
            return
        }
        visitedContentTabs.insert(tab)
        let expanded = expandedPlayerHeight(bounds: bounds)
        let current = resolvedPlayerHeight(bounds: bounds)
        let targetOffset = max(0, expanded - current)
        lastScrollOffset = targetOffset
        Task { @MainActor [weak self, weak rotationCoordinator] in
            guard let self, rotationCoordinator?.isTransitioning == false else { return }
            self.contentState.requestScrollAdjustment(tab: tab, offset: targetOffset)
        }
    }
    func prepareInteractiveSwipeTargetOffset(to tab: VideoDetailContentTab) -> CGFloat? {
        contentState.sheetDriver.flushPendingInactiveChromes()
        let bounds = compactStageBoundsSize
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        if !isPlaybackActiveSnapshot || contentState.sheetDriver.configuration.isCompactStacked {
            return max(scrollOffsets[tab] ?? 0, 0)
        }
        if isInteractiveScrollCollapseActive { return interactiveCollapseTargetOffset(to: tab, bounds: bounds) }
        if visitedContentTabs.contains(tab), let preservedOffset = scrollOffsets[tab] { return preservedOffset }
        return max(0, expandedPlayerHeight(bounds: bounds) - resolvedPlayerHeight(bounds: bounds))
    }
    func interactiveCollapseTargetOffset(to tab: VideoDetailContentTab, bounds: CGSize) -> CGFloat {
        let currentMetrics = VideoDetailShellLayout.interactiveScrollMetrics(
            scrollOffset: interactiveScrollOffset, expandedPlayerHeight: expandedPlayerHeight(bounds: bounds),
            minimumPlayerHeight: minimumPlayerHeight(forWidth: bounds.width))
        let storedOffset = storedInteractiveScrollOffset(for: tab)
        return storedOffset > currentMetrics.collapseDistance + 0.5 ? storedOffset : currentMetrics.collapseOffset
    }
    @discardableResult func prepareInteractiveTabChange(to tab: VideoDetailContentTab, bounds: CGSize) -> CGFloat {
        if !isPlaybackActiveSnapshot {
            activeContentTab = tab
            return max(scrollOffsets[tab] ?? 0, 0)
        }
        guard isInteractiveScrollCollapseActive else { return 0 }
        let targetOffset = interactiveCollapseTargetOffset(to: tab, bounds: bounds)
        guard pendingInteractiveTab != tab || abs(pendingInteractiveTabOffset - targetOffset) > 0.5 else {
            return targetOffset
        }
        pendingInteractiveTab = tab
        pendingInteractiveTabOffset = targetOffset
        setInteractiveScrollOffset(targetOffset, for: tab)
        updateCollapsedChrome(bounds: bounds)
        return targetOffset
    }
    func recordContentScrollOffset(
        tab: VideoDetailContentTab, offset: CGFloat, selectedTab: VideoDetailContentTab, bounds: CGSize
    ) {
        let normalizedOffset = max(0, offset)
        scrollOffsets[tab] = normalizedOffset
        interactiveScrollOffsets[tab] = normalizedOffset
        activeContentTab = selectedTab
        guard tab == selectedTab, !rotationCoordinator.isTransitioning, !rotationCoordinator.layoutLandscape,
            !rotationCoordinator.isPortraitFullscreen
        else { return }
        if !isPlaybackActiveSnapshot {
            lastScrollOffset = normalizedOffset
            return
        }
        if isInteractiveScrollCollapseActive {
            let effectiveOffset =
                contentState.sheetDriver.configuration.isCompactStacked
                ? contentState.sheetDriver.outerOffset + normalizedOffset : normalizedOffset
            applyInteractiveScrollOffset(
                tab: tab, offset: effectiveOffset, selectedTab: selectedTab,
                bounds: resolvedStageBounds(fallback: bounds))
        } else {
            lastScrollOffset = normalizedOffset
        }
    }
    func recordInteractiveScrollOffset(
        tab: VideoDetailContentTab, offset: CGFloat, selectedTab: VideoDetailContentTab, bounds: CGSize
    ) { recordContentScrollOffset(tab: tab, offset: offset, selectedTab: selectedTab, bounds: bounds) }
    func applyInteractiveScrollOffset(
        tab: VideoDetailContentTab, offset: CGFloat, selectedTab: VideoDetailContentTab, bounds: CGSize
    ) {
        let normalizedOffset = max(0, offset)
        activeContentTab = selectedTab
        guard tab == selectedTab else {
            interactiveScrollOffsets[tab] = normalizedOffset
            return
        }
        if pendingInteractiveTab == tab {
            guard normalizedOffset + 0.5 >= pendingInteractiveTabOffset else { return }
            pendingInteractiveTab = nil
            pendingInteractiveTabOffset = 0
        }
        let previousHeight = interactivePlayerHeight(forOffset: interactiveScrollOffset, bounds: bounds)
        let nextHeight = interactivePlayerHeight(forOffset: normalizedOffset, bounds: bounds)
        let usesUIKitInteractivePath =
            isInteractiveScrollCollapseActive
            && contentState.sheetDriver.configuration.isCompactStacked
            && contentState.sheetDriver.isActivelyTransitioning
            && !isTransferredToSystemMiniPlayer
        if usesUIKitInteractivePath {
            boundSplitColumnOverlay?.setVideoSheetContextBroadcastDeferred(true, flushOnEnd: false)
            setInteractiveScrollOffset(normalizedOffset, for: tab, updatesLayout: false)
            hasPendingInteractiveCollapseLayoutCommit = true
            applyInteractivePlayerHeightInUIKit(nextHeight)
        } else {
            setInteractiveScrollOffset(
                normalizedOffset, for: tab,
                updatesLayout: isInteractiveScrollCollapseActive && abs(previousHeight - nextHeight) > 0.5)
        }
        updateCollapsedChrome(bounds: bounds)
    }
    func handleInteractiveScrollPhase(
        tab: VideoDetailContentTab, phase: ScrollPhase, selectedTab: VideoDetailContentTab
    ) {
        activeContentTab = selectedTab
        guard tab == selectedTab else { return }
        if phase == .tracking || phase == .interacting {
            pendingInteractiveTab = nil
            pendingInteractiveTabOffset = 0
        }
    }
    func updateCollapsedChrome(bounds _: CGSize) { if isCollapsedChromeActive { isCollapsedChromeActive = false } }
    var isPlaybackActive: Bool { isPlaybackActiveSnapshot }
    var isPlaybackActiveForLayout: Bool { isPlaybackActive }
}
