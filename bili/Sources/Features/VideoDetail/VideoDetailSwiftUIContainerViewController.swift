import AVKit
import Combine
import CoreGraphics
import SwiftUI
import UIKit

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
