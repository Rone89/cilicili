import AVFoundation
import Combine
import QuartzCore
import SwiftUI
import UIKit

@MainActor final class LiveRoomShellViewController: UIViewController {
    private let viewModel: LiveRoomViewModel
    private let dependencies: AppDependencies
    private let onSystemChromeVisibilityChange: (Bool) -> Void
    private let onOpenAnchorProfile: (VideoOwner) -> Void
    private let onVideoSheetContextChange: (AppVideoSheetContext) -> Void
    private let usesTransparentNavigationBar: Bool
    private var lastPublishedVideoSheetContext: AppVideoSheetContext?
    private let navigationBarTouchPassthrough = PlaybackNavigationBarTouchPassthrough()
    private let playerContainer = UIView()
    private let statusBarBackdropView = UIView()
    private let contentState: LiveRoomShellContentView.State
    private let backdropHost: UIHostingController<LiveRoomVisualBackdrop>
    private let contentHost: UIHostingController<LiveRoomShellContentView>
    private let loadingHost: UIHostingController<LiveRoomShellLoadingOverlay>
    private var rotationRecoveryDisplayLink: CADisplayLink?
    private var deferredLiveRenderReleaseTask: Task<Void, Never>?
    private var pendingRotationPreparation: (() -> Void)?
    private var pendingRotationRecovery: (() -> Void)?
    private var pendingRotationGeneration: Int?
    private var rotationRecoveryNotBefore: TimeInterval?
    private var rotationGeneration = 0
    private var rotationProbeGeneration = 0
    private var isSystemRotationTransitioning = false
    private var transitionTargetSize: CGSize?
    private var lastObservedStatusBarHidden: Bool?
    private var lastRotationSurfaceLayoutSize: CGSize?
    private var isViewActive = false
    private weak var attachedNavigationController: UINavigationController?
    private var configuredContentPopID: ObjectIdentifier?
    private var configuredScrollPanIDs = Set<ObjectIdentifier>()
    private let rotationFrameProbe = VideoRotationFrameProbe()
    private var cancellables = Set<AnyCancellable>()
    private var activePlayerPresentationSizeCancellable: AnyCancellable?
    private var actualVideoAspectRatio: CGFloat?
    private var surfaceVideoAspectRatio: CGFloat = 16.0 / 9.0
    private var initialFullscreenPolicy = LiveRoomInitialFullscreenPolicy()
    private var reportedSystemChromeHidden = false
    private var isPortraitFullscreen = false
    private var isUserLandscapeFullscreen = false
    private var verticalPlayerCollapseDelta: CGFloat = 0
    private var panStartCollapseDelta: CGFloat = 0
    private var needsInitialPortraitStandardAspectCollapse = false
    private lazy var verticalCollapsePanGesture: UIPanGestureRecognizer = {
        let gesture = UIPanGestureRecognizer(target: self, action: #selector(handleVerticalCollapsePan(_:)))
        gesture.delegate = self
        gesture.cancelsTouchesInView = false
        return gesture
    }()
    private lazy var playerSurfaceController: PlayerSurfaceController = {
        PlayerSurfaceController(parentViewController: self, containerView: playerContainer,
            makeHost: { [weak self] playerViewModel in
                guard let self, !self.viewModel.didTransferToSystemMiniPlayer else { return nil }
                return LiveRoomSurfaceHost(
                    playerViewModel: playerViewModel, viewModel: self.viewModel, dependencies: self.dependencies,
                    onRequestFullscreen: { [weak self] _ in self?.requestFullscreen() },
                    onExitFullscreen: { [weak self] _ in self?.requestExitFullscreen() },
                    onOpenAnchorProfile: { [weak self] owner in
                        guard let self else { return }
                        self.setPortraitFullscreen(false)
                        self.setUserLandscapeFullscreen(false)
                        self.onOpenAnchorProfile(owner)
                    })
            }, onActivePlayerChange: { [weak self] playerViewModel in
                self?.observeActivePlayerPresentationSize(playerViewModel)
            })
    }()
    init(viewModel: LiveRoomViewModel, dependencies: AppDependencies, usesTransparentNavigationBar: Bool,
        onSystemChromeVisibilityChange: @escaping (Bool) -> Void, onOpenAnchorProfile: @escaping (VideoOwner) -> Void,
        onVideoSheetContextChange: @escaping (AppVideoSheetContext) -> Void = { _ in }) {
        let contentState = LiveRoomShellContentView.State(
            chatStore: viewModel.liveDanmakuRenderStore, rotationState: viewModel.liveRotationSurfaceAlignmentState)
        self.viewModel = viewModel
        self.dependencies = dependencies
        self.onSystemChromeVisibilityChange = onSystemChromeVisibilityChange
        self.onOpenAnchorProfile = onOpenAnchorProfile
        self.onVideoSheetContextChange = onVideoSheetContextChange
        self.usesTransparentNavigationBar = usesTransparentNavigationBar
        self.contentState = contentState
        self.backdropHost = UIHostingController(rootView: LiveRoomVisualBackdrop())
        self.contentHost = UIHostingController(rootView: LiveRoomShellContentView(
                viewModel: viewModel, state: contentState, onOpenAnchorProfile: onOpenAnchorProfile))
        self.loadingHost = UIHostingController(
            rootView: LiveRoomShellLoadingOverlay(viewModel: viewModel, onOpenAnchorProfile: onOpenAnchorProfile))
        super.init(nibName: nil, bundle: nil)
    }
    @available(*, unavailable) required init?(coder _: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        AppOrientationLock.resolvedSupportedOrientations(for: view.window)
    }
    private var isDuoFoldedCoverDisplay: Bool {
        AdaptiveLayoutPolicy.hidesPlaybackStatusBarOnDuoFoldedCover(
            containerSize: view.bounds.size,
            safeAreaInsets: EdgeInsets(
                top: view.safeAreaInsets.top, leading: view.safeAreaInsets.left, bottom: view.safeAreaInsets.bottom,
                trailing: view.safeAreaInsets.right))
            || AdaptiveLayoutPolicy.hidesPlaybackStatusBarOnDuoFoldedCover(for: view.window)
    }
    override var prefersStatusBarHidden: Bool {
        hidesSystemChrome || isDuoFoldedCoverDisplay || traitCollection.userInterfaceIdiom == .pad
            || AdaptiveLayoutPolicy.isDuoUnfoldedInnerDisplay(
                containerSize: view.bounds.size, userInterfaceIdiom: traitCollection.userInterfaceIdiom)
    }
    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }
    override var preferredStatusBarUpdateAnimation: UIStatusBarAnimation { .fade }
    override var prefersHomeIndicatorAutoHidden: Bool { hidesSystemChrome }
    #if compiler(>=6.4)
        @available(iOS 27.1, *) override var preferredVerticalBarBehavior: UIVerticalBarBehavior {
            if hidesSystemChrome
                || AdaptiveLayoutPolicy.disablesDuoVerticalBar(
                    for: view.window, containerSize: view.bounds.size,
                    userInterfaceIdiom: traitCollection.userInterfaceIdiom,
                    barAxis: dependencies.libraryStore.duoBarAxis)
            {
                return .disabled
            }
            return .automatic
        }
    #endif
    private func requestVerticalBarConfigurationUpdateIfSupported() {
        #if compiler(>=6.4)
            if #available(iOS 27.1, *) { setNeedsUpdateOfVerticalBarConfiguration() }
        #endif
    }
    override func viewDidLoad() {
        super.viewDidLoad()
        applyAppearanceMode(dependencies.libraryStore.appearanceMode)
        view.backgroundColor = .systemGroupedBackground
        view.addGestureRecognizer(verticalCollapsePanGesture)
        playerContainer.backgroundColor = .black
        statusBarBackdropView.backgroundColor = .black
        statusBarBackdropView.isUserInteractionEnabled = false
        statusBarBackdropView.accessibilityElementsHidden = true
        backdropHost.view.backgroundColor = .systemGroupedBackground
        backdropHost.view.isOpaque = true
        backdropHost.view.isUserInteractionEnabled = false
        contentHost.view.backgroundColor = .clear
        loadingHost.view.backgroundColor = .clear
        loadingHost.view.isOpaque = false
        if #available(iOS 16.4, *) {
            backdropHost.safeAreaRegions = []
            contentHost.safeAreaRegions = []
            loadingHost.safeAreaRegions = []
        }
        mountChildHost(backdropHost, in: view)
        view.addSubview(statusBarBackdropView)
        mountChildHost(contentHost, in: view)
        view.addSubview(playerContainer)
        mountChildHost(loadingHost, in: playerContainer)
        viewModel.$playerViewModel.receive(on: RunLoop.main).sink { [weak self] playerViewModel in
            self?.loadingHost.view.isUserInteractionEnabled = playerViewModel == nil
        }.store(in: &cancellables)
        dependencies.libraryStore.$appearanceMode.removeDuplicates().receive(on: RunLoop.main).sink {
            [weak self] mode in self?.applyAppearanceMode(mode)
        }.store(in: &cancellables)
        dependencies.libraryStore.$duoBarAxis.receive(on: RunLoop.main).sink { [weak self] _ in
            guard let self else { return }
            self.setNeedsStatusBarAppearanceUpdate()
            self.requestVerticalBarConfigurationUpdateIfSupported()
        }.store(in: &cancellables)
        dependencies.libraryStore.$liveRoomPortraitDefaultStandardAspectEnabled
            .removeDuplicates()
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] isEnabled in
                self?.handlePortraitDefaultStandardAspectPreferenceChange(isEnabled)
            }.store(in: &cancellables)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (vc: LiveRoomShellViewController, _) in
            vc.updatePlaybackSystemChrome()
        }
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitHorizontalSizeClass.self]) {
            (vc: LiveRoomShellViewController, _) in
            vc.view.setNeedsLayout()
        }
        bindPlayerSurface()
    }
    private func mountChildHost(_ child: UIViewController, in container: UIView) {
        addChild(child)
        container.addSubview(child.view)
        child.didMove(toParent: self)
    }
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        updatePlaybackSystemChrome()
        requestVerticalBarConfigurationUpdateIfSupported()
    }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        isViewActive = true
        updatePlaybackSystemChrome()
        updateOrientationLock()
        enterInitialPortraitFullscreenIfNeeded()
        restoreSystemBackGestures()
        restoreSystemBackGesturesSoon()
        if usesTransparentNavigationBar { navigationBarTouchPassthrough.begin(in: navigationController) }
    }
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        restoreNavigationBarInteraction()
        rotationFrameProbe.cancel()
        teardownActivePresentationState()
    }
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        teardownActivePresentationState()
    }
    private func teardownActivePresentationState() {
        isViewActive = false
        VideoFullscreenOrientationLease.shared.setOrientationLocked(false, in: view.window?.windowScene)
        cancelPendingRotationRecovery()
        cancelActiveRotationPresentationIfNeeded()
        resumeDeferredLiveRenderUpdates()
        playerSurfaceController.cancelRotationChromePrewarm()
        AppOrientationLock.restorePortrait(in: view.window?.windowScene)
    }
    func restoreNavigationBarInteraction() { navigationBarTouchPassthrough.end() }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if isSystemRotationTransitioning { applyRotationSurfaceLayout() } else { applyLayout() }
        restoreSystemBackGestures()
    }
    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        guard !isSystemRotationTransitioning else { return }
        let currentHidden = prefersStatusBarHidden
        if lastObservedStatusBarHidden != currentHidden {
            lastObservedStatusBarHidden = currentHidden
            setNeedsStatusBarAppearanceUpdate()
        }
    }
    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        let toLandscape = size.width > size.height
        if !toLandscape { isUserLandscapeFullscreen = false }
        let targetAdaptiveMode = resolvedAdaptiveMode(forBoundsSize: size)
        let targetUsesFullscreenLayout = targetAdaptiveMode == .fullscreen
        let targetUsesLandscapeFullscreen = targetUsesFullscreenLayout && !isPortraitFullscreen
        let wasStatusBarHidden = prefersStatusBarHidden
        transitionTargetSize = size
        let statusBarChanged = prefersStatusBarHidden != wasStatusBarHidden
        lastObservedStatusBarHidden = prefersStatusBarHidden
        rotationGeneration &+= 1
        let generation = rotationGeneration
        cancelPendingRotationRecovery()
        cancelDeferredLiveRenderRelease()
        playerSurfaceController.cancelRotationChromePrewarm()
        lastRotationSurfaceLayoutSize = nil
        startRotationFrameProbe(toLandscape: toLandscape, coordinator: coordinator)
        PlaybackDetailPerformanceMonitor.shared.mark(.fullscreenTransitionStarted, context: performanceContext,
            detail: "to=\(toLandscape ? "landscape" : "portrait")")
        let rotationPolicy = LiveRotationSurfaceStabilityPolicy()
        contentHost.view.isHidden =
            targetUsesFullscreenLayout
            || rotationPolicy.hidesContentHost(duringTransitionToLandscape: targetUsesLandscapeFullscreen)
        contentHost.view.isUserInteractionEnabled =
            !targetUsesFullscreenLayout
            && rotationPolicy.allowsContentHostInteraction(duringTransitionToLandscape: targetUsesLandscapeFullscreen)
        isSystemRotationTransitioning = true
        playerSurfaceController.requestPlaybackControlsHideForRotation()
        reportSystemChromeHiddenIfNeeded()
        contentState.setChatUpdatesDeferred(true)
        viewModel.liveDanmakuRenderStore.setRenderedUpdatesDeferred(true)
        setBareSurfaceTransitionActive(true, retainsChromeTree: rotationPolicy.retainsChromeTree())
        playerSurfaceController.setLandscape(targetUsesLandscapeFullscreen)
        playerSurfaceController.setPortraitFullscreen(isPortraitFullscreen)
        rotationFrameProbe.mark("旋转开始：目标方向控件已预热")
        coordinator.animate(alongsideTransition: { [weak self] _ in
                guard let self else { return }
                self.rotationFrameProbe.mark("系统动画布局开始")
                self.applyRotationSurfaceLayout(forBoundsSize: size)
                self.playerContainer.layoutIfNeeded()
                self.refreshSurfaceLayoutImmediately()
                if statusBarChanged { self.setNeedsStatusBarAppearanceUpdate() }
                self.setNeedsUpdateOfHomeIndicatorAutoHidden()
                self.requestVerticalBarConfigurationUpdateIfSupported()
                self.rotationFrameProbe.mark("系统动画布局完成")
            }, completion: { [weak self] context in
                guard let self, self.rotationGeneration == generation else { return }
                if context.isCancelled {
                    self.transitionTargetSize = nil
                    self.isSystemRotationTransitioning = false
                    self.lastRotationSurfaceLayoutSize = nil
                    let usesFullscreen = self.isLiveFullscreenActive
                    self.contentHost.view.isHidden = usesFullscreen
                    self.contentHost.view.isUserInteractionEnabled = !usesFullscreen
                    self.setBareSurfaceTransitionActive(false)
                    self.resumeDeferredLiveRenderUpdates()
                    self.updatePlaybackSystemChrome()
                    return
                }
                self.finishSystemRotation(toLandscape: toLandscape, generation: generation)
            })
    }
    private var swiftUIHorizontalSizeClass: UserInterfaceSizeClass? {
        switch traitCollection.horizontalSizeClass {
        case .compact: .compact
        case .regular: .regular
        default: nil
        }
    }
    private var isLandscape: Bool { view.bounds.width > view.bounds.height }
    private func resolvedAdaptiveMode(forBoundsSize size: CGSize) -> VideoDetailAdaptiveMode {
        LiveRoomVideoDetailLayoutPolicy.adaptiveMode(
            containerSize: size,
            horizontalSizeClass: swiftUIHorizontalSizeClass,
            isUserLandscapeFullscreen: isUserLandscapeFullscreen,
            isPortraitFullscreen: isPortraitFullscreen,
            videoAspectRatio: actualVideoAspectRatio
        )
    }
    private var currentAdaptiveMode: VideoDetailAdaptiveMode {
        resolvedAdaptiveMode(forBoundsSize: transitionTargetSize ?? view.bounds.size)
    }
    private var usesLandscapeLiveFullscreen: Bool {
        currentAdaptiveMode == .fullscreen && !isPortraitFullscreen
    }
    private var isLiveFullscreenActive: Bool { currentAdaptiveMode == .fullscreen }
    private var hidesSystemChrome: Bool { isLiveFullscreenActive }
    private var isPortraitLiveVideo: Bool {
        LiveRoomVideoDetailLayoutPolicy.supportsPortraitFullscreen(videoAspectRatio: actualVideoAspectRatio)
    }
    private func usesWideSplitHost(forBoundsSize size: CGSize) -> Bool {
        AdaptiveLayoutPolicy.videoDetailMode(
            containerSize: size,
            horizontalSizeClass: swiftUIHorizontalSizeClass,
            isFullscreenActive: false,
            adaptiveEnabled: true
        ) == .twoColumnSplit
    }
    private var performanceContext: PlaybackDetailPerformanceContext {
        .live(roomID: viewModel.roomID, title: viewModel.title)
    }
    private func updateOrientationLock() {
        guard isViewActive else { return }
        let scene = view.window?.windowScene
        let supportsWideMultitask =
            traitCollection.userInterfaceIdiom == .pad
            || AdaptiveLayoutPolicy.isDuoUnfoldedInnerDisplay(
                containerSize: view.bounds.size,
                userInterfaceIdiom: traitCollection.userInterfaceIdiom
            )
            || usesWideSplitHost(forBoundsSize: view.bounds.size)
        if isPortraitLiveVideo, !supportsWideMultitask {
            AppOrientationLock.update(to: .portrait, in: scene)
            if isLandscape { AppOrientationLock.requestGeometryUpdate(to: .portrait, in: scene) }
        } else { AppOrientationLock.update(to: .allButUpsideDown, in: scene) }
    }
    private func reportSystemChromeHiddenIfNeeded() {
        let isHidden = hidesSystemChrome
        if reportedSystemChromeHidden != isHidden {
            reportedSystemChromeHidden = isHidden
            onSystemChromeVisibilityChange(isHidden)
        }
    }
    private func updatePlaybackSystemChrome() {
        let currentHidden = prefersStatusBarHidden
        if lastObservedStatusBarHidden != currentHidden {
            lastObservedStatusBarHidden = currentHidden
            setNeedsStatusBarAppearanceUpdate()
        }
        setNeedsUpdateOfHomeIndicatorAutoHidden()
        requestVerticalBarConfigurationUpdateIfSupported()
        reportSystemChromeHiddenIfNeeded()
    }
    private func applyAppearanceMode(_ mode: AppAppearanceMode) {
        let style: UIUserInterfaceStyle = switch mode {
            case .system: .unspecified
            case .light: .light
            case .dark: .dark
            }
        guard overrideUserInterfaceStyle != style else { return }
        overrideUserInterfaceStyle = style
        backdropHost.overrideUserInterfaceStyle = style
        contentHost.overrideUserInterfaceStyle = style
        loadingHost.overrideUserInterfaceStyle = style
        setNeedsStatusBarAppearanceUpdate()
    }
    private func observeActivePlayerPresentationSize(_ playerViewModel: PlayerStateViewModel?) {
        activePlayerPresentationSizeCancellable = nil
        applyLiveVideoPresentationSize(.zero)
        guard let playerViewModel else { return }
        activePlayerPresentationSizeCancellable = playerViewModel.$videoPresentationSize.receive(on: RunLoop.main).sink
        { [weak self] size in self?.applyLiveVideoPresentationSize(size) }
    }
    private func applyLiveVideoPresentationSize(_ size: CGSize) {
        guard size.width > 0, size.height > 0 else {
            if isPortraitFullscreen, viewModel.playerViewModel != nil { return }
            actualVideoAspectRatio = nil
            needsInitialPortraitStandardAspectCollapse = false
            verticalPlayerCollapseDelta = 0
            viewModel.liveRotationSurfaceAlignmentState.updatePresentationSize(.zero)
            surfaceVideoAspectRatio = 16.0 / 9.0
            if isPortraitFullscreen { setPortraitFullscreen(false) }
            updateOrientationLock()
            if isViewLoaded { refreshLivePresentationLayout() }
            return }
        let nextAspectRatio = size.width / size.height
        guard nextAspectRatio.isFinite, nextAspectRatio > 0.1 else { return }
        let wasPortrait = actualVideoAspectRatio.map {
            $0 < LiveRoomVideoDetailLayoutPolicy.portraitAspectRatioThreshold
        } ?? false
        let isNowPortrait = nextAspectRatio < LiveRoomVideoDetailLayoutPolicy.portraitAspectRatioThreshold
        actualVideoAspectRatio = nextAspectRatio
        viewModel.liveRotationSurfaceAlignmentState.updatePresentationSize(size)
        surfaceVideoAspectRatio = nextAspectRatio
        if isNowPortrait, !wasPortrait {
            needsInitialPortraitStandardAspectCollapse =
                dependencies.libraryStore.liveRoomPortraitDefaultStandardAspectEnabled
            if !needsInitialPortraitStandardAspectCollapse { verticalPlayerCollapseDelta = 0 }
        } else if !isNowPortrait {
            needsInitialPortraitStandardAspectCollapse = false
            verticalPlayerCollapseDelta = 0
        }
        if isPortraitFullscreen, !isPortraitLiveVideo { setPortraitFullscreen(false) }
        updateOrientationLock()
        guard isViewLoaded else { return }
        refreshLivePresentationLayout()
        enterInitialPortraitFullscreenIfNeeded()
    }
    private func handlePortraitDefaultStandardAspectPreferenceChange(_ isEnabled: Bool) {
        guard isPortraitLiveVideo else {
            needsInitialPortraitStandardAspectCollapse = false
            return
        }
        if !isEnabled {
            needsInitialPortraitStandardAspectCollapse = false
            return
        }
        guard isViewLoaded else {
            needsInitialPortraitStandardAspectCollapse = true
            return
        }
        if currentAdaptiveMode == .compactStacked, verticalPlayerCollapseDelta <= 0.5 {
            needsInitialPortraitStandardAspectCollapse = true
            applyLayout()
        } else if currentAdaptiveMode != .compactStacked {
            needsInitialPortraitStandardAspectCollapse = true
        }
    }
    private func enterInitialPortraitFullscreenIfNeeded() {
        guard isViewActive, !isSystemRotationTransitioning,
            initialFullscreenPolicy.shouldEnterPortraitFullscreen(videoAspectRatio: actualVideoAspectRatio)
        else { return }
        setPortraitFullscreen(true)
    }
    private func refreshLivePresentationLayout() {
        applyLayout()
        updatePlaybackSystemChrome()
    }
    #if DEBUG
    func setVideoAspectRatioForTesting(_ aspectRatio: CGFloat) {
        actualVideoAspectRatio = aspectRatio
        surfaceVideoAspectRatio = aspectRatio
    }
    #endif
    private func applyLayout(forBoundsSize size: CGSize? = nil, publishesContentLayout: Bool = true) {
        let bounds = CGRect(origin: .zero, size: size ?? view.bounds.size)
        let safeAreaInsets = view.playbackSafeAreaInsets(underTransparentNavigationBar: usesTransparentNavigationBar)
        let safeAreaTop = isDuoFoldedCoverDisplay ? 0 : min(max(safeAreaInsets.top, 0), bounds.height)
        let safeAreaBottom = min(max(safeAreaInsets.bottom, 0), bounds.height)
        let adaptiveMode = resolvedAdaptiveMode(forBoundsSize: bounds.size)
        let usesFullscreenLayout = adaptiveMode == .fullscreen
        let usesLandscapeChrome = usesFullscreenLayout && !isPortraitFullscreen
        backdropHost.view.frame = bounds
        var splitPlayerColumnWidth: CGFloat = 0
        var splitContentColumnWidth: CGFloat = 0
        if usesFullscreenLayout {
            statusBarBackdropView.frame = CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: safeAreaTop)
            statusBarBackdropView.isHidden = true
            contentHost.view.frame = bounds
            playerContainer.frame = bounds
        } else if adaptiveMode == .twoColumnSplit {
            let split = AdaptiveLayoutPolicy.videoDetailSplitColumnWidths(totalWidth: bounds.width)
            splitPlayerColumnWidth = split.playerColumnWidth
            splitContentColumnWidth = split.contentColumnWidth
            let playerHeight = LiveRoomVideoDetailLayoutPolicy.splitPlayerHeight(
                playerColumnWidth: split.playerColumnWidth,
                containerHeight: bounds.height,
                safeAreaTop: safeAreaTop
            )
            statusBarBackdropView.frame = CGRect(
                x: bounds.minX, y: bounds.minY, width: split.playerColumnWidth, height: safeAreaTop)
            statusBarBackdropView.isHidden = isDuoFoldedCoverDisplay || safeAreaTop <= 0.5
            contentHost.view.frame = bounds
            playerContainer.frame = CGRect(
                x: bounds.minX, y: bounds.minY + safeAreaTop, width: split.playerColumnWidth, height: playerHeight)
        } else {
            statusBarBackdropView.frame = CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: safeAreaTop)
            statusBarBackdropView.isHidden = isDuoFoldedCoverDisplay || safeAreaTop <= 0.5
            contentHost.view.frame = bounds
            playerContainer.frame = liveRoomPlayerFrame(
                in: bounds, safeAreaTop: safeAreaTop, safeAreaBottom: safeAreaBottom)
        }
        if publishesContentLayout {
            let effectiveContentBounds = contentHost.view.frame.size
            let trailingChromeClearance: CGFloat =
                (!usesFullscreenLayout
                    && AdaptiveLayoutPolicy.usesVerticalTrailingChromeRail(
                        containerSize: bounds.size,
                        safeAreaInsets: EdgeInsets(
                            top: safeAreaTop, leading: safeAreaInsets.left, bottom: safeAreaBottom,
                            trailing: safeAreaInsets.right)))
                ? max(safeAreaInsets.right, 0) : 0
            contentState.update(
                layoutWidth: effectiveContentBounds.width,
                layoutHeight: effectiveContentBounds.height,
                topSafeAreaInset: usesFullscreenLayout ? 0 : safeAreaTop,
                bottomSafeAreaInset: usesFullscreenLayout ? 0 : safeAreaBottom,
                trailingChromeClearance: trailingChromeClearance,
                playerHeight: !usesFullscreenLayout ? playerContainer.bounds.height : 0,
                adaptiveMode: adaptiveMode,
                playerColumnWidth: splitPlayerColumnWidth,
                contentColumnWidth: splitContentColumnWidth
            )
            let nextSheetContext = AppVideoSheetContext(
                adaptiveMode: adaptiveMode,
                horizontalSizeClassIsRegular: traitCollection.horizontalSizeClass == .regular,
                usesDuoFoldedHorizontalBounds: false,
                usesFullscreenLayout: usesFullscreenLayout,
                containerWidth: bounds.width,
                containerHeight: bounds.height,
                playerBottomY: usesFullscreenLayout ? 0 : playerContainer.frame.maxY,
                playerCenterX: usesFullscreenLayout ? bounds.midX : playerContainer.frame.midX,
                videoAspectRatio: actualVideoAspectRatio ?? surfaceVideoAspectRatio,
                splitCommentsWidth: adaptiveMode == .twoColumnSplit ? splitContentColumnWidth : 0,
                splitPlayerColumnWidth: adaptiveMode == .twoColumnSplit ? splitPlayerColumnWidth : 0,
                bottomSafeAreaInset: safeAreaBottom,
                isDuoDisplay: AdaptiveLayoutPolicy.isDuoDisplay(
                    containerSize: bounds.size,
                    userInterfaceIdiom: traitCollection.userInterfaceIdiom
                )
            )
            contentState.updateVideoSheetContext(nextSheetContext)
            if lastPublishedVideoSheetContext != nextSheetContext {
                lastPublishedVideoSheetContext = nextSheetContext
                DispatchQueue.main.async { [weak self] in
                    self?.onVideoSheetContextChange(nextSheetContext)
                }
            }
        }
        loadingHost.view.frame = playerContainer.bounds
        updateSurfaceLayout(usesLandscapeChrome: usesLandscapeChrome)
        if !isSystemRotationTransitioning {
            contentHost.view.isHidden = usesFullscreenLayout
            contentHost.view.isUserInteractionEnabled = !usesFullscreenLayout
        }
    }
    private func applyRotationSurfaceLayout(forBoundsSize size: CGSize? = nil) {
        let resolvedSize = size ?? view.bounds.size
        guard lastRotationSurfaceLayoutSize != resolvedSize else { return }
        lastRotationSurfaceLayoutSize = resolvedSize
        applyLayout(forBoundsSize: resolvedSize, publishesContentLayout: false)
    }
    private func collapsedPlayerMetrics(in bounds: CGRect, safeTop: CGFloat, safeBottom: CGFloat) -> (
        minimumHeight: CGFloat, expandedHeight: CGFloat, maxCollapse: CGFloat) {
        let aspectRatio = actualVideoAspectRatio ?? (16.0 / 9.0)
        let minimumHeight = VideoDetailShellLayout.minimumPlayerHeight(
            forWidth: bounds.width, isPlaybackActive: true, videoAspectRatio: aspectRatio)
        let rawExpanded = VideoDetailShellLayout.expandedPlayerHeight(bounds: bounds.size,
            videoAspectRatio: aspectRatio)
        let maxAllowedHeight = max(minimumHeight, bounds.height - safeTop - safeBottom - 160)
        let expandedHeight = min(max(rawExpanded, minimumHeight), maxAllowedHeight)
        return (minimumHeight, expandedHeight, max(expandedHeight - minimumHeight, 0))
    }
    private func liveRoomPlayerFrame(in bounds: CGRect, safeAreaTop: CGFloat, safeAreaBottom: CGFloat) -> CGRect {
        let metrics = collapsedPlayerMetrics(in: bounds, safeTop: safeAreaTop, safeBottom: safeAreaBottom)
        if needsInitialPortraitStandardAspectCollapse {
            let initialDelta = LiveRoomPortraitCollapsePolicy.initialCollapseDelta(
                adaptiveMode: .compactStacked,
                videoAspectRatio: actualVideoAspectRatio,
                maxCollapse: metrics.maxCollapse,
                defaultStandardAspectEnabled: dependencies.libraryStore.liveRoomPortraitDefaultStandardAspectEnabled
            )
            if initialDelta > 0.5 {
                verticalPlayerCollapseDelta = initialDelta
                needsInitialPortraitStandardAspectCollapse = false
            } else if !dependencies.libraryStore.liveRoomPortraitDefaultStandardAspectEnabled || !isPortraitLiveVideo {
                needsInitialPortraitStandardAspectCollapse = false
            }
        }
        verticalPlayerCollapseDelta = min(max(verticalPlayerCollapseDelta, 0), metrics.maxCollapse)
        let height = max(metrics.minimumHeight, metrics.expandedHeight - verticalPlayerCollapseDelta)
        return CGRect(x: bounds.minX, y: bounds.minY + safeAreaTop, width: bounds.width, height: height)
    }
    @objc private func handleVerticalCollapsePan(_ gesture: UIPanGestureRecognizer) {
        guard currentAdaptiveMode == .compactStacked else { return }
        let metrics = collapsedPlayerMetrics(
            in: view.bounds, safeTop: isDuoFoldedCoverDisplay ? 0 : view.safeAreaInsets.top,
            safeBottom: view.safeAreaInsets.bottom)
        guard metrics.maxCollapse > 1 else { return }
        let translationY = gesture.translation(in: view).y
        let velocityY = gesture.velocity(in: view).y
        switch gesture.state {
        case .began:
            needsInitialPortraitStandardAspectCollapse = false
            panStartCollapseDelta = verticalPlayerCollapseDelta
        case .changed:
            verticalPlayerCollapseDelta = min(max(panStartCollapseDelta - translationY, 0), metrics.maxCollapse)
            applyLayout(forBoundsSize: view.bounds.size, publishesContentLayout: true)
            contentHost.view.layoutIfNeeded()
        case .ended, .cancelled:
            let shouldCollapse =
                abs(velocityY) > 250 ? velocityY < 0 : verticalPlayerCollapseDelta >= metrics.maxCollapse * 0.5
            let targetDelta = shouldCollapse ? metrics.maxCollapse : 0
            let applySnap = {
                self.verticalPlayerCollapseDelta = targetDelta
                self.applyLayout(forBoundsSize: self.view.bounds.size, publishesContentLayout: true)
                self.view.layoutIfNeeded()
            }
            if UIAccessibility.isReduceMotionEnabled {
                applySnap()
            } else {
                UIView.animate(withDuration: 0.24, delay: 0, options: [.curveEaseOut, .allowUserInteraction], animations: applySnap)
            }
        default: break
        }
    }
    private func bindPlayerSurface() {
        viewModel.onPrepareSurfaceForMiniPlayerTransfer = { [weak self] in self?.prepareForSystemMiniPlayerTransfer() }
        guard !viewModel.didTransferToSystemMiniPlayer else {
            playerSurfaceController.tearDownAndReleaseHost(lockForTransfer: true)
            return }
        playerSurfaceController.bind(to: viewModel.playbackSession,
            layout: currentSurfaceLayout(usesLandscapeChrome: usesLandscapeLiveFullscreen))
    }
    func prepareForSystemMiniPlayerTransfer() {
        activePlayerPresentationSizeCancellable = nil
        if let snapshot = viewModel.playerViewModel?.makePlaybackTransitionSnapshot() {
            let freezeView = UIImageView(image: snapshot.image)
            freezeView.contentMode = .scaleAspectFit
            freezeView.backgroundColor = .black
            freezeView.clipsToBounds = true
            freezeView.frame = playerContainer.bounds
            freezeView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            playerContainer.addSubview(freezeView)
        }
        playerSurfaceController.tearDownAndReleaseHost(lockForTransfer: true)
    }
    func dismantleSurfaceHostIfNeeded() {
        playerSurfaceController.tearDownAndReleaseHost(lockForTransfer: viewModel.didTransferToSystemMiniPlayer)
    }
    private func currentSurfaceLayout(usesLandscapeChrome: Bool) -> PlayerSurfaceLayout {
        PlayerSurfaceLayout(
            frame: playerContainer.bounds, videoAspectRatio: surfaceVideoAspectRatio,
            videoGravity: viewModel.playerViewModel?.videoAspectMode.videoGravity ?? .resizeAspect,
            usesLandscapeChrome: usesLandscapeChrome, usesPortraitFullscreen: isPortraitFullscreen,
            isTransitioning: isSystemRotationTransitioning)
    }
    private func updateSurfaceLayout(usesLandscapeChrome: Bool) {
        playerSurfaceController.updateLayout(currentSurfaceLayout(usesLandscapeChrome: usesLandscapeChrome))
    }
    private func setBareSurfaceTransitionActive(_ active: Bool, retainsChromeTree: Bool = false) {
        playerSurfaceController.setBareSurfaceTransitionActive(active, retainsChromeTree: active && retainsChromeTree)
    }
    private func refreshSurfaceLayoutImmediately() { playerSurfaceController.refreshLayoutImmediately() }
    private func requestFullscreen() {
        if currentAdaptiveMode == .twoColumnSplit {
            if isPortraitLiveVideo {
                setPortraitFullscreen(true)
            } else {
                setUserLandscapeFullscreen(true)
            }
            return
        }
        switch LiveRoomVideoDetailLayoutPolicy.fullscreenMode(videoAspectRatio: actualVideoAspectRatio) {
        case .portrait: setPortraitFullscreen(true)
        case .landscape:
            playerSurfaceController.requestPlaybackControlsHideForRotation()
            let scene = view.window?.windowScene
            let target = VideoDetailRotationPolicy().preferredLandscapeInterfaceOrientation(
                currentInterfaceOrientation: scene?.effectiveGeometry.interfaceOrientation,
                deviceOrientation: UIDevice.current.orientation)
            AppOrientationLock.update(to: .allButUpsideDown, in: scene)
            AppOrientationLock.requestGeometryUpdate(to: target, in: scene)
        case .unavailable: return
        }
    }
    private func requestExitFullscreen() {
        if isPortraitFullscreen {
            setPortraitFullscreen(false)
        } else if isUserLandscapeFullscreen {
            setUserLandscapeFullscreen(false)
        } else if usesLandscapeLiveFullscreen {
            playerSurfaceController.requestPlaybackControlsHideForRotation()
            let scene = view.window?.windowScene
            AppOrientationLock.update(to: .allButUpsideDown, in: scene)
            AppOrientationLock.requestGeometryUpdate(to: .portrait, in: scene)
        }
    }
    private func setUserLandscapeFullscreen(_ active: Bool) {
        guard isUserLandscapeFullscreen != active else { return }
        playerSurfaceController.requestPlaybackControlsHideForRotation()
        isUserLandscapeFullscreen = active
        playerSurfaceController.setLandscape(usesLandscapeLiveFullscreen)
        reportSystemChromeHiddenIfNeeded()
        let currentHidden = prefersStatusBarHidden
        let statusBarChanged = lastObservedStatusBarHidden != currentHidden
        lastObservedStatusBarHidden = currentHidden
        let applyTransition = {
            self.applyLayout()
            self.view.layoutIfNeeded()
            if statusBarChanged { self.setNeedsStatusBarAppearanceUpdate() }
            self.setNeedsUpdateOfHomeIndicatorAutoHidden()
            self.requestVerticalBarConfigurationUpdateIfSupported()
        }
        if UIAccessibility.isReduceMotionEnabled {
            applyTransition()
        } else {
            UIView.animate(
                withDuration: PlaybackDetailRotationTiming.portraitFullscreenDuration,
                delay: 0,
                options: [.curveEaseInOut],
                animations: applyTransition
            )
        }
    }
    private func setPortraitFullscreen(_ active: Bool) {
        guard isPortraitFullscreen != active, !active || isPortraitLiveVideo else { return }
        playerSurfaceController.requestPlaybackControlsHideForRotation()
        isPortraitFullscreen = active
        playerSurfaceController.setPortraitFullscreen(active)
        reportSystemChromeHiddenIfNeeded()
        let currentHidden = prefersStatusBarHidden
        let statusBarChanged = lastObservedStatusBarHidden != currentHidden
        lastObservedStatusBarHidden = currentHidden
        UIView.animate(
            withDuration: PlaybackDetailRotationTiming.portraitFullscreenDuration, delay: 0, options: [.curveEaseInOut]
        ) {
            self.applyLayout()
            if statusBarChanged { self.setNeedsStatusBarAppearanceUpdate() }
            self.setNeedsUpdateOfHomeIndicatorAutoHidden()
            self.requestVerticalBarConfigurationUpdateIfSupported()
        }
    }
    private func startRotationFrameProbe(toLandscape: Bool, coordinator: UIViewControllerTransitionCoordinator) {
        guard dependencies.libraryStore.videoRotationFrameReportOverlayEnabled, viewModel.roomID > 0 else { return }
        rotationProbeGeneration &+= 1
        let durationMs = Int((coordinator.transitionDuration * 1000).rounded())
        rotationFrameProbe.start(metricsID: "live-\(viewModel.roomID)", title: viewModel.title, mode: "liveDetailShell",
            generation: rotationProbeGeneration, toLandscape: toLandscape, coordinatorSummary:
                "coordinatorDuration=\(durationMs)ms animated=\(coordinator.isAnimated) interactive=\(coordinator.isInteractive) completionRecovery=retainedChromeStagedDisplayFrames",
            maximumFrameRate: view.window?.windowScene?.screen.maximumFramesPerSecond ?? 60)
    }
    private func finishSystemRotation(toLandscape: Bool, generation: Int) {
        rotationFrameProbe.mark("系统完成：保持视频层与已挂载控件树")
        transitionTargetSize = nil
        let targetAdaptiveMode = resolvedAdaptiveMode(forBoundsSize: view.bounds.size)
        let targetUsesFullscreenLayout = targetAdaptiveMode == .fullscreen
        let targetUsesLandscapeFullscreen = targetUsesFullscreenLayout && !isPortraitFullscreen
        contentHost.view.isHidden = true
        contentHost.view.isUserInteractionEnabled = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        lastRotationSurfaceLayoutSize = nil
        applyLayout()
        CATransaction.commit()
        rotationFrameProbe.mark("视频层几何已提交，等待下一帧")
        scheduleRotationRecovery(generation: generation, preparation: { [weak self] in
                guard let self, self.rotationGeneration == generation else { return }
                self.rotationFrameProbe.mark("第一帧：预热已挂载控件状态")
                self.playerSurfaceController.setLandscape(targetUsesLandscapeFullscreen)
                self.playerSurfaceController.setPortraitFullscreen(self.isPortraitFullscreen)
                self.rotationFrameProbe.mark("第一帧：控件方向已就绪")
            }, recovery: { [weak self] in
                guard let self, self.rotationGeneration == generation else { return }
                self.rotationFrameProbe.mark("第二帧：恢复内容开始")
                self.isSystemRotationTransitioning = false
                self.updateSurfaceLayout(usesLandscapeChrome: targetUsesLandscapeFullscreen)
                self.contentHost.view.isHidden = targetUsesFullscreenLayout
                self.contentHost.view.isUserInteractionEnabled = !targetUsesFullscreenLayout
                self.updatePlaybackSystemChrome()
                self.enterInitialPortraitFullscreenIfNeeded()
                self.rotationFrameProbe.mark("第二帧：内容已恢复")
                self.setBareSurfaceTransitionActive(false)
                self.contentState.setChatUpdatesDeferred(false)
                self.scheduleDeferredLiveRenderRelease(generation: generation)
                self.rotationFrameProbe.mark("第二帧：叠层和手势已恢复，弹幕待下一帧合并")
                PlaybackDetailPerformanceMonitor.shared.mark(.fullscreenLayoutUpdated, context: self.performanceContext,
                    detail: "landscape=\(toLandscape) strategy=retainedChromeStagedDisplayFrames")
                self.rotationFrameProbe.finish(
                    reason: "系统旋转完成 landscape=\(toLandscape) strategy=retainedChromeStagedDisplayFrames")
            })
    }
    private func scheduleRotationRecovery(
        generation: Int, preparation: @escaping () -> Void, recovery: @escaping () -> Void) {
        cancelPendingRotationRecovery()
        pendingRotationPreparation = preparation
        pendingRotationRecovery = recovery
        pendingRotationGeneration = generation
        rotationRecoveryNotBefore = CACurrentMediaTime() + PlaybackDetailRotationTiming.recoverySettleDelay
        let displayLink = CADisplayLink(target: self, selector: #selector(runPendingRotationRecovery(_:)))
        if #available(iOS 15.0, *) {
            let maxFPS = Float(max(view.window?.windowScene?.screen.maximumFramesPerSecond ?? 60, 60))
            displayLink.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: maxFPS, preferred: maxFPS)
        }
        displayLink.add(to: .main, forMode: .common)
        rotationRecoveryDisplayLink = displayLink
    }
    @objc private func runPendingRotationRecovery(_ displayLink: CADisplayLink) {
        guard rotationRecoveryDisplayLink === displayLink, let generation = pendingRotationGeneration,
            let recovery = pendingRotationRecovery else { return }
        guard generation == rotationGeneration else {
            cancelPendingRotationRecovery()
            return }
        if let notBefore = rotationRecoveryNotBefore, CACurrentMediaTime() < notBefore { return }
        rotationRecoveryNotBefore = nil
        if let preparation = pendingRotationPreparation {
            pendingRotationPreparation = nil
            preparation()
            return }
        cancelPendingRotationRecovery()
        recovery()
    }
    private func cancelPendingRotationRecovery() {
        rotationRecoveryDisplayLink?.invalidate()
        rotationRecoveryDisplayLink = nil
        pendingRotationPreparation = nil
        pendingRotationRecovery = nil
        pendingRotationGeneration = nil
        rotationRecoveryNotBefore = nil
    }
    private func scheduleDeferredLiveRenderRelease(generation: Int) {
        cancelDeferredLiveRenderRelease()
        deferredLiveRenderReleaseTask = Task { @MainActor [weak self] in
            await Task.yield()
            await Task.yield()
            guard let self, !Task.isCancelled, self.rotationGeneration == generation,
                !self.isSystemRotationTransitioning else { return }
            self.viewModel.liveDanmakuRenderStore.setRenderedUpdatesDeferred(false)
            self.deferredLiveRenderReleaseTask = nil
            self.rotationFrameProbe.mark("旋转稳定后：恢复直播弹幕合批更新")
        }
    }
    private func cancelDeferredLiveRenderRelease() {
        deferredLiveRenderReleaseTask?.cancel()
        deferredLiveRenderReleaseTask = nil
    }
    private func resumeDeferredLiveRenderUpdates() {
        cancelDeferredLiveRenderRelease()
        viewModel.liveDanmakuRenderStore.setRenderedUpdatesDeferred(false)
        contentState.setChatUpdatesDeferred(false)
    }
    private func cancelActiveRotationPresentationIfNeeded() {
        transitionTargetSize = nil
        guard isSystemRotationTransitioning else { return }
        isSystemRotationTransitioning = false
        lastRotationSurfaceLayoutSize = nil
        setBareSurfaceTransitionActive(false)
    }
    private func restoreSystemBackGestures() {
        guard let navigationController = enclosingNavigationController() else { return }
        attachedNavigationController = navigationController
        if let popGesture = navigationController.interactivePopGestureRecognizer {
            popGesture.isEnabled = true
            popGesture.delegate = self
        }
        if let contentPopGesture = navigationController.interactiveContentPopGestureRecognizer {
            contentPopGesture.isEnabled = true
            contentPopGesture.delegate = self
            prioritizeSystemContentPopGesture(contentPopGesture)
        }
    }
    private func isSystemBackGesture(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let navigationController = attachedNavigationController ?? enclosingNavigationController() else {
            return false
        }
        return gestureRecognizer === navigationController.interactivePopGestureRecognizer
            || gestureRecognizer === navigationController.interactiveContentPopGestureRecognizer
    }
    private func restoreSystemBackGesturesSoon() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.parent != nil else { return }
            self.restoreSystemBackGestures()
        }
    }
    private func enclosingNavigationController() -> UINavigationController? {
        if let navigationController { return navigationController }
        var current = parent
        while let viewController = current {
            if let navigationController = viewController as? UINavigationController { return navigationController }
            if let navigationController = viewController.navigationController { return navigationController }
            current = viewController.parent
        }
        var responder: UIResponder? = view
        while let current = responder {
            if let viewController = current as? UIViewController,
                let navigationController = viewController.navigationController
            { return navigationController }
            responder = current.next
        }
        return nil
    }
    private func prioritizeSystemContentPopGesture(_ contentPopGesture: UIGestureRecognizer) {
        let contentPopID = ObjectIdentifier(contentPopGesture)
        if configuredContentPopID != contentPopID {
            configuredContentPopID = contentPopID
            configuredScrollPanIDs.removeAll()
        }
        for scrollView in scrollViews(in: contentHost.view) {
            let panGesture = scrollView.panGestureRecognizer
            if configuredScrollPanIDs.insert(ObjectIdentifier(panGesture)).inserted {
                panGesture.require(toFail: contentPopGesture)
            }
        }
    }
    private func scrollViews(in rootView: UIView) -> [UIScrollView] {
        var result = [UIScrollView]()
        var stack = rootView.subviews
        while let view = stack.popLast() {
            if let scrollView = view as? UIScrollView { result.append(scrollView) }
            stack.append(contentsOf: view.subviews)
        }
        return result
    }
    private func touchedChatScrollView(at pointInView: CGPoint) -> UIScrollView? {
        for scrollView in scrollViews(in: contentHost.view) where !scrollView.isHidden && scrollView.alpha > 0.01 {
            let frameInView = scrollView.convert(scrollView.bounds, to: view)
            if frameInView.contains(pointInView) {
                return scrollView
            }
        }
        return nil
    }
    private func isPointInsidePlayerArea(_ pointInView: CGPoint, touchView: UIView? = nil) -> Bool {
        if let touchView, touchView.isDescendant(of: playerContainer) {
            return true
        }
        guard !playerContainer.frame.isEmpty else { return false }
        return playerContainer.frame.contains(pointInView) || pointInView.y <= playerContainer.frame.maxY
    }
    private func isContentScrollViewPanGesture(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let scrollView = gestureRecognizer.view as? UIScrollView,
              gestureRecognizer === scrollView.panGestureRecognizer
        else { return false }
        return scrollView.isDescendant(of: contentHost.view)
    }
}

extension LiveRoomShellViewController: UIGestureRecognizerDelegate {
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === verticalCollapsePanGesture {
            let metrics = collapsedPlayerMetrics(
                in: view.bounds,
                safeTop: isDuoFoldedCoverDisplay ? 0 : view.safeAreaInsets.top,
                safeBottom: view.safeAreaInsets.bottom)
            let location = verticalCollapsePanGesture.location(in: view)
            let isInPlayerArea = isPointInsidePlayerArea(location)
            let chatScrollView = touchedChatScrollView(at: location)
            let isAtTop: Bool = if let chatScrollView {
                chatScrollView.contentOffset.y <= -chatScrollView.adjustedContentInset.top + 2.0
            } else {
                true
            }
            return LiveRoomPortraitCollapsePolicy.shouldCaptureVerticalPan(
                adaptiveMode: currentAdaptiveMode,
                maxCollapse: metrics.maxCollapse,
                currentCollapseDelta: verticalPlayerCollapseDelta,
                velocity: verticalCollapsePanGesture.velocity(in: view),
                isTouchInsidePlayerArea: isInPlayerArea,
                isTouchInsideScrollView: chatScrollView != nil,
                isScrollViewAtTop: isAtTop
            )
        }
        guard isSystemBackGesture(gestureRecognizer) else { return true }
        guard !isLiveFullscreenActive,
            let navigationController = attachedNavigationController ?? enclosingNavigationController(),
            navigationController.viewControllers.count > 1, navigationController.transitionCoordinator == nil
        else { return false }
        guard let panGesture = gestureRecognizer as? UIPanGestureRecognizer else { return true }
        let velocity = panGesture.velocity(in: navigationController.view)
        return velocity.x > 0 && abs(velocity.x) > abs(velocity.y)
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if gestureRecognizer === verticalCollapsePanGesture {
            guard currentAdaptiveMode == .compactStacked else { return false }
            return !isPointInsidePlayerArea(touch.location(in: view), touchView: touch.view)
        }
        return isSystemBackGesture(gestureRecognizer) ? !isLiveFullscreenActive : true
    }
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        gestureRecognizer === verticalCollapsePanGesture && isContentScrollViewPanGesture(otherGestureRecognizer)
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        if (gestureRecognizer === verticalCollapsePanGesture && isContentScrollViewPanGesture(otherGestureRecognizer))
            || (otherGestureRecognizer === verticalCollapsePanGesture && isContentScrollViewPanGesture(gestureRecognizer))
        {
            return false
        }
        guard isSystemBackGesture(gestureRecognizer) || isSystemBackGesture(otherGestureRecognizer) else { return true }
        return !(gestureRecognizer is UITapGestureRecognizer || otherGestureRecognizer is UITapGestureRecognizer)
    }
}

private struct LiveRoomShellLoadingOverlay: View {
    @ObservedObject var viewModel: LiveRoomViewModel
    let onOpenAnchorProfile: (VideoOwner) -> Void
    var body: some View {
        Group {
            if viewModel.playerViewModel == nil {
                ZStack {
                    Color.black
                    if viewModel.isConfirmedOffline {
                        LivePlayerOfflinePlaceholder(
                            title: viewModel.title,
                            anchorName: viewModel.anchorName,
                            coverURL: viewModel.displayCoverImageURL,
                            liveTimeText: viewModel.liveTimeText,
                            onRefresh: viewModel.reload,
                            onOpenAnchorProfile: viewModel.anchorUIDForFollow != nil
                                ? { onOpenAnchorProfile(viewModel.anchorOwner) } : nil
                        )
                    } else {
                        switch viewModel.state {
                        case .failed(let message):
                            LivePlayerFailurePlaceholder(message: message, retry: viewModel.reload)
                        default:
                            LivePlayerLoadingPlaceholder(
                                title: viewModel.title.nilIfEmpty ?? "正在进入直播间",
                                subtitle: viewModel.currentQualityTitle ?? viewModel.currentStreamTitle ?? "正在拉取直播流")
                        }
                    }
                }
            } else { Color.clear.allowsHitTesting(false) }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
