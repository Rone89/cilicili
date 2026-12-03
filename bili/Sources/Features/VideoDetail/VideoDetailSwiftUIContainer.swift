import Combine
import CoreGraphics
import SwiftUI
import UIKit

@MainActor
final class VideoDetailSwiftUIContainerModel: ObservableObject {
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
    private var lastHorizontalSizeClass: UserInterfaceSizeClass?
    private var hasActiveInlineOverlay = false
    private var lastAdaptiveMode: VideoDetailAdaptiveMode = .compactStacked
    private var lastUsesFullscreenLayout = false
    private var lastUsesDuoFoldedHorizontalBounds = false
    private var lastHidesBottomToolbarForInlineOverlay = false
    var onSplitContentGeometryChange: ((CGRect, Bool, CGFloat, CGFloat?) -> Void)?
    var onInlineOverlayBottomToolbarHiddenChange: ((Bool) -> Void)?
    var onStatusBarCoveredBySheetChange: ((Bool) -> Void)?
    var onPausedCollapsedToolbarVisibilityChange: ((Bool) -> Void)?
    #if DEBUG
        let playerFrameUpdates = CurrentValueSubject<CGRect, Never>(.zero)
        let contentCoverUpdates = CurrentValueSubject<(frame: CGRect, coverOffset: CGFloat, visibleTopY: CGFloat), Never>((.zero, 0, 0))
    #endif
    @Published private(set) var navigationHistory: NavigationHistoryContext?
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
    /// 上一次嵌入（非全屏）布局的内容区尺寸。进入全屏布局时内容区沿用该尺寸，
    /// 其中的 UIKit 评论表在旋转前后宽度不变，行高缓存与滚动几何完整存活。
    private var lastEmbeddedContentSize: CGSize?
    /// 上一次竖屏堆叠态的整屏舞台尺寸（含顶部安全区高度），与 `VideoDetailShellLayout.resolve`
    /// 计算竖屏/非 16:9 播放器展开高度所用的 `stageBoundsSize` 严格同源，消除安全区高度差导致的遮挡。
    private var lastCompactStageBoundsSize: CGSize?

    init(
        viewModel: VideoDetailViewModel,
        initialVideo: VideoItem,
        runtimeSettings: VideoDetailRuntimeSettingsStore,
        rotationCoordinator: PlaybackRotationCoordinator,
        initialContentTab: VideoDetailContentTab
    ) {
        self.viewModel = viewModel
        self.runtimeSettings = runtimeSettings
        self.rotationCoordinator = rotationCoordinator
        contentUpdateGate = VideoDetailContentUpdateGate()
        let isTransferred = viewModel.didTransferToSystemMiniPlayer
        let initialPlayerViewModel = isTransferred ? nil : viewModel.playbackSession.activePlayer
        videoAspectRatio =
            VideoDetailInitialVideoGeometry.metadataAspectRatio(for: initialVideo)
            ?? VideoDetailInitialVideoGeometry.metadataAspectRatio(for: viewModel.detail)
            ?? initialPlayerViewModel?.videoAspectRatio
            ?? VideoDetailInitialVideoGeometry.defaultAspectRatio
        isTransferredToSystemMiniPlayer = isTransferred
        activePlayerViewModel = initialPlayerViewModel
        surfacePlayerViewModel = initialPlayerViewModel
        visitedContentTabs = [initialContentTab]
        activeContentTab = initialContentTab
        bind()
        bindVideoAspectRatio(to: initialPlayerViewModel)
        bindPlaybackState(to: initialPlayerViewModel)
        bindSheetDriver()
    }

    func updateNavigationHistory(_ history: NavigationHistoryContext?) {
        guard navigationHistory?.controller !== history?.controller else { return }
        navigationHistory = history
    }

    var isInteractiveScrollCollapseActive: Bool {
        VideoDetailShellLayout.supportsInteractiveCollapse(
            videoAspectRatio: videoAspectRatio,
            isPlaybackActive: isPlaybackActiveSnapshot
        )
    }

    var pausedContentCoverOffset: CGFloat {
        pausedContentCoverState.coverOffset
    }

    var visiblePlayerFrame: CGRect {
        guard pausedContentCoverOffset > 0.5 else { return playerFrame }
        return CGRect(
            x: playerFrame.minX,
            y: playerFrame.minY,
            width: playerFrame.width,
            height: max(playerFrame.height - pausedContentCoverOffset, 0)
        )
    }

    func contentVisibleTopY(for layout: VideoDetailShellLayout) -> CGFloat {
        guard layout.adaptiveMode == .compactStacked, !layout.usesFullscreenLayout else {
            return 0
        }
        let minimumTopY = min(layout.playerFrame.height, collapsedNavigationBarHeight)
        let maxCover = max(layout.playerFrame.height - minimumTopY, 0)
        let coverOffset = min(pausedContentCoverState.coverOffset, maxCover)
        return max(layout.playerFrame.height - coverOffset, minimumTopY)
    }

    func updateCollapsedNavigationBarHeight(_ height: CGFloat) {
        let clamped = min(max(height, 40), 64)
        guard abs(collapsedNavigationBarHeight - clamped) > 0.5 else { return }
        collapsedNavigationBarHeight = clamped
        guard lastAdaptiveMode == .compactStacked,
              !lastUsesFullscreenLayout,
              !isPlaybackActiveSnapshot,
              !contentState.sheetDriver.isAnimating
        else { return }
        let resting = pausedPlayerHeight ?? playerFrame.height
        guard resting > 0 else { return }
        let standardHeight = contentFrame.width > 0
            ? VideoDetailShellLayout.standardPlayerHeight(forWidth: contentFrame.width)
            : resting
        let previousConfig = contentState.sheetDriver.configuration
        let wasFullyCollapsed = previousConfig.maxTravel > 0.5
            && contentState.sheetDriver.outerOffset >= previousConfig.maxTravel - 1
        let nextConfig = VideoDetailContentSheetConfiguration(
            restingTopY: resting,
            minimumTopY: min(resting, collapsedNavigationBarHeight),
            standardPlayerHeight: standardHeight,
            topSafeArea: max(rootSafeAreaInsets.top, 0),
            isPausedCoverMode: true,
            isCompactStacked: true
        )
        contentState.sheetDriver.updateConfiguration(
            nextConfig,
            targetOuterOffset: wasFullyCollapsed ? nextConfig.maxTravel : nil
        )
    }

    func resumePlaybackFromCollapsedHeader() {
        let player = activePlayerViewModel ?? surfacePlayerViewModel
        player?.playFromUserInteraction()
        if !contentState.sheetDriver.isAnimating,
           contentState.sheetDriver.outerOffset > 0.5 {
            contentState.sheetDriver.animate(to: 0, duration: 0.24)
        }
    }

    func expandPausedPlayerFromCollapsedHeader() {
        contentState.sheetDriver.animate(to: 0, duration: 0.24)
    }

    func setSecondaryContentMounted(_ mounted: Bool) {
        guard contentState.mountsSecondaryContent != mounted else { return }
        contentState.mountsSecondaryContent = mounted
    }

    func setBackgroundRenderFreezeActive(_ active: Bool) {
        isBackgroundRenderFreezeActive = active
        setContentUpdatesDeferred(false)
    }

    func beginSystemRotation(toLandscape: Bool) {
        isBareSurfaceTransitionActive = true
        retainsChromeDuringBareSurfaceTransition = true
        contentState.suppressesInteractiveContentActions = true
        resetPausedContentCover(updatesLayout: false)
        if !toLandscape {
            currentPlayerHeight = nil
            pausedPlayerHeight = nil
            interactiveScrollOffset = 0
            if let lastEmbeddedSafeAreaInsets {
                applyRootSafeAreaInsetsWithoutAnimation(lastEmbeddedSafeAreaInsets)
            }
        }
    }

    func finishSystemRotation() {
        isBareSurfaceTransitionActive = false
        retainsChromeDuringBareSurfaceTransition = false
        contentState.suppressesInteractiveContentActions = false
    }

    func recoverStableLayout() {
        isBareSurfaceTransitionActive = false
        retainsChromeDuringBareSurfaceTransition = false
        contentState.suppressesInteractiveContentActions = false
    }

    func prepareForInPlaceFullscreenPortraitExit() {
        resetPausedContentCover(updatesLayout: false)
        currentPlayerHeight = nil
        pausedPlayerHeight = nil
        interactiveScrollOffset = 0
        if let lastEmbeddedSafeAreaInsets {
            applyRootSafeAreaInsetsWithoutAnimation(lastEmbeddedSafeAreaInsets)
        }
    }

    /// 全屏/横屏布局不消费顶部安全区，也不展示竖屏底部内容区。仅在非全屏竖屏态
    /// 采集并保留嵌入安全区，确保横屏退回竖屏首帧即有正确顶栏安全区而不偏上。
    func canApplySafeAreaInsets(
        _ insets: UIEdgeInsets,
        isPortraitContainer: Bool
    ) -> Bool {
        guard !rotationCoordinator.layoutLandscape,
              !rotationCoordinator.isPortraitFullscreen,
              isPortraitContainer
        else { return false }
        if rotationCoordinator.isTransitioning,
           insets.top <= 0,
           rootSafeAreaInsets.top > 0 || (lastEmbeddedSafeAreaInsets?.top ?? 0) > 0 {
            return false
        }
        return true
    }

    func applySafeAreaInsetsIfAppropriate(
        _ insets: UIEdgeInsets,
        isPortraitContainer: Bool
    ) {
        guard canApplySafeAreaInsets(insets, isPortraitContainer: isPortraitContainer) else {
            return
        }
        lastEmbeddedSafeAreaInsets = insets
        applyRootSafeAreaInsetsWithoutAnimation(insets)
    }

    private func applyRootSafeAreaInsetsWithoutAnimation(_ insets: UIEdgeInsets) {
        guard rootSafeAreaInsets != insets || contentState.bottomInset != insets.bottom else {
            return
        }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            if rootSafeAreaInsets != insets {
                rootSafeAreaInsets = insets
            }
            if contentState.bottomInset != insets.bottom {
                contentState.bottomInset = insets.bottom
            }
        }
    }

    func setContentUpdatesDeferred(_ deferred: Bool) {
        let shouldDefer = deferred || isBackgroundRenderFreezeActive
        viewModel.setContentRenderUpdatesDeferred(shouldDefer)
        viewModel.setPlaybackRenderUpdatesDeferred(shouldDefer)
        contentUpdateGate.setUpdatesDeferred(shouldDefer)
    }

    func layout(
        in size: CGSize,
        safeAreaTop: CGFloat,
        safeAreaBottom: CGFloat = 0,
        safeAreaLeading: CGFloat = 0,
        safeAreaTrailing: CGFloat = 0,
        horizontalSizeClass: UserInterfaceSizeClass? = nil,
        rotationCoordinator: PlaybackRotationCoordinator
    ) -> VideoDetailShellLayout {
        lastHorizontalSizeClass = horizontalSizeClass
        let targetMode = AdaptiveLayoutPolicy.videoDetailMode(
            containerSize: size,
            horizontalSizeClass: horizontalSizeClass,
            isFullscreenActive: rotationCoordinator.layoutLandscape || rotationCoordinator.isPortraitFullscreen,
            adaptiveEnabled: true
        )
        let effectiveCompactWidth = AdaptiveLayoutPolicy.duoFoldedContentHorizontalBounds(
            containerBounds: CGRect(origin: .zero, size: size),
            safeAreaInsets: EdgeInsets(
                top: safeAreaTop,
                leading: safeAreaLeading,
                bottom: safeAreaBottom,
                trailing: safeAreaTrailing
            )
        )?.width ?? size.width
        let effectiveCompactBounds = CGSize(width: effectiveCompactWidth, height: size.height)
        if targetMode == .compactStacked {
            lastCompactStageBoundsSize = effectiveCompactBounds
        }
        let effectivePlayerHeight: CGFloat?
        if targetMode == .compactStacked {
            if isPlaybackActiveForLayout {
                effectivePlayerHeight = isInteractiveScrollCollapseActive
                    ? interactivePlayerHeight(
                        forOffset: interactiveScrollOffset,
                        bounds: effectiveCompactBounds
                    )
                    : currentPlayerHeight
            } else {
                effectivePlayerHeight = pausedPlayerHeight
                    ?? currentPlayerHeight
                    ?? expandedPlayerHeight(bounds: effectiveCompactBounds)
            }
        } else {
            effectivePlayerHeight = currentPlayerHeight
        }
        let layout = VideoDetailShellLayout.resolve(
            bounds: CGRect(origin: .zero, size: size),
            safeAreaTop: safeAreaTop,
            safeAreaBottom: safeAreaBottom,
            safeAreaLeading: safeAreaLeading,
            safeAreaTrailing: safeAreaTrailing,
            videoAspectRatio: videoAspectRatio,
            currentPlayerHeight: effectivePlayerHeight,
            isPlaybackActive: isPlaybackActiveForLayout,
            isLandscape: rotationCoordinator.layoutLandscape,
            isPortraitFullscreen: rotationCoordinator.isPortraitFullscreen,
            fullscreenContentFrameSize: lastEmbeddedContentSize,
            horizontalSizeClass: horizontalSizeClass
        )
        if !layout.usesFullscreenLayout {
            lastEmbeddedContentSize = layout.contentFrame.size
            contentState.sheetDriver.configureInitialLayoutIfNeeded(
                sheetConfiguration(for: layout)
            )
        }
        return layout
    }

    func storedInteractiveScrollOffset(for tab: VideoDetailContentTab) -> CGFloat {
        interactiveScrollOffsets[tab] ?? 0
    }

    func shouldShowCollapsedChrome(
        for _: VideoDetailShellLayout,
        bounds _: CGSize
    ) -> Bool {
        false
    }

    func collapsedChromeOpacity(
        for _: VideoDetailShellLayout,
        bounds _: CGSize
    ) -> Double {
        0
    }

    func synchronize(layout: VideoDetailShellLayout) {
        #if DEBUG
            if playerFrame != layout.playerFrame {
                print(
                    "[VideoDetailGeometry] coordinates=SwiftUI-root playerFrame=\(layout.playerFrame) "
                        + "contentFrame=\(layout.contentFrame) safeArea=\(rootSafeAreaInsets)"
                )
            }
        #endif
        if playerFrame != layout.playerFrame {
            playerFrame = layout.playerFrame
            #if DEBUG
                playerFrameUpdates.send(playerFrame)
            #endif
        }
        if contentFrame != layout.contentFrame {
            contentFrame = layout.contentFrame
        }
        let visibleTopY = contentVisibleTopY(for: layout)
        if !contentState.sheetDriver.isAnimating {
            let nextConfig = sheetConfiguration(for: layout)
            contentState.sheetDriver.updateConfiguration(nextConfig)
            let nextCollapsed = nextConfig.usesCollapsedToolbar(
                forOuterOffset: contentState.sheetDriver.outerOffset,
                currentlyVisible: isPausedCollapsedToolbarVisible
            )
            updateStatusBarCoveredBySheet(nextCollapsed)
            updatePausedCollapsedToolbarVisible(nextCollapsed)
        }
        #if DEBUG
            let maxCover = max(
                layout.playerFrame.height - collapsedNavigationBarHeight,
                0
            )
            publishContentCoverUpdate(
                contentFrame: layout.contentFrame,
                coverOffset: min(pausedContentCoverState.coverOffset, maxCover),
                visibleTopY: visibleTopY
            )
        #endif
        let nextStackedBelowPlayerHeight: CGFloat? = if layout.adaptiveMode == .compactStacked, !layout.usesFullscreenLayout {
            VideoDetailSheetHeightPolicy.belowVideoDetentHeight(
                containerHeight: layout.contentFrame.maxY,
                playerBottomY: layout.playerFrame.maxY,
                bottomSafeAreaInset: rootSafeAreaInsets.bottom
            )
        } else {
            nil
        }

        let nextInlineFrame: CGRect
        let nextInlineActive: Bool
        let nextInlineHeightFraction: CGFloat
        if layout.adaptiveMode == .twoColumnSplit, !layout.usesFullscreenLayout {
            nextInlineFrame = layout.contentFrame
            nextInlineActive = true
            nextInlineHeightFraction = 0.94
        } else if layout.adaptiveMode == .compactStacked,
                  !layout.usesFullscreenLayout,
                  lastHorizontalSizeClass == .regular || layout.usesDuoFoldedHorizontalBounds {
            // Regular-width portrait (unfolded iPhone Duo / iPad portrait) or folded iPhone Duo
            // cover display: system `.sheet` spans full width (covering Duo's right chrome rail)
            // or floats centered over the video. Anchor inline sheets strictly inside
            // `layout.contentFrame` below `playerFrame.maxY` using the native `UIGlassEffect` host.
            let belowY = layout.playerFrame.maxY
            let belowHeight = max(layout.contentFrame.maxY - belowY, 0)
            nextInlineFrame = CGRect(
                x: layout.contentFrame.minX,
                y: belowY,
                width: layout.contentFrame.width,
                height: belowHeight
            )
            nextInlineActive = belowHeight >= 160
            nextInlineHeightFraction = 1.0
        } else {
            nextInlineFrame = .zero
            nextInlineActive = false
            nextInlineHeightFraction = 0.94
        }

        let geometryChanged = splitContentFrame != nextInlineFrame
            || isTwoColumnSplitActive != nextInlineActive
            || abs(inlineSheetHeightFraction - nextInlineHeightFraction) > 0.005
            || stackedBelowPlayerSheetMaxHeight != nextStackedBelowPlayerHeight
        if geometryChanged {
            splitContentFrame = nextInlineFrame
            isTwoColumnSplitActive = nextInlineActive
            inlineSheetHeightFraction = nextInlineHeightFraction
            stackedBelowPlayerSheetMaxHeight = nextStackedBelowPlayerHeight
            onSplitContentGeometryChange?(
                nextInlineFrame,
                nextInlineActive,
                nextInlineHeightFraction,
                nextStackedBelowPlayerHeight
            )
        }
        lastAdaptiveMode = layout.adaptiveMode
        lastUsesFullscreenLayout = layout.usesFullscreenLayout
        lastUsesDuoFoldedHorizontalBounds = layout.usesDuoFoldedHorizontalBounds
        updateBottomToolbarVisibility()
        let targetBottomInset = layout.adaptiveMode == .twoColumnSplit
            ? max(rootSafeAreaInsets.bottom, 20)
            : rootSafeAreaInsets.bottom
        if abs(contentState.bottomInset - targetBottomInset) > 0.5 {
            contentState.bottomInset = targetBottomInset
        }
        guard let contentTopInset = layout.contentTopInset else { return }
        guard abs(contentState.topInset - contentTopInset) > 0.5 else { return }
        contentState.topInset = contentTopInset
    }

    func setHasActiveInlineOverlay(_ active: Bool) {
        guard hasActiveInlineOverlay != active else { return }
        hasActiveInlineOverlay = active
        updateBottomToolbarVisibility()
    }

    private func updateBottomToolbarVisibility() {
        // In unfolded Duo / iPad portrait (`compactStacked` without right chrome rail),
        // the navigation `.bottomBar` floats above child VC subviews; hide it while an
        // inline Liquid Glass sheet is presented so the sheet stays unobstructed.
        let hidesForInlineOverlay = lastAdaptiveMode == .compactStacked
            && !lastUsesDuoFoldedHorizontalBounds
            && hasActiveInlineOverlay
        let shouldHide = lastUsesFullscreenLayout || hidesForInlineOverlay
        if contentState.hidesBottomToolbar != shouldHide {
            contentState.hidesBottomToolbar = shouldHide
        }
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
        _ tab: VideoDetailContentTab,
        bounds: CGSize,
        rotationCoordinator: PlaybackRotationCoordinator
    ) {
        activeContentTab = tab
        guard !rotationCoordinator.isTransitioning,
            !rotationCoordinator.layoutLandscape,
            !rotationCoordinator.isPortraitFullscreen
        else { return }

        if isInteractiveScrollCollapseActive {
            if contentState.sheetDriver.configuration.isCompactStacked {
                // 嵌套面板模式下双侧外层 `outerOffset` 已由 `sheetDriver` 实时同步，
                // 内层列表自身 `topInset = 0`，切页时保留各自独立阅读位置，绝不能叠加折叠行程。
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
            guard let self,
                rotationCoordinator?.isTransitioning == false
            else { return }
            self.contentState.requestScrollAdjustment(tab: tab, offset: targetOffset)
        }
    }

    /// Pure read-only scroll-offset lookup for aligning the incoming tab before an
    /// interactive horizontal drag starts. Never mutates `@Published` state or triggers
    /// `objectWillChange`, guaranteeing zero SwiftUI redraws on drag frame 0.
    func prepareInteractiveSwipeTargetOffset(to tab: VideoDetailContentTab) -> CGFloat? {
        contentState.sheetDriver.flushPendingInactiveChromes()
        let bounds = compactStageBoundsSize
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        if !isPlaybackActiveSnapshot || contentState.sheetDriver.configuration.isCompactStacked {
            // 独立面板内两个 tab 顶边天然同步、内部 topInset = 0，直接保留各自滚动位置即可。
            return max(scrollOffsets[tab] ?? 0, 0)
        }
        if isInteractiveScrollCollapseActive {
            let expanded = expandedPlayerHeight(bounds: bounds)
            let minimum = minimumPlayerHeight(forWidth: bounds.width)
            let currentMetrics = VideoDetailShellLayout.interactiveScrollMetrics(
                scrollOffset: interactiveScrollOffset,
                expandedPlayerHeight: expanded,
                minimumPlayerHeight: minimum
            )
            let storedOffset = storedInteractiveScrollOffset(for: tab)
            return storedOffset > currentMetrics.collapseDistance + 0.5
                ? storedOffset
                : currentMetrics.collapseOffset
        }
        if visitedContentTabs.contains(tab), let preservedOffset = scrollOffsets[tab] {
            return preservedOffset
        }
        let expanded = expandedPlayerHeight(bounds: bounds)
        let current = resolvedPlayerHeight(bounds: bounds)
        return max(0, expanded - current)
    }

    @discardableResult
    func prepareInteractiveTabChange(
        to tab: VideoDetailContentTab,
        bounds: CGSize
    ) -> CGFloat {
        if !isPlaybackActiveSnapshot {
            activeContentTab = tab
            return max(scrollOffsets[tab] ?? 0, 0)
        }
        guard isInteractiveScrollCollapseActive else { return 0 }

        let expanded = expandedPlayerHeight(bounds: bounds)
        let minimum = minimumPlayerHeight(forWidth: bounds.width)
        let currentMetrics = VideoDetailShellLayout.interactiveScrollMetrics(
            scrollOffset: interactiveScrollOffset,
            expandedPlayerHeight: expanded,
            minimumPlayerHeight: minimum
        )
        let storedOffset = storedInteractiveScrollOffset(for: tab)
        let targetOffset: CGFloat
        if storedOffset > currentMetrics.collapseDistance + 0.5 {
            targetOffset = storedOffset
        } else {
            targetOffset = currentMetrics.collapseOffset
        }
        guard
            pendingInteractiveTab != tab
                || abs(pendingInteractiveTabOffset - targetOffset) > 0.5
        else { return targetOffset }
        pendingInteractiveTab = tab
        pendingInteractiveTabOffset = targetOffset
        setInteractiveScrollOffset(targetOffset, for: tab)
        updateCollapsedChrome(bounds: bounds)
        return targetOffset
    }

    func handleScrollOffset(
        tab: VideoDetailContentTab,
        offset: CGFloat,
        selectedTab: VideoDetailContentTab,
        bounds: CGSize,
        rotationCoordinator: PlaybackRotationCoordinator
    ) {
        scrollOffsets[tab] = offset
        guard tab == selectedTab,
            !rotationCoordinator.isTransitioning,
            !rotationCoordinator.layoutLandscape,
            !rotationCoordinator.isPortraitFullscreen
        else { return }

        let previousOffset = lastScrollOffset
        lastScrollOffset = offset
        if offset <= 0.5 {
            lastScrollOffset = 0
            if previousOffset > 0.5 {
                currentPlayerHeight = nil
            }
        } else {
            applyPlayerHeight(forOffset: offset, bounds: bounds)
        }
        updateCollapsedChrome(bounds: bounds)
    }

    func recordContentScrollOffset(
        tab: VideoDetailContentTab,
        offset: CGFloat,
        selectedTab: VideoDetailContentTab,
        bounds: CGSize
    ) {
        let normalizedOffset = max(0, offset)
        scrollOffsets[tab] = normalizedOffset
        interactiveScrollOffsets[tab] = normalizedOffset
        activeContentTab = selectedTab
        guard tab == selectedTab,
            !rotationCoordinator.isTransitioning,
            !rotationCoordinator.layoutLandscape,
            !rotationCoordinator.isPortraitFullscreen
        else { return }

        if !isPlaybackActiveSnapshot {
            // 暂停覆盖完全由独立外层面板驱动，内部列表滚动仅记录各自阅读位置，绝不自动改覆盖量。
            lastScrollOffset = normalizedOffset
            return
        }

        if isInteractiveScrollCollapseActive {
            let effectiveOffset = contentState.sheetDriver.configuration.isCompactStacked
                ? contentState.sheetDriver.outerOffset + normalizedOffset
                : normalizedOffset
            applyInteractiveScrollOffset(
                tab: tab,
                offset: effectiveOffset,
                selectedTab: selectedTab,
                bounds: resolvedStageBounds(fallback: bounds)
            )
        } else {
            lastScrollOffset = normalizedOffset
        }
    }

    func recordInteractiveScrollOffset(
        tab: VideoDetailContentTab,
        offset: CGFloat,
        selectedTab: VideoDetailContentTab,
        bounds: CGSize
    ) {
        recordContentScrollOffset(
            tab: tab,
            offset: offset,
            selectedTab: selectedTab,
            bounds: bounds
        )
    }

    private func applyInteractiveScrollOffset(
        tab: VideoDetailContentTab,
        offset: CGFloat,
        selectedTab: VideoDetailContentTab,
        bounds: CGSize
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
            normalizedOffset,
            for: tab,
            updatesLayout: isInteractiveScrollCollapseActive && abs(previousHeight - nextHeight) > 0.5
        )
        updateCollapsedChrome(bounds: bounds)
    }

    func handleInteractiveScrollPhase(
        tab: VideoDetailContentTab,
        phase: ScrollPhase,
        selectedTab: VideoDetailContentTab
    ) {
        activeContentTab = selectedTab
        guard tab == selectedTab else { return }
        if phase == .tracking || phase == .interacting {
            pendingInteractiveTab = nil
            pendingInteractiveTabOffset = 0
        }
    }

    func updateCollapsedChrome(bounds _: CGSize) {
        if isCollapsedChromeActive {
            isCollapsedChromeActive = false
        }
    }

    private var isPlaybackActive: Bool {
        isPlaybackActiveSnapshot
    }

    private var isPlaybackActiveForLayout: Bool {
        isPlaybackActive
    }

    private func bind() {
        viewModel.$detail
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] detail in
                guard let self else { return }
                // The content tree only needs rebuilding when the detail's
                // structure changes. Interaction, comments, playback and
                // recommendations update through their narrow render stores.
                // Rebuilding for every view-model publication makes the
                // intrinsic-sized hosting view repeatedly relayout on entry.
                self.contentUpdateGate.receiveUpdate()
                let ratio =
                    VideoDetailInitialVideoGeometry.metadataAspectRatio(for: detail)
                    ?? self.surfacePlayerViewModel?.videoAspectRatio
                guard let ratio, ratio.isFinite, ratio > 0.1,
                    abs(self.videoAspectRatio - ratio) > 0.001
                else { return }
                self.videoAspectRatio = ratio
                self.currentPlayerHeight = nil
                self.pausedPlayerHeight = nil
            }
            .store(in: &cancellables)

        viewModel.$selectedCID
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak contentUpdateGate] _ in
                contentUpdateGate?.receiveUpdate()
            }
            .store(in: &cancellables)

        viewModel.playbackSession.$activePlayer
            .receive(on: RunLoop.main)
            .sink { [weak self] player in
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
                    to: player ?? (self.isTransferredToSystemMiniPlayer ? nil : self.surfacePlayerViewModel)
                )
            }
            .store(in: &cancellables)
    }

    private func bindVideoAspectRatio(to player: PlayerStateViewModel?) {
        aspectRatioCancellables.removeAll()
        guard let player else { return }

        applyPlayerAspectRatioIfNeeded(player.videoAspectRatio)
        player.$videoPresentationSize
            .receive(on: RunLoop.main)
            .sink { [weak self, weak player] _ in
                guard let self, let player else { return }
                self.applyPlayerAspectRatioIfNeeded(player.videoAspectRatio)
            }
            .store(in: &aspectRatioCancellables)
    }

    private func applyPlayerAspectRatioIfNeeded(_ ratio: CGFloat?) {
        guard VideoDetailInitialVideoGeometry.metadataAspectRatio(for: viewModel.detail) == nil,
            let ratio,
            ratio.isFinite,
            ratio > 0.1,
            abs(videoAspectRatio - ratio) > 0.001
        else { return }
        videoAspectRatio = ratio
        currentPlayerHeight = nil
        pausedPlayerHeight = nil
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
        player.$isPlaying
            .combineLatest(player.$isUserSeeking)
            .removeDuplicates { lhs, rhs in lhs == rhs }
            .sink { isPlaying, isUserSeeking in
                updatePlaybackState(isPlaying, isUserSeeking)
            }
            .store(in: &playbackStateCancellables)
    }

    private var compactStageBoundsSize: CGSize {
        if let lastCompactStageBoundsSize,
           lastCompactStageBoundsSize.width > 0,
           lastCompactStageBoundsSize.height > 0 {
            return lastCompactStageBoundsSize
        }
        return CGSize(
            width: contentFrame.width,
            height: contentFrame.height + max(rootSafeAreaInsets.top, 0)
        )
    }

    private func resolvedStageBounds(fallback bounds: CGSize) -> CGSize {
        if let lastCompactStageBoundsSize,
           lastCompactStageBoundsSize.width > 0,
           lastCompactStageBoundsSize.height > 0,
           abs(lastCompactStageBoundsSize.width - bounds.width) <= 1 {
            return lastCompactStageBoundsSize
        }
        return bounds
    }

    private func expandedPlayerHeight(bounds: CGSize) -> CGFloat {
        VideoDetailShellLayout.expandedPlayerHeight(
            bounds: bounds,
            videoAspectRatio: videoAspectRatio
        )
    }

    private func minimumPlayerHeight(forWidth width: CGFloat) -> CGFloat {
        VideoDetailShellLayout.minimumPlayerHeight(
            forWidth: width,
            isPlaybackActive: isPlaybackActiveForLayout,
            videoAspectRatio: videoAspectRatio
        )
    }

    private func resolvedPlayerHeight(bounds: CGSize) -> CGFloat {
        VideoDetailShellLayout.resolvedPlayerHeight(
            bounds: bounds,
            videoAspectRatio: videoAspectRatio,
            currentPlayerHeight: currentPlayerHeight,
            isPlaybackActive: isPlaybackActiveForLayout
        )
    }

    func interactiveScrollContentMinimumPlayerHeight(forWidth _: CGFloat) -> CGFloat {
        // Reserve full player height of scroll extent across play/pause changes
        // so paused manual cover can always reach the status bar even on short lists.
        0
    }

    private func activePausedMaxCoverDistance(bounds: CGSize) -> CGFloat {
        if let pausedPlayerHeight, pausedPlayerHeight > 0 {
            return pausedPlayerHeight
        }
        if playerFrame.height > 0 {
            return playerFrame.height
        }
        return expandedPlayerHeight(bounds: bounds)
    }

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
        _ outerOffset: CGFloat,
        configuration: VideoDetailContentSheetConfiguration
    ) {
        guard configuration.isCompactStacked,
              !rotationCoordinator.isTransitioning,
              !rotationCoordinator.layoutLandscape,
              !rotationCoordinator.isPortraitFullscreen
        else {
            updateStatusBarCoveredBySheet(false)
            updatePausedCollapsedToolbarVisible(false)
            return
        }

        if configuration.isPausedCoverMode {
            let coverOffset = configuration.coverOffset(forOuterOffset: outerOffset)
            pausedContentCoverState.updateCoverOffset(
                coverOffset,
                maxCoverDistance: configuration.maxTravel
            )
            if !contentState.sheetDriver.isActivelyTransitioning {
                let nextCollapsed = configuration.usesCollapsedToolbar(
                    forOuterOffset: outerOffset,
                    currentlyVisible: isPausedCollapsedToolbarVisible
                )
                updateStatusBarCoveredBySheet(nextCollapsed)
                updatePausedCollapsedToolbarVisible(nextCollapsed)
            }
            #if DEBUG
                let logicalVisibleTopY = configuration.sheetTopY(forOuterOffset: outerOffset)
                publishContentCoverUpdate(
                    contentFrame: contentFrame,
                    coverOffset: coverOffset,
                    visibleTopY: logicalVisibleTopY
                )
            #endif
            return
        }

        updateStatusBarCoveredBySheet(false)
        updatePausedCollapsedToolbarVisible(false)

        if isInteractiveScrollCollapseActive {
            let bounds = compactStageBoundsSize
            let previousHeight = interactivePlayerHeight(forOffset: interactiveScrollOffset, bounds: bounds)
            let nextHeight = interactivePlayerHeight(forOffset: outerOffset, bounds: bounds)
            setInteractiveScrollOffset(
                outerOffset,
                for: activeContentTab,
                updatesLayout: abs(previousHeight - nextHeight) > 0.5
            )
            updateCollapsedChrome(bounds: bounds)
        }
    }

    private func commitPausedToolbarStateIfNeeded(
        outerOffset: CGFloat,
        configuration: VideoDetailContentSheetConfiguration
    ) {
        guard configuration.isCompactStacked,
              configuration.isPausedCoverMode,
              !rotationCoordinator.isTransitioning,
              !rotationCoordinator.layoutLandscape,
              !rotationCoordinator.isPortraitFullscreen
        else { return }
        let nextCollapsed = configuration.usesCollapsedToolbar(
            forOuterOffset: outerOffset,
            currentlyVisible: isPausedCollapsedToolbarVisible
        )
        updateStatusBarCoveredBySheet(nextCollapsed)
        updatePausedCollapsedToolbarVisible(nextCollapsed)
    }

    private func sheetConfiguration(for layout: VideoDetailShellLayout) -> VideoDetailContentSheetConfiguration {
        guard layout.adaptiveMode == .compactStacked, !layout.usesFullscreenLayout else {
            return VideoDetailContentSheetConfiguration(
                restingTopY: 0,
                minimumTopY: 0,
                standardPlayerHeight: 0,
                topSafeArea: 0,
                isPausedCoverMode: false,
                isCompactStacked: false
            )
        }
        let standardHeight = VideoDetailShellLayout.standardPlayerHeight(forWidth: layout.contentFrame.width)
        let topSafeArea = max(rootSafeAreaInsets.top, 0)
        if !isPlaybackActiveSnapshot {
            let resting = pausedPlayerHeight ?? layout.playerFrame.height
            return VideoDetailContentSheetConfiguration(
                restingTopY: resting,
                minimumTopY: min(resting, collapsedNavigationBarHeight),
                standardPlayerHeight: standardHeight,
                topSafeArea: topSafeArea,
                isPausedCoverMode: true,
                isCompactStacked: true
            )
        }
        // 与 `VideoDetailShellLayout.resolve` 严格共用同一份展开高度（`layout.contentTopInset`），
        // 避免使用减去安全区的 `contentFrame.size` 造成竖屏视频未上滑时遮挡标题/评论顶栏。
        let expanded = layout.contentTopInset
            ?? expandedPlayerHeight(bounds: compactStageBoundsSize)
        let minimum = isInteractiveScrollCollapseActive
            ? minimumPlayerHeight(forWidth: layout.contentFrame.width)
            : expanded
        return VideoDetailContentSheetConfiguration(
            restingTopY: expanded,
            minimumTopY: minimum,
            standardPlayerHeight: standardHeight,
            topSafeArea: topSafeArea,
            isPausedCoverMode: false,
            isCompactStacked: true
        )
    }

    private func resetPausedContentCover(updatesLayout _: Bool) {
        contentState.sheetDriver.cancelActiveAnimation()
        pausedContentCoverState.reset()
        updateStatusBarCoveredBySheet(false)
        updatePausedCollapsedToolbarVisible(false)
        let isCompact = lastAdaptiveMode == .compactStacked && !lastUsesFullscreenLayout
        let isPausedCompact = !isPlaybackActiveSnapshot && isCompact
        let standardHeight = contentFrame.width > 0
            ? VideoDetailShellLayout.standardPlayerHeight(forWidth: contentFrame.width)
            : playerFrame.height
        let topSafeArea = isCompact ? max(rootSafeAreaInsets.top, 0) : 0
        let config = VideoDetailContentSheetConfiguration(
            restingTopY: isCompact ? playerFrame.height : 0,
            minimumTopY: isPausedCompact
                ? min(playerFrame.height, collapsedNavigationBarHeight)
                : (isCompact ? playerFrame.height : 0),
            standardPlayerHeight: isCompact ? standardHeight : 0,
            topSafeArea: topSafeArea,
            isPausedCoverMode: isPausedCompact,
            isCompactStacked: isCompact
        )
        contentState.sheetDriver.updateConfiguration(config, targetOuterOffset: 0)
        let diagnosticVisibleTopY = isCompact ? playerFrame.height : 0
        #if DEBUG
            publishContentCoverUpdate(
                contentFrame: contentFrame,
                coverOffset: 0,
                visibleTopY: diagnosticVisibleTopY
            )
        #endif
    }

    #if DEBUG
        private func publishContentCoverUpdate(
            contentFrame: CGRect,
            coverOffset: CGFloat,
            visibleTopY: CGFloat
        ) {
            let coverFrame = CGRect(
                x: contentFrame.minX,
                y: contentFrame.minY + visibleTopY,
                width: contentFrame.width,
                height: max(contentFrame.height - visibleTopY, 0)
            )
            let current = contentCoverUpdates.value
            guard current.frame != coverFrame
                || abs(current.coverOffset - coverOffset) > 0.25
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
        return target
    }

    private func setInteractiveScrollOffset(
        _ offset: CGFloat,
        for tab: VideoDetailContentTab,
        updatesLayout: Bool = true
    ) {
        let normalizedOffset = max(0, offset)
        interactiveScrollOffsets[tab] = normalizedOffset
        guard abs(interactiveScrollOffset - normalizedOffset) > 0.5 else { return }
        if updatesLayout { objectWillChange.send() }
        interactiveScrollOffset = normalizedOffset
    }

    func updatePlaybackActivityForTesting(_ isActive: Bool) {
        updatePlaybackActivity(isActive)
    }

    private func updatePlaybackActivity(_ isActive: Bool) {
        let wasInteractive = isInteractiveScrollCollapseActive
        guard isPlaybackActiveSnapshot != isActive else { return }

        let activeOffset = max(
            scrollOffsets[activeContentTab] ?? interactiveScrollOffsets[activeContentTab] ?? lastScrollOffset,
            0
        )
        if wasInteractive {
            lastScrollOffset = interactiveScrollOffset
        }

        let isCompact = lastAdaptiveMode == .compactStacked && !lastUsesFullscreenLayout

        if !isActive {
            contentState.sheetDriver.cancelActiveAnimation()
            updateStatusBarCoveredBySheet(false)
            updatePausedCollapsedToolbarVisible(false)
            if playerFrame.height > 0 {
                pausedPlayerHeight = playerFrame.height
            } else if let currentPlayerHeight {
                pausedPlayerHeight = currentPlayerHeight
            }
            pausedContentCoverState.handlePlaybackPaused()
            isPlaybackActiveSnapshot = false
            let pausedHeight = pausedPlayerHeight ?? playerFrame.height
            let standardHeight = contentFrame.width > 0
                ? VideoDetailShellLayout.standardPlayerHeight(forWidth: contentFrame.width)
                : pausedHeight
            let topSafeArea = isCompact ? max(rootSafeAreaInsets.top, 0) : 0
            let pausedConfig = VideoDetailContentSheetConfiguration(
                restingTopY: isCompact ? pausedHeight : 0,
                minimumTopY: isCompact ? min(pausedHeight, collapsedNavigationBarHeight) : 0,
                standardPlayerHeight: isCompact ? standardHeight : 0,
                topSafeArea: topSafeArea,
                isPausedCoverMode: isCompact,
                isCompactStacked: isCompact
            )
            contentState.sheetDriver.updateConfiguration(pausedConfig, targetOuterOffset: 0)
            #if DEBUG
                publishContentCoverUpdate(
                    contentFrame: contentFrame,
                    coverOffset: 0,
                    visibleTopY: isCompact ? pausedHeight : 0
                )
            #endif
            return
        }

        let previousCoverOffset = pausedContentCoverState.handlePlaybackResumed()
        pausedPlayerHeight = nil
        isPlaybackActiveSnapshot = true
        updateStatusBarCoveredBySheet(false)
        updatePausedCollapsedToolbarVisible(false)

        let bounds = compactStageBoundsSize
        let expanded = bounds.width > 0 ? expandedPlayerHeight(bounds: bounds) : playerFrame.height
        let minimum = isInteractiveScrollCollapseActive && bounds.width > 0
            ? minimumPlayerHeight(forWidth: bounds.width)
            : expanded
        let standardHeight = bounds.width > 0
            ? VideoDetailShellLayout.standardPlayerHeight(forWidth: bounds.width)
            : expanded
        let topSafeArea = isCompact ? max(rootSafeAreaInsets.top, 0) : 0
        let playingConfig = VideoDetailContentSheetConfiguration(
            restingTopY: isCompact ? expanded : 0,
            minimumTopY: isCompact ? minimum : 0,
            standardPlayerHeight: isCompact ? standardHeight : 0,
            topSafeArea: topSafeArea,
            isPausedCoverMode: false,
            isCompactStacked: isCompact
        )
        let targetPlayingOuterOffset: CGFloat = if isCompact, isInteractiveScrollCollapseActive {
            activeOffset > 0.5 ? playingConfig.maxTravel : 0
        } else {
            0
        }

        if isCompact,
           contentState.sheetDriver.enqueuePostAnimationConfiguration(
               playingConfig,
               targetOuterOffset: targetPlayingOuterOffset
           ) {
            // 正在执行用户点击「继续播放」触发的平滑展开动画，结束后直接切入 playingConfig。
        } else {
            contentState.sheetDriver.cancelActiveAnimation()
            if previousCoverOffset > 0.5, isCompact {
                contentState.sheetDriver.animate(
                    to: 0,
                    nextConfiguration: playingConfig,
                    nextConfigurationOffset: targetPlayingOuterOffset
                )
            } else {
                contentState.sheetDriver.updateConfiguration(
                    playingConfig,
                    targetOuterOffset: targetPlayingOuterOffset
                )
            }
        }
        let visibleTopY = isCompact ? playingConfig.sheetTopY(forOuterOffset: targetPlayingOuterOffset) : 0
        #if DEBUG
            publishContentCoverUpdate(
                contentFrame: contentFrame,
                coverOffset: 0,
                visibleTopY: visibleTopY
            )
        #endif

        if isInteractiveScrollCollapseActive {
            setInteractiveScrollOffset(targetPlayingOuterOffset, for: activeContentTab, updatesLayout: true)
        } else {
            lastScrollOffset = activeOffset
        }
    }

}

@MainActor
private struct VideoDetailInteractivePlayerLayer: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.appContentColorScheme) private var appContentColorScheme
    @Environment(\.colorScheme) private var inheritedColorScheme
    @ObservedObject var model: VideoDetailSwiftUIContainerModel
    @ObservedObject var rotationCoordinator: PlaybackRotationCoordinator
    let viewModel: VideoDetailViewModel
    let size: CGSize
    let safeAreaTop: CGFloat
    let safeAreaBottom: CGFloat
    let safeAreaLeading: CGFloat
    let safeAreaTrailing: CGFloat
    let selectedContentTab: VideoDetailContentTab
    let dependencies: AppDependencies
    let runtimeSettings: VideoDetailRuntimeSettingsStore
    let onShowMoreControls: (@escaping () -> Void) -> Void
    let onDismissMoreControls: () -> Void
    let onRequestFullscreen: () -> Void
    let onExitFullscreen: () -> Void
    let onToggleDanmaku: () -> Void
    let onShowDanmakuSettings: () -> Void
    var onOpenDanmakuComposer: () -> Void = {}
    let onNavigateBack: () -> Void

    var body: some View {
        let layout = model.layout(
            in: size,
            safeAreaTop: safeAreaTop,
            safeAreaBottom: safeAreaBottom,
            safeAreaLeading: safeAreaLeading,
            safeAreaTrailing: safeAreaTrailing,
            horizontalSizeClass: horizontalSizeClass,
            rotationCoordinator: rotationCoordinator
        )
        let suppressesRotationAnimation = rotationCoordinator.isTransitioning || layout.usesFullscreenLayout

        let isMiniPlayerTransferred =
            model.isTransferredToSystemMiniPlayer || viewModel.didTransferToSystemMiniPlayer
        let isCompactInlineSurface = layout.adaptiveMode == .compactStacked
            && !layout.usesFullscreenLayout
            && model.surfacePlayerViewModel != nil
            && !isMiniPlayerTransferred

        ZStack(alignment: .topLeading) {
            // Keep the player stage opaque while the stable player/surface is
            // still being created, in fullscreen, or while centered in two-column split mode.
            // In compact stacked inline mode, `VideoDetailShellSurfaceHost`'s own clipped
            // container draws the black backing so upward slide-out never leaves a black box over content.
            if !isCompactInlineSurface {
                Color.black
                    .frame(width: layout.playerStageFrame.width, height: layout.playerStageFrame.height)
                    .position(x: layout.playerStageFrame.midX, y: layout.playerStageFrame.midY)
                    .allowsHitTesting(false)
                    .disablingRotationTransaction(suppressesRotationAnimation)
                    .zIndex(1)
            }

            if let playerViewModel = model.surfacePlayerViewModel, !isMiniPlayerTransferred {
                let pageColorScheme = appContentColorScheme ?? inheritedColorScheme
                VideoDetailShellSurfaceRepresentable(
                    playerViewModel: playerViewModel,
                    detailViewModel: viewModel,
                    dependencies: dependencies,
                    runtimeSettings: runtimeSettings,
                    rotationCoordinator: rotationCoordinator,
                    videoAspectRatio: model.videoAspectRatio,
                    danmakuCanvasSize: layout.usesFullscreenLayout ? nil : layout.danmakuCanvasSize,
                    isBareSurfaceTransitionActive: model.isBareSurfaceTransitionActive,
                    retainsChromeDuringBareSurfaceTransition: model.retainsChromeDuringBareSurfaceTransition,
                    isCollapsedChromeActive: false,
                    pageColorScheme: pageColorScheme,
                    sheetDriver: layout.adaptiveMode == .compactStacked && !layout.usesFullscreenLayout
                        ? model.contentState.sheetDriver
                        : nil,
                    onShowMoreControls: onShowMoreControls,
                    onDismissMoreControls: onDismissMoreControls,
                    onRequestFullscreen: onRequestFullscreen,
                    onExitFullscreen: onExitFullscreen,
                    onToggleDanmaku: onToggleDanmaku,
                    onShowDanmakuSettings: onShowDanmakuSettings,
                    onOpenDanmakuComposer: onOpenDanmakuComposer
                )
                .environment(\.colorScheme, .dark)
                .frame(width: layout.playerFrame.width, height: layout.playerFrame.height)
                .position(x: layout.playerFrame.midX, y: layout.playerFrame.midY)
                .disablingRotationTransaction(suppressesRotationAnimation)
                .zIndex(2)
            } else if isMiniPlayerTransferred {
                VideoDetailMiniPlayerTransitionSurfaceFallback(
                    snapshot: viewModel.playbackTransitionSnapshot
                )
                .frame(width: layout.playerFrame.width, height: layout.playerFrame.height)
                .position(x: layout.playerFrame.midX, y: layout.playerFrame.midY)
                .allowsHitTesting(false)
                .disablingRotationTransaction(suppressesRotationAnimation)
                .zIndex(2)
            } else {
                Group {
                    if let episodeID = viewModel.detail.pgcEpisodeID {
                        VideoDetailPgcResolutionPlaceholder(
                            store: viewModel.playbackRenderStore.placeholderStore,
                            episodeID: episodeID,
                            retry: { await viewModel.load() }
                        )
                    } else {
                        PlayerLoadingPlaceholder(
                            progress: 0.08,
                            message: "加载视频信息",
                            isFinishing: false,
                            showsProgress: false
                        )
                        .allowsHitTesting(false)
                    }
                }
                .frame(width: layout.playerFrame.width, height: layout.playerFrame.height)
                .position(x: layout.playerFrame.midX, y: layout.playerFrame.midY)
                .disablingRotationTransaction(suppressesRotationAnimation)
                .zIndex(2)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .onChange(of: layout) { _, newLayout in
            guard newLayout.playerFrame != model.playerFrame
                || newLayout.contentTopInset != model.contentState.topInset
                || newLayout.contentFrame != model.splitContentFrame
                || (newLayout.adaptiveMode == .twoColumnSplit) != model.isTwoColumnSplitActive
            else { return }
            model.scheduleLayoutSynchronization(newLayout)
        }
    }
}

@MainActor
private struct VideoDetailMiniPlayerTransitionSurfaceFallback: View {
    let snapshot: PlaybackTransitionSnapshot?

    var body: some View {
        ZStack {
            Color.black
            if let snapshot {
                Image(uiImage: snapshot.image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            }
        }
        .clipped()
    }
}

@MainActor
struct VideoDetailSwiftUIContainer: View {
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
        GeometryReader { proxy in
            let layout = model.layout(
                in: proxy.size,
                safeAreaTop: model.rootSafeAreaInsets.top,
                safeAreaBottom: model.rootSafeAreaInsets.bottom,
                safeAreaLeading: model.rootSafeAreaInsets.left,
                safeAreaTrailing: model.rootSafeAreaInsets.right,
                horizontalSizeClass: horizontalSizeClass,
                rotationCoordinator: rotationCoordinator
            )
            let isCompactStacked = layout.adaptiveMode == .compactStacked && !layout.usesFullscreenLayout
            let contentHorizontalInset = AdaptiveLayoutPolicy.horizontalInset(
                for: layout.contentFrame.width,
                horizontalSizeClass: horizontalSizeClass,
                containerHeight: layout.contentFrame.height,
                adaptiveEnabled: true
            )
            let stageBounds = CGSize(width: layout.contentFrame.width, height: proxy.size.height)
            let compactTopExtension = isCompactStacked ? max(model.rootSafeAreaInsets.top, 0) : 0
            let contentHostHeight = layout.contentFrame.height + compactTopExtension
            let contentHostMidY = (layout.contentFrame.minY - compactTopExtension) + contentHostHeight / 2

            ZStack(alignment: .topLeading) {
                VideoDetailShellContentView(
                    viewModel: viewModel,
                    updateGate: model.contentUpdateGate,
                    runtimeSettings: runtimeSettings,
                    state: model.contentState,
                    layoutWidth: layout.contentFrame.width,
                    placesTopInsetInScrollContent: true,
                    standardHorizontalInset: contentHorizontalInset,
                    // Reserve full player height of scroll extent across play/pause changes.
                    interactiveMinimumPlayerHeight: layout.adaptiveMode == .twoColumnSplit
                        ? 0
                        : model.interactiveScrollContentMinimumPlayerHeight(forWidth: layout.contentFrame.width),
                    selectedContentTab: $selectedContentTab,
                    onShowNetworkDiagnostics: onShowNetworkDiagnostics,
                    onShowFavoriteFolders: onShowFavoriteFolders,
                    onShowCoinPicker: onShowCoinPicker,
                    onOpenCommentComposer: onOpenCommentComposer,
                    onReply: onReply,
                    onReplyInThread: onReplyInThread,
                    openVideoOwnerRoute: openVideoOwnerRoute,
                    onSelectedTabChange: { tab in
                        if layout.adaptiveMode == .compactStacked,
                           !model.contentState.sheetDriver.configuration.isCompactStacked {
                            model.prepareInteractiveTabChange(to: tab, bounds: stageBounds)
                        }
                        DispatchQueue.main.async {
                            model.handleSelectedTabChange(
                                tab,
                                bounds: stageBounds,
                                rotationCoordinator: rotationCoordinator
                            )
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
                            tab: tab,
                            offset: offset,
                            selectedTab: selectedContentTab,
                            bounds: stageBounds
                        )
                    },
                    onScrollPhaseChange: { tab, phase in
                        guard layout.adaptiveMode == .compactStacked else { return }
                        model.handleInteractiveScrollPhase(
                            tab: tab,
                            phase: phase,
                            selectedTab: selectedContentTab
                        )
                    }
                )
                .frame(
                    width: layout.contentFrame.width,
                    height: contentHostHeight
                )
                .position(x: layout.contentFrame.midX, y: contentHostMidY)
                .opacity(layout.usesFullscreenLayout ? 0 : 1)
                .allowsHitTesting(
                    !layout.usesFullscreenLayout
                        && !model.contentState.suppressesInteractiveContentActions
                )
                .disablingRotationTransaction(
                    rotationCoordinator.isTransitioning || layout.usesFullscreenLayout
                )
                .zIndex(1)

                VideoDetailInteractivePlayerLayer(
                    model: model,
                    rotationCoordinator: rotationCoordinator,
                    viewModel: viewModel,
                    size: proxy.size,
                    safeAreaTop: model.rootSafeAreaInsets.top,
                    safeAreaBottom: model.rootSafeAreaInsets.bottom,
                    safeAreaLeading: model.rootSafeAreaInsets.left,
                    safeAreaTrailing: model.rootSafeAreaInsets.right,
                    selectedContentTab: selectedContentTab,
                    dependencies: dependencies,
                    runtimeSettings: runtimeSettings,
                    onShowMoreControls: onShowMoreControls,
                    onDismissMoreControls: onDismissMoreControls,
                    onRequestFullscreen: onRequestFullscreen,
                    onExitFullscreen: onExitFullscreen,
                    onToggleDanmaku: onToggleDanmaku,
                    onShowDanmakuSettings: onShowDanmakuSettings,
                    onOpenDanmakuComposer: onOpenDanmakuComposer,
                    onNavigateBack: onNavigateBack
                )
                .zIndex(2)

                if isCompactStacked {
                    let topSafeArea = max(model.rootSafeAreaInsets.top, 0)
                    if topSafeArea > 0.5 {
                        VideoDetailPausedStatusBarScrimRepresentable(
                            sheetDriver: model.contentState.sheetDriver,
                            pageColorScheme: appContentColorScheme ?? inheritedColorScheme
                        )
                        .frame(width: layout.contentFrame.width, height: topSafeArea)
                        .position(x: layout.contentFrame.midX, y: topSafeArea / 2)
                        .allowsHitTesting(false)
                        .disablingRotationTransaction(
                            rotationCoordinator.isTransitioning || layout.usesFullscreenLayout
                        )
                        .zIndex(3)
                    }
                }

                if layout.adaptiveMode == .twoColumnSplit, !layout.usesFullscreenLayout {
                    VideoDetailSplitColumnBottomToolbar(
                        navigationHistory: model.navigationHistory,
                        onNavigateBack: onNavigateBack,
                        selection: $selectedContentTab,
                        onOpenDanmakuComposer: onOpenDanmakuComposer
                    )
                    .frame(width: layout.contentFrame.width)
                    .frame(
                        width: layout.contentFrame.width,
                        height: layout.contentFrame.height,
                        alignment: .bottom
                    )
                    .position(x: layout.contentFrame.midX, y: layout.contentFrame.midY)
                    .zIndex(4)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            .onAppear {
                DispatchQueue.main.async {
                    model.synchronize(layout: layout)
                    model.updateCollapsedChrome(bounds: stageBounds)
                }
            }
        }
        .environment(\.videoDetailSplitColumnOverlay, splitColumnOverlay)
        .environment(\.navigationHistoryContext, model.navigationHistory)
        .environment(\.navigationHistoryBackAction, model.navigationHistory != nil ? onNavigateBack : nil)
        .environment(
            \.videoDetailActionButtonStyle,
            dependencies.libraryStore.videoDetailActionButtonStyle
        )
    }
}

@MainActor
private extension View {
    func disablingRotationTransaction(_ isDisabled: Bool) -> some View {
        transaction { transaction in
            if isDisabled {
                transaction.animation = nil
            }
        }
    }
}

@MainActor
protocol VideoDetailRotationBridgeDelegate: AnyObject {
    func requestVideoDetailFullscreen()
    func requestVideoDetailExitFullscreen()
    func navigateBackFromVideoDetail()
}

/// SwiftUI 内容树的 UIKit 宿主。
///
/// 该控制器只负责承载 SwiftUI 和转发内容层回调；方向请求仍由外层
/// `VideoDetailRotationBridgeViewController` 统一处理。
@MainActor
final class VideoDetailSwiftUIContainerViewController: UIViewController {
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
                return self.runtimeSettings.swipeTabSwitchEnabled
                    && !self.rotationCoordinator.isAnyFullscreen
                    && !self.hasActiveSplitColumnOverlay
                    && !self.contentModel.contentState.suppressesInteractiveContentActions
                    && !self.contentModel.contentState.contentTapGuard.isSystemBackGestureActive
            },
            currentTab: { [weak self] in
                self?.currentSelectedContentTab ?? .detail
            },
            playerFrame: { [weak self] in
                self?.contentModel.visiblePlayerFrame ?? .zero
            },
            contentFrame: { [weak self] in
                self?.contentModel.contentFrame ?? .zero
            },
            onPrepareTargetScrollOffset: { [weak self] targetTab in
                self?.contentModel.prepareInteractiveSwipeTargetOffset(to: targetTab)
            },
            onCommitTab: { [weak self] targetTab in
                self?.commitHorizontalTabSwipe(to: targetTab)
            }
        )
    }()

    private lazy var splitSheetContainer: VideoDetailSplitColumnSheetContainerController = {
        VideoDetailSplitColumnSheetContainerController(
            overlay: splitColumnOverlay,
            viewModel: viewModel,
            dependencies: dependencies,
            submitReply: submitReply,
            onDismissCommentThreadRoute: { [weak self] in
                guard let self else { return }
                if case .commentThread = self.sheetRoute.wrappedValue {
                    self.sheetRoute.wrappedValue = nil
                }
            }
        )
    }()

    init(
        initialVideo: VideoItem,
        viewModel: VideoDetailViewModel,
        runtimeSettings: VideoDetailRuntimeSettingsStore,
        dependencies: AppDependencies,
        rotationCoordinator: PlaybackRotationCoordinator,
        openVideoOwnerRoute: ((VideoOwner) -> Void)?,
        selectedContentTab: Binding<VideoDetailContentTab>,
        sheetRoute: Binding<VideoDetailSheetRoute?> = .constant(nil),
        splitColumnOverlay: VideoDetailSplitColumnOverlayController = VideoDetailSplitColumnOverlayController(),
        submitReply: @escaping (DynamicCommentComposerTarget, String, [DynamicCommentImage]?) async throws -> Void = { _, _, _ in },
        onShowNetworkDiagnostics: @escaping () -> Void,
        onShowFavoriteFolders: @escaping () -> Void,
        onShowCoinPicker: @escaping () -> Void,
        onOpenCommentComposer: @escaping (Comment?) -> Void,
        onOpenDanmakuComposer: @escaping () -> Void = {},
        onShowDanmakuSettings: @escaping () -> Void,
        onPresentPlayerMoreControls: @escaping (PlayerStateViewModel, @escaping () -> Void) -> Void,
        onDismissPlayerMoreControls: @escaping () -> Void,
        onReply: @escaping (Comment) -> Void,
        onReplyInThread: ((Comment, Comment) -> Void)? = nil,
        onToggleDanmaku: @escaping () -> Void,
        onInlineOverlayBottomToolbarHiddenChange: @escaping (Bool) -> Void = { _ in },
        onStatusBarCoveredBySheetChange: @escaping (Bool) -> Void = { _ in },
        onPausedCollapsedToolbarVisibilityChange: @escaping (Bool) -> Void = { _ in },
        usesTransparentNavigationBar: Bool,
        onNavigateBack: @escaping () -> Void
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
            viewModel: viewModel,
            initialVideo: initialVideo,
            runtimeSettings: runtimeSettings,
            rotationCoordinator: rotationCoordinator,
            initialContentTab: selectedContentTab.wrappedValue
        )
        contentModel.onInlineOverlayBottomToolbarHiddenChange = onInlineOverlayBottomToolbarHiddenChange
        contentModel.onStatusBarCoveredBySheetChange = onStatusBarCoveredBySheetChange
        contentModel.onPausedCollapsedToolbarVisibilityChange = onPausedCollapsedToolbarVisibilityChange
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        addChild(hostingController)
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
        splitColumnOverlay.updateStackedBelowPlayerSheetMaxHeight(
            contentModel.stackedBelowPlayerSheetMaxHeight
        )
        contentModel.onSplitContentGeometryChange = { [weak self] frame, isSplitActive, heightFraction, stackedMaxHeight in
            guard let self else { return }
            self.splitColumnOverlay.updateStackedBelowPlayerSheetMaxHeight(stackedMaxHeight)
            self.splitSheetContainer.updateGeometry(
                frame: frame,
                isSplitActive: isSplitActive,
                sheetHeightFraction: heightFraction
            )
        }
        syncSplitSheetCommentThread()
        horizontalTabSwipeController.attach(to: view)
        runtimeSettings.$snapshot
            .map(\.swipeTabSwitchEnabled)
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] isEnabled in
                guard !isEnabled else { return }
                self?.horizontalTabSwipeController.cancelActiveTransition()
            }
            .store(in: &cancellables)
        #if DEBUG
            rotationDiagnosticsAccessibilityView.isAccessibilityElement = true
            rotationDiagnosticsAccessibilityView.accessibilityIdentifier = "ui.videoDetail.rotationDiagnostics"
            rotationDiagnosticsAccessibilityView.frame = CGRect(x: 0, y: 0, width: 1, height: 1)
            rotationDiagnosticsAccessibilityView.alpha = 0.01
            view.addSubview(rotationDiagnosticsAccessibilityView)
            playerFrameDiagnosticsAccessibilityView.isAccessibilityElement = true
            playerFrameDiagnosticsAccessibilityView.accessibilityIdentifier = "ui.videoDetail.playerFrame"
            playerFrameDiagnosticsAccessibilityView.isUserInteractionEnabled = false
            playerFrameDiagnosticsAccessibilityView.alpha = 0.01
            view.insertSubview(playerFrameDiagnosticsAccessibilityView, at: 0)
            contentModel.playerFrameUpdates
                .receive(on: RunLoop.main)
                .sink { [weak self] frame in
                    guard let self else { return }
                    self.playerFrameDiagnosticsAccessibilityView.frame = frame
                    self.playerFrameDiagnosticsAccessibilityView.accessibilityValue = "height=\(frame.height)"
                }
                .store(in: &cancellables)
            contentCoverDiagnosticsAccessibilityView.isAccessibilityElement = true
            contentCoverDiagnosticsAccessibilityView.accessibilityIdentifier = "ui.videoDetail.contentCoverFrame"
            contentCoverDiagnosticsAccessibilityView.isUserInteractionEnabled = false
            contentCoverDiagnosticsAccessibilityView.alpha = 0.01
            view.insertSubview(contentCoverDiagnosticsAccessibilityView, at: 0)
            contentModel.contentCoverUpdates
                .receive(on: RunLoop.main)
                .sink { [weak self] update in
                    guard let self else { return }
                    self.contentCoverDiagnosticsAccessibilityView.frame = update.frame
                    self.contentCoverDiagnosticsAccessibilityView.accessibilityValue =
                        "coverOffset=\(Int(update.coverOffset.rounded())) visibleTopY=\(Int(update.visibleTopY.rounded()))"
                }
                .store(in: &cancellables)
        #endif
        contentModel.$activePlayerViewModel
            .receive(on: RunLoop.main)
            .sink { [weak self] player in
                self?.playbackDiagnostics.observe(player: player)
            }
            .store(in: &cancellables)
        playbackDiagnostics.begin(
            metricsID: viewModel.detail.bvid,
            title: viewModel.detail.title
        )
        Task { await viewModel.load() }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        scheduleRootSafeAreaInsetsSyncIfNeeded()
    }

    private func scheduleRootSafeAreaInsetsSyncIfNeeded() {
        let insets = playerSafeAreaInsets
        let isPortraitContainer = isPortraitContainerBounds
        guard shouldConsiderSafeAreaInsetsUpdate(
            insets,
            isPortraitContainer: isPortraitContainer
        ) else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self,
                  self.playerSafeAreaInsets == insets
            else { return }
            self.contentModel.applySafeAreaInsetsIfAppropriate(
                insets,
                isPortraitContainer: self.isPortraitContainerBounds
            )
        }
    }

    private func syncRootSafeAreaInsetsImmediatelyIfNeeded() {
        guard view.window != nil,
              !rotationCoordinator.layoutLandscape,
              !rotationCoordinator.isPortraitFullscreen,
              !rotationCoordinator.isTransitioning,
              isPortraitContainerBounds
        else {
            view.setNeedsLayout()
            return
        }
        view.setNeedsLayout()
        view.layoutIfNeeded()
        contentModel.applySafeAreaInsetsIfAppropriate(
            playerSafeAreaInsets,
            isPortraitContainer: isPortraitContainerBounds
        )
    }

    private var isPortraitContainerBounds: Bool {
        guard view.bounds.width > 0 else { return false }
        if view.bounds.height >= view.bounds.width {
            return true
        }
        return AdaptiveLayoutPolicy.treatsLandscapeRotationAsSplitDetail(
            containerSize: view.bounds.size,
            traitCollection: traitCollection,
            adaptiveEnabled: true
        )
    }

    private func shouldConsiderSafeAreaInsetsUpdate(
        _ insets: UIEdgeInsets,
        isPortraitContainer: Bool
    ) -> Bool {
        guard contentModel.canApplySafeAreaInsets(insets, isPortraitContainer: isPortraitContainer) else {
            return false
        }
        return contentModel.rootSafeAreaInsets != insets
            || contentModel.contentState.bottomInset != insets.bottom
    }

    private var playerSafeAreaInsets: UIEdgeInsets {
        view.playbackSafeAreaInsets(
            underTransparentNavigationBar: usesTransparentNavigationBar
                || contentModel.isPausedCollapsedToolbarVisible
        )
    }

    var activePlayerViewModel: PlayerStateViewModel? {
        contentModel.activePlayerViewModel
    }

    var playerFrame: CGRect {
        contentModel.playerFrame
    }

    var currentSelectedContentTab: VideoDetailContentTab {
        contentModel.contentState.tabSwipeDriver.effectiveSelectedTab(
            fallback: selectedContentTab.wrappedValue
        )
    }

    func finalizeActiveTabSwipeIfNeeded() {
        contentModel.contentState.tabSwipeDriver.finalizeActiveAnimatorImmediatelyIfNeeded()
    }

    var isSwipeTabSwitchEnabled: Bool {
        runtimeSettings.swipeTabSwitchEnabled
    }

    var horizontalTabSwipeGestureRecognizer: UIPanGestureRecognizer {
        horizontalTabSwipeController.panGestureRecognizer
    }

    var isPortraitVideo: Bool {
        contentModel.videoAspectRatio < 0.9
    }

    func setSecondaryContentMounted(_ mounted: Bool) {
        contentModel.setSecondaryContentMounted(mounted)
    }

    func setBackgroundRenderFreezeActive(_ active: Bool) {
        contentModel.setBackgroundRenderFreezeActive(active)
    }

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

    func prepareForInPlaceFullscreenPortraitExit() {
        contentModel.prepareForInPlaceFullscreenPortraitExit()
    }

    func dismissPlayerMoreControls() {
        onDismissPlayerMoreControls()
    }

    func presentPlayerMoreControls(onDismiss: @escaping () -> Void) {
        guard let player = activePlayerViewModel else {
            onDismiss()
            return
        }
        onPresentPlayerMoreControls(player, onDismiss)
    }

    func updateNavigateBackAction(_ action: @escaping () -> Void) {
        onNavigateBack = action
    }

    var hasActiveSplitColumnOverlay: Bool {
        splitSheetContainer.hasVisibleOverlay || splitColumnOverlay.hasActiveOverlay
    }

    func navigateBack() {
        onNavigateBack()
    }

    func markSystemBackGestureShouldBegin() {
        contentModel.contentState.contentTapGuard.markSystemBackGestureShouldBegin()
    }

    func setSystemBackGestureActive(_ active: Bool) {
        contentModel.contentState.contentTapGuard.setSystemBackGestureActive(active)
    }

    func resetSystemBackGestureSuppression() {
        contentModel.contentState.contentTapGuard.reset()
    }

    func markRotationStarted(toLandscape: Bool) {
        playbackDiagnostics.markRotationStarted(toLandscape: toLandscape)
    }

    func markSystemTransitionEnded() {
        playbackDiagnostics.markSystemTransitionEnded()
    }

    func markRotationFinished(toLandscape: Bool, actualOrientation: String?) {
        playbackDiagnostics.markRotationFinished(
            toLandscape: toLandscape,
            actualOrientation: actualOrientation
        )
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
        // The outer toolbar belongs to a different SwiftUI root. Refresh the
        // retained host with its current binding when that toolbar changes tabs.
        // This preserves the hosting controller, model and player identities.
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
            viewModel: viewModel,
            model: contentModel,
            runtimeSettings: runtimeSettings,
            rotationCoordinator: rotationCoordinator,
            selectedContentTab: selectedContentTab,
            sheetRoute: sheetRoute,
            splitColumnOverlay: splitColumnOverlay,
            submitReply: submitReply,
            dependencies: dependencies,
            onShowNetworkDiagnostics: onShowNetworkDiagnostics,
            onShowFavoriteFolders: onShowFavoriteFolders,
            onShowCoinPicker: onShowCoinPicker,
            onOpenCommentComposer: onOpenCommentComposer,
            onReply: onReply,
            onReplyInThread: onReplyInThread,
            openVideoOwnerRoute: openVideoOwnerRoute,
            onShowMoreControls: { [weak self] onDismiss in
                self?.presentPlayerMoreControls(onDismiss: onDismiss)
                    ?? onDismiss()
            },
            onDismissMoreControls: onDismissPlayerMoreControls,
            onRequestFullscreen: { [weak self] in
                self?.rotationDelegate?.requestVideoDetailFullscreen()
            },
            onExitFullscreen: { [weak self] in
                self?.rotationDelegate?.requestVideoDetailExitFullscreen()
            },
            onToggleDanmaku: onToggleDanmaku,
            onShowDanmakuSettings: onShowDanmakuSettings,
            onOpenDanmakuComposer: onOpenDanmakuComposer,
            onNavigateBack: { [weak self] in
                self?.rotationDelegate?.navigateBackFromVideoDetail()
            }
        )
    }

    private func publishLatestRotationDiagnostic() {
        #if DEBUG
            guard let record = playbackDiagnostics.completedRotationRecords.last,
                let data = try? JSONEncoder().encode(record),
                let value = String(data: data, encoding: .utf8)
            else { return }
            rotationDiagnosticsAccessibilityView.accessibilityValue = value
        #endif
    }
}
