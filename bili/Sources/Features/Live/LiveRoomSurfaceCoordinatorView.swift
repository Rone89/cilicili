import AVFoundation
import Combine
import SwiftUI
import UIKit

/// 直播播放器的正式视频层协调入口。
/// SwiftUI 仍拥有直播详情内容与控件，UIKit 只托管稳定的 player surface 容器。
struct LiveRoomSurfaceCoordinatorView: UIViewControllerRepresentable {
    @ObservedObject var viewModel: LiveRoomViewModel
    let playbackSession: PlaybackSession
    let dependencies: AppDependencies
    let usesLandscapeChrome: Bool
    let usesPortraitFullscreen: Bool
    let onRequestFullscreen: (PlayerStateViewModel?) -> Void
    let onExitFullscreen: (PlayerStateViewModel?) -> Void

    func makeUIViewController(context _: Context) -> LiveRoomSurfaceCoordinatorViewController {
        LiveRoomSurfaceCoordinatorViewController(
            viewModel: viewModel,
            playbackSession: playbackSession,
            dependencies: dependencies,
            usesLandscapeChrome: usesLandscapeChrome,
            usesPortraitFullscreen: usesPortraitFullscreen,
            onRequestFullscreen: onRequestFullscreen,
            onExitFullscreen: onExitFullscreen
        )
    }

    func updateUIViewController(
        _ viewController: LiveRoomSurfaceCoordinatorViewController,
        context _: Context
    ) {
        viewController.update(
            playbackSession: playbackSession,
            usesLandscapeChrome: usesLandscapeChrome,
            usesPortraitFullscreen: usesPortraitFullscreen
        )
    }
}

@MainActor
final class LiveRoomSurfaceCoordinatorViewController: UIViewController {
    private let viewModel: LiveRoomViewModel
    private let dependencies: AppDependencies
    private let onRequestFullscreen: (PlayerStateViewModel?) -> Void
    private let onExitFullscreen: (PlayerStateViewModel?) -> Void
    private let playerContainer = UIView()
    private var playbackSession: PlaybackSession
    private var usesLandscapeChrome: Bool
    private var usesPortraitFullscreen: Bool

    private lazy var surfaceController: PlayerSurfaceController = {
        PlayerSurfaceController(
            parentViewController: self,
            containerView: playerContainer,
            makeHost: { [weak self] playerViewModel in
                guard let self, !self.viewModel.didTransferToSystemMiniPlayer else { return nil }
                return LiveRoomSurfaceHost(
                    playerViewModel: playerViewModel,
                    viewModel: self.viewModel,
                    dependencies: self.dependencies,
                    onRequestFullscreen: self.onRequestFullscreen,
                    onExitFullscreen: self.onExitFullscreen
                )
            }
        )
    }()

    init(
        viewModel: LiveRoomViewModel,
        playbackSession: PlaybackSession,
        dependencies: AppDependencies,
        usesLandscapeChrome: Bool,
        usesPortraitFullscreen: Bool,
        onRequestFullscreen: @escaping (PlayerStateViewModel?) -> Void,
        onExitFullscreen: @escaping (PlayerStateViewModel?) -> Void
    ) {
        self.viewModel = viewModel
        self.playbackSession = playbackSession
        self.dependencies = dependencies
        self.usesLandscapeChrome = usesLandscapeChrome
        self.usesPortraitFullscreen = usesPortraitFullscreen
        self.onRequestFullscreen = onRequestFullscreen
        self.onExitFullscreen = onExitFullscreen
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        playerContainer.backgroundColor = .black
        view.addSubview(playerContainer)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        playerContainer.frame = view.bounds
        bindSurface()
    }

    func update(
        playbackSession: PlaybackSession,
        usesLandscapeChrome: Bool,
        usesPortraitFullscreen: Bool
    ) {
        self.playbackSession = playbackSession
        self.usesLandscapeChrome = usesLandscapeChrome
        self.usesPortraitFullscreen = usesPortraitFullscreen
        guard isViewLoaded else { return }
        bindSurface()
    }

    private func bindSurface() {
        viewModel.onPrepareSurfaceForMiniPlayerTransfer = { [weak self] in
            self?.surfaceController.tearDownAndReleaseHost(lockForTransfer: true)
        }
        guard !viewModel.didTransferToSystemMiniPlayer else {
            surfaceController.tearDownAndReleaseHost(lockForTransfer: true)
            return
        }
        let layout = PlayerSurfaceLayout(
            frame: playerContainer.bounds,
            videoAspectRatio: 16.0 / 9.0,
            videoGravity: .resizeAspect,
            usesLandscapeChrome: usesLandscapeChrome,
            usesPortraitFullscreen: usesPortraitFullscreen,
            isTransitioning: false
        )
        surfaceController.bind(to: playbackSession, layout: layout)
    }
}

@MainActor
final class LiveRoomSurfaceHost: UIView, PlayerSurfaceHosting {
    @MainActor
    final class State: ObservableObject {
        @Published var playerViewModel: PlayerStateViewModel
        @Published var usesLandscapeChrome = false
        @Published var isPortraitFullscreen = false
        @Published var isBareSurfaceTransitionActive = false
        @Published var retainsChromeDuringBareSurfaceTransition = false
        @Published var videoAspectRatio: CGFloat = 16.0 / 9.0

        init(playerViewModel: PlayerStateViewModel) {
            self.playerViewModel = playerViewModel
        }

        func setBareSurfaceTransitionActive(_ active: Bool, retainsChromeTree: Bool) {
            if active {
                retainsChromeDuringBareSurfaceTransition = retainsChromeTree
                isBareSurfaceTransitionActive = true
            } else {
                isBareSurfaceTransitionActive = false
                retainsChromeDuringBareSurfaceTransition = false
            }
        }
    }

    private let state: State
    private weak var liveViewModel: LiveRoomViewModel?
    private let rotationStabilityState: LiveRotationSurfaceAlignmentState
    private let danmakuOverlayState: LiveDanmakuOverlayState
    private var videoGravity: AVLayerVideoGravity = .resizeAspect
    // Keep the decoded video layer inside pure UIKit (`DirectUIKitPlayerSurfaceHostView`).
    // Avoid hosting SwiftUI `VideoSurfaceView` here so PiP / PlayerStateViewModel
    // state updates can never trigger an infinite `updateUIView -> attachSurface` loop.
    private let surfaceHostView: DirectUIKitPlayerSurfaceHostView
    private let overlayHostingController: UIHostingController<LiveRoomSurfaceRoot>
    private var cancellables = Set<AnyCancellable>()
    private var rotationChromePrewarmGeneration = 0
    private var isRotationChromePrewarming = false
    private var rotationChromePrewarmOriginalLandscape: Bool?
    private var allowsAutomaticInlinePictureInPicture = false
    private var isTornDown = false

    init(
        playerViewModel: PlayerStateViewModel,
        viewModel: LiveRoomViewModel,
        dependencies: AppDependencies,
        onRequestFullscreen: @escaping (PlayerStateViewModel?) -> Void,
        onExitFullscreen: @escaping (PlayerStateViewModel?) -> Void,
        onOpenAnchorProfile: ((VideoOwner) -> Void)? = nil
    ) {
        let state = State(playerViewModel: playerViewModel)
        let rotationStabilityState = viewModel.liveRotationSurfaceAlignmentState
        let danmakuOverlayState = LiveDanmakuOverlayState(
            store: viewModel.liveDanmakuRenderStore,
            rotationState: rotationStabilityState
        )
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
            viewModel: playerViewModel,
            isPictureInPictureEnabled: allowsPiPController,
            allowsAutomaticPictureInPictureFromInline: allowsAutoInlinePiP,
            prefersNativePlaybackSurface: usesNativeSurface,
            showsNativePlaybackControls: false,
            showsNativePlaybackSpeeds: false,
            enablesNativeSurfaceGestures: false,
            nativeAllowsPictureInPicturePlayback: nil,
            bindsSurfaceImmediately: !viewModel.didTransferToSystemMiniPlayer
        )
        self.overlayHostingController = UIHostingController(
            rootView: LiveRoomSurfaceRoot(
                state: state,
                danmakuOverlayState: danmakuOverlayState,
                viewModel: viewModel,
                dependencies: dependencies,
                onRequestFullscreen: onRequestFullscreen,
                onExitFullscreen: onExitFullscreen,
                onOpenAnchorProfile: onOpenAnchorProfile
            )
        )
        super.init(frame: .zero)

        backgroundColor = .black
        surfaceHostView.translatesAutoresizingMaskIntoConstraints = false
        surfaceHostView.isUserInteractionEnabled = false
        overlayHostingController.view.backgroundColor = .clear
        overlayHostingController.view.isOpaque = false
        if #available(iOS 16.4, *) {
            overlayHostingController.safeAreaRegions = []
        }
        overlayHostingController.view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(surfaceHostView)
        addSubview(overlayHostingController.view)
        NSLayoutConstraint.activate([
            surfaceHostView.leadingAnchor.constraint(equalTo: leadingAnchor),
            surfaceHostView.trailingAnchor.constraint(equalTo: trailingAnchor),
            surfaceHostView.topAnchor.constraint(equalTo: topAnchor),
            surfaceHostView.bottomAnchor.constraint(equalTo: bottomAnchor),
            overlayHostingController.view.leadingAnchor.constraint(equalTo: leadingAnchor),
            overlayHostingController.view.trailingAnchor.constraint(equalTo: trailingAnchor),
            overlayHostingController.view.topAnchor.constraint(equalTo: topAnchor),
            overlayHostingController.view.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        Publishers.CombineLatest3(
            dependencies.libraryStore.$pictureInPictureEnabled,
            dependencies.libraryStore.$autoPictureInPictureOnExitEnabled,
            viewModel.$isLiveListenModeEnabled
        )
        .map { ($0 || $1, $0, $2) }
        .removeDuplicates { $0 == $1 }
        .receive(on: RunLoop.main)
        .sink { [weak self, weak viewModel] allowsPiPController, allowsAutomaticInline, isListenMode in
            guard let self,
                  !self.isTornDown,
                  viewModel?.didTransferToSystemMiniPlayer != true
            else { return }
            let audioOnly = isListenMode || self.state.playerViewModel.isAudioOnlyPlayback
            let effectiveController = allowsPiPController && !audioOnly
            let effectiveInline = allowsAutomaticInline && !audioOnly
            self.allowsAutomaticInlinePictureInPicture = effectiveInline
            self.surfaceHostView.setPictureInPictureEnabled(
                effectiveController,
                allowsAutomaticInline: effectiveInline
            )
        }
        .store(in: &cancellables)

        viewModel.surfaceWindowPlacementProvider = { [weak self] in
            guard let self,
                  !self.isTornDown,
                  let window = self.window,
                  self.bounds.width > 16
            else { return (nil, nil) }
            return (self.convert(self.bounds, to: window), window)
        }
        viewModel.onRequestExitFullscreenForListenMode = { [weak state = self.state] in
            guard let state, state.isPortraitFullscreen || state.usesLandscapeChrome else { return }
            onExitFullscreen(state.playerViewModel)
        }

    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var surfaceView: UIView { self }

    func attach(to parent: UIViewController) {
        guard !isTornDown, overlayHostingController.parent == nil else { return }
        parent.addChild(overlayHostingController)
        overlayHostingController.didMove(toParent: parent)
    }

    func setPlayerViewModel(_ playerViewModel: PlayerStateViewModel) {
        guard !isTornDown, liveViewModel?.didTransferToSystemMiniPlayer != true else { return }
        guard state.playerViewModel !== playerViewModel else { return }
        state.playerViewModel = playerViewModel
        surfaceHostView.setPlayerViewModel(playerViewModel)
        playerViewModel.setVideoGravity(videoGravity)
        playerViewModel.setAutomaticPictureInPictureFromInlineAllowed(
            allowsAutomaticInlinePictureInPicture && !playerViewModel.isAudioOnlyPlayback
        )
    }

    func setVideoGravity(_ gravity: AVLayerVideoGravity) {
        guard !isTornDown, liveViewModel?.didTransferToSystemMiniPlayer != true else { return }
        guard videoGravity != gravity else { return }
        videoGravity = gravity
        surfaceHostView.setVideoGravity(gravity)
    }

    func setVideoAspectRatio(_ aspectRatio: CGFloat) {
        guard !isTornDown else { return }
        guard aspectRatio > 0.1,
              abs(state.videoAspectRatio - aspectRatio) > 0.001
        else { return }
        state.videoAspectRatio = aspectRatio
    }

    func setLandscape(_ landscape: Bool) {
        guard !isTornDown else { return }
        guard state.usesLandscapeChrome != landscape else { return }
        state.usesLandscapeChrome = landscape
    }

    func setPortraitFullscreen(_ active: Bool) {
        guard !isTornDown else { return }
        guard state.isPortraitFullscreen != active else { return }
        state.isPortraitFullscreen = active
    }

    func setBareSurfaceTransitionActive(_ active: Bool, retainsChromeTree: Bool) {
        guard !isTornDown else { return }
        cancelRotationChromePrewarm()
        if active {
            // Keeping an invisible SwiftUI tree in the compositor still costs
            // a layout/render pass on every rotation frame. Hide it without
            // removing it so the already-built controls remain reusable.
            UIView.performWithoutAnimation {
                overlayHostingController.view.isHidden = true
                overlayHostingController.view.isUserInteractionEnabled = false
            }
        }
        state.setBareSurfaceTransitionActive(active, retainsChromeTree: retainsChromeTree)
        danmakuOverlayState.setUpdatesDeferred(active)
        rotationStabilityState.setBareSurfaceTransitionActive(active)
        if !active {
            UIView.performWithoutAnimation {
                overlayHostingController.view.isHidden = false
                overlayHostingController.view.isUserInteractionEnabled = true
            }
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
        guard !isRotationChromePrewarming,
              !state.isBareSurfaceTransitionActive
        else { return }
        isRotationChromePrewarming = true
        rotationChromePrewarmGeneration &+= 1
        let generation = rotationChromePrewarmGeneration
        let originalLandscape = state.usesLandscapeChrome
        rotationChromePrewarmOriginalLandscape = originalLandscape

        UIView.performWithoutAnimation {
            state.setBareSurfaceTransitionActive(
                true,
                retainsChromeTree: true
            )
            state.usesLandscapeChrome = !originalLandscape
        }
        DispatchQueue.main.async { [weak self] in
            guard let self,
                  self.isRotationChromePrewarming,
                  self.rotationChromePrewarmGeneration == generation
            else { return }
            self.layoutRotationChromePrewarm()
            UIView.performWithoutAnimation {
                self.state.usesLandscapeChrome = originalLandscape
            }
            DispatchQueue.main.async { [weak self] in
                guard let self,
                      self.isRotationChromePrewarming,
                      self.rotationChromePrewarmGeneration == generation
                else { return }
                self.layoutRotationChromePrewarm()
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
            if let originalLandscape {
                state.usesLandscapeChrome = originalLandscape
            }
            state.setBareSurfaceTransitionActive(false, retainsChromeTree: false)
        }
    }

    func refreshLayoutImmediately() {
        UIView.performWithoutAnimation {
            setNeedsLayout()
            layoutIfNeeded()
            surfaceHostView.refreshLayoutImmediately()
            guard !state.isBareSurfaceTransitionActive else { return }
            overlayHostingController.view.setNeedsLayout()
            overlayHostingController.view.layoutIfNeeded()
        }
    }

    private func layoutRotationChromePrewarm() {
        overlayHostingController.view.setNeedsLayout()
        overlayHostingController.view.layoutIfNeeded()
    }
}

private struct LiveRoomSurfaceRoot: View {
    @ObservedObject var state: LiveRoomSurfaceHost.State
    @ObservedObject var danmakuOverlayState: LiveDanmakuOverlayState
    @ObservedObject var viewModel: LiveRoomViewModel
    let dependencies: AppDependencies
    let onRequestFullscreen: (PlayerStateViewModel?) -> Void
    let onExitFullscreen: (PlayerStateViewModel?) -> Void
    let onOpenAnchorProfile: ((VideoOwner) -> Void)?

    var body: some View {
        LiveRoomSurfaceOnlyOverlay(
            playerViewModel: state.playerViewModel,
            state: state,
            danmakuOverlayState: danmakuOverlayState,
            viewModel: viewModel,
            dependencies: dependencies,
            onRequestFullscreen: onRequestFullscreen,
            onExitFullscreen: onExitFullscreen,
            onOpenAnchorProfile: onOpenAnchorProfile
        )
        .id(ObjectIdentifier(state.playerViewModel))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.clear)
        .ignoresSafeArea()
        .sheet(isPresented: $viewModel.isShowingLivePlaybackDiagnostics) {
            LivePlaybackDiagnosticsSheet(viewModel: viewModel)
                .softTopScrollEdgeContainer()
        }
        .sheet(isPresented: $viewModel.isShowingLiveDanmakuSettings) {
            LiveDanmakuSettingsSheet(viewModel: viewModel)
                .softTopScrollEdgeContainer()
        }
    }
}

/// The native video surface lives below this view. This root owns only the
/// SwiftUI interaction, controls, loading chrome and live danmaku layers.
private struct LiveRoomSurfaceOnlyOverlay: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    @ObservedObject var playerViewModel: PlayerStateViewModel
    @ObservedObject var state: LiveRoomSurfaceHost.State
    @ObservedObject var danmakuOverlayState: LiveDanmakuOverlayState
    @ObservedObject var viewModel: LiveRoomViewModel
    @ObservedObject private var libraryStore: LibraryStore

    let dependencies: AppDependencies
    let onRequestFullscreen: (PlayerStateViewModel?) -> Void
    let onExitFullscreen: (PlayerStateViewModel?) -> Void
    let onOpenAnchorProfile: ((VideoOwner) -> Void)?

    @StateObject private var surfaceState: PlayerSurfaceStateModel
    @StateObject private var playbackControlsVisibility = PlayerPlaybackControlsVisibilityModel()
    @StateObject private var rotationTransitionSnapshotModel = PlayerRotationTransitionSnapshotModel()
    @StateObject private var seekTransitionSnapshotModel = PlayerRotationTransitionSnapshotModel()
    @StateObject private var appBackgroundRecoverySnapshotModel = PlayerRotationTransitionSnapshotModel()
    @StateObject private var speedBoostModel = PlayerSpeedBoostModel()
    @StateObject private var seekPreviewBox = PlayerSeekPreviewModelBox()
    @StateObject private var playbackProgressCoordinator = PlayerPlaybackProgressCoordinator()

    private var seekPreviewModel: PlayerSeekPreviewModel {
        seekPreviewBox.model
    }
    @StateObject private var progressReporter = PlayerPlaybackProgressReporter()
    @State private var lastPreparedScrubProgress = -1.0
    @State private var isLandscapeMoreControlsPresented = false

    init(
        playerViewModel: PlayerStateViewModel,
        state: LiveRoomSurfaceHost.State,
        danmakuOverlayState: LiveDanmakuOverlayState,
        viewModel: LiveRoomViewModel,
        dependencies: AppDependencies,
        onRequestFullscreen: @escaping (PlayerStateViewModel?) -> Void,
        onExitFullscreen: @escaping (PlayerStateViewModel?) -> Void,
        onOpenAnchorProfile: ((VideoOwner) -> Void)?
    ) {
        self.playerViewModel = playerViewModel
        self.state = state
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
            context: renderContext,
            verticalSizeClass: verticalSizeClass,
            horizontalSizeClass: horizontalSizeClass
        )
        let visibilityActions = renderState.visibilityActions
        let speedActions = renderState.speedBoostActions
        let nativeActions = BiliPlayerNativeControlsActionBuilder(
            viewModel: playerViewModel,
            configuration: renderContext.configuration,
            visibilityActions: visibilityActions,
            seekPreviewModel: renderContext.seekPreviewModel,
            seekPreviewAPI: renderContext.seekPreviewAPI,
            seekPreviewContext: renderContext.seekPreviewContext,
            holdCurrentFrameForSeek: holdCurrentFrameForSeek,
            prepareUserSeekWarmup: prepareUserSeekWarmupIfNeeded,
            resetPreparedScrubProgress: { lastPreparedScrubProgress = -1 }
        ).actions
        let chromeState = surfaceChromeState(
            context: renderContext,
            renderState: renderState
        )

        GeometryReader { proxy in
            let dynamicMetrics = PlayerNativeControlMetrics.adaptive(
                for: proxy.size,
                horizontalSizeClass: horizontalSizeClass,
                verticalSizeClass: verticalSizeClass,
                isFullscreen: fullscreenMode != nil,
                isLandscapeFullscreen: fullscreenMode?.isLandscape == true,
                isLive: true
            )

            ZStack {
                if viewModel.isLiveListenModeEnabled {
                    LiveListenArtworkLayer(viewModel: viewModel)
                        .allowsHitTesting(false)
                        .zIndex(0.5)
                }

                if keepsChromeMounted {
                    Group {
                        BiliPlayerSurfaceGestureLayerHost(
                            content: Color.clear
                                .frame(maxWidth: .infinity, maxHeight: .infinity),
                            visibilityActions: visibilityActions,
                            speedBoostActions: speedActions,
                            viewModel: playerViewModel,
                            allowsDoubleTapPlaybackToggle: configuration.allowsDoubleTapPlaybackToggle,
                            seekPreviewModel: renderContext.seekPreviewModel,
                            seekPreviewAPI: renderContext.seekPreviewAPI,
                            seekPreviewContext: renderContext.seekPreviewContext,
                            holdCurrentFrameForSeek: holdCurrentFrameForSeek,
                            prepareUserSeekWarmup: prepareUserSeekWarmupIfNeeded,
                            resetPreparedScrubProgress: { lastPreparedScrubProgress = -1 }
                        )
                        .zIndex(1)

                        BiliPlayerSurfaceOverlayLayer(
                            state: chromeState,
                            speedBoostModel: renderContext.speedBoostModel,
                            seekPreviewModel: renderContext.seekPreviewModel
                        )
                        .zIndex(2)

                        BiliPlayerControlsOverlayLayer(
                            state: chromeState,
                            playbackControls: AnyView(
                                BiliPlayerNativeControlsHost(
                                    context: renderContext,
                                    renderState: renderState,
                                    actions: nativeActions,
                                    usesEnvironmentControlMetrics: true
                                )
                            )
                        )
                        .environment(\.playerNativeControlMetrics, dynamicMetrics)
                        .zIndex(3)

                        if fullscreenMode?.isLandscape == true, isLandscapeMoreControlsPresented {
                            LiveRoomLandscapeSettingsDrawerOverlay(
                                viewModel: viewModel,
                                drawerWidth: min(340, max(280, proxy.size.width * 0.42)),
                                close: { isLandscapeMoreControlsPresented = false }
                            )
                            .zIndex(9)
                        }
                    }
                    .opacity(state.isBareSurfaceTransitionActive ? 0 : 1)
                    .allowsHitTesting(!state.isBareSurfaceTransitionActive)
                }

                if !viewModel.isLiveListenModeEnabled {
                    LiveDanmakuOverlay(
                        state: danmakuOverlayState,
                        playerViewModel: playerViewModel,
                        usesLandscapeChrome: state.usesLandscapeChrome,
                        isLayoutTransitioning: state.isBareSurfaceTransitionActive,
                        videoAspectRatio: state.videoAspectRatio
                    )
                    .allowsHitTesting(false)
                    .zIndex(2.5)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.clear)
        .background {
            PlaybackDetailPlayerReadinessProbe(
                playerViewModel: playerViewModel,
                context: .live(roomID: viewModel.roomID, title: viewModel.title)
            )
        }
        .environmentObject(dependencies)
        .environmentObject(libraryStore)
        .environment(\.appThemeTintColor, libraryStore.appTintColor)
        .environment(\.playerNativeControlMetrics, renderState.controlMetrics)
        .biliPlayerLifecycle(
            isFullscreenActive: configuration.isFullscreenActive,
            presentation: configuration.presentation,
            isLayoutTransitioning: configuration.isLayoutTransitioning,
            isSecondaryControlsPresented: configuration.isSecondaryControlsPresented,
            isPictureInPictureEnabled: libraryStore.allowsPictureInPictureController && !viewModel.isLiveListenModeEnabled,
            actions: context.lifecycleActions
        )
        .onChange(of: state.isBareSurfaceTransitionActive) { _, isActive in
            if isActive {
                isLandscapeMoreControlsPresented = false
                playbackControlsVisibility.cancelAutoHide()
            }
        }
        .onChange(of: fullscreenMode?.isLandscape != true) { _, isExited in
            if isExited {
                isLandscapeMoreControlsPresented = false
            }
        }
        .onChange(of: surfaceState.isUserSeeking) { _, isUserSeeking in
            updateSeekTransitionSnapshot(isUserSeeking: isUserSeeking)
        }
    }

    private var fullscreenMode: PlayerFullscreenMode? {
        if state.isPortraitFullscreen {
            return .portrait
        }
        if state.usesLandscapeChrome {
            return .landscape(.landscapeRight)
        }
        return nil
    }

    private var supportsFullscreen: Bool {
        LiveRoomVideoDetailLayoutPolicy.supportsFullscreen(
            videoAspectRatio: state.videoAspectRatio
        )
    }

    private var usesPortraitRoomControls: Bool {
        fullscreenMode == nil && onOpenAnchorProfile != nil
    }

    private var keepsChromeMounted: Bool {
        !state.isBareSurfaceTransitionActive
            || state.retainsChromeDuringBareSurfaceTransition
    }

    private var configuration: BiliPlayerViewConfiguration {
        BiliPlayerViewOptions(
            presentation: fullscreenMode == nil ? .embedded : .fullScreen,
            showsNavigationChrome: false,
            showsPlaybackControls: keepsChromeMounted,
            allowsDoubleTapPlaybackToggle: true,
            showsStartupLoadingIndicator: keepsChromeMounted,
            pausesOnDisappear: false,
            controlsLeadingAccessory: keepsChromeMounted
                ? AnyView(
                    LiveRoomLeadingMediaControlsGroup(
                        viewModel: viewModel,
                        isFullscreen: fullscreenMode != nil
                    )
                )
                : nil,
            controlsAccessory: keepsChromeMounted
                ? AnyView(
                    LiveRoomTrailingControlsGroup(
                        viewModel: viewModel,
                        isFullscreen: fullscreenMode != nil,
                        onOpenMoreControls: {
                            playbackControlsVisibility.cancelAutoHide()
                            if fullscreenMode?.isLandscape == true {
                                isLandscapeMoreControlsPresented = true
                            } else {
                                viewModel.isShowingPortraitPlaybackSettings = true
                            }
                        }
                    )
                )
                : nil,
            controlsCenterAccessory: nil,
            showsMoreControls: false,
            controlLayout: .livePiliPod,
            moreControlsContent: AnyView(
                LivePlayerMoreControlsContent(viewModel: viewModel)
            ),
            replacesStandardMoreControls: true,
            controlsBottomLift: 0,
            controlsHorizontalInset: 0,
            isDanmakuEnabled: viewModel.isDanmakuEnabled,
            onShowDanmakuSettings: usesPortraitRoomControls ? nil : {
                playbackControlsVisibility.cancelAutoHide()
                if fullscreenMode?.isLandscape == true {
                    isLandscapeMoreControlsPresented = true
                } else {
                    viewModel.isShowingPortraitPlaybackSettings = true
                }
            },
            isSecondaryControlsPresented: viewModel.isShowingPortraitPlaybackSettings || isLandscapeMoreControlsPresented,
            keepsPlayerSurfaceStable: true,
            fullscreenMode: fullscreenMode,
            isLayoutTransitioning: state.isBareSurfaceTransitionActive,
            usesLiveSurfaceDuringLayoutTransition: true,
            disablesSurfaceImplicitLayoutAnimations: true,
            showsRotationTransitionSnapshot: false,
            onRequestFullscreen: (supportsFullscreen && !viewModel.isLiveListenModeEnabled) ? {
                onRequestFullscreen(playerViewModel)
            } : nil,
            onExitFullscreen: {
                onExitFullscreen(playerViewModel)
            }
        ).configuration()
    }

    private var fullscreenAnchorMenu: AnyView? {
        guard keepsChromeMounted, fullscreenMode != nil else { return nil }
        return AnyView(
            LiveRoomFullscreenStatusBarView(
                viewModel: viewModel,
                onOpenAnchorProfile: onOpenAnchorProfile
            )
        )
    }

    private var liveControlsAccessory: AnyView {
        if usesPortraitRoomControls {
            return AnyView(LiveRoomPortraitPlaybackSettingsButton(viewModel: viewModel))
        }
        return AnyView(LivePlayerSimpleLiveAccessory(viewModel: viewModel))
    }

    private var runtimeContext: BiliPlayerViewRuntimeContext {
        BiliPlayerViewRuntimeContextBuilder(
            dependencies: dependencies,
            libraryStore: libraryStore,
            viewModel: playerViewModel,
            surfaceState: surfaceState,
            playbackControlsVisibility: playbackControlsVisibility,
            rotationTransitionSnapshotModel: rotationTransitionSnapshotModel,
            seekTransitionSnapshotModel: seekTransitionSnapshotModel,
            appBackgroundRecoverySnapshotModel: appBackgroundRecoverySnapshotModel,
            speedBoostModel: speedBoostModel,
            seekPreviewModel: seekPreviewModel,
            playbackProgressCoordinator: playbackProgressCoordinator,
            progressReporter: progressReporter,
            historyVideo: nil,
            historyCID: nil,
            historyDuration: nil,
            configuration: configuration,
            isPictureInPictureEnabled: libraryStore.allowsPictureInPictureController && !viewModel.isLiveListenModeEnabled,
            videoGravity: .resizeAspect,
            holdCurrentFrameForSeek: holdCurrentFrameForSeek,
            prepareUserSeekWarmup: prepareUserSeekWarmupIfNeeded,
            resetPreparedScrubProgress: { lastPreparedScrubProgress = -1 }
        ).context
    }

    private func surfaceChromeState(
        context: BiliPlayerViewRenderContext,
        renderState: BiliPlayerViewRenderState
    ) -> BiliPlayerSurfaceChromeState {
        BiliPlayerSurfaceChromeState(
            presentation: context.configuration.presentation,
            surfaceOverlay: nil,
            rotationSnapshot: nil,
            seekSnapshot: seekTransitionSnapshotModel.snapshot,
            appBackgroundRecoverySnapshot: appBackgroundRecoverySnapshotModel.snapshot,
            rotationFallbackCoverURL: nil,
            rotationSnapshotOpacity: 0,
            seekSnapshotOpacity: seekTransitionSnapshotModel.opacity,
            appBackgroundRecoverySnapshotOpacity: appBackgroundRecoverySnapshotModel.opacity,
            constrainsRotationSnapshotToVideoAspect: false,
            showsPlayerLoadingChrome: renderState.showsPlayerLoadingChrome,
            isBuffering: context.surfaceState.isBuffering,
            isPlaying: context.surfaceState.isPlaying,
            hasPresentedPlayback: context.surfaceState.hasPresentedPlayback,
            showsInlineLoadingProgress: renderState.showsInlineLoadingProgress,
            isUserSeeking: context.surfaceState.isUserSeeking,
            showsActivePlaybackControls: renderState.showsActivePlaybackControls,
            playbackControlsOpacity: playbackControlsVisibility.opacity,
            playbackControlsAllowsHitTesting: playbackControlsVisibility.acceptsHitTesting,
            topLeadingControlsAccessory: context.configuration.topLeadingControlsAccessory,
            topCenterControlsAccessory: fullscreenAnchorMenu,
            topTrailingControlsAccessory: nil,
            isFullscreenActive: context.configuration.isFullscreenActive,
            controlsBottomLift: context.configuration.controlsBottomLift,
            controlsHorizontalInset: context.configuration.controlsHorizontalInset,
            contentInsets: EdgeInsets(),
            errorMessage: context.surfaceState.errorMessage
        )
    }

    private func prepareUserSeekWarmupIfNeeded(_ progress: Double, force: Bool = false) {
        let clampedProgress = min(max(progress, 0), 1)
        guard force || abs(clampedProgress - lastPreparedScrubProgress) >= 0.008 else { return }
        lastPreparedScrubProgress = clampedProgress
        configuration.onPrepareForUserSeek?(clampedProgress)
    }

    private func holdCurrentFrameForSeek() {
        seekTransitionSnapshotModel.hold(
            hasPresentedPlayback: surfaceState.hasPresentedPlayback,
            surfaceLayoutGeneration: playerViewModel.surfaceLayoutGeneration
        ) {
            playerViewModel.makePlaybackTransitionSnapshot()
        }
    }

    private func updateSeekTransitionSnapshot(isUserSeeking: Bool) {
        if isUserSeeking {
            holdCurrentFrameForSeek()
        } else {
            seekTransitionSnapshotModel.releaseForSeekTransition(
                isReadyForReveal: {
                    playerViewModel.isSeekRecoverySnapshotReadyForReveal()
                },
                onReleased: {
                    playerViewModel.finishUserSeekVisualReveal()
                }
            )
        }
    }
}

private struct LiveListenArtworkLayer: View {
    @ObservedObject var viewModel: LiveRoomViewModel

    var body: some View {
        GeometryReader { proxy in
            let isCompactHeight = proxy.size.height < 260
            let coverSide = min(max(proxy.size.height * (isCompactHeight ? 0.56 : 0.44), 76), 148)

            ZStack {
                LinearGradient(
                    colors: [
                        Color(red: 0.08, green: 0.09, blue: 0.13),
                        Color(red: 0.04, green: 0.05, blue: 0.08),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                if let coverURL = viewModel.displayCoverImageURL {
                    CachedRemoteImage(
                        url: coverURL,
                        targetPixelSize: 320,
                        animatesAppearance: false
                    ) { image in
                        image
                            .resizable()
                            .scaledToFill()
                    } placeholder: {
                        Color.clear
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .clipped()
                    .blur(radius: 26)
                    .opacity(0.45)
                }

                Color.black.opacity(0.42)

                VStack(spacing: isCompactHeight ? 8 : 12) {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.white.opacity(0.08))
                        .frame(width: coverSide, height: coverSide)
                        .overlay {
                            CachedRemoteImage(
                                url: viewModel.displayCoverImageURL,
                                fallbackURL: viewModel.anchorFace.flatMap { URL(string: $0) },
                                targetPixelSize: 420,
                                animatesAppearance: false
                            ) { image in
                                image
                                    .resizable()
                                    .scaledToFill()
                            } placeholder: {
                                Image(systemName: "headphones")
                                    .font(.system(size: coverSide * 0.34, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.8))
                            }
                            .frame(width: coverSide, height: coverSide)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .overlay {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.75)
                        }
                        .shadow(color: .black.opacity(0.35), radius: 14, y: 8)

                    Label(
                        viewModel.isSwitchingLiveListenMode ? "切换音频流中..." : "听直播中",
                        systemImage: "headphones"
                    )
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.white.opacity(0.16), in: Capsule())

                    if !isCompactHeight {
                        VStack(spacing: 3) {
                            Text(viewModel.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Text(viewModel.anchorName)
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.76))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 28)
                    }
                }
                .padding(.vertical, 12)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
        }
    }
}
