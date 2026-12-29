import AVFoundation
import Combine
import SwiftUI
import UIKit

@MainActor final class LiveRoomSurfaceHost: UIView, PlayerSurfaceHosting {
    @MainActor final class State: ObservableObject {
        @Published var playerViewModel: PlayerStateViewModel
        @Published var usesLandscapeChrome = false
        @Published var isPortraitFullscreen = false
        @Published var isBareSurfaceTransitionActive = false
        @Published var retainsChromeDuringBareSurfaceTransition = false
        @Published var videoAspectRatio: CGFloat = 16.0 / 9.0
        init(playerViewModel: PlayerStateViewModel) { self.playerViewModel = playerViewModel }
        func setBareSurfaceTransitionActive(_ active: Bool, retainsChromeTree: Bool) {
            retainsChromeDuringBareSurfaceTransition = active && retainsChromeTree
            isBareSurfaceTransitionActive = active
        }
    }
    private let state: State
    private let playbackControlsVisibility = PlayerPlaybackControlsVisibilityModel()
    private weak var liveViewModel: LiveRoomViewModel?
    private let rotationStabilityState: LiveRotationSurfaceAlignmentState
    private let danmakuOverlayState: LiveDanmakuOverlayState
    private var videoGravity: AVLayerVideoGravity = .resizeAspect
    private let surfaceHostView: DirectUIKitPlayerSurfaceHostView
    private let overlayHostingController: UIHostingController<LiveRoomSurfaceRoot>
    private var cancellables = Set<AnyCancellable>()
    private var rotationChromePrewarmGeneration = 0
    private var isRotationChromePrewarming = false
    private var rotationChromePrewarmOriginalLandscape: Bool?
    private var allowsAutomaticInlinePictureInPicture = false
    private var isTornDown = false
    init(playerViewModel: PlayerStateViewModel, viewModel: LiveRoomViewModel, dependencies: AppDependencies,
        onRequestFullscreen: @escaping (PlayerStateViewModel?) -> Void,
        onExitFullscreen: @escaping (PlayerStateViewModel?) -> Void, onOpenAnchorProfile: ((VideoOwner) -> Void)? = nil
    ) {
        let state = State(playerViewModel: playerViewModel)
        let rotationStabilityState = viewModel.liveRotationSurfaceAlignmentState
        let danmakuOverlayState = LiveDanmakuOverlayState(
            store: viewModel.liveDanmakuRenderStore, rotationState: rotationStabilityState)
        let usesNativeSurface = dependencies.libraryStore.usesNativePlaybackSurface
        let isAudioOnly = viewModel.isLiveListenModeEnabled || playerViewModel.isAudioOnlyPlayback
        let allowsPiPController = dependencies.libraryStore.allowsPictureInPictureController && !isAudioOnly
        let allowsAutoInlinePiP = dependencies.libraryStore.pictureInPictureEnabled && !isAudioOnly
        self.state = state
        self.liveViewModel = viewModel
        self.rotationStabilityState = rotationStabilityState
        self.danmakuOverlayState = danmakuOverlayState
        self.allowsAutomaticInlinePictureInPicture = allowsAutoInlinePiP
        self.surfaceHostView = DirectUIKitPlayerSurfaceHostView(
            viewModel: playerViewModel, isPictureInPictureEnabled: allowsPiPController,
            allowsAutomaticPictureInPictureFromInline: allowsAutoInlinePiP,
            prefersNativePlaybackSurface: usesNativeSurface, showsNativePlaybackControls: false,
            showsNativePlaybackSpeeds: false, enablesNativeSurfaceGestures: false,
            nativeAllowsPictureInPicturePlayback: nil, bindsSurfaceImmediately: !viewModel.didTransferToSystemMiniPlayer,
            defersPublishedStateUpdates: true
        )
        self.overlayHostingController = UIHostingController(rootView: LiveRoomSurfaceRoot(
                state: state, playbackControlsVisibility: playbackControlsVisibility,
                danmakuOverlayState: danmakuOverlayState, viewModel: viewModel,
                dependencies: dependencies, onRequestFullscreen: onRequestFullscreen,
                onExitFullscreen: onExitFullscreen, onOpenAnchorProfile: onOpenAnchorProfile))
        super.init(frame: .zero)
        backgroundColor = .black
        surfaceHostView.isUserInteractionEnabled = false
        overlayHostingController.view.backgroundColor = .clear
        overlayHostingController.view.isOpaque = false
        if #available(iOS 16.4, *) { overlayHostingController.safeAreaRegions = [] }
        for subview in [surfaceHostView, overlayHostingController.view!] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            addSubview(subview)
            NSLayoutConstraint.activate([subview.leadingAnchor.constraint(equalTo: leadingAnchor),
                subview.trailingAnchor.constraint(equalTo: trailingAnchor),
                subview.topAnchor.constraint(equalTo: topAnchor),
                subview.bottomAnchor.constraint(equalTo: bottomAnchor), ])
        }
        Publishers.CombineLatest3(dependencies.libraryStore.$pictureInPictureEnabled,
            dependencies.libraryStore.$autoPictureInPictureOnExitEnabled, viewModel.$isLiveListenModeEnabled
        ).map { ($0 || $1, $0, $2) }.removeDuplicates { $0 == $1 }.receive(on: RunLoop.main).sink {
            [weak self, weak viewModel] allowsPiPController, allowsAutomaticInline, isListenMode in
            guard let self, !self.isTornDown, viewModel?.didTransferToSystemMiniPlayer != true else { return }
            let audioOnly = isListenMode || self.state.playerViewModel.isAudioOnlyPlayback
            let effectiveInline = allowsAutomaticInline && !audioOnly
            self.allowsAutomaticInlinePictureInPicture = effectiveInline
            self.surfaceHostView.setPictureInPictureEnabled(
                allowsPiPController && !audioOnly, allowsAutomaticInline: effectiveInline)
        }.store(in: &cancellables)
        viewModel.surfaceWindowPlacementProvider = { [weak self] in
            guard let self, !self.isTornDown, let window = self.window, self.bounds.width > 16 else {
                return (nil, nil)
            }
            return (self.convert(self.bounds, to: window), window)
        }
        viewModel.onRequestExitFullscreenForListenMode = { [weak state = self.state] in
            guard let state, state.isPortraitFullscreen || state.usesLandscapeChrome else { return }
            onExitFullscreen(state.playerViewModel)
        }
    }
    @available(*, unavailable) required init?(coder _: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layoutSubviews() {
        super.layoutSubviews()
        let width = bounds.width
        if width > 1 {
            let scale = window?.screen.scale ?? traitCollection.displayScale
            liveViewModel?.liveDanmakuRenderStore.updateRenderViewport(width: width, scale: scale)
        }
    }
    var surfaceView: UIView { self }
    func attach(to parent: UIViewController) {
        guard !isTornDown, overlayHostingController.parent == nil else { return }
        parent.addChild(overlayHostingController)
        overlayHostingController.didMove(toParent: parent)
    }
    func setPlayerViewModel(_ playerViewModel: PlayerStateViewModel) {
        guard !isTornDown, liveViewModel?.didTransferToSystemMiniPlayer != true,
            state.playerViewModel !== playerViewModel else { return }
        state.playerViewModel = playerViewModel
        surfaceHostView.setPlayerViewModel(playerViewModel)
        playerViewModel.setVideoGravity(videoGravity)
        playerViewModel.setAutomaticPictureInPictureFromInlineAllowed(
            allowsAutomaticInlinePictureInPicture && !playerViewModel.isAudioOnlyPlayback)
    }
    func setVideoGravity(_ gravity: AVLayerVideoGravity) {
        guard !isTornDown, liveViewModel?.didTransferToSystemMiniPlayer != true, videoGravity != gravity else { return }
        videoGravity = gravity
        surfaceHostView.setVideoGravity(gravity)
    }
    func setVideoAspectRatio(_ aspectRatio: CGFloat) {
        guard !isTornDown, aspectRatio > 0.1, abs(state.videoAspectRatio - aspectRatio) > 0.001 else { return }
        state.videoAspectRatio = aspectRatio
    }
    func setLandscape(_ landscape: Bool) {
        guard !isTornDown, state.usesLandscapeChrome != landscape else { return }
        state.usesLandscapeChrome = landscape
    }
    func setPortraitFullscreen(_ active: Bool) {
        guard !isTornDown, state.isPortraitFullscreen != active else { return }
        state.isPortraitFullscreen = active
    }
    func setBareSurfaceTransitionActive(_ active: Bool, retainsChromeTree: Bool) {
        guard !isTornDown else { return }
        cancelRotationChromePrewarm()
        if active {
            playbackControlsVisibility.hideForRotation()
            setOverlayVisible(false)
        }
        state.setBareSurfaceTransitionActive(active, retainsChromeTree: retainsChromeTree)
        danmakuOverlayState.setUpdatesDeferred(active)
        rotationStabilityState.setBareSurfaceTransitionActive(active)
        if !active { setOverlayVisible(true) }
    }
    func requestPlaybackControlsHideForRotation() {
        guard !isTornDown else { return }
        playbackControlsVisibility.hideForRotation()
    }
    private func setOverlayVisible(_ visible: Bool) {
        UIView.performWithoutAnimation {
            overlayHostingController.view.isHidden = !visible
            overlayHostingController.view.isUserInteractionEnabled = visible
        }
    }
    func tearDown() {
        guard !isTornDown else { return }
        isTornDown = true
        cancelRotationChromePrewarm()
        cancellables.removeAll()
        surfaceHostView.tearDown()
        surfaceHostView.removeFromSuperview()
        if overlayHostingController.parent != nil {
            overlayHostingController.willMove(toParent: nil)
            overlayHostingController.removeFromParent()
        }
        overlayHostingController.view.removeFromSuperview()
    }
    func prewarmRotationChrome() {
        guard !isRotationChromePrewarming, !state.isBareSurfaceTransitionActive else { return }
        isRotationChromePrewarming = true
        rotationChromePrewarmGeneration &+= 1
        let generation = rotationChromePrewarmGeneration
        let originalLandscape = state.usesLandscapeChrome
        rotationChromePrewarmOriginalLandscape = originalLandscape
        UIView.performWithoutAnimation {
            state.setBareSurfaceTransitionActive(true, retainsChromeTree: true)
            state.usesLandscapeChrome = !originalLandscape
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isRotationChromePrewarming, self.rotationChromePrewarmGeneration == generation else {
                return }
            self.layoutOverlayImmediately()
            UIView.performWithoutAnimation { self.state.usesLandscapeChrome = originalLandscape }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isRotationChromePrewarming, self.rotationChromePrewarmGeneration == generation
                else { return }
                self.layoutOverlayImmediately()
                UIView.performWithoutAnimation {
                    self.state.setBareSurfaceTransitionActive(false, retainsChromeTree: false)
                }
                self.isRotationChromePrewarming = false
                self.rotationChromePrewarmOriginalLandscape = nil
            }
        }
    }
    func cancelRotationChromePrewarm() {
        guard isRotationChromePrewarming else { return }
        rotationChromePrewarmGeneration &+= 1
        isRotationChromePrewarming = false
        let originalLandscape = rotationChromePrewarmOriginalLandscape
        rotationChromePrewarmOriginalLandscape = nil
        UIView.performWithoutAnimation {
            if let originalLandscape { state.usesLandscapeChrome = originalLandscape }
            state.setBareSurfaceTransitionActive(false, retainsChromeTree: false)
        }
    }
    func refreshLayoutImmediately() {
        UIView.performWithoutAnimation {
            setNeedsLayout()
            layoutIfNeeded()
            surfaceHostView.refreshLayoutImmediately()
            if !state.isBareSurfaceTransitionActive { layoutOverlayImmediately() }
        }
    }
    private func layoutOverlayImmediately() {
        overlayHostingController.view.setNeedsLayout()
        overlayHostingController.view.layoutIfNeeded()
    }
}

private struct LiveRoomSurfaceRoot: View {
    @ObservedObject var state: LiveRoomSurfaceHost.State
    @ObservedObject var playbackControlsVisibility: PlayerPlaybackControlsVisibilityModel
    let danmakuOverlayState: LiveDanmakuOverlayState
    @ObservedObject var viewModel: LiveRoomViewModel
    let dependencies: AppDependencies
    let onRequestFullscreen: (PlayerStateViewModel?) -> Void
    let onExitFullscreen: (PlayerStateViewModel?) -> Void
    let onOpenAnchorProfile: ((VideoOwner) -> Void)?
    var body: some View {
        LiveRoomSurfaceOnlyOverlay(
            playerViewModel: state.playerViewModel, state: state,
            playbackControlsVisibility: playbackControlsVisibility, danmakuOverlayState: danmakuOverlayState,
            viewModel: viewModel, dependencies: dependencies, onRequestFullscreen: onRequestFullscreen,
            onExitFullscreen: onExitFullscreen, onOpenAnchorProfile: onOpenAnchorProfile
        ).id(ObjectIdentifier(state.playerViewModel)).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.clear).ignoresSafeArea().sheet(isPresented: $viewModel.isShowingLivePlaybackDiagnostics) {
                LivePlaybackDiagnosticsSheet(viewModel: viewModel).softTopScrollEdgeContainer()
                    .appNativeNonVideoSheetSizing(kind: .mediumOrLarge, wideSizing: .form)
            }.sheet(isPresented: $viewModel.isShowingLiveDanmakuSettings) {
                LiveDanmakuSettingsSheet(viewModel: viewModel).softTopScrollEdgeContainer()
                    .appNativeNonVideoSheetSizing(kind: .mediumOrLarge, wideSizing: .form)
            }
    }
}

private struct LiveRoomSurfaceOnlyOverlay: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    let playerViewModel: PlayerStateViewModel
    @ObservedObject var state: LiveRoomSurfaceHost.State
    @ObservedObject var playbackControlsVisibility: PlayerPlaybackControlsVisibilityModel
    let danmakuOverlayState: LiveDanmakuOverlayState
    @ObservedObject var viewModel: LiveRoomViewModel
    private let libraryStore: LibraryStore
    let dependencies: AppDependencies
    let onRequestFullscreen: (PlayerStateViewModel?) -> Void
    let onExitFullscreen: (PlayerStateViewModel?) -> Void
    let onOpenAnchorProfile: ((VideoOwner) -> Void)?
    @StateObject private var surfaceState: PlayerSurfaceStateModel
    @StateObject private var rotationTransitionSnapshotModel = PlayerRotationTransitionSnapshotModel()
    @StateObject private var seekTransitionSnapshotModel = PlayerRotationTransitionSnapshotModel()
    @StateObject private var appBackgroundRecoverySnapshotModel = PlayerRotationTransitionSnapshotModel()
    @StateObject private var speedBoostModel = PlayerSpeedBoostModel()
    @StateObject private var seekPreviewBox = PlayerSeekPreviewModelBox()
    @StateObject private var playbackProgressCoordinator = PlayerPlaybackProgressCoordinator()
    @StateObject private var progressReporter = PlayerPlaybackProgressReporter()
    @State private var lastPreparedScrubProgress = -1.0
    @State private var isLandscapeMoreControlsPresented = false
    @State private var pendingPortraitCastAfterFullscreenExit = false
    @State private var pendingPortraitCastTask: Task<Void, Never>?
    @StateObject private var screenLockModel = PlayerFullscreenScreenLockModel()
    @State private var isScreenLocked = false
    init(playerViewModel: PlayerStateViewModel, state: LiveRoomSurfaceHost.State,
        playbackControlsVisibility: PlayerPlaybackControlsVisibilityModel,
        danmakuOverlayState: LiveDanmakuOverlayState, viewModel: LiveRoomViewModel, dependencies: AppDependencies,
        onRequestFullscreen: @escaping (PlayerStateViewModel?) -> Void,
        onExitFullscreen: @escaping (PlayerStateViewModel?) -> Void, onOpenAnchorProfile: ((VideoOwner) -> Void)?) {
        self.playerViewModel = playerViewModel
        self.state = state
        self.playbackControlsVisibility = playbackControlsVisibility
        self.danmakuOverlayState = danmakuOverlayState
        self.viewModel = viewModel
        self.libraryStore = dependencies.libraryStore
        self.dependencies = dependencies
        self.onRequestFullscreen = onRequestFullscreen
        self.onExitFullscreen = onExitFullscreen
        self.onOpenAnchorProfile = onOpenAnchorProfile
        _surfaceState = StateObject(wrappedValue: PlayerSurfaceStateModel(viewModel: playerViewModel))
    }
    var body: some View {
        let context = runtimeContext
        let renderContext = context.renderContext
        let renderState = BiliPlayerViewRenderState(
            context: renderContext, verticalSizeClass: verticalSizeClass, horizontalSizeClass: horizontalSizeClass)
        let visibilityActions = renderState.visibilityActions
        let nativeActions = BiliPlayerNativeControlsActionBuilder(
            viewModel: playerViewModel, configuration: renderContext.configuration,
            visibilityActions: visibilityActions, seekPreviewModel: renderContext.seekPreviewModel,
            seekPreviewAPI: renderContext.seekPreviewAPI, seekPreviewContext: renderContext.seekPreviewContext,
            holdCurrentFrameForSeek: holdCurrentFrameForSeek, prepareUserSeekWarmup: prepareUserSeekWarmupIfNeeded,
            resetPreparedScrubProgress: { lastPreparedScrubProgress = -1 }).actions
        let chromeState = surfaceChromeState(context: renderContext, renderState: renderState)
        GeometryReader { proxy in
            let dynamicMetrics = PlayerNativeControlMetrics.adaptive(
                for: proxy.size, horizontalSizeClass: horizontalSizeClass, verticalSizeClass: verticalSizeClass,
                isFullscreen: fullscreenMode != nil, isLandscapeFullscreen: fullscreenMode?.isLandscape == true,
                isLive: true)
            ZStack {
                if viewModel.isLiveListenModeEnabled {
                    LiveListenArtworkLayer(viewModel: viewModel).allowsHitTesting(false).zIndex(0.5)
                }
                if keepsChromeMounted {
                    Group {
                        BiliPlayerSurfaceGestureLayerHost(
                            content: Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity),
                            visibilityActions: visibilityActions, speedBoostActions: renderState.speedBoostActions,
                            viewModel: playerViewModel,
                            allowsDoubleTapPlaybackToggle: configuration.allowsDoubleTapPlaybackToggle,
                            seekPreviewModel: renderContext.seekPreviewModel,
                            seekPreviewAPI: renderContext.seekPreviewAPI,
                            seekPreviewContext: renderContext.seekPreviewContext,
                            holdCurrentFrameForSeek: holdCurrentFrameForSeek,
                            prepareUserSeekWarmup: prepareUserSeekWarmupIfNeeded,
                            resetPreparedScrubProgress: { lastPreparedScrubProgress = -1 },
                            isFullscreenActive: fullscreenMode != nil,
                            isScreenLocked: isScreenLocked,
                            onLockedSingleTap: { screenLockModel.toggleUnlockButtonVisibility() }).zIndex(1)
                        BiliPlayerSurfaceOverlayLayer(
                            state: chromeState, speedBoostModel: renderContext.speedBoostModel,
                            seekPreviewModel: renderContext.seekPreviewModel,
                            hidesLockedSpeedBoostIndicator: dependencies.libraryStore.hidesLockedSpeedBoostIndicator
                        ).zIndex(2)
                        BiliPlayerControlsOverlayLayer(state: chromeState,
                            playbackControls: AnyView(BiliPlayerNativeControlsHost(
                                    context: renderContext, renderState: renderState, actions: nativeActions,
                                    usesEnvironmentControlMetrics: true))
                        ).environment(\.playerNativeControlMetrics, dynamicMetrics).zIndex(3)
                        PlayerFullscreenScreenLockOverlay(
                            isFullscreenActive: fullscreenMode != nil && !viewModel.isLiveListenModeEnabled,
                            isLocked: isScreenLocked,
                            isUnlockButtonVisible: screenLockModel.isUnlockButtonVisible,
                            showsPlaybackControls: renderState.showsActivePlaybackControls,
                            playbackControlsOpacity: playbackControlsVisibility.opacity,
                            playbackControlsAllowsHitTesting: playbackControlsVisibility.acceptsHitTesting,
                            onToggleLock: toggleFullscreenScreenLock
                        ).environment(\.playerNativeControlMetrics, dynamicMetrics).zIndex(4.5)
                        if fullscreenMode?.isLandscape == true, isLandscapeMoreControlsPresented {
                            LiveRoomLandscapeSettingsDrawerOverlay(
                                viewModel: viewModel, drawerWidth: min(340, max(280, proxy.size.width * 0.42)),
                                close: { isLandscapeMoreControlsPresented = false }).zIndex(9)
                        }
                    }.opacity(state.isBareSurfaceTransitionActive ? 0 : 1)
                        .allowsHitTesting(!state.isBareSurfaceTransitionActive)
                }
                if !viewModel.isLiveListenModeEnabled {
                    LiveDanmakuOverlay(
                        state: danmakuOverlayState,
                        shouldDriveLiveDanmaku: surfaceState.isPlaying || playerViewModel.wantsAutoplay,
                        hasPresentedPlayback: surfaceState.hasPresentedPlayback,
                        usesLandscapeChrome: state.usesLandscapeChrome,
                        isLayoutTransitioning: state.isBareSurfaceTransitionActive,
                        videoAspectRatio: state.videoAspectRatio).allowsHitTesting(false).zIndex(2.5)
                }
                PlayerActiveCastPlaceholderOverlay(
                    isFullscreen: fullscreenMode != nil || state.isBareSurfaceTransitionActive,
                    isAudioOnly: viewModel.isLiveListenModeEnabled,
                    isCastPagePresented: viewModel.isShowingPortraitCast,
                    localPlayer: playerViewModel,
                    onReturnToCastPage: openCast,
                    onExitCastToLocal: { _ in
                        playerViewModel.play()
                    }
                ).zIndex(6.5)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.clear).background {
            PlaybackDetailPlayerReadinessProbe(
                playerViewModel: playerViewModel, context: .live(roomID: viewModel.roomID, title: viewModel.title))
        }.environmentObject(dependencies).environmentObject(libraryStore).environment(libraryStore)
            .environment(\.appThemeTintColor, libraryStore.appTintColor)
            .environment(\.playerNativeControlMetrics, renderState.controlMetrics).biliPlayerLifecycle(
                isFullscreenActive: configuration.isFullscreenActive, presentation: configuration.presentation,
                isLayoutTransitioning: configuration.isLayoutTransitioning,
                isSecondaryControlsPresented: configuration.isSecondaryControlsPresented,
                isPictureInPictureEnabled: libraryStore.allowsPictureInPictureController
                    && !viewModel.isLiveListenModeEnabled, actions: context.lifecycleActions)
            .onChange(of: state.isBareSurfaceTransitionActive) { _, isActive in
                if isActive {
                    isLandscapeMoreControlsPresented = false
                    playbackControlsVisibility.hideForRotation()
                } else {
                    presentPendingPortraitCastIfReady()
                }
            }.onChange(of: state.usesLandscapeChrome) { _, _ in
                guard !state.isBareSurfaceTransitionActive else { return }
                viewModel.isShowingPortraitCast = false
                playbackControlsVisibility.hideForRotation()
                resetFullscreenScreenLockIfNeeded()
                presentPendingPortraitCastIfReady()
            }.onChange(of: state.isPortraitFullscreen) { _, _ in
                guard !state.isBareSurfaceTransitionActive else { return }
                viewModel.isShowingPortraitCast = false
                playbackControlsVisibility.hideForRotation()
                resetFullscreenScreenLockIfNeeded()
                presentPendingPortraitCastIfReady()
            }.onChange(of: viewModel.isLiveListenModeEnabled) { _, isListen in
                if isListen {
                    pendingPortraitCastAfterFullscreenExit = false
                    pendingPortraitCastTask?.cancel()
                    pendingPortraitCastTask = nil
                    viewModel.isShowingPortraitCast = false
                    resetFullscreenScreenLockIfNeeded(force: true)
                }
            }.onReceive(playerViewModel.$isFullscreenScreenLocked.removeDuplicates()) { locked in
                if isScreenLocked != locked { isScreenLocked = locked }
                if !locked { screenLockModel.reset() }
            }.onDisappear {
                pendingPortraitCastAfterFullscreenExit = false
                pendingPortraitCastTask?.cancel()
                pendingPortraitCastTask = nil
                viewModel.isShowingPortraitCast = false
                resetFullscreenScreenLockIfNeeded(force: true)
            }.onChange(of: fullscreenMode?.isLandscape != true) { _, isExited in
                if isExited {
                    isLandscapeMoreControlsPresented = false
                    presentPendingPortraitCastIfReady()
                }
            }.onChange(of: surfaceState.isUserSeeking) { _, isUserSeeking in
                if isUserSeeking {
                    holdCurrentFrameForSeek()
                } else {
                    seekTransitionSnapshotModel.releaseForSeekTransition(
                        isReadyForReveal: { playerViewModel.isSeekRecoverySnapshotReadyForReveal() },
                        onReleased: { playerViewModel.finishUserSeekVisualReveal() })
                }
            }
    }
    private var fullscreenMode: PlayerFullscreenMode? {
        if state.isPortraitFullscreen { return .portrait }
        return state.usesLandscapeChrome ? .landscape(.landscapeRight) : nil
    }
    private var keepsChromeMounted: Bool {
        !state.isBareSurfaceTransitionActive || state.retainsChromeDuringBareSurfaceTransition
    }
    private func openPlaybackSettings() {
        playbackControlsVisibility.cancelAutoHide()
        if fullscreenMode?.isLandscape == true {
            isLandscapeMoreControlsPresented = true
        } else { viewModel.isShowingPortraitPlaybackSettings = true }
    }
    private func openCast() {
        playbackControlsVisibility.cancelAutoHide()
        if fullscreenMode != nil {
            isLandscapeMoreControlsPresented = false
            resetFullscreenScreenLockIfNeeded(force: true)
            pendingPortraitCastAfterFullscreenExit = true
            pendingPortraitCastTask?.cancel()
            onExitFullscreen(playerViewModel)
            pendingPortraitCastTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard !Task.isCancelled else { return }
                presentPendingPortraitCastIfReady()
            }
        } else {
            viewModel.isShowingPortraitCast = true
        }
    }
    private func presentPendingPortraitCastIfReady() {
        guard pendingPortraitCastAfterFullscreenExit,
              fullscreenMode == nil,
              !state.isBareSurfaceTransitionActive
        else { return }
        pendingPortraitCastAfterFullscreenExit = false
        pendingPortraitCastTask?.cancel()
        pendingPortraitCastTask = Task { @MainActor in
            await Task.yield()
            guard !Task.isCancelled, fullscreenMode == nil else { return }
            viewModel.isShowingPortraitCast = true
        }
    }
    private func toggleFullscreenScreenLock() {
        Haptics.light()
        if isScreenLocked {
            isScreenLocked = false
            playerViewModel.setFullscreenScreenLocked(false)
            screenLockModel.hideUnlockButton(animated: true)
            playbackControlsVisibility.showAndSchedule(
                showsPlaybackControls: keepsChromeMounted, isLayoutTransitioning: state.isBareSurfaceTransitionActive)
            AccessibilityNotification.Announcement("已解除屏幕锁定").post()
        } else {
            isLandscapeMoreControlsPresented = false
            pendingPortraitCastAfterFullscreenExit = false
            pendingPortraitCastTask?.cancel()
            pendingPortraitCastTask = nil
            viewModel.isShowingPortraitPlaybackSettings = false
            viewModel.isShowingPortraitCast = false
            isScreenLocked = true
            playerViewModel.setFullscreenScreenLocked(true)
            playbackControlsVisibility.hide(animated: true)
            screenLockModel.showUnlockButtonAndScheduleAutoHide(animated: true)
            AccessibilityNotification.Announcement("已锁定屏幕").post()
        }
    }
    private func resetFullscreenScreenLockIfNeeded(force: Bool = false) {
        guard force || PlayerFullscreenScreenLockPolicy.shouldResetLock(
            isFullscreenActive: fullscreenMode != nil, isAudioOnlyPlayback: viewModel.isLiveListenModeEnabled
        ) else { return }
        if isScreenLocked { isScreenLocked = false }
        if playerViewModel.isFullscreenScreenLocked { playerViewModel.setFullscreenScreenLocked(false) }
        screenLockModel.reset()
    }
    private var configuration: BiliPlayerViewConfiguration {
        let supportsFullscreen = LiveRoomVideoDetailLayoutPolicy.supportsFullscreen(
            videoAspectRatio: state.videoAspectRatio)
        let usesPortraitRoomControls = fullscreenMode == nil && onOpenAnchorProfile != nil
        let leading: AnyView? = keepsChromeMounted
            ? AnyView(LiveRoomLeadingMediaControlsGroup(viewModel: viewModel, isFullscreen: fullscreenMode != nil)) : nil
        let trailing: AnyView? = keepsChromeMounted
            ? AnyView(LiveRoomTrailingControlsGroup(
                viewModel: viewModel, isFullscreen: fullscreenMode != nil, onOpenMoreControls: openPlaybackSettings)) : nil
        let requestFS: (() -> Void)? = (supportsFullscreen && !viewModel.isLiveListenModeEnabled)
            ? { onRequestFullscreen(playerViewModel) } : nil
        let showSettings: (() -> Void)? = usesPortraitRoomControls ? nil : { openPlaybackSettings() }
        let isSecondary = viewModel.isShowingPortraitPlaybackSettings
            || viewModel.isShowingPortraitCast
            || isLandscapeMoreControlsPresented
        return BiliPlayerViewOptions(
            presentation: fullscreenMode == nil ? .embedded : .fullScreen, showsNavigationChrome: false,
            showsPlaybackControls: keepsChromeMounted && !isScreenLocked, allowsDoubleTapPlaybackToggle: true,
            showsStartupLoadingIndicator: keepsChromeMounted, pausesOnDisappear: false,
            controlsLeadingAccessory: leading, controlsAccessory: trailing,
            showsMoreControls: false, controlLayout: .livePiliPod,
            replacesStandardMoreControls: true, controlsBottomLift: 0,
            controlsHorizontalInset: 0, isDanmakuEnabled: viewModel.isDanmakuEnabled,
            onShowDanmakuSettings: showSettings,
            isSecondaryControlsPresented: isSecondary, keepsPlayerSurfaceStable: true, fullscreenMode: fullscreenMode,
            isLayoutTransitioning: state.isBareSurfaceTransitionActive, usesLiveSurfaceDuringLayoutTransition: true,
            disablesSurfaceImplicitLayoutAnimations: true, showsRotationTransitionSnapshot: false,
            onRequestFullscreen: requestFS, onExitFullscreen: { onExitFullscreen(playerViewModel) })
    }
    private var runtimeContext: BiliPlayerViewRuntimeContext {
        BiliPlayerViewRuntimeContextBuilder(
            dependencies: dependencies, libraryStore: libraryStore, viewModel: playerViewModel,
            surfaceState: surfaceState, playbackControlsVisibility: playbackControlsVisibility,
            rotationTransitionSnapshotModel: rotationTransitionSnapshotModel,
            seekTransitionSnapshotModel: seekTransitionSnapshotModel,
            appBackgroundRecoverySnapshotModel: appBackgroundRecoverySnapshotModel, speedBoostModel: speedBoostModel,
            seekPreviewModel: seekPreviewBox.model, playbackProgressCoordinator: playbackProgressCoordinator,
            progressReporter: progressReporter, historyVideo: nil, historyCID: nil, historyDuration: nil,
            configuration: configuration, isPictureInPictureEnabled: libraryStore.allowsPictureInPictureController
                && !viewModel.isLiveListenModeEnabled, videoGravity: playerViewModel.videoAspectMode.videoGravity,
            holdCurrentFrameForSeek: holdCurrentFrameForSeek, prepareUserSeekWarmup: prepareUserSeekWarmupIfNeeded,
            resetPreparedScrubProgress: { lastPreparedScrubProgress = -1 }).context
    }
    private func surfaceChromeState(context: BiliPlayerViewRenderContext, renderState: BiliPlayerViewRenderState)
        -> BiliPlayerSurfaceChromeState {
        let topCenter = (keepsChromeMounted && fullscreenMode != nil)
            ? AnyView(LiveRoomFullscreenStatusBarView(
                viewModel: viewModel,
                onOpenAnchorProfile: onOpenAnchorProfile,
                onOpenCast: openCast
            ))
            : nil
        let topTrailing = (keepsChromeMounted && fullscreenMode == nil && !viewModel.isLiveListenModeEnabled)
            ? AnyView(PlayerCastOverlayButton(
                isDisabled: viewModel.streamCandidates.isEmpty,
                action: openCast
            ))
            : nil
        return BiliPlayerSurfaceChromeState(
            presentation: context.configuration.presentation, surfaceOverlay: nil, rotationSnapshot: nil,
            seekSnapshot: seekTransitionSnapshotModel.snapshot,
            appBackgroundRecoverySnapshot: appBackgroundRecoverySnapshotModel.snapshot, rotationFallbackCoverURL: nil,
            rotationSnapshotOpacity: 0, seekSnapshotOpacity: seekTransitionSnapshotModel.opacity,
            appBackgroundRecoverySnapshotOpacity: appBackgroundRecoverySnapshotModel.opacity,
            constrainsRotationSnapshotToVideoAspect: false,
            showsPlayerLoadingChrome: renderState.showsPlayerLoadingChrome,
            isBuffering: context.surfaceState.isBuffering, isPlaying: context.surfaceState.isPlaying,
            hasPresentedPlayback: context.surfaceState.hasPresentedPlayback,
            showsInlineLoadingProgress: renderState.showsInlineLoadingProgress,
            isUserSeeking: context.surfaceState.isUserSeeking,
            showsActivePlaybackControls: renderState.showsActivePlaybackControls,
            playbackControlsOpacity: playbackControlsVisibility.opacity,
            playbackControlsAllowsHitTesting: playbackControlsVisibility.acceptsHitTesting,
            topLeadingControlsAccessory: context.configuration.topLeadingControlsAccessory,
            topCenterControlsAccessory: topCenter, topTrailingControlsAccessory: topTrailing,
            isFullscreenActive: context.configuration.isFullscreenActive,
            controlsBottomLift: context.configuration.controlsBottomLift,
            controlsHorizontalInset: context.configuration.controlsHorizontalInset, contentInsets: EdgeInsets(),
            errorMessage: context.surfaceState.errorMessage)
    }
    private func prepareUserSeekWarmupIfNeeded(_ progress: Double, force: Bool = false) {
        let clampedProgress = min(max(progress, 0), 1)
        guard force || abs(clampedProgress - lastPreparedScrubProgress) >= 0.008 else { return }
        lastPreparedScrubProgress = clampedProgress
        configuration.onPrepareForUserSeek?(clampedProgress)
    }
    private func holdCurrentFrameForSeek() {
        seekTransitionSnapshotModel.hold(hasPresentedPlayback: surfaceState.hasPresentedPlayback,
            surfaceLayoutGeneration: playerViewModel.surfaceLayoutGeneration
        ) { playerViewModel.makePlaybackTransitionSnapshot() }
    }
}

private struct LiveListenArtworkLayer: View {
    @ObservedObject var viewModel: LiveRoomViewModel
    var body: some View {
        GeometryReader { proxy in
            let isCompactHeight = proxy.size.height < 260
            let coverSide = min(max(proxy.size.height * (isCompactHeight ? 0.56 : 0.44), 76), 148)
            let cardShape = RoundedRectangle(cornerRadius: 14, style: .continuous)
            ZStack {
                LinearGradient(
                    colors: [Color(red: 0.08, green: 0.09, blue: 0.13), Color(red: 0.04, green: 0.05, blue: 0.08)],
                    startPoint: .topLeading, endPoint: .bottomTrailing)
                if let coverURL = viewModel.displayCoverImageURL {
                    CachedRemoteImage(url: coverURL, targetPixelSize: 320, animatesAppearance: false) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        Color.clear
                    }.frame(width: proxy.size.width, height: proxy.size.height).clipped().blur(radius: 26).opacity(0.45)
                }
                Color.black.opacity(0.42)
                VStack(spacing: isCompactHeight ? 8 : 12) {
                    cardShape.fill(Color.white.opacity(0.08)).frame(width: coverSide, height: coverSide).overlay {
                        CachedRemoteImage(url: viewModel.displayCoverImageURL,
                            fallbackURL: viewModel.anchorFace.flatMap { URL(string: $0) }, targetPixelSize: 420,
                            animatesAppearance: false) { image in
                            image.resizable().scaledToFill()
                        } placeholder: {
                            Image(systemName: "headphones").font(.system(size: coverSide * 0.34, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.8))
                        }.frame(width: coverSide, height: coverSide).clipShape(cardShape)
                    }.overlay { cardShape.strokeBorder(Color.white.opacity(0.18), lineWidth: 0.75) }
                        .shadow(color: .black.opacity(0.35), radius: 14, y: 8)
                    Label(viewModel.isSwitchingLiveListenMode ? "切换音频流中..." : "听直播中", systemImage: "headphones")
                        .font(.caption.weight(.semibold)).foregroundStyle(.white).padding(.horizontal, 10)
                        .padding(.vertical, 4).background(Color.white.opacity(0.16), in: Capsule())
                    if !isCompactHeight {
                        VStack(spacing: 3) {
                            Text(viewModel.title).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                                .lineLimit(1)
                            Text(viewModel.anchorName).font(.caption).foregroundStyle(.white.opacity(0.76)).lineLimit(1)
                        }.padding(.horizontal, 28)
                    }
                }.padding(.vertical, 12)
            }.frame(width: proxy.size.width, height: proxy.size.height).clipped()
        }
    }
}
