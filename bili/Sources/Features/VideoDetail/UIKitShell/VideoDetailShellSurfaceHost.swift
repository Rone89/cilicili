import AVFoundation
import AVKit
import Combine
import SwiftUI
import UIKit

@MainActor final class VideoDetailShellSurfaceHost: UIView, VideoDetailPausedHeaderSyncing {
    @MainActor final class State: ObservableObject {
        @Published var isBareSurfaceTransitionActive = false
        @Published var isFullscreenStageLoaned = false
        @Published var retainsChromeDuringBareSurfaceTransition = false
        @Published var isCollapsedChromeActive = false
        @Published var playbackControlsHideRequestGeneration = 0
        @Published var playbackControlsRevealRequestGeneration = 0
        @Published var playerViewModel: PlayerStateViewModel
        @Published var videoAspectRatio: CGFloat = 16.0 / 9.0
        @Published var danmakuCanvasSize: CGSize?
        @Published var pageColorScheme: ColorScheme?
        init(playerViewModel: PlayerStateViewModel) { self.playerViewModel = playerViewModel }
        func setBareSurfaceTransitionActive(_ active: Bool, retainsChromeTree: Bool) {
            if active {
                retainsChromeDuringBareSurfaceTransition = retainsChromeTree
                isBareSurfaceTransitionActive = true
            } else {
                isBareSurfaceTransitionActive = false
                retainsChromeDuringBareSurfaceTransition = false
            }
        }
        func requestPlaybackControlsHideForRotation() { playbackControlsHideRequestGeneration &+= 1 }
        #if DEBUG
            func requestPlaybackControlsRevealForTesting() { playbackControlsRevealRequestGeneration &+= 1 }
        #endif
    }
    private let state: State
    private let playbackControlsVisibility = PlayerPlaybackControlsVisibilityModel()
    private weak var detailViewModel: VideoDetailViewModel?
    private let overlayState: VideoDetailShellOverlayState
    private let experimentState: VideoDetailPerformanceExperimentState
    private let libraryStore: LibraryStore
    private let rotationCoordinator: PlaybackRotationCoordinator
    private let onShowMoreControls: (@escaping () -> Void) -> Void
    private let onRequestFullscreen: () -> Void
    private let onExitFullscreen: () -> Void
    private let onToggleDanmaku: () -> Void
    private let onShowDanmakuSettings: () -> Void
    private let onOpenDanmakuComposer: () -> Void
    private let playerClipContainerView = UIView()
    private let playerContentContainerView = UIView()
    private let playerFadeCoverView = UIView()
    private var pageColorScheme: ColorScheme?
    private weak var sheetDriver: VideoDetailContentSheetDriver?
    private var pausedHeaderSlideOffset: CGFloat = 0
    private var pausedCollapsedHeaderRatio: CGFloat = 0
    var pausedHeaderClipContainerForTesting: UIView { playerClipContainerView }
    var pausedHeaderContentContainerForTesting: UIView { playerContentContainerView }
    var pausedHeaderFadeCoverForTesting: UIView { playerFadeCoverView }
    private let surfaceHostView: DirectUIKitPlayerSurfaceHostView
    private let playbackTransitionImageView = UIImageView()
    private var nativeOptionsButton, nativeSendDanmakuButton, nativeQualityButton: UIButton?
    private var nativeOptionsContainerView: UIView?
    private var nativeControlsGlassGroup: NativeControlsGlassGroup?
    private var nativeOptionsBottomConstraint, nativeOptionsTrailingConstraint: NSLayoutConstraint?
    private var nativeInlineExitFullscreenButton: UIButton?
    private var nativeInlineFullscreenButtonShowsExitIcon: Bool?
    private var nativeInlineExitCenterXConstraint, nativeInlineExitCenterYConstraint: NSLayoutConstraint?
    private weak var suppressedNativeFullscreenButton: UIView?
    private var lastSyncedNativeControlsAlpha: CGFloat = 0
    private var lastSyncedNativeControlsInteractive = false
    private var nativeControlsVisibilitySynchronizer: NativeControlsVisibilitySynchronizer?
    private var playbackTransitionIsVideoFrame = true
    private var videoGravity: AVLayerVideoGravity = .resizeAspect
    var currentVideoGravity: AVLayerVideoGravity { state.playerViewModel.videoAspectMode.videoGravity }
    var isScreenLocked: Bool { state.playerViewModel.isFullscreenScreenLocked }
    var currentVideoAspectRatio: CGFloat { state.videoAspectRatio }
    private(set) var isContentLoanedToFullscreenStage = false
    var onSurfaceHostDismantled: (() -> Void)?
    private let overlayHostingController: UIHostingController<AnyView>
    private let nativeDanmakuController = VideoDetailNativeDanmakuController()
    private var overlayOriginalParent: UIViewController?
    private var didInstallNativeSystemControlsAccessories = false
    private var nativeFullScreenPresentationCancellable: AnyCancellable?
    private var cancellables = Set<AnyCancellable>()
    private var rotationChromePrewarmID: UUID?
    private(set) var isRotationChromePrewarmed = false
    private(set) var isTornDown = false
    /// Portrait player paging (Issue #78); only installed on pages opened from the home portrait feed.
    private var portraitFeedPagingViews: PortraitFeedSurfacePagingViews?
    private var portraitFeedPagingOffset: CGFloat = 0
    private var isTransitionChromeHidden = false
    private var portraitFeedPagingOverlayAlpha: CGFloat = 1
    private var portraitFeedPagingInitialOverlayAlpha: CGFloat = 1
    private var portraitFeedPagingOverlayFadeGeneration: UInt64 = 0
    private var cachedNeighborLift: CGFloat = 0
    private var cachedNeighborBaseY: CGFloat = 0
    private var cachedNeighborDirection: PortraitFeedDirection?
    private weak var cachedNeighborImage: UIImage?
    private var isPortraitFeedPagingInteractive = false
    var isTransferredToSystemMiniPlayer: Bool { detailViewModel?.didTransferToSystemMiniPlayer == true }
    private var canMutateBoundPlayer: Bool { !isTornDown && !isTransferredToSystemMiniPlayer }
    #if DEBUG
        private var lastReportedDiagnosticOverlayBounds = CGRect.null
    #endif
    init(
        playerViewModel: PlayerStateViewModel, detailViewModel: VideoDetailViewModel, dependencies: AppDependencies,
        runtimeSettings: VideoDetailRuntimeSettingsStore, rotationCoordinator: PlaybackRotationCoordinator,
        onShowMoreControls: @escaping (@escaping () -> Void) -> Void, onDismissMoreControls: @escaping () -> Void,
        onRequestFullscreen: @escaping () -> Void, onExitFullscreen: @escaping () -> Void,
        onToggleDanmaku: @escaping () -> Void, onShowDanmakuSettings: @escaping () -> Void,
        onOpenDanmakuComposer: @escaping () -> Void = {}
    ) {
        #if DEBUG
            PlayerMetricsLog.signpostEvent("VideoDetailDirectSurfaceHost")
        #endif
        let state = State(playerViewModel: playerViewModel)
        let experimentState = VideoDetailPerformanceExperimentState(
            directUIKitSurfaceEnabled: true, narrowPlayerOverlayObservationEnabled: true)
        let overlayState = VideoDetailShellOverlayState(
            detailViewModel: detailViewModel, experimentState: experimentState)
        self.state = state
        self.detailViewModel = detailViewModel
        self.overlayState = overlayState
        self.experimentState = experimentState
        self.libraryStore = dependencies.libraryStore
        let bindsPlayerSurface = !detailViewModel.didTransferToSystemMiniPlayer
        if bindsPlayerSurface {
            playerViewModel.setBackgroundPlaybackEnabled(dependencies.libraryStore.backgroundPlaybackEnabled)
            playerViewModel.setResumesPlaybackOnAppReturnEnabled(
                dependencies.libraryStore.resumesPlaybackOnAppReturnEnabled)
            playerViewModel.setAutomaticPictureInPictureFromInlineAllowed(
                dependencies.libraryStore.pictureInPictureEnabled)
        }
        self.rotationCoordinator = rotationCoordinator
        self.onShowMoreControls = onShowMoreControls
        self.onRequestFullscreen = onRequestFullscreen
        self.onExitFullscreen = onExitFullscreen
        self.onToggleDanmaku = onToggleDanmaku
        self.onShowDanmakuSettings = onShowDanmakuSettings
        self.onOpenDanmakuComposer = onOpenDanmakuComposer
        let usesNativeSurface = dependencies.libraryStore.usesNativePlaybackSurface
        let usesSystemControlsUI = dependencies.libraryStore.usesSystemNativePlaybackControlsUI
        let usesCustomOverlay = dependencies.libraryStore.usesCustomPlaybackControlsOverlay
        self.surfaceHostView = DirectUIKitPlayerSurfaceHostView(
            viewModel: playerViewModel,
            isPictureInPictureEnabled: dependencies.libraryStore.allowsPictureInPictureController
                && !playerViewModel.isAudioOnlyPlayback,
            allowsAutomaticPictureInPictureFromInline: dependencies.libraryStore.pictureInPictureEnabled,
            prefersNativePlaybackSurface: usesNativeSurface, showsNativePlaybackControls: usesSystemControlsUI,
            showsNativePlaybackSpeeds: true, enablesNativeSurfaceGestures: usesNativeSurface && !usesCustomOverlay,
            nativeAllowsPictureInPicturePlayback: nil, bindsSurfaceImmediately: bindsPlayerSurface,
            defersPublishedStateUpdates: true)
        let overlayRoot = SurfaceOnlyPlayerOverlayRoot(
            detailViewModel: detailViewModel, state: state, playbackControlsVisibility: playbackControlsVisibility,
            rotationCoordinator: rotationCoordinator,
            overlayState: overlayState, experimentState: experimentState, runtimeSettings: runtimeSettings,
            dependencies: dependencies, onShowMoreControls: onShowMoreControls,
            onDismissMoreControls: onDismissMoreControls, onToggleDanmaku: onToggleDanmaku,
            onShowDanmakuSettings: onShowDanmakuSettings, onOpenDanmakuComposer: onOpenDanmakuComposer,
            onRequestFullscreen: onRequestFullscreen, onExitFullscreen: onExitFullscreen
        ).ignoresSafeArea()
        self.overlayHostingController = UIHostingController(rootView: AnyView(overlayRoot))
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false
        playerClipContainerView.backgroundColor = .clear
        playerClipContainerView.isOpaque = false
        playerClipContainerView.clipsToBounds = true
        playerContentContainerView.backgroundColor = .black
        updatePlayerFadeCoverColor()
        playerFadeCoverView.isUserInteractionEnabled = false
        playerFadeCoverView.accessibilityElementsHidden = true
        playerFadeCoverView.alpha = 0
        playerFadeCoverView.isHidden = true
        addSubview(playerClipContainerView)
        playerClipContainerView.addSubview(playerContentContainerView)
        playerClipContainerView.addSubview(playerFadeCoverView)
        overlayHostingController.view.backgroundColor = .clear
        overlayHostingController.view.isOpaque = false
        overlayHostingController.view.isUserInteractionEnabled = usesCustomOverlay
        if #available(iOS 16.4, *) { overlayHostingController.safeAreaRegions = [] }
        surfaceHostView.isUserInteractionEnabled = !usesCustomOverlay
        playbackTransitionImageView.backgroundColor = .black
        playbackTransitionImageView.clipsToBounds = true
        playbackTransitionImageView.isUserInteractionEnabled = false
        playbackTransitionImageView.accessibilityElementsHidden = true
        playbackTransitionImageView.isHidden = true
        playerContentContainerView.addSubview(surfaceHostView)
        playerContentContainerView.addSubview(playbackTransitionImageView)
        playerContentContainerView.addSubview(nativeDanmakuController.containerView)
        playerContentContainerView.addSubview(overlayHostingController.view)
        surfaceHostView.pinEdges(to: playerContentContainerView)
        playbackTransitionImageView.pinEdges(to: playerContentContainerView)
        nativeDanmakuController.containerView.pinEdges(to: playerContentContainerView)
        overlayHostingController.view.pinEdges(to: playerContentContainerView)
        nativeDanmakuController.bind(store: detailViewModel.danmakuRenderStore, playerViewModel: playerViewModel) {
            [weak detailViewModel] playbackTime, underLoad in
            detailViewModel?.updateDanmakuPlaybackTime(playbackTime, underLoad: underLoad)
        }
        bindNativeDanmakuLayoutContext(detailViewModel: detailViewModel)
        detailViewModel.playerIdentityRenderStore.snapshotPublisher.sink { [weak self] snapshot in
            self?.updatePlaybackTransition(
                snapshot: snapshot.transitionSnapshot, opacity: snapshot.transitionPlayerOpacity)
        }.store(in: &cancellables)
        Publishers.CombineLatest(
            dependencies.libraryStore.$pictureInPictureEnabled,
            dependencies.libraryStore.$autoPictureInPictureOnExitEnabled
        ).removeDuplicates { $0 == $1 }.sink { [weak self] isPictureInPictureEnabled, isAutoExitMiniPlayerEnabled in
            Task { @MainActor [weak self] in
                guard let self, self.canMutateBoundPlayer else { return }
                self.surfaceHostView.setPictureInPictureEnabled(
                    (isPictureInPictureEnabled || isAutoExitMiniPlayerEnabled)
                        && !self.state.playerViewModel.isAudioOnlyPlayback,
                    allowsAutomaticInline: isPictureInPictureEnabled)
                self.applyNativePlaybackControlsSettings()
            }
        }.store(in: &cancellables)
        rotationCoordinator.$isSystemRotationTransitioning.removeDuplicates().sink { [weak self] isTransitioning in
            if isTransitioning {
                Task { @MainActor [weak self] in self?.requestPlaybackControlsHideForRotation() }
            } else {
                Task { @MainActor [weak self] in
                    guard let self, !self.isTornDown else { return }
                    self.setNeedsLayout()
                    self.layoutIfNeeded()
                    await Task.yield()
                    guard !self.isTornDown, !self.rotationCoordinator.isTransitioning else { return }
                    self.setNeedsLayout()
                    self.layoutIfNeeded()
                }
            }
        }.store(in: &cancellables)
        if bindsPlayerSurface {
            bindNativeFullScreenPresentation(for: state.playerViewModel)
            if usesSystemControlsUI { installNativeSystemControlsAccessoriesIfNeeded() }
        }
        if let portraitFeed = detailViewModel.portraitFeed { installPortraitFeedPaging(for: portraitFeed) }
    }
    private func bindNativeFullScreenPresentation(for playerViewModel: PlayerStateViewModel) {
        nativeFullScreenPresentationCancellable = playerViewModel.$isNativeFullScreenPresented.removeDuplicates()
            .receive(on: RunLoop.main).sink { [weak self] isFullScreen in
                guard let self, self.canMutateBoundPlayer else { return }
                self.syncNativeFullScreenOverlays(isFullScreen: isFullScreen)
            }
    }
    private func installNativeSystemControlsAccessoriesIfNeeded() {
        guard !didInstallNativeSystemControlsAccessories, !isTornDown else { return }
        didInstallNativeSystemControlsAccessories = true
        let group = Self.makeNativeControlsGlassGroup { [weak self] in self?.onOpenDanmakuComposer() }
        self.nativeControlsGlassGroup = group
        self.nativeOptionsContainerView = group.containerView
        self.nativeQualityButton = group.qualityButton
        self.nativeSendDanmakuButton = group.sendDanmakuButton
        self.nativeOptionsButton = group.optionsButton
        group.containerView.isHidden = !libraryStore.usesSystemNativePlaybackControlsUI
        attachNativeControlsContainer(group.containerView, to: playerContentContainerView)
        let refreshMenus: @MainActor () -> Void = { [weak self] in
            guard let self, !self.isTornDown, let optionsButton = self.nativeOptionsButton,
                let qualityButton = self.nativeQualityButton, let detailViewModel = self.detailViewModel
            else { return }
            let hidesSendDanmaku =
                detailViewModel.isVideoListenModeEnabled || self.state.playerViewModel.isAudioOnlyPlayback
            self.nativeControlsGlassGroup?.sendDanmakuGlassView.isHidden = hidesSendDanmaku
            Self.updateNativeQualityButton(
                qualityButton, qualityStore: detailViewModel.playbackRenderStore.qualityControlStore,
                detailViewModel: detailViewModel, isFullScreen: self.nativeControlsGlassGroup?.isFullScreen ?? false)
            optionsButton.menu = Self.makeNativeOptionsMenu(
                detailViewModel: detailViewModel, onToggleDanmaku: self.onToggleDanmaku,
                onShowDanmakuSettings: self.onShowDanmakuSettings, onShowMoreControls: self.onShowMoreControls)
        }
        refreshMenus()
        if let detailViewModel {
            for publisher in [
                detailViewModel.playbackRenderStore.qualityControlStore.objectWillChange.eraseToAnyPublisher(),
                detailViewModel.subtitleRenderStore.objectWillChange.eraseToAnyPublisher(),
                detailViewModel.danmakuRenderStore.objectWillChange.eraseToAnyPublisher(),
                detailViewModel.playbackRenderStore.objectWillChange.eraseToAnyPublisher(),
            ] { publisher.receive(on: RunLoop.main).sink { _ in refreshMenus() }.store(in: &cancellables) }
        }
        let inlineExitButton = Self.makeNativeInlineExitFullscreenButton { [weak self] in
            self?.handleNativeInlineFullscreenButtonTap()
        }
        self.nativeInlineExitFullscreenButton = inlineExitButton
        attachNativeInlineExitFullscreenButton(inlineExitButton, to: playerContentContainerView)
        startNativeControlsVisibilitySync()
        Publishers.CombineLatest3(
            rotationCoordinator.$phase, rotationCoordinator.$isLandscape, rotationCoordinator.$isPortraitFullscreen
        ).receive(on: RunLoop.main).sink { [weak self] _, _, _ in
            guard let self, !self.isTornDown else { return }
            self.syncNativeInlineExitFullscreenButton(
                controlsAlpha: self.lastSyncedNativeControlsAlpha,
                isInteractive: self.lastSyncedNativeControlsInteractive)
            self.nativeControlsVisibilitySynchronizer?.rebind(force: false)
        }.store(in: &cancellables)
    }
    private func syncNativeFullScreenOverlays(isFullScreen: Bool) {
        guard !isTornDown else { return }
        print("[NativeFullscreen] syncOverlays isFullScreen=\(isFullScreen)")
        let playerVC = surfaceHostView.nativePlayerViewController
        let overlayView = overlayHostingController.view!
        let overlayParent: UIView =
            isFullScreen ? (playerVC.contentOverlayView ?? playerContentContainerView) : playerContentContainerView
        let isOverlayInsidePlayer = overlayParent === playerVC.contentOverlayView
        let danmakuView = nativeDanmakuController.containerView
        if danmakuView.superview !== overlayParent {
            danmakuView.removeFromSuperview()
            overlayParent.addSubview(danmakuView)
            danmakuView.pinEdges(to: overlayParent)
        }
        if isOverlayInsidePlayer, overlayHostingController.parent != nil {
            overlayHostingController.willMove(toParent: nil)
            overlayHostingController.removeFromParent()
        }
        if overlayView.superview !== overlayParent {
            overlayView.removeFromSuperview()
            overlayParent.addSubview(overlayView)
            overlayView.pinEdges(to: overlayParent)
        } else {
            overlayParent.bringSubviewToFront(overlayView)
        }
        syncNativeDanmakuLayoutContext()
        if !isOverlayInsidePlayer, overlayHostingController.parent !== overlayOriginalParent {
            if overlayHostingController.parent != nil {
                overlayHostingController.willMove(toParent: nil)
                overlayHostingController.removeFromParent()
            }
            if let overlayOriginalParent {
                overlayOriginalParent.addChild(overlayHostingController)
                overlayHostingController.didMove(toParent: overlayOriginalParent)
            }
        }
        if var group = nativeControlsGlassGroup {
            if group.isFullScreen != isFullScreen {
                group.applyMetrics(isFullScreen: isFullScreen)
                nativeControlsGlassGroup = group
                if let detailViewModel {
                    Self.updateNativeQualityButton(
                        group.qualityButton, qualityStore: detailViewModel.playbackRenderStore.qualityControlStore,
                        detailViewModel: detailViewModel, isFullScreen: isFullScreen)
                }
            }
            let container = group.containerView
            if container.superview !== overlayParent {
                attachNativeControlsContainer(container, to: overlayParent)
            } else {
                overlayParent.bringSubviewToFront(container)
            }
        }
        updateNativeOptionsButtonPosition(for: playerVC)
        nativeControlsVisibilitySynchronizer?.rebind()
    }
    private func attachNativeControlsContainer(_ container: UIView, to parentView: UIView) {
        if container.superview !== parentView {
            container.removeFromSuperview()
            parentView.addSubview(container)
        }
        parentView.bringSubviewToFront(container)
        let trailingConstraint = container.trailingAnchor.constraint(equalTo: parentView.trailingAnchor, constant: -8)
        let bottomConstraint = container.bottomAnchor.constraint(equalTo: parentView.bottomAnchor, constant: -51)
        NSLayoutConstraint.activate([trailingConstraint, bottomConstraint])
        nativeOptionsTrailingConstraint = trailingConstraint
        nativeOptionsBottomConstraint = bottomConstraint
    }
    private func attachNativeInlineExitFullscreenButton(_ button: UIButton, to parentView: UIView) {
        if button.superview !== parentView {
            button.removeFromSuperview()
            parentView.addSubview(button)
        }
        parentView.bringSubviewToFront(button)
        let centerX = button.centerXAnchor.constraint(equalTo: parentView.leadingAnchor, constant: 28)
        let centerY = button.centerYAnchor.constraint(equalTo: parentView.topAnchor, constant: 27.5)
        NSLayoutConstraint.activate([
            centerX, centerY, button.widthAnchor.constraint(equalToConstant: 40),
            button.heightAnchor.constraint(equalToConstant: 38),
        ])
        nativeInlineExitCenterXConstraint = centerX
        nativeInlineExitCenterYConstraint = centerY
    }
    private var isInlineFullscreenActive: Bool {
        guard !state.playerViewModel.isNativeFullScreenPresented else { return false }
        return rotationCoordinator.layoutLandscape || rotationCoordinator.isLandscape
            || rotationCoordinator.isPortraitFullscreen || rotationCoordinator.isInPlaceFullscreen
    }
    private var shouldOverrideInlineFullscreenButton: Bool {
        libraryStore.usesSystemNativePlaybackControlsUI && !state.playerViewModel.isNativeFullScreenPresented
    }
    private func handleNativeInlineFullscreenButtonTap() {
        guard !isTornDown else { return }
        if isInlineFullscreenActive { onExitFullscreen() } else { onRequestFullscreen() }
    }
    private func updateNativeInlineFullscreenButtonAppearance(_ button: UIButton, showsExitIcon: Bool) {
        guard nativeInlineFullscreenButtonShowsExitIcon != showsExitIcon else { return }
        nativeInlineFullscreenButtonShowsExitIcon = showsExitIcon
        var config = button.configuration ?? UIButton.Configuration.plain()
        config.baseForegroundColor = .white
        let symbol = showsExitIcon ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
        config.image = UIImage(systemName: symbol, withConfiguration: PlayerControlIcon.configuration(symbol, base: 16))
        button.configuration = config
        button.accessibilityLabel = showsExitIcon ? "退出全屏" : "全屏"
    }
    private func restoreSuppressedNativeFullscreenButtonIfNeeded() {
        guard let button = suppressedNativeFullscreenButton else { return }
        if button.alpha == 0 { button.alpha = 1 }
        if !button.isUserInteractionEnabled { button.isUserInteractionEnabled = true }
        suppressedNativeFullscreenButton = nil
    }
    private func hideExitButton(_ exitButton: UIButton) {
        if !exitButton.isHidden { exitButton.isHidden = true }
        if exitButton.alpha != 0 { exitButton.alpha = 0 }
        if exitButton.isUserInteractionEnabled { exitButton.isUserInteractionEnabled = false }
    }
    private func syncNativeInlineExitFullscreenButton(controlsAlpha: CGFloat, isInteractive: Bool) {
        lastSyncedNativeControlsAlpha = controlsAlpha
        lastSyncedNativeControlsInteractive = isInteractive
        guard let exitButton = nativeInlineExitFullscreenButton else { return }
        guard shouldOverrideInlineFullscreenButton else {
            restoreSuppressedNativeFullscreenButtonIfNeeded()
            hideExitButton(exitButton)
            return
        }
        let playerVC = surfaceHostView.nativePlayerViewController
        let nativeFSButton = Self.findNativeFullscreenButton(in: playerVC)
        if suppressedNativeFullscreenButton !== nativeFSButton {
            restoreSuppressedNativeFullscreenButtonIfNeeded()
            suppressedNativeFullscreenButton = nativeFSButton
        }
        let nativeButtonVisibleInLayout: Bool
        if let nativeFSButton {
            let enclosingDisplayModeHidden = Self.isEnclosingDisplayModeHidden(
                for: nativeFSButton, stopAt: playerVC.viewIfLoaded)
            nativeButtonVisibleInLayout =
                !nativeFSButton.isHidden && !enclosingDisplayModeHidden && nativeFSButton.bounds.width >= 8
                && nativeFSButton.bounds.height >= 8
            if nativeFSButton.alpha != 0 { nativeFSButton.alpha = 0 }
            if nativeFSButton.isUserInteractionEnabled { nativeFSButton.isUserInteractionEnabled = false }
        } else {
            nativeButtonVisibleInLayout = false
        }
        let showsExitIcon = isInlineFullscreenActive
        updateNativeInlineFullscreenButtonAppearance(exitButton, showsExitIcon: showsExitIcon)
        guard nativeButtonVisibleInLayout || showsExitIcon else {
            hideExitButton(exitButton)
            return
        }
        let targetCenter: CGPoint
        if let nativeFSButton, nativeFSButton.window != nil, !nativeFSButton.bounds.isEmpty {
            targetCenter = nativeFSButton.convert(
                CGPoint(x: nativeFSButton.bounds.midX, y: nativeFSButton.bounds.midY), to: playerContentContainerView)
        } else {
            targetCenter = CGPoint(x: max(28, safeAreaInsets.left + 28), y: max(27.5, safeAreaInsets.top + 27.5))
        }
        if let cx = nativeInlineExitCenterXConstraint, abs(cx.constant - targetCenter.x) > 0.5 {
            cx.constant = targetCenter.x
        }
        if let cy = nativeInlineExitCenterYConstraint, abs(cy.constant - targetCenter.y) > 0.5 {
            cy.constant = targetCenter.y
        }
        if exitButton.isHidden { exitButton.isHidden = false }
        if exitButton.superview === playerContentContainerView {
            playerContentContainerView.bringSubviewToFront(exitButton)
        }
        if abs(exitButton.alpha - controlsAlpha) > 0.001 { exitButton.alpha = controlsAlpha }
        if exitButton.isUserInteractionEnabled != isInteractive { exitButton.isUserInteractionEnabled = isInteractive }
    }
    private static func isEnclosingDisplayModeHidden(for view: UIView, stopAt root: UIView?) -> Bool {
        var cursor: UIView? = view.superview
        while let current = cursor, current !== root {
            if current.isHidden || current.bounds.width < 8 || current.bounds.height < 8 { return true }
            cursor = current.superview
        }
        return false
    }
    private static func findNativeFullscreenButton(in playerViewController: AVPlayerViewController) -> UIView? {
        guard let rootView = playerViewController.viewIfLoaded else { return nil }
        let overlay = playerViewController.contentOverlayView
        var queue: [UIView] = rootView.subviews.filter { $0 !== overlay }
        while !queue.isEmpty {
            let view = queue.removeFirst()
            if view === overlay { continue }
            if view.accessibilityIdentifier == "Fullscreen Button" { return view }
            queue.append(contentsOf: view.subviews)
        }
        return nil
    }
    private static func makeNativeInlineExitFullscreenButton(action: @escaping () -> Void) -> UIButton {
        let button = UIButton(type: .system)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.overrideUserInterfaceStyle = .dark
        var config = UIButton.Configuration.plain()
        config.baseForegroundColor = .white
        config.image = UIImage(
            systemName: "arrow.down.right.and.arrow.up.left",
            withConfiguration: PlayerControlIcon.configuration("arrow.down.right.and.arrow.up.left", base: 16))
        button.configuration = config
        button.accessibilityLabel = "退出全屏"
        button.accessibilityIdentifier = "ui.player.nativeInlineExitFullscreenButton"
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        button.isHidden = true
        button.alpha = 0
        button.isUserInteractionEnabled = false
        return button
    }
    private func startNativeControlsVisibilitySync() {
        nativeControlsVisibilitySynchronizer?.invalidate()
        guard let container = nativeOptionsContainerView else { return }
        let synchronizer = NativeControlsVisibilitySynchronizer(
            playerViewController: surfaceHostView.nativePlayerViewController, targetContainer: container,
            onLayoutSyncNeeded: { [weak self] in
                guard let self, !self.isTornDown else { return }
                let vc = self.surfaceHostView.nativePlayerViewController
                self.updateNativeOptionsButtonPosition(for: vc)
                self.syncNativeInlineExitFullscreenButton(
                    controlsAlpha: self.lastSyncedNativeControlsAlpha,
                    isInteractive: self.lastSyncedNativeControlsInteractive)
            },
            onVisibilitySynced: { [weak self] alpha, isInteractive in
                guard let self, !self.isTornDown else { return }
                self.syncNativeInlineExitFullscreenButton(controlsAlpha: alpha, isInteractive: isInteractive)
            })
        nativeControlsVisibilitySynchronizer = synchronizer
        synchronizer.start()
    }
    private func updateNativeOptionsButtonPosition(for playerViewController: AVPlayerViewController) {
        guard let container = nativeOptionsContainerView, let referenceView = container.superview,
            let bottomConstraint = nativeOptionsBottomConstraint,
            let trailingConstraint = nativeOptionsTrailingConstraint
        else { return }
        guard referenceView.bounds.height > 80, referenceView.bounds.width > 120 else { return }
        let isFullScreenGroup = nativeControlsGlassGroup?.isFullScreen ?? false
        let platterHeight: CGFloat = isFullScreenGroup ? 44 : 38
        let progressVerticalGap: CGFloat = isFullScreenGroup ? 10 : (referenceView.bounds.height < 230 ? 6 : 8)
        let targetTrailing: CGFloat
        let targetBottom: CGFloat
        if let progressFrame = Self.nativeBottomProgressBarFrame(in: playerViewController, relativeTo: referenceView) {
            let rightInset = max(
                8, min(referenceView.bounds.width - 120, referenceView.bounds.width - progressFrame.maxX))
            let desiredBottomY = progressFrame.minY - progressVerticalGap
            let minBottomY = referenceView.safeAreaInsets.top + 54 + platterHeight
            let clampedBottomY = max(
                minBottomY, min(referenceView.bounds.height - referenceView.safeAreaInsets.bottom - 8, desiredBottomY))
            targetTrailing = -rightInset
            targetBottom = -(referenceView.bounds.height - clampedBottomY)
        } else {
            let rightInset = max(8, referenceView.safeAreaInsets.right + 8)
            let bottomInset = referenceView.safeAreaInsets.bottom + 43 + progressVerticalGap
            targetTrailing = -rightInset
            targetBottom = -bottomInset
        }
        if abs(bottomConstraint.constant - targetBottom) > 1 || abs(trailingConstraint.constant - targetTrailing) > 1 {
            bottomConstraint.constant = targetBottom
            trailingConstraint.constant = targetTrailing
            referenceView.layoutIfNeeded()
        }
    }
    private static func nativeBottomProgressBarFrame(
        in playerViewController: AVPlayerViewController, relativeTo targetView: UIView
    ) -> CGRect? {
        guard let rootView = playerViewController.viewIfLoaded, targetView.bounds.height > 80,
            targetView.bounds.width > 120
        else { return nil }
        let overlay = playerViewController.contentOverlayView
        var transportRoot: UIView?
        var transportFrame: CGRect?
        var queue: [UIView] = rootView.subviews.filter { $0 !== overlay }
        while !queue.isEmpty {
            let view = queue.removeFirst()
            if view === overlay { continue }
            let className = NSStringFromClass(type(of: view))
            if className.contains("TransportControls"), !view.isHidden, view.window != nil, view.bounds.width > 80 {
                let frame = view.convert(view.bounds, to: targetView)
                if frame.maxY > targetView.bounds.height * 0.5, frame.width > 80 {
                    transportRoot = view
                    transportFrame = frame
                    break
                }
            }
            queue.append(contentsOf: view.subviews)
        }
        let searchRoot = transportRoot ?? rootView
        var bottomRowFrame: CGRect?
        var timelineFrame: CGRect?
        var auxiliaryFrame: CGRect?
        var sliderFrame: CGRect?
        var titlebarTopY: CGFloat?
        var transportQueue: [UIView] = [searchRoot]
        while !transportQueue.isEmpty {
            let view = transportQueue.removeFirst()
            if view === overlay { continue }
            let className = NSStringFromClass(type(of: view))
            if !view.isHidden, view.alpha > 0.01, view.window != nil, !view.bounds.isEmpty {
                let frame = view.convert(view.bounds, to: targetView)
                if frame.minY > targetView.bounds.height * 0.45 {
                    if className.contains("TimelineView"), frame.width > 60, frame.height >= 20 {
                        timelineFrame = timelineFrame.map { $0.union(frame) } ?? frame
                    } else if className.contains("AuxiliaryControlsView"), frame.width >= 20, frame.height >= 20 {
                        auxiliaryFrame = auxiliaryFrame.map { $0.union(frame) } ?? frame
                    } else if view.superview === transportRoot, className.contains("GlassBacked"), frame.width > 80,
                        frame.height >= 24, frame.height <= 64
                    {
                        bottomRowFrame = bottomRowFrame.map { $0.union(frame) } ?? frame
                    } else if className.contains("Slider"), frame.width > 60, frame.height >= 4 {
                        sliderFrame = sliderFrame.map { $0.union(frame) } ?? frame
                    } else if className.contains("TitlebarView"), frame.height >= 10 {
                        titlebarTopY = min(titlebarTopY ?? frame.minY, frame.minY)
                    }
                }
            }
            transportQueue.append(contentsOf: view.subviews)
        }
        var combinedFrame: CGRect?
        if let bottomRowFrame {
            combinedFrame = auxiliaryFrame.map { bottomRowFrame.union($0) } ?? bottomRowFrame
        } else if let timelineFrame {
            combinedFrame = auxiliaryFrame.map { timelineFrame.union($0) } ?? timelineFrame
        } else if let sliderFrame {
            combinedFrame = sliderFrame.insetBy(dx: -11, dy: -15)
        }
        guard var result = combinedFrame else { return nil }
        if let transportFrame {
            let clampedMinX = max(result.minX, transportFrame.minX)
            let clampedMaxX = min(result.maxX, transportFrame.maxX)
            if clampedMaxX > clampedMinX {
                result = CGRect(x: clampedMinX, y: result.minY, width: clampedMaxX - clampedMinX, height: result.height)
            }
        }
        if let titlebarTopY, titlebarTopY < result.minY {
            result = result.union(CGRect(x: result.minX, y: titlebarTopY, width: result.width, height: 1))
        }
        return result
    }
    private static func makeNativeControlsGlassGroup(onOpenDanmakuComposer: @escaping () -> Void)
        -> NativeControlsGlassGroup
    {
        let containerEffect = UIGlassContainerEffect()
        containerEffect.spacing = 8
        let containerView = UIVisualEffectView(effect: containerEffect)
        containerView.translatesAutoresizingMaskIntoConstraints = false
        containerView.overrideUserInterfaceStyle = .dark
        containerView.accessibilityIdentifier = "ui.player.nativeControlsGroup"
        let qualityButton = makeNativeQualityButton()
        let qualityGlassView = wrapInNativeMediaGlass(qualityButton)
        let sendDanmakuButton = makeNativeGlassControl(
            image: UIImage(
                named: "DanmakuCompose", in: .main, with: PlayerControlIcon.configuration("DanmakuCompose", base: 16)),
            accessibilityLabel: "发弹幕", accessibilityIdentifier: "ui.player.nativeSendDanmakuButton")
        sendDanmakuButton.addAction(UIAction { _ in onOpenDanmakuComposer() }, for: .primaryActionTriggered)
        let sendDanmakuGlassView = wrapInNativeMediaGlass(sendDanmakuButton)
        let optionsButton = makeNativeGlassControl(
            systemImage: "gear", accessibilityLabel: "播放设置与清晰度",
            accessibilityIdentifier: "ui.player.nativeOptionsButton")
        optionsButton.showsMenuAsPrimaryAction = true
        let optionsGlassView = wrapInNativeMediaGlass(optionsButton)
        let stackView = UIStackView(arrangedSubviews: [qualityGlassView, sendDanmakuGlassView, optionsGlassView])
        stackView.axis = .horizontal
        stackView.alignment = .center
        stackView.spacing = 8
        containerView.contentView.addSubview(stackView)
        stackView.pinEdges(to: containerView.contentView)
        let qualityHeightConstraint = qualityGlassView.heightAnchor.constraint(equalToConstant: 38)
        let sendDanmakuWidthConstraint = sendDanmakuGlassView.widthAnchor.constraint(equalToConstant: 38)
        let sendDanmakuHeightConstraint = sendDanmakuGlassView.heightAnchor.constraint(equalToConstant: 38)
        let optionsWidthConstraint = optionsGlassView.widthAnchor.constraint(equalToConstant: 38)
        let optionsHeightConstraint = optionsGlassView.heightAnchor.constraint(equalToConstant: 38)
        NSLayoutConstraint.activate([
            qualityHeightConstraint, qualityGlassView.widthAnchor.constraint(greaterThanOrEqualToConstant: 56),
            qualityGlassView.widthAnchor.constraint(lessThanOrEqualToConstant: 108), sendDanmakuWidthConstraint,
            sendDanmakuHeightConstraint, optionsWidthConstraint, optionsHeightConstraint,
        ])
        return NativeControlsGlassGroup(
            containerView: containerView, containerEffect: containerEffect, stackView: stackView,
            qualityButton: qualityButton, sendDanmakuButton: sendDanmakuButton,
            sendDanmakuGlassView: sendDanmakuGlassView, optionsButton: optionsButton,
            qualityHeightConstraint: qualityHeightConstraint, sendDanmakuWidthConstraint: sendDanmakuWidthConstraint,
            sendDanmakuHeightConstraint: sendDanmakuHeightConstraint, optionsWidthConstraint: optionsWidthConstraint,
            optionsHeightConstraint: optionsHeightConstraint)
    }
    private final class AdaptiveNativeMediaGlassView: UIVisualEffectView {
        private nonisolated(unsafe) var observers: [NSObjectProtocol] = []
        init() {
            super.init(effect: nil)
            translatesAutoresizingMaskIntoConstraints = false
            overrideUserInterfaceStyle = .dark
            cornerConfiguration = .capsule()
            clipsToBounds = true
            applyAdaptiveAppearance()
            let center = NotificationCenter.default
            for name in [
                UIAccessibility.reduceTransparencyStatusDidChangeNotification,
                UIAccessibility.darkerSystemColorsStatusDidChangeNotification,
            ] {
                observers.append(
                    center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                        Task { @MainActor in self?.applyAdaptiveAppearance() }
                    })
            }
        }
        @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        deinit {
            let center = NotificationCenter.default
            observers.forEach { center.removeObserver($0) }
        }
        private func applyAdaptiveAppearance() {
            if UIAccessibility.isReduceTransparencyEnabled || UIAccessibility.isDarkerSystemColorsEnabled {
                effect = nil
                backgroundColor = UIColor.black.withAlphaComponent(PlayerClearGlassLegibilityPolicy.reducedTransparencyBackingOpacity)
                layer.borderWidth = 0.75
                layer.borderColor = UIColor.white.withAlphaComponent(PlayerClearGlassLegibilityPolicy.reducedTransparencyBorderOpacity).cgColor
            } else {
                backgroundColor = .clear
                layer.borderWidth = 0
                layer.borderColor = nil
                let glassEffect = UIGlassEffect(style: .clear)
                glassEffect.isInteractive = true
                effect = glassEffect
            }
        }
    }
    private static func wrapInNativeMediaGlass(_ child: UIView) -> UIVisualEffectView {
        let glassView = AdaptiveNativeMediaGlassView()
        glassView.contentView.addSubview(child)
        child.pinEdges(to: glassView.contentView)
        return glassView
    }
    private static func makeNativeQualityButton() -> UIButton {
        let button = UIButton(type: .system)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.overrideUserInterfaceStyle = .dark
        button.configuration = makeNativeQualityButtonConfiguration(
            title: "清晰度", foregroundColor: UIColor.white.withAlphaComponent(0.55), isFullScreen: false)
        button.showsMenuAsPrimaryAction = true
        button.isEnabled = false
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.accessibilityIdentifier = "ui.player.nativeQualityButton"
        button.accessibilityLabel = "清晰度"
        return button
    }
    private static func makeNativeQualityButtonConfiguration(
        title: String, foregroundColor: UIColor, isFullScreen: Bool
    ) -> UIButton.Configuration {
        var config = UIButton.Configuration.plain()
        config.baseForegroundColor = foregroundColor
        config.contentInsets = NSDirectionalEdgeInsets(
            top: 0, leading: isFullScreen ? 14 : 12, bottom: 0, trailing: isFullScreen ? 14 : 12)
        config.titleLineBreakMode = .byTruncatingTail
        var titleAttributes = AttributeContainer()
        titleAttributes.font = UIFont.monospacedDigitSystemFont(ofSize: isFullScreen ? 14 : 13, weight: .semibold)
        config.attributedTitle = AttributedString(title, attributes: titleAttributes)
        return config
    }
    private static func makeNativeGlassControl(
        systemImage: String, accessibilityLabel: String, accessibilityIdentifier: String
    ) -> UIButton {
        makeNativeGlassControl(
            image: UIImage(
                systemName: systemImage, withConfiguration: PlayerControlIcon.configuration(systemImage, base: 16)),
            accessibilityLabel: accessibilityLabel, accessibilityIdentifier: accessibilityIdentifier)
    }
    private static func makeNativeGlassControl(
        image: UIImage?, accessibilityLabel: String, accessibilityIdentifier: String
    ) -> UIButton {
        let button = UIButton(type: .system)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.overrideUserInterfaceStyle = .dark
        var config = UIButton.Configuration.plain()
        config.baseForegroundColor = .white
        config.image = image
        button.configuration = config
        button.accessibilityLabel = accessibilityLabel
        button.accessibilityIdentifier = accessibilityIdentifier
        return button
    }
    private static func updateNativeQualityButton(
        _ button: UIButton, qualityStore: VideoDetailQualityControlRenderStore, detailViewModel: VideoDetailViewModel,
        isFullScreen: Bool
    ) {
        let rawTitle =
            qualityStore.isSwitchingPlayQuality
            ? qualityStore.qualityAccessoryButtonTitle : qualityStore.qualityInlineButtonTitle
        let trimmedTitle = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayTitle = trimmedTitle.isEmpty ? "清晰度" : trimmedTitle
        let foregroundColor: UIColor =
            !qualityStore.hasQualityMenu
            ? UIColor.white.withAlphaComponent(0.55)
            : (qualityStore.isSwitchingPlayQuality ? UIColor.white.withAlphaComponent(0.82) : .white)
        button.configuration = makeNativeQualityButtonConfiguration(
            title: displayTitle, foregroundColor: foregroundColor, isFullScreen: isFullScreen)
        let actions = makeQualityMenuActions(
            qualityStore: qualityStore, detailViewModel: detailViewModel, identifierPrefix: "native.quality.button")
        button.menu = actions.isEmpty ? nil : UIMenu(title: "清晰度", children: actions)
        button.isEnabled = !actions.isEmpty
        button.accessibilityLabel = "清晰度，\(displayTitle)"
        button.accessibilityValue = qualityStore.qualityAccessoryButtonTitle
    }
    private struct NativeControlsGlassGroup {
        let containerView: UIVisualEffectView
        let containerEffect: UIGlassContainerEffect
        let stackView: UIStackView
        let qualityButton, sendDanmakuButton: UIButton
        let sendDanmakuGlassView: UIVisualEffectView
        let optionsButton: UIButton
        let qualityHeightConstraint, sendDanmakuWidthConstraint, sendDanmakuHeightConstraint: NSLayoutConstraint
        let optionsWidthConstraint, optionsHeightConstraint: NSLayoutConstraint
        var isFullScreen = false
        mutating func applyMetrics(isFullScreen: Bool) {
            self.isFullScreen = isFullScreen
            let platterHeight: CGFloat = isFullScreen ? 44 : 38
            let spacing: CGFloat = isFullScreen ? 10 : 8
            let iconSize: CGFloat = isFullScreen ? 18 : 16
            containerEffect.spacing = spacing
            stackView.spacing = spacing
            qualityHeightConstraint.constant = platterHeight
            sendDanmakuWidthConstraint.constant = platterHeight
            sendDanmakuHeightConstraint.constant = platterHeight
            optionsWidthConstraint.constant = platterHeight
            optionsHeightConstraint.constant = platterHeight
            var dmConfig = sendDanmakuButton.configuration ?? UIButton.Configuration.plain()
            dmConfig.image = UIImage(named: "DanmakuCompose", in: .main, with: PlayerControlIcon.configuration("DanmakuCompose", base: iconSize))
            sendDanmakuButton.configuration = dmConfig
            var optConfig = optionsButton.configuration ?? UIButton.Configuration.plain()
            optConfig.image = UIImage(systemName: "gear", withConfiguration: PlayerControlIcon.configuration("gear", base: iconSize))
            optionsButton.configuration = optConfig
        }
    }
    enum PlayerControlsVisibilitySyncPolicy {
        static let displayLinkFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        static let unattachedControlsSettleFrames = 6
        nonisolated static func shouldKeepDisplayLinkRunning(
            hasControlsHierarchy: Bool, isAnimating: Bool, alphaDelta: CGFloat, settleFramesRemaining: Int
        ) -> Bool {
            if !hasControlsHierarchy { return settleFramesRemaining > 0 }
            return isAnimating || alphaDelta > 0.002 || settleFramesRemaining > 0
        }
    }
    @MainActor private final class NativeControlsVisibilitySynchronizer: NSObject {
        private final class DisplayLinkProxy: NSObject {
            private let onTick: () -> Void
            init(onTick: @escaping () -> Void) { self.onTick = onTick }
            @objc func handleDisplayLink() { MainActor.assumeIsolated { self.onTick() } }
        }
        private struct WeakView { weak var view: UIView? }
        private weak var playerViewController: AVPlayerViewController?
        private weak var targetContainer: UIView?
        private let onLayoutSyncNeeded: () -> Void
        private let onVisibilitySynced: ((CGFloat, Bool) -> Void)?
        private var controlsRoot: WeakView?
        private var animatedControls: [WeakView] = []
        private var observations: [NSKeyValueObservation] = []
        private var displayLink: CADisplayLink?
        private var isInvalidated = false
        private var settleFramesRemaining = 0
        init(
            playerViewController: AVPlayerViewController, targetContainer: UIView,
            onLayoutSyncNeeded: @escaping () -> Void, onVisibilitySynced: ((CGFloat, Bool) -> Void)? = nil
        ) {
            self.playerViewController = playerViewController
            self.targetContainer = targetContainer
            self.onLayoutSyncNeeded = onLayoutSyncNeeded
            self.onVisibilitySynced = onVisibilitySynced
            super.init()
        }
        func start() {
            guard !isInvalidated else { return }
            if let nativeVC = playerViewController as? NativeFullScreenPlayerViewController {
                nativeVC.onPlaybackControlsSuppressionChanged = { [weak self] isSuppressed in
                    guard let self, !self.isInvalidated else { return }
                    if isSuppressed { self.syncNow() } else { self.rebind(force: true) }
                }
            }
            ensureDisplayLink()
            rebind(force: true)
        }
        func rebind(force: Bool = true) {
            guard !isInvalidated else { return }
            let needsRebind =
                force || controlsRoot?.view?.superview == nil || animatedControls.isEmpty
                || animatedControls.contains(where: { $0.view?.superview == nil })
            if needsRebind { attachObservers() }
            let initialSettle = (controlsRoot?.view == nil && animatedControls.isEmpty)
                ? PlayerControlsVisibilitySyncPolicy.unattachedControlsSettleFrames : 3
            wakeDisplayLink(settleFrames: initialSettle)
            syncNow()
        }
        func invalidate() {
            guard !isInvalidated else { return }
            isInvalidated = true
            if let nativeVC = playerViewController as? NativeFullScreenPlayerViewController {
                nativeVC.onPlaybackControlsSuppressionChanged = nil
            }
            observations.forEach { $0.invalidate() }
            observations.removeAll()
            controlsRoot = nil
            animatedControls.removeAll()
            displayLink?.invalidate()
            displayLink = nil
        }
        private func ensureDisplayLink() {
            guard displayLink == nil else { return }
            let proxy = DisplayLinkProxy { [weak self] in self?.handleDisplayLinkTick() }
            let link = CADisplayLink(target: proxy, selector: #selector(DisplayLinkProxy.handleDisplayLink))
            link.preferredFrameRateRange = PlayerControlsVisibilitySyncPolicy.displayLinkFrameRateRange
            link.add(to: .main, forMode: .common)
            displayLink = link
        }
        private func wakeDisplayLink(settleFrames: Int = 2) {
            guard !isInvalidated else { return }
            settleFramesRemaining = max(settleFramesRemaining, settleFrames)
            ensureDisplayLink()
            displayLink?.isPaused = false
        }
        private func attachObservers() {
            observations.forEach { $0.invalidate() }
            observations.removeAll()
            controlsRoot = nil
            animatedControls.removeAll()
            guard let playerViewController, let rootView = playerViewController.viewIfLoaded else { return }
            let showsControlsObs = playerViewController.observe(\.showsPlaybackControls, options: [.new]) {
                [weak self] _, _ in Self.dispatchMainSync { self?.rebind(force: true) }
            }
            observations.append(showsControlsObs)
            let overlay = playerViewController.contentOverlayView
            var foundRoot: UIView?
            var foundAnimated: [UIView] = []
            var queue: [UIView] = rootView.subviews.filter { $0 !== overlay }
            while !queue.isEmpty {
                let view = queue.removeFirst()
                if view === overlay { continue }
                let className = NSStringFromClass(type(of: view))
                if foundRoot == nil,
                    className.contains("MobileGlassControls") || className.contains("ChromelessControls")
                {
                    foundRoot = view
                } else if className.contains("DisplayModeControls") || className.contains("TimelineView")
                    || className.contains("AuxiliaryControls") || className.contains("PlaybackControls")
                {
                    foundAnimated.append(view)
                }
                if view.accessibilityIdentifier == "Fullscreen Button" {
                    let fsAlphaObs = view.observe(\.alpha, options: [.new]) { [weak self] _, _ in
                        Self.dispatchMainSync { self?.onLayoutSyncNeeded() }
                    }
                    observations.append(fsAlphaObs)
                }
                queue.append(contentsOf: view.subviews)
            }
            if let foundRoot {
                controlsRoot = WeakView(view: foundRoot)
                let hiddenObs = foundRoot.observe(\.isHidden, options: [.new]) { [weak self] _, _ in
                    Self.dispatchMainSync { self?.handleVisibilityPropertyChanged() }
                }
                observations.append(hiddenObs)
            }
            for control in foundAnimated {
                animatedControls.append(WeakView(view: control))
                let alphaObs = control.observe(\.alpha, options: [.new]) { [weak self] _, _ in
                    Self.dispatchMainSync { self?.handleVisibilityPropertyChanged() }
                }
                let hiddenObs = control.observe(\.isHidden, options: [.new]) { [weak self] _, _ in
                    Self.dispatchMainSync { self?.handleVisibilityPropertyChanged() }
                }
                observations.append(alphaObs)
                observations.append(hiddenObs)
            }
        }
        private nonisolated static func dispatchMainSync(_ work: @escaping @MainActor () -> Void) {
            if Thread.isMainThread { MainActor.assumeIsolated { work() } } else { DispatchQueue.main.async { work() } }
        }
        private func handleVisibilityPropertyChanged() {
            wakeDisplayLink(settleFrames: 3)
            syncNow()
        }
        private func handleDisplayLinkTick() {
            guard !isInvalidated else { return }
            let needsRebind =
                controlsRoot?.view?.superview == nil || animatedControls.isEmpty
                || animatedControls.contains(where: { $0.view?.superview == nil })
            if needsRebind { attachObservers() }
            syncNow()
        }
        func syncNow() {
            guard !isInvalidated, let container = targetContainer else { return }
            let isSuppressedByGesture =
                (playerViewController as? NativeFullScreenPlayerViewController)?
                .isPlaybackControlsSuppressedBySurfaceGesture == true
            if playerViewController?.showsPlaybackControls == false || isSuppressedByGesture {
                if container.alpha != 0 { container.alpha = 0 }
                if container.isUserInteractionEnabled { container.isUserInteractionEnabled = false }
                onVisibilitySynced?(0, false)
                displayLink?.isPaused = true
                return
            }
            let activeAnimated = animatedControls.compactMap(\.view)
            let rootView = controlsRoot?.view
            if rootView == nil && activeAnimated.isEmpty {
                if container.alpha != 1 { container.alpha = 1 }
                if !container.isUserInteractionEnabled { container.isUserInteractionEnabled = true }
                onVisibilitySynced?(1, true)
                if PlayerControlsVisibilitySyncPolicy.shouldKeepDisplayLinkRunning(
                    hasControlsHierarchy: false, isAnimating: false, alphaDelta: 0,
                    settleFramesRemaining: settleFramesRemaining)
                {
                    settleFramesRemaining -= 1
                    displayLink?.isPaused = false
                } else {
                    displayLink?.isPaused = true
                }
                return
            }
            let rootHidden = rootView?.isHidden ?? false
            let inWindowControls = activeAnimated.filter { !$0.isHidden && $0.window != nil }
            let targetVisible = !rootHidden && inWindowControls.contains { $0.alpha > 0.05 }
            let isAnimating = inWindowControls.contains { !($0.layer.animationKeys()?.isEmpty ?? true) }
            let liveAlpha: CGFloat
            if rootHidden {
                liveAlpha = 0
            } else if isAnimating {
                let presentationOpacities = inWindowControls.compactMap { control -> CGFloat? in
                    guard let pres = control.layer.presentation() else { return nil }
                    return CGFloat(pres.opacity)
                }
                liveAlpha = presentationOpacities.max() ?? container.alpha
            } else {
                liveAlpha = targetVisible ? 1 : 0
            }
            let clampedAlpha = max(0, min(1, liveAlpha))
            if abs(container.alpha - clampedAlpha) > 0.001 { container.alpha = clampedAlpha }
            let interactive = targetVisible && !rootHidden
            if container.isUserInteractionEnabled != interactive { container.isUserInteractionEnabled = interactive }
            onVisibilitySynced?(clampedAlpha, interactive)
            if interactive || isAnimating || clampedAlpha > 0.01 { onLayoutSyncNeeded() }
            let targetOpacity: CGFloat = targetVisible ? 1 : 0
            if PlayerControlsVisibilitySyncPolicy.shouldKeepDisplayLinkRunning(
                hasControlsHierarchy: true, isAnimating: isAnimating,
                alphaDelta: abs(clampedAlpha - targetOpacity), settleFramesRemaining: settleFramesRemaining)
            {
                if settleFramesRemaining > 0 { settleFramesRemaining -= 1 }
                displayLink?.isPaused = false
            } else {
                displayLink?.isPaused = true
            }
        }
    }
    private static func makeQualityMenuActions(
        qualityStore: VideoDetailQualityControlRenderStore, detailViewModel: VideoDetailViewModel,
        identifierPrefix: String
    ) -> [UIAction] {
        qualityStore.qualityMenuItems.map { item in
            UIAction(
                title: item.title, image: UIImage(systemName: item.systemImage),
                identifier: UIAction.Identifier("\(identifierPrefix).\(item.variant.quality)"),
                attributes: item.isDisabled ? [.disabled] : [], state: item.systemImage == "checkmark" ? .on : .off
            ) { [weak detailViewModel] _ in detailViewModel?.selectPlayVariant(item.variant) }
        }
    }
    private static func makeNativeOptionsMenu(
        detailViewModel: VideoDetailViewModel, onToggleDanmaku: @escaping () -> Void,
        onShowDanmakuSettings: @escaping () -> Void, onShowMoreControls: @escaping (@escaping () -> Void) -> Void
    ) -> UIMenu {
        var items: [UIMenuElement] = []
        let qualityStore = detailViewModel.playbackRenderStore.qualityControlStore
        let qualityActions = makeQualityMenuActions(
            qualityStore: qualityStore, detailViewModel: detailViewModel, identifierPrefix: "native.quality")
        if !qualityActions.isEmpty {
            items.append(UIMenu(title: "清晰度", image: UIImage(systemName: "sparkles.tv"), children: qualityActions))
        }
        let subtitleStore = detailViewModel.subtitleRenderStore
        if !subtitleStore.tracks.isEmpty {
            let subtitleActions = subtitleStore.makeSubtitleMenuActions { [weak detailViewModel] lan in
                Task { @MainActor in await detailViewModel?.selectSubtitleTrack(lan: lan) }
            }
            items.append(UIMenu(title: "字幕", image: UIImage(systemName: "captions.bubble"), children: subtitleActions))
        }
        let isDanmakuEnabled = detailViewModel.danmakuRenderStore.isDanmakuEnabled
        items.append(
            UIMenu(
                title: "弹幕", image: UIImage(systemName: isDanmakuEnabled ? "captions.bubble.fill" : "captions.bubble"),
                children: [
                    UIAction(
                        title: isDanmakuEnabled ? "关闭弹幕" : "开启弹幕",
                        image: UIImage(systemName: isDanmakuEnabled ? "eye.slash" : "eye")
                    ) { _ in onToggleDanmaku() },
                    UIAction(title: "弹幕设置", image: UIImage(systemName: "slider.horizontal.3")) { _ in
                        onShowDanmakuSettings()
                    },
                ]))
        items.append(UIAction(title: "更多播放设置", image: UIImage(systemName: "gear")) { _ in onShowMoreControls {} })
        return UIMenu(title: "", children: items)
    }
    @available(*, unavailable) required init?(coder _: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layoutSubviews() {
        let didReconcileFullscreenFrame = reconcileFullscreenBoundsIfNeeded()
        updatePausedHeaderClipLayout()
        super.layoutSubviews()
        if didReconcileFullscreenFrame, canMutateBoundPlayer { surfaceHostView.refreshLayoutImmediately() }
        if nativeOptionsContainerView != nil {
            updateNativeOptionsButtonPosition(for: surfaceHostView.nativePlayerViewController)
            nativeControlsVisibilitySynchronizer?.rebind(force: false)
        }
        #if DEBUG
            guard bounds != lastReportedDiagnosticOverlayBounds else { return }
            guard overlayHostingController.view.bounds.size == bounds.size else { return }
            lastReportedDiagnosticOverlayBounds = bounds
            state.playerViewModel.onVideoDetailPlaybackDiagnosticLayoutEvent?(.overlayGeometry)
        #endif
    }
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if !rotationCoordinator.layoutLandscape, !rotationCoordinator.isPortraitFullscreen,
            !rotationCoordinator.isInPlaceFullscreen
        {
            if pausedCollapsedHeaderRatio >= 0.82 { return nil }
            if pausedHeaderSlideOffset > 0.5 {
                let visibleHeight = max(bounds.height - pausedHeaderSlideOffset, 0)
                if point.y > visibleHeight { return nil }
            }
        }
        return super.hitTest(point, with: event)
    }
    func attachSheetDriver(_ driver: VideoDetailContentSheetDriver?) {
        guard sheetDriver !== driver else { return }
        sheetDriver?.unregisterHeaderObserver(self)
        sheetDriver = driver
        if let driver {
            driver.registerHeaderObserver(self)
        } else if pausedHeaderSlideOffset != 0 || pausedCollapsedHeaderRatio != 0 {
            pausedHeaderSlideOffset = 0
            pausedCollapsedHeaderRatio = 0
            updatePausedHeaderClipLayout()
        }
    }
    func setPageColorScheme(_ colorScheme: ColorScheme) {
        guard pageColorScheme != colorScheme else { return }
        pageColorScheme = colorScheme
        updatePlayerFadeCoverColor()
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.isTornDown, self.state.pageColorScheme != self.pageColorScheme else { return }
            self.state.pageColorScheme = self.pageColorScheme
        }
    }
    private func updatePlayerFadeCoverColor() {
        let style: UIUserInterfaceStyle =
            pageColorScheme.map { $0 == .dark ? .dark : .light } ?? traitCollection.userInterfaceStyle
        playerFadeCoverView.backgroundColor = UIColor(VideoDetailTheme.background).resolvedColor(
            with: UITraitCollection(userInterfaceStyle: style))
    }
    private func resolvedPausedMetrics(outerOffset: CGFloat, configuration: VideoDetailContentSheetConfiguration) -> (
        slide: CGFloat, ratio: CGFloat
    ) {
        guard configuration.isCompactStacked && configuration.isPausedCoverMode else { return (0, 0) }
        return (
            configuration.coverOffset(forOuterOffset: outerOffset),
            configuration.collapsedHeaderRatio(forOuterOffset: outerOffset)
        )
    }
    func applyPausedHeaderState(outerOffset: CGFloat, configuration: VideoDetailContentSheetConfiguration) {
        let (nextSlide, nextRatio) = resolvedPausedMetrics(outerOffset: outerOffset, configuration: configuration)
        let expectedHidden = nextRatio >= 0.98
        guard
            abs(pausedHeaderSlideOffset - nextSlide) > 0.01 || abs(pausedCollapsedHeaderRatio - nextRatio) > 0.002
                || (nextSlide == 0 && pausedHeaderSlideOffset != 0)
                || (nextRatio == 0 && pausedCollapsedHeaderRatio != 0)
                || (nextRatio >= 1 && pausedCollapsedHeaderRatio < 1)
                || playerClipContainerView.isHidden != expectedHidden
        else { return }
        pausedHeaderSlideOffset = nextSlide
        pausedCollapsedHeaderRatio = nextRatio
        updatePausedHeaderClipLayout(isAnimatedStep: false)
    }
    func animatePausedHeaderStep(outerOffset: CGFloat, configuration: VideoDetailContentSheetConfiguration) {
        let (nextSlide, nextRatio) = resolvedPausedMetrics(outerOffset: outerOffset, configuration: configuration)
        pausedHeaderSlideOffset = nextSlide
        pausedCollapsedHeaderRatio = nextRatio
        updatePausedHeaderClipLayout(isAnimatedStep: true)
    }
    private func updatePausedHeaderClipLayout(isAnimatedStep: Bool = false) {
        if isContentLoanedToFullscreenStage { return }
        let isFullscreenOrRotating =
            rotationCoordinator.isTransitioning || rotationCoordinator.layoutLandscape
            || rotationCoordinator.isPortraitFullscreen || rotationCoordinator.isInPlaceFullscreen
        let clampedSlide: CGFloat = isFullscreenOrRotating ? 0 : min(max(pausedHeaderSlideOffset, 0), bounds.height)
        let effectiveHeaderRatio: CGFloat = isFullscreenOrRotating ? 0 : pausedCollapsedHeaderRatio
        let isInteracting = isAnimatedStep || (sheetDriver?.isActivelyTransitioning == true)
        let suppressesCollapsedAccessibility = effectiveHeaderRatio >= 0.85
        if !isInteracting, accessibilityElementsHidden != suppressesCollapsedAccessibility {
            accessibilityElementsHidden = suppressesCollapsedAccessibility
        }
        if !isInteracting, playerClipContainerView.accessibilityElementsHidden != suppressesCollapsedAccessibility {
            playerClipContainerView.accessibilityElementsHidden = suppressesCollapsedAccessibility
        }
        let rawFade = min(max((effectiveHeaderRatio - 0.68) / 0.30, 0), 1)
        let fadeAlpha = rawFade * rawFade * (3 - 2 * rawFade)
        let hidesFullyObscuredPlayer = !isAnimatedStep && effectiveHeaderRatio >= 0.98
        if playerClipContainerView.isHidden != hidesFullyObscuredPlayer {
            playerClipContainerView.isHidden = hidesFullyObscuredPlayer
        }
        let shouldShowFadeCover = fadeAlpha > 0.002 || (isInteracting && !playerFadeCoverView.isHidden)
        if playerFadeCoverView.isHidden != !shouldShowFadeCover { playerFadeCoverView.isHidden = !shouldShowFadeCover }
        if abs(playerFadeCoverView.alpha - fadeAlpha) > 0.002 || (fadeAlpha == 0 && playerFadeCoverView.alpha != 0)
            || (fadeAlpha >= 1 && playerFadeCoverView.alpha != 1)
        {
            playerFadeCoverView.alpha = fadeAlpha
        }
        if playerClipContainerView.frame != bounds { playerClipContainerView.frame = bounds }
        if !isContentLoanedToFullscreenStage {
            if playerContentContainerView.bounds != bounds { playerContentContainerView.bounds = bounds }
            if playerFadeCoverView.bounds != bounds { playerFadeCoverView.bounds = bounds }
            let targetCenter = CGPoint(x: bounds.midX, y: bounds.midY)
            if playerContentContainerView.center != targetCenter { playerContentContainerView.center = targetCenter }
            if playerFadeCoverView.center != targetCenter { playerFadeCoverView.center = targetCenter }
            let targetTy: CGFloat = (clampedSlide <= 0.5 ? 0 : -clampedSlide) + portraitFeedPagingOffset
            layoutPortraitFeedNeighbor()
            let targetTransform: CGAffineTransform =
                targetTy == 0 ? .identity : CGAffineTransform(translationX: 0, y: targetTy)
            if abs(playerContentContainerView.transform.ty - targetTy) > 0.01
                || playerContentContainerView.transform.a != 1 || playerContentContainerView.transform.d != 1
            {
                playerContentContainerView.transform = targetTransform
            }
            if abs(playerFadeCoverView.transform.ty - targetTy) > 0.01
                || playerFadeCoverView.transform.a != 1 || playerFadeCoverView.transform.d != 1
            {
                playerFadeCoverView.transform = targetTransform
            }
            applyPortraitFeedVideoLift()
        }
    }
    func loanContentContainerForFullscreenStage() -> UIView? {
        guard !isTornDown, !isTransferredToSystemMiniPlayer else { return nil }
        isContentLoanedToFullscreenStage = true
        if !state.isFullscreenStageLoaned { state.isFullscreenStageLoaned = true }
        portraitFeedPagingViews?.clearStandbyPreview()
        restoreNeighborToClipContainerIfNeeded()
        detailViewModel?.clearPortraitFeedStandby()
        resetPortraitFeedPagingOverlayAlpha(animated: false)
        detailViewModel?.portraitFeedTopToolbarModel.update(
            isPortraitFeedActive: false, isSwipeFeedMode: false, showsHomePageSwitcher: false, isVisible: false,
            interactionCounts: nil)
        playerContentContainerView.layer.removeAllAnimations()
        playerContentContainerView.transform = .identity
        resetPortraitFeedVideoLift()
        playerContentContainerView.isHidden = false
        playerContentContainerView.alpha = 1
        syncNativeDanmakuLayoutContext()
        return playerContentContainerView
    }
    func reclaimContentContainerFromFullscreenStage() {
        guard isContentLoanedToFullscreenStage else { return }
        isContentLoanedToFullscreenStage = false
        if state.isFullscreenStageLoaned { state.isFullscreenStageLoaned = false }
        UIView.performWithoutAnimation {
            playerContentContainerView.layer.removeAllAnimations()
            playerContentContainerView.transform = .identity
            playerContentContainerView.isHidden = false
            playerContentContainerView.alpha = 1
            playerClipContainerView.isHidden = false
            if playerContentContainerView.superview !== playerClipContainerView {
                playerClipContainerView.insertSubview(playerContentContainerView, belowSubview: playerFadeCoverView)
            }
            playerContentContainerView.bounds = bounds
            playerContentContainerView.center = CGPoint(x: bounds.midX, y: bounds.midY)
            playerContentContainerView.setNeedsLayout()
            playerContentContainerView.layoutIfNeeded()
        }
        syncNativeDanmakuLayoutContext()
        setNeedsLayout()
        layoutIfNeeded()
    }
    private func applyEffectiveOverlayAlpha() {
        overlayHostingController.view.alpha = PortraitFeedPagingOverlayFadePolicy.effectiveOverlayAlpha(
            isTransitionChromeHidden: isTransitionChromeHidden,
            pagingOverlayAlpha: portraitFeedPagingOverlayAlpha)
    }
    private func resetPortraitFeedPagingOverlayAlpha(animated: Bool = false) {
        portraitFeedPagingOverlayFadeGeneration &+= 1
        portraitFeedPagingInitialOverlayAlpha = 1
        let updates = {
            self.portraitFeedPagingOverlayAlpha = 1
            self.applyEffectiveOverlayAlpha()
        }
        if animated {
            let reducesMotion = UIAccessibility.isReduceMotionEnabled
            UIView.animate(
                withDuration: PortraitFeedPagingOverlayFadePolicy.fadeInDuration(reducesMotion: reducesMotion),
                delay: 0,
                options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction],
                animations: updates)
        } else {
            UIView.performWithoutAnimation {
                self.overlayHostingController.view.layer.removeAnimation(forKey: "opacity")
                updates()
            }
        }
    }
    private func schedulePortraitFeedPagingOverlayReveal() {
        portraitFeedPagingOverlayFadeGeneration &+= 1
        let generation = portraitFeedPagingOverlayFadeGeneration
        UIView.performWithoutAnimation {
            self.portraitFeedPagingOverlayAlpha = 0
            self.applyEffectiveOverlayAlpha()
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.isTornDown, !self.isPortraitFeedPagingInteractive,
                !self.isContentLoanedToFullscreenStage, self.portraitFeedPagingOverlayFadeGeneration == generation
            else { return }
            let reducesMotion = UIAccessibility.isReduceMotionEnabled
            UIView.animate(
                withDuration: PortraitFeedPagingOverlayFadePolicy.fadeInDuration(reducesMotion: reducesMotion),
                delay: reducesMotion ? 0 : PortraitFeedPagingOverlayFadePolicy.commitFadeInDelay,
                options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]
            ) {
                self.portraitFeedPagingOverlayAlpha = 1
                self.applyEffectiveOverlayAlpha()
            }
        }
    }
    func setTransitionChromeHidden(_ hidden: Bool, animated: Bool, duration: TimeInterval = 0.14) {
        guard !isTornDown else { return }
        let usesCustomOverlay = libraryStore.usesCustomPlaybackControlsOverlay
        isTransitionChromeHidden = hidden
        overlayHostingController.view.isUserInteractionEnabled = !hidden && usesCustomOverlay
        surfaceHostView.isUserInteractionEnabled = !hidden && !usesCustomOverlay
        let updates = {
            self.applyEffectiveOverlayAlpha()
        }
        if animated && duration > 0 {
            UIView.animate(
                withDuration: duration,
                delay: 0,
                options: [.beginFromCurrentState, .allowUserInteraction],
                animations: updates
            )
        } else {
            UIView.performWithoutAnimation(updates)
        }
    }
    @discardableResult private func reconcileFullscreenBoundsIfNeeded() -> Bool {
        guard !isContentLoanedToFullscreenStage else { return false }
        guard !rotationCoordinator.isTransitioning else { return false }
        guard
            rotationCoordinator.isLandscape || rotationCoordinator.isPortraitFullscreen
                || rotationCoordinator.isInPlaceFullscreen
        else { return false }
        guard let window else { return false }
        let windowSize = window.bounds.size
        guard windowSize.width > 1, windowSize.height > 1 else { return false }
        let currentSize = bounds.size
        let isSwapped =
            abs(currentSize.width - windowSize.height) <= 1 && abs(currentSize.height - windowSize.width) <= 1
            && currentSize != windowSize
        let expectsFullWindow =
            rotationCoordinator.isPortraitFullscreen || rotationCoordinator.isInPlaceFullscreen
            || (rotationCoordinator.isLandscape && windowSize.width > windowSize.height)
        guard isSwapped || expectsFullWindow, let superview else { return false }
        let target = superview.convert(window.bounds, from: window)
        let hasFrameMismatch =
            abs(frame.minX - target.minX) > 0.5 || abs(frame.minY - target.minY) > 0.5
            || abs(frame.width - target.width) > 0.5 || abs(frame.height - target.height) > 0.5
        let hasPendingLayerAnimations = !(layer.animationKeys()?.isEmpty ?? true)
        guard hasFrameMismatch || hasPendingLayerAnimations else { return false }
        UIView.performWithoutAnimation {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            removeLayerAnimationsRecursively()
            frame = target
            CATransaction.commit()
        }
        return true
    }
    func attach(to parent: UIViewController) {
        guard canMutateBoundPlayer, overlayHostingController.parent == nil else { return }
        overlayOriginalParent = parent
        parent.addChild(overlayHostingController)
        overlayHostingController.didMove(toParent: parent)
    }
    func prepareForMiniPlayerExitIfDismantled() {
        guard !isTornDown, let detailViewModel, !detailViewModel.isAwaitingRelatedVideoReturnPlayback else { return }
        let isRemovedFromStack = detailViewModel.isRouteRemovedFromNavigationStack?() ?? true
        guard isRemovedFromStack else { return }
        detailViewModel.markExitingVideoDetailRoute()
        let preferredWindow = window
        let frameInWindow = bounds.width > 16 ? convert(bounds, to: preferredWindow) : nil
        _ = detailViewModel.handoffToSystemMiniPlayerIfEligible(
            preferredFrameInWindow: frameInWindow, preferredWindow: preferredWindow)
    }
    func tearDown() {
        guard !isTornDown else { return }
        if isContentLoanedToFullscreenStage {
            reclaimContentContainerFromFullscreenStage()
        }
        isTornDown = true
        attachSheetDriver(nil)
        let playerVC = surfaceHostView.nativePlayerViewController
        if overlayHostingController.parent != nil {
            overlayHostingController.willMove(toParent: nil)
            overlayHostingController.removeFromParent()
        }
        if playerVC.presentingViewController != nil { playerVC.dismiss(animated: false) }
        restoreSuppressedNativeFullscreenButtonIfNeeded()
        nativeInlineExitFullscreenButton?.removeFromSuperview()
        nativeInlineExitFullscreenButton = nil
        nativeControlsVisibilitySynchronizer?.invalidate()
        nativeControlsVisibilitySynchronizer = nil
        nativeFullScreenPresentationCancellable = nil
        cancelRotationChromePrewarm()
        cancellables.removeAll()
        playbackTransitionImageView.image = nil
        playbackTransitionImageView.isHidden = true
        playbackTransitionImageView.removeFromSuperview()
        tearDownPortraitFeedPaging()
        surfaceHostView.tearDown()
        surfaceHostView.removeFromSuperview()
        nativeDanmakuController.stop()
        nativeDanmakuController.containerView.removeFromSuperview()
        overlayHostingController.rootView = AnyView(EmptyView())
        overlayHostingController.willMove(toParent: nil)
        overlayHostingController.view.removeFromSuperview()
        overlayHostingController.removeFromParent()
    }
    func requestPlaybackControlsHideForRotation() {
        playbackControlsVisibility.hideForRotation()
        state.requestPlaybackControlsHideForRotation()
    }
    #if DEBUG
        var surfaceStateForTesting: State { state }
        var playbackControlsVisibilityForTesting: PlayerPlaybackControlsVisibilityModel { playbackControlsVisibility }
        func revealPlaybackControlsForTesting() { state.requestPlaybackControlsRevealForTesting() }
    #endif
    func setBareSurfaceTransitionActive(_ active: Bool, retainsChromeTree: Bool = false) {
        guard
            state.isBareSurfaceTransitionActive != active
                || state.retainsChromeDuringBareSurfaceTransition != retainsChromeTree
        else { return }
        cancelRotationChromePrewarm()
        overlayState.setBareSurfaceTransitionActive(active)
        experimentState.setBareSurfaceTransitionActive(active)
        state.setBareSurfaceTransitionActive(active, retainsChromeTree: retainsChromeTree)
        UIView.performWithoutAnimation {
            overlayHostingController.view.isHidden = false
            let usesCustomOverlay = libraryStore.usesCustomPlaybackControlsOverlay
            overlayHostingController.view.isUserInteractionEnabled = !active && usesCustomOverlay
            surfaceHostView.isUserInteractionEnabled = !active && !usesCustomOverlay
        }
    }
    func refreshLayoutImmediately() {
        guard canMutateBoundPlayer else { return }
        UIView.performWithoutAnimation {
            setNeedsLayout()
            layoutIfNeeded()
            surfaceHostView.refreshLayoutImmediately()
            if !state.isBareSurfaceTransitionActive {
                overlayHostingController.view.setNeedsLayout()
                overlayHostingController.view.layoutIfNeeded()
            }
        }
    }
    func prewarmRotationChrome() {
        let isPortraitFeedActive = detailViewModel?.isPortraitFeedPresentationActive == true
        guard !isTornDown, rotationChromePrewarmID == nil, !state.isBareSurfaceTransitionActive,
            PortraitFeedChromePolicy.shouldPrewarmRotationChrome(isPortraitFeedActive: isPortraitFeedActive)
        else { return }
        isRotationChromePrewarmed = false
        let id = UUID()
        rotationChromePrewarmID = id
        let prewarmLandscape = !rotationCoordinator.isLandscape
        UIView.performWithoutAnimation {
            state.setBareSurfaceTransitionActive(true, retainsChromeTree: true)
            rotationCoordinator.beginChromePrewarm(for: prewarmLandscape, id: id)
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.rotationChromePrewarmID == id else {
                return
            }
            self.layoutRotationChromePrewarm()
            UIView.performWithoutAnimation { self.rotationCoordinator.endChromePrewarm(id: id) }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.rotationChromePrewarmID == id
                else { return }
                self.layoutRotationChromePrewarm()
                UIView.performWithoutAnimation {
                    self.state.setBareSurfaceTransitionActive(false, retainsChromeTree: true)
                }
                self.rotationChromePrewarmID = nil
                self.isRotationChromePrewarmed = true
            }
        }
    }
    func cancelRotationChromePrewarm() {
        guard let id = rotationChromePrewarmID else { return }
        rotationChromePrewarmID = nil
        if isTornDown {
            // SwiftUI is dismantling the host. Its private overlay state is being discarded.
            // Only the shared coordinator needs cleanup, unless a replacement has taken over.
            DispatchQueue.main.async { [weak rotationCoordinator] in
                rotationCoordinator?.endChromePrewarm(id: id)
            }
            return
        }
        UIView.performWithoutAnimation {
            rotationCoordinator.endChromePrewarm(id: id)
            state.setBareSurfaceTransitionActive(false, retainsChromeTree: true)
        }
    }
    func setPlayerViewModel(_ playerViewModel: PlayerStateViewModel) {
        guard canMutateBoundPlayer, state.playerViewModel !== playerViewModel else { return }
        state.playerViewModel = playerViewModel
        if let detailViewModel {
            nativeDanmakuController.bind(store: detailViewModel.danmakuRenderStore, playerViewModel: playerViewModel) {
                [weak detailViewModel] playbackTime, underLoad in
                detailViewModel?.updateDanmakuPlaybackTime(playbackTime, underLoad: underLoad)
            }
        }
        syncNativeDanmakuLayoutContext()
        bindNativeFullScreenPresentation(for: playerViewModel)
        playerViewModel.setBackgroundPlaybackEnabled(libraryStore.backgroundPlaybackEnabled)
        playerViewModel.setResumesPlaybackOnAppReturnEnabled(libraryStore.resumesPlaybackOnAppReturnEnabled)
        surfaceHostView.setPlayerViewModel(playerViewModel)
        surfaceHostView.setPictureInPictureEnabled(
            libraryStore.allowsPictureInPictureController && !playerViewModel.isAudioOnlyPlayback,
            allowsAutomaticInline: libraryStore.pictureInPictureEnabled)
        applyNativePlaybackControlsSettings()
    }
    private func applyNativePlaybackControlsSettings() {
        guard canMutateBoundPlayer else { return }
        let usesNativeSurface = libraryStore.usesNativePlaybackSurface
        let usesSystemControlsUI = libraryStore.usesSystemNativePlaybackControlsUI
        let usesCustomOverlay = libraryStore.usesCustomPlaybackControlsOverlay
        surfaceHostView.setNativePlaybackControlsOptions(
            prefersNativePlaybackSurface: usesNativeSurface, showsPlaybackControls: usesSystemControlsUI,
            showsPlaybackSpeeds: true, enablesNativeSurfaceGestures: usesNativeSurface && !usesCustomOverlay,
            allowsPictureInPicturePlayback: nil)
        let bareTransitionActive = state.isBareSurfaceTransitionActive
        overlayHostingController.view.isUserInteractionEnabled = !bareTransitionActive && usesCustomOverlay
        surfaceHostView.isUserInteractionEnabled = !bareTransitionActive && !usesCustomOverlay
        if usesSystemControlsUI { installNativeSystemControlsAccessoriesIfNeeded() }
        if didInstallNativeSystemControlsAccessories {
            nativeOptionsContainerView?.isHidden = !usesSystemControlsUI
            if !usesSystemControlsUI {
                nativeOptionsContainerView?.isUserInteractionEnabled = false
                syncNativeInlineExitFullscreenButton(controlsAlpha: 0, isInteractive: false)
            }
            let playerVC = surfaceHostView.nativePlayerViewController
            playerVC.viewIfLoaded?.setNeedsLayout()
            playerVC.viewIfLoaded?.layoutIfNeeded()
            updateNativeOptionsButtonPosition(for: playerVC)
            nativeControlsVisibilitySynchronizer?.rebind()
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.isTornDown else { return }
                let vc = self.surfaceHostView.nativePlayerViewController
                vc.viewIfLoaded?.layoutIfNeeded()
                self.updateNativeOptionsButtonPosition(for: vc)
                self.nativeControlsVisibilitySynchronizer?.rebind()
            }
        }
    }
    func setVideoGravity(_ gravity: AVLayerVideoGravity) {
        guard canMutateBoundPlayer else { return }
        videoGravity = gravity
        updatePlaybackTransitionContentMode()
        surfaceHostView.setVideoGravity(gravity)
    }
    private func updatePlaybackTransition(snapshot: PlaybackTransitionSnapshot?, opacity: Double) {
        guard !isTornDown else { return }
        UIView.performWithoutAnimation {
            guard let snapshot, opacity > 0 else {
                playbackTransitionImageView.isHidden = true
                playbackTransitionImageView.image = nil
                return
            }
            playbackTransitionImageView.image = snapshot.image
            playbackTransitionIsVideoFrame = snapshot.isVideoFrame
            updatePlaybackTransitionContentMode()
            playbackTransitionImageView.alpha = CGFloat(min(opacity, 1))
            playbackTransitionImageView.isHidden = false
        }
    }
    private func updatePlaybackTransitionContentMode() {
        if !playbackTransitionIsVideoFrame || videoGravity == .resizeAspect {
            playbackTransitionImageView.contentMode = .scaleAspectFit
        } else if videoGravity == .resizeAspectFill {
            playbackTransitionImageView.contentMode = .scaleAspectFill
        } else {
            playbackTransitionImageView.contentMode = .scaleToFill
        }
    }
    func setDanmakuCanvasSize(_ size: CGSize?) {
        guard state.danmakuCanvasSize != size else { return }
        state.danmakuCanvasSize = size
        syncNativeDanmakuLayoutContext()
        #if DEBUG
            state.playerViewModel.onVideoDetailPlaybackDiagnosticLayoutEvent?(.danmakuCanvasConfigured)
        #endif
    }
    func setVideoAspectRatio(_ aspectRatio: CGFloat) {
        guard aspectRatio > 0.1, abs(state.videoAspectRatio - aspectRatio) > 0.001 else { return }
        state.videoAspectRatio = aspectRatio
        syncNativeDanmakuLayoutContext()
        if portraitFeedPagingViews != nil, !isContentLoanedToFullscreenStage {
            applyPortraitFeedVideoLift()
        }
    }
    private func bindNativeDanmakuLayoutContext(detailViewModel _: VideoDetailViewModel) {
        rotationCoordinator.objectWillChange.sink { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.syncNativeDanmakuLayoutContext()
            }
        }.store(in: &cancellables)
        state.$videoAspectRatio.removeDuplicates().sink { [weak self] aspectRatio in
            self?.syncNativeDanmakuLayoutContext(videoAspectRatioOverride: aspectRatio)
            if self?.portraitFeedPagingViews != nil { self?.setNeedsLayout() }
        }.store(in: &cancellables)
        state.$danmakuCanvasSize.removeDuplicates().sink { [weak self] canvasSize in
            self?.syncNativeDanmakuLayoutContext(danmakuCanvasSizeOverride: .some(canvasSize))
        }.store(in: &cancellables)
        state.$isFullscreenStageLoaned.removeDuplicates().sink { [weak self] _ in
            self?.syncNativeDanmakuLayoutContext()
        }.store(in: &cancellables)
        overlayState.$snapshot
            .map { $0.playbackContentMode == .audioOnly }
            .removeDuplicates()
            .sink { [weak self] isAudioOnly in
                self?.syncNativeDanmakuLayoutContext(isAudioOnlyOverride: isAudioOnly)
            }.store(in: &cancellables)
        syncNativeDanmakuLayoutContext()
    }
    private func syncNativeDanmakuLayoutContext(
        videoAspectRatioOverride: CGFloat? = nil,
        danmakuCanvasSizeOverride: CGSize?? = nil,
        isAudioOnlyOverride: Bool? = nil
    ) {
        let isAudioOnly = isAudioOnlyOverride ?? (overlayState.snapshot.playbackContentMode == .audioOnly)
        let resolved = VideoDetailNativeDanmakuLayoutPolicy.resolve(
            VideoDetailNativeDanmakuLayoutContextInput(
                prewarmLandscape: rotationCoordinator.prewarmLandscape,
                isLandscape: rotationCoordinator.isLandscape,
                layoutLandscape: rotationCoordinator.layoutLandscape,
                isPortraitFullscreen: rotationCoordinator.isPortraitFullscreen,
                isInPlaceFullscreen: rotationCoordinator.isInPlaceFullscreen,
                isFullscreenStageLoaned: isContentLoanedToFullscreenStage || state.isFullscreenStageLoaned,
                isNativeFullScreenPresented: state.playerViewModel.isNativeFullScreenPresented,
                storedLogicalCanvasSize: danmakuCanvasSizeOverride ?? state.danmakuCanvasSize))
        nativeDanmakuController.updateLayoutContext(
            usesLandscapePlaybackChrome: resolved.usesLandscapePlaybackChrome,
            isPortraitFullscreen: rotationCoordinator.isPortraitFullscreen,
            isFullscreenActive: resolved.isFullscreenActive,
            logicalCanvasSize: resolved.logicalCanvasSize,
            videoAspectRatio: videoAspectRatioOverride ?? state.videoAspectRatio,
            isLayoutTransitioning: rotationCoordinator.isSystemRotationTransitioning,
            isAudioOnlyPlayback: isAudioOnly)
    }
    func setCollapsedChromeActive(_ active: Bool) {
        guard state.isCollapsedChromeActive != active else { return }
        state.isCollapsedChromeActive = active
    }
    private func layoutRotationChromePrewarm() {
        overlayHostingController.view.setNeedsLayout()
        overlayHostingController.view.layoutIfNeeded()
    }
}

extension VideoDetailShellSurfaceHost: PlayerSurfaceHosting {
    var surfaceView: UIView { self }
    func setLandscape(_: Bool) {}
    func setPortraitFullscreen(_: Bool) {}
}

// MARK: - Portrait player paging (Issue #78)

extension VideoDetailShellSurfaceHost: PortraitFeedPagingPresenting {
    fileprivate func installPortraitFeedPaging(for session: PortraitFeedSession) {
        guard portraitFeedPagingViews == nil else { return }
        let views = PortraitFeedSurfacePagingViews()
        portraitFeedPagingViews = views
        playerClipContainerView.insertSubview(views.neighborImageView, belowSubview: playerContentContainerView)
        playerContentContainerView.insertSubview(views.placeholderImageView, aboveSubview: playbackTransitionImageView)
        views.placeholderImageView.pinEdges(to: playerContentContainerView)
        views.onRestoreNeighborContainer = { [weak self] in
            self?.restoreNeighborToClipContainerIfNeeded()
        }
        session.pagingPresenter = self
        let center = NotificationCenter.default
        center.publisher(for: UIApplication.didEnterBackgroundNotification)
            .sink { [weak self] _ in
                self?.portraitFeedPagingViews?.clearStandbyPreview()
                self?.detailViewModel?.clearPortraitFeedStandby()
            }
            .store(in: &cancellables)
        center.publisher(for: UIApplication.didReceiveMemoryWarningNotification)
            .sink { [weak self] _ in
                self?.portraitFeedPagingViews?.clearStandbyPreview()
                self?.detailViewModel?.clearPortraitFeedStandby()
            }
            .store(in: &cancellables)
    }
    /// A detail page that enters the portrait player from its 竖屏 button gets the paging views then.
    func attachPortraitFeedPagingIfNeeded() {
        guard !isTornDown, portraitFeedPagingViews == nil, let session = detailViewModel?.portraitFeed else { return }
        installPortraitFeedPaging(for: session)
        setNeedsLayout()
    }
    /// Landscape pictures sit above the middle in the portrait player, as in the official client. Only the
    /// picture layers move (video, transition frame, danmaku, incoming cover); the controls stay in place.
    fileprivate func applyPortraitFeedVideoLift() {
        // Pages that never showed the portrait player keep their layers untouched.
        guard portraitFeedPagingViews != nil else { return }
        let isActive = detailViewModel?.isPortraitFeedPresentationActive == true
            && rotationCoordinator.isPortraitFullscreen && !rotationCoordinator.layoutLandscape
        func translation(forAspectRatio aspectRatio: CGFloat) -> CGAffineTransform {
            guard isActive else { return .identity }
            let lift = PortraitFeedChromePolicy.videoLift(containerSize: bounds.size, aspectRatio: aspectRatio)
            return lift == 0 ? .identity : CGAffineTransform(translationX: 0, y: -lift)
        }
        let pictureTransform = translation(forAspectRatio: state.videoAspectRatio)
        // Danmaku uses the full visible portrait-feed canvas for lifted landscape pictures so `displayArea`
        // (`1/4` / `半屏` / `3/4` / `全屏`) scales naturally without covering top/bottom controls.
        let topSafeInset = window.map { max(0, $0.safeAreaInsets.top - convert(CGPoint.zero, to: $0).y) } ?? 0
        let bottomSafeInset =
            window.map {
                max(0, $0.safeAreaInsets.bottom - max(0, $0.bounds.height - convert(CGPoint(x: 0, y: bounds.height), to: $0).y))
            } ?? safeAreaInsets.bottom
        let usesVerticalRightRail =
            AdaptiveLayoutPolicy.usesVerticalTrailingChromeRail(for: window)
            && !(detailViewModel?.libraryStore.duoBarAxis.disablesVerticalBar ?? false)
        let bottomBarClearance = PortraitFeedChromePolicy.swipeFeedBottomClearance(
            usesVerticalRightRail: usesVerticalRightRail)
        let danmakuBand =
            isActive
            ? PortraitFeedChromePolicy.danmakuBand(
                containerSize: bounds.size, aspectRatio: state.videoAspectRatio,
                topSafeInset: topSafeInset, bottomSafeInset: bottomSafeInset,
                bottomBarClearance: bottomBarClearance)
            : nil
        let liftedPictureFrame =
            danmakuBand == nil
            ? nil
            : PortraitFeedChromePolicy.coverFrame(in: bounds.size, aspectRatio: state.videoAspectRatio)
        nativeDanmakuController.setPortraitFeedBand(danmakuBand, pictureFrame: liftedPictureFrame)
        let danmakuTransform = danmakuBand == nil ? pictureTransform : .identity
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        UIView.performWithoutAnimation {
            for view: UIView in [surfaceHostView, playbackTransitionImageView] where view.transform != pictureTransform {
                view.transform = pictureTransform
            }
            if nativeDanmakuController.containerView.transform != danmakuTransform {
                nativeDanmakuController.containerView.transform = danmakuTransform
            }
            if let placeholder = portraitFeedPagingViews?.placeholderImageView {
                if placeholder.transform != .identity { placeholder.transform = .identity }
                placeholder.setNeedsLayout()
            }
        }
        CATransaction.commit()
    }
    private func syncPortraitFeedVideoGeometryBeforeReveal(video: VideoItem?, player: PlayerStateViewModel?) {
        guard !isTornDown, !isContentLoanedToFullscreenStage else { return }
        if let ratio = player?.videoAspectRatio ?? video.flatMap(VideoDetailInitialVideoGeometry.metadataAspectRatio(for:)),
            ratio.isFinite, ratio > 0.1
        {
            setVideoAspectRatio(ratio)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        UIView.performWithoutAnimation {
            applyPortraitFeedVideoLift()
        }
        CATransaction.commit()
    }
    /// Landscape fullscreen borrows the picture layers, which must not carry the portrait player's lift.
    fileprivate func resetPortraitFeedVideoLift() {
        nativeDanmakuController.setPortraitFeedBand(nil, pictureFrame: nil)
        for view: UIView in [surfaceHostView, playbackTransitionImageView, nativeDanmakuController.containerView]
        where view.transform != .identity {
            view.transform = .identity
        }
    }
    fileprivate func tearDownPortraitFeedPaging() {
        resetPortraitFeedPagingOverlayAlpha(animated: false)
        guard let views = portraitFeedPagingViews else { return }
        views.tearDown()
        views.neighborImageView.removeFromSuperview()
        views.placeholderImageView.removeFromSuperview()
        portraitFeedPagingViews = nil
        portraitFeedPagingOffset = 0
        cachedNeighborLift = 0
        cachedNeighborBaseY = 0
        cachedNeighborDirection = nil
        cachedNeighborImage = nil
        isPortraitFeedPagingInteractive = false
    }
    private func restoreNeighborToClipContainerIfNeeded() {
        guard let views = portraitFeedPagingViews else { return }
        if views.neighborImageView.superview !== playerClipContainerView {
            playerClipContainerView.insertSubview(views.neighborImageView, belowSubview: playerContentContainerView)
        }
        views.neighborImageView.transform = .identity
        layoutPortraitFeedNeighbor()
    }
    /// Keeps the incoming cover or parked standby preview layer positioned cleanly for drag or live handoff.
    fileprivate func layoutPortraitFeedNeighbor() {
        guard !isPortraitFeedPagingInteractive, let views = portraitFeedPagingViews, !views.neighborImageView.isHidden
        else { return }
        if views.isLiveStandbyHandoffActive {
            views.neighborImageView.transform = .identity
            views.neighborImageView.frame = playerContentContainerView.bounds
            return
        }
        let baseOffset: CGFloat
        if let direction = views.direction {
            baseOffset = direction == .next ? bounds.height : -bounds.height
        } else if views.hasStandbyPreview {
            // Park inside the visible viewport underneath opaque `playerContentContainerView` so CoreAnimation
            // never culls `AVPlayerLayer` Frame-0 rendering before the swipe gesture begins.
            views.neighborImageView.transform = .identity
            views.neighborImageView.frame = bounds
            return
        } else {
            return
        }
        views.neighborImageView.transform = .identity
        views.neighborImageView.frame = bounds.offsetBy(dx: 0, dy: baseOffset + portraitFeedPagingOffset)
    }
    func portraitFeedUpdateStandbyPreview(for video: VideoItem?, player: AVPlayer?) {
        guard let views = portraitFeedPagingViews, !isTornDown, !isContentLoanedToFullscreenStage else { return }
        views.bindStandbyPreview(for: video, player: player)
        if player != nil, !isPortraitFeedPagingInteractive, !views.isLiveStandbyHandoffActive {
            layoutPortraitFeedNeighbor()
        }
    }
    private func updateCachedNeighborGeometryIfNeeded(
        direction: PortraitFeedDirection?, neighborImageView: PortraitFeedAlignedCoverView
    ) {
        let currentImage = neighborImageView.image
        guard cachedNeighborDirection != direction || cachedNeighborImage !== currentImage else { return }
        cachedNeighborDirection = direction
        cachedNeighborImage = currentImage
        if let direction {
            cachedNeighborBaseY = direction == .next ? bounds.height : -bounds.height
            cachedNeighborLift = 0
        } else {
            cachedNeighborBaseY = 0
            cachedNeighborLift = 0
        }
    }
    private func applyPortraitFeedPagingTransformsFastPath() {
        let targetTy = portraitFeedPagingOffset
        let contentTransform: CGAffineTransform =
            targetTy == 0 ? .identity : CGAffineTransform(translationX: 0, y: targetTy)
        playerContentContainerView.transform = contentTransform
        if !playerFadeCoverView.isHidden {
            playerFadeCoverView.transform = contentTransform
        }
        guard let views = portraitFeedPagingViews, !views.neighborImageView.isHidden else { return }
        let neighborView = views.neighborImageView
        let targetCenter = CGPoint(x: bounds.midX, y: bounds.midY)
        if neighborView.bounds != bounds { neighborView.bounds = bounds }
        if neighborView.center != targetCenter { neighborView.center = targetCenter }
        neighborView.transform = CGAffineTransform(
            translationX: 0, y: cachedNeighborBaseY + targetTy - cachedNeighborLift)
    }
    var portraitFeedPagingContainerHeight: CGFloat { bounds.height }
    func portraitFeedPagingDidBegin(previous: VideoItem?, next: VideoItem?) {
        guard let views = portraitFeedPagingViews, !isTornDown else { return }
        if views.isLiveStandbyHandoffActive {
            views.hidePlaceholder(animated: false)
        }
        isPortraitFeedPagingInteractive = true
        portraitFeedPagingOverlayFadeGeneration &+= 1
        let currentAlpha = CGFloat(
            overlayHostingController.view.layer.presentation()?.opacity ?? Float(portraitFeedPagingOverlayAlpha))
        overlayHostingController.view.layer.removeAnimation(forKey: "opacity")
        portraitFeedPagingInitialOverlayAlpha = isTransitionChromeHidden ? 1 : max(0, min(1, currentAlpha))
        portraitFeedPagingOverlayAlpha = portraitFeedPagingInitialOverlayAlpha
        applyEffectiveOverlayAlpha()
        cachedNeighborDirection = nil
        cachedNeighborImage = nil
        views.prepareImages(for: [next, previous].compactMap { $0 })
    }
    func portraitFeedPagingUpdate(offset: CGFloat, direction: PortraitFeedDirection?, neighbor: VideoItem?) {
        guard let views = portraitFeedPagingViews, !isTornDown, !isContentLoanedToFullscreenStage else { return }
        views.showNeighbor(neighbor, direction: direction)
        updateCachedNeighborGeometryIfNeeded(direction: direction, neighborImageView: views.neighborImageView)
        portraitFeedPagingOffset = offset
        portraitFeedPagingOverlayAlpha = PortraitFeedPagingOverlayFadePolicy.interactiveOverlayAlpha(
            forOffset: offset, initialAlpha: portraitFeedPagingInitialOverlayAlpha)
        applyEffectiveOverlayAlpha()
        applyPortraitFeedPagingTransformsFastPath()
    }
    func portraitFeedPagingFinish(
        direction: PortraitFeedDirection?, neighbor: VideoItem?, velocity: CGFloat,
        completion: @escaping @MainActor () -> Void
    ) {
        guard let views = portraitFeedPagingViews, !isTornDown, !isContentLoanedToFullscreenStage else {
            isPortraitFeedPagingInteractive = false
            portraitFeedPagingOffset = 0
            resetPortraitFeedPagingOverlayAlpha(animated: false)
            completion()
            return
        }
        let committedNeighbor: VideoItem? = direction == nil ? nil : neighbor
        if let direction, let committedNeighbor {
            views.showNeighbor(committedNeighbor, direction: direction)
            updateCachedNeighborGeometryIfNeeded(direction: direction, neighborImageView: views.neighborImageView)
            if portraitFeedPagingOffset == 0 {
                UIView.performWithoutAnimation {
                    self.applyPortraitFeedPagingTransformsFastPath()
                }
            }
        }
        let height = max(bounds.height, 1)
        let targetOffset: CGFloat = committedNeighbor == nil ? 0 : (direction == .next ? -height : height)
        let distance = abs(targetOffset - portraitFeedPagingOffset)
        let reducesMotion = UIAccessibility.isReduceMotionEnabled
        let springVelocity: CGFloat = reducesMotion || distance < 1 ? 0 : min(abs(velocity) / distance, 6)
        portraitFeedPagingOverlayFadeGeneration &+= 1
        UIView.animate(
            withDuration: reducesMotion ? 0.18 : 0.32, delay: 0, usingSpringWithDamping: reducesMotion ? 1 : 0.9,
            initialSpringVelocity: springVelocity, options: [.beginFromCurrentState, .allowUserInteraction]
        ) {
            self.portraitFeedPagingOffset = targetOffset
            self.portraitFeedPagingOverlayAlpha = committedNeighbor == nil ? 1 : 0
            self.applyEffectiveOverlayAlpha()
            self.applyPortraitFeedPagingTransformsFastPath()
        } completion: { _ in
            self.isPortraitFeedPagingInteractive = false
            self.cachedNeighborDirection = nil
            self.cachedNeighborImage = nil
            if let committedNeighbor {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                UIView.performWithoutAnimation {
                    self.nativeDanmakuController.resetForContentSwitch()
                    if let ratio = VideoDetailInitialVideoGeometry.metadataAspectRatio(for: committedNeighbor),
                        ratio.isFinite, ratio > 0.1
                    {
                        self.setVideoAspectRatio(ratio)
                    }
                    if let views = self.portraitFeedPagingViews,
                        views.canBeginLiveStandbyHandoff(for: committedNeighbor)
                    {
                        views.beginLiveStandbyHandoff(for: committedNeighbor)
                        if self.nativeDanmakuController.containerView.superview === self.playerContentContainerView {
                            self.playerContentContainerView.insertSubview(
                                views.neighborImageView, belowSubview: self.nativeDanmakuController.containerView)
                        } else {
                            self.playerContentContainerView.insertSubview(
                                views.neighborImageView, aboveSubview: views.placeholderImageView)
                        }
                        views.neighborImageView.transform = .identity
                        views.neighborImageView.frame = self.playerContentContainerView.bounds
                        self.portraitFeedPagingOffset = 0
                        self.updatePausedHeaderClipLayout()
                        views.neighborImageView.setNeedsLayout()
                        views.neighborImageView.layoutIfNeeded()
                    } else {
                        self.portraitFeedPagingViews?.showPlaceholder(for: committedNeighbor)
                        self.portraitFeedPagingOffset = 0
                        self.updatePausedHeaderClipLayout()
                        self.portraitFeedPagingViews?.hideNeighbor(keepsStandbyPreview: false)
                        self.portraitFeedPagingViews?.neighborImageView.transform = .identity
                        self.layoutPortraitFeedNeighbor()
                    }
                }
                CATransaction.commit()
                completion()
                self.schedulePortraitFeedPagingOverlayReveal()
            } else {
                self.portraitFeedPagingViews?.hideNeighbor(keepsStandbyPreview: true)
                self.portraitFeedPagingViews?.neighborImageView.transform = .identity
                completion()
                UIView.performWithoutAnimation {
                    self.portraitFeedPagingOffset = 0
                    self.layoutPortraitFeedNeighbor()
                    self.updatePausedHeaderClipLayout()
                }
                self.portraitFeedPagingOverlayAlpha = 1
                self.applyEffectiveOverlayAlpha()
            }
        }
    }
    func portraitFeedPagingDidSettle(switchedTo video: VideoItem?) {
        guard let views = portraitFeedPagingViews else { return }
        guard let video, let detailViewModel else {
            if let detailViewModel, !state.playerViewModel.isTerminated {
                nativeDanmakuController.bind(
                    store: detailViewModel.danmakuRenderStore, playerViewModel: state.playerViewModel
                ) { [weak detailViewModel] playbackTime, underLoad in
                    detailViewModel?.updateDanmakuPlaybackTime(playbackTime, underLoad: underLoad)
                }
            }
            if !isPortraitFeedPagingInteractive { schedulePortraitFeedPagingOverlayReveal() }
            views.hidePlaceholder(animated: true)
            return
        }
        if let ratio = VideoDetailInitialVideoGeometry.metadataAspectRatio(for: video),
            ratio.isFinite, ratio > 0.1
        {
            setVideoAspectRatio(ratio)
        }
        views.hidePlaceholderOnFirstFrame(
            of: detailViewModel.$stablePlayerViewModel.eraseToAnyPublisher(),
            expectedBVID: video.bvid,
            onBeforeReveal: { [weak self, weak detailViewModel] player in
                self?.syncPortraitFeedVideoGeometryBeforeReveal(video: detailViewModel?.detail, player: player)
            })
    }
}
