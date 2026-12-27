import AVFoundation
import Combine
import Foundation
import SwiftUI

enum BiliPlayerPresentation: Equatable {
    case fullScreen
    case embedded
}

enum BiliPlaybackRate: Double, CaseIterable, Identifiable {
    case x075 = 0.75
    case x10 = 1.0
    case x125 = 1.25
    case x15 = 1.5
    case x20 = 2.0
    var id: Double { rawValue }
    var title: String { rawValue == 1.0 ? "1.0x" : "\(rawValue.formatted(.number.precision(.fractionLength(0...2))))x" }
}

enum BiliPlayerControlLayout: Equatable {
    case standard
    case live
    case livePiliPod
    var showsProgress: Bool { self == .standard }
    var showsPlaybackToggle: Bool { self == .standard || self == .livePiliPod }
    var showsTimeLabel: Bool { self == .standard }
    var isLive: Bool { self == .live || self == .livePiliPod }
}

struct BiliPlayerViewConfiguration {
    var presentation: BiliPlayerPresentation = .fullScreen
    var showsNavigationChrome = true
    var showsPlaybackControls = true
    var allowsDoubleTapPlaybackToggle = true
    var showsStartupLoadingIndicator = true
    var pausesOnDisappear = true
    var surfaceOverlay: AnyView? = nil
    var controlsLeadingAccessory: AnyView? = nil
    var controlsAccessory: AnyView? = nil
    var controlsCenterAccessory: AnyView? = nil
    var topLeadingControlsAccessory: AnyView? = nil
    var showsMoreControls = true
    var controlLayout: BiliPlayerControlLayout = .standard
    var moreControlsContent: AnyView? = nil
    var replacesStandardMoreControls = false
    var controlsBottomLift: CGFloat = 0
    var controlsHorizontalInset: CGFloat = 0
    var isDanmakuEnabled = true
    var onToggleDanmaku: (() -> Void)? = nil
    var onShowDanmakuSettings: (() -> Void)? = nil
    var isSecondaryControlsPresented = false
    var durationHint: TimeInterval? = nil
    var embeddedAspectRatio: CGFloat = 16 / 9
    var ignoresContainerSafeArea = true
    var keepsPlayerSurfaceStable = false
    var fullscreenMode: PlayerFullscreenMode? = nil
    var isLayoutTransitioning = false
    var usesLiveSurfaceDuringLayoutTransition = false
    var disablesSurfaceImplicitLayoutAnimations = false
    var showsRotationTransitionSnapshot = true
    var onPrepareForUserSeek: ((Double) -> Void)? = nil
    var onRequestFullscreen: (() -> Void)? = nil
    var onExitFullscreen: (() -> Void)? = nil
    var allowsPlaybackActivation: (() -> Bool)? = nil
    var isFullscreenActive: Bool { fullscreenMode != nil }
    var canToggleFullscreen: Bool { isFullscreenActive ? onExitFullscreen != nil : onRequestFullscreen != nil }
    func configuration() -> BiliPlayerViewConfiguration { self }
}

typealias BiliPlayerViewOptions = BiliPlayerViewConfiguration

struct BiliPlayerViewRenderContext {
    let viewModel: PlayerStateViewModel
    let surfaceState: PlayerSurfaceStateModel
    let playbackControlsVisibility: PlayerPlaybackControlsVisibilityModel
    let rotationTransitionSnapshotModel, seekTransitionSnapshotModel: PlayerRotationTransitionSnapshotModel
    let appBackgroundRecoverySnapshotModel: PlayerRotationTransitionSnapshotModel
    let rotationFallbackCoverURL: URL?
    let speedBoostModel: PlayerSpeedBoostModel
    let seekPreviewModel: PlayerSeekPreviewModel
    let seekPreviewAPI: BiliAPIClient?
    let seekPreviewContext: PlayerSeekPreviewContext?
    let configuration: BiliPlayerViewConfiguration
    let isPictureInPictureEnabled: Bool
    let holdCurrentFrameForSeek: () -> Void
    let prepareUserSeekWarmup: (Double, Bool) -> Void
    let resetPreparedScrubProgress: () -> Void
}

struct BiliPlayerViewRenderState {
    let controlMetrics: PlayerNativeControlMetrics
    let visibilityActions: BiliPlayerPlaybackControlsVisibilityActions
    let speedBoostActions: BiliPlayerSpeedBoostActions
    let showsActivePlaybackControls, showsPlayerLoadingChrome, showsInlineLoadingProgress: Bool
    init(
        context: BiliPlayerViewRenderContext, verticalSizeClass: UserInterfaceSizeClass?, containerSize: CGSize = .zero,
        horizontalSizeClass: UserInterfaceSizeClass? = nil) {
        let cfg = context.configuration
        controlMetrics = PlayerNativeControlMetrics.adaptive(
            for: containerSize, horizontalSizeClass: horizontalSizeClass, verticalSizeClass: verticalSizeClass,
            isFullscreen: cfg.isFullscreenActive || cfg.presentation == .fullScreen,
            isLandscapeFullscreen: cfg.fullscreenMode?.isLandscape == true, isLive: cfg.controlLayout.isLive)
        let visibility = BiliPlayerPlaybackControlsVisibilityActions(
            playbackControlsVisibility: context.playbackControlsVisibility, configuration: cfg)
        visibilityActions = visibility
        speedBoostActions = BiliPlayerSpeedBoostActions(
            viewModel: context.viewModel, surfaceState: context.surfaceState, speedBoostModel: context.speedBoostModel,
            visibilityActions: visibility)
        showsActivePlaybackControls = cfg.showsPlaybackControls && context.playbackControlsVisibility.isVisible
        showsPlayerLoadingChrome = (context.surfaceState.isPreparing || context.surfaceState.isBuffering)
            && !context.surfaceState.hasPresentedPlayback && cfg.showsStartupLoadingIndicator
        showsInlineLoadingProgress = context.surfaceState.hasPresentedPlayback
            && (context.surfaceState.isBuffering || context.surfaceState.isUserSeeking)
    }
}

@MainActor private final class PlayerViewModelBox: ObservableObject {
    let viewModel: PlayerStateViewModel
    init(viewModel: PlayerStateViewModel) { self.viewModel = viewModel }
}

struct BiliPlayerView: View {
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @EnvironmentObject private var dependencies: AppDependencies
    @StateObject private var viewModelBox: PlayerViewModelBox
    @StateObject private var surfaceState: PlayerSurfaceStateModel
    @StateObject private var playbackControlsVisibility = PlayerPlaybackControlsVisibilityModel()
    @StateObject private var rotationTransitionSnapshotModel = PlayerRotationTransitionSnapshotModel()
    @StateObject private var seekTransitionSnapshotModel = PlayerRotationTransitionSnapshotModel()
    @StateObject private var appBackgroundRecoverySnapshotModel = PlayerRotationTransitionSnapshotModel()
    @StateObject private var speedBoostModel = PlayerSpeedBoostModel()
    @StateObject private var seekPreviewBox = PlayerSeekPreviewModelBox()
    @StateObject private var playbackProgressCoordinator = PlayerPlaybackProgressCoordinator()
    @State private var lastPreparedScrubProgress = -1.0
    @State private var pictureInPictureEnabledOverride: Bool?
    @StateObject private var progressReporter = PlayerPlaybackProgressReporter()
    private let historyVideo: VideoItem?
    private let historyCID: Int?
    private let historyDuration: TimeInterval?
    private let configuration: BiliPlayerViewConfiguration
    private var viewModel: PlayerStateViewModel { viewModelBox.viewModel }
    private var libraryStore: LibraryStore { dependencies.libraryStore }
    init(viewModel: PlayerStateViewModel, historyVideo: VideoItem? = nil, historyCID: Int? = nil,
        duration: TimeInterval? = nil, presentation: BiliPlayerPresentation = .fullScreen,
        showsNavigationChrome: Bool = true, showsPlaybackControls: Bool = true,
        showsStartupLoadingIndicator: Bool = true, pausesOnDisappear: Bool = true, surfaceOverlay: AnyView? = nil,
        controlsAccessory: AnyView? = nil, topLeadingControlsAccessory: AnyView? = nil, controlsBottomLift: CGFloat = 0,
        isDanmakuEnabled: Bool = true, onToggleDanmaku: (() -> Void)? = nil, onShowDanmakuSettings: (() -> Void)? = nil,
        isSecondaryControlsPresented: Bool = false, embeddedAspectRatio: CGFloat = 16 / 9,
        ignoresContainerSafeArea: Bool = true, keepsPlayerSurfaceStable: Bool = false,
        fullscreenMode: PlayerFullscreenMode? = nil, isLayoutTransitioning: Bool = false,
        usesLiveSurfaceDuringLayoutTransition: Bool = false, disablesSurfaceImplicitLayoutAnimations: Bool = false,
        showsRotationTransitionSnapshot: Bool = true, onPrepareForUserSeek: ((Double) -> Void)? = nil,
        onRequestFullscreen: (() -> Void)? = nil, onExitFullscreen: (() -> Void)? = nil,
        allowsPlaybackActivation: (() -> Bool)? = nil) {
        self.historyVideo = historyVideo
        self.historyCID = historyCID
        self.historyDuration = historyVideo?.duration.map(TimeInterval.init)
        self.configuration = BiliPlayerViewConfiguration(
            presentation: presentation, showsNavigationChrome: showsNavigationChrome,
            showsPlaybackControls: showsPlaybackControls, showsStartupLoadingIndicator: showsStartupLoadingIndicator,
            pausesOnDisappear: pausesOnDisappear, surfaceOverlay: surfaceOverlay, controlsAccessory: controlsAccessory,
            topLeadingControlsAccessory: topLeadingControlsAccessory, controlsBottomLift: controlsBottomLift,
            isDanmakuEnabled: isDanmakuEnabled, onToggleDanmaku: onToggleDanmaku,
            onShowDanmakuSettings: onShowDanmakuSettings, isSecondaryControlsPresented: isSecondaryControlsPresented,
            durationHint: duration, embeddedAspectRatio: embeddedAspectRatio,
            ignoresContainerSafeArea: ignoresContainerSafeArea, keepsPlayerSurfaceStable: keepsPlayerSurfaceStable,
            fullscreenMode: fullscreenMode, isLayoutTransitioning: isLayoutTransitioning,
            usesLiveSurfaceDuringLayoutTransition: usesLiveSurfaceDuringLayoutTransition,
            disablesSurfaceImplicitLayoutAnimations: disablesSurfaceImplicitLayoutAnimations,
            showsRotationTransitionSnapshot: showsRotationTransitionSnapshot,
            onPrepareForUserSeek: onPrepareForUserSeek, onRequestFullscreen: onRequestFullscreen,
            onExitFullscreen: onExitFullscreen, allowsPlaybackActivation: allowsPlaybackActivation)
        _viewModelBox = StateObject(wrappedValue: PlayerViewModelBox(viewModel: viewModel))
        _surfaceState = StateObject(wrappedValue: PlayerSurfaceStateModel(viewModel: viewModel))
    }
    var body: some View {
        let isPictureInPictureEnabled = pictureInPictureEnabledOverride ?? libraryStore.pictureInPictureEnabled
        let context = BiliPlayerViewRuntimeContextBuilder(
            dependencies: dependencies, libraryStore: libraryStore, viewModel: viewModel, surfaceState: surfaceState,
            playbackControlsVisibility: playbackControlsVisibility,
            rotationTransitionSnapshotModel: rotationTransitionSnapshotModel,
            seekTransitionSnapshotModel: seekTransitionSnapshotModel,
            appBackgroundRecoverySnapshotModel: appBackgroundRecoverySnapshotModel, speedBoostModel: speedBoostModel,
            seekPreviewModel: seekPreviewBox.model, playbackProgressCoordinator: playbackProgressCoordinator,
            progressReporter: progressReporter, historyVideo: historyVideo, historyCID: historyCID,
            historyDuration: historyDuration, configuration: configuration,
            isPictureInPictureEnabled: isPictureInPictureEnabled, videoGravity: viewModel.videoAspectMode.videoGravity,
            holdCurrentFrameForSeek: holdCurrentFrameForSeek, prepareUserSeekWarmup: prepareUserSeekWarmupIfNeeded,
            resetPreparedScrubProgress: { lastPreparedScrubProgress = -1 }).context
        let state = BiliPlayerViewRenderState(context: context.renderContext, verticalSizeClass: verticalSizeClass)
        let surface = BiliPlayerViewContent(
            context: context.renderContext, renderState: state,
            hidesLockedSpeedBoostIndicator: libraryStore.hidesLockedSpeedBoostIndicator
        ).environment(\.playerNativeControlMetrics, state.controlMetrics)
        hostedSurface(surface).biliPlayerLifecycle(
                isFullscreenActive: configuration.isFullscreenActive, presentation: configuration.presentation,
                isLayoutTransitioning: configuration.isLayoutTransitioning,
                isSecondaryControlsPresented: configuration.isSecondaryControlsPresented,
                isPictureInPictureEnabled: isPictureInPictureEnabled, actions: context.lifecycleActions)
            .onReceive(libraryStore.$pictureInPictureEnabled.removeDuplicates()) { enabled in
                if pictureInPictureEnabledOverride != enabled { pictureInPictureEnabledOverride = enabled }
            }
            .onChange(of: surfaceState.isUserSeeking) { _, isUserSeeking in
                updateSeekTransitionSnapshot(isUserSeeking: isUserSeeking)
            }
    }
    @ViewBuilder private func hostedSurface<S: View>(_ playerSurface: S) -> some View {
        if configuration.keepsPlayerSurfaceStable {
            playerSurface.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center).clipped()
        } else if configuration.presentation == .embedded {
            Color.black.aspectRatio(max(configuration.embeddedAspectRatio, 0.3), contentMode: .fit)
                .overlay { playerSurface }.clipped()
        } else if configuration.showsNavigationChrome {
            fullscreenContainer(playerSurface).navigationTitle(viewModel.title).navigationBarTitleDisplayMode(.inline)
        } else { fullscreenContainer(playerSurface) }
    }
    @ViewBuilder private func fullscreenContainer<S: View>(_ playerSurface: S) -> some View {
        let base = playerSurface.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        if configuration.ignoresContainerSafeArea { base.ignoresSafeArea() } else { base }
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
            return }
        seekTransitionSnapshotModel.hold(hasPresentedPlayback: surfaceState.hasPresentedPlayback,
            surfaceLayoutGeneration: viewModel.surfaceLayoutGeneration) { viewModel.makePlaybackTransitionSnapshot() }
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

private struct BiliPlayerViewContent: View {
    @Environment(\.playerNativeControlMetrics) private var metrics
    @Environment(\.appContentColorScheme) private var appContentColorScheme
    @Environment(\.colorScheme) private var inheritedColorScheme
    let context: BiliPlayerViewRenderContext
    let renderState: BiliPlayerViewRenderState
    let hidesLockedSpeedBoostIndicator: Bool
    @State private var isMoreControlsPresented = false
    @State private var showsRateChoices = false
    @StateObject private var screenLockModel = PlayerFullscreenScreenLockModel()
    @State private var isScreenLocked = false
    var body: some View {
        let state = surfaceChromeState
        ZStack(alignment: .bottom) {
            surfaceGestureLayer.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center).background(.black)
                .zIndex(0)
            BiliPlayerSurfaceOverlayLayer(
                state: state, speedBoostModel: context.speedBoostModel, seekPreviewModel: context.seekPreviewModel,
                hidesLockedSpeedBoostIndicator: hidesLockedSpeedBoostIndicator,
                onUnlockSpeedBoost: renderState.speedBoostActions.unlock)
            BiliPlayerControlsOverlayLayer(state: state, playbackControls: AnyView(playbackControls),
                scrubState: context.seekPreviewModel.scrubState)
            PlayerFullscreenScreenLockOverlay(
                isFullscreenActive: context.configuration.isFullscreenActive,
                isLocked: isScreenLocked,
                isUnlockButtonVisible: screenLockModel.isUnlockButtonVisible,
                showsPlaybackControls: renderState.showsActivePlaybackControls && !isScreenLocked,
                playbackControlsOpacity: context.playbackControlsVisibility.opacity,
                playbackControlsAllowsHitTesting: context.playbackControlsVisibility.acceptsHitTesting,
                onToggleLock: toggleFullscreenScreenLock
            ).zIndex(9)
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center).background(.black)
            .onReceive(context.viewModel.$isFullscreenScreenLocked.removeDuplicates()) { locked in
                if isScreenLocked != locked { isScreenLocked = locked }
                if !locked { screenLockModel.reset() }
            }
            .onReceive(context.viewModel.$playbackRate.removeDuplicates()) { rate in
                context.speedBoostModel.clearLockedStateIfRateChangedManually(to: rate)
            }
            .onChange(of: context.configuration.isFullscreenActive) { _, active in
                if !active { resetFullscreenScreenLock() }
            }
            .onDisappear { resetFullscreenScreenLock() }
            .playerOfflineNotice(isBuffering: state.isBuffering, bottomInset: state.contentInsets.bottom)
            .sheet(isPresented: $isMoreControlsPresented) {
                let resolvedScheme = AppSheetAppearancePolicy.resolvedColorScheme(
                    appContentColorScheme: appContentColorScheme,
                    inheritedColorScheme: inheritedColorScheme
                )
                BiliPlayerMoreControlsSheet(viewModel: context.viewModel, configuration: context.configuration,
                    showsRateChoices: $showsRateChoices).softTopScrollEdgeContainer()
                    .appSynchronizedSheetAppearance(colorScheme: resolvedScheme)
            }
    }
    private var surfaceGestureLayer: some View {
        let cfg = context.configuration
        let surface = VideoSurfaceView(
            viewModel: context.viewModel, prefersNativePlaybackControls: NativePlaybackControlsExperiment.stored(),
            isPictureInPictureEnabled: context.isPictureInPictureEnabled,
            showsNativePlaybackControls: NativePlaybackControlsExperiment.usesSystemPlaybackControlsUI(),
            enablesNativeSurfaceGestures: NativePlaybackControlsExperiment.usesNativeSurfaceGestureController(),
            disablesImplicitLayoutAnimations: cfg.isLayoutTransitioning || cfg.disablesSurfaceImplicitLayoutAnimations,
            usesLiveSurfaceDuringLayoutTransition: cfg.usesLiveSurfaceDuringLayoutTransition,
            isLayoutTransitioningForSurfaceHandoff: cfg.isLayoutTransitioning).environment(\.colorScheme, .dark)
        return BiliPlayerSurfaceGestureLayerHost(content: surface, visibilityActions: renderState.visibilityActions,
            speedBoostActions: renderState.speedBoostActions, viewModel: context.viewModel,
            allowsDoubleTapPlaybackToggle: cfg.allowsDoubleTapPlaybackToggle,
            seekPreviewModel: context.seekPreviewModel, seekPreviewAPI: context.seekPreviewAPI,
            seekPreviewContext: context.seekPreviewContext, holdCurrentFrameForSeek: context.holdCurrentFrameForSeek,
            prepareUserSeekWarmup: context.prepareUserSeekWarmup,
            resetPreparedScrubProgress: context.resetPreparedScrubProgress,
            isFullscreenActive: cfg.isFullscreenActive,
            isScreenLocked: isScreenLocked,
            onLockedSingleTap: { screenLockModel.toggleUnlockButtonVisibility() })
    }
    private func toggleFullscreenScreenLock() {
        Haptics.light()
        if isScreenLocked {
            isScreenLocked = false
            context.viewModel.setFullscreenScreenLocked(false)
            screenLockModel.hideUnlockButton(animated: true)
            renderState.visibilityActions.showAndSchedule()
            AccessibilityNotification.Announcement("已解除屏幕锁定").post()
        } else {
            isMoreControlsPresented = false
            isScreenLocked = true
            context.viewModel.setFullscreenScreenLocked(true)
            context.playbackControlsVisibility.hide(animated: true)
            screenLockModel.showUnlockButtonAndScheduleAutoHide(animated: true)
            AccessibilityNotification.Announcement("已锁定屏幕").post()
        }
    }
    private func resetFullscreenScreenLock() {
        if isScreenLocked { isScreenLocked = false }
        if context.viewModel.isFullscreenScreenLocked { context.viewModel.setFullscreenScreenLocked(false) }
        screenLockModel.reset()
    }
    @ViewBuilder private var playbackControls: some View {
        if NativePlaybackControlsExperiment.usesCustomControlsOverlay() {
            let actions = BiliPlayerNativeControlsActionBuilder(
                viewModel: context.viewModel, configuration: context.configuration,
                visibilityActions: renderState.visibilityActions, seekPreviewModel: context.seekPreviewModel,
                seekPreviewAPI: context.seekPreviewAPI, seekPreviewContext: context.seekPreviewContext,
                holdCurrentFrameForSeek: context.holdCurrentFrameForSeek,
                prepareUserSeekWarmup: context.prepareUserSeekWarmup,
                resetPreparedScrubProgress: context.resetPreparedScrubProgress).actions
            BiliPlayerNativeControlsHost(context: context, renderState: renderState, actions: actions)
        }
    }
    private var surfaceChromeState: BiliPlayerSurfaceChromeState {
        let cfg = context.configuration
        let moreButton = Button {
            showsRateChoices = false
            isMoreControlsPresented = true
        } label: {
            Image(systemName: "gear")
                .font(.system(size: PlayerControlIcon.pointSize("gear", base: metrics.iconSize), weight: .semibold))
                .imageScale(.medium)
                .foregroundStyle(.white).frame(width: metrics.controlHeight, height: metrics.controlHeight)
        }.biliPlayerCompactGlassCircle(metrics: metrics).accessibilityLabel("更多播放设置")
            .accessibilityIdentifier("ui.player.more")
        return BiliPlayerSurfaceChromeState(presentation: cfg.presentation, surfaceOverlay: cfg.surfaceOverlay,
            rotationSnapshot: context.rotationTransitionSnapshotModel.snapshot,
            seekSnapshot: context.seekTransitionSnapshotModel.snapshot,
            appBackgroundRecoverySnapshot: context.appBackgroundRecoverySnapshotModel.snapshot,
            rotationFallbackCoverURL: context.rotationFallbackCoverURL,
            rotationSnapshotOpacity: context.rotationTransitionSnapshotModel.opacity,
            seekSnapshotOpacity: context.seekTransitionSnapshotModel.opacity,
            appBackgroundRecoverySnapshotOpacity: context.appBackgroundRecoverySnapshotModel.opacity,
            constrainsRotationSnapshotToVideoAspect: cfg.isFullscreenActive || cfg.isLayoutTransitioning,
            showsPlayerLoadingChrome: renderState.showsPlayerLoadingChrome,
            isBuffering: context.surfaceState.isBuffering, isPlaying: context.surfaceState.isPlaying,
            hasPresentedPlayback: context.surfaceState.hasPresentedPlayback,
            showsInlineLoadingProgress: renderState.showsInlineLoadingProgress,
            isUserSeeking: context.surfaceState.isUserSeeking,
            showsActivePlaybackControls: renderState.showsActivePlaybackControls && !isScreenLocked,
            playbackControlsOpacity: isScreenLocked ? 0 : context.playbackControlsVisibility.opacity,
            playbackControlsAllowsHitTesting: !isScreenLocked && context.playbackControlsVisibility.acceptsHitTesting,
            topLeadingControlsAccessory: cfg.topLeadingControlsAccessory, topCenterControlsAccessory: nil,
            topTrailingControlsAccessory: cfg.showsMoreControls ? AnyView(moreButton) : nil,
            isFullscreenActive: cfg.isFullscreenActive, controlsBottomLift: cfg.controlsBottomLift,
            controlsHorizontalInset: cfg.controlsHorizontalInset, contentInsets: EdgeInsets(),
            errorMessage: context.surfaceState.errorMessage,
            recentSponsorBlockSkipNotice: context.surfaceState.recentSponsorBlockSkipNotice,
            onUndoSponsorBlockSkip: { context.viewModel.undoRecentSponsorBlockSkip() },
            onRetryPlayback: { context.viewModel.retryPlaybackFromError() })
    }
}

private struct BiliPlayerMoreControlsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(LibraryStore.self) private var libraryStore
    @AppStorage(PlaybackRecoveryTestSettings.showsPlayerMenuEntryKey) private var showsRecoveryTestEntry = false
    @AppStorage(PlaybackDeveloperMenuPolicy.showsPlayerDebugEntriesKey) private var showsPlayerDebugEntries = false
    @ObservedObject var viewModel: PlayerStateViewModel
    @ObservedObject private var diagnosticsStore: PlayerDiagnosticsStore
    let configuration: BiliPlayerViewConfiguration
    @Binding var showsRateChoices: Bool
    init(
        viewModel: PlayerStateViewModel,
        configuration: BiliPlayerViewConfiguration,
        showsRateChoices: Binding<Bool>
    ) {
        self.viewModel = viewModel
        self._diagnosticsStore = ObservedObject(wrappedValue: viewModel.diagnosticsStore)
        self.configuration = configuration
        self._showsRateChoices = showsRateChoices
    }
    var body: some View {
        NavigationStack {
            List {
                if let moreControlsContent = configuration.moreControlsContent { moreControlsContent }
                if showsRateChoices {
                    ForEach(BiliPlaybackRate.allCases) { rate in
                        let isSelected = rate == viewModel.playbackRate
                        Button {
                            viewModel.setPlaybackRate(rate)
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "speedometer").foregroundStyle(.secondary).frame(width: 22)
                                Text(rate.title).foregroundStyle(.primary)
                                Spacer(minLength: 8)
                                if isSelected {
                                    Image(systemName: "checkmark").font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(appTintColor).accessibilityHidden(true)
                                }
                            }.contentShape(Rectangle())
                        }.accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                } else if !configuration.replacesStandardMoreControls {
                    if configuration.onShowDanmakuSettings != nil || configuration.onToggleDanmaku != nil {
                        Button {
                            dismiss()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                if let onShow = configuration.onShowDanmakuSettings {
                                    onShow()
                                } else { configuration.onToggleDanmaku?() }
                            }
                        } label: {
                            Label {
                                Text("弹幕设置").foregroundStyle(.primary)
                            } icon: {
                                Image(systemName: "text.bubble").foregroundStyle(.secondary)
                            }
                        }
                    }
                    Button {
                        showsRateChoices = true
                    } label: {
                        HStack {
                            Label {
                                Text("倍速").foregroundStyle(.primary)
                            } icon: {
                                Image(systemName: "speedometer").foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(viewModel.playbackRate.title).foregroundStyle(.secondary)
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    Section {
                        PlayerVideoDisplaySelectorsSection(viewModel: viewModel, style: .sheet)
                            .listRowInsets(EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14))
                    }
                    Label {
                        Text("视频格式：\(videoFormatTitle)").foregroundStyle(.secondary)
                    } icon: {
                        Image(systemName: "film").foregroundStyle(.secondary)
                    }
                    Label {
                        Text("解码：\(decodeTitle)").foregroundStyle(.secondary)
                    } icon: {
                        Image(systemName: "cpu").foregroundStyle(.secondary)
                    }
                    if PlaybackDeveloperMenuPolicy.showsDebugControls(
                        showsPlayerDebugEntries: showsPlayerDebugEntries, showsRecoveryTestEntry: showsRecoveryTestEntry
                    ) {
                        Toggle(isOn: Binding(get: { libraryStore.playerPerformanceOverlayEnabled },
                                set: { libraryStore.setPlayerPerformanceOverlayEnabled($0) })
                        ) {
                            Label {
                                Text("播放性能诊断").foregroundStyle(.primary)
                            } icon: {
                                Image(systemName: "waveform.path.ecg.rectangle").foregroundStyle(.secondary)
                            }
                        }
                        Toggle(isOn: Binding(get: { libraryStore.playerControlEdgeScrimEnabled },
                                set: { libraryStore.setPlayerControlEdgeScrimEnabled($0) })
                        ) {
                            Label {
                                Text("播放控件边缘遮罩").foregroundStyle(.primary)
                            } icon: {
                                Image(systemName: "rectangle.topthird.inset.filled").foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }.foregroundStyle(.primary)
                .listStyle(.insetGrouped)
                .navigationTitle(showsRateChoices ? "倍速" : (configuration.replacesStandardMoreControls ? "更多设置" : "播放设置"))
                .navigationBarTitleDisplayMode(.inline)
                .softTopScrollEdgeContainer()
                .nativeBottomScrollEdgeBlur(isEnabled: false)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        if showsRateChoices {
                            AppSheetBackButton { showsRateChoices = false }
                        } else {
                            AppSheetCloseButton { dismiss() }
                        }
                    }
                }
                .toolbarVisibility(.hidden, for: .bottomBar)
        }.appNativeNonVideoSheetSizing(kind: .shortContent, wideSizing: .form)
    }
    private var decodeTitle: String {
        let diagnostics = diagnosticsStore.engineDiagnostics
        var parts = [diagnostics.decodePath.title]
        if diagnostics.hardwareDecodeRequested { parts.append("硬解") }
        if let compat = diagnostics.isHardwareDecodeCompatible { parts.append(compat ? "硬解兼容" : "硬解不兼容") }
        return parts.joined(separator: " · ")
    }
    private var videoFormatTitle: String {
        let diagnostics = diagnosticsStore.engineDiagnostics
        let codecName = diagnostics.codec.flatMap { codec -> String? in
            guard !codec.isEmpty else { return nil }
            switch codec.uppercased() {
            case "AVC": return "H.264 / AVC"
            case "HEVC": return "HEVC / H.265"
            default: return codec
            }
        }
        let dynamicRange: String? = switch diagnostics.dynamicRange {
            case .sdr: nil
            case .hdr10: "HDR"
            case .hlg: "HLG"
            case .dolbyVision: "杜比视界"
            }
        let parts = [codecName, diagnostics.resolution, diagnostics.frameRate, dynamicRange]
            .compactMap { $0?.isEmpty == false ? $0 : nil }
        if !parts.isEmpty { return parts.joined(separator: " · ") }
        return diagnostics.compactDescription.isEmpty ? "未知" : diagnostics.compactDescription
    }
}
