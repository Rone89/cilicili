import AVFoundation
import Combine
import Foundation
import OSLog
import SwiftUI
import UIKit

@MainActor protocol PlayerSurfaceHosting: AnyObject {
    var surfaceView: UIView { get }
    var isRotationChromePrewarmed: Bool { get }
    func attach(to parent: UIViewController)
    func setPlayerViewModel(_ playerViewModel: PlayerStateViewModel)
    func setVideoGravity(_ gravity: AVLayerVideoGravity)
    func setVideoAspectRatio(_ aspectRatio: CGFloat)
    func setLandscape(_ landscape: Bool)
    func setPortraitFullscreen(_ active: Bool)
    func setBareSurfaceTransitionActive(_ active: Bool, retainsChromeTree: Bool)
    func requestPlaybackControlsHideForRotation()
    func prewarmRotationChrome()
    func cancelRotationChromePrewarm()
    func refreshLayoutImmediately()
    func tearDown()
}

extension PlayerSurfaceHosting {
    var isRotationChromePrewarmed: Bool { false }
    func requestPlaybackControlsHideForRotation() {}
    func tearDown() {}
}

struct PlayerSurfaceLayout {
    var frame: CGRect
    var videoAspectRatio: CGFloat
    var videoGravity: AVLayerVideoGravity
    var usesLandscapeChrome, usesPortraitFullscreen, isTransitioning: Bool
}

struct PlayerSurfaceSnapshot: Equatable {
    var isPlaying = false
    var canSeek = false
    var duration: TimeInterval?
    var playbackRate: BiliPlaybackRate = .x10
    var isPreparing = true
    var isBuffering = false
    var isUserSeeking = false
    var loadingProgress = 0.08
    var errorMessage: String?
    var hasPresentedPlayback = false
    var isCurrentPlaybackSurfaceReady = false
    var isPictureInPictureSupported = false
    var isPictureInPictureActive = false
    var usesNativePlaybackControls = false
    var showsExplicitPlaybackStartControl = false
    var recentSponsorBlockSkipNotice: SponsorBlockSkipNotice? = nil
    @MainActor init(viewModel: PlayerStateViewModel? = nil) {
        guard let viewModel else { return }
        isPlaying = viewModel.isPlaying
        canSeek = viewModel.canSeek
        duration = viewModel.duration
        playbackRate = viewModel.playbackRate
        isPreparing = viewModel.isPreparing
        isBuffering = viewModel.isBuffering
        isUserSeeking = viewModel.isUserSeeking
        loadingProgress = viewModel.loadingProgress
        errorMessage = viewModel.errorMessage
        hasPresentedPlayback = viewModel.hasPresentedPlayback
        isCurrentPlaybackSurfaceReady = viewModel.isCurrentPlaybackSurfaceReadyForDisplay
        isPictureInPictureSupported = viewModel.isPictureInPictureSupported
        isPictureInPictureActive = viewModel.isPictureInPictureActive
        usesNativePlaybackControls = viewModel.usesNativePlaybackControls
        showsExplicitPlaybackStartControl = viewModel.showsExplicitPlaybackStartControl
        recentSponsorBlockSkipNotice = viewModel.recentSponsorBlockSkipNotice
    }
}

@MainActor final class PlayerSurfaceStateModel: ObservableObject {
    @Published private(set) var snapshot: PlayerSurfaceSnapshot
    private weak var viewModel: PlayerStateViewModel?
    private var cancellables = Set<AnyCancellable>()
    private var snapshotRefreshTask: Task<Void, Never>?
    private var snapshotRefreshGeneration = 0
    init(viewModel: PlayerStateViewModel? = nil) { snapshot = PlayerSurfaceSnapshot(viewModel: viewModel) }
    var isPlaying: Bool { snapshot.isPlaying }
    var canSeek: Bool { snapshot.canSeek }
    var duration: TimeInterval? { snapshot.duration }
    var playbackRate: BiliPlaybackRate { snapshot.playbackRate }
    var isPreparing: Bool { snapshot.isPreparing }
    var isBuffering: Bool { snapshot.isBuffering }
    var isUserSeeking: Bool { snapshot.isUserSeeking }
    var loadingProgress: Double { snapshot.loadingProgress }
    var errorMessage: String? { snapshot.errorMessage }
    var hasPresentedPlayback: Bool { snapshot.hasPresentedPlayback }
    var isCurrentPlaybackSurfaceReady: Bool { snapshot.isCurrentPlaybackSurfaceReady }
    var isPictureInPictureSupported: Bool { snapshot.isPictureInPictureSupported }
    var isPictureInPictureActive: Bool { snapshot.isPictureInPictureActive }
    var usesNativePlaybackControls: Bool { snapshot.usesNativePlaybackControls }
    var showsExplicitPlaybackStartControl: Bool { snapshot.showsExplicitPlaybackStartControl }
    var recentSponsorBlockSkipNotice: SponsorBlockSkipNotice? { snapshot.recentSponsorBlockSkipNotice }
    private var appearanceGeneration = 0
    func cancelPendingAppearance() { appearanceGeneration &+= 1 }
    func scheduleAppearance(
        for player: PlayerStateViewModel, allowsActivation: (() -> Bool)? = nil,
        configure: @escaping (PlayerStateViewModel) -> Void
    ) {
        cancelPendingAppearance()
        let generation = appearanceGeneration
        DispatchQueue.main.async { [weak self, weak player] in
            guard let self, self.appearanceGeneration == generation, let player,
                !player.isTerminated, allowsActivation?() ?? true else { return }
            self.bind(viewModel: player)
            configure(player)
        }
    }
    func bind(viewModel: PlayerStateViewModel) {
        cancelPendingAppearance()
        guard self.viewModel !== viewModel else {
            refreshSnapshot(from: viewModel)
            return }
        snapshotRefreshTask?.cancel()
        snapshotRefreshTask = nil
        snapshotRefreshGeneration += 1
        cancellables.removeAll()
        self.viewModel = viewModel
        refreshSnapshot(from: viewModel)
        func observe<T: Equatable>(_ pub: Published<T>.Publisher) {
            pub.removeDuplicates().sink { [weak self] _ in self?.scheduleSnapshotRefresh() }.store(in: &cancellables)
        }
        observe(viewModel.$isPlaying)
        observe(viewModel.$isSeekable)
        observe(viewModel.$duration)
        observe(viewModel.$isAwaitingInitialManualPlayback)
        observe(viewModel.$isAwaitingRelatedVideoReturnPlayback)
        observe(viewModel.$playbackRate)
        observe(viewModel.$isPreparing)
        observe(viewModel.$isBuffering)
        observe(viewModel.$isUserSeeking)
        observe(viewModel.$errorMessage)
        observe(viewModel.$hasPresentedPlayback)
        observe(viewModel.$isCurrentPlaybackSurfaceReadyForDisplay)
        observe(viewModel.$isPictureInPictureActive)
        observe(viewModel.$isPictureInPictureEnabled)
        observe(viewModel.$recentSponsorBlockSkipNotice)
        viewModel.loadingProgressStore.$loadingProgress.removeDuplicates { abs($0 - $1) < 0.01 }
            .sink { [weak self] _ in self?.scheduleSnapshotRefresh() }.store(in: &cancellables)
    }
    private func scheduleSnapshotRefresh() {
        guard snapshotRefreshTask == nil else { return }
        snapshotRefreshGeneration += 1
        let generation = snapshotRefreshGeneration
        snapshotRefreshTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 16_000_000)
            guard let self, !Task.isCancelled, self.snapshotRefreshGeneration == generation else { return }
            self.snapshotRefreshTask = nil
            if let viewModel = self.viewModel { self.refreshSnapshot(from: viewModel) }
        }
    }
    private func refreshSnapshot(from viewModel: PlayerStateViewModel) {
        let nextSnapshot = PlayerSurfaceSnapshot(viewModel: viewModel)
        if snapshot != nextSnapshot { snapshot = nextSnapshot }
    }
    deinit { snapshotRefreshTask?.cancel() }
}

@MainActor final class PlayerPlaybackControlsVisibilityModel: ObservableObject {
    enum Mode: Equatable { case automatic, pinned, tapToReveal }
    private var mode: Mode = .automatic
    nonisolated static let showAnimation: Animation = .smooth(duration: 0.26)
    nonisolated static let hideAnimation: Animation = .smooth(duration: 0.28)
    private static let hideRemovalDelayNanoseconds: UInt64 = 320_000_000
    @Published var isVisible = true
    @Published private(set) var opacity = 1.0
    @Published private(set) var acceptsHitTesting = true
    private var isAutoHideSuspended = false
    /// Tracks an explicit user tap-to-hide while in `.pinned` mode so passive callbacks don't immediately re-reveal.
    private var isUserHiddenInPinnedMode = false
    /// The portrait player's expanded title: the controls stay while it is being read.
    private var isReadingHoldActive = false
    private var autoHideTask, hideCompletionTask: Task<Void, Never>?
    /// The portrait feed reuses the same player surface when entering and leaving fullscreen.
    /// Set all three groups together, including their hit targets, and cancel work from the previous mode.
    func setMode(_ next: Mode) {
        guard mode != next else { return }
        mode = next
        isUserHiddenInPinnedMode = false
        if next == .pinned {
            cancelAutoHide()
            show(scheduleAutoHide: false, animated: false, showsPlaybackControls: true)
        } else {
            hide(animated: false)
        }
    }
    func syncSecondaryControlsPresentation(_ isPresented: Bool, showsPlaybackControls: Bool, isLayoutTransitioning: Bool
    ) {
        isAutoHideSuspended = isPresented
        if isPresented {
            cancelAutoHide()
            show(scheduleAutoHide: false, showsPlaybackControls: showsPlaybackControls)
        } else {
            scheduleAutoHide(showsPlaybackControls: showsPlaybackControls, isLayoutTransitioning: isLayoutTransitioning)
        }
    }
    /// Holds the controls while an expanded title is read; releasing it restarts the usual timer.
    func setReadingHold(_ isHeld: Bool, showsPlaybackControls: Bool) {
        guard isReadingHoldActive != isHeld else { return }
        isReadingHoldActive = isHeld
        if isHeld {
            cancelAutoHide()
        } else {
            scheduleAutoHide(showsPlaybackControls: showsPlaybackControls, isLayoutTransitioning: false)
        }
    }
    var isReadingHeld: Bool { isReadingHoldActive }
    func showAndSchedule(showsPlaybackControls: Bool, isLayoutTransitioning: Bool) {
        show(scheduleAutoHide: true, animated: !isLayoutTransitioning, showsPlaybackControls: showsPlaybackControls,
            isLayoutTransitioning: isLayoutTransitioning)
    }
    func markInteraction(keepsVisible: Bool = false, showsPlaybackControls: Bool, isLayoutTransitioning: Bool) {
        show(scheduleAutoHide: !keepsVisible, animated: !isLayoutTransitioning,
            showsPlaybackControls: showsPlaybackControls, isLayoutTransitioning: isLayoutTransitioning)
        if keepsVisible { cancelAutoHide() }
    }
    func hideForRotation() { hide(animated: false) }
    func toggle(showsPlaybackControls: Bool, isLayoutTransitioning: Bool) {
        guard showsPlaybackControls else { return }
        if isVisible, opacity > 0.5 {
            if mode == .pinned { isUserHiddenInPinnedMode = true }
            hide(animated: true, force: true)
        } else {
            isUserHiddenInPinnedMode = false
            show(scheduleAutoHide: mode != .pinned, animated: !isLayoutTransitioning,
                showsPlaybackControls: showsPlaybackControls, isLayoutTransitioning: isLayoutTransitioning,
                fromTap: true)
        }
    }
    func hide(animated: Bool, force: Bool = false) {
        guard force || mode != .pinned else { return }
        cancelAutoHide()
        hideCompletionTask?.cancel()
        hideCompletionTask = nil
        if animated && !UIAccessibility.isReduceMotionEnabled {
            if !isVisible && opacity == 0 {
                if acceptsHitTesting {
                    var transaction = Transaction(animation: nil)
                    transaction.disablesAnimations = true
                    withTransaction(transaction) { self.acceptsHitTesting = false }
                }
                return
            }
            withAnimation(Self.hideAnimation) {
                self.isVisible = true
                self.acceptsHitTesting = false
                self.opacity = 0
            }
            hideCompletionTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: Self.hideRemovalDelayNanoseconds)
                guard let self, !Task.isCancelled else { return }
                var transaction = Transaction(animation: nil)
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    self.isVisible = false
                    self.acceptsHitTesting = false
                }
                self.hideCompletionTask = nil
            }
        } else {
            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                self.opacity = 0
                self.isVisible = false
                self.acceptsHitTesting = false
            }
        }
    }
    func show(
        scheduleAutoHide: Bool, animated: Bool = true, showsPlaybackControls: Bool, isLayoutTransitioning: Bool = false,
        fromTap: Bool = false
    ) {
        // Other gestures and sheet callbacks may prolong a visible row, but must not reveal hidden controls.
        guard showsPlaybackControls, mode != .tapToReveal || fromTap || acceptsHitTesting,
            !(mode == .pinned && isUserHiddenInPinnedMode && !fromTap)
        else { return }
        if fromTap { isUserHiddenInPinnedMode = false }
        hideCompletionTask?.cancel()
        hideCompletionTask = nil
        if animated && !UIAccessibility.isReduceMotionEnabled {
            withAnimation(Self.showAnimation) {
                self.isVisible = true
                self.acceptsHitTesting = true
                self.opacity = 1
            }
        } else {
            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                self.isVisible = true
                self.acceptsHitTesting = true
                self.opacity = 1
            }
        }
        if scheduleAutoHide {
            self.scheduleAutoHide(
                showsPlaybackControls: showsPlaybackControls, isLayoutTransitioning: isLayoutTransitioning)
        }
    }
    func scheduleAutoHide(showsPlaybackControls: Bool, isLayoutTransitioning: Bool) {
        guard mode != .pinned, showsPlaybackControls, isVisible, !isLayoutTransitioning, !isAutoHideSuspended,
            !isReadingHoldActive
        else { return }
        cancelAutoHide()
        if UIAccessibility.isVoiceOverRunning || UIAccessibility.isSwitchControlRunning { return }
        #if DEBUG
            let arguments = ProcessInfo.processInfo.arguments
            if (arguments.contains("--ui-test-video-detail-network")
                && arguments.contains("--ui-test-player-controls-persistent"))
                || arguments.contains("--subtitle-fixture")
            { return }
        #endif
        autoHideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard let self, !Task.isCancelled, self.mode != .pinned, !self.isAutoHideSuspended,
                !self.isReadingHoldActive, !UIAccessibility.isVoiceOverRunning, !UIAccessibility.isSwitchControlRunning
            else { return }
            self.autoHideTask = nil
            self.hide(animated: true)
        }
    }
    func cancelAutoHide() {
        autoHideTask?.cancel()
        autoHideTask = nil
    }
    deinit {
        autoHideTask?.cancel()
        hideCompletionTask?.cancel()
    }
}

struct BiliPlayerPlaybackControlsVisibilityActions {
    let playbackControlsVisibility: PlayerPlaybackControlsVisibilityModel
    let configuration: BiliPlayerViewConfiguration
    func syncSecondaryControlsPresentation(_ isPresented: Bool) {
        playbackControlsVisibility.syncSecondaryControlsPresentation(
            isPresented, showsPlaybackControls: configuration.showsPlaybackControls,
            isLayoutTransitioning: configuration.isLayoutTransitioning)
    }
    func toggle() {
        playbackControlsVisibility.toggle(showsPlaybackControls: configuration.showsPlaybackControls,
            isLayoutTransitioning: configuration.isLayoutTransitioning)
    }
    func showAndSchedule() {
        playbackControlsVisibility.showAndSchedule(showsPlaybackControls: configuration.showsPlaybackControls,
            isLayoutTransitioning: configuration.isLayoutTransitioning)
    }
    func markInteraction(keepsVisible: Bool = false) {
        playbackControlsVisibility.markInteraction(
            keepsVisible: keepsVisible, showsPlaybackControls: configuration.showsPlaybackControls,
            isLayoutTransitioning: configuration.isLayoutTransitioning)
    }
    func show(scheduleAutoHide: Bool, animated: Bool = true) {
        playbackControlsVisibility.show(scheduleAutoHide: scheduleAutoHide, animated: animated,
            showsPlaybackControls: configuration.showsPlaybackControls,
            isLayoutTransitioning: configuration.isLayoutTransitioning)
    }
    func scheduleAutoHide() {
        playbackControlsVisibility.scheduleAutoHide(showsPlaybackControls: configuration.showsPlaybackControls,
            isLayoutTransitioning: configuration.isLayoutTransitioning)
    }
    func cancelAutoHide() { playbackControlsVisibility.cancelAutoHide() }
    func hideForRotation() { playbackControlsVisibility.hideForRotation() }
}

struct BiliPlayerSpeedBoostActions {
    let viewModel: PlayerStateViewModel
    let surfaceState: PlayerSurfaceStateModel
    let speedBoostModel: PlayerSpeedBoostModel
    let visibilityActions: BiliPlayerPlaybackControlsVisibilityActions
    @discardableResult func beginIfNeeded() -> Bool {
        speedBoostModel.beginIfNeeded(playerViewModel: viewModel, isSurfacePlaying: surfaceState.isPlaying) {
            visibilityActions.cancelAutoHide()
            visibilityActions.playbackControlsVisibility.hide(animated: false)
        }
    }
    func updateGestureOffset(horizontalOffset: CGFloat, verticalOffset: CGFloat) {
        speedBoostModel.updateGestureOffset(
            horizontalOffset: horizontalOffset, verticalOffset: verticalOffset, playerViewModel: viewModel)
    }
    func unlock() {
        speedBoostModel.unlock(playerViewModel: viewModel) {
            visibilityActions.show(scheduleAutoHide: true, animated: false)
        }
    }
    func end(reason: PlayerSpeedBoostEndReason) {
        speedBoostModel.end(reason: reason, playerViewModel: viewModel) {
            visibilityActions.show(scheduleAutoHide: true, animated: false)
        }
    }
}

struct PlayerPlaybackProgressContext {
    let dependencies: AppDependencies
    let libraryStore: LibraryStore
    let historyVideo: VideoItem?
    let historyCID: Int?
    let historyDuration, durationHint, playerDuration: TimeInterval?
}

@MainActor final class PlayerPlaybackProgressCoordinator: ObservableObject {
    private let logger = Logger(subsystem: "cc.bili", category: "PlaybackProgress")
    private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid
    private var progressSaveTask, backgroundTaskEndTask: Task<Void, Never>?
    private var backgroundTaskGeneration = 0
    func saveProgress(_ time: TimeInterval, context: PlayerPlaybackProgressContext) {
        guard !context.libraryStore.incognitoModeEnabled else { return }
        let minimumProgress = TimeInterval(context.libraryStore.playbackHistorySyncThresholdSeconds)
        guard time.isFinite, time >= minimumProgress, let historyVideo = context.historyVideo else { return }
        let bvid = historyVideo.bvid.trimmingCharacters(in: .whitespacesAndNewlines)
        let aid = historyVideo.aid
        guard aid != nil || !bvid.isEmpty else {
            logger.error("progressReport skipped missing video identity time=\(Int(time), privacy: .public)")
            return }
        let duration = context.historyDuration ?? context.durationHint ?? context.playerDuration
        let cid = context.historyCID ?? historyVideo.cid
        context.libraryStore.recordPlaybackProgress(video: historyVideo, cid: cid, progress: time, duration: duration)
        HomeRecommendFeedbackCenter.shared.recordPlayProgress(video: historyVideo, progress: time, duration: duration)
        let storedForDailyPicks = DailyPicksStoredVideo(video: historyVideo)
        let dailyPicksMID =
            context.dependencies.sessionStore.isLoggedIn
            ? (context.dependencies.sessionStore.user?.mid ?? context.dependencies.sessionStore.mainAccountMID)
            : nil
        Task.detached(priority: .utility) {
            DailyPicksDiskStore.shared.recordGlobalPlaybackProgress(
                video: storedForDailyPicks,
                progress: time,
                duration: duration,
                accountMID: dailyPicksMID)
        }
        let api = context.dependencies.api
        let pgcSeasonID = historyVideo.pgcSeasonID
        let pgcEpisodeID = historyVideo.pgcEpisodeID
        let logger = self.logger
        progressSaveTask?.cancel()
        progressSaveTask = Task.detached(priority: .utility) {
            do {
                try await api.reportVideoHistory(
                    aid: aid, cid: cid, progress: time, duration: duration, bvid: bvid,
                    pgcSeasonID: pgcSeasonID, pgcEpisodeID: pgcEpisodeID)
            } catch is CancellationError { return } catch {
                logger.error(
                    "progressReport failed aid=\(aid ?? 0, privacy: .public) time=\(Int(time), privacy: .public) error=\(error.localizedDescription, privacy: .public)"
                )
            }
        }
    }
    func saveProgressInBackground(currentTime: TimeInterval, context: PlayerPlaybackProgressContext) {
        endBackgroundTaskIfNeeded()
        backgroundTaskGeneration += 1
        let generation = backgroundTaskGeneration
        backgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: "cc.bili.player.progress") {
            [weak self] in
            Task { @MainActor [weak self] in self?.endBackgroundTaskIfNeeded() }
        }
        saveProgress(currentTime, context: context)
        backgroundTaskEndTask?.cancel()
        backgroundTaskEndTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard let self, !Task.isCancelled, self.backgroundTaskGeneration == generation else { return }
            self.endBackgroundTaskIfNeeded()
        }
    }
    func endBackgroundTaskIfNeeded() {
        backgroundTaskEndTask?.cancel()
        backgroundTaskEndTask = nil
        guard backgroundTaskID != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTaskID)
        backgroundTaskID = .invalid
    }
    deinit {
        progressSaveTask?.cancel()
        backgroundTaskEndTask?.cancel()
        if backgroundTaskID != .invalid {
            let id = backgroundTaskID
            Task { @MainActor in UIApplication.shared.endBackgroundTask(id) }
        }
    }
}

@MainActor final class PlayerPlaybackProgressReporter: ObservableObject {
    private weak var clock: PlayerPlaybackClock?
    private var cancellable: AnyCancellable?
    private var report: ((TimeInterval) -> Void)?
    func start(clock: PlayerPlaybackClock, report: @escaping (TimeInterval) -> Void) {
        self.report = report
        guard self.clock !== clock else { return }
        cancellable?.cancel()
        self.clock = clock
        cancellable = clock.$currentTime.throttle(for: .seconds(5), scheduler: RunLoop.main, latest: true).sink {
            [weak self] time in self?.report?(time)
        }
    }
    func stop() {
        cancellable?.cancel()
        cancellable = nil
        clock = nil
        report = nil
    }
}

struct BiliPlayerLifecycleActions {
    let onAppear: () -> Void
    let onPlayerChanged: () -> Void
    let onScenePhaseChanged: (ScenePhase, Bool) -> Void
    let onDisappear: () -> Void
    let onFullscreenActiveChanged: () -> Void
    let onPresentationChanged: () -> Void
    let onLayoutTransitionChanged: (Bool) -> Void
    let onSecondaryControlsPresentedChanged: (Bool) -> Void
    let onPictureInPictureEnabledChanged: (Bool) -> Void
}

private struct BiliPlayerLifecycleHostModifier: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    @State private var lastDeliveredScenePhase: ScenePhase?
    @State private var didEnterBackgroundSinceLastActive = false
    let isFullscreenActive: Bool
    let presentation: BiliPlayerPresentation
    let isLayoutTransitioning, isSecondaryControlsPresented, isPictureInPictureEnabled: Bool
    let actions: BiliPlayerLifecycleActions
    func body(content: Content) -> some View {
        content.onAppear {
            let phase = currentApplicationScenePhase
            lastDeliveredScenePhase = phase
            if phase == .background { didEnterBackgroundSinceLastActive = true }
            actions.onAppear()
            if phase != .active { actions.onScenePhaseChanged(phase, phase == .background) }
        }.onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            deliver(.inactive)
        }.onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            deliver(.background)
        }.onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            deliver(.active)
        }.onChange(of: scenePhase) { _, phase in
            if phase == .background, !BiliPlayerLifecycleHostPolicy.shouldDeliverBackgroundScenePhase(
                    applicationState: UIApplication.shared.applicationState,
                    hasForegroundKeyWindow: UIApplication.shared.playbackDetailForegroundKeyWindow != nil) {
                PlayerMetricsLog.diagnostic("appLifecycle ignoreSwiftUIScenePhaseBackground appActive=true")
                return }
            deliver(phase)
        }.onDisappear(perform: actions.onDisappear)
            .onChange(of: isFullscreenActive) { _, _ in actions.onFullscreenActiveChanged() }
            .onChange(of: presentation) { _, _ in actions.onPresentationChanged() }
            .onChange(of: isLayoutTransitioning) { _, isTransitioning in
                actions.onLayoutTransitionChanged(isTransitioning)
            }.onChange(of: isSecondaryControlsPresented) { _, isPresented in
                actions.onSecondaryControlsPresentedChanged(isPresented)
            }.onChange(of: isPictureInPictureEnabled) { _, isEnabled in
                actions.onPictureInPictureEnabledChanged(isEnabled)
            }
    }
    private func deliver(_ phase: ScenePhase) {
        guard lastDeliveredScenePhase != phase else { return }
        lastDeliveredScenePhase = phase
        switch phase {
        case .background:
            didEnterBackgroundSinceLastActive = true
            actions.onScenePhaseChanged(.background, true)
        case .active:
            let cameFromBackground = didEnterBackgroundSinceLastActive
            didEnterBackgroundSinceLastActive = false
            actions.onScenePhaseChanged(.active, cameFromBackground)
        case .inactive:
            actions.onScenePhaseChanged(.inactive, didEnterBackgroundSinceLastActive)
        @unknown default:
            actions.onScenePhaseChanged(phase, didEnterBackgroundSinceLastActive)
        }
    }
    private var currentApplicationScenePhase: ScenePhase {
        switch UIApplication.shared.applicationState {
        case .active: .active
        case .background: .background
        default: .inactive
        }
    }
}

@MainActor enum BiliPlayerLifecycleHostPolicy {
    static func shouldDeliverBackgroundScenePhase(applicationState: UIApplication.State, hasForegroundKeyWindow: Bool
    ) -> Bool {
        !(applicationState == .active && hasForegroundKeyWindow)
    }
    nonisolated static func shouldHoldRecoverySnapshot(for phase: ScenePhase) -> Bool {
        phase == .background
    }
    nonisolated static func requiresFullForegroundRecovery(
        didEnterBackgroundSinceLastActive: Bool,
        hasPendingAppBackgroundRecovery: Bool
    ) -> Bool {
        didEnterBackgroundSinceLastActive || hasPendingAppBackgroundRecovery
    }
}

extension View {
    func biliPlayerLifecycle(
        isFullscreenActive: Bool, presentation: BiliPlayerPresentation, isLayoutTransitioning: Bool,
        isSecondaryControlsPresented: Bool, isPictureInPictureEnabled: Bool, actions: BiliPlayerLifecycleActions
    ) -> some View {
        modifier(BiliPlayerLifecycleHostModifier(isFullscreenActive: isFullscreenActive, presentation: presentation,
                isLayoutTransitioning: isLayoutTransitioning,
                isSecondaryControlsPresented: isSecondaryControlsPresented,
                isPictureInPictureEnabled: isPictureInPictureEnabled, actions: actions))
    }
}

struct BiliPlayerViewRuntimeContext {
    let lifecycleActions: BiliPlayerLifecycleActions
    let renderContext: BiliPlayerViewRenderContext
}

struct BiliPlayerViewRuntimeContextBuilder {
    let dependencies: AppDependencies
    let libraryStore: LibraryStore
    let viewModel: PlayerStateViewModel
    let surfaceState: PlayerSurfaceStateModel
    let playbackControlsVisibility: PlayerPlaybackControlsVisibilityModel
    let rotationTransitionSnapshotModel, seekTransitionSnapshotModel: PlayerRotationTransitionSnapshotModel
    let appBackgroundRecoverySnapshotModel: PlayerRotationTransitionSnapshotModel
    let speedBoostModel: PlayerSpeedBoostModel
    let seekPreviewModel: PlayerSeekPreviewModel
    let playbackProgressCoordinator: PlayerPlaybackProgressCoordinator
    let progressReporter: PlayerPlaybackProgressReporter
    let historyVideo: VideoItem?
    let historyCID: Int?
    let historyDuration: TimeInterval?
    let configuration: BiliPlayerViewConfiguration
    let isPictureInPictureEnabled: Bool
    let videoGravity: AVLayerVideoGravity
    let holdCurrentFrameForSeek: () -> Void
    let prepareUserSeekWarmup: (Double, Bool) -> Void
    let resetPreparedScrubProgress: () -> Void
    var context: BiliPlayerViewRuntimeContext {
        BiliPlayerViewRuntimeContext(lifecycleActions: lifecycleActions, renderContext: renderContext)
    }
    private var progressContext: PlayerPlaybackProgressContext {
        PlayerPlaybackProgressContext(
            dependencies: dependencies, libraryStore: libraryStore, historyVideo: historyVideo, historyCID: historyCID,
            historyDuration: historyDuration, durationHint: configuration.durationHint,
            playerDuration: viewModel.duration)
    }
    private var visibilityActions: BiliPlayerPlaybackControlsVisibilityActions {
        BiliPlayerPlaybackControlsVisibilityActions(
            playbackControlsVisibility: playbackControlsVisibility, configuration: configuration)
    }
    private var speedBoostActions: BiliPlayerSpeedBoostActions {
        BiliPlayerSpeedBoostActions(viewModel: viewModel, surfaceState: surfaceState, speedBoostModel: speedBoostModel,
            visibilityActions: visibilityActions)
    }
    private var allowsPlaybackActivation: Bool { configuration.allowsPlaybackActivation?() ?? true }
    private var renderContext: BiliPlayerViewRenderContext {
        let fallbackCoverURL = (historyVideo?.pic?.normalizedBiliURL()).flatMap { cover in
            let width = PlaybackEnvironment.current.shouldPreferConservativePlayback ? 480 : 720
            let height = Int((Double(width) * 9.0 / 16.0).rounded())
            return URL(string: cover.biliCoverThumbnailURL(width: width, height: height)) ?? URL(string: cover)
        }
        return BiliPlayerViewRenderContext(
            viewModel: viewModel, surfaceState: surfaceState, playbackControlsVisibility: playbackControlsVisibility,
            rotationTransitionSnapshotModel: rotationTransitionSnapshotModel,
            seekTransitionSnapshotModel: seekTransitionSnapshotModel,
            appBackgroundRecoverySnapshotModel: appBackgroundRecoverySnapshotModel,
            rotationFallbackCoverURL: fallbackCoverURL, speedBoostModel: speedBoostModel,
            seekPreviewModel: seekPreviewModel, seekPreviewAPI: historyVideo == nil ? nil : dependencies.api,
            seekPreviewContext: PlayerSeekPreviewContext(bvid: historyVideo?.bvid ?? "", cid: historyCID),
            configuration: configuration, isPictureInPictureEnabled: isPictureInPictureEnabled,
            holdCurrentFrameForSeek: holdCurrentFrameForSeek, prepareUserSeekWarmup: prepareUserSeekWarmup,
            resetPreparedScrubProgress: resetPreparedScrubProgress)
    }
    private var lifecycleActions: BiliPlayerLifecycleActions {
        BiliPlayerLifecycleActions(
            onAppear: handleAppear, onPlayerChanged: handlePlayerChange, onScenePhaseChanged: handleScenePhaseChange,
            onDisappear: handleDisappear, onFullscreenActiveChanged: handleFullscreenActiveChange,
            onPresentationChanged: handlePresentationChange, onLayoutTransitionChanged: handleLayoutTransitionChange,
            onSecondaryControlsPresentedChanged: handleSecondaryControlsPresentedChange,
            onPictureInPictureEnabledChanged: handlePictureInPictureEnabledChange)
    }
    private func startProgressReporter() {
        let ctx = progressContext
        progressReporter.start(clock: viewModel.playbackClock) { time in
            playbackProgressCoordinator.saveProgress(time, context: ctx)
        }
    }
    private func handleAppear() {
        guard !viewModel.isTerminated, allowsPlaybackActivation else { return }
        let desiredPiP = isPictureInPictureEnabled
        let desiredAutoInlinePiP = libraryStore.pictureInPictureEnabled
        let desiredBackgroundPlayback = libraryStore.backgroundPlaybackEnabled
        let pipGeneration = viewModel.pictureInPicturePreferenceGeneration
        let desiredGravity = videoGravity
        let desiredRate = BiliPlaybackRate(rawValue: libraryStore.defaultPlaybackRate) ?? .x10
        visibilityActions.syncSecondaryControlsPresentation(configuration.isSecondaryControlsPresented)
        surfaceState.scheduleAppearance(for: viewModel, allowsActivation: configuration.allowsPlaybackActivation) {
            targetViewModel in
            targetViewModel.setAutomaticPictureInPictureFromInlineAllowed(desiredAutoInlinePiP)
            if targetViewModel.pictureInPicturePreferenceGeneration == pipGeneration {
                targetViewModel.setPictureInPictureEnabled(desiredPiP)
            }
            targetViewModel.setBackgroundPlaybackEnabled(desiredBackgroundPlayback)
            targetViewModel.setVideoGravity(desiredGravity)
            targetViewModel.setPlaybackRate(desiredRate)
            if targetViewModel.wantsAutoplay { targetViewModel.play() }
        }
        startProgressReporter()
        if configuration.isLayoutTransitioning {
            handleLayoutTransitionChange(true)
        } else { visibilityActions.scheduleAutoHide() }
    }
    private func handlePlayerChange() {
        speedBoostActions.end(reason: .playerChanged)
        seekPreviewModel.endScrub()
        seekTransitionSnapshotModel.release(immediate: true)
        rotationTransitionSnapshotModel.release(immediate: true)
        appBackgroundRecoverySnapshotModel.release(immediate: true)
        resetPreparedScrubProgress()
        surfaceState.bind(viewModel: viewModel)
        startProgressReporter()
        guard !viewModel.isTerminated else { return }
        viewModel.setAutomaticPictureInPictureFromInlineAllowed(libraryStore.pictureInPictureEnabled)
        viewModel.setPictureInPictureEnabled(isPictureInPictureEnabled)
        if !isPictureInPictureEnabled { viewModel.stopPictureInPictureIfNeeded() }
        viewModel.setBackgroundPlaybackEnabled(libraryStore.backgroundPlaybackEnabled)
        viewModel.setVideoGravity(videoGravity)
    }
    private func handleScenePhaseChange(_ phase: ScenePhase, cameFromBackground: Bool) {
        guard !viewModel.isTerminated else {
            speedBoostActions.end(reason: .terminated)
            return
        }
        switch phase {
        case .active:
            guard allowsPlaybackActivation else { return }
            if BiliPlayerLifecycleHostPolicy.requiresFullForegroundRecovery(
                didEnterBackgroundSinceLastActive: cameFromBackground,
                hasPendingAppBackgroundRecovery: viewModel.hasPendingAppBackgroundRecovery
            ) {
                handleActivePlaybackRecovery()
            } else {
                appBackgroundRecoverySnapshotModel.release(immediate: true)
                viewModel.recoverPlaybackAfterTransientInactive()
            }
        case .inactive:
            speedBoostActions.end(reason: .systemInterrupted)
            viewModel.setBackgroundPlaybackEnabled(libraryStore.backgroundPlaybackEnabled)
            viewModel.prepareForAppResignActiveNowPlaying()
        case .background:
            speedBoostActions.end(reason: .background)
            viewModel.setBackgroundPlaybackEnabled(libraryStore.backgroundPlaybackEnabled)
            viewModel.setAutomaticPictureInPictureFromInlineAllowed(libraryStore.pictureInPictureEnabled)
            viewModel.setResumesPlaybackOnAppReturnEnabled(libraryStore.resumesPlaybackOnAppReturnEnabled)
            let shouldSnapshotBeforeBackgroundSuspend =
                viewModel.shouldContinuePlaybackInBackgroundForLifecycle && !viewModel.isPictureInPictureActive
            if shouldSnapshotBeforeBackgroundSuspend {
                holdAppBackgroundRecoverySnapshotIfPossible()
            }
            if viewModel.pauseForAppBackground() {
                holdAppBackgroundRecoverySnapshotIfPossible()
            }
            Task { await VideoPreloadCenter.shared.cancelAll() }
            playbackProgressCoordinator.saveProgressInBackground(
                currentTime: viewModel.currentTime, context: progressContext)
        @unknown default: break
        }
    }
    private func handleDisappear() {
        surfaceState.cancelPendingAppearance()
        speedBoostActions.end(reason: viewModel.isTerminated ? .terminated : .disappear)
        appBackgroundRecoverySnapshotModel.release(immediate: true)
        progressReporter.stop()
        visibilityActions.cancelAutoHide()
        rotationTransitionSnapshotModel.release(immediate: true)
        playbackProgressCoordinator.endBackgroundTaskIfNeeded()
        guard !viewModel.isTerminated else { return }
        playbackProgressCoordinator.saveProgress(viewModel.currentTime, context: progressContext)
        if configuration.pausesOnDisappear && !configuration.isFullscreenActive { viewModel.suspendForNavigation() }
    }
    private func handleFullscreenActiveChange() {
        guard !viewModel.isTerminated, allowsPlaybackActivation else { return }
        if !configuration.isLayoutTransitioning { releaseRotationSnapshotAfterSurfaceSettle() }
        viewModel.setVideoGravity(videoGravity)
        playbackControlsVisibility.hideForRotation()
    }
    private func handlePresentationChange() {
        guard !viewModel.isTerminated, allowsPlaybackActivation else { return }
        viewModel.setVideoGravity(videoGravity)
        visibilityActions.scheduleAutoHide()
    }
    private func handleLayoutTransitionChange(_ isTransitioning: Bool) {
        guard !viewModel.isTerminated, allowsPlaybackActivation else { return }
        if isTransitioning {
            speedBoostActions.end(reason: .systemInterrupted)
            if configuration.showsRotationTransitionSnapshot {
                rotationTransitionSnapshotModel.hold(hasPresentedPlayback: viewModel.hasPresentedPlayback,
                    surfaceLayoutGeneration: viewModel.surfaceLayoutGeneration, makeSnapshot: { [viewModel] in
                        viewModel.makeCurrentVideoFrameTransitionSnapshot()
                            ?? viewModel.makePlaybackTransitionSnapshot()
                    })
            } else { rotationTransitionSnapshotModel.release(immediate: true) }
            viewModel.stabilizeSurfaceLayoutAfterGeometryChange()
            playbackControlsVisibility.hide(animated: false)
        } else {
            viewModel.stabilizeSurfaceLayoutAfterGeometryChange()
            visibilityActions.scheduleAutoHide()
            releaseRotationSnapshotAfterSurfaceSettle()
        }
    }
    private func handleSecondaryControlsPresentedChange(_ isPresented: Bool) {
        guard !viewModel.isTerminated, allowsPlaybackActivation else { return }
        visibilityActions.syncSecondaryControlsPresentation(isPresented)
    }
    private func handlePictureInPictureEnabledChange(_ isEnabled: Bool) {
        guard !viewModel.isTerminated else { return }
        viewModel.setPictureInPictureEnabled(isEnabled)
        if !isEnabled { viewModel.stopPictureInPictureIfNeeded() }
    }
    private func releaseRotationSnapshotAfterSurfaceSettle() {
        rotationTransitionSnapshotModel.releaseForStableSurfaceTransition(
            isReadyForReveal: { [viewModel] in viewModel.validateCurrentPlaybackSurfaceReadyForReveal() },
            makeRevealSnapshot: { [viewModel] in
                viewModel.makeCurrentVisibleSurfaceTransitionSnapshot()
                    ?? viewModel.makeCurrentVideoFrameTransitionSnapshot()
            })
    }
    private func holdAppBackgroundRecoverySnapshotIfPossible() {
        guard !viewModel.isTerminated, ActivePlaybackCoordinator.shared.isActive(viewModel),
            viewModel.hasPresentedPlayback else { return }
        appBackgroundRecoverySnapshotModel.hold(
            hasPresentedPlayback: true, surfaceLayoutGeneration: viewModel.surfaceLayoutGeneration,
            makeSnapshot: { [viewModel] in
                viewModel.makeCurrentVideoFrameTransitionSnapshot() ?? viewModel.makePlaybackTransitionSnapshot()
            })
    }
    private func handleActivePlaybackRecovery() {
        let shouldHandlePiP = isPictureInPictureEnabled
        let canActivatePlayback = allowsPlaybackActivation
        let recoveryModel = appBackgroundRecoverySnapshotModel
        viewModel.restoreVideoSurfaceForAppForegroundIfNeeded()
        if viewModel.isAwaitingAppBackgroundSurfaceRecovery { holdAppBackgroundRecoverySnapshotIfPossible() }
        Task { @MainActor [viewModel, recoveryModel] in
            guard !viewModel.isTerminated, canActivatePlayback else { return }
            if shouldHandlePiP {
                if await viewModel.restoreInlinePlaybackFromPictureInPictureIfNeeded() {
                    recoveryModel.releaseForStableSurfaceTransition(isReadyForReveal: {
                        !viewModel.isPictureInPictureActive
                    })
                    return }
                if viewModel.isPictureInPictureActive { return }
            }
            if viewModel.prepareStoppedPlaybackAfterAppBackgroundIfNeeded() {
                recoveryModel.releaseForAppBackgroundPlaybackRecovery(
                    isReadyForReveal: { viewModel.isStoppedAppBackgroundSurfaceRecoveryReadyForReveal() },
                    shouldKeepWaiting: {
                        !viewModel.isTerminated && viewModel.errorMessage == nil
                            && viewModel.isAwaitingAppBackgroundSurfaceRecovery
                            && ActivePlaybackCoordinator.shared.isActive(viewModel)
                    }, onReleased: { viewModel.finishAppBackgroundSurfaceRecoveryReveal() })
                return }
            guard viewModel.resumePlaybackAfterAppBackgroundIfNeeded() else {
                guard !viewModel.isAwaitingAppBackgroundSurfaceRecovery else { return }
                let keepsBackgroundAudio = viewModel.shouldContinuePlaybackInBackgroundForLifecycle
                viewModel.recoverPlaybackAfterAppResume()
                if keepsBackgroundAudio {
                    recoveryModel.releaseForStableSurfaceTransition(isReadyForReveal: {
                        viewModel.validateCurrentPlaybackSurfaceReadyForReveal()
                    })
                } else { recoveryModel.release(immediate: true) }
                return }
            recoveryModel.releaseForAppBackgroundPlaybackRecovery(
                isReadyForReveal: { viewModel.isAppBackgroundSurfaceRecoveryReadyForReveal() }, shouldKeepWaiting: {
                    !viewModel.isTerminated && viewModel.errorMessage == nil && viewModel.wantsAutoplay
                        && ActivePlaybackCoordinator.shared.isActive(viewModel)
                }, onReleased: { viewModel.finishAppBackgroundSurfaceRecoveryReveal() })
        }
    }
}
