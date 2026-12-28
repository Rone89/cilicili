import AVFoundation
import AVKit
import Combine
import SwiftUI
import UIKit

struct VideoDetailShellOverlaySnapshot: Equatable {
    var historyVideo: VideoItem
    var recordsPlaybackHistory = true
    var historyCID: Int?
    var historyDuration: TimeInterval?
    var isDanmakuEnabled = true
    var isSwitchingPlayQuality = false
    var playbackContentMode: PlayerPlaybackContentMode = .video
    var isSwitchingVideoListenMode = false
    init(
        detail: VideoItem, recordsPlaybackHistory: Bool, selectedCID: Int?, isDanmakuEnabled: Bool,
        isSwitchingPlayQuality: Bool, playbackContentMode: PlayerPlaybackContentMode, isSwitchingVideoListenMode: Bool
    ) {
        self.historyVideo = detail
        self.recordsPlaybackHistory = recordsPlaybackHistory
        self.historyCID = recordsPlaybackHistory ? (selectedCID ?? detail.cid) : nil
        self.historyDuration = detail.duration.map(TimeInterval.init)
        self.isDanmakuEnabled = isDanmakuEnabled
        self.isSwitchingPlayQuality = isSwitchingPlayQuality
        self.playbackContentMode = playbackContentMode
        self.isSwitchingVideoListenMode = isSwitchingVideoListenMode
    }
}

@MainActor final class VideoDetailShellOverlayState: ObservableObject {
    @Published private(set) var snapshot: VideoDetailShellOverlaySnapshot
    private var isBareSurfaceTransitionActive = false
    private var pendingSnapshot: VideoDetailShellOverlaySnapshot?
    private weak var experimentState: VideoDetailPerformanceExperimentState?
    private var cancellables = Set<AnyCancellable>()
    init(detailViewModel: VideoDetailViewModel, experimentState: VideoDetailPerformanceExperimentState) {
        self.experimentState = experimentState
        self.snapshot = VideoDetailShellOverlaySnapshot(
            detail: detailViewModel.detail,
            recordsPlaybackHistory: detailViewModel.playbackOptions.recordsPlaybackHistory,
            selectedCID: detailViewModel.selectedCID, isDanmakuEnabled: detailViewModel.isDanmakuEnabled,
            isSwitchingPlayQuality: detailViewModel.isSwitchingPlayQuality,
            playbackContentMode: detailViewModel.playbackContentMode,
            isSwitchingVideoListenMode: detailViewModel.isSwitchingVideoListenMode)
        let playbackSnapshotPublisher = Publishers.CombineLatest4(
            detailViewModel.$detail, detailViewModel.$selectedCID, detailViewModel.$isDanmakuEnabled,
            detailViewModel.$isSwitchingPlayQuality)
        let listenModePublisher = detailViewModel.$playbackContentMode.combineLatest(
            detailViewModel.$isSwitchingVideoListenMode)
        Publishers.CombineLatest(playbackSnapshotPublisher, listenModePublisher).map { playback, listenMode in
            let (detail, selectedCID, isDanmakuEnabled, isSwitchingPlayQuality) = playback
            let (playbackContentMode, isSwitchingVideoListenMode) = listenMode
            return VideoDetailShellOverlaySnapshot(
                detail: detail, recordsPlaybackHistory: detailViewModel.playbackOptions.recordsPlaybackHistory,
                selectedCID: selectedCID, isDanmakuEnabled: isDanmakuEnabled,
                isSwitchingPlayQuality: isSwitchingPlayQuality, playbackContentMode: playbackContentMode,
                isSwitchingVideoListenMode: isSwitchingVideoListenMode)
        }.removeDuplicates().sink { [weak self] snapshot in self?.receive(snapshot) }.store(in: &cancellables)
    }
    func setBareSurfaceTransitionActive(_ active: Bool) {
        guard isBareSurfaceTransitionActive != active else { return }
        isBareSurfaceTransitionActive = active
        if !active { flushPendingSnapshot() }
    }
    private func receive(_ nextSnapshot: VideoDetailShellOverlaySnapshot) {
        guard nextSnapshot != snapshot else { return }
        if isBareSurfaceTransitionActive {
            pendingSnapshot = nextSnapshot
            experimentState?.recordOverlayDeferred()
            return
        }
        snapshot = nextSnapshot
        experimentState?.recordOverlayPublish()
    }
    private func flushPendingSnapshot() {
        guard let pendingSnapshot else { return }
        self.pendingSnapshot = nil
        guard pendingSnapshot != snapshot else { return }
        snapshot = pendingSnapshot
        experimentState?.recordOverlayFlush()
    }
}

struct SurfaceOnlyPlayerOverlayRoot: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appContentColorScheme) private var appContentColorScheme
    @Environment(\.colorScheme) private var inheritedColorScheme
    let detailViewModel: VideoDetailViewModel
    @ObservedObject var state: VideoDetailShellSurfaceHost.State
    @ObservedObject var playbackControlsVisibility: PlayerPlaybackControlsVisibilityModel
    @ObservedObject var rotationCoordinator: PlaybackRotationCoordinator
    @ObservedObject var overlayState: VideoDetailShellOverlayState
    let experimentState: VideoDetailPerformanceExperimentState
    @ObservedObject var runtimeSettings: VideoDetailRuntimeSettingsStore
    let dependencies: AppDependencies
    let libraryStore: LibraryStore
    let onShowMoreControls: (@escaping () -> Void) -> Void
    let onDismissMoreControls: () -> Void
    let onToggleDanmaku: () -> Void
    let onShowDanmakuSettings: () -> Void
    let onOpenDanmakuComposer: () -> Void
    let onRequestFullscreen: () -> Void
    let onExitFullscreen: () -> Void
    @StateObject private var surfaceState: PlayerSurfaceStateModel
    @StateObject private var rotationTransitionSnapshotModel = PlayerRotationTransitionSnapshotModel()
    @StateObject private var seekTransitionSnapshotModel = PlayerRotationTransitionSnapshotModel()
    @StateObject private var appBackgroundRecoverySnapshotModel = PlayerRotationTransitionSnapshotModel()
    @StateObject private var speedBoostModel = PlayerSpeedBoostModel()
    @StateObject private var seekPreviewBox = PlayerSeekPreviewModelBox()
    @StateObject private var playbackProgressCoordinator = PlayerPlaybackProgressCoordinator()
    private var seekPreviewModel: PlayerSeekPreviewModel { seekPreviewBox.model }
    @StateObject private var progressReporter = PlayerPlaybackProgressReporter()
    @State private var lastPreparedScrubProgress = -1.0
    @State private var isMoreControlsPresented = false
    @State private var portraitMoreControlsRequestID: UUID?
    @State private var isMoreControlsButtonPressed = false
    @State private var isVideoListenQueuePresented = false
    @State private var isQualitySelectionPresented = false
    @State private var isPortraitCastPresented = false
    @State private var isPortraitCommentsPresented = false
    @State private var pendingPortraitCastAfterFullscreenExit = false
    @State private var pendingPortraitCastTask: Task<Void, Never>?
    @State private var hasSelectableSubtitleTracks = false
    @StateObject private var screenLockModel = PlayerFullscreenScreenLockModel()
    @State private var isScreenLocked = false
    @State private var isUserProgressScrubbing = false
    @State private var portraitFeedDuoBarAxis: DuoBarAxisPreference
    @State private var portraitFeedVerticalRailTrailingInset: CGFloat = 0
    private var viewModel: PlayerStateViewModel { state.playerViewModel }
    private var overlaySnapshot: VideoDetailShellOverlaySnapshot { overlayState.snapshot }
    private var isBareSurfaceTransitionActive: Bool { state.isBareSurfaceTransitionActive }
    private var retainsChromeDuringBareSurfaceTransition: Bool { state.retainsChromeDuringBareSurfaceTransition }
    private var isCollapsedChromeActive: Bool { state.isCollapsedChromeActive }
    private var videoAspectRatio: CGFloat { state.videoAspectRatio }
    private var danmakuCanvasSize: CGSize? { state.danmakuCanvasSize }
    private var isLandscape: Bool { rotationCoordinator.chromeLandscape }
    private var isPortraitFullscreen: Bool { rotationCoordinator.isPortraitFullscreen }
    /// The home portrait player (Issue #78): fullscreen while the phone is upright, with paging gestures.
    private var isPortraitFeedChromeActive: Bool {
        isPortraitFullscreen && !isLandscape && !isAudioOnlyPlayback && detailViewModel.isPortraitFeedPresentationActive
    }
    /// Unified minimal portrait layout (top `⌄`/`⚙️`, native `.bottomBar`, no inline playback button row, regular
    /// progress bar, and Option-A centered 「全屏观看」 pill for landscape sources). Applies to swipe-feed, home
    /// automatic portrait videos, home portrait mode, and detail portrait mode; vertical swiping stays gated by
    /// `allowsVerticalPaging`.
    private var isPortraitSwipeFeedActive: Bool {
        PortraitFeedChromePolicy.usesUnifiedPortraitToolbarLayout(
            isPortraitFeedActive: isPortraitFeedChromeActive,
            allowsVerticalPaging: detailViewModel.portraitFeed?.allowsVerticalPaging == true)
    }
    private func isPortraitFeedVerticalRailActive(for containerSize: CGSize = .zero) -> Bool {
        guard isPortraitSwipeFeedActive,
            let window = UIApplication.shared.playbackDetailForegroundKeyWindow
        else { return false }
        let resolvedSize = (containerSize.width > 1 && containerSize.height > 1) ? containerSize : window.bounds.size
        let idiom = window.traitCollection.userInterfaceIdiom
        let disablesVertical = AdaptiveLayoutPolicy.disablesDuoVerticalBar(
            for: window, containerSize: resolvedSize,
            userInterfaceIdiom: idiom,
            barAxis: portraitFeedDuoBarAxis)
        guard !disablesVertical else { return false }
        if AdaptiveLayoutPolicy.isDuoDisplay(containerSize: resolvedSize, userInterfaceIdiom: idiom) {
            return AdaptiveLayoutPolicy.supportsDuoNativeVerticalBar(
                containerSize: resolvedSize,
                userInterfaceIdiom: idiom)
        }
        return AdaptiveLayoutPolicy.usesVerticalTrailingChromeRail(for: window)
    }
    private func portraitFeedControlsTrailingInset(for containerSize: CGSize = .zero) -> CGFloat {
        PortraitFeedChromePolicy.swipeFeedTrailingClearance(
            usesVerticalRightRail: isPortraitFeedVerticalRailActive(for: containerSize),
            detectedTrailingSafeInset: portraitFeedVerticalRailTrailingInset)
    }
    private struct PortraitFeedTopToolbarSyncState: Equatable {
        let isActive: Bool
        let isSwipeFeedMode: Bool
        let showsHomePageSwitcher: Bool
        let isVisible: Bool
        let interactionCounts: PortraitFeedInteractionCounts?
    }
    private var portraitFeedTopToolbarSyncState: PortraitFeedTopToolbarSyncState {
        let isActive = isPortraitFeedChromeActive
            && !isBareSurfaceTransitionActive
            && !state.isFullscreenStageLoaned
            && !rotationCoordinator.isSystemRotationTransitioning
        let allowsVerticalPaging = detailViewModel.portraitFeed?.allowsVerticalPaging == true
        let isSwipeFeedMode = PortraitFeedChromePolicy.usesUnifiedPortraitToolbarLayout(
            isPortraitFeedActive: isActive,
            allowsVerticalPaging: allowsVerticalPaging)
        let showsHomePageSwitcher = PortraitFeedChromePolicy.showsHomePageSwitcher(
            isPortraitFeedActive: isActive,
            allowsVerticalPaging: allowsVerticalPaging)
        let isVisible = isActive
            && !isScreenLocked
            && keepsChromeMounted
            && !isCollapsedChromeActive
            && playbackControlsVisibility.acceptsHitTesting
            && !isUserProgressScrubbing
        let showsCounts = VideoDetailActionStripLayoutPolicy.effectiveShowsActionCounts(
            settingEnabled: runtimeSettings.isBound
                ? runtimeSettings.showsActionCounts : libraryStore.showsVideoDetailActionCounts,
            userInterfaceIdiom: UIDevice.current.userInterfaceIdiom)
        let counts = isSwipeFeedMode
            ? PortraitFeedInteractionCounts(enabled: showsCounts, stat: overlaySnapshot.historyVideo.stat) : nil
        return PortraitFeedTopToolbarSyncState(
            isActive: isActive, isSwipeFeedMode: isSwipeFeedMode, showsHomePageSwitcher: showsHomePageSwitcher,
            isVisible: isVisible, interactionCounts: counts)
    }
    private func bindPortraitFeedToolbarActions(to model: PortraitFeedTopToolbarModel) {
        let fallbackVideo = detailViewModel.detail
        model.onCollapse = onExitFullscreen
        model.onPrepareOpenDetailRoute = { [weak detailViewModel] in
            guard let detailViewModel else { return (fallbackVideo, nil) }
            let currentVideo = detailViewModel.detail
            let resume = detailViewModel.currentPlaybackResumeTime()
            detailViewModel.markRelatedVideoNavigation()
            return (currentVideo, resume > 0.25 ? resume : nil)
        }
        model.onPrepareExitToRootPage = { [weak detailViewModel] in
            detailViewModel?.markExitingVideoDetailRoute()
            detailViewModel?.stopPlaybackForNavigation()
        }
        model.onPreparePushOverlayRoute = { [weak detailViewModel] in
            detailViewModel?.markRelatedVideoNavigation()
        }
        model.onCast = presentCast
        model.onShowMoreControls = presentMoreControls
        model.onBack = { [weak detailViewModel] in
            if let navigateBack = detailViewModel?.portraitFeedDetailActions?.navigateBack {
                navigateBack()
            } else {
                onExitFullscreen()
            }
        }
        model.onLike = { [weak detailViewModel] in detailViewModel?.togglePortraitFeedLike() }
        model.onComment = { [weak detailViewModel] in detailViewModel?.showPortraitFeedComments() }
        model.onCoin = { [weak playbackControlsVisibility, weak detailViewModel] in
            playbackControlsVisibility?.scheduleAutoHide(showsPlaybackControls: true, isLayoutTransitioning: false)
            detailViewModel?.portraitFeedDetailActions?.showCoinPicker()
        }
        model.onFavorite = { [weak playbackControlsVisibility, weak detailViewModel] in
            playbackControlsVisibility?.scheduleAutoHide(showsPlaybackControls: true, isLayoutTransitioning: false)
            detailViewModel?.portraitFeedDetailActions?.showFavoriteFolders()
        }
        model.onOpenDanmakuComposer = onOpenDanmakuComposer
    }
    private func syncPortraitFeedTopToolbar(_ state: PortraitFeedTopToolbarSyncState) {
        let model = detailViewModel.portraitFeedTopToolbarModel
        bindPortraitFeedToolbarActions(to: model)
        model.update(
            isPortraitFeedActive: state.isActive, isSwipeFeedMode: state.isSwipeFeedMode,
            showsHomePageSwitcher: state.showsHomePageSwitcher, isVisible: state.isVisible,
            interactionCounts: state.interactionCounts)
    }
    private var controlsVisibilityMode: PlayerPlaybackControlsVisibilityModel.Mode {
        guard isPortraitFeedChromeActive, keepsChromeMounted, !isBareSurfaceTransitionActive,
            !state.isFullscreenStageLoaned, !rotationCoordinator.isSystemRotationTransitioning, !isCollapsedChromeActive
        else { return .automatic }
        // Portrait playback keeps controls visible by default and toggles show/hide on single tap.
        return .pinned
    }
    /// Landscape sources get a rotate button and a top-leading collapse chevron instead of the collapse button.
    private var portraitFeedShowsRotateControl: Bool {
        isPortraitFeedChromeActive && videoAspectRatio > PortraitFeedChromePolicy.landscapeAspectRatioThreshold
    }
    private var portraitFeedGestures: PlayerSurfacePortraitFeedGestures? {
        guard isPortraitFeedChromeActive, let session = detailViewModel.portraitFeed, session.allowsVerticalPaging
        else { return nil }
        return PlayerSurfacePortraitFeedGestures(
            onPagingBegan: { session.beginPagingGesture() },
            onPagingChanged: { session.updatePagingGesture(translationY: $0) },
            onPagingEnded: { session.endPagingGesture(translationY: $0, velocityY: $1, cancelled: $2) },
            onAccessibilityPage: { session.page($0) })
    }
    /// Bottom toolbar for the single-video portrait player: leading back button plus a shared glass capsule for like,
    /// comments, coin and favorite. Swipe-feed mode mounts these actions directly in iOS's native `.bottomBar`.
    private var portraitFeedBottomToolbarAccessory: AnyView? {
        guard isPortraitFeedChromeActive, !isPortraitSwipeFeedActive, !isScreenLocked else { return nil }
        let detailViewModel = detailViewModel
        let actions = detailViewModel.portraitFeedDetailActions
        let showsCounts = VideoDetailActionStripLayoutPolicy.effectiveShowsActionCounts(
            settingEnabled: runtimeSettings.isBound
                ? runtimeSettings.showsActionCounts : libraryStore.showsVideoDetailActionCounts,
            userInterfaceIdiom: UIDevice.current.userInterfaceIdiom)
        return AnyView(
            PortraitFeedBottomToolbar(
                store: detailViewModel.interactionRenderStore,
                counts: PortraitFeedInteractionCounts(enabled: showsCounts, stat: overlaySnapshot.historyVideo.stat),
                onBack: {
                    if let navigateBack = actions?.navigateBack {
                        navigateBack()
                    } else {
                        onExitFullscreen()
                    }
                },
                onLike: { detailViewModel.togglePortraitFeedLike() },
                onComment: { detailViewModel.showPortraitFeedComments() },
                onCoin: {
                    playbackControlsVisibility.scheduleAutoHide(showsPlaybackControls: true, isLayoutTransitioning: false)
                    actions?.showCoinPicker()
                },
                onFavorite: {
                    playbackControlsVisibility.scheduleAutoHide(showsPlaybackControls: true, isLayoutTransitioning: false)
                    actions?.showFavoriteFolders()
                }))
    }
    /// The detail player's 竖屏 button, next to fullscreen: shown only when returning from portrait fullscreen
    /// (`detailViewModel.portraitFeed != nil`) or when Home mode is `.classic` on a portrait video.
    private var portraitFeedEntry: PlayerPortraitFeedEntry? {
        guard !isPortraitFullscreen, !isLandscape, !isAudioOnlyPlayback,
            PortraitFeedChromePolicy.showsDetailPortraitEntry(
                mode: libraryStore.homeVideoPlaybackMode,
                hasExistingPortraitSession: detailViewModel.portraitFeed != nil
                    || detailViewModel.returnsToPortraitSwipeFeedOnPop,
                videoAspectRatio: videoAspectRatio),
            detailViewModel.canEnterPortraitFeedPresentation,
            let enter = detailViewModel.portraitFeedDetailActions?.enterPortraitFeed,
            (detailViewModel.portraitFeed?.allowsVerticalPaging == true
                || detailViewModel.returnsToPortraitSwipeFeedOnPop)
                ? HomePortraitPlaybackPolicy.isPortraitSwipeFeedEligibleEnvironment(
                    window: UIApplication.shared.playbackDetailForegroundKeyWindow)
                : HomePortraitPlaybackPolicy.isEligibleEnvironment(
                    window: UIApplication.shared.playbackDetailForegroundKeyWindow)
        else { return nil }
        return PlayerPortraitFeedEntry(action: enter)
    }
    /// Upright fullscreen covers the status bar, so the speed and buffering indicators at the top move below the
    /// camera housing (Dynamic Island or notch) instead of sitting under it.
    private func surfaceOverlayChromeState(
        _ chromeState: BiliPlayerSurfaceChromeState, context: BiliPlayerViewRenderContext,
        renderState: BiliPlayerViewRenderState, containerSize: CGSize
    ) -> BiliPlayerSurfaceChromeState {
        guard isPortraitFullscreen, !isLandscape,
            let safeTop = UIApplication.shared.playbackDetailForegroundKeyWindow?.safeAreaInsets.top, safeTop > 0
        else { return chromeState }
        return surfaceChromeState(
            context: context, renderState: renderState,
            contentInsets: EdgeInsets(top: safeTop, leading: 0, bottom: 0, trailing: 0),
            containerSize: containerSize)
    }
    private var portraitFeedUploaderAccessory: AnyView? {
        guard isPortraitFeedChromeActive else { return nil }
        let detailViewModel = detailViewModel
        return AnyView(
            PortraitFeedUploaderRow(
                store: detailViewModel.descriptionRenderStore, interactionStore: detailViewModel.interactionRenderStore,
                onFollow: {
                    playbackControlsVisibility.scheduleAutoHide(showsPlaybackControls: true, isLayoutTransitioning: false)
                    detailViewModel.followFromPortraitFeed()
                },
                onFollowMID: { mid in
                    playbackControlsVisibility.scheduleAutoHide(showsPlaybackControls: true, isLayoutTransitioning: false)
                    detailViewModel.followFromPortraitFeed(mid: mid)
                },
                onOpenSpace: { owner in detailViewModel.portraitFeedDetailActions?.openUploaderSpace(owner) },
                pagingGestures: portraitFeedGestures,
                maximumExpandedTitleHeight: PortraitFeedTitleExpansion.maximumExpandedHeight(
                    containerHeight: UIApplication.shared.playbackDetailForegroundKeyWindow?.bounds.height ?? 0),
                onTitleExpansionChanged: { isExpanded in
                    playbackControlsVisibility.setReadingHold(isExpanded, showsPlaybackControls: true)
                }))
    }
    private var portraitFeedFullscreenToggleOverride: PlayerFullscreenToggleOverride? {
        guard portraitFeedShowsRotateControl else { return nil }
        let onRequestFullscreen = onRequestFullscreen
        return PlayerFullscreenToggleOverride(
            systemName: PortraitFeedChromePolicy.rotateSymbolName, accessibilityLabel: "横屏全屏播放",
            accessibilityIdentifier: "ui.player.portraitFeed.rotate", action: onRequestFullscreen)
    }
    init(
        detailViewModel: VideoDetailViewModel, state: VideoDetailShellSurfaceHost.State,
        playbackControlsVisibility: PlayerPlaybackControlsVisibilityModel,
        rotationCoordinator: PlaybackRotationCoordinator, overlayState: VideoDetailShellOverlayState,
        experimentState: VideoDetailPerformanceExperimentState, runtimeSettings: VideoDetailRuntimeSettingsStore,
        dependencies: AppDependencies, onShowMoreControls: @escaping (@escaping () -> Void) -> Void,
        onDismissMoreControls: @escaping () -> Void, onToggleDanmaku: @escaping () -> Void,
        onShowDanmakuSettings: @escaping () -> Void, onOpenDanmakuComposer: @escaping () -> Void = {},
        onRequestFullscreen: @escaping () -> Void, onExitFullscreen: @escaping () -> Void
    ) {
        self.detailViewModel = detailViewModel
        self.state = state
        self.playbackControlsVisibility = playbackControlsVisibility
        self.rotationCoordinator = rotationCoordinator
        self.overlayState = overlayState
        self.experimentState = experimentState
        self.runtimeSettings = runtimeSettings
        self.dependencies = dependencies
        self.libraryStore = dependencies.libraryStore
        self.onShowMoreControls = onShowMoreControls
        self.onDismissMoreControls = onDismissMoreControls
        self.onToggleDanmaku = onToggleDanmaku
        self.onShowDanmakuSettings = onShowDanmakuSettings
        self.onOpenDanmakuComposer = onOpenDanmakuComposer
        self.onRequestFullscreen = onRequestFullscreen
        self.onExitFullscreen = onExitFullscreen
        _surfaceState = StateObject(wrappedValue: PlayerSurfaceStateModel(viewModel: state.playerViewModel))
        _portraitFeedDuoBarAxis = State(initialValue: dependencies.libraryStore.duoBarAxis)
    }
    var body: some View {
        let context = runtimeContext
        let renderContext = context.renderContext
        let renderState = BiliPlayerViewRenderState(
            context: renderContext, verticalSizeClass: verticalSizeClass, horizontalSizeClass: horizontalSizeClass)
        let visibilityActions = renderState.visibilityActions
        let speedActions = renderState.speedBoostActions
        let nativeActions = BiliPlayerNativeControlsActionBuilder(
            viewModel: viewModel, configuration: renderContext.configuration, visibilityActions: visibilityActions,
            seekPreviewModel: renderContext.seekPreviewModel, seekPreviewAPI: renderContext.seekPreviewAPI,
            seekPreviewContext: renderContext.seekPreviewContext, holdCurrentFrameForSeek: holdCurrentFrameForSeek,
            prepareUserSeekWarmup: prepareUserSeekWarmupIfNeeded,
            resetPreparedScrubProgress: { lastPreparedScrubProgress = -1 },
            isFullscreenActiveOverride: isPortraitFullscreen ? true : nil
        ).actions
        let shouldKeepChromeMounted = keepsChromeMounted && !isCollapsedChromeActive
        GeometryReader { proxy in
            let videoInsets = visibleVideoInsets(in: proxy.size)
            let usesPortraitPictureInsets = isPortraitFullscreen && !isPortraitFeedChromeActive
                && videoAspectRatio <= PortraitFeedChromePolicy.landscapeAspectRatioThreshold
            let controlInsets = usesPortraitPictureInsets
                ? videoInsets
                : EdgeInsets(
                    top: 0, leading: 0, bottom: 0, trailing: portraitFeedControlsTrailingInset(for: proxy.size))
            let dynamicMetrics = isPortraitFeedChromeActive
                ? PlayerNativeControlMetrics.portrait
                : PlayerNativeControlMetrics.adaptive(
                    for: proxy.size, horizontalSizeClass: horizontalSizeClass, verticalSizeClass: verticalSizeClass,
                    isFullscreen: fullscreenMode != nil || renderContext.configuration.isFullscreenActive,
                    isLandscapeFullscreen: fullscreenMode?.isLandscape == true, isLive: false)
            let chromeState = surfaceChromeState(
                context: renderContext, renderState: renderState, contentInsets: controlInsets, containerSize: proxy.size)
            ZStack {
                if isAudioOnlyPlayback {
                    VideoListenArtworkLayer(
                        video: overlaySnapshot.historyVideo,
                        isLandscape: isLandscape,
                        sleepTimerOption: detailViewModel.videoListenSleepTimerOption,
                        sleepTimerDeadline: detailViewModel.videoListenSleepTimerDeadline
                    )
                    .allowsHitTesting(false)
                    .zIndex(0.5)
                }
                if shouldKeepChromeMounted {
                    Group {
                        BiliPlayerSurfaceGestureLayerHost(
                            content: Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity),
                            visibilityActions: visibilityActions, speedBoostActions: speedActions, viewModel: viewModel,
                            allowsDoubleTapPlaybackToggle: true, seekPreviewModel: renderContext.seekPreviewModel,
                            seekPreviewAPI: renderContext.seekPreviewAPI,
                            seekPreviewContext: renderContext.seekPreviewContext,
                            holdCurrentFrameForSeek: holdCurrentFrameForSeek,
                            prepareUserSeekWarmup: prepareUserSeekWarmupIfNeeded,
                            resetPreparedScrubProgress: { lastPreparedScrubProgress = -1 },
                            isFullscreenActive: isPortraitFullscreen
                                ? true : renderContext.configuration.isFullscreenActive,
                            isScreenLocked: isScreenLocked,
                            onLockedSingleTap: { screenLockModel.toggleUnlockButtonVisibility() },
                            onRequestFullscreen: renderContext.configuration.onRequestFullscreen,
                            onExitFullscreen: renderContext.configuration.onExitFullscreen,
                            portraitFeedGestures: portraitFeedGestures,
                            isPortraitFeedActive: isPortraitFeedChromeActive,
                            isLandscapeFullscreen: isLandscape || fullscreenMode?.isLandscape == true
                        ).zIndex(1)
                        BiliPlayerSurfaceOverlayLayer(
                            state: surfaceOverlayChromeState(
                                chromeState, context: renderContext, renderState: renderState,
                                containerSize: proxy.size),
                            speedBoostModel: renderContext.speedBoostModel,
                            seekPreviewModel: renderContext.seekPreviewModel,
                            hidesLockedSpeedBoostIndicator: dependencies.libraryStore.hidesLockedSpeedBoostIndicator,
                            onUnlockSpeedBoost: speedActions.unlock
                        ).zIndex(2)
                        if isPortraitFeedChromeActive, !isScreenLocked {
                            let safeInsets = fullscreenSafeAreaInsets()
                            PortraitFeedLegibilityScrim(
                                topSafeInset: safeInsets.top, bottomSafeInset: safeInsets.bottom
                            )
                            .opacity(renderState.showsActivePlaybackControls ? playbackControlsVisibility.opacity : 0)
                            .zIndex(2.5)
                        }
                        BiliPlayerControlsOverlayLayer(
                            state: chromeState,
                            playbackControls: AnyView(
                                BiliPlayerNativeControlsHost(
                                    context: renderContext, renderState: renderState, actions: nativeActions,
                                    progressStyle: resolvedProgressStyle,
                                    isFullscreenActiveOverride: isPortraitFullscreen ? true : nil,
                                    usesEnvironmentControlMetrics: true)), usesFullscreenSafeArea: isPortraitFullscreen,
                            usesEdgeToEdgeBottomProgress: usesUnifiedBottomProgressBar,
                            scrubState: renderContext.seekPreviewModel.scrubState,
                            allowsProgressOnlyOverlay: renderContext.configuration.showsPlaybackControls
                        ).environment(\.playerNativeControlMetrics, dynamicMetrics)
                            .environment(\.playerFullscreenToggleOverride, portraitFeedFullscreenToggleOverride)
                            .environment(\.playerPortraitFeedEntry, portraitFeedEntry)
                            .environment(\.playerControlsTopAccessory, portraitFeedUploaderAccessory)
                            .environment(\.playerControlsBottomAccessory, portraitFeedBottomToolbarAccessory)
                            .environment(
                                \.playerHidesFullscreenToggle,
                                isPortraitFeedChromeActive && !portraitFeedShowsRotateControl)
                            .environment(\.playerHidesControlButtonRow, isPortraitSwipeFeedActive)
                            .environment(
                                \.playerProgressCompactTrack,
                                isPortraitFeedChromeActive && !isPortraitSwipeFeedActive)
                            .zIndex(3)
                        if isPortraitSwipeFeedActive, portraitFeedShowsRotateControl, !isScreenLocked,
                            !isUserProgressScrubbing, renderState.showsActivePlaybackControls
                        {
                            let safeBottom = fullscreenSafeAreaInsets().bottom
                            let bottomBarReserve = PortraitFeedChromePolicy.swipeFeedBottomClearance(
                                usesVerticalRightRail: isPortraitFeedVerticalRailActive(for: proxy.size))
                            let bottomReserve = safeBottom + bottomBarReserve + 150
                            if let buttonTop = PortraitFeedChromePolicy.landscapeFullscreenButtonTop(
                                containerSize: proxy.size, aspectRatio: videoAspectRatio,
                                bottomOverlayReserve: bottomReserve)
                            {
                                PortraitFeedLandscapeFullscreenButton(action: onRequestFullscreen)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                                    .padding(.top, max(0, buttonTop - 5))
                                    .opacity(playbackControlsVisibility.opacity)
                                    .allowsHitTesting(playbackControlsVisibility.acceptsHitTesting)
                                    .zIndex(3.5)
                            }
                        }
                        if isPortraitSwipeFeedActive, !isScreenLocked, !isCollapsedChromeActive,
                            !isBareSurfaceTransitionActive, !showsCenterPlaybackControl,
                            surfaceState.hasPresentedPlayback, !surfaceState.isPlaying, !surfaceState.isBuffering,
                            !surfaceState.isUserSeeking, surfaceState.errorMessage == nil
                        {
                            let lift = PortraitFeedChromePolicy.videoLift(
                                containerSize: proxy.size, aspectRatio: videoAspectRatio)
                            PortraitFeedPausedCenterPlayButton {
                                playbackControlsVisibility.markInteraction(
                                    keepsVisible: false, showsPlaybackControls: keepsChromeMounted,
                                    isLayoutTransitioning: isBareSurfaceTransitionActive)
                                viewModel.play()
                            }
                            .offset(y: -lift)
                            .zIndex(4)
                        }
                        // The portrait player has no screen lock (per review); landscape fullscreen keeps it.
                        PlayerFullscreenScreenLockOverlay(
                            isFullscreenActive: isFullscreenOverlayActive && !isAudioOnlyPlayback
                                && !isPortraitFeedChromeActive,
                            isLocked: isScreenLocked,
                            isUnlockButtonVisible: screenLockModel.isUnlockButtonVisible,
                            showsPlaybackControls: renderState.showsActivePlaybackControls,
                            playbackControlsOpacity: playbackControlsVisibility.opacity,
                            playbackControlsAllowsHitTesting: playbackControlsVisibility.acceptsHitTesting,
                            onToggleLock: toggleFullscreenScreenLock
                        ).environment(\.playerNativeControlMetrics, dynamicMetrics).zIndex(4.5)
                        if isAudioOnlyPlayback { persistentMoreControlsButton(contentInsets: videoInsets) }
                        if runtimeSettings.playerPerformanceOverlayEnabled {
                            performanceOverlay(contentInsets: videoInsets, in: proxy.size).zIndex(8)
                        }
                        let rotationReportMetricsID = overlaySnapshot.historyVideo.bvid
                        if runtimeSettings.videoRotationFrameReportOverlayEnabled, !rotationReportMetricsID.isEmpty {
                            VideoRotationFrameReportFloatingWindow(
                                metricsID: rotationReportMetricsID, contentInsets: videoInsets
                            ).zIndex(8.5)
                        }
                        DanmakuStabilityFloatingHUD(contentInsets: videoInsets, isLandscape: isLandscape).zIndex(8.6)
                        if isLandscape, isMoreControlsPresented {
                            SurfaceOnlyLandscapeMoreControlsOverlay(
                                detailViewModel: detailViewModel, viewModel: viewModel, libraryStore: libraryStore,
                                qualityStore: detailViewModel.playbackRenderStore.qualityControlStore,
                                selectPlayVariant: { detailViewModel.selectPlayVariant($0) },
                                onToggleDanmaku: onToggleDanmaku,
                                close: {
                                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.28)) {
                                        isMoreControlsPresented = false
                                    }
                                }
                            ).zIndex(9)
                        }
                    }.opacity(isBareSurfaceTransitionActive ? 0 : 1).allowsHitTesting(!isBareSurfaceTransitionActive)
                }
                if showsCenterPlaybackControl { centerPlaybackControl.zIndex(5) }
                PlayerActiveCastPlaceholderOverlay(
                    isFullscreen: isFullscreenOverlayActive || isBareSurfaceTransitionActive,
                    isAudioOnly: isAudioOnlyPlayback,
                    isCastPagePresented: isPortraitCastPresented,
                    localPlayer: viewModel,
                    onReturnToCastPage: presentCast,
                    onExitCastToLocal: { resumeTime in
                        if let resumeTime, resumeTime > 1 {
                            let duration = viewModel.playbackClock.duration ?? viewModel.displayDuration ?? 0
                            if duration > 0 {
                                let progress = min(max(resumeTime / duration, 0), 1)
                                viewModel.seek(to: progress)
                            }
                        }
                        viewModel.play()
                    }
                ).zIndex(6.5)
                if !isAudioOnlyPlayback {
                    VideoDetailPlayerSurfaceSubtitleLayer(
                        store: detailViewModel.subtitleRenderStore, controlsVisibility: playbackControlsVisibility,
                        clock: viewModel.playbackClock, cid: detailViewModel.selectedCID,
                        isFullscreen: configuration.isFullscreenActive, contentInsets: videoInsets,
                        loadTracks: { await detailViewModel.loadSubtitleTracksForCurrentVideo() }
                    ).allowsHitTesting(false).zIndex(2.55)
                }
            }.playerOfflineNotice(
                isBuffering: chromeState.isBuffering,
                isPresented: shouldKeepChromeMounted && !isBareSurfaceTransitionActive,
                bottomInset: chromeState.contentInsets.bottom)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.clear).background {
            PlaybackDetailPlayerReadinessProbe(
                playerViewModel: viewModel, context: .video(overlaySnapshot.historyVideo))
        }.environmentObject(dependencies).environmentObject(libraryStore).environment(libraryStore).environment(
            \.appThemeTintColor, runtimeSettings.appTintColor
        ).environment(\.commentBodyCollapseLineLimit, runtimeSettings.commentBodyCollapseLineLimit).environment(
            \.commentInlineReplyExpandThreshold, runtimeSettings.commentInlineReplyExpandThreshold
        ).biliPlayerLifecycle(
            isFullscreenActive: configuration.isFullscreenActive, presentation: configuration.presentation,
            isLayoutTransitioning: configuration.isLayoutTransitioning,
            isSecondaryControlsPresented: configuration.isSecondaryControlsPresented,
            isPictureInPictureEnabled: effectivePictureInPictureEnabled, actions: context.lifecycleActions
        ).onAppear {
            if !isAudioOnlyPlayback { detailViewModel.scheduleDanmakuLoadIfNeeded() }
            syncPortraitFeedTopToolbar(portraitFeedTopToolbarSyncState)
        }.onDisappear {
            setQualitySelectionPresented(false)
            setCastSelectionPresented(false)
            pendingPortraitCastAfterFullscreenExit = false
            pendingPortraitCastTask?.cancel()
            pendingPortraitCastTask = nil
            resetFullscreenScreenLockIfNeeded(force: true)
            detailViewModel.portraitFeedTopToolbarModel.update(
                isPortraitFeedActive: false, isSwipeFeedMode: false, showsHomePageSwitcher: false, isVisible: false,
                interactionCounts: nil)
        }.onChange(of: controlsVisibilityMode, initial: true) { _, mode in
            playbackControlsVisibility.setMode(mode)
        }.onChange(of: portraitFeedTopToolbarSyncState, initial: true) { _, nextState in
            syncPortraitFeedTopToolbar(nextState)
        }.onReceive(seekPreviewModel.scrubState.$activeSource.map { $0 != nil }.removeDuplicates()) { isScrubbing in
            if isUserProgressScrubbing != isScrubbing { isUserProgressScrubbing = isScrubbing }
        }.onChange(of: isPortraitFeedChromeActive) { _, isActive in
            // A lock set in landscape fullscreen must not carry into the portrait player, which has no unlock.
            if isActive { resetFullscreenScreenLockIfNeeded(force: true) }
        }.onReceive(viewModel.$isFullscreenScreenLocked.removeDuplicates()) { locked in
            if isScreenLocked != locked { isScreenLocked = locked }
            if !locked { screenLockModel.reset() }
        }.onReceive(detailViewModel.portraitComments.$subject.map { $0 != nil }.removeDuplicates()) { isShowing in
            if isPortraitCommentsPresented != isShowing { isPortraitCommentsPresented = isShowing }
        }.onReceive(detailViewModel.$isShowingQualitySelection.removeDuplicates()) { isShowing in
            guard isQualitySelectionPresented != isShowing else { return }
            isQualitySelectionPresented = isShowing
        }.onReceive(detailViewModel.$isShowingCastSelection.removeDuplicates()) { isShowing in
            guard isPortraitCastPresented != isShowing else { return }
            isPortraitCastPresented = isShowing
        }.onReceive(viewModel.$playbackRate.removeDuplicates()) { rate in
            speedBoostModel.clearLockedStateIfRateChangedManually(to: rate)
        }.onReceive(libraryStore.$duoBarAxis.removeDuplicates()) { axis in
            if portraitFeedDuoBarAxis != axis { portraitFeedDuoBarAxis = axis }
        }.onReceive(detailViewModel.portraitFeedTopToolbarModel.$verticalRailTrailingInset.removeDuplicates()) { inset in
            if abs(portraitFeedVerticalRailTrailingInset - inset) > 0.5 {
                portraitFeedVerticalRailTrailingInset = inset
            }
        }.onChange(of: rotationCoordinator.isSystemRotationTransitioning) { _, isTransitioning in
            if isTransitioning {
                setQualitySelectionPresented(false)
                setCastSelectionPresented(false)
            } else {
                presentPendingPortraitCastIfReady()
            }
        }.onChange(of: ObjectIdentifier(viewModel)) { _, _ in
            context.lifecycleActions.onPlayerChanged()
            experimentState.recordPlayerRebind()
        }.onChange(of: isLandscape) { _, isLandscape in
            guard !isBareSurfaceTransitionActive, rotationCoordinator.prewarmLandscape == nil else { return }
            setQualitySelectionPresented(false)
            playbackControlsVisibility.hideForRotation()
            if isLandscape {
                portraitMoreControlsRequestID = nil
                onDismissMoreControls()
                isVideoListenQueuePresented = false
                detailViewModel.isShowingSubtitleSelection = false
                setCastSelectionPresented(false)
            } else {
                isMoreControlsPresented = false
                resetFullscreenScreenLockIfNeeded()
                presentPendingPortraitCastIfReady()
            }
        }.onChange(of: isPortraitFullscreen) { _, isPortraitFS in
            guard !isBareSurfaceTransitionActive else { return }
            setQualitySelectionPresented(false)
            setCastSelectionPresented(false)
            if isPortraitFS, controlsVisibilityMode == .pinned {
                playbackControlsVisibility.setMode(.pinned)
            } else {
                playbackControlsVisibility.hideForRotation()
            }
            resetFullscreenScreenLockIfNeeded()
            presentPendingPortraitCastIfReady()
        }.onChange(of: overlaySnapshot.playbackContentMode) { _, mode in
            if mode != .audioOnly { isVideoListenQueuePresented = false }
            guard mode == .audioOnly else { return }
            resetFullscreenScreenLockIfNeeded(force: true)
            isMoreControlsPresented = false
            pendingPortraitCastAfterFullscreenExit = false
            pendingPortraitCastTask?.cancel()
            pendingPortraitCastTask = nil
            setQualitySelectionPresented(false)
            setCastSelectionPresented(false)
            portraitMoreControlsRequestID = nil
            onDismissMoreControls()
            if isLandscape { onExitFullscreen() }
        }.onChange(of: isBareSurfaceTransitionActive) { _, isActive in
            if !isActive {
                presentPendingPortraitCastIfReady()
                return
            }
            guard rotationCoordinator.prewarmLandscape == nil else { return }
            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                isMoreControlsPresented = false
                isVideoListenQueuePresented = false
                setQualitySelectionPresented(false)
                setCastSelectionPresented(false)
                isMoreControlsButtonPressed = false
                portraitMoreControlsRequestID = nil
            }
            onDismissMoreControls()
            playbackControlsVisibility.cancelAutoHide()
        }.onChange(of: state.playbackControlsHideRequestGeneration) { _, _ in
            isMoreControlsPresented = false
            isVideoListenQueuePresented = false
            portraitMoreControlsRequestID = nil
            setQualitySelectionPresented(false)
            setCastSelectionPresented(false)
            playbackControlsVisibility.hideForRotation()
        }.onChange(of: state.playbackControlsRevealRequestGeneration) { _, _ in
            playbackControlsVisibility.markInteraction(
                keepsVisible: true, showsPlaybackControls: keepsChromeMounted,
                isLayoutTransitioning: isBareSurfaceTransitionActive)
        }.onChange(of: usesCustomControlsOverlay) { _, usesCustom in
            if usesCustom {
                playbackControlsVisibility.showAndSchedule(
                    showsPlaybackControls: keepsChromeMounted, isLayoutTransitioning: isBareSurfaceTransitionActive)
            } else {
                setQualitySelectionPresented(false)
                setCastSelectionPresented(false)
                playbackControlsVisibility.hide(animated: false)
            }
        }.onChange(of: surfaceState.isUserSeeking) { _, isUserSeeking in
            updateSeekTransitionSnapshot(isUserSeeking: isUserSeeking)
        }.onReceive(surfaceState.$snapshot.dropFirst()) { _ in experimentState.recordPlayerStatePublish() }.onReceive(
            runtimeSettings.$snapshot.dropFirst()
        ) { _ in experimentState.recordSettingsStatePublish() }.onReceive(subtitleControlAvailabilityPublisher) {
            hasTracks in hasSelectableSubtitleTracks = hasTracks
        }.sheet(isPresented: $isVideoListenQueuePresented) {
            let resolvedScheme = AppSheetAppearancePolicy.resolvedColorScheme(
                appearanceMode: libraryStore.appearanceMode,
                appContentColorScheme: state.pageColorScheme ?? appContentColorScheme,
                inheritedColorScheme: inheritedColorScheme
            )
            NavigationStack {
                SurfaceOnlyVideoListenQueuePage(
                    detailViewModel: detailViewModel, closeSheet: { isVideoListenQueuePresented = false }
                ).appNativeSheetRootChrome(title: "播放列表") {
                    isVideoListenQueuePresented = false
                }
            }.videoDetailBelowPlayerSheetDetents(fallback: [.medium, .large]).presentationDragIndicator(.visible)
                .appSynchronizedSheetAppearance(colorScheme: resolvedScheme)
        }
    }
    private var fullscreenMode: PlayerFullscreenMode? {
        guard !isAudioOnlyPlayback else { return nil }
        if isLandscape { return .landscape(.landscapeRight) }
        return isPortraitFullscreen ? .portrait : nil
    }
    private var danmakuUsesLandscapePlaybackChrome: Bool {
        if rotationCoordinator.prewarmLandscape != nil {
            return rotationCoordinator.isLandscape || isPortraitFullscreen
        }
        return rotationCoordinator.layoutLandscape || isPortraitFullscreen
    }
    private var isAudioOnlyPlayback: Bool { overlaySnapshot.playbackContentMode == .audioOnly }
    private var usesUnifiedBottomProgressBar: Bool { !isAudioOnlyPlayback }
    private var resolvedProgressStyle: PlayerNativeProgressStyle {
        usesUnifiedBottomProgressBar ? .bottomEdgeHairline : .telegram
    }
    private var effectivePictureInPictureEnabled: Bool {
        runtimeSettings.allowsPictureInPictureController && !isAudioOnlyPlayback
    }
    private var usesCustomControlsOverlay: Bool { runtimeSettings.usesCustomPlaybackControlsOverlay }
    private var keepsChromeMounted: Bool {
        usesCustomControlsOverlay && (!isBareSurfaceTransitionActive || retainsChromeDuringBareSurfaceTransition)
    }
    private var showsCenterPlaybackControl: Bool {
        keepsChromeMounted && !isScreenLocked && !isCollapsedChromeActive && !isBareSurfaceTransitionActive
            && surfaceState.showsExplicitPlaybackStartControl && surfaceState.errorMessage == nil
    }
    private func toggleFullscreenScreenLock() {
        Haptics.light()
        if isScreenLocked {
            isScreenLocked = false
            viewModel.setFullscreenScreenLocked(false)
            screenLockModel.hideUnlockButton(animated: true)
            playbackControlsVisibility.showAndSchedule(
                showsPlaybackControls: keepsChromeMounted, isLayoutTransitioning: isBareSurfaceTransitionActive)
            AccessibilityNotification.Announcement("已解除屏幕锁定").post()
        } else {
            isMoreControlsPresented = false
            pendingPortraitCastAfterFullscreenExit = false
            pendingPortraitCastTask?.cancel()
            pendingPortraitCastTask = nil
            setQualitySelectionPresented(false)
            setCastSelectionPresented(false)
            portraitMoreControlsRequestID = nil
            onDismissMoreControls()
            isScreenLocked = true
            viewModel.setFullscreenScreenLocked(true)
            playbackControlsVisibility.hide(animated: true)
            screenLockModel.showUnlockButtonAndScheduleAutoHide(animated: true)
            AccessibilityNotification.Announcement("已锁定屏幕").post()
        }
    }
    private func resetFullscreenScreenLockIfNeeded(force: Bool = false) {
        guard force || PlayerFullscreenScreenLockPolicy.shouldResetLock(
            isFullscreenActive: isFullscreenOverlayActive, isAudioOnlyPlayback: isAudioOnlyPlayback
        ) else { return }
        if isScreenLocked { isScreenLocked = false }
        if viewModel.isFullscreenScreenLocked { viewModel.setFullscreenScreenLocked(false) }
        screenLockModel.reset()
    }
    private var centerPlaybackControl: some View {
        PlayerNativeGlassIconButton(
            systemName: "play.fill", accessibilityLabel: "播放", accessibilityIdentifier: "ui.player.playback.start",
            metrics: controlMetrics.sized(controlHeight: 56, iconSize: 24)
        ) {
            viewModel.playFromUserInteraction()
            playbackControlsVisibility.showAndSchedule(
                showsPlaybackControls: keepsChromeMounted, isLayoutTransitioning: isBareSurfaceTransitionActive)
        }.biliLiquidGlassForeground(shadowOpacity: 0.20)
    }
    private var configuration: BiliPlayerViewConfiguration {
        BiliPlayerViewOptions(
            presentation: isLandscape ? .fullScreen : .embedded, showsNavigationChrome: false,
            showsPlaybackControls: keepsChromeMounted && !isScreenLocked, showsStartupLoadingIndicator: false, pausesOnDisappear: false,
            controlsLeadingAccessory: isAudioOnlyPlayback ? nil : AnyView(leadingQualityAndSubtitleControlsAccessory),
            controlsAccessory: isAudioOnlyPlayback
                ? AnyView(videoListenQuickControls) : AnyView(trailingDanmakuAndMoreControlsAccessory),
            isDanmakuEnabled: keepsChromeMounted && overlaySnapshot.isDanmakuEnabled && !isAudioOnlyPlayback,
            onToggleDanmaku: isAudioOnlyPlayback ? nil : onToggleDanmaku,
            onShowDanmakuSettings: isAudioOnlyPlayback ? nil : onShowDanmakuSettings,
            isSecondaryControlsPresented: keepsChromeMounted
                && (isMoreControlsPresented || portraitMoreControlsRequestID != nil || isVideoListenQueuePresented
                    || isQualitySelectionPresented || isPortraitCastPresented || isPortraitCommentsPresented),
            ignoresContainerSafeArea: true, keepsPlayerSurfaceStable: true, fullscreenMode: fullscreenMode,
            isLayoutTransitioning: isBareSurfaceTransitionActive || rotationCoordinator.isSystemRotationTransitioning,
            usesLiveSurfaceDuringLayoutTransition: true,
            disablesSurfaceImplicitLayoutAnimations: true, showsRotationTransitionSnapshot: false,
            onRequestFullscreen: isAudioOnlyPlayback ? nil : onRequestFullscreen,
            onExitFullscreen: isAudioOnlyPlayback ? nil : onExitFullscreen
        ).configuration()
    }
    private var videoListenQuickControls: some View {
        let metrics = controlMetrics
        let isSwitchingToVideo = overlaySnapshot.isSwitchingVideoListenMode
        return HStack(spacing: metrics.controlSpacing) {
            Button {
                guard !isSwitchingToVideo else { return }
                Haptics.light()
                detailViewModel.setVideoListenModeEnabled(false)
            } label: {
                HStack(spacing: 5) {
                    if isSwitchingToVideo {
                        ProgressView().controlSize(.mini).tint(.white).accessibilityHidden(true)
                    } else {
                        Image(systemName: "video.fill")
                            .font(.system(size: max(metrics.iconSize - 1, 12), weight: .semibold))
                    }
                    Text("看画面")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                }
                .padding(.horizontal, 11)
                .frame(height: metrics.controlHeight)
            }
            .disabled(isSwitchingToVideo)
            .biliPlayerCompactGlassCapsule(metrics: metrics)
            .accessibilityLabel("切回视频画面")
            .accessibilityIdentifier("ui.player.listen.returnToVideo")
            PlayerNativeGlassIconButton(
                systemName: "list.bullet", accessibilityLabel: "播放列表，\(detailViewModel.videoListenQueueAccessoryTitle)",
                metrics: metrics
            ) { isVideoListenQueuePresented = true }
            Menu {
                ForEach(VideoListenPlaybackOrder.allCases) { order in
                    Button(
                        order.title,
                        systemImage: libraryStore.videoListenPlaybackOrder == order ? "checkmark" : order.systemImage
                    ) { libraryStore.setVideoListenPlaybackOrder(order) }
                }
            } label: {
                Image(systemName: libraryStore.videoListenPlaybackOrder.systemImage).font(
                    .system(size: metrics.iconSize, weight: .semibold)
                ).frame(width: metrics.controlHeight, height: metrics.controlHeight)
            }.biliPlayerCompactGlassCircle(metrics: metrics).accessibilityLabel(
                "播放顺序，\(libraryStore.videoListenPlaybackOrder.title)")
            Menu {
                ForEach(VideoListenSleepTimerOption.allCases) { option in
                    Button(
                        option.title,
                        systemImage: detailViewModel.videoListenSleepTimerOption == option
                            ? "checkmark" : option.systemImage
                    ) { detailViewModel.setVideoListenSleepTimer(option) }
                }
            } label: {
                if let deadline = detailViewModel.videoListenSleepTimerDeadline {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text(VideoListenSleepTimerCountdownFormatter.text(deadline: deadline, now: context.date)).font(
                            .caption2.monospacedDigit().weight(.semibold)
                        ).lineLimit(1).frame(width: max(48, metrics.controlHeight + 20), height: metrics.controlHeight)
                    }
                } else {
                    Image(systemName: detailViewModel.videoListenSleepTimerOption.systemImage).font(
                        .system(size: metrics.iconSize, weight: .semibold)
                    ).frame(width: metrics.controlHeight, height: metrics.controlHeight)
                }
            }.biliPlayerCompactGlassCapsule(metrics: metrics).accessibilityLabel(
                "定时关闭，\(detailViewModel.videoListenSleepTimerAccessoryTitle)")
        }
    }
    private var leadingQualityAndSubtitleControlsAccessory: some View {
        VideoDetailLeadingMediaControlsGroup(
            qualityStore: detailViewModel.playbackRenderStore.qualityControlStore,
            subtitleStore: detailViewModel.subtitleRenderStore,
            hasSelectableSubtitleTracks: hasSelectableSubtitleTracks, isLandscape: isLandscape,
            onQualityPress: {
                guard !isLandscape else { return }
                playbackControlsVisibility.cancelAutoHide()
                setQualitySelectionPresented(true)
            },
            onMenuWillOpen: {
                guard isLandscape else { return }
                playbackControlsVisibility.cancelAutoHide()
            },
            onMenuDidClose: {
                guard isLandscape else { return }
                playbackControlsVisibility.showAndSchedule(
                    showsPlaybackControls: keepsChromeMounted, isLayoutTransitioning: isBareSurfaceTransitionActive)
            }, selectPlayVariant: { detailViewModel.selectPlayVariant($0) },
            onSelectSubtitleTrack: { lan in
                Task { await detailViewModel.selectSubtitleTrack(lan: lan) }
                playbackControlsVisibility.showAndSchedule(
                    showsPlaybackControls: keepsChromeMounted, isLayoutTransitioning: isBareSurfaceTransitionActive)
            },
            onShowPortraitSubtitleSheet: {
                playbackControlsVisibility.cancelAutoHide()
                detailViewModel.isShowingSubtitleSelection = true
            })
    }
    private func handleMorePressBegan() {
        isMoreControlsButtonPressed = true
        playbackControlsVisibility.cancelAutoHide()
    }
    private func handleMorePressEnded() {
        isMoreControlsButtonPressed = false
        guard portraitMoreControlsRequestID == nil, !isMoreControlsPresented else { return }
        playbackControlsVisibility.scheduleAutoHide(
            showsPlaybackControls: keepsChromeMounted, isLayoutTransitioning: isBareSurfaceTransitionActive)
    }
    private func presentMoreControls() {
        playbackControlsVisibility.cancelAutoHide()
        if isLandscape {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.28)) { isMoreControlsPresented = true }
        } else {
            let requestID = UUID()
            portraitMoreControlsRequestID = requestID
            onShowMoreControls {
                guard portraitMoreControlsRequestID == requestID else { return }
                portraitMoreControlsRequestID = nil
            }
        }
    }
    private var trailingDanmakuAndMoreControlsAccessory: some View {
        VideoDetailTrailingDanmakuAndMoreControlsGroup(
            usesFullscreenStatusChrome: usesFullscreenStatusChrome,
            onOpenDanmakuComposer: onOpenDanmakuComposer,
            onMorePressBegan: handleMorePressBegan, onMorePressEnded: handleMorePressEnded,
            onMoreAction: presentMoreControls)
    }
    private var subtitleControlAvailabilityPublisher: AnyPublisher<Bool, Never> {
        let store = detailViewModel.subtitleRenderStore
        return Publishers.CombineLatest(store.$selectableTracksCID, detailViewModel.$selectedCID).map { values in
            values.0.map { $0 == values.1 } ?? false
        }.removeDuplicates().eraseToAnyPublisher()
    }
    private func setQualitySelectionPresented(_ isPresented: Bool) {
        if isQualitySelectionPresented != isPresented { isQualitySelectionPresented = isPresented }
        if detailViewModel.isShowingQualitySelection != isPresented {
            detailViewModel.isShowingQualitySelection = isPresented
        }
    }
    private func setCastSelectionPresented(_ isPresented: Bool) {
        if isPortraitCastPresented != isPresented { isPortraitCastPresented = isPresented }
        if detailViewModel.isShowingCastSelection != isPresented {
            detailViewModel.isShowingCastSelection = isPresented
        }
    }
    private func presentCast() {
        playbackControlsVisibility.cancelAutoHide()
        if isLandscape || isPortraitFullscreen {
            isMoreControlsPresented = false
            resetFullscreenScreenLockIfNeeded(force: true)
            pendingPortraitCastAfterFullscreenExit = true
            pendingPortraitCastTask?.cancel()
            onExitFullscreen()
            pendingPortraitCastTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard !Task.isCancelled else { return }
                presentPendingPortraitCastIfReady()
            }
        } else {
            setCastSelectionPresented(true)
        }
    }
    private func presentPendingPortraitCastIfReady() {
        guard pendingPortraitCastAfterFullscreenExit,
              !isLandscape,
              !isPortraitFullscreen,
              !isBareSurfaceTransitionActive,
              !rotationCoordinator.isSystemRotationTransitioning
        else { return }
        pendingPortraitCastAfterFullscreenExit = false
        pendingPortraitCastTask?.cancel()
        pendingPortraitCastTask = Task { @MainActor in
            await Task.yield()
            guard !Task.isCancelled, !isLandscape, !isPortraitFullscreen else { return }
            setCastSelectionPresented(true)
        }
    }
    private var runtimeContext: BiliPlayerViewRuntimeContext {
        BiliPlayerViewRuntimeContextBuilder(
            dependencies: dependencies, libraryStore: libraryStore, viewModel: viewModel, surfaceState: surfaceState,
            playbackControlsVisibility: playbackControlsVisibility,
            rotationTransitionSnapshotModel: rotationTransitionSnapshotModel,
            seekTransitionSnapshotModel: seekTransitionSnapshotModel,
            appBackgroundRecoverySnapshotModel: appBackgroundRecoverySnapshotModel, speedBoostModel: speedBoostModel,
            seekPreviewModel: seekPreviewModel, playbackProgressCoordinator: playbackProgressCoordinator,
            progressReporter: progressReporter,
            historyVideo: overlaySnapshot.recordsPlaybackHistory ? overlaySnapshot.historyVideo : nil,
            historyCID: overlaySnapshot.historyCID, historyDuration: overlaySnapshot.historyDuration,
            configuration: configuration, isPictureInPictureEnabled: effectivePictureInPictureEnabled,
            videoGravity: viewModel.videoAspectMode.videoGravity, holdCurrentFrameForSeek: holdCurrentFrameForSeek,
            prepareUserSeekWarmup: prepareUserSeekWarmupIfNeeded,
            resetPreparedScrubProgress: { lastPreparedScrubProgress = -1 }
        ).context
    }
    private var moreControlsButton: some View {
        SurfaceOnlyUIKitMoreControlsButton(
            metrics: controlMetrics, systemImageName: "gear", onPressBegan: handleMorePressBegan,
            onPressEnded: handleMorePressEnded, action: presentMoreControls
        ).frame(width: controlMetrics.controlHeight, height: controlMetrics.controlHeight).accessibilityLabel("更多播放设置")
            .biliPlayerClearGlass(interactive: true, in: Circle()).biliPlayerExpandedHitTarget(metrics: controlMetrics)
    }
    private func persistentMoreControlsButton(contentInsets: EdgeInsets) -> some View {
        GeometryReader { _ in
            let safeAreaInsets = fullscreenSafeAreaInsets()
            let topInset = max(safeAreaInsets.top, contentInsets.top)
            let trailingInset = max(safeAreaInsets.right, contentInsets.trailing)
            VStack {
                HStack {
                    Spacer()
                    moreControlsButton.padding(.top, topControlsPadding + topInset).padding(
                        .trailing, horizontalControlsPadding + trailingInset)
                }
                Spacer()
            }
        }.opacity(isMoreControlsButtonPressed ? 1 : playbackControlsVisibility.opacity).allowsHitTesting(
            isMoreControlsButtonPressed || playbackControlsVisibility.acceptsHitTesting
        ).zIndex(4)
    }
    private func performanceOverlay(contentInsets: EdgeInsets, in size: CGSize) -> some View {
        let safeAreaInsets = fullscreenSafeAreaInsets()
        let statusRowClearance = showsFullscreenStatusControls ? controlMetrics.controlHeight + 8 : 0
        let topInset = max(safeAreaInsets.top + statusRowClearance, contentInsets.top)
        let leadingInset = max(safeAreaInsets.left, contentInsets.leading)
        let trailingInset = max(safeAreaInsets.right, contentInsets.trailing)
        let bottomInset = max(safeAreaInsets.bottom, contentInsets.bottom)
        let availableWidth = max(1, size.width - leadingInset - trailingInset - horizontalControlsPadding * 2)
        let availableHeight = max(1, size.height - topInset - bottomInset - topControlsPadding - 14)
        let panelWidth = min(isLandscape ? 340 : 320, max(260, availableWidth))
        let maximumHeight = min(isLandscape ? 420 : 360, max(180, availableHeight))
        return VStack {
            HStack {
                VideoDetailPerformanceOverlayContainer(
                    store: detailViewModel.networkDiagnosticsRenderStore, experimentState: experimentState,
                    panelWidth: panelWidth, maximumHeight: maximumHeight
                ).padding(.top, topControlsPadding + topInset).padding(
                    .leading, horizontalControlsPadding + leadingInset)
                Spacer(minLength: 0)
            }
            Spacer(minLength: 0)
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
    private func visibleVideoInsets(in size: CGSize) -> EdgeInsets {
        guard configuration.isFullscreenActive else { return EdgeInsets() }
        let insets = DanmakuVideoViewport.fullscreenContentInsets(
            in: size, videoAspectRatio: videoAspectRatio, isPortraitFullscreen: isPortraitFullscreen)
        let lift = isPortraitFeedChromeActive
            ? PortraitFeedChromePolicy.videoLift(containerSize: size, aspectRatio: videoAspectRatio) : 0
        return EdgeInsets(
            top: max(0, insets.top - lift), leading: insets.leading, bottom: insets.bottom + lift,
            trailing: insets.trailing)
    }
    private func danmakuExtraInsets(in size: CGSize, videoInsets: EdgeInsets) -> (top: CGFloat, bottom: CGFloat) {
        guard isPortraitFullscreen, size.width > 1, size.height > 1 else { return (0, 0) }
        let canvas = DanmakuVideoViewport.scrollingCanvas(
            in: CGRect(origin: .zero, size: size), aspectRatio: videoAspectRatio)
        let canvasBottomInset = max(0, size.height - canvas.maxY)
        return (top: max(0, videoInsets.top - canvas.minY), bottom: max(0, videoInsets.bottom - canvasBottomInset))
    }
    private var usesFullscreenChromeSpacing: Bool {
        configuration.presentation == .fullScreen || configuration.isFullscreenActive
    }
    private var topControlsPadding: CGFloat { usesFullscreenChromeSpacing ? 14 : 10 }
    private var horizontalControlsPadding: CGFloat { 20 }
    private func fullscreenSafeAreaInsets() -> UIEdgeInsets {
        guard configuration.isFullscreenActive, let window = UIApplication.shared.playbackDetailForegroundKeyWindow
        else { return .zero }
        return window.safeAreaInsets
    }
    private var isFullscreenOverlayActive: Bool { fullscreenMode != nil || isLandscape || isPortraitFullscreen }
    private var controlMetrics: PlayerNativeControlMetrics {
        PlayerNativeControlMetrics.adaptive(
            for: .zero, horizontalSizeClass: horizontalSizeClass, verticalSizeClass: verticalSizeClass,
            isFullscreen: isFullscreenOverlayActive, isLandscapeFullscreen: fullscreenMode?.isLandscape == true,
            isLive: false)
    }
    private var usesFullscreenStatusChrome: Bool { !isAudioOnlyPlayback }
    private var showsFullscreenStatusControls: Bool {
        configuration.isFullscreenActive
            && VideoDetailSurfaceChromePolicy.showsFullscreenStatusControls(
                usesFullscreenChrome: usesFullscreenStatusChrome && fullscreenMode?.isLandscape == true,
                isPortraitFullscreen: isPortraitFullscreen)
    }
    private func surfaceChromeState(
        context: BiliPlayerViewRenderContext, renderState: BiliPlayerViewRenderState, contentInsets: EdgeInsets,
        containerSize: CGSize = .zero
    ) -> BiliPlayerSurfaceChromeState {
        BiliPlayerSurfaceChromeState(
            presentation: context.configuration.presentation, surfaceOverlay: context.configuration.surfaceOverlay,
            rotationSnapshot: nil, seekSnapshot: seekTransitionSnapshotModel.snapshot,
            appBackgroundRecoverySnapshot: appBackgroundRecoverySnapshotModel.snapshot, rotationFallbackCoverURL: nil,
            rotationSnapshotOpacity: 0, seekSnapshotOpacity: seekTransitionSnapshotModel.opacity,
            appBackgroundRecoverySnapshotOpacity: appBackgroundRecoverySnapshotModel.opacity,
            constrainsRotationSnapshotToVideoAspect: false,
            showsPlayerLoadingChrome: renderState.showsPlayerLoadingChrome && !overlaySnapshot.isSwitchingPlayQuality,
            isBuffering: context.surfaceState.isBuffering, isPlaying: context.surfaceState.isPlaying,
            hasPresentedPlayback: context.surfaceState.hasPresentedPlayback,
            showsInlineLoadingProgress: renderState.showsInlineLoadingProgress,
            isUserSeeking: context.surfaceState.isUserSeeking,
            showsActivePlaybackControls: renderState.showsActivePlaybackControls,
            playbackControlsOpacity: playbackControlsVisibility.opacity,
            playbackControlsAllowsHitTesting: playbackControlsVisibility.acceptsHitTesting,
            topLeadingControlsAccessory: isPortraitFeedChromeActive
                ? nil : context.configuration.topLeadingControlsAccessory,
            topCenterControlsAccessory: showsFullscreenStatusControls
                ? AnyView(
                    VideoDetailFullscreenStatusBarView(
                        title: overlaySnapshot.historyVideo.title,
                        onOpenCast: presentCast
                    ))
                : nil,
            topTrailingControlsAccessory: (!isPortraitFeedChromeActive && !showsFullscreenStatusControls
                && !isAudioOnlyPlayback)
                ? AnyView(PlayerCastOverlayButton(action: presentCast)) : nil,
            isFullscreenActive: context.configuration.isFullscreenActive,
            controlsBottomLift: isPortraitSwipeFeedActive
                ? PortraitFeedChromePolicy.swipeFeedBottomClearance(
                    usesVerticalRightRail: isPortraitFeedVerticalRailActive(for: containerSize))
                : context.configuration.controlsBottomLift,
            controlsHorizontalInset: context.configuration.controlsHorizontalInset,
            snapshotVerticalLift: PortraitFeedChromePolicy.snapshotVerticalLift(
                isPortraitFeedActive: detailViewModel.isPortraitFeedPresentationActive,
                isPortraitFullscreen: isPortraitFullscreen,
                isLandscape: isLandscape,
                containerSize: containerSize,
                aspectRatio: videoAspectRatio),
            contentInsets: contentInsets,
            errorMessage: context.surfaceState.errorMessage,
            recentSponsorBlockSkipNotice: context.surfaceState.recentSponsorBlockSkipNotice,
            onUndoSponsorBlockSkip: { viewModel.undoRecentSponsorBlockSkip() },
            onRetryPlayback: {
                Haptics.light()
                if detailViewModel.selectedPlayVariant == nil {
                    Task { await detailViewModel.retryPlayURL() }
                } else {
                    viewModel.retryPlaybackFromError()
                }
            })
    }
    private func prepareUserSeekWarmupIfNeeded(_ progress: Double, force: Bool = false) {
        let clampedProgress = min(max(progress, 0), 1)
        guard force || abs(clampedProgress - lastPreparedScrubProgress) >= 0.008 else { return }
        lastPreparedScrubProgress = clampedProgress
        configuration.onPrepareForUserSeek?(clampedProgress)
    }
    private func holdCurrentFrameForSeek() {
        guard !viewModel.usesNativePlaybackSurfaceController else {
            seekTransitionSnapshotModel.release(immediate: true)
            return
        }
        seekTransitionSnapshotModel.hold(
            hasPresentedPlayback: surfaceState.hasPresentedPlayback,
            surfaceLayoutGeneration: viewModel.surfaceLayoutGeneration
        ) { viewModel.makePlaybackTransitionSnapshot() }
    }
    private func updateSeekTransitionSnapshot(isUserSeeking: Bool) {
        if isUserSeeking {
            guard viewModel.shouldHoldSeekSnapshotAtInteractionStart, !viewModel.usesNativePlaybackSurfaceController
            else { return }
            holdCurrentFrameForSeek()
        } else if viewModel.usesNativePlaybackSurfaceController {
            seekTransitionSnapshotModel.release(immediate: true) { viewModel.finishUserSeekVisualReveal() }
        } else {
            seekTransitionSnapshotModel.releaseForSeekTransition(
                isReadyForReveal: { viewModel.isSeekRecoverySnapshotReadyForReveal() },
                onReleased: { viewModel.finishUserSeekVisualReveal() })
        }
    }
}

private struct VideoListenArtworkLayer: View {
    let video: VideoItem
    let isLandscape: Bool
    var sleepTimerOption: VideoListenSleepTimerOption = .off
    var sleepTimerDeadline: Date? = nil
    private let artworkAspectRatio: CGFloat = 16.0 / 9.0
    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color.black
                backgroundArtwork.frame(width: proxy.size.width, height: proxy.size.height).clipped()
                Color.black.opacity(0.66)
                if proxy.size.height < 280 { compactContent(in: proxy.size) } else { regularContent(in: proxy.size) }
            }
        }.clipped().accessibilityElement(children: .ignore).accessibilityLabel(accessibilitySummary)
    }
    private var accessibilitySummary: String {
        if sleepTimerOption == .endOfCurrent {
            return "听视频中，播完当前后暂停，\(video.title)，\(ownerName)"
        }
        if let deadline = sleepTimerDeadline {
            return "听视频中，定时关闭剩余 \(VideoListenSleepTimerCountdownFormatter.text(deadline: deadline))，\(video.title)，\(ownerName)"
        }
        return "听视频中，\(video.title)，\(ownerName)"
    }
    private var backgroundArtwork: some View {
        CachedRemoteImage(
            url: artworkURL, fallbackURL: artworkFallbackURL, targetPixelSize: 240, animatesAppearance: false
        ) { image in
            image.resizable().scaledToFill().scaleEffect(1.12).blur(radius: 24)
        } placeholder: {
            Color.black
        }
    }
    private func compactContent(in size: CGSize) -> some View {
        let horizontalPadding = min(20.0, max(size.width * 0.05, 12.0))
        let spacing = min(14.0, max(size.width * 0.035, 10.0))
        let availableWidth = max(size.width - horizontalPadding * 2 - spacing, 0)
        let artworkSize = fittedArtworkSize(
            maximumWidth: min(148.0, availableWidth * 0.43), maximumHeight: max(size.height - 28, 0))
        return HStack(spacing: spacing) {
            foregroundArtwork.frame(width: artworkSize.width, height: artworkSize.height)
            metadata(alignment: .leading, textAlignment: .leading).frame(
                width: max(availableWidth - artworkSize.width, 0), alignment: .leading
            ).layoutPriority(1)
        }.padding(.horizontal, horizontalPadding).frame(width: size.width, height: size.height).clipped()
    }
    private func regularContent(in size: CGSize) -> some View {
        let artworkSize = fittedArtworkSize(
            maximumWidth: min(isLandscape ? 300 : 220, size.width * 0.52), maximumHeight: max(size.height * 0.55, 0))
        return VStack(spacing: isLandscape ? 14 : 12) {
            foregroundArtwork.frame(width: artworkSize.width, height: artworkSize.height)
            metadata(alignment: .center, textAlignment: .center).frame(maxWidth: min(460, size.width * 0.70))
        }.padding(.horizontal, 28).padding(.vertical, 22).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private var foregroundArtwork: some View {
        CachedRemoteImage(
            url: artworkURL, fallbackURL: artworkFallbackURL, targetPixelSize: 960, animatesAppearance: true
        ) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            BiliMediaPlaceholder(style: .video, iconSize: 22)
        }.clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous)).overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color.white.opacity(0.16), lineWidth: 0.7)
        }.shadow(color: .black.opacity(0.34), radius: 12, x: 0, y: 7)
    }
    private func metadata(alignment: HorizontalAlignment, textAlignment: TextAlignment) -> some View {
        VStack(alignment: alignment, spacing: 6) {
            HStack(spacing: 6) {
                Label("听视频中", systemImage: "headphones")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                sleepTimerPassiveBadge
            }
            Text(video.title).font(.headline).foregroundStyle(.white).multilineTextAlignment(textAlignment).lineLimit(2)
            Text(ownerName).font(.subheadline).foregroundStyle(.white.opacity(0.90)).lineLimit(1)
        }
    }
    @ViewBuilder private var sleepTimerPassiveBadge: some View {
        if let deadline = sleepTimerDeadline {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Label(
                    "\(VideoListenSleepTimerCountdownFormatter.text(deadline: deadline, now: context.date)) 后暂停",
                    systemImage: "moon.zzz.fill"
                )
                .font(.caption2.monospacedDigit().weight(.semibold))
                .foregroundStyle(.white.opacity(0.96))
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(Color.black.opacity(0.36), in: Capsule())
                .overlay { Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.6) }
            }
        } else if sleepTimerOption == .endOfCurrent {
            Label("播完当前暂停", systemImage: "moon.zzz.fill")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white.opacity(0.96))
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(Color.black.opacity(0.36), in: Capsule())
                .overlay { Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.6) }
        }
    }
    private var ownerName: String {
        let name = video.owner?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? "未知 UP 主" : name
    }
    private var rawArtworkURL: URL? { video.pic.flatMap { URL(string: $0.normalizedBiliURL()) } }
    private var artworkURL: URL? {
        guard let picture = video.pic?.normalizedBiliURL(), !picture.isEmpty else { return nil }
        return URL(string: picture.biliCoverThumbnailURL(width: 960, height: 540)) ?? URL(string: picture)
    }
    private var artworkFallbackURL: URL? { rawArtworkURL != artworkURL ? rawArtworkURL : nil }
    private func fittedArtworkSize(maximumWidth: CGFloat, maximumHeight: CGFloat) -> CGSize {
        guard maximumWidth > 0, maximumHeight > 0 else { return .zero }
        let width = min(maximumWidth, maximumHeight * artworkAspectRatio)
        return CGSize(width: width, height: width / artworkAspectRatio)
    }
}

private struct SurfaceOnlyUIKitSendDanmakuButton: UIViewRepresentable {
    let metrics: PlayerNativeControlMetrics
    let action: () -> Void
    func makeCoordinator() -> Coordinator { Coordinator(action: action) }
    func makeUIView(context: Context) -> UIButton {
        let button = UIButton(primaryAction: context.coordinator.primaryAction)
        button.accessibilityLabel = "发弹幕"
        button.accessibilityIdentifier = "ui.player.danmaku.send"
        button.tintColor = .white
        button.imageView?.contentMode = .center
        button.configuration = Self.configuration(metrics: metrics)
        return button
    }
    func updateUIView(_ button: UIButton, context: Context) {
        context.coordinator.action = action
        button.configuration = Self.configuration(metrics: metrics)
    }
    private static func configuration(metrics: PlayerNativeControlMetrics) -> UIButton.Configuration {
        var configuration = UIButton.Configuration.plain()
        configuration.baseForegroundColor = .white
        configuration.contentInsets = .zero
        configuration.image = UIImage(named: "DanmakuCompose", in: .main,
            with: PlayerControlIcon.configuration("DanmakuCompose", base: metrics.iconSize))
        return configuration
    }
    @MainActor final class Coordinator {
        var action: () -> Void
        lazy var primaryAction = UIAction { [weak self] _ in self?.action() }
        init(action: @escaping () -> Void) { self.action = action }
    }
}

private struct SurfaceOnlyUIKitMoreControlsButton: UIViewRepresentable {
    let metrics: PlayerNativeControlMetrics
    let systemImageName: String
    let onPressBegan: () -> Void
    let onPressEnded: () -> Void
    let action: () -> Void
    func makeCoordinator() -> Coordinator {
        Coordinator(onPressBegan: onPressBegan, onPressEnded: onPressEnded, action: action)
    }
    func makeUIView(context: Context) -> UIButton {
        let button = UIButton(configuration: configuration, primaryAction: context.coordinator.primaryAction)
        configure(button)
        button.addAction(context.coordinator.pressBeganAction, for: .touchDown)
        button.addAction(context.coordinator.pressEndedAction, for: [.touchUpInside, .touchUpOutside, .touchCancel])
        button.accessibilityLabel = "更多播放设置"
        button.accessibilityIdentifier = "ui.player.more"
        return button
    }
    func updateUIView(_ button: UIButton, context: Context) {
        context.coordinator.onPressBegan = onPressBegan
        context.coordinator.onPressEnded = onPressEnded
        context.coordinator.action = action
        configure(button)
    }
    private var configuration: UIButton.Configuration {
        var configuration = UIButton.Configuration.plain()
        configuration.baseForegroundColor = .white
        configuration.contentInsets = .zero
        return configuration
    }
    private func configure(_ button: UIButton) {
        button.configuration = configuration
        button.tintColor = .white
        let iconView: UIImageView
        if let existingIconView = button.viewWithTag(Self.iconViewTag) as? UIImageView {
            iconView = existingIconView
        } else {
            iconView = UIImageView()
            iconView.tag = Self.iconViewTag
            iconView.contentMode = .center
            iconView.tintColor = .white
            iconView.isUserInteractionEnabled = false
            iconView.translatesAutoresizingMaskIntoConstraints = false
            button.addSubview(iconView)
            NSLayoutConstraint.activate([
                iconView.centerXAnchor.constraint(equalTo: button.centerXAnchor),
                iconView.centerYAnchor.constraint(equalTo: button.centerYAnchor),
            ])
        }
        iconView.image = UIImage(
            systemName: systemImageName,
            withConfiguration: PlayerControlIcon.configuration(systemImageName, base: metrics.iconSize))
    }
    private static let iconViewTag = 1_634_081
    final class Coordinator {
        var onPressBegan: () -> Void
        var onPressEnded: () -> Void
        var action: () -> Void
        init(onPressBegan: @escaping () -> Void, onPressEnded: @escaping () -> Void, action: @escaping () -> Void) {
            self.onPressBegan = onPressBegan
            self.onPressEnded = onPressEnded
            self.action = action
        }
        lazy var pressBeganAction = UIAction { [weak self] _ in self?.onPressBegan() }
        lazy var pressEndedAction = UIAction { [weak self] _ in self?.onPressEnded() }
        lazy var primaryAction = UIAction { [weak self] _ in self?.action() }
    }
}

private struct VideoDetailLeadingMediaControlsGroup: View {
    @Environment(\.playerNativeControlMetrics) private var metrics
    @ObservedObject var qualityStore: VideoDetailQualityControlRenderStore
    @ObservedObject var subtitleStore: VideoDetailSubtitleStore
    let hasSelectableSubtitleTracks: Bool
    let isLandscape: Bool
    let onQualityPress: () -> Void
    let onMenuWillOpen: () -> Void
    let onMenuDidClose: () -> Void
    let selectPlayVariant: (PlayVariant) -> Void
    let onSelectSubtitleTrack: (String?) -> Void
    let onShowPortraitSubtitleSheet: () -> Void
    var body: some View {
        let showsQuality = qualityStore.hasQualityMenu
        let showsSubtitle = hasSelectableSubtitleTracks
        if showsQuality && showsSubtitle {
            HStack(spacing: 4) {
                VideoDetailInlineQualityMenuControl(
                    store: qualityStore, metrics: metrics, isLandscape: isLandscape, usesStandaloneGlass: false,
                    onPress: onQualityPress, onMenuWillOpen: onMenuWillOpen, onMenuDidClose: onMenuDidClose,
                    selectPlayVariant: selectPlayVariant)
                Color.white.opacity(0.28).frame(width: 0.5, height: metrics.controlHeight * 0.44)
                subtitleButton.frame(width: metrics.controlHeight, height: metrics.controlHeight)
            }.padding(.horizontal, 4).biliPlayerClearGlass(interactive: true, in: Capsule())
                .biliPlayerExpandedHitTarget(metrics: metrics)
        } else {
            HStack(spacing: metrics.controlSpacing) {
                if showsQuality {
                    VideoDetailInlineQualityMenuControl(
                        store: qualityStore, metrics: metrics, isLandscape: isLandscape, usesStandaloneGlass: true,
                        onPress: onQualityPress, onMenuWillOpen: onMenuWillOpen, onMenuDidClose: onMenuDidClose,
                        selectPlayVariant: selectPlayVariant)
                }
                if showsSubtitle {
                    subtitleButton.frame(width: metrics.controlHeight, height: metrics.controlHeight)
                        .biliPlayerClearGlass(interactive: true, in: Circle()).biliPlayerExpandedHitTarget(
                            metrics: metrics)
                }
            }
        }
    }
    @ViewBuilder private var subtitleButton: some View {
        if isLandscape {
            VideoDetailSubtitleMenuButton(
                store: subtitleStore, metrics: metrics, onMenuWillOpen: onMenuWillOpen, onSelect: onSelectSubtitleTrack)
        } else {
            VideoDetailSubtitleControlButton(
                store: subtitleStore, metrics: metrics, onSelect: onShowPortraitSubtitleSheet)
        }
    }
}

private struct VideoDetailTrailingDanmakuAndMoreControlsGroup: View {
    @Environment(\.playerNativeControlMetrics) private var metrics
    let usesFullscreenStatusChrome: Bool
    let onOpenDanmakuComposer: () -> Void
    let onMorePressBegan: () -> Void
    let onMorePressEnded: () -> Void
    let onMoreAction: () -> Void
    var body: some View {
        if usesFullscreenStatusChrome {
            HStack(spacing: 4) {
                SurfaceOnlyUIKitSendDanmakuButton(metrics: metrics, action: onOpenDanmakuComposer).frame(
                    width: metrics.controlHeight, height: metrics.controlHeight)
                Color.white.opacity(0.28).frame(width: 0.5, height: metrics.controlHeight * 0.44)
                SurfaceOnlyUIKitMoreControlsButton(
                    metrics: metrics, systemImageName: "gear", onPressBegan: onMorePressBegan,
                    onPressEnded: onMorePressEnded, action: onMoreAction
                ).frame(width: metrics.controlHeight, height: metrics.controlHeight).accessibilityLabel("更多播放设置")
            }.padding(.horizontal, 4).biliPlayerClearGlass(interactive: true, in: Capsule())
                .biliPlayerExpandedHitTarget(metrics: metrics)
        } else {
            SurfaceOnlyUIKitSendDanmakuButton(metrics: metrics, action: onOpenDanmakuComposer).frame(
                width: metrics.controlHeight, height: metrics.controlHeight
            ).biliPlayerClearGlass(interactive: true, in: Circle()).biliPlayerExpandedHitTarget(metrics: metrics)
        }
    }
}

private struct VideoDetailFullscreenStatusBarView: View {
    @Environment(\.playerNativeControlMetrics) private var metrics
    let title: String
    let onOpenCast: () -> Void
    var body: some View {
        let capsuleHeight = max(metrics.controlHeight - 6, 30)
        HStack(spacing: 12) {
            if !title.isEmpty {
                Text(title).font(.system(size: metrics.controlHeight >= 40 ? 14 : 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.98)).lineLimit(1).truncationMode(.tail).shadow(
                        color: .black.opacity(0.45), radius: 2, y: 1
                    ).padding(.horizontal, 12).frame(height: capsuleHeight).biliPlayerClearGlass(
                        interactive: false, in: Capsule()
                    ).allowsHitTesting(false)
            }
            Spacer(minLength: 8)
            HStack(spacing: 10) {
                PlayerCastOverlayButton(diameter: capsuleHeight, action: onOpenCast)
                HStack(spacing: 6) {
                    VideoDetailFullscreenClockStatus()
                    Text("·").font(.system(size: 13, weight: .bold)).foregroundStyle(.white.opacity(0.65))
                        .accessibilityHidden(true)
                    VideoDetailFullscreenBatteryStatus()
                }.padding(.horizontal, 12).frame(height: capsuleHeight)
                    .biliPlayerClearGlass(interactive: false, in: Capsule())
                    .allowsHitTesting(false)
            }
        }.frame(maxWidth: metrics.maxChromeWidth ?? .infinity).frame(maxWidth: .infinity, alignment: .center)
            .biliLiquidGlassForeground(shadowOpacity: 0.20)
    }
}
