import AVKit
import Combine
import CoreGraphics
import SwiftUI
import UIKit

@MainActor final class VideoDetailCollapsedHeaderBridge {
    var onResumePlayback: (() -> Void)?
    var onExpandPausedPlayer: (() -> Void)?
}

@MainActor private final class VideoDetailCollapsedBarDragController: NSObject, UIGestureRecognizerDelegate {
    private weak var navigationBar: UINavigationBar?
    private weak var driver: VideoDetailContentSheetDriver?
    private var panGesture: UIPanGestureRecognizer?
    func attach(to navigationBar: UINavigationBar?, driver: VideoDetailContentSheetDriver) {
        self.driver = driver
        guard let navigationBar else {
            detach()
            return
        }
        if self.navigationBar === navigationBar, panGesture != nil {
            panGesture?.isEnabled = true
            return
        }
        detach()
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        navigationBar.addGestureRecognizer(pan)
        self.navigationBar = navigationBar
        self.panGesture = pan
    }
    func detach() {
        if let panGesture { panGesture.view?.removeGestureRecognizer(panGesture) }
        panGesture = nil
        navigationBar = nil
    }
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === panGesture, let pan = gestureRecognizer as? UIPanGestureRecognizer,
            let bar = navigationBar
        else { return false }
        let velocity = pan.velocity(in: bar)
        return velocity.y > 0 && abs(velocity.y) > abs(velocity.x)
    }
    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        guard let bar = navigationBar, let driver else { return }
        let translationY = gesture.translation(in: bar).y
        switch gesture.state {
        case .began:
            driver.beginHeaderDrag()
            driver.updateHeaderDrag(translationY: translationY)
        case .changed: driver.updateHeaderDrag(translationY: translationY)
        case .ended, .cancelled, .failed:
            let velocityY = gesture.velocity(in: bar).y
            driver.endHeaderDrag(translationY: translationY, velocityY: velocityY)
        default: break
        }
    }
}

@MainActor final class VideoDetailRotationBridgeViewController: UIViewController {
    private let rotationPolicy = VideoDetailRotationPolicy()
    private let rotationCoordinator: PlaybackRotationCoordinator
    private let contentController: VideoDetailSwiftUIContainerViewController
    private let systemBackGestureDelegateLease = SystemBackGestureDelegateLease()
    private var observedSystemBackGestures: [UIGestureRecognizer] = []
    private var awaitsSystemBackTransitionCompletion = false
    private let onSystemChromeVisibilityChange: (Bool) -> Void
    private let onStatusBarCoveredBySheetChange: (Bool) -> Void
    private let onPausedCollapsedToolbarVisibilityChange: (Bool) -> Void
    private let onPortraitFeedDarkChromeActiveChange: (Bool) -> Void
    private var lastReportedPortraitFeedDarkChromeActive: Bool?
    private let onSplitToolbarBackAllowedChange: (Bool) -> Void
    private var lastReportedSplitToolbarBackAllowed: Bool?
    private weak var collapsedHeaderBridge: VideoDetailCollapsedHeaderBridge?
    private var cancellables = Set<AnyCancellable>()
    private var isViewActive = false
    private var rotationCompletionTask, rotationWatchdogTask: Task<Void, Never>?
    private var rotationGeneration = 0
    private var didPrepareForDismantle = false
    private var didRegisterNavigationStopCompletion = false
    private var isImmersivePlayback = false
    private let portraitFeedDarkBarsAppearanceHolder = NSObject()
    private weak var darkHeldNavigationBar: UINavigationBar?
    private weak var darkHeldToolbar: UIToolbar?
    private weak var darkHeldDestinationView: UIView?
    private var isInsideViewWillTransition = false
    private var lastObservedStatusBarHidden: Bool?
    private var isStatusBarCoveredBySheet = false
    private var isPausedCollapsedToolbarVisible = false
    private var didAdjustNavigationHostTopSafeArea = false
    private let usesTransparentNavigationBar: Bool
    private let libraryStore: LibraryStore
    private let navigationBarTouchPassthrough = PlaybackNavigationBarTouchPassthrough()
    private let collapsedBarDragController = VideoDetailCollapsedBarDragController()
    private lazy var fullscreenStage = VideoFullscreenStageController(
        bridgeController: self,
        rotationCoordinator: rotationCoordinator,
        libraryStore: libraryStore,
        onImmersiveChanged: { [weak self] active in
            guard let self else { return }
            if active {
                self.setImmersivePlayback(true)
            } else {
                self.setImmersivePlayback(
                    self.shouldUseImmersiveChrome(
                        for: self.view.bounds.size,
                        isLandscapeFullscreen: false,
                        ignoresTemporaryStageFullscreen: true))
            }
        },
        onStageActiveChanged: { [weak self] active in
            guard let self else { return }
            if !active { self.reassertPortraitFeedPresentationIfNeeded() }
            self.contentController.contentModel.setFullscreenStageActive(active)
            self.syncNavigationBarTouchPassthrough()
        },
        expectedPortraitInlineFrameProvider: { [weak self] portraitSize, hostView in
            self?.expectedPortraitInlinePlayerFrame(in: portraitSize, in: hostView) ?? .zero
        }
    )
    init(
        initialVideo: VideoItem, viewModel: VideoDetailViewModel, runtimeSettings: VideoDetailRuntimeSettingsStore,
        dependencies: AppDependencies, openVideoOwnerRoute: ((VideoOwner) -> Void)?,
        selectedContentTab: Binding<VideoDetailContentTab>,
        sheetRoute: Binding<VideoDetailSheetRoute?> = .constant(nil),
        splitColumnOverlay: VideoDetailSplitColumnOverlayController = VideoDetailSplitColumnOverlayController(),
        submitReply: @escaping (DynamicCommentComposerTarget, String, [DynamicCommentImage]?) async throws -> Void = {
            _, _, _ in
        }, onShowNetworkDiagnostics: @escaping () -> Void, onShowFavoriteFolders: @escaping () -> Void,
        onShowCoinPicker: @escaping () -> Void, onOpenCommentComposer: @escaping (Comment?) -> Void,
        onOpenDanmakuComposer: @escaping () -> Void = {}, onShowDanmakuSettings: @escaping () -> Void,
        onPresentPlayerMoreControls: @escaping (PlayerStateViewModel, @escaping () -> Void) -> Void,
        onDismissPlayerMoreControls: @escaping () -> Void, onReply: @escaping (Comment) -> Void,
        onReplyInThread: ((Comment, Comment) -> Void)? = nil, onSystemChromeVisibilityChange: @escaping (Bool) -> Void,
        onInlineOverlayBottomToolbarHiddenChange: @escaping (Bool) -> Void = { _ in },
        onStatusBarCoveredBySheetChange: @escaping (Bool) -> Void = { _ in },
        onPausedCollapsedToolbarVisibilityChange: @escaping (Bool) -> Void = { _ in },
        onPortraitFeedDarkChromeActiveChange: @escaping (Bool) -> Void = { _ in },
        onSplitToolbarBackAllowedChange: @escaping (Bool) -> Void = { _ in },
        collapsedHeaderBridge: VideoDetailCollapsedHeaderBridge? = nil, usesTransparentNavigationBar: Bool = false,
        onNavigateBack: @escaping () -> Void
    ) {
        let rotationCoordinator = PlaybackRotationCoordinator()
        self.rotationCoordinator = rotationCoordinator
        self.onSystemChromeVisibilityChange = onSystemChromeVisibilityChange
        self.onStatusBarCoveredBySheetChange = onStatusBarCoveredBySheetChange
        self.onPausedCollapsedToolbarVisibilityChange = onPausedCollapsedToolbarVisibilityChange
        self.onPortraitFeedDarkChromeActiveChange = onPortraitFeedDarkChromeActiveChange
        self.onSplitToolbarBackAllowedChange = onSplitToolbarBackAllowedChange
        self.collapsedHeaderBridge = collapsedHeaderBridge
        self.usesTransparentNavigationBar = usesTransparentNavigationBar
        self.libraryStore = dependencies.libraryStore
        contentController = VideoDetailSwiftUIContainerViewController(
            initialVideo: initialVideo, viewModel: viewModel, runtimeSettings: runtimeSettings,
            dependencies: dependencies, rotationCoordinator: rotationCoordinator,
            openVideoOwnerRoute: openVideoOwnerRoute, selectedContentTab: selectedContentTab, sheetRoute: sheetRoute,
            splitColumnOverlay: splitColumnOverlay, submitReply: submitReply,
            onShowNetworkDiagnostics: onShowNetworkDiagnostics, onShowFavoriteFolders: onShowFavoriteFolders,
            onShowCoinPicker: onShowCoinPicker, onOpenCommentComposer: onOpenCommentComposer,
            onOpenDanmakuComposer: onOpenDanmakuComposer, onShowDanmakuSettings: onShowDanmakuSettings,
            onPresentPlayerMoreControls: onPresentPlayerMoreControls,
            onDismissPlayerMoreControls: onDismissPlayerMoreControls, onReply: onReply,
            onReplyInThread: onReplyInThread, onToggleDanmaku: viewModel.toggleDanmaku,
            onInlineOverlayBottomToolbarHiddenChange: onInlineOverlayBottomToolbarHiddenChange,
            usesTransparentNavigationBar: usesTransparentNavigationBar, onNavigateBack: onNavigateBack)
        super.init(nibName: nil, bundle: nil)
        contentController.rotationDelegate = self
        if viewModel.isPortraitFeedPresentationActive {
            // The portrait player starts fullscreen before the first layout, so the detail page never flashes.
            rotationCoordinator.setPortraitFullscreen(true)
        }
        viewModel.portraitFeedDetailActions = PortraitFeedDetailActions(
            showCoinPicker: onShowCoinPicker, showFavoriteFolders: onShowFavoriteFolders,
            openUploaderSpace: { owner in openVideoOwnerRoute?(owner) },
            enterPortraitFeed: { [weak self] in
                guard let self else { return }
                if self.contentController.viewModel.returnsToPortraitSwipeFeedOnPop {
                    self.contentController.navigateBack()
                } else {
                    self.enterPortraitFeedPresentationIfPossible()
                }
            },
            navigateBack: { [weak self] in self?.contentController.navigateBack() })
        // Pre-bind baseline portrait toolbar actions from Frame 0 so bottom-bar buttons work even while
        // the initial video playURL is still loading before `VideoDetailShellSurfaceHost` mounts.
        let toolbarModel = viewModel.portraitFeedTopToolbarModel
        toolbarModel.onPrepareOpenDetailRoute = { [weak viewModel] in
            guard let viewModel else { return (initialVideo, nil) }
            let currentVideo = viewModel.detail
            let resume = viewModel.currentPlaybackResumeTime()
            viewModel.markRelatedVideoNavigation()
            return (currentVideo, resume > 0.25 ? resume : nil)
        }
        toolbarModel.onPrepareExitToRootPage = { [weak viewModel] in
            viewModel?.markExitingVideoDetailRoute()
            viewModel?.stopPlaybackForNavigation()
        }
        toolbarModel.onPreparePushOverlayRoute = { [weak viewModel] in
            viewModel?.markRelatedVideoNavigation()
        }
        toolbarModel.onBack = { [weak self] in self?.contentController.navigateBack() }
        toolbarModel.onLike = { [weak viewModel] in viewModel?.togglePortraitFeedLike() }
        toolbarModel.onComment = { [weak viewModel] in viewModel?.showPortraitFeedComments() }
        toolbarModel.onCoin = onShowCoinPicker
        toolbarModel.onFavorite = onShowFavoriteFolders
        toolbarModel.onOpenDanmakuComposer = onOpenDanmakuComposer
        toolbarModel.onShowMoreControls = { [weak viewModel] in
            guard let player = viewModel?.stablePlayerViewModel else { return }
            onPresentPlayerMoreControls(player, {})
        }
        fullscreenStage.keepsPortraitFullscreenAfterExit = { [weak self] in
            self?.isPortraitFeedPresentationActive == true
        }
        contentController.contentModel.onActiveSurfaceHostDismantled = { [weak self] host in
            self?.fullscreenStage.handleSurfaceHostDismantled(host)
        }
        contentController.contentModel.onStatusBarCoveredBySheetChange = { [weak self] isCovered in
            self?.updateStatusBarCoveredBySheet(isCovered)
        }
        contentController.contentModel.onPausedCollapsedToolbarVisibilityChange = { [weak self] isVisible in
            self?.updatePausedCollapsedToolbarVisible(isVisible)
        }
        collapsedHeaderBridge?.onResumePlayback = { [weak self] in
            self?.contentController.contentModel.resumePlaybackFromCollapsedHeader()
        }
        collapsedHeaderBridge?.onExpandPausedPlayer = { [weak self] in
            self?.contentController.contentModel.expandPausedPlayerFromCollapsedHeader()
        }
        bindApplicationLifecycleForRotationRecovery()
        viewModel.portraitFeedTopToolbarModel.$isVisible.removeDuplicates().receive(on: RunLoop.main).sink {
            [weak self] _ in
            self?.syncNavigationBarTouchPassthrough()
            self?.syncPortraitFeedDarkBarAppearance()
            self?.requestVerticalBarConfigurationUpdateIfSupported()
        }.store(in: &cancellables)
        viewModel.portraitFeedTopToolbarModel.$isPortraitFeedActive.removeDuplicates().receive(on: RunLoop.main).sink {
            [weak self] isActive in
            guard let self else { return }
            self.reconcileTransparentNavigationBarSafeAreaIfNeeded()
            self.syncNavigationBarTouchPassthrough()
            self.syncPortraitFeedDarkBarAppearance()
            self.requestVerticalBarConfigurationUpdateIfSupported()
            if !isActive, self.isViewActive {
                self.contentController.contentModel.contentState.sheetDriver.refreshBottomEdgeBindings(force: true)
            }
        }.store(in: &cancellables)
        rotationCoordinator.$phase
            .combineLatest(
                rotationCoordinator.$isInPlaceFullscreen,
                rotationCoordinator.$isPortraitFullscreen,
                rotationCoordinator.$isLandscape
            )
            .receive(on: RunLoop.main)
            .sink { [weak self] _, _, _, _ in
                self?.syncNavigationBarTouchPassthrough()
            }
            .store(in: &cancellables)
        libraryStore.$duoBarAxis.receive(on: RunLoop.main).sink { [weak self] _ in
            guard let self else { return }
            self.contentController.contentModel.updateUsesVerticalRailInTwoColumnSplit(
                self.usesDuoVerticalRailInTwoColumnSplit(for: self.view.bounds.size))
            if self.isViewActive, !self.rotationCoordinator.isTransitioning, !self.fullscreenStage.isActive {
                self.setImmersivePlayback(
                    self.shouldUseImmersiveChrome(
                        for: self.view.bounds.size, isLandscapeFullscreen: self.rotationCoordinator.layoutLandscape))
            }
            self.setNeedsStatusBarAppearanceUpdate()
            self.requestVerticalBarConfigurationUpdateIfSupported()
        }.store(in: &cancellables)
        contentController.contentModel.$videoAspectRatio
            .map { $0 < 0.9 }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateOrientationLock()
            }
            .store(in: &cancellables)
    }
    @available(*, unavailable) required init?(coder _: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func updateSelectedContentTab(_ binding: Binding<VideoDetailContentTab>) {
        contentController.updateSelectedContentTab(binding)
    }
    func updateSheetRoute(_ binding: Binding<VideoDetailSheetRoute?>) { contentController.updateSheetRoute(binding) }
    func updateNavigateBackAction(_ action: @escaping () -> Void) { contentController.updateNavigateBackAction(action) }
    func updatePageColorScheme(_ colorScheme: ColorScheme) { contentController.updatePageColorScheme(colorScheme) }
    func updateNavigationHistory(_ history: NavigationHistoryContext?) {
        contentController.contentModel.updateNavigationHistory(history)
    }
    func scheduleNavigationHistoryUpdate(_ history: NavigationHistoryContext?) {
        guard contentController.contentModel.navigationHistory?.controller !== history?.controller else { return }
        DispatchQueue.main.async { [weak self] in self?.updateNavigationHistory(history) }
    }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        if VideoFullscreenOrientationLease.shared.isOrientationLocked,
           let lockedMask = VideoFullscreenOrientationLease.shared.supportedInterfaceOrientations(
               for: view.window?.windowScene)
        {
            return lockedMask
        }
        if contentController.isPortraitVideo, !AdaptiveLayoutPolicy.allowsUnrestrictedRootOrientation(for: view.window) {
            return .portrait
        }
        return VideoFullscreenOrientationLease.shared.supportedInterfaceOrientations(for: view.window?.windowScene)
            ?? AppOrientationLock.supportedOrientations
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
        isImmersivePlayback || isDuoFoldedCoverDisplay
            || AdaptiveLayoutPolicy.isDuoUnfoldedInnerDisplay(
                containerSize: view.bounds.size, userInterfaceIdiom: traitCollection.userInterfaceIdiom)
    }
    override var preferredStatusBarStyle: UIStatusBarStyle {
        isStatusBarCoveredBySheet && !isImmersivePlayback ? .default : .lightContent
    }
    override var preferredStatusBarUpdateAnimation: UIStatusBarAnimation { .fade }
    private func updateStatusBarCoveredBySheet(_ isCovered: Bool) {
        guard isStatusBarCoveredBySheet != isCovered else { return }
        isStatusBarCoveredBySheet = isCovered
        UIView.animate(withDuration: 0.20) { self.setNeedsStatusBarAppearanceUpdate() }
        onStatusBarCoveredBySheetChange(isCovered)
        syncNavigationBarTouchPassthrough()
    }
    private var needsInteractivePortraitFeedNavigationBar: Bool {
        contentController.viewModel.portraitFeedTopToolbarModel.isVisible
    }
    private var needsInteractiveSplitBackNavigationBar: Bool {
        guard !fullscreenStage.isActive,
            !rotationCoordinator.isInPlaceFullscreen,
            !rotationCoordinator.isPortraitFullscreen,
            !rotationCoordinator.layoutLandscape,
            !isPortraitFeedPresentationActive
        else { return false }
        let horizontalClass: UserInterfaceSizeClass? =
            traitCollection.horizontalSizeClass == .regular
            ? .regular : (traitCollection.horizontalSizeClass == .compact ? .compact : nil)
        let isSplit = AdaptiveLayoutPolicy.videoDetailMode(
            containerSize: view.bounds.size,
            horizontalSizeClass: horizontalClass,
            isFullscreenActive: false,
            adaptiveEnabled: true) == .twoColumnSplit
        return isSplit && !usesDuoVerticalRailInTwoColumnSplit(for: view.bounds.size)
    }
    private func reportSplitToolbarBackAllowed(_ allowed: Bool) {
        guard lastReportedSplitToolbarBackAllowed != allowed else { return }
        lastReportedSplitToolbarBackAllowed = allowed
        onSplitToolbarBackAllowedChange(allowed)
    }
    private func syncNavigationBarTouchPassthrough() {
        guard isViewActive else { return }
        let allowsSplitBack = needsInteractiveSplitBackNavigationBar
        reportSplitToolbarBackAllowed(allowsSplitBack)
        if needsInteractivePortraitFeedNavigationBar {
            navigationBarTouchPassthrough.end()
        } else if usesTransparentNavigationBar, !isPausedCollapsedToolbarVisible {
            navigationBarTouchPassthrough.begin(in: navigationController)
        }
    }
    /// Forces dark Liquid Glass on both the shared `UINavigationBar` and `UIToolbar` while portrait playback is
    /// presented over black video, preventing Light Mode from turning the glass buttons milky white.
    private func syncPortraitFeedDarkBarAppearance() {
        let wantsDarkBars = isViewActive
            && (isPortraitFeedPresentationActive || contentController.viewModel.portraitFeedTopToolbarModel.isPortraitFeedActive)
        guard wantsDarkBars, let nav = navigationController else {
            releasePortraitFeedDarkBarAppearance()
            return
        }
        let navBar = nav.navigationBar
        if darkHeldNavigationBar !== navBar {
            if let old = darkHeldNavigationBar {
                VideoDetailEdgeEffectContainerAppearance.shared.release(old, for: portraitFeedDarkBarsAppearanceHolder)
            }
            darkHeldNavigationBar = navBar
        }
        VideoDetailEdgeEffectContainerAppearance.shared.hold(
            navBar, style: .dark, for: portraitFeedDarkBarsAppearanceHolder)
        if let toolbar = nav.toolbar {
            if darkHeldToolbar !== toolbar {
                if let old = darkHeldToolbar {
                    VideoDetailEdgeEffectContainerAppearance.shared.release(old, for: portraitFeedDarkBarsAppearanceHolder)
                }
                darkHeldToolbar = toolbar
            }
            VideoDetailEdgeEffectContainerAppearance.shared.hold(
                toolbar, style: .dark, for: portraitFeedDarkBarsAppearanceHolder)
        }
        if let destinationView = resolveDestinationHostingController(in: nav)?.view {
            if darkHeldDestinationView !== destinationView {
                if let old = darkHeldDestinationView {
                    VideoDetailEdgeEffectContainerAppearance.shared.release(
                        old, for: portraitFeedDarkBarsAppearanceHolder)
                }
                darkHeldDestinationView = destinationView
            }
            VideoDetailEdgeEffectContainerAppearance.shared.hold(
                destinationView, style: .dark, for: portraitFeedDarkBarsAppearanceHolder)
        }
        if let currentScheme = contentController.contentModel.pageColorScheme {
            contentController.updatePageColorScheme(currentScheme)
        }
        reportPortraitFeedDarkChromeActive(true)
    }
    private func releasePortraitFeedDarkBarAppearance() {
        if let navBar = darkHeldNavigationBar {
            VideoDetailEdgeEffectContainerAppearance.shared.release(navBar, for: portraitFeedDarkBarsAppearanceHolder)
            darkHeldNavigationBar = nil
        }
        if let toolbar = darkHeldToolbar {
            VideoDetailEdgeEffectContainerAppearance.shared.release(toolbar, for: portraitFeedDarkBarsAppearanceHolder)
            darkHeldToolbar = nil
        }
        if let destinationView = darkHeldDestinationView {
            VideoDetailEdgeEffectContainerAppearance.shared.release(
                destinationView, for: portraitFeedDarkBarsAppearanceHolder)
            darkHeldDestinationView = nil
        }
        if let currentScheme = contentController.contentModel.pageColorScheme {
            contentController.updatePageColorScheme(currentScheme)
        }
        reportPortraitFeedDarkChromeActive(false)
    }
    private func reportPortraitFeedDarkChromeActive(_ active: Bool) {
        guard lastReportedPortraitFeedDarkChromeActive != active else { return }
        lastReportedPortraitFeedDarkChromeActive = active
        onPortraitFeedDarkChromeActiveChange(active)
    }
    private func updatePausedCollapsedToolbarVisible(_ isVisible: Bool) {
        guard isPausedCollapsedToolbarVisible != isVisible else { return }
        isPausedCollapsedToolbarVisible = isVisible
        // Collapsed header chrome is rendered at 120Hz in pure UIKit (`VideoDetailPausedCollapsedBarView`),
        // so we intentionally avoid toggling UINavigationBar visibility or mutating additionalSafeAreaInsets.top here.
        onPausedCollapsedToolbarVisibilityChange(isVisible)
    }
    private func syncCollapsedNavigationBarMetricsIfNeeded() {
        guard let bar = navigationController?.navigationBar, !bar.isHidden, bar.bounds.height >= 40,
            bar.bounds.height <= 64
        else { return }
        let barBottomInView = isDuoFoldedCoverDisplay ? view.convert(bar.bounds, from: bar).maxY : bar.bounds.height
        let effectiveHeight = max(barBottomInView, bar.bounds.height, VideoDetailShellLayout.pausedCollapsedBarHeight)
        contentController.contentModel.updateCollapsedNavigationBarHeight(effectiveHeight)
    }
    override var prefersHomeIndicatorAutoHidden: Bool { isImmersivePlayback }
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { isImmersivePlayback ? .bottom : [] }
    #if compiler(>=6.4)
        @available(iOS 27.1, *) override var preferredVerticalBarBehavior: UIVerticalBarBehavior {
            let allowsPortraitFeedVerticalBar = PortraitFeedChromePolicy.allowsDuoVerticalBar(
                isPortraitFeedPresentationActive: isPortraitFeedPresentationActive,
                isLayoutLandscape: rotationCoordinator.layoutLandscape,
                isFullscreenStageActive: fullscreenStage.isActive,
                isBottomBarVisible: contentController.viewModel.portraitFeedTopToolbarModel.isBottomBarVisible)
            if (isImmersivePlayback && !allowsPortraitFeedVerticalBar)
                || AdaptiveLayoutPolicy.disablesDuoVerticalBar(
                    for: view.window, containerSize: view.bounds.size,
                    userInterfaceIdiom: traitCollection.userInterfaceIdiom, barAxis: libraryStore.duoBarAxis)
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
        view.backgroundColor = .black
        addChild(contentController)
        contentController.view.backgroundColor = .clear
        contentController.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(contentController.view)
        NSLayoutConstraint.activate([
            contentController.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            contentController.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            contentController.view.topAnchor.constraint(equalTo: view.topAnchor),
            contentController.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        contentController.didMove(toParent: self)
        contentController.viewModel.isRouteRemovedFromNavigationStack = { [weak self] in
            guard let self else { return true }
            return self.isRemovedOrLeavingNavigationHierarchy
        }
        contentController.viewModel.playerWindowFrameProvider = { [weak self] in
            guard let self else { return (nil, nil) }
            let window = self.view.window
            return (self.convertedPlayerFrame(in: window), window)
        }
    }
    private func convertedPlayerFrame(in window: UIWindow?) -> CGRect? {
        contentController.playerFrame.width > 16
            ? contentController.view.convert(contentController.playerFrame, to: window) : nil
    }
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        isViewActive = true
        reassertPortraitFeedPresentationIfNeeded()
        updateOrientationLock()
        reconcileTransparentNavigationBarSafeAreaIfNeeded()
        syncPortraitFeedDarkBarAppearance()
        contentController.contentModel.updateUsesVerticalRailInTwoColumnSplit(
            usesDuoVerticalRailInTwoColumnSplit(for: view.bounds.size))
        if !fullscreenStage.isActive {
            setImmersivePlayback(
                shouldUseImmersiveChrome(for: view.bounds.size, isLandscapeFullscreen: resolvedLandscapeForRecovery))
        }
        if isPortraitFeedPresentationActive {
            requestVerticalBarConfigurationUpdateIfSupported()
        }
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        fullscreenStage.reconcileLandscapeLayoutIfNeeded()
        reconcileTransparentNavigationBarSafeAreaIfNeeded()
        syncCollapsedNavigationBarMetricsIfNeeded()
        if isViewActive {
            syncNavigationBarTouchPassthrough()
            if isPausedCollapsedToolbarVisible {
                contentController.contentModel.contentState.sheetDriver.refreshTopEdgeBindings(force: false)
            }
            if !isPortraitFeedPresentationActive {
                contentController.contentModel.contentState.sheetDriver.refreshBottomEdgeBindings(force: false)
            }
            syncPortraitFeedDarkBarAppearance()
        }
        if isViewActive, !rotationCoordinator.isTransitioning, !fullscreenStage.isActive {
            contentController.contentModel.updateUsesVerticalRailInTwoColumnSplit(
                usesDuoVerticalRailInTwoColumnSplit(for: view.bounds.size))
            setImmersivePlayback(
                shouldUseImmersiveChrome(
                    for: view.bounds.size, isLandscapeFullscreen: rotationCoordinator.layoutLandscape))
        }
        #if DEBUG
            print(
                "[VideoDetailGeometry] stage=rotationBridgeLayout window=\(view.window?.bounds as Any) root=\(view.bounds) safeArea=\(view.safeAreaInsets) playerFrame=\(contentController.playerFrame)"
            )
        #endif
    }
    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        reconcileTransparentNavigationBarSafeAreaIfNeeded()
        guard !fullscreenStage.isTransitioning, !rotationCoordinator.isTransitioning else { return }
        let currentHidden = prefersStatusBarHidden
        if lastObservedStatusBarHidden != currentHidden {
            lastObservedStatusBarHidden = currentHidden
            setNeedsStatusBarAppearanceUpdate()
        }
    }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        isViewActive = true
        let currentHidden = prefersStatusBarHidden
        if lastObservedStatusBarHidden != currentHidden {
            lastObservedStatusBarHidden = currentHidden
            setNeedsStatusBarAppearanceUpdate()
        }
        didRegisterNavigationStopCompletion = false
        contentController.viewModel.clearExitingVideoDetailRoute()
        reassertPortraitFeedPresentationIfNeeded()
        rotationCoordinator.activate(
            isLandscape: resolvedLandscapeForRecovery, isPortraitFullscreen: rotationCoordinator.isPortraitFullscreen)
        contentController.contentModel.updateUsesVerticalRailInTwoColumnSplit(
            usesDuoVerticalRailInTwoColumnSplit(for: view.bounds.size))
        if !fullscreenStage.isActive {
            setImmersivePlayback(
                shouldUseImmersiveChrome(for: view.bounds.size, isLandscapeFullscreen: resolvedLandscapeForRecovery))
        }
        contentController.setSecondaryContentMounted(true)
        if rotationCoordinator.isTransitioning {
            recoverInterruptedRotationIfNeeded(reason: "viewDidAppear")
        } else {
            contentController.recoverStableLayout()
        }
        updateOrientationLock()
        reconcileTransparentNavigationBarSafeAreaIfNeeded()
        if isPortraitFeedPresentationActive {
            requestVerticalBarConfigurationUpdateIfSupported()
        }
        awaitsSystemBackTransitionCompletion = false
        contentController.setSystemBackGestureActive(false)
        restoreSystemBackGestures()
        syncNavigationBarTouchPassthrough()
        if isPausedCollapsedToolbarVisible {
            contentController.contentModel.contentState.sheetDriver.refreshTopEdgeBindings(force: true)
        }
        if !isPortraitFeedPresentationActive {
            contentController.contentModel.contentState.sheetDriver.refreshBottomEdgeBindings(force: true)
        }
        syncPortraitFeedDarkBarAppearance()
        contentController.setBackgroundRenderFreezeActive(false)
    }
    private func reconcileTransparentNavigationBarSafeAreaIfNeeded() {
        guard !isCoveredByNativePlayerFullscreenPresentation, let navHost = parent,
            let navController = navHost.parent as? UINavigationController,
            navController.viewControllers.first !== navHost, let window = view.window
        else { return }
        if usesTransparentNavigationBar || contentController.viewModel.portraitFeedTopToolbarModel.isPortraitFeedActive {
            let baseTopInset = navHost.view.safeAreaInsets.top - navHost.additionalSafeAreaInsets.top
            let windowTopInset =
                AdaptiveLayoutPolicy.isDuoFoldedCoverDisplay(for: window) ? 0 : window.safeAreaInsets.top
            let desiredAdditionalTop = -max(0, baseTopInset - windowTopInset)
            if abs(navHost.additionalSafeAreaInsets.top - desiredAdditionalTop) > 0.5 {
                navHost.additionalSafeAreaInsets.top = desiredAdditionalTop
                didAdjustNavigationHostTopSafeArea = abs(desiredAdditionalTop) > 0.5
            }
        } else if didAdjustNavigationHostTopSafeArea {
            didAdjustNavigationHostTopSafeArea = false
            if abs(navHost.additionalSafeAreaInsets.top) > 0.5 { navHost.additionalSafeAreaInsets.top = 0 }
        }
    }
    private var isCoveredByNativePlayerFullscreenPresentation: Bool {
        if contentController.viewModel.stablePlayerViewModel?.isNativeFullScreenPresented == true { return true }
        var cursor: UIViewController? = self
        while let controller = cursor {
            if let presented = controller.presentedViewController {
                if presented is AVPlayerViewController { return true }
                if NSStringFromClass(type(of: presented)).contains("FullScreen") { return true }
            }
            cursor = controller.parent
        }
        return false
    }
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        collapsedBarDragController.detach()
        navigationBarTouchPassthrough.end()
        releasePortraitFeedDarkBarAppearance()
        isViewActive = false
        let isLeavingHierarchy = isRemovedOrLeavingNavigationHierarchy
        if NativePlaybackControlsExperiment.stored(), !isLeavingHierarchy, isCoveredByNativePlayerFullscreenPresentation
        {
            return
        }
        if isLeavingHierarchy {
            NativeFullscreenOrientationLease.shared.cancel()
            contentController.viewModel.markExitingVideoDetailRoute()
        } else if NativePlaybackControlsExperiment.stored() {
            NativeFullscreenOrientationLease.shared.cancel()
            AppOrientationLock.update(to: .portrait, in: view.window?.windowScene)
        }
        let preferredWindow = view.window
        let playerFrameInWindow = convertedPlayerFrame(in: preferredWindow)
        finishPlaybackStopAfterNavigationTransition(
            isLeavingHierarchy: isLeavingHierarchy, preferredFrameInWindow: playerFrameInWindow,
            preferredWindow: preferredWindow)
        contentController.dismissPlayerMoreControls()
        fullscreenStage.forceAbortAndRestore()
        recoverInterruptedRotationIfNeeded(reason: "viewWillDisappear")
        cancelRotationTasks()
        rotationCoordinator.deactivate(in: view.window?.windowScene)
        contentController.setBackgroundRenderFreezeActive(!isLeavingHierarchy)
        releaseSystemBackGestureOwnership(
            preserveSuppressionDuringInteractiveTransition: transitionCoordinator?.isInteractive == true)
    }
    private func resolveDestinationHostingController(in navigationController: UINavigationController)
        -> UIViewController?
    {
        var cursor: UIViewController? = self
        while let controller = cursor {
            if controller.parent === navigationController { return controller }
            if controller.parent is UINavigationController || controller.parent is UITabBarController { break }
            cursor = controller.parent
        }
        return nil
    }
    private var isRemovedOrLeavingNavigationHierarchy: Bool {
        if navigationController?.isBeingDismissed == true { return true }
        var cursor: UIViewController? = self
        while let controller = cursor {
            if controller.isMovingFromParent || controller.isBeingDismissed { return true }
            if controller.parent is UINavigationController || controller.parent is UITabBarController { break }
            cursor = controller.parent
        }
        guard let navigationController else { return true }
        if let destinationVC = resolveDestinationHostingController(in: navigationController) {
            return !navigationController.viewControllers.contains(where: { $0 === destinationVC })
        }
        return false
    }
    private func finishPlaybackStopAfterNavigationTransition(
        isLeavingHierarchy: Bool, preferredFrameInWindow: CGRect?, preferredWindow: UIWindow?
    ) {
        guard !didRegisterNavigationStopCompletion else { return }
        didRegisterNavigationStopCompletion = true
        let attemptHandoff: () -> Bool = { [weak self] in
            guard let self else { return false }
            let viewModel = self.contentController.viewModel
            guard isLeavingHierarchy || self.isRemovedOrLeavingNavigationHierarchy else { return false }
            viewModel.markExitingVideoDetailRoute()
            let currentWindow = self.view.window ?? preferredWindow
            let liveFrameInWindow = self.convertedPlayerFrame(in: currentWindow) ?? preferredFrameInWindow
            return viewModel.handoffToSystemMiniPlayerIfEligible(
                preferredFrameInWindow: liveFrameInWindow, preferredWindow: currentWindow)
        }
        let finish = { [weak self] in
            guard let self else { return }
            if attemptHandoff() { return }
            let viewModel = self.contentController.viewModel
            _ = Task { @MainActor in
                await Task.yield()
                viewModel.finishPlaybackStopAfterNavigationTransition()
            }
        }
        guard let transitionCoordinator else {
            finish()
            return
        }
        if transitionCoordinator.isInteractive {
            transitionCoordinator.notifyWhenInteractionChanges { [weak self] context in
                guard !context.isCancelled else {
                    self?.contentController.viewModel.clearExitingVideoDetailRoute()
                    return
                }
                _ = attemptHandoff()
            }
        } else {
            _ = attemptHandoff()
        }
        transitionCoordinator.animate(alongsideTransition: nil) { [weak self] context in
            guard !context.isCancelled else {
                self?.contentController.viewModel.clearExitingVideoDetailRoute()
                return
            }
            finish()
        }
    }
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        let isLeavingHierarchy = isRemovedOrLeavingNavigationHierarchy
        if NativePlaybackControlsExperiment.stored(), !isLeavingHierarchy, isCoveredByNativePlayerFullscreenPresentation
        {
            isViewActive = false
            releaseSystemBackGestureOwnership()
            return
        }
        contentController.markPageDisappeared()
        isViewActive = false
        setImmersivePlayback(false)
        cancelRotationTasks()
        NativeFullscreenOrientationLease.shared.cancel()
        rotationCoordinator.deactivate(in: view.window?.windowScene)
        rotationCoordinator.restorePortrait(in: view.window?.windowScene)
        releaseSystemBackGestureOwnership()
        if isMovingFromParent || isBeingDismissed || navigationController?.isBeingDismissed == true {
            contentController.setBackgroundRenderFreezeActive(false)
        } else {
            contentController.setBackgroundRenderFreezeActive(true)
        }
    }
    func prepareForDismantle() {
        guard !didPrepareForDismantle else { return }
        didPrepareForDismantle = true
        NativeFullscreenOrientationLease.shared.cancel()
        let viewModel = contentController.viewModel
        viewModel.portraitFeedDetailActions = nil
        viewModel.isRouteRemovedFromNavigationStack = nil
        viewModel.playerWindowFrameProvider = nil
        let shouldStopPlayback = !viewModel.isAwaitingRelatedVideoReturnPlayback
        let preferredWindow = view.window
        let preferredFrameInWindow = convertedPlayerFrame(in: preferredWindow)
        if shouldStopPlayback {
            viewModel.markExitingVideoDetailRoute()
        }
        collapsedBarDragController.detach()
        collapsedHeaderBridge?.onResumePlayback = nil
        collapsedHeaderBridge?.onExpandPausedPlayer = nil
        navigationBarTouchPassthrough.end()
        releasePortraitFeedDarkBarAppearance()
        cancelRotationTasks()
        releaseSystemBackGestureOwnership()
        let contentController = self.contentController
        let rotationCoordinator = self.rotationCoordinator
        let fullscreenStage = self.fullscreenStage
        let windowScene = preferredWindow?.windowScene
        // Defer @Published-mutating cleanup to the next main runloop tick so dismantling inside
        // SwiftUI's view-graph teardown never emits "Publishing changes from within view updates".
        DispatchQueue.main.async { [weak self] in
            viewModel.portraitFeedTopToolbarModel.reset()
            if shouldStopPlayback {
                let handedOff = viewModel.handoffToSystemMiniPlayerIfEligible(
                    preferredFrameInWindow: preferredFrameInWindow, preferredWindow: preferredWindow)
                if !handedOff { viewModel.stopPlaybackForDeallocation() }
            }
            self?.setImmersivePlayback(false)
            fullscreenStage.forceAbortAndRestore()
            self?.recoverInterruptedRotationIfNeeded(reason: "dismantle")
            rotationCoordinator.deactivate(in: windowScene)
            contentController.prepareForDismantle()
        }
    }
    override func viewWillTransition(to size: CGSize, with transitionCoordinator: UIViewControllerTransitionCoordinator)
    {
        super.viewWillTransition(to: size, with: transitionCoordinator)
        if fullscreenStage.isActive {
            if size.width <= size.height,
               contentController.contentModel.activeSurfaceHost?.isScreenLocked != true
            {
                contentController.prepareForInPlaceFullscreenPortraitExit()
            }
            let wasHidden = prefersStatusBarHidden
            isInsideViewWillTransition = true
            fullscreenStage.handleViewWillTransition(to: size, with: transitionCoordinator)
            isInsideViewWillTransition = false
            let statusBarChanged = prefersStatusBarHidden != wasHidden
            lastObservedStatusBarHidden = prefersStatusBarHidden
            transitionCoordinator.animate(alongsideTransition: { [weak self] _ in
                guard let self else { return }
                if statusBarChanged { self.setNeedsStatusBarAppearanceUpdate() }
                self.setNeedsUpdateOfHomeIndicatorAutoHidden()
                self.setNeedsUpdateOfScreenEdgesDeferringSystemGestures()
            })
            return
        }
        let keepsPortraitFeedAcrossResize =
            isPortraitFeedPresentationActive
            && (traitCollection.userInterfaceIdiom == .pad
                || AdaptiveLayoutPolicy.isDuoUnfoldedInnerDisplay(
                    containerSize: size, userInterfaceIdiom: traitCollection.userInterfaceIdiom))
        let targetTreatsLandscapeAsSplitDetail =
            keepsPortraitFeedAcrossResize
            || AdaptiveLayoutPolicy.treatsLandscapeRotationAsSplitDetail(
                containerSize: size, traitCollection: traitCollection, adaptiveEnabled: true)
        let toLandscape: Bool
        if targetTreatsLandscapeAsSplitDetail {
            toLandscape = rotationCoordinator.isLandscape
        } else if contentController.isPortraitVideo {
            toLandscape = false
        } else {
            toLandscape = size.width > size.height
        }
        if contentController.isPortraitVideo, !targetTreatsLandscapeAsSplitDetail, size.width > size.height {
            updateOrientationLock()
            return
        }
        if !libraryStore.usesSystemNativePlaybackControlsUI,
           toLandscape,
           !targetTreatsLandscapeAsSplitDetail,
           !contentController.isPortraitVideo,
           let surfaceHost = contentController.contentModel.activeSurfaceHost
        {
            contentController.dismissPlayerMoreControls()
            let wasHidden = prefersStatusBarHidden
            isInsideViewWillTransition = true
            fullscreenStage.handlePhysicalRotationToLandscape(
                surfaceHost: surfaceHost,
                to: size,
                with: transitionCoordinator
            )
            isInsideViewWillTransition = false
            let statusBarChanged = prefersStatusBarHidden != wasHidden
            lastObservedStatusBarHidden = prefersStatusBarHidden
            transitionCoordinator.animate(alongsideTransition: { [weak self] _ in
                guard let self else { return }
                if statusBarChanged { self.setNeedsStatusBarAppearanceUpdate() }
                self.setNeedsUpdateOfHomeIndicatorAutoHidden()
                self.setNeedsUpdateOfScreenEdgesDeferringSystemGestures()
            })
            return
        }
        let splitRotationAction = AdaptiveLayoutPolicy.splitDetailRotationFullscreenAction(
            from: view.bounds.size, to: size, isCurrentlyInPlaceFullscreen: rotationCoordinator.isInPlaceFullscreen,
            isCurrentlyPortraitFullscreen: rotationCoordinator.isPortraitFullscreen,
            targetTreatsLandscapeAsSplitDetail: targetTreatsLandscapeAsSplitDetail,
            autoFullscreenEnabled: contentController.viewModel.libraryStore
                .videoDetailLandscapeRotationAutoFullscreenEnabled)
        if (size.width > size.height) != (view.bounds.width > view.bounds.height) || splitRotationAction != .keepCurrent {
            contentController.contentModel.activeSurfaceHost?.requestPlaybackControlsHideForRotation()
        }
        switch splitRotationAction {
        case .enterInPlaceFullscreen: rotationCoordinator.setInPlaceFullscreen(true)
        case .exitInPlaceFullscreen:
            rotationCoordinator.setInPlaceFullscreen(false)
            contentController.prepareForInPlaceFullscreenPortraitExit()
        case .keepCurrent: break
        }
        rotationGeneration += 1
        let generation = rotationGeneration
        cancelRotationTasks()
        if toLandscape != rotationCoordinator.isLandscape {
            rotationCoordinator.beginSystemTransition(toLandscape: toLandscape)
        }
        let wasHidden = prefersStatusBarHidden
        isInsideViewWillTransition = true
        setImmersivePlayback(shouldUseImmersiveChrome(for: size, isLandscapeFullscreen: toLandscape))
        isInsideViewWillTransition = false
        let statusBarChanged = prefersStatusBarHidden != wasHidden
        lastObservedStatusBarHidden = prefersStatusBarHidden
        if toLandscape != rotationCoordinator.isLandscape || rotationCoordinator.isTransitioning {
            contentController.beginSystemRotation(toLandscape: toLandscape)
            contentController.markRotationStarted(toLandscape: toLandscape)
            scheduleRotationWatchdog(
                generation: generation, coordinatorDuration: transitionCoordinator.transitionDuration)
        }
        if toLandscape || rotationCoordinator.isInPlaceFullscreen { contentController.dismissPlayerMoreControls() }
        transitionCoordinator.animate(
            alongsideTransition: { [weak self] _ in
                if statusBarChanged { self?.setNeedsStatusBarAppearanceUpdate() }
                self?.setNeedsUpdateOfHomeIndicatorAutoHidden()
                self?.setNeedsUpdateOfScreenEdgesDeferringSystemGestures()
                if self?.isPortraitFeedPresentationActive == true {
                    self?.requestVerticalBarConfigurationUpdateIfSupported()
                }
                self?.contentController.view.layoutIfNeeded()
            },
            completion: { [weak self] _ in
                guard let self, self.rotationGeneration == generation else { return }
                if self.rotationCoordinator.isTransitioning {
                    self.contentController.markSystemTransitionEnded()
                    self.scheduleRotationCompletion(
                        generation: generation, toLandscape: toLandscape,
                        settleDelay: PlaybackDetailRotationTiming.recoverySettleDelay)
                } else {
                    self.contentController.recoverStableLayout()
                    self.setImmersivePlayback(
                        self.shouldUseImmersiveChrome(
                            for: self.view.bounds.size, isLandscapeFullscreen: self.rotationCoordinator.layoutLandscape)
                    )
                    let currentHidden = self.prefersStatusBarHidden
                    if self.lastObservedStatusBarHidden != currentHidden {
                        self.lastObservedStatusBarHidden = currentHidden
                        self.setNeedsStatusBarAppearanceUpdate()
                    }
                    self.setNeedsUpdateOfHomeIndicatorAutoHidden()
                    self.setNeedsUpdateOfScreenEdgesDeferringSystemGestures()
                    if self.isPortraitFeedPresentationActive {
                        self.requestVerticalBarConfigurationUpdateIfSupported()
                    }
                }
            })
    }
    private func requestFullscreen() {
        if !libraryStore.usesSystemNativePlaybackControlsUI,
           let surfaceHost = contentController.contentModel.activeSurfaceHost
        {
            if contentController.isPortraitVideo {
                fullscreenStage.enterInPlaceZoomFullscreen(surfaceHost: surfaceHost, isPortraitVideo: true)
                return
            }
            if AdaptiveLayoutPolicy.treatsLandscapeRotationAsSplitDetail(
                containerSize: view.bounds.size, traitCollection: traitCollection, adaptiveEnabled: true)
            {
                fullscreenStage.enterInPlaceZoomFullscreen(surfaceHost: surfaceHost, isPortraitVideo: false)
                return
            }
            let scene = view.window?.windowScene
            let targetMask = rotationPolicy.preferredLandscapeInterfaceOrientation(
                currentInterfaceOrientation: scene?.effectiveGeometry.interfaceOrientation,
                deviceOrientation: UIDevice.current.orientation)
            let targetOrientation: UIInterfaceOrientation = targetMask == .landscapeLeft ? .landscapeLeft : .landscapeRight
            fullscreenStage.enterLandscapeFullscreen(surfaceHost: surfaceHost, target: targetOrientation)
            return
        }
        if contentController.isPortraitVideo {
            contentController.contentModel.activeSurfaceHost?.requestPlaybackControlsHideForRotation()
            setImmersivePlayback(true)
            rotationCoordinator.setPortraitFullscreen(true)
            updateOrientationLock()
            setNeedsStatusBarAppearanceUpdate()
            setNeedsUpdateOfHomeIndicatorAutoHidden()
            return
        }
        if AdaptiveLayoutPolicy.treatsLandscapeRotationAsSplitDetail(
            containerSize: view.bounds.size, traitCollection: traitCollection, adaptiveEnabled: true)
        {
            contentController.contentModel.activeSurfaceHost?.requestPlaybackControlsHideForRotation()
            setImmersivePlayback(true)
            rotationCoordinator.setInPlaceFullscreen(true)
            contentController.recoverStableLayout()
            setNeedsStatusBarAppearanceUpdate()
            setNeedsUpdateOfHomeIndicatorAutoHidden()
            return
        }
        contentController.contentModel.activeSurfaceHost?.requestPlaybackControlsHideForRotation()
        let scene = view.window?.windowScene
        if scene?.effectiveGeometry.interfaceOrientation.isLandscape == true {
            setImmersivePlayback(true)
            rotationCoordinator.reconcileStableState(isLandscape: true, isPortraitFullscreen: false)
            contentController.recoverStableLayout()
            return
        }
        rotationCoordinator.allowLandscape(in: scene)
        let target = rotationPolicy.preferredLandscapeInterfaceOrientation(
            currentInterfaceOrientation: scene?.effectiveGeometry.interfaceOrientation,
            deviceOrientation: UIDevice.current.orientation)
        rotationCoordinator.requestGeometryUpdate(to: target, in: scene) { [weak self] _ in
            self?.reconcileOrientationStateAfterRejectedRequest()
        }
    }
    private func requestExitFullscreen() {
        if fullscreenStage.isActive {
            fullscreenStage.exitFullscreen()
            return
        }
        if isPortraitFeedPresentationActive {
            // Collapsing the portrait player ends it for good; the page continues as a regular detail page
            // showing the video that was on screen, without interrupting playback.
            contentController.viewModel.endPortraitFeedPresentation()
            if !rotationCoordinator.isPortraitFullscreen { rotationCoordinator.setPortraitFullscreen(true) }
        }
        if rotationCoordinator.isPortraitFullscreen || rotationCoordinator.isInPlaceFullscreen {
            contentController.contentModel.activeSurfaceHost?.requestPlaybackControlsHideForRotation()
            if rotationCoordinator.isPortraitFullscreen {
                rotationCoordinator.setPortraitFullscreen(false)
            } else {
                rotationCoordinator.setInPlaceFullscreen(false)
            }
            setImmersivePlayback(shouldUseImmersiveChrome(for: view.bounds.size, isLandscapeFullscreen: false))
            contentController.recoverStableLayout()
            updateOrientationLock()
            setNeedsStatusBarAppearanceUpdate()
            setNeedsUpdateOfHomeIndicatorAutoHidden()
            return
        }
        contentController.contentModel.activeSurfaceHost?.requestPlaybackControlsHideForRotation()
        let scene = view.window?.windowScene
        if scene?.effectiveGeometry.interfaceOrientation.isPortrait == true {
            setImmersivePlayback(shouldUseImmersiveChrome(for: view.bounds.size, isLandscapeFullscreen: false))
            rotationCoordinator.reconcileStableState(isLandscape: false, isPortraitFullscreen: false)
            contentController.recoverStableLayout()
            return
        }
        rotationCoordinator.allowLandscape(in: scene)
        rotationCoordinator.requestGeometryUpdate(to: .portrait, in: scene) { [weak self] _ in
            self?.reconcileOrientationStateAfterRejectedRequest()
        }
    }
    private func reconcileOrientationStateAfterRejectedRequest() {
        guard isViewActive, !didPrepareForDismantle else { return }
        guard !rotationCoordinator.isSystemRotationTransitioning else { return }
        let landscape = resolvedLandscapeForRecovery
        rotationCoordinator.reconcileStableState(
            isLandscape: landscape, isPortraitFullscreen: rotationCoordinator.isPortraitFullscreen)
        setImmersivePlayback(shouldUseImmersiveChrome(for: view.bounds.size, isLandscapeFullscreen: landscape))
        contentController.recoverStableLayout()
    }
    private func handleBackButton() {
        if rotationCoordinator.isAnyFullscreen {
            requestExitFullscreen()
        } else {
            contentController.recoverStableLayout()
            contentController.navigateBack()
        }
    }
    private func updateOrientationLock() {
        guard isViewActive else { return }
        if AdaptiveLayoutPolicy.allowsUnrestrictedRootOrientation(for: view.window) {
            let mask: UIInterfaceOrientationMask =
                view.window?.traitCollection.userInterfaceIdiom == .pad ? .all : .allButUpsideDown
            AppOrientationLock.update(to: mask, in: view.window?.windowScene)
            return
        }
        if contentController.isPortraitVideo {
            if contentController.viewModel.libraryStore.usesSystemNativePlaybackControlsUI,
               NativeFullscreenOrientationLease.shared.phase != nil
            {
                return
            }
            let sceneIsLandscape = view.window?.windowScene?.effectiveGeometry.interfaceOrientation.isLandscape == true
            if fullscreenStage.isActive, (rotationCoordinator.isLandscape || sceneIsLandscape),
               !rotationCoordinator.isPortraitFullscreen
            {
                fullscreenStage.forceAbortAndRestore()
            }
            rotationCoordinator.updateOrientationLock(
                isPortraitVideo: true,
                isCurrentlyLandscape: rotationCoordinator.isLandscape || sceneIsLandscape,
                in: view.window?.windowScene
            )
            return
        }
        if contentController.viewModel.libraryStore.usesSystemNativePlaybackControlsUI {
            guard NativeFullscreenOrientationLease.shared.phase == nil else { return }
            AppOrientationLock.update(to: .allButUpsideDown, in: view.window?.windowScene)
            return
        }
        rotationCoordinator.updateOrientationLock(
            isPortraitVideo: contentController.isPortraitVideo, isCurrentlyLandscape: rotationCoordinator.isLandscape,
            in: view.window?.windowScene)
    }
    private func usesDuoVerticalRailInTwoColumnSplit(for containerSize: CGSize) -> Bool {
        AdaptiveLayoutPolicy.usesVerticalRailForTwoColumnVideoDetail(
            for: view.window, containerSize: containerSize, userInterfaceIdiom: traitCollection.userInterfaceIdiom,
            barAxis: libraryStore.duoBarAxis)
    }
    private func shouldUseImmersiveChrome(
        for containerSize: CGSize,
        isLandscapeFullscreen: Bool,
        ignoresTemporaryStageFullscreen: Bool = false
    ) -> Bool {
        let resolvedHorizontalSizeClass: UserInterfaceSizeClass? =
            traitCollection.horizontalSizeClass == .compact ? .compact : .regular
        let isTwoColumnSplit =
            AdaptiveLayoutPolicy.videoDetailMode(
                containerSize: containerSize, horizontalSizeClass: resolvedHorizontalSizeClass,
                isFullscreenActive: false, adaptiveEnabled: true) == .twoColumnSplit
        return VideoDetailImmersiveChromePolicy.shouldUseImmersiveChrome(
            isLandscapeFullscreen: isLandscapeFullscreen,
            isPortraitFullscreen: rotationCoordinator.isPortraitFullscreen,
            isInPlaceFullscreen: rotationCoordinator.isInPlaceFullscreen,
            isPortraitFeedPresentationActive: isPortraitFeedPresentationActive,
            ignoresTemporaryStageFullscreen: ignoresTemporaryStageFullscreen,
            isTwoColumnSplit: isTwoColumnSplit,
            usesDuoVerticalRailInTwoColumnSplit: usesDuoVerticalRailInTwoColumnSplit(for: containerSize))
    }
    private func setImmersivePlayback(_ active: Bool) {
        guard isImmersivePlayback != active else {
            syncNavigationBarTouchPassthrough()
            return
        }
        isImmersivePlayback = active
        lastObservedStatusBarHidden = prefersStatusBarHidden
        onSystemChromeVisibilityChange(active)
        syncNavigationBarTouchPassthrough()
        if !isInsideViewWillTransition {
            UIView.animate(
                withDuration: 0.20,
                delay: 0,
                options: [.beginFromCurrentState, .allowUserInteraction]
            ) {
                self.setNeedsStatusBarAppearanceUpdate()
            }
        }
        setNeedsUpdateOfHomeIndicatorAutoHidden()
        setNeedsUpdateOfScreenEdgesDeferringSystemGestures()
        requestVerticalBarConfigurationUpdateIfSupported()
    }
    private func bindApplicationLifecycleForRotationRecovery() {
        NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification).sink { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isViewActive else { return }
                self.recoverInterruptedRotationIfNeeded(reason: "applicationWillResignActive")
            }
        }.store(in: &cancellables)
        NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification).sink { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isViewActive else { return }
                if !self.recoverInterruptedRotationIfNeeded(reason: "applicationDidBecomeActive"),
                   !self.fullscreenStage.isActive
                {
                    self.contentController.recoverStableLayout()
                    self.setImmersivePlayback(
                        self.shouldUseImmersiveChrome(
                            for: self.view.bounds.size, isLandscapeFullscreen: self.resolvedLandscapeForRecovery))
                }
                self.updateOrientationLock()
            }
        }.store(in: &cancellables)
    }
    private func scheduleRotationWatchdog(generation: Int, coordinatorDuration: TimeInterval) {
        rotationWatchdogTask = Task { @MainActor [weak self] in
            try? await Task.sleep(
                for: .seconds(
                    VideoDetailRotationRecoveryPolicy().watchdogDelay(coordinatorDuration: coordinatorDuration)))
            guard let self, !Task.isCancelled, self.rotationGeneration == generation,
                self.rotationCoordinator.isTransitioning
            else { return }
            self.recoverInterruptedRotationIfNeeded(reason: "watchdogTimeout")
        }
    }
    private func scheduleRotationCompletion(generation: Int, toLandscape: Bool, settleDelay: TimeInterval) {
        rotationCompletionTask = Task { @MainActor [weak self] in
            if settleDelay > 0 { try? await Task.sleep(for: .seconds(settleDelay)) }
            try? await Task.sleep(for: .milliseconds(34))
            guard let self, !Task.isCancelled, self.rotationGeneration == generation else { return }
            let currentOrientation =
                self.view.window?.windowScene?.effectiveGeometry.interfaceOrientation
                ?? (toLandscape ? .landscapeRight : .portrait)
            if let pending = self.rotationCoordinator.finishSystemTransition(
                toLandscape: toLandscape, currentOrientation: currentOrientation)
            {
                self.rotationCoordinator.requestGeometryUpdate(to: pending, in: self.view.window?.windowScene)
            }
            self.contentController.finishSystemRotation()
            self.setImmersivePlayback(
                self.shouldUseImmersiveChrome(
                    for: self.view.bounds.size, isLandscapeFullscreen: self.rotationCoordinator.layoutLandscape))
            let actualOrientation: String?
            switch currentOrientation {
            case .portrait: actualOrientation = "portrait"
            case .landscapeLeft: actualOrientation = "landscapeLeft"
            case .landscapeRight: actualOrientation = "landscapeRight"
            default: actualOrientation = nil
            }
            self.contentController.markRotationFinished(toLandscape: toLandscape, actualOrientation: actualOrientation)
            self.rotationWatchdogTask?.cancel()
            self.rotationWatchdogTask = nil
            let currentHidden = self.prefersStatusBarHidden
            if self.lastObservedStatusBarHidden != currentHidden {
                self.lastObservedStatusBarHidden = currentHidden
                self.setNeedsStatusBarAppearanceUpdate()
            }
            self.setNeedsUpdateOfHomeIndicatorAutoHidden()
        }
    }
    @discardableResult private func recoverInterruptedRotationIfNeeded(reason: String) -> Bool {
        if fullscreenStage.isTransitioning {
            fullscreenStage.forceAbortAndRestore()
        }
        guard rotationCoordinator.isTransitioning else { return false }
        rotationGeneration += 1
        cancelRotationTasks()
        let landscape = VideoDetailRotationRecoveryPolicy().resolvesLandscape(
            interfaceOrientation: view.window?.windowScene?.effectiveGeometry.interfaceOrientation,
            fallbackBounds: view.bounds.size)
        rotationCoordinator.recover(
            isLandscape: landscape, isPortraitFullscreen: rotationCoordinator.isPortraitFullscreen)
        if isViewActive, !didPrepareForDismantle {
            setImmersivePlayback(shouldUseImmersiveChrome(for: view.bounds.size, isLandscapeFullscreen: landscape))
        }
        contentController.recoverStableLayout()
        contentController.markRotationRecovered(reason: reason)
        setNeedsStatusBarAppearanceUpdate()
        setNeedsUpdateOfHomeIndicatorAutoHidden()
        return true
    }
    private var resolvedLandscapeForRecovery: Bool {
        if isPortraitFeedPresentationActive
            && AdaptiveLayoutPolicy.isDuoUnfoldedInnerDisplay(
                containerSize: view.bounds.size, userInterfaceIdiom: traitCollection.userInterfaceIdiom)
        {
            return false
        }
        if AdaptiveLayoutPolicy.treatsLandscapeRotationAsSplitDetail(
            containerSize: view.bounds.size, traitCollection: traitCollection, adaptiveEnabled: true)
        {
            return rotationCoordinator.isLandscape
        }
        return VideoDetailRotationRecoveryPolicy().resolvesLandscape(
            interfaceOrientation: view.window?.windowScene?.effectiveGeometry.interfaceOrientation,
            fallbackBounds: view.bounds.size)
    }
    private func expectedPortraitInlinePlayerFrame(in portraitSize: CGSize, in hostView: UIView) -> CGRect {
        let model = contentController.contentModel
        let layout = VideoDetailShellLayout.resolve(
            bounds: CGRect(origin: .zero, size: portraitSize),
            safeAreaTop: model.rootSafeAreaInsets.top,
            safeAreaBottom: model.rootSafeAreaInsets.bottom,
            safeAreaLeading: 0,
            safeAreaTrailing: 0,
            videoAspectRatio: model.videoAspectRatio,
            currentPlayerHeight: nil,
            isPlaybackActive: true,
            isLandscape: false,
            isPortraitFullscreen: isPortraitFeedPresentationActive,
            fullscreenContentFrameSize: portraitSize,
            horizontalSizeClass: .compact
        )
        return view.convert(layout.playerFrame, to: hostView)
    }
    private func cancelRotationTasks() {
        rotationCompletionTask?.cancel()
        rotationCompletionTask = nil
        rotationWatchdogTask?.cancel()
        rotationWatchdogTask = nil
    }
    private func restoreSystemBackGestures() {
        guard let navigationController else { return }
        systemBackGestureDelegateLease.acquire(in: navigationController, owner: self)
        let gestures = [
            navigationController.interactivePopGestureRecognizer,
            navigationController.interactiveContentPopGestureRecognizer,
        ].compactMap { $0 }
        for gesture in gestures where !observedSystemBackGestures.contains(where: { $0 === gesture }) {
            gesture.addTarget(self, action: #selector(handleSystemBackGestureStateChanged(_:)))
            observedSystemBackGestures.append(gesture)
        }
    }
    private func releaseSystemBackGestureOwnership(preserveSuppressionDuringInteractiveTransition: Bool = false) {
        systemBackGestureDelegateLease.release()
        guard !preserveSuppressionDuringInteractiveTransition else { return }
        for gesture in observedSystemBackGestures {
            gesture.removeTarget(self, action: #selector(handleSystemBackGestureStateChanged(_:)))
        }
        observedSystemBackGestures.removeAll()
        awaitsSystemBackTransitionCompletion = false
        contentController.resetSystemBackGestureSuppression()
    }
    @objc private func handleSystemBackGestureStateChanged(_ gesture: UIGestureRecognizer) {
        switch gesture.state {
        case .began, .changed: contentController.setSystemBackGestureActive(true)
        case .ended, .cancelled, .failed:
            let hasOtherActiveBackGesture = observedSystemBackGestures.contains {
                $0 !== gesture && ($0.state == .began || $0.state == .changed)
            }
            guard !hasOtherActiveBackGesture else { return }
            if let coordinator = navigationController?.transitionCoordinator, !awaitsSystemBackTransitionCompletion {
                awaitsSystemBackTransitionCompletion = true
                coordinator.animate(alongsideTransition: nil) { [weak self] _ in
                    guard let self else { return }
                    self.awaitsSystemBackTransitionCompletion = false
                    self.contentController.setSystemBackGestureActive(false)
                }
            } else if !awaitsSystemBackTransitionCompletion {
                contentController.setSystemBackGestureActive(false)
            }
        default: break
        }
    }
    private func isSystemBackGesture(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let navigationController else { return false }
        return gestureRecognizer === navigationController.interactivePopGestureRecognizer
            || gestureRecognizer === navigationController.interactiveContentPopGestureRecognizer
    }
}

// MARK: - Home portrait player (Issue #78)

extension VideoDetailRotationBridgeViewController {
    fileprivate var isPortraitFeedPresentationActive: Bool {
        contentController.viewModel.isPortraitFeedPresentationActive
    }
    /// Portrait fullscreen is the portrait player's resting state. Leaving it for landscape, or a cancelled pop
    /// gesture that deactivated the rotation state, brings it back.
    fileprivate func reassertPortraitFeedPresentationIfNeeded() {
        guard isPortraitFeedPresentationActive, !rotationCoordinator.isPortraitFullscreen else { return }
        rotationCoordinator.setPortraitFullscreen(true)
    }
    /// The detail player's 竖屏 button, phone upright: back to the portrait player this page came from, or a
    /// new one starting with this video.
    fileprivate func enterPortraitFeedPresentationIfPossible() {
        let viewModel = contentController.viewModel
        let isEligibleForPortraitEntry =
            (viewModel.portraitFeed?.allowsVerticalPaging == true || viewModel.returnsToPortraitSwipeFeedOnPop)
            ? HomePortraitPlaybackPolicy.isPortraitSwipeFeedEligibleEnvironment(window: view.window)
            : HomePortraitPlaybackPolicy.isEligibleEnvironment(window: view.window)
        guard viewModel.canEnterPortraitFeedPresentation, !fullscreenStage.isActive,
            !rotationCoordinator.isAnyFullscreen, !rotationCoordinator.isTransitioning,
            isEligibleForPortraitEntry
        else { return }
        viewModel.enterPortraitFeedPresentation()
        guard isPortraitFeedPresentationActive else { return }
        let surfaceHost = contentController.contentModel.activeSurfaceHost
        surfaceHost?.attachPortraitFeedPagingIfNeeded()
        setImmersivePlayback(true)
        syncPortraitFeedDarkBarAppearance()
        rotationCoordinator.setPortraitFullscreen(true)
        contentController.recoverStableLayout()
        updateOrientationLock()
        setNeedsStatusBarAppearanceUpdate()
        setNeedsUpdateOfHomeIndicatorAutoHidden()
    }
    /// In portrait playback, allow left-edge pop always, and allow full-width `interactiveContentPop` when
    /// `portraitNativeSwipeBackEnabled` is on (yielding horizontal surface swipes from seeking to native swipe-back).
    fileprivate func portraitFeedAllowsSystemBackGesture(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let navigationController,
            !fullscreenStage.isActive, !rotationCoordinator.isSystemRotationTransitioning,
            navigationController.viewControllers.count > 1, navigationController.transitionCoordinator == nil,
            contentController.contentModel.activeSurfaceHost?.isScreenLocked != true
        else { return false }
        let isEdgeBackGesture = gestureRecognizer === navigationController.interactivePopGestureRecognizer
        let isContentBackGesture = gestureRecognizer === navigationController.interactiveContentPopGestureRecognizer
        return PlayerPortraitNativeSwipeBackPolicy.allowsPortraitSystemBackGesture(
            isEdgeBackGesture: isEdgeBackGesture,
            isContentBackGesture: isContentBackGesture,
            nativeSwipeBackEnabled: libraryStore.portraitNativeSwipeBackEnabled)
    }

    private func isTouchInsidePortraitSystemBackExclusion(_ touch: UITouch) -> Bool {
        var cursor = touch.view
        while let current = cursor, current !== view {
            if current is UIControl { return true }
            if let scrollView = current as? UIScrollView,
                VideoDetailHorizontalTabSwipeController.isHorizontallyScrollable(scrollView)
            {
                return true
            }
            cursor = current.superview
        }
        return containsVisibleBackExclusionRegion(at: touch.location(in: view), in: view)
    }

    private func containsVisibleBackExclusionRegion(at pointInSelf: CGPoint, in root: UIView) -> Bool {
        var stack = root.subviews
        while let current = stack.popLast() {
            guard !current.isHidden, current.alpha > 0.01 else { continue }
            if current is PlayerSystemBackExclusionRegionView {
                if current.convert(current.bounds, to: view).contains(pointInSelf) { return true }
                continue
            }
            stack.append(contentsOf: current.subviews)
        }
        return false
    }
}

extension VideoDetailRotationBridgeViewController: VideoDetailRotationBridgeDelegate {
    func requestVideoDetailFullscreen() { requestFullscreen() }
    func requestVideoDetailExitFullscreen() { requestExitFullscreen() }
    func navigateBackFromVideoDetail() { handleBackButton() }
}

extension VideoDetailRotationBridgeViewController: UIGestureRecognizerDelegate {
    private var effectiveSwipeTabSwitchEnabledForSystemBack: Bool {
        contentController.isSwipeTabSwitchEnabled && !contentController.isTwoColumnSplitActive
    }
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard isSystemBackGesture(gestureRecognizer) else { return true }
        if isPortraitFeedPresentationActive {
            guard portraitFeedAllowsSystemBackGesture(gestureRecognizer), let navigationController else { return false }
            let isEdgeBackGesture = gestureRecognizer === navigationController.interactivePopGestureRecognizer
            let isContentBackGesture = gestureRecognizer === navigationController.interactiveContentPopGestureRecognizer
            let pan = gestureRecognizer as? UIPanGestureRecognizer
            let allows = PlayerPortraitNativeSwipeBackPolicy.shouldBeginPortraitSystemBackGesture(
                isEdgeBackGesture: isEdgeBackGesture,
                isContentBackGesture: isContentBackGesture,
                nativeSwipeBackEnabled: libraryStore.portraitNativeSwipeBackEnabled,
                velocity: pan?.velocity(in: navigationController.view),
                translation: pan?.translation(in: navigationController.view))
            if allows { contentController.markSystemBackGestureShouldBegin() }
            return allows
        }
        guard !rotationCoordinator.isAnyFullscreen else { return false }
        guard !contentController.hasActiveSplitColumnOverlay else { return false }
        guard let navigationController, navigationController.viewControllers.count > 1,
            navigationController.transitionCoordinator == nil
        else { return false }
        let pan = gestureRecognizer as? UIPanGestureRecognizer
        let velocity = pan?.velocity(in: navigationController.view)
        let translation = pan?.translation(in: navigationController.view)
        let isEdgeBackGesture = gestureRecognizer === navigationController.interactivePopGestureRecognizer
        guard
            VideoDetailTabSwipeNavigationPolicy.shouldBeginSystemBackGesture(
                swipeTabSwitchEnabled: effectiveSwipeTabSwitchEnabledForSystemBack,
                selectedTab: contentController.currentSelectedContentTab,
                defaultContentTab: contentController.defaultContentTab, velocity: velocity, translation: translation,
                isEdgeBackGesture: isEdgeBackGesture)
        else { return false }
        contentController.finalizeActiveTabSwipeIfNeeded()
        contentController.markSystemBackGestureShouldBegin()
        return true
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard isSystemBackGesture(gestureRecognizer) else { return true }
        if isPortraitFeedPresentationActive {
            guard portraitFeedAllowsSystemBackGesture(gestureRecognizer) else { return false }
            if let navigationController,
                gestureRecognizer === navigationController.interactiveContentPopGestureRecognizer,
                isTouchInsidePortraitSystemBackExclusion(touch)
            {
                return false
            }
            return true
        }
        guard !rotationCoordinator.isAnyFullscreen else { return false }
        guard !contentController.hasActiveSplitColumnOverlay else { return false }
        guard
            VideoDetailTabSwipeNavigationPolicy.allowsSystemBackGesture(
                swipeTabSwitchEnabled: effectiveSwipeTabSwitchEnabledForSystemBack,
                selectedTab: contentController.currentSelectedContentTab,
                defaultContentTab: contentController.defaultContentTab)
        else { return false }
        return !contentController.playerFrame.contains(touch.location(in: view))
    }
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        guard let navigationController, gestureRecognizer === navigationController.interactivePopGestureRecognizer,
            !rotationCoordinator.isAnyFullscreen, !contentController.hasActiveSplitColumnOverlay,
            VideoDetailTabSwipeNavigationPolicy.allowsSystemBackGesture(
                swipeTabSwitchEnabled: effectiveSwipeTabSwitchEnabledForSystemBack,
                selectedTab: contentController.currentSelectedContentTab,
                defaultContentTab: contentController.defaultContentTab),
            let scrollView = otherGestureRecognizer.view as? UIScrollView,
            otherGestureRecognizer === scrollView.panGestureRecognizer, scrollView.isDescendant(of: view),
            !VideoDetailHorizontalTabSwipeController.isHorizontallyScrollable(scrollView)
        else { return false }
        return true
    }
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        if isSystemBackGesture(gestureRecognizer) || isSystemBackGesture(otherGestureRecognizer) {
            return isSystemBackGesture(gestureRecognizer) && isSystemBackGesture(otherGestureRecognizer)
        }
        return false
    }
}
