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
    @Published private(set) var activePlayerViewModel: PlayerStateViewModel?
    @Published private(set) var surfacePlayerViewModel: PlayerStateViewModel?
    @Published private(set) var isTransferredToSystemMiniPlayer = false
    @Published private(set) var videoAspectRatio: CGFloat
    @Published private(set) var currentPlayerHeight: CGFloat?
    private(set) var lastScrollOffset: CGFloat = 0
    @Published private(set) var isCollapsedChromeActive = false
    @Published private(set) var isPlaybackActiveSnapshot = false
    @Published private(set) var isBareSurfaceTransitionActive = false
    @Published private(set) var retainsChromeDuringBareSurfaceTransition = false
    @Published private(set) var isFullscreenStageActive = false
    @Published private(set) var pageColorScheme: ColorScheme?
    weak var activeSurfaceHost: VideoDetailShellSurfaceHost?
    var onActiveSurfaceHostDismantled: ((VideoDetailShellSurfaceHost) -> Void)?
    private(set) var pausedContentCoverState = VideoDetailPausedContentCoverState()
    private(set) var isStatusBarCoveredBySheet = false
    private(set) var isPausedCollapsedToolbarVisible = false
    private(set) var collapsedNavigationBarHeight: CGFloat = VideoDetailShellLayout.pausedCollapsedBarHeight
    private var pausedPlayerHeight: CGFloat?
    private(set) var playerFrame = CGRect.zero
    private(set) var contentFrame = CGRect.zero
    private(set) var splitContentFrame = CGRect.zero
    private(set) var isTwoColumnSplitActive = false
    private(set) var inlineSheetHeightFraction: CGFloat = 0.94
    private(set) var stackedBelowPlayerSheetMaxHeight: CGFloat?
    private(set) var videoSheetContext: AppVideoSheetContext = .defaultCompact
    private var lastHorizontalSizeClass: UserInterfaceSizeClass?
    private var hasActiveInlineOverlay = false
    private var lastAdaptiveMode: VideoDetailAdaptiveMode = .compactStacked
    private var lastUsesFullscreenLayout = false
    private var lastUsesDuoFoldedHorizontalBounds = false
    private var lastHidesBottomToolbarForInlineOverlay = false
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
    @Published private(set) var navigationHistory: NavigationHistoryContext?
    @Published private(set) var usesVerticalRailInTwoColumnSplit = false
    private var pendingUsesVerticalRailInTwoColumnSplit: Bool?
    private var isVerticalRailUpdateScheduled = false
    @Published var rootSafeAreaInsets = UIEdgeInsets.zero
    private(set) var lastEmbeddedSafeAreaInsets: UIEdgeInsets?
    private(set) var interactiveScrollOffset: CGFloat = 0
    private var cancellables = Set<AnyCancellable>()
    private var playbackStateCancellables = Set<AnyCancellable>()
    private var aspectRatioCancellables = Set<AnyCancellable>()
    private var scrollOffsets: [VideoDetailContentTab: CGFloat] = [:]
    private var interactiveScrollOffsets: [VideoDetailContentTab: CGFloat] = [:]
    private var visitedContentTabs: Set<VideoDetailContentTab>
    private var activeContentTab: VideoDetailContentTab
    private var pendingInteractiveTab: VideoDetailContentTab?
    private var pendingInteractiveTabOffset: CGFloat = 0
    private var isBackgroundRenderFreezeActive = false
    private var layoutSynchronizationScheduled = false
    private var pendingLayout: VideoDetailShellLayout?
    private var lastSynchronizedLayout: VideoDetailShellLayout?
    private var lastEmbeddedContentSize: CGSize?
    private var lastCompactStageBoundsSize: CGSize?
    private var needsInitialPortraitStandardAspectCollapse = false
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
    private func resetPortraitEmbeddedGeometry() {
        currentPlayerHeight = nil
        pausedPlayerHeight = nil
        interactiveScrollOffset = 0
        needsInitialPortraitStandardAspectCollapse = prefersPortraitStandardAspectByDefault
        resetPausedContentCover(updatesLayout: false)
        if let lastEmbeddedSafeAreaInsets { applyRootSafeAreaInsetsWithoutAnimation(lastEmbeddedSafeAreaInsets) }
    }
    func beginSystemRotation(toLandscape: Bool) {
        isBareSurfaceTransitionActive = true
        retainsChromeDuringBareSurfaceTransition = true
        contentState.suppressesInteractiveContentActions = true
        if toLandscape { resetPausedContentCover(updatesLayout: false) } else { resetPortraitEmbeddedGeometry() }
    }
    func finishSystemRotation() { recoverStableLayout() }
    func setFullscreenStageActive(_ active: Bool) {
        guard isFullscreenStageActive != active else { return }
        isFullscreenStageActive = active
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
    private func applyRootSafeAreaInsetsWithoutAnimation(_ insets: UIEdgeInsets) {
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
    private func updateBottomToolbarVisibility() {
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
    private func interactiveCollapseTargetOffset(to tab: VideoDetailContentTab, bounds: CGSize) -> CGFloat {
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
    private func applyInteractiveScrollOffset(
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
        setInteractiveScrollOffset(
            normalizedOffset, for: tab,
            updatesLayout: isInteractiveScrollCollapseActive && abs(previousHeight - nextHeight) > 0.5)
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
    private var isPlaybackActive: Bool { isPlaybackActiveSnapshot }
    private var isPlaybackActiveForLayout: Bool { isPlaybackActive }
    private func bind() {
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
            }
            self.bindVideoAspectRatio(to: player)
            self.bindPlaybackState(
                to: player ?? (self.isTransferredToSystemMiniPlayer ? nil : self.surfacePlayerViewModel))
        }.store(in: &cancellables)
    }
    private func bindVideoAspectRatio(to player: PlayerStateViewModel?) {
        aspectRatioCancellables.removeAll()
        guard let player else { return }
        applyPlayerAspectRatioIfNeeded(player.videoAspectRatio)
        player.$videoPresentationSize.receive(on: RunLoop.main).sink { [weak self, weak player] _ in
            guard let self, let player else { return }
            self.applyPlayerAspectRatioIfNeeded(player.videoAspectRatio)
        }.store(in: &aspectRatioCancellables)
    }
    private func applyPlayerAspectRatioIfNeeded(_ ratio: CGFloat?) {
        guard let ratio, ratio.isFinite, ratio > 0.1, abs(videoAspectRatio - ratio) > 0.001 else { return }
        let hasMetadata = VideoDetailInitialVideoGeometry.metadataAspectRatio(for: viewModel.detail) != nil
        let orientationDisagrees = (ratio < 0.9) != (videoAspectRatio < 0.9)
        guard !hasMetadata || orientationDisagrees else { return }
        applyResolvedVideoAspectRatio(ratio)
    }

    private func applyResolvedVideoAspectRatio(_ ratio: CGFloat) {
        let wasPortrait = videoAspectRatio > 0 && videoAspectRatio < AppSheetSizingPolicy.portraitVideoAspectThreshold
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

    private func handlePortraitDefaultStandardAspectPreferenceChange(_ enabled: Bool) {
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

    private func refreshVideoSheetContextForAspectRatioChange() {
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
    private func bindPlaybackState(to player: PlayerStateViewModel?) {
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
    private var compactStageBoundsSize: CGSize {
        if let lastCompactStageBoundsSize, lastCompactStageBoundsSize.width > 0, lastCompactStageBoundsSize.height > 0 {
            return lastCompactStageBoundsSize
        }
        return CGSize(width: contentFrame.width, height: contentFrame.height + max(rootSafeAreaInsets.top, 0))
    }
    private func resolvedStageBounds(fallback bounds: CGSize) -> CGSize {
        if let lastCompactStageBoundsSize, lastCompactStageBoundsSize.width > 0, lastCompactStageBoundsSize.height > 0,
            abs(lastCompactStageBoundsSize.width - bounds.width) <= 1
        {
            return lastCompactStageBoundsSize
        }
        return bounds
    }
    private func expandedPlayerHeight(bounds: CGSize) -> CGFloat {
        VideoDetailShellLayout.expandedPlayerHeight(bounds: bounds, videoAspectRatio: videoAspectRatio)
    }
    private func minimumPlayerHeight(forWidth width: CGFloat) -> CGFloat {
        VideoDetailShellLayout.minimumPlayerHeight(
            forWidth: width, isPlaybackActive: isPlaybackActiveForLayout, videoAspectRatio: videoAspectRatio)
    }
    private func resolvedPlayerHeight(bounds: CGSize) -> CGFloat {
        VideoDetailShellLayout.resolvedPlayerHeight(
            bounds: bounds, videoAspectRatio: videoAspectRatio, currentPlayerHeight: currentPlayerHeight,
            isPlaybackActive: isPlaybackActiveForLayout)
    }
    func interactiveScrollContentMinimumPlayerHeight(forWidth _: CGFloat) -> CGFloat { 0 }
    private func bindSheetDriver() {
        contentState.sheetDriver.onOuterOffsetChange = { [weak self] outerOffset, config in
            self?.handleSheetOuterOffsetChange(outerOffset, configuration: config)
        }
        contentState.sheetDriver.onInteractionSettled = { [weak self] outerOffset, config in
            self?.commitPausedToolbarStateIfNeeded(outerOffset: outerOffset, configuration: config)
        }
    }
    private func updateStatusBarCoveredBySheet(_ isCovered: Bool) {
        guard isStatusBarCoveredBySheet != isCovered else { return }
        isStatusBarCoveredBySheet = isCovered
        onStatusBarCoveredBySheetChange?(isCovered)
    }
    private func updatePausedCollapsedToolbarVisible(_ isVisible: Bool) {
        guard isPausedCollapsedToolbarVisible != isVisible else { return }
        isPausedCollapsedToolbarVisible = isVisible
        onPausedCollapsedToolbarVisibilityChange?(isVisible)
    }
    private func handleSheetOuterOffsetChange(
        _ outerOffset: CGFloat, configuration: VideoDetailContentSheetConfiguration
    ) {
        guard configuration.isCompactStacked, !rotationCoordinator.isTransitioning,
            !rotationCoordinator.layoutLandscape, !rotationCoordinator.isPortraitFullscreen
        else {
            updateStatusBarCoveredBySheet(false)
            updatePausedCollapsedToolbarVisible(false)
            return
        }
        if configuration.isPausedCoverMode {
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
            if needsInitialPortraitStandardAspectCollapse, contentState.sheetDriver.isActivelyTransitioning {
                needsInitialPortraitStandardAspectCollapse = false
            }
            let bounds = compactStageBoundsSize
            let previousHeight = interactivePlayerHeight(forOffset: interactiveScrollOffset, bounds: bounds)
            let nextHeight = interactivePlayerHeight(forOffset: outerOffset, bounds: bounds)
            setInteractiveScrollOffset(
                outerOffset, for: activeContentTab, updatesLayout: abs(previousHeight - nextHeight) > 0.5)
            updateCollapsedChrome(bounds: bounds)
        }
    }
    private func commitPausedToolbarStateIfNeeded(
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
    private func makeCompactSheetConfig(
        resting: CGFloat, minimum: CGFloat, width: CGFloat, isPausedCoverMode: Bool, isCompact: Bool = true
    ) -> VideoDetailContentSheetConfiguration {
        guard isCompact else { return VideoDetailContentSheetConfiguration() }
        let standardHeight = width > 0 ? VideoDetailShellLayout.standardPlayerHeight(forWidth: width) : resting
        return VideoDetailContentSheetConfiguration(
            restingTopY: resting, minimumTopY: minimum, standardPlayerHeight: standardHeight,
            topSafeArea: max(rootSafeAreaInsets.top, 0), isPausedCoverMode: isPausedCoverMode, isCompactStacked: true)
    }
    private func sheetConfiguration(for layout: VideoDetailShellLayout) -> VideoDetailContentSheetConfiguration {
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
    private func resetPausedContentCover(updatesLayout _: Bool) {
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
        private func publishContentCoverUpdate(contentFrame: CGRect, coverOffset: CGFloat, visibleTopY: CGFloat) {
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
    private func applyPlayerHeight(forOffset offset: CGFloat, bounds: CGSize) {
        let target = interactivePlayerHeight(forOffset: offset, bounds: bounds)
        guard currentPlayerHeight.map({ abs($0 - target) > 0.5 }) ?? true else { return }
        currentPlayerHeight = target
    }
    private func interactivePlayerHeight(forOffset offset: CGFloat, bounds: CGSize) -> CGFloat {
        let expanded = expandedPlayerHeight(bounds: bounds)
        let minimum = minimumPlayerHeight(forWidth: bounds.width)
        let target = max(minimum, min(expanded, expanded - offset))
        if target - minimum <= 0.5 { return minimum }
        if expanded - target <= 0.5 { return expanded }
        return target
    }
    private func setInteractiveScrollOffset(
        _ offset: CGFloat, for tab: VideoDetailContentTab, updatesLayout: Bool = true
    ) {
        let normalizedOffset = max(0, offset)
        interactiveScrollOffsets[tab] = normalizedOffset
        guard abs(interactiveScrollOffset - normalizedOffset) > 0.5 else { return }
        if updatesLayout { objectWillChange.send() }
        interactiveScrollOffset = normalizedOffset
    }
    func updatePlaybackActivityForTesting(_ isActive: Bool) { updatePlaybackActivity(isActive) }
    private func updatePlaybackActivity(_ isActive: Bool) {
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
            if isCompact {
                let maxExpanded =
                    compactStageBoundsSize.width > 0
                    ? expandedPlayerHeight(bounds: compactStageBoundsSize) : playerFrame.height
                if playerFrame.height > 0 {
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

/// Keep recovery reachable before a surface exists and while the last video's surface is retained.
@MainActor private struct PortraitFeedRecoveryOverlay: View {
    @ObservedObject var store: VideoDetailPlayerPlaceholderRenderStore
    @ObservedObject var session: PortraitFeedSession
    let viewModel: VideoDetailViewModel
    let collapse: () -> Void
    @State private var retrying = false

    private var failure: String? {
        if let message = store.failedMessage { return message }
        guard store.selectedPlayVariant == nil else { return nil }
        if case .failed(let message) = store.playURLState { return message }
        return nil
    }

    var body: some View {
        if let failure, session.isPresentationActive {
            VStack(spacing: 16) {
                Label("视频加载失败", systemImage: "exclamationmark.triangle")
                    .font(.headline)
                Text(failure).font(.footnote).lineLimit(4).multilineTextAlignment(.center)
                HStack(spacing: 16) {
                    Button(retrying ? "重试中…" : "重试") {
                        guard !retrying else { return }
                        retrying = true
                        let bvid = viewModel.detail.bvid
                        Task { @MainActor in
                            defer { retrying = false }
                            guard session.isPresentationActive, viewModel.detail.bvid == bvid else { return }
                            await viewModel.retryPortraitFeedPlayback()
                        }
                    }.disabled(retrying).accessibilityIdentifier("video.portrait.retry")
                    if session.neighbor(.next) != nil {
                        Button("下一条") { session.pageWithoutPlayer(.next) }
                            .accessibilityIdentifier("video.portrait.skip")
                    }
                }.buttonStyle(.bordered)
                Button("收起到视频详情", action: collapse)
                    .accessibilityIdentifier("video.portrait.collapseAfterFailure")
            }
            .foregroundStyle(.white).tint(.white).padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.black)
        }
    }
}

@MainActor private struct VideoDetailInteractivePlayerLayer: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.appContentColorScheme) private var appContentColorScheme
    @Environment(\.colorScheme) private var inheritedColorScheme
    @ObservedObject var model: VideoDetailSwiftUIContainerModel
    @ObservedObject var rotationCoordinator: PlaybackRotationCoordinator
    let viewModel: VideoDetailViewModel
    let size: CGSize
    let safeAreaTop, safeAreaBottom, safeAreaLeading, safeAreaTrailing: CGFloat
    let dependencies: AppDependencies
    let runtimeSettings: VideoDetailRuntimeSettingsStore
    let onShowMoreControls: (@escaping () -> Void) -> Void
    let onDismissMoreControls: () -> Void
    let onRequestFullscreen: () -> Void
    let onExitFullscreen: () -> Void
    let onToggleDanmaku: () -> Void
    let onShowDanmakuSettings: () -> Void
    var onOpenDanmakuComposer: () -> Void = {}
    var body: some View {
        let layout = model.layout(
            in: size, safeAreaTop: safeAreaTop, safeAreaBottom: safeAreaBottom, safeAreaLeading: safeAreaLeading,
            safeAreaTrailing: safeAreaTrailing, horizontalSizeClass: horizontalSizeClass,
            rotationCoordinator: rotationCoordinator)
        let suppressesRotationAnimation = rotationCoordinator.isTransitioning || layout.usesFullscreenLayout
        let isMiniPlayerTransferred = model.isTransferredToSystemMiniPlayer || viewModel.didTransferToSystemMiniPlayer
        let isCompactInlineSurface =
            layout.adaptiveMode == .compactStacked && !layout.usesFullscreenLayout
            && model.surfacePlayerViewModel != nil && !isMiniPlayerTransferred
        ZStack(alignment: .topLeading) {
            if !isCompactInlineSurface {
                Color.black.frame(width: layout.playerStageFrame.width, height: layout.playerStageFrame.height)
                    .position(x: layout.playerStageFrame.midX, y: layout.playerStageFrame.midY).allowsHitTesting(false)
                    .disablingRotationTransaction(suppressesRotationAnimation).zIndex(1)
            }
            if let playerViewModel = model.surfacePlayerViewModel, !isMiniPlayerTransferred {
                let pageColorScheme = appContentColorScheme ?? inheritedColorScheme
                VideoDetailShellSurfaceRepresentable(
                    playerViewModel: playerViewModel, detailViewModel: viewModel, dependencies: dependencies,
                    runtimeSettings: runtimeSettings, rotationCoordinator: rotationCoordinator,
                    videoAspectRatio: model.videoAspectRatio,
                    danmakuCanvasSize: (layout.usesFullscreenLayout || model.isFullscreenStageActive
                        || rotationCoordinator.isInPlaceFullscreen) ? nil : layout.danmakuCanvasSize,
                    isBareSurfaceTransitionActive: model.isBareSurfaceTransitionActive,
                    retainsChromeDuringBareSurfaceTransition: model.retainsChromeDuringBareSurfaceTransition,
                    isCollapsedChromeActive: false, pageColorScheme: pageColorScheme,
                    sheetDriver: layout.adaptiveMode == .compactStacked && !layout.usesFullscreenLayout
                        ? model.contentState.sheetDriver : nil,
                    onSurfaceHostChanged: { [weak model] host in
                        model?.activeSurfaceHost = host
                        host?.onSurfaceHostDismantled = { [weak model] in
                            if let host {
                                model?.onActiveSurfaceHostDismantled?(host)
                            }
                            if model?.activeSurfaceHost === host {
                                model?.activeSurfaceHost = nil
                            }
                        }
                    },
                    onShowMoreControls: onShowMoreControls,
                    onDismissMoreControls: onDismissMoreControls, onRequestFullscreen: onRequestFullscreen,
                    onExitFullscreen: onExitFullscreen, onToggleDanmaku: onToggleDanmaku,
                    onShowDanmakuSettings: onShowDanmakuSettings, onOpenDanmakuComposer: onOpenDanmakuComposer
                ).environment(\.colorScheme, .dark).frame(
                    width: layout.playerFrame.width, height: layout.playerFrame.height
                ).position(x: layout.playerFrame.midX, y: layout.playerFrame.midY).disablingRotationTransaction(
                    suppressesRotationAnimation
                ).zIndex(2)
            } else if isMiniPlayerTransferred {
                ZStack {
                    Color.black
                    if let snapshot = viewModel.playbackTransitionSnapshot {
                        Image(uiImage: snapshot.image).resizable().aspectRatio(contentMode: .fit)
                    }
                }.clipped().frame(width: layout.playerFrame.width, height: layout.playerFrame.height).position(
                    x: layout.playerFrame.midX, y: layout.playerFrame.midY
                ).allowsHitTesting(false).disablingRotationTransaction(suppressesRotationAnimation).zIndex(2)
            } else {
                Group {
                    if let episodeID = viewModel.detail.pgcEpisodeID {
                        VideoDetailPgcResolutionPlaceholder(
                            store: viewModel.playbackRenderStore.placeholderStore, episodeID: episodeID,
                            retry: { await viewModel.load() })
                    } else {
                        PlayerLoadingPlaceholder(
                            progress: 0.08, message: "加载视频信息", isFinishing: false, showsProgress: false
                        ).allowsHitTesting(false)
                    }
                }.frame(width: layout.playerFrame.width, height: layout.playerFrame.height).position(
                    x: layout.playerFrame.midX, y: layout.playerFrame.midY
                ).disablingRotationTransaction(suppressesRotationAnimation).zIndex(2)
            }
            if let session = viewModel.portraitFeed, viewModel.isPortraitFeedPresentationActive,
                !isMiniPlayerTransferred, !rotationCoordinator.layoutLandscape
            {
                PortraitFeedRecoveryOverlay(
                    store: viewModel.playbackRenderStore.placeholderStore, session: session,
                    viewModel: viewModel, collapse: onExitFullscreen
                ).frame(width: layout.playerFrame.width, height: layout.playerFrame.height)
                    .position(x: layout.playerFrame.midX, y: layout.playerFrame.midY).zIndex(3)
            }
        }.frame(width: size.width, height: size.height, alignment: .topLeading).onChange(of: layout, initial: true) {
            _, newLayout in
            guard newLayout.contentFrame.height > 0 || newLayout.playerFrame.height > 0 else { return }
            let expectedFullscreen = newLayout.usesFullscreenLayout || model.isFullscreenStageActive
            let expectedPortraitFeedSheet =
                viewModel.isPortraitFeedPresentationActive && !model.isFullscreenStageActive && size.height > size.width
            guard
                newLayout.playerFrame != model.playerFrame || newLayout.contentTopInset != model.contentState.topInset
                    || newLayout.contentFrame != model.splitContentFrame
                    || (newLayout.adaptiveMode == .twoColumnSplit) != model.isTwoColumnSplitActive
                    || model.videoSheetContext.usesFullscreenLayout != expectedFullscreen
                    || model.videoSheetContext.isPortraitFeedPresentationActive != expectedPortraitFeedSheet
                    || model.videoSheetContext.playerBottomY <= 0
            else { return }
            model.scheduleLayoutSynchronization(newLayout)
        }.onChange(of: model.isFullscreenStageActive) { _, _ in
            guard layout.contentFrame.height > 0 || layout.playerFrame.height > 0 else { return }
            model.scheduleLayoutSynchronization(layout)
        }
    }
}

@MainActor struct VideoDetailSwiftUIContainer: View {
    @Environment(\.displayScale) private var displayScale
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.appContentColorScheme) private var appContentColorScheme
    @Environment(\.colorScheme) private var inheritedColorScheme
    @Environment(\.appThemeTintColor) private var appTintColor
    let viewModel: VideoDetailViewModel
    @ObservedObject var model: VideoDetailSwiftUIContainerModel
    @ObservedObject var runtimeSettings: VideoDetailRuntimeSettingsStore
    @ObservedObject var rotationCoordinator: PlaybackRotationCoordinator
    @Binding var selectedContentTab: VideoDetailContentTab
    @Binding var sheetRoute: VideoDetailSheetRoute?
    let splitColumnOverlay: VideoDetailSplitColumnOverlayController
    let submitReply: (DynamicCommentComposerTarget, String, [DynamicCommentImage]?) async throws -> Void
    let dependencies: AppDependencies
    let onShowNetworkDiagnostics: () -> Void
    let onShowFavoriteFolders: () -> Void
    let onShowCoinPicker: () -> Void
    let onOpenCommentComposer: (Comment?) -> Void
    let onReply: (Comment) -> Void
    var onReplyInThread: ((Comment, Comment) -> Void)? = nil
    let openVideoOwnerRoute: ((VideoOwner) -> Void)?
    let onShowMoreControls: (@escaping () -> Void) -> Void
    let onDismissMoreControls: () -> Void
    let onRequestFullscreen: () -> Void
    let onExitFullscreen: () -> Void
    let onToggleDanmaku: () -> Void
    let onShowDanmakuSettings: () -> Void
    var onOpenDanmakuComposer: () -> Void = {}
    let onNavigateBack: () -> Void
    var body: some View {
        let effectivePageColorScheme = model.pageColorScheme ?? appContentColorScheme ?? inheritedColorScheme
        GeometryReader { proxy in
            let layout = model.layout(
                in: proxy.size, safeAreaTop: model.rootSafeAreaInsets.top,
                safeAreaBottom: model.rootSafeAreaInsets.bottom, safeAreaLeading: model.rootSafeAreaInsets.left,
                safeAreaTrailing: model.rootSafeAreaInsets.right, horizontalSizeClass: horizontalSizeClass,
                rotationCoordinator: rotationCoordinator)
            let isCompactStacked = layout.adaptiveMode == .compactStacked && !layout.usesFullscreenLayout
            let isTwoColumnSplit = layout.adaptiveMode == .twoColumnSplit && !layout.usesFullscreenLayout
            let contentHorizontalInset = AdaptiveLayoutPolicy.horizontalInset(
                for: layout.contentFrame.width, horizontalSizeClass: horizontalSizeClass,
                containerHeight: layout.contentFrame.height, adaptiveEnabled: true)
            let commentsTrailingInset = AdaptiveLayoutPolicy.videoDetailCommentsTrailingInset(
                for: UIApplication.shared.playbackDetailForegroundKeyWindow, baseInset: contentHorizontalInset,
                containerSize: proxy.size, userInterfaceIdiom: UIDevice.current.userInterfaceIdiom,
                adaptiveMode: layout.adaptiveMode, barAxis: runtimeSettings.duoBarAxis)
            let detailHorizontalInset = AdaptiveLayoutPolicy.horizontalInset(
                for: layout.detailContentFrame.width, horizontalSizeClass: horizontalSizeClass,
                containerHeight: layout.detailContentFrame.height, adaptiveEnabled: true)
            let stageBounds = CGSize(width: layout.contentFrame.width, height: proxy.size.height)
            let compactTopExtension = isCompactStacked ? max(model.rootSafeAreaInsets.top, 0) : 0
            let contentHostHeight = layout.contentFrame.height + compactTopExtension
            let contentHostMidY = (layout.contentFrame.minY - compactTopExtension) + contentHostHeight / 2
            let _ = model.usesVerticalRailInTwoColumnSplit
            let usesVerticalRailInSplit = AdaptiveLayoutPolicy.usesVerticalRailForTwoColumnVideoDetail(
                for: UIApplication.shared.playbackDetailForegroundKeyWindow, containerSize: proxy.size,
                userInterfaceIdiom: UIDevice.current.userInterfaceIdiom,
                barAxis: dependencies.libraryStore.duoBarAxis)
            let splitBottomSafeArea: CGFloat = {
                if !usesVerticalRailInSplit,
                    let windowBottom = UIApplication.shared.playbackDetailForegroundKeyWindow?.safeAreaInsets.bottom
                {
                    return max(windowBottom, 0)
                }
                return max(model.rootSafeAreaInsets.bottom, 0)
            }()
            let skipsHiddenDetailChrome =
                viewModel.isPortraitFeedPresentationActive
                && viewModel.portraitFeed?.allowsVerticalPaging == true
                && layout.usesFullscreenLayout
            ZStack(alignment: .topLeading) {
                if isTwoColumnSplit {
                    VideoDetailSplitDetailPane(
                        dependencies: dependencies, viewModel: viewModel, updateGate: model.contentUpdateGate,
                        runtimeSettings: runtimeSettings, state: model.contentState,
                        layoutWidth: layout.detailContentFrame.width, standardHorizontalInset: detailHorizontalInset,
                        bottomInset: max(model.rootSafeAreaInsets.bottom, 16),
                        onShowNetworkDiagnostics: onShowNetworkDiagnostics,
                        onShowFavoriteFolders: onShowFavoriteFolders, onShowCoinPicker: onShowCoinPicker,
                        openVideoOwnerRoute: openVideoOwnerRoute,
                        onOpenDanmakuComposer: VideoDetailSplitCommentsChromePolicy
                            .showsDanmakuInSplitDetailActionStrip(usesVerticalRail: usesVerticalRailInSplit)
                            ? onOpenDanmakuComposer : nil
                    ).frame(width: layout.detailContentFrame.width, height: layout.detailContentFrame.height)
                        .position(x: layout.detailContentFrame.midX, y: layout.detailContentFrame.midY)
                        .disablingRotationTransaction(rotationCoordinator.isTransitioning || layout.usesFullscreenLayout)
                        .zIndex(1)
                    VideoDetailSplitCommentsPane(
                        viewModel: viewModel, state: model.contentState,
                        standardHorizontalInset: contentHorizontalInset,
                        topSafeArea: max(model.rootSafeAreaInsets.top, 0),
                        bottomInset: VideoDetailSplitCommentsChromePolicy.commentsBottomInset(
                            bottomSafeArea: splitBottomSafeArea,
                            usesVerticalRail: usesVerticalRailInSplit),
                        onOpenCommentComposer: onOpenCommentComposer, onReply: onReply,
                        onReplyInThread: onReplyInThread, openVideoOwnerRoute: openVideoOwnerRoute
                    ).frame(width: layout.contentFrame.width, height: layout.contentFrame.height)
                        .position(x: layout.contentFrame.midX, y: layout.contentFrame.midY)
                        .disablingRotationTransaction(rotationCoordinator.isTransitioning || layout.usesFullscreenLayout)
                        .zIndex(1)
                    let hairlineWidth = 1 / max(displayScale, 1)
                    Rectangle()
                        .fill(Color(uiColor: .separator))
                        .frame(width: hairlineWidth, height: proxy.size.height)
                        .position(x: layout.contentFrame.minX, y: proxy.size.height / 2)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        .zIndex(3)
                    let splitTopSafeArea = max(model.rootSafeAreaInsets.top, 0)
                    if splitTopSafeArea > 0.5 {
                        Color.black
                            .frame(width: proxy.size.width, height: splitTopSafeArea)
                            .position(x: proxy.size.width / 2, y: splitTopSafeArea / 2)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                            .zIndex(3.1)
                    }
                } else if !skipsHiddenDetailChrome {
                    VideoDetailShellContentView(
                        viewModel: viewModel, updateGate: model.contentUpdateGate, runtimeSettings: runtimeSettings,
                        state: model.contentState, layoutWidth: layout.contentFrame.width,
                        placesTopInsetInScrollContent: true, standardHorizontalInset: contentHorizontalInset,
                        commentsTrailingInset: commentsTrailingInset,
                        interactiveMinimumPlayerHeight: model.interactiveScrollContentMinimumPlayerHeight(
                            forWidth: layout.contentFrame.width),
                        selectedContentTab: $selectedContentTab, onShowNetworkDiagnostics: onShowNetworkDiagnostics,
                        onShowFavoriteFolders: onShowFavoriteFolders, onShowCoinPicker: onShowCoinPicker,
                        onOpenCommentComposer: onOpenCommentComposer, onReply: onReply,
                        onReplyInThread: onReplyInThread, openVideoOwnerRoute: openVideoOwnerRoute,
                        onSelectedTabChange: { tab in
                            if layout.adaptiveMode == .compactStacked,
                                !model.contentState.sheetDriver.configuration.isCompactStacked
                            {
                                model.prepareInteractiveTabChange(to: tab, bounds: stageBounds)
                            }
                            DispatchQueue.main.async {
                                model.handleSelectedTabChange(
                                    tab, bounds: stageBounds, rotationCoordinator: rotationCoordinator)
                            }
                        },
                        onSelectionWillChange: { tab in
                            guard layout.adaptiveMode == .compactStacked,
                                !model.contentState.sheetDriver.configuration.isCompactStacked
                            else { return }
                            model.prepareInteractiveTabChange(to: tab, bounds: stageBounds)
                        },
                        onScrollOffsetChange: { tab, offset in
                            guard layout.adaptiveMode == .compactStacked else { return }
                            model.recordContentScrollOffset(
                                tab: tab, offset: offset, selectedTab: selectedContentTab, bounds: stageBounds)
                        },
                        onScrollPhaseChange: { tab, phase in
                            guard layout.adaptiveMode == .compactStacked else { return }
                            model.handleInteractiveScrollPhase(tab: tab, phase: phase, selectedTab: selectedContentTab)
                        }
                    ).frame(width: layout.contentFrame.width, height: contentHostHeight).position(
                        x: layout.contentFrame.midX, y: contentHostMidY
                    ).opacity(layout.usesFullscreenLayout ? 0 : 1).allowsHitTesting(
                        !layout.usesFullscreenLayout && !model.contentState.suppressesInteractiveContentActions
                    ).disablingRotationTransaction(rotationCoordinator.isTransitioning || layout.usesFullscreenLayout)
                        .zIndex(1)
                }
                VideoDetailInteractivePlayerLayer(
                    model: model, rotationCoordinator: rotationCoordinator, viewModel: viewModel, size: proxy.size,
                    safeAreaTop: model.rootSafeAreaInsets.top, safeAreaBottom: model.rootSafeAreaInsets.bottom,
                    safeAreaLeading: model.rootSafeAreaInsets.left, safeAreaTrailing: model.rootSafeAreaInsets.right,
                    dependencies: dependencies, runtimeSettings: runtimeSettings,
                    onShowMoreControls: onShowMoreControls, onDismissMoreControls: onDismissMoreControls,
                    onRequestFullscreen: onRequestFullscreen, onExitFullscreen: onExitFullscreen,
                    onToggleDanmaku: onToggleDanmaku, onShowDanmakuSettings: onShowDanmakuSettings,
                    onOpenDanmakuComposer: onOpenDanmakuComposer
                ).zIndex(2)
                if isCompactStacked, !skipsHiddenDetailChrome {
                    let topSafeArea = max(model.rootSafeAreaInsets.top, 0)
                    let pageScheme = effectivePageColorScheme
                    if topSafeArea > 0.5 {
                        VideoDetailPausedStatusBarScrimRepresentable(
                            sheetDriver: model.contentState.sheetDriver,
                            pageColorScheme: pageScheme
                        ).frame(width: layout.contentFrame.width, height: topSafeArea).position(
                            x: layout.contentFrame.midX, y: topSafeArea / 2
                        ).allowsHitTesting(false).disablingRotationTransaction(
                            rotationCoordinator.isTransitioning || layout.usesFullscreenLayout
                        ).zIndex(3)
                    }
                    let collapsedBarHeight = topSafeArea + VideoDetailShellLayout.pausedCollapsedBarHeight
                    VideoDetailPausedCollapsedBarRepresentable(
                        sheetDriver: model.contentState.sheetDriver,
                        pageColorScheme: pageScheme,
                        topSafeArea: topSafeArea,
                        titleStore: viewModel.descriptionRenderStore,
                        fallbackTitle: viewModel.detail.title,
                        playbackClock: model.activePlayerViewModel?.playbackClock ?? model.surfacePlayerViewModel?.playbackClock,
                        onResumePlayback: { model.resumePlaybackFromCollapsedHeader() },
                        onExpandPausedPlayer: { model.expandPausedPlayerFromCollapsedHeader() }
                    ).frame(width: layout.contentFrame.width, height: collapsedBarHeight).position(
                        x: layout.contentFrame.midX, y: collapsedBarHeight / 2
                    ).disablingRotationTransaction(
                        rotationCoordinator.isTransitioning || layout.usesFullscreenLayout
                    ).zIndex(3.1)
                }
                if isTwoColumnSplit, !usesVerticalRailInSplit, !model.contentState.hidesBottomToolbar {
                    VideoDetailSplitColumnBottomToolbar(
                        commentsStore: viewModel.commentsRenderStore,
                        navigationHistory: model.navigationHistory,
                        horizontalPadding: contentHorizontalInset,
                        bottomSafeArea: splitBottomSafeArea,
                        columnWidth: layout.contentFrame.width,
                        onNavigateBack: nil,
                        onOpenCommentComposer: { onOpenCommentComposer(nil) },
                        onOpenDanmakuComposer: VideoDetailSplitCommentsChromePolicy
                            .showsDanmakuInSplitCommentsBottomToolbar(usesVerticalRail: usesVerticalRailInSplit)
                            ? onOpenDanmakuComposer : nil
                    ).frame(width: layout.contentFrame.width).frame(
                        width: layout.contentFrame.width, height: layout.contentFrame.height, alignment: .bottom
                    ).position(x: layout.contentFrame.midX, y: layout.contentFrame.midY).zIndex(4)
                }
            }.frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading).onAppear {
                if layout.contentFrame.height > 0 || layout.playerFrame.height > 0 {
                    model.scheduleLayoutSynchronization(layout)
                }
                DispatchQueue.main.async {
                    model.updateCollapsedChrome(bounds: stageBounds)
                }
            }
        }.environment(
            \.appContentColorScheme,
            viewModel.isPortraitFeedPresentationActive ? .dark : effectivePageColorScheme
        )
            .environment(\.videoDetailSplitColumnOverlay, splitColumnOverlay).environment(
            \.appVideoSheetContext, splitColumnOverlay.videoSheetContext
        ).environment(
            \.navigationHistoryContext, model.navigationHistory
        ).environment(
            \.navigationHistoryBackAction,
            model.navigationHistory != nil ? .init(onNavigateBack) : nil
        ).environment(
            \.videoDetailActionButtonStyle, dependencies.libraryStore.videoDetailActionButtonStyle
        ).environment(
            \.showsVideoDetailActionCounts,
            VideoDetailActionStripLayoutPolicy.effectiveShowsActionCounts(
                settingEnabled: runtimeSettings.showsActionCounts,
                userInterfaceIdiom: UIDevice.current.userInterfaceIdiom)
        ).environment(
            \.commentBodyCollapseLineLimit, runtimeSettings.commentBodyCollapseLineLimit
        ).environment(\.commentInlineReplyExpandThreshold, runtimeSettings.commentInlineReplyExpandThreshold)
            .environment(\.bottomScrollEdgeBlurEnabled, runtimeSettings.bottomScrollEdgeBlurEnabled)
    }
}

@MainActor extension View {
    fileprivate func disablingRotationTransaction(_ isDisabled: Bool) -> some View {
        transaction { transaction in if isDisabled { transaction.animation = nil } }
    }
}

@MainActor protocol VideoDetailRotationBridgeDelegate: AnyObject {
    func requestVideoDetailFullscreen()
    func requestVideoDetailExitFullscreen()
    func navigateBackFromVideoDetail()
}

@MainActor final class VideoDetailSwiftUIContainerViewController: UIViewController {
    let viewModel: VideoDetailViewModel
    let contentModel: VideoDetailSwiftUIContainerModel
    let rotationCoordinator: PlaybackRotationCoordinator
    weak var rotationDelegate: (any VideoDetailRotationBridgeDelegate)?
    private let runtimeSettings: VideoDetailRuntimeSettingsStore
    private let dependencies: AppDependencies
    private var selectedContentTab: Binding<VideoDetailContentTab>
    private var lastSelectedContentTab: VideoDetailContentTab
    private var pendingSwipeCommittedTab: VideoDetailContentTab?
    private var sheetRoute: Binding<VideoDetailSheetRoute?>
    private var lastSheetRouteID: UUID?
    private let splitColumnOverlay: VideoDetailSplitColumnOverlayController
    private let submitReply: (DynamicCommentComposerTarget, String, [DynamicCommentImage]?) async throws -> Void
    private let openVideoOwnerRoute: ((VideoOwner) -> Void)?
    private let onShowNetworkDiagnostics: () -> Void
    private let onShowFavoriteFolders: () -> Void
    private let onShowCoinPicker: () -> Void
    private let onOpenCommentComposer: (Comment?) -> Void
    private let onOpenDanmakuComposer: () -> Void
    private let onShowDanmakuSettings: () -> Void
    private let onReply: (Comment) -> Void
    private let onReplyInThread: ((Comment, Comment) -> Void)?
    private let onPresentPlayerMoreControls: (PlayerStateViewModel, @escaping () -> Void) -> Void
    private let onDismissPlayerMoreControls: () -> Void
    private let onToggleDanmaku: () -> Void
    private var onNavigateBack: () -> Void
    private let usesTransparentNavigationBar: Bool
    private let playbackDiagnostics = VideoDetailPlaybackDiagnostics()
    private var cancellables = Set<AnyCancellable>()
    #if DEBUG
        private let rotationDiagnosticsAccessibilityView = UILabel()
        private let playerFrameDiagnosticsAccessibilityView = UIView()
        private let contentCoverDiagnosticsAccessibilityView = UIView()
    #endif
    private lazy var hostingController: UIHostingController<VideoDetailSwiftUIContainer> = {
        UIHostingController(rootView: makeRootView())
    }()
    private lazy var horizontalTabSwipeController: VideoDetailHorizontalTabSwipeController = {
        VideoDetailHorizontalTabSwipeController(
            driver: contentModel.contentState.tabSwipeDriver,
            isEnabled: { [weak self] in
                guard let self else { return false }
                return self.runtimeSettings.swipeTabSwitchEnabled && !self.rotationCoordinator.isAnyFullscreen
                    && !self.contentModel.isTwoColumnSplitActive
                    && !self.hasActiveSplitColumnOverlay
                    && !self.contentModel.contentState.suppressesInteractiveContentActions
                    && !self.contentModel.contentState.contentTapGuard.isSystemBackGestureActive
            }, currentTab: { [weak self] in self?.currentSelectedContentTab ?? .detail },
            defaultContentTab: { [weak self] in self?.runtimeSettings.defaultContentTab ?? .detail },
            playerFrame: { [weak self] in self?.contentModel.visiblePlayerFrame ?? .zero },
            contentFrame: { [weak self] in self?.contentModel.contentFrame ?? .zero },
            onPrepareTargetScrollOffset: { [weak self] targetTab in
                self?.contentModel.prepareInteractiveSwipeTargetOffset(to: targetTab)
            }, onCommitTab: { [weak self] targetTab in self?.commitHorizontalTabSwipe(to: targetTab) })
    }()
    private lazy var splitSheetContainer: VideoDetailSplitColumnSheetContainerController = {
        VideoDetailSplitColumnSheetContainerController(
            overlay: splitColumnOverlay, viewModel: viewModel, dependencies: dependencies, submitReply: submitReply,
            onDismissCommentThreadRoute: { [weak self] in
                guard let self else { return }
                if case .commentThread = self.sheetRoute.wrappedValue { self.sheetRoute.wrappedValue = nil }
            })
    }()
    init(
        initialVideo: VideoItem, viewModel: VideoDetailViewModel, runtimeSettings: VideoDetailRuntimeSettingsStore,
        dependencies: AppDependencies, rotationCoordinator: PlaybackRotationCoordinator,
        openVideoOwnerRoute: ((VideoOwner) -> Void)?, selectedContentTab: Binding<VideoDetailContentTab>,
        sheetRoute: Binding<VideoDetailSheetRoute?> = .constant(nil),
        splitColumnOverlay: VideoDetailSplitColumnOverlayController = VideoDetailSplitColumnOverlayController(),
        submitReply: @escaping (DynamicCommentComposerTarget, String, [DynamicCommentImage]?) async throws -> Void = {
            _, _, _ in
        }, onShowNetworkDiagnostics: @escaping () -> Void, onShowFavoriteFolders: @escaping () -> Void,
        onShowCoinPicker: @escaping () -> Void, onOpenCommentComposer: @escaping (Comment?) -> Void,
        onOpenDanmakuComposer: @escaping () -> Void = {}, onShowDanmakuSettings: @escaping () -> Void,
        onPresentPlayerMoreControls: @escaping (PlayerStateViewModel, @escaping () -> Void) -> Void,
        onDismissPlayerMoreControls: @escaping () -> Void, onReply: @escaping (Comment) -> Void,
        onReplyInThread: ((Comment, Comment) -> Void)? = nil, onToggleDanmaku: @escaping () -> Void,
        onInlineOverlayBottomToolbarHiddenChange: @escaping (Bool) -> Void = { _ in },
        onStatusBarCoveredBySheetChange: @escaping (Bool) -> Void = { _ in },
        onPausedCollapsedToolbarVisibilityChange: @escaping (Bool) -> Void = { _ in },
        usesTransparentNavigationBar: Bool, onNavigateBack: @escaping () -> Void
    ) {
        self.viewModel = viewModel
        self.runtimeSettings = runtimeSettings
        self.dependencies = dependencies
        self.selectedContentTab = selectedContentTab
        self.lastSelectedContentTab = selectedContentTab.wrappedValue
        self.sheetRoute = sheetRoute
        self.lastSheetRouteID = sheetRoute.wrappedValue?.id
        self.splitColumnOverlay = splitColumnOverlay
        self.submitReply = submitReply
        self.openVideoOwnerRoute = openVideoOwnerRoute
        self.onShowNetworkDiagnostics = onShowNetworkDiagnostics
        self.onShowFavoriteFolders = onShowFavoriteFolders
        self.onShowCoinPicker = onShowCoinPicker
        self.onOpenCommentComposer = onOpenCommentComposer
        self.onOpenDanmakuComposer = onOpenDanmakuComposer
        self.onShowDanmakuSettings = onShowDanmakuSettings
        self.onPresentPlayerMoreControls = onPresentPlayerMoreControls
        self.onDismissPlayerMoreControls = onDismissPlayerMoreControls
        self.onReply = onReply
        self.onReplyInThread = onReplyInThread
        self.onToggleDanmaku = onToggleDanmaku
        self.onNavigateBack = onNavigateBack
        self.usesTransparentNavigationBar = usesTransparentNavigationBar
        self.rotationCoordinator = rotationCoordinator
        contentModel = VideoDetailSwiftUIContainerModel(
            viewModel: viewModel, initialVideo: initialVideo, runtimeSettings: runtimeSettings,
            rotationCoordinator: rotationCoordinator, initialContentTab: selectedContentTab.wrappedValue)
        contentModel.onInlineOverlayBottomToolbarHiddenChange = onInlineOverlayBottomToolbarHiddenChange
        contentModel.onStatusBarCoveredBySheetChange = onStatusBarCoveredBySheetChange
        contentModel.onPausedCollapsedToolbarVisibilityChange = onPausedCollapsedToolbarVisibilityChange
        super.init(nibName: nil, bundle: nil)
    }
    @available(*, unavailable) required init?(coder _: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        addChild(hostingController)
        if let pageScheme = contentModel.pageColorScheme {
            hostingController.overrideUserInterfaceStyle = pageScheme == .dark ? .dark : .light
        }
        hostingController.safeAreaRegions = []
        hostingController.view.backgroundColor = .clear
        hostingController.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(hostingController.view)
        NSLayoutConstraint.activate([
            hostingController.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hostingController.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            hostingController.view.topAnchor.constraint(equalTo: view.topAnchor),
            hostingController.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        hostingController.didMove(toParent: self)
        addChild(splitSheetContainer)
        splitSheetContainer.view.frame = contentModel.splitContentFrame
        splitSheetContainer.view.isHidden = !contentModel.isTwoColumnSplitActive
        splitSheetContainer.onOverlayVisibilityChange = { [weak self] isVisible in
            self?.contentModel.setHasActiveInlineOverlay(isVisible)
        }
        view.addSubview(splitSheetContainer.view)
        splitSheetContainer.didMove(toParent: self)
        splitColumnOverlay.updateStackedBelowPlayerSheetMaxHeight(contentModel.stackedBelowPlayerSheetMaxHeight)
        if contentModel.videoSheetContext.playerBottomY > 0 {
            splitColumnOverlay.updateVideoSheetContext(contentModel.videoSheetContext)
        }
        contentModel.onSplitContentGeometryChange = {
            [weak self] frame, isSplitActive, heightFraction, stackedMaxHeight, sheetContext in
            guard let self else { return }
            self.splitColumnOverlay.updateStackedBelowPlayerSheetMaxHeight(stackedMaxHeight)
            self.splitColumnOverlay.updateVideoSheetContext(sheetContext)
            self.splitSheetContainer.updateGeometry(
                frame: frame, isSplitActive: isSplitActive, sheetHeightFraction: heightFraction)
        }
        syncSplitSheetCommentThread()
        horizontalTabSwipeController.attach(to: view)
        runtimeSettings.$snapshot.map(\.swipeTabSwitchEnabled).removeDuplicates().receive(on: RunLoop.main).sink {
            [weak self] isEnabled in
            guard !isEnabled else { return }
            self?.horizontalTabSwipeController.cancelActiveTransition()
        }.store(in: &cancellables)
        runtimeSettings.$snapshot.map(\.defaultContentTab).removeDuplicates().dropFirst().receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.horizontalTabSwipeController.cancelActiveTransition()
            }.store(in: &cancellables)
        #if DEBUG
            func installDiagView(_ target: UIView, id: String, atBack: Bool) {
                target.isAccessibilityElement = true
                target.accessibilityIdentifier = id
                target.alpha = 0.01
                if atBack {
                    target.isUserInteractionEnabled = false
                    view.insertSubview(target, at: 0)
                } else {
                    target.frame = CGRect(x: 0, y: 0, width: 1, height: 1)
                    view.addSubview(target)
                }
            }
            installDiagView(
                rotationDiagnosticsAccessibilityView, id: "ui.videoDetail.rotationDiagnostics", atBack: false)
            installDiagView(playerFrameDiagnosticsAccessibilityView, id: "ui.videoDetail.playerFrame", atBack: true)
            installDiagView(
                contentCoverDiagnosticsAccessibilityView, id: "ui.videoDetail.contentCoverFrame", atBack: true)
            contentModel.playerFrameUpdates.receive(on: RunLoop.main).sink { [weak self] frame in
                guard let self else { return }
                self.playerFrameDiagnosticsAccessibilityView.frame = frame
                self.playerFrameDiagnosticsAccessibilityView.accessibilityValue = "height=\(frame.height)"
            }.store(in: &cancellables)
            contentModel.contentCoverUpdates.receive(on: RunLoop.main).sink { [weak self] update in
                guard let self else { return }
                self.contentCoverDiagnosticsAccessibilityView.frame = update.frame
                self.contentCoverDiagnosticsAccessibilityView.accessibilityValue =
                    "coverOffset=\(Int(update.coverOffset.rounded())) visibleTopY=\(Int(update.visibleTopY.rounded()))"
            }.store(in: &cancellables)
        #endif
        contentModel.$activePlayerViewModel.receive(on: RunLoop.main).sink { [weak self] player in
            self?.playbackDiagnostics.observe(player: player)
        }.store(in: &cancellables)
        playbackDiagnostics.begin(metricsID: viewModel.detail.bvid, title: viewModel.detail.title)
        Task { await viewModel.load() }
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        scheduleRootSafeAreaInsetsSyncIfNeeded()
        seedInitialVideoSheetContextIfNeeded()
    }
    private func seedInitialVideoSheetContextIfNeeded() {
        guard contentModel.videoSheetContext.playerBottomY <= 0,
            view.bounds.width > 0, view.bounds.height > 0,
            !rotationCoordinator.layoutLandscape, !rotationCoordinator.isPortraitFullscreen,
            !contentModel.isFullscreenStageActive
        else { return }
        let insets = playerSafeAreaInsets
        let horizontalSizeClass: UserInterfaceSizeClass? =
            traitCollection.horizontalSizeClass == .regular ? .regular : .compact
        let initialLayout = contentModel.layout(
            in: view.bounds.size, safeAreaTop: insets.top, safeAreaBottom: insets.bottom,
            safeAreaLeading: insets.left, safeAreaTrailing: insets.right,
            horizontalSizeClass: horizontalSizeClass, rotationCoordinator: rotationCoordinator)
        guard initialLayout.playerFrame.maxY > 0 else { return }
        contentModel.scheduleLayoutSynchronization(initialLayout)
    }
    private func scheduleRootSafeAreaInsetsSyncIfNeeded() {
        let insets = playerSafeAreaInsets
        let isPortraitContainer = isPortraitContainerBounds
        guard shouldConsiderSafeAreaInsetsUpdate(insets, isPortraitContainer: isPortraitContainer) else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.playerSafeAreaInsets == insets else { return }
            self.contentModel.applySafeAreaInsetsIfAppropriate(
                insets, isPortraitContainer: self.isPortraitContainerBounds)
        }
    }
    private func syncRootSafeAreaInsetsImmediatelyIfNeeded() {
        guard view.window != nil, !rotationCoordinator.layoutLandscape, !rotationCoordinator.isPortraitFullscreen,
            !rotationCoordinator.isTransitioning, isPortraitContainerBounds
        else {
            view.setNeedsLayout()
            return
        }
        view.setNeedsLayout()
        view.layoutIfNeeded()
        contentModel.applySafeAreaInsetsIfAppropriate(
            playerSafeAreaInsets, isPortraitContainer: isPortraitContainerBounds)
    }
    private var isPortraitContainerBounds: Bool {
        guard view.bounds.width > 0 else { return false }
        if view.bounds.height >= view.bounds.width { return true }
        return AdaptiveLayoutPolicy.treatsLandscapeRotationAsSplitDetail(
            containerSize: view.bounds.size, traitCollection: traitCollection, adaptiveEnabled: true)
    }
    private func shouldConsiderSafeAreaInsetsUpdate(_ insets: UIEdgeInsets, isPortraitContainer: Bool) -> Bool {
        guard contentModel.canApplySafeAreaInsets(insets, isPortraitContainer: isPortraitContainer) else {
            return false
        }
        return contentModel.rootSafeAreaInsets != insets || contentModel.contentState.bottomInset != insets.bottom
    }
    private var playerSafeAreaInsets: UIEdgeInsets {
        view.playbackSafeAreaInsets(
            underTransparentNavigationBar: usesTransparentNavigationBar || contentModel.isPausedCollapsedToolbarVisible
                || contentModel.contentState.sheetDriver.configuration.isPausedCoverMode
                || contentModel.contentState.sheetDriver.isActivelyTransitioning)
    }
    var activePlayerViewModel: PlayerStateViewModel? { contentModel.activePlayerViewModel }
    var playerFrame: CGRect { contentModel.playerFrame }
    var currentSelectedContentTab: VideoDetailContentTab {
        contentModel.contentState.tabSwipeDriver.effectiveSelectedTab(fallback: selectedContentTab.wrappedValue)
    }
    func finalizeActiveTabSwipeIfNeeded() {
        contentModel.contentState.tabSwipeDriver.finalizeActiveAnimatorImmediatelyIfNeeded()
    }
    var isSwipeTabSwitchEnabled: Bool { runtimeSettings.swipeTabSwitchEnabled }
    var defaultContentTab: VideoDetailContentTab { runtimeSettings.defaultContentTab }
    var isTwoColumnSplitActive: Bool { contentModel.isTwoColumnSplitActive }
    var isPortraitVideo: Bool { contentModel.videoAspectRatio < 0.9 }
    func setSecondaryContentMounted(_ mounted: Bool) { contentModel.setSecondaryContentMounted(mounted) }
    func setBackgroundRenderFreezeActive(_ active: Bool) { contentModel.setBackgroundRenderFreezeActive(active) }
    func beginSystemRotation(toLandscape: Bool) {
        horizontalTabSwipeController.cancelActiveTransition()
        contentModel.beginSystemRotation(toLandscape: toLandscape)
    }
    func finishSystemRotation() {
        contentModel.finishSystemRotation()
        syncRootSafeAreaInsetsImmediatelyIfNeeded()
    }
    func recoverStableLayout() {
        contentModel.recoverStableLayout()
        syncRootSafeAreaInsetsImmediatelyIfNeeded()
    }
    func prepareForInPlaceFullscreenPortraitExit() { contentModel.prepareForInPlaceFullscreenPortraitExit() }
    func dismissPlayerMoreControls() { onDismissPlayerMoreControls() }
    func presentPlayerMoreControls(onDismiss: @escaping () -> Void) {
        guard let player = activePlayerViewModel else {
            onDismiss()
            return
        }
        splitColumnOverlay.flushPendingVideoSheetContextIfNeeded()
        onPresentPlayerMoreControls(player, onDismiss)
    }
    func updateNavigateBackAction(_ action: @escaping () -> Void) { onNavigateBack = action }
    func updatePageColorScheme(_ colorScheme: ColorScheme) {
        let effectiveStyle: UIUserInterfaceStyle =
            viewModel.isPortraitFeedPresentationActive ? .dark : (colorScheme == .dark ? .dark : .light)
        if isViewLoaded, hostingController.overrideUserInterfaceStyle != effectiveStyle {
            hostingController.overrideUserInterfaceStyle = effectiveStyle
        }
        contentModel.contentState.sheetDriver.setPageColorScheme(colorScheme)
        guard contentModel.pageColorScheme != colorScheme else { return }
        if isViewLoaded {
            DispatchQueue.main.async { [weak self] in
                self?.contentModel.updatePageColorScheme(colorScheme)
            }
        } else {
            contentModel.updatePageColorScheme(colorScheme)
        }
    }
    var hasActiveSplitColumnOverlay: Bool {
        splitSheetContainer.hasVisibleOverlay || splitColumnOverlay.hasActiveOverlay
    }
    func navigateBack() { onNavigateBack() }
    func markSystemBackGestureShouldBegin() {
        contentModel.contentState.contentTapGuard.markSystemBackGestureShouldBegin()
    }
    func setSystemBackGestureActive(_ active: Bool) {
        contentModel.contentState.contentTapGuard.setSystemBackGestureActive(active)
    }
    func resetSystemBackGestureSuppression() { contentModel.contentState.contentTapGuard.reset() }
    func markRotationStarted(toLandscape: Bool) { playbackDiagnostics.markRotationStarted(toLandscape: toLandscape) }
    func markSystemTransitionEnded() { playbackDiagnostics.markSystemTransitionEnded() }
    func markRotationFinished(toLandscape: Bool, actualOrientation: String?) {
        playbackDiagnostics.markRotationFinished(toLandscape: toLandscape, actualOrientation: actualOrientation)
        publishLatestRotationDiagnostic()
    }
    func markRotationRecovered(reason: String) {
        playbackDiagnostics.markRotationRecovered(reason: reason)
        publishLatestRotationDiagnostic()
    }
    func markPageDisappeared() {
        playbackDiagnostics.markPageDisappeared()
        publishLatestRotationDiagnostic()
    }
    func prepareForDismantle() {
        horizontalTabSwipeController.cancelActiveTransition()
        onDismissPlayerMoreControls()
        contentModel.setBackgroundRenderFreezeActive(false)
        playbackDiagnostics.markPageDisappeared()
        publishLatestRotationDiagnostic()
    }
    private func commitHorizontalTabSwipe(to targetTab: VideoDetailContentTab) {
        guard selectedContentTab.wrappedValue != targetTab else { return }
        pendingSwipeCommittedTab = targetTab
        selectedContentTab.wrappedValue = targetTab
    }
    func updateSelectedContentTab(_ binding: Binding<VideoDetailContentTab>) {
        let selection = binding.wrappedValue
        selectedContentTab = binding
        guard selection != lastSelectedContentTab else { return }
        let isSwipeSync = pendingSwipeCommittedTab == selection
        pendingSwipeCommittedTab = nil
        lastSelectedContentTab = selection
        if !isSwipeSync, contentModel.contentState.tabSwipeDriver.isTransitionActive {
            horizontalTabSwipeController.cancelActiveTransition()
        }
        contentModel.contentState.tabSwipeDriver.syncSteadyStateVisibility(selectedTab: selection)
        hostingController.rootView = makeRootView()
    }
    func updateSheetRoute(_ binding: Binding<VideoDetailSheetRoute?>) {
        let nextID = binding.wrappedValue?.id
        sheetRoute = binding
        guard nextID != lastSheetRouteID else { return }
        lastSheetRouteID = nextID
        syncSplitSheetCommentThread()
    }
    private func syncSplitSheetCommentThread() {
        if case .commentThread(let presentation) = sheetRoute.wrappedValue {
            splitSheetContainer.updateCommentThreadPresentation(presentation)
        } else {
            splitSheetContainer.updateCommentThreadPresentation(nil)
        }
    }
    private func makeRootView() -> VideoDetailSwiftUIContainer {
        VideoDetailSwiftUIContainer(
            viewModel: viewModel, model: contentModel, runtimeSettings: runtimeSettings,
            rotationCoordinator: rotationCoordinator, selectedContentTab: selectedContentTab, sheetRoute: sheetRoute,
            splitColumnOverlay: splitColumnOverlay, submitReply: submitReply, dependencies: dependencies,
            onShowNetworkDiagnostics: onShowNetworkDiagnostics, onShowFavoriteFolders: onShowFavoriteFolders,
            onShowCoinPicker: onShowCoinPicker, onOpenCommentComposer: onOpenCommentComposer, onReply: onReply,
            onReplyInThread: onReplyInThread, openVideoOwnerRoute: openVideoOwnerRoute,
            onShowMoreControls: { [weak self] onDismiss in
                self?.presentPlayerMoreControls(onDismiss: onDismiss) ?? onDismiss()
            }, onDismissMoreControls: onDismissPlayerMoreControls,
            onRequestFullscreen: { [weak self] in self?.rotationDelegate?.requestVideoDetailFullscreen() },
            onExitFullscreen: { [weak self] in self?.rotationDelegate?.requestVideoDetailExitFullscreen() },
            onToggleDanmaku: onToggleDanmaku, onShowDanmakuSettings: onShowDanmakuSettings,
            onOpenDanmakuComposer: onOpenDanmakuComposer,
            onNavigateBack: { [weak self] in self?.rotationDelegate?.navigateBackFromVideoDetail() })
    }
    override var keyCommands: [UIKeyCommand]? {
        let specs: [(input: String, title: String, action: Selector)] = [
            (" ", "播放/暂停", #selector(handleKeyboardTogglePlayPause)),
            (UIKeyCommand.inputLeftArrow, "快退 5 秒", #selector(handleKeyboardSeekBackward)),
            (UIKeyCommand.inputRightArrow, "快进 5 秒", #selector(handleKeyboardSeekForward)),
            ("f", "切换全屏", #selector(handleKeyboardToggleFullscreen)),
            ("m", "静音/取消静音", #selector(handleKeyboardToggleMute)),
            ("d", "显示/隐藏弹幕", #selector(handleKeyboardToggleDanmaku)),
        ]
        return specs.map { spec in
            let command = UIKeyCommand(title: spec.title, action: spec.action, input: spec.input)
            command.wantsPriorityOverSystemBehavior = false
            return command
        }
    }
    private func canExecuteHardwareKeyboardShortcut() -> Bool {
        PlayerHardwareKeyboardPolicy.shouldHandleCommand(
            isTextInputActive: Self.isTextInputFirstResponder(in: view.window),
            hasBlockingModal: presentedViewController != nil || hasActiveSplitColumnOverlay)
    }
    private static func isTextInputFirstResponder(in view: UIView?) -> Bool {
        guard let view else { return false }
        if view.isFirstResponder {
            return view is UITextField || view is UITextView || view is UISearchBar || view is UITextInput
        }
        for subview in view.subviews where isTextInputFirstResponder(in: subview) { return true }
        return false
    }
    @objc private func handleKeyboardTogglePlayPause() {
        guard canExecuteHardwareKeyboardShortcut(), let player = viewModel.stablePlayerViewModel else { return }
        if player.isPlaying { player.pause() } else { player.play() }
    }
    @objc private func handleKeyboardSeekBackward() {
        guard canExecuteHardwareKeyboardShortcut(), let player = viewModel.stablePlayerViewModel else { return }
        player.seek(by: -PlayerHardwareKeyboardPolicy.defaultSeekStepSeconds)
    }
    @objc private func handleKeyboardSeekForward() {
        guard canExecuteHardwareKeyboardShortcut(), let player = viewModel.stablePlayerViewModel else { return }
        player.seek(by: PlayerHardwareKeyboardPolicy.defaultSeekStepSeconds)
    }
    @objc private func handleKeyboardToggleFullscreen() {
        guard canExecuteHardwareKeyboardShortcut() else { return }
        if rotationCoordinator.isAnyFullscreen {
            rotationDelegate?.requestVideoDetailExitFullscreen()
        } else {
            rotationDelegate?.requestVideoDetailFullscreen()
        }
    }
    @objc private func handleKeyboardToggleMute() {
        guard canExecuteHardwareKeyboardShortcut(), let player = viewModel.stablePlayerViewModel else { return }
        player.setMuted(!player.isMuted)
    }
    @objc private func handleKeyboardToggleDanmaku() {
        guard canExecuteHardwareKeyboardShortcut() else { return }
        onToggleDanmaku()
    }
    private func publishLatestRotationDiagnostic() {
        #if DEBUG
            guard let record = playbackDiagnostics.completedRotationRecords.last,
                let data = try? JSONEncoder().encode(record), let value = String(data: data, encoding: .utf8)
            else { return }
            rotationDiagnosticsAccessibilityView.accessibilityValue = value
        #endif
    }
}
