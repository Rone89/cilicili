import AVFoundation
@preconcurrency import AVKit
import Combine
import Foundation
import MediaPlayer
import OSLog
import SwiftUI
import UIKit

@MainActor final class PlayerStateViewModel: NSObject, ObservableObject {
    let title: String
    let authorName: String?
    let artworkURL: URL?
    var onPlaybackFailure: ((String?) -> Void)?
    var onPlaybackFailureWithReason: ((String?, HLSBridgeFailureReason?) -> Void)?
    var onBufferingPressure: ((Int) -> Void)?
    var onFirstFramePresented: (@MainActor () -> Void)?
    var onExplicitPlaybackStartRequested: (@MainActor () -> Void)?
    var onPlaybackEnded: (@MainActor () -> Void)?
    var onNextTrackRequested: (@MainActor () -> Void)?
    var onPreviousTrackRequested: (@MainActor () -> Void)?
    var restoreUserInterfaceForPictureInPictureStop: (() async -> Bool)?
    var onPictureInPictureDidStart: (@MainActor () -> Void)?
    var onPictureInPictureDidStop: (@MainActor () -> Void)?
    var onPictureInPictureFailedToStart: (@MainActor () -> Void)?
    var resolveAirPlayDirectStream: ((_ preferredQuality: Int?) async throws -> BiliAPIClient.CastResolvedMedia)?
    /// 弹幕同步层后端的媒体时钟宿主；引擎不支持（直播/测试桩）时为 nil。
    var danmakuSyncPlayer: AVPlayer? { engine.danmakuSyncPlayer }
    #if DEBUG
        var onVideoDetailPlaybackDiagnosticSurfaceEvent:
            (@MainActor (VideoDetailPlaybackDiagnosticSurfaceEvent) -> Void)?
        var onVideoDetailPlaybackDiagnosticLayoutEvent: (@MainActor (VideoDetailPlaybackDiagnosticLayoutEvent) -> Void)?
        var debugPlayerIdentity: ObjectIdentifier { ObjectIdentifier(self) }
        var debugAVPlayerIdentity: ObjectIdentifier? { engine.debugPlayerIdentity }
        var debugAVPlayerItemIdentity: ObjectIdentifier? { engine.debugPlayerItemIdentity }
        var debugHasUsableVideoFrame: Bool? {
            guard let image = engine.currentVideoFrameImage() else { return nil }
            return !image.biliLooksLikeBlackFrame
        }
    #endif
    var currentTime: TimeInterval = 0
    @Published var duration: TimeInterval?
    @Published var isPlaying = false {
        didSet {
            if oldValue != isPlaying { syncAppIdleTimer() }
        }
    }
    @Published var isSeekable = false
    @Published var playbackRate: BiliPlaybackRate = .x10
    @Published var isPreparing = true
    @Published var isBuffering = false
    @Published var errorMessage: String? {
        didSet {
            if (oldValue != nil) != (errorMessage != nil) { syncAppIdleTimer() }
        }
    }
    @Published var isPictureInPictureActive = false {
        didSet {
            if oldValue != isPictureInPictureActive { syncAppIdleTimer() }
        }
    }
    @Published var isPictureInPictureEnabled = false
    @Published var volume: Float = 1
    @Published var isMuted = false
    @Published var hasPresentedPlayback = false
    @Published var isPlaybackSurfaceReady = false
    @Published var isCurrentPlaybackSurfaceReadyForDisplay = false
    @Published var isAwaitingAppBackgroundSurfaceRecovery = false
    @Published var activeSponsorBlockSegment: SponsorBlockSegment?
    @Published var recentSponsorBlockSkipNotice: SponsorBlockSkipNotice?
    @Published var playbackPhase: PlayerPlaybackPhase = .idle
    private(set) var isBackgroundPlaybackEnabled = false
    private(set) var canRequestNextTrack = false
    private(set) var canRequestPreviousTrack = false
    @Published var videoPresentationSize: CGSize = .zero
    @Published var isUserSeeking = false
    @Published var isAwaitingInitialManualPlayback = false
    @Published var isAwaitingRelatedVideoReturnPlayback = false
    @Published private(set) var videoAspectMode: PlayerVideoAspectMode = .fit
    @Published private(set) var videoMirrorTransform: PlayerVideoMirrorTransform = .identity
    @Published private(set) var isFullscreenScreenLocked = false
    @Published var isExternalPlaybackActivePublished = false {
        didSet {
            if oldValue != isExternalPlaybackActivePublished { syncAppIdleTimer() }
        }
    }
    private(set) var surfaceLayoutGeneration = 0
    var isCurrentPlaybackSurfaceReady: Bool { isCurrentPlaybackSurfaceReadyForDisplay }
    var videoAspectRatio: CGFloat? {
        guard videoPresentationSize.width > 0, videoPresentationSize.height > 0 else { return nil }
        return videoPresentationSize.width / videoPresentationSize.height
    }
    var requestedAudioStream: DASHStream? { streamSource.audioStream }
    var lastUserSeekAt: Date?
    let playbackClock = PlayerPlaybackClock()
    let diagnosticsStore = PlayerDiagnosticsStore()
    let loadingProgressStore = PlayerLoadingProgressStore()
    let airPlayStore = PlayerAirPlayStateStore()
    var loadingProgress: Double { loadingProgressStore.loadingProgress }
    var prepareElapsedMilliseconds: Int? { diagnosticsStore.prepareElapsedMilliseconds }
    var firstFrameElapsedMilliseconds: Int? { diagnosticsStore.firstFrameElapsedMilliseconds }
    var bufferingCount: Int { diagnosticsStore.bufferingCount }
    var lastBufferingElapsedMilliseconds: Int? { diagnosticsStore.lastBufferingElapsedMilliseconds }
    var recoveryAttemptCount: Int { diagnosticsStore.recoveryAttemptCount }
    var engineDiagnostics: PlayerEngineDiagnostics { diagnosticsStore.engineDiagnostics }
    var lastFailureReason: HLSBridgeFailureReason? { diagnosticsStore.lastFailureReason }
    var isSwitchingAirPlayDirectStream: Bool { airPlayStore.isSwitchingAirPlayDirectStream }
    var isUsingAirPlayDirectStream: Bool { airPlayStore.isUsingAirPlayDirectStream }
    var airPlayDirectStreamErrorMessage: String? { airPlayStore.airPlayDirectStreamErrorMessage }
    var airPlayDirectStreamQuality: Int? { airPlayStore.airPlayDirectStreamQuality }
    var airPlayDirectStreamQualityTitle: String? { airPlayStore.airPlayDirectStreamQualityTitle }
    var airPlayAvailableQualities: [CastQualityOption] { airPlayStore.airPlayAvailableQualities }
    var suppressesAutomaticAirPlayExternalPlayback: Bool { airPlayStore.suppressesAutomaticAirPlayExternalPlayback }
    var wantsAutoplay = true
    #if DEBUG
        var debugManualPauseStartedAt: Double?
    #endif
    let metricsID: String
    private(set) var metricsStartTime = CACurrentMediaTime()
    let streamSource: PlayerStreamSource
    var surfaceHostWindowScene: UIWindowScene? { surfaceView?.window?.windowScene }
    let durationHint: TimeInterval?
    let resumeTime: TimeInterval
    let startupResumePolicy: PlayerStartupResumePolicy
    var engine: PlayerRenderingEngine
    var engineCallbackGeneration = 0
    private var currentVideoGravity: AVLayerVideoGravity = .resizeAspect
    weak var surfaceView: VideoSurfaceContainerView?
    var surfaceAttachmentGeneration = 0
    weak var nativePlaybackController: AVPlayerViewController?
    var prefersNativePlaybackControls = true
    var timeObserver: Timer?
    var didApplyResumeTime = false
    var mediaPreparationTask: Task<Void, Never>?
    var mediaPreparationGeneration = 0
    var startupMediaWarmupTask, scrubSeekTask: Task<Void, Never>?
    var scrubSeekGeneration = 0
    var liveScrubPreviewTask: Task<Void, Never>?
    var liveScrubPreviewGeneration = 0
    var lastLiveScrubDispatchedAt: CFTimeInterval = 0
    var deferredStartupResumeTask, startupResumeRetryTask: Task<Void, Never>?
    var startupResumeRetryGeneration = 0
    var resumeRecoveryWatchdogTask, manualResumeFrameObservationTask: Task<Void, Never>?
    var recoveryTestRunnerStorage: PlaybackRecoveryTestRunner?
    var manualResumeRecoveryTiming: ManualResumeRecoveryTiming? {
        didSet {
            if manualResumeRecoveryTiming?.playRequestedAt == nil {
                manualResumeFrameObservationTask?.cancel()
                manualResumeFrameObservationTask = nil
            }
        }
    }
    var deferredBufferingIndicatorTask, playbackRecoveryWatchdogTask: Task<Void, Never>?
    var appBackgroundResumeRecoveryTask: Task<Void, Never>?
    var appBackgroundResumeRecoveryGeneration = 0
    var seekRecoveryWatchdogTask, surfaceReadinessResetTask: Task<Void, Never>?
    var shouldResumePlaybackAfterAppBackground = false
    var isPlaybackStoppedForAppBackground = false
    var didPrepareStoppedAppBackgroundPlayback = false
    private(set) var resumesPlaybackOnAppReturnEnabled = false
    var appBackgroundPlaybackRestoreTime, appBackgroundSurfaceRecoveryBaselineTime: TimeInterval?
    var appBackgroundSurfaceRecoveryLastRenderedTime: TimeInterval?
    var appBackgroundSurfaceRecoveryStableSampleCount = 0
    var shouldResumePlaybackAfterUserScrub = false
    var surfaceReadinessConfirmationTask, surfaceLayoutStabilizationTask: Task<Void, Never>?
    private var surfaceMigrationTask: Task<Void, Never>?
    var isSurfaceMigrating = false
    var isNativePictureInPictureActive = false
    @Published var isNativeFullScreenPresented = false
    var allowsAutomaticPictureInPictureFromInline = true
    var shouldPausePlaybackAfterPictureInPictureStops = false
    var pictureInPictureStartRetryTask, pictureInPictureInlineRecoveryTask: Task<Void, Never>?
    var pictureInPicturePreferenceGeneration = 0
    var pictureInPictureStartRetryGeneration = 0
    var pictureInPicturePossibleObservation: NSKeyValueObservation?
    var pictureInPictureMiniPlayerStartTimeoutTask: Task<Void, Never>?
    var pictureInPictureMiniPlayerFailureHandler: (@MainActor () -> Void)?
    var isTrackingMiniPlayerPictureInPictureStart = false
    var didReceiveMiniPlayerPictureInPictureWillStart = false
    var miniPlayerPictureInPictureIssueCount = 0
    var audioSessionCancellables = Set<AnyCancellable>()
    var appLifecycleCancellables = Set<AnyCancellable>()
    var isAppInBackgroundForNowPlaying = false
    var allowsForegroundNowPlayingPrepublication: Bool = PlayerAppIdentitySignaturePolicy.allowsForegroundNowPlayingPrepublication
    var hasPublishedNowPlayingInCurrentBackgroundSession = false
    var airPlayRouteCancellable: AnyCancellable?
    var airPlayDirectSwitchTask: Task<String?, Never>?
    var airPlayDirectStreamURL: URL?
    var audioInterruptionState = VideoListenAudioInterruptionState()
    var sponsorBlockSkipReportTasks: [UUID: Task<Void, Never>] = [:]
    var sponsorBlockNoticeDismissTask: Task<Void, Never>?
    var pictureInPictureController: AVPictureInPictureController?
    var configuredPictureInPictureLayerID: ObjectIdentifier?
    var didConfigurePictureInPicture = false
    var lastBackgroundPlaybackNowPlayingSyncAt: CFTimeInterval = 0
    var sponsorBlockSegments: [SponsorBlockSegment] = []
    var sponsorBlockSearchIndex = 0
    var skippedSponsorBlockIDs = Set<String>()
    var sponsorBlockReportedIDs = Set<String>()
    var ignoredStartupPlaybackTimeOutliers = 0
    var didRecordFirstFrameEvent = false
    var pendingEngineFirstFrameTime: TimeInterval?
    var forcedPlaybackTimeGuard: ForcedPlaybackTimeGuard?
    var pendingStartupResume: PendingStartupResume?
    var pendingResumeRecoveryMetric: PendingStartupResumeRecoveryMetric?
    var pendingSeekRecoveryMetric, pendingPausedSeekRecoveryMetric: PendingSeekRecoveryMetric?
    var lastSeekBufferReadyMetricID: UUID?
    var activeUserScrubSource: PlayerScrubInteractionSource?
    var activeUserScrubStartedAt: CFTimeInterval?
    var pendingUserSeekRevealTargetTime: TimeInterval?
    var pendingUserSeekRevealSettling = UserSeekRevealSettling()
    var pendingUserSeekRevealStartedAt: CFTimeInterval?
    var userSeekRevealDeadlineTask: Task<Void, Never>?
    var pendingUserSeekRevealDeadline: UserSeekRevealDeadline?
    #if DEBUG
        var debugSeekRevealState = RecoveryRevealDiagnosticState()
        var debugSeekRevealFields: [String: String] = [:]
        var debugSeekRevealTiming = RecoveryRevealTiming()
        var debugHasPendingUserSeekRevealDeadline: Bool { userSeekRevealDeadlineTask != nil }
        func debugSuspendPeriodicPlaybackRefresh() {
            timeObserver?.invalidate()
            timeObserver = nil
        }
    #endif
    var navigationAudioSuspension: NavigationAudioSuspension?
    weak var seamlessPlaybackHandoffSource: PlayerStateViewModel?
    private(set) var isStandbyPrewarm = false
    private(set) var isStandbyReady = false
    private(set) var didFailStandbyPrewarm = false
    private var lastUsablePlaybackSnapshotImage: UIImage?
    private var currentSurfaceRevealHoldUntilNanoseconds: UInt64 = 0
    var sponsorBlockEnabled = false
    var onSponsorBlockSegmentSkipped: (@Sendable (SponsorBlockSkipEvent) async -> Void)?
    var isTerminated = false {
        didSet {
            if oldValue != isTerminated {
                AppIdleTimerCoordinator.shared.syncPlayback(
                    activePlayer: ActivePlaybackCoordinator.shared.currentActivePlayer())
            }
        }
    }
    var isStopping = false
    var lastBufferingPressureNotificationCount = 0
    var lastPeriodicEngineDiagnosticsSyncTime: CFTimeInterval = 0
    var playbackStateRefreshInterval: TimeInterval = 1.0
    let sponsorBlockPrerollTolerance: TimeInterval = 0.35
    let sponsorBlockTailTolerance: TimeInterval = 0.12
    let forcedPlaybackTimeGuardDuration: TimeInterval = 3.5
    let forcedPlaybackTimeGuardTolerance: TimeInterval = 2.0
    let forcedPlaybackTimeRollbackTolerance: TimeInterval = 0.08
    let forcedPlaybackTimeSettleAdvance: TimeInterval = 0.16
    let forcedPlaybackTimeForwardJumpTolerance: TimeInterval = 2.0
    let startupResumeVerificationToleranceBefore: TimeInterval = 1.2
    let maximumPlaybackRecoveryAttempts = 2
    let deferredBufferingIndicatorDelayNanoseconds: UInt64 = 750_000_000
    let appBackgroundResumeRecoveryDelayNanoseconds: UInt64 = 900_000_000
    let appBackgroundVideoOutputRecoveryGraceDelayNanoseconds: UInt64 = 1_200_000_000
    let appBackgroundPlayerItemRecoveryGraceDelayNanoseconds: UInt64 = 1_500_000_000
    let stoppedAppBackgroundRefreshDelayNanoseconds: UInt64 = 650_000_000
    let stoppedAppBackgroundPlayerItemDelayNanoseconds: UInt64 = 850_000_000
    let stoppedAppBackgroundMediaRebuildDelayNanoseconds: UInt64 = 1_200_000_000
    let seekCoalescingDelayNanoseconds: UInt64 = 45_000_000
    let resumeRecoveryWatchdogDelayNanoseconds: UInt64 = 2_400_000_000
    let seekRecoveryWatchdogDelayNanoseconds: UInt64 = 2_800_000_000
    let userSeekRevealSettleDelay: CFTimeInterval = 0.02
    let userSeekRevealMaximumWait: CFTimeInterval = 2.4
    private static let currentSurfaceReadinessConfirmationDelays: [UInt64] = [34_000_000, 90_000_000, 180_000_000]
    private static let surfaceLayoutStabilizationDelays: [UInt64] = [0, 16_000_000, 34_000_000, 84_000_000, 160_000_000,
    ]
    private static let surfaceHandoffReadinessResetDelayNanoseconds: UInt64 = 240_000_000
    private static let surfaceMigrationHoldNanoseconds: UInt64 = 700_000_000
    private static let currentSurfaceRevealSettleDelayNanoseconds: UInt64 = 380_000_000
    init(videoURL: URL?, audioURL: URL?, videoStream: DASHStream? = nil, audioStream: DASHStream? = nil,
        alternateVideoRenditions: [PlayerVideoRenditionSource] = [], title: String, authorName: String? = nil,
        referer: String, durationHint: TimeInterval? = nil, isLiveStream: Bool = false, isLiveHLS: Bool = false,
        liveHLSFormat: String? = nil, resumeTime: TimeInterval = 0,
        startupResumePolicy: PlayerStartupResumePolicy = .deferred, dynamicRange: BiliVideoDynamicRange = .sdr,
        cdnPreference: PlaybackCDNPreference = .automatic, metricsID: String? = nil,
        httpHeaders: [String: String]? = nil, artworkURL: URL? = nil,
        playbackContentMode: PlayerPlaybackContentMode = .video, liveFallbackURLs: [URL] = [],
        liveWarmStartup: LiveHLSWarmStartupPayload? = nil, engine: PlayerRenderingEngine? = nil) {
        let resolvedMetricsID = metricsID?.isEmpty == false ? metricsID! : UUID().uuidString
        self.title = title
        self.authorName = authorName
        self.artworkURL = artworkURL
        self.metricsID = resolvedMetricsID
        self.streamSource = PlayerStreamSource(
            metricsID: resolvedMetricsID, videoURL: videoURL, audioURL: audioURL, videoStream: videoStream,
            audioStream: audioStream, alternateVideoRenditions: alternateVideoRenditions, referer: referer,
            httpHeaders: httpHeaders ?? BiliHLSManifestBuilder.httpHeaders(referer: referer), title: title,
            durationHint: durationHint, isLiveStream: isLiveStream, isLiveHLS: isLiveHLS, liveHLSFormat: liveHLSFormat,
            resumeTime: resumeTime, dynamicRange: dynamicRange, cdnPreference: cdnPreference,
            playbackContentMode: playbackContentMode, liveFallbackURLs: liveFallbackURLs,
            liveWarmStartup: liveWarmStartup)
        self.durationHint = durationHint
        self.duration = durationHint
        self.playbackClock.update(time: 0, duration: durationHint, force: true)
        self.resumeTime = resumeTime
        self.startupResumePolicy = startupResumePolicy
        self.engine = engine ?? DefaultPlayerRenderingEngine.make()
        self.isAppInBackgroundForNowPlaying = UIApplication.shared.applicationState != .active
        super.init()
        bindEngine(self.engine, restoreVolumeState: false)
        configureAudioSessionNotificationsIfNeeded()
        configureAppLifecycleNowPlayingNotifications()
        configureAirPlayRouteObservation()
        if continuesPlaybackInBackground { prewarmNowPlayingArtworkIfNeeded() }
        PlayerMetricsLog.logger.info(
            "created id=\(self.metricsID, privacy: .public) title=\(PlayerMetricsLog.shortTitle(title), privacy: .public) hasAudio=\((audioURL != nil), privacy: .public) resume=\(resumeTime, privacy: .public)"
        )
        PlayerMetricsLog.record(.playerCreated, metricsID: self.metricsID, title: title)
        ActivePlaybackCoordinator.shared.register(self)
        rescheduleTimeObserverIfNeeded(force: true)
    }
    isolated deinit {
        isTerminated = true
        let nowPlayingPlayerID = ObjectIdentifier(self)
        Task { @MainActor in PlayerRemoteControlSession.shared.clearIfCurrentPlayerID(nowPlayingPlayerID) }
        engineCallbackGeneration &+= 1
        cancelPreparationAndStartupTasks()
        scrubSeekTask?.cancel()
        scrubSeekTask = nil
        cancelLiveScrubPreview()
        cancelDeferredBufferingIndicator()
        cancelStartupResumeRetryTask()
        resumeRecoveryWatchdogTask?.cancel()
        resumeRecoveryWatchdogTask = nil
        manualResumeFrameObservationTask?.cancel()
        manualResumeFrameObservationTask = nil
        playbackRecoveryWatchdogTask?.cancel()
        playbackRecoveryWatchdogTask = nil
        cancelAppBackgroundResumeRecovery()
        seekRecoveryWatchdogTask?.cancel()
        seekRecoveryWatchdogTask = nil
        userSeekRevealDeadlineTask?.cancel()
        userSeekRevealDeadlineTask = nil
        surfaceReadinessResetTask?.cancel()
        surfaceReadinessResetTask = nil
        surfaceReadinessConfirmationTask?.cancel()
        surfaceReadinessConfirmationTask = nil
        surfaceLayoutStabilizationTask?.cancel()
        surfaceLayoutStabilizationTask = nil
        surfaceMigrationTask?.cancel()
        surfaceMigrationTask = nil
        cancelPictureInPictureStartRetryTask()
        pictureInPictureInlineRecoveryTask?.cancel()
        pictureInPictureInlineRecoveryTask = nil
        audioSessionCancellables.removeAll()
        appLifecycleCancellables.removeAll()
        airPlayRouteCancellable = nil
        airPlayDirectSwitchTask?.cancel()
        airPlayDirectSwitchTask = nil
        resolveAirPlayDirectStream = nil
        sponsorBlockSkipReportTasks.values.forEach { $0.cancel() }
        sponsorBlockSkipReportTasks.removeAll()
        sponsorBlockNoticeDismissTask?.cancel()
        sponsorBlockNoticeDismissTask = nil
        onPlaybackFailure = nil
        onPlaybackFailureWithReason = nil
        onFirstFramePresented = nil
        onPlaybackEnded = nil
        onNextTrackRequested = nil
        onPreviousTrackRequested = nil
        onPictureInPictureDidStart = nil
        onPictureInPictureDidStop = nil
        onPictureInPictureFailedToStart = nil
        timeObserver?.invalidate()
        let engine = engine
        Task { @MainActor in
            engine.onPlaybackStateChange = nil
            engine.onPlaybackIntentChange = nil
            engine.onLoadingProgressChange = nil
            engine.onFirstFrame = nil
            engine.onExternalPlaybackActiveChange = nil
            engine.stop()
            engine.setViewModel(nil)
        }
    }
    func cancelPreparationAndStartupTasks() {
        mediaPreparationTask?.cancel()
        mediaPreparationTask = nil
        startupMediaWarmupTask?.cancel()
        startupMediaWarmupTask = nil
        deferredStartupResumeTask?.cancel()
        deferredStartupResumeTask = nil
    }
    func cancelActivePlaybackTracking() {
        cancelDeferredBufferingIndicator()
        cancelStartupResumeRecoveryTracking()
        cancelSeekRecoveryTracking()
        playbackRecoveryWatchdogTask?.cancel()
        playbackRecoveryWatchdogTask = nil
    }
    private func configureAudioSessionNotificationsIfNeeded() {
        func observe(_ name: Notification.Name, _ action: @escaping (PlayerStateViewModel, Notification) -> Void) {
            NotificationCenter.default.publisher(for: name).receive(on: RunLoop.main)
                .sink { [weak self] notification in if let self { action(self, notification) } }
                .store(in: &audioSessionCancellables)
        }
        observe(AVAudioSession.interruptionNotification) { $0.handleAudioSessionInterruption($1) }
        observe(AVAudioSession.routeChangeNotification) { $0.handleAudioRouteChange($1) }
        observe(AVAudioSession.mediaServicesWereResetNotification) { player, _ in
            player.handleAudioMediaServicesReset()
        }
    }
    private func configureAppLifecycleNowPlayingNotifications() {
        func observe(_ name: Notification.Name, _ action: @escaping @MainActor (PlayerStateViewModel) -> Void) {
            NotificationCenter.default.publisher(for: name).receive(on: RunLoop.main)
                .sink { [weak self] _ in
                    guard let self else { return }
                    action(self)
                }
                .store(in: &appLifecycleCancellables)
        }
        observe(UIApplication.willResignActiveNotification) { $0.prepareForAppResignActiveNowPlaying() }
        observe(UIApplication.didEnterBackgroundNotification) { $0.setAppInBackgroundForNowPlaying(true) }
        observe(UIApplication.willEnterForegroundNotification) { $0.setAppInBackgroundForNowPlaying(false) }
        observe(UIApplication.didBecomeActiveNotification) { $0.setAppInBackgroundForNowPlaying(false) }
    }
    func prepareForAppResignActiveNowPlaying() {
        guard !isTerminated, !isNativeFullScreenPresented else { return }
        guard ActivePlaybackCoordinator.shared.isActive(self) else { return }
        guard continuesPlaybackInBackground, wantsAutoplay || isPlaying else { return }
        prewarmNowPlayingArtworkIfNeeded()
        engine.setBackgroundPlaybackEnabled(true)
        PlaybackAudioSession.shared.activate(when: { [weak self] in
            guard let self, !self.isTerminated else { return false }
            return ActivePlaybackCoordinator.shared.isActive(self) && self.continuesPlaybackInBackground
                && (self.wantsAutoplay || self.isPlaying)
        }, completion: { _ in })
        let wasInBackground = isAppInBackgroundForNowPlaying
        setAppInBackgroundForNowPlaying(true)
        if wasInBackground {
            syncRemotePlaybackControls(forceNowPlayingTimeUpdate: true)
        }
    }
    func prewarmNowPlayingArtworkIfNeeded() {
        guard continuesPlaybackInBackground else { return }
        PlayerRemoteControlSession.shared.prewarmArtworkIfNeeded(for: artworkURL)
    }
    func setAppInBackgroundForNowPlaying(_ isInBackground: Bool) {
        guard !isTerminated else { return }
        if !isInBackground {
            hasPublishedNowPlayingInCurrentBackgroundSession = false
        }
        let didChange = isAppInBackgroundForNowPlaying != isInBackground
        isAppInBackgroundForNowPlaying = isInBackground
        if didChange || !isInBackground {
            syncRemotePlaybackControls(forceNowPlayingTimeUpdate: isInBackground)
        }
        syncAppIdleTimer()
    }
    func syncAppIdleTimer() {
        AppIdleTimerCoordinator.shared.syncPlayback(
            activePlayer: ActivePlaybackCoordinator.shared.currentActivePlayer())
    }
    private func handleAudioSessionInterruption(_ notification: Notification) {
        guard continuesPlaybackInBackground, ActivePlaybackCoordinator.shared.isActive(self),
            let rawType = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
            let type = AVAudioSession.InterruptionType(rawValue: rawType) else { return }
        switch type {
        case .began:
            let hadPlaybackIntent = wantsAutoplay || isPlaying || playbackSnapshot().isPlaying
            let shouldPause = audioInterruptionState.begin(hadPlaybackIntent: hadPlaybackIntent)
            recordAudioSessionEvent("interruption=began resumeIntent=\(hadPlaybackIntent)")
            if shouldPause { pause(retainingAppBackgroundResumeIntent: false) }
        case .ended:
            let rawOptions = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let options = AVAudioSession.InterruptionOptions(rawValue: rawOptions)
            let systemAllowsResume = options.contains(.shouldResume)
            let shouldResume = audioInterruptionState.end(systemAllowsResume: systemAllowsResume)
            if shouldResume { reactivateAudioSessionForListenPlayback() }
            recordAudioSessionEvent(
                "interruption=ended systemAllowsResume=\(systemAllowsResume) resume=\(shouldResume)")
            if shouldResume { play() }
        @unknown default: audioInterruptionState.reset()
        }
    }
    private func handleAudioRouteChange(_ notification: Notification) {
        guard continuesPlaybackInBackground, ActivePlaybackCoordinator.shared.isActive(self),
            let rawReason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
            AVAudioSession.RouteChangeReason(rawValue: rawReason) == .oldDeviceUnavailable,
            let previousRoute = notification.userInfo?[AVAudioSessionRouteChangePreviousRouteKey]
                as? AVAudioSessionRouteDescription,
            previousRoute.outputs.contains(where: { Self.isPrivateListeningPort($0.portType) }) else { return }
        audioInterruptionState.reset()
        recordAudioSessionEvent("route=oldDeviceUnavailable action=pause")
        pause()
    }
    private func handleAudioMediaServicesReset() {
        guard continuesPlaybackInBackground, !isTerminated, ActivePlaybackCoordinator.shared.isActive(self) else {
            return
        }
        let shouldResume =
            wantsAutoplay || isPlaying || playbackSnapshot().isPlaying || audioInterruptionState.shouldResume
        audioInterruptionState.reset()
        wantsAutoplay = shouldResume
        reactivateAudioSessionForListenPlayback()
        recordAudioSessionEvent("mediaServices=reset resume=\(shouldResume)")
        rebuildMediaAfterPlaybackInterruption(allowsDetachedSurface: true)
    }
    private func reactivateAudioSessionForListenPlayback() {
        PlaybackAudioSession.shared.activate(force: true, when: { [weak self] in
                guard let self, !self.isTerminated else { return false }
                return ActivePlaybackCoordinator.shared.isActive(self) && self.wantsAutoplay
            }, completion: { [weak self] succeeded in
                self?.recordAudioSessionEvent("sessionActivation=\(succeeded ? "active" : "failed")")
            })
    }
    func recordAudioSessionEvent(_ message: String) {
        PlayerMetricsLog.record(
            .playbackRecovery, metricsID: metricsID, title: title, message: "listenAudioSession \(message)")
    }
    private static func isPrivateListeningPort(_ portType: AVAudioSession.Port) -> Bool {
        switch portType {
        case .headphones, .bluetoothA2DP, .bluetoothHFP, .bluetoothLE: return true
        default: return false
        }
    }
    var canSeek: Bool { isSeekable || (duration ?? durationHint ?? 0) > 0 }
    var isPictureInPictureSupported: Bool {
        playbackContentMode == .video && isPictureInPictureEnabled && (engine.supportsPictureInPicture
                || (AVPictureInPictureController.isPictureInPictureSupported()
                    && (pictureInPictureController != nil || engine.pictureInPictureContentSource() != nil)))
    }
    var usesNativePlaybackControls: Bool { engine.usesNativePlaybackControls }
    var usesNativePlaybackSurfaceController: Bool { nativePlaybackController != nil }
    var displayDuration: TimeInterval? { duration ?? durationHint }
    var isLiveStream: Bool { streamSource.isLiveStream }
    var videoStreamURL: URL? { streamSource.videoURL }
    var audioStreamURL: URL? { streamSource.audioURL }
    var liveHLSStreamFormat: String? { streamSource.liveHLSFormat }
    var playbackContentMode: PlayerPlaybackContentMode { streamSource.playbackContentMode }
    var isAudioOnlyPlayback: Bool { playbackContentMode == .audioOnly }
    var isNowPlayingLiveStream: Bool { isLiveStream }
    var nowPlayingArtist: String {
        let trimmedName = authorName?.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedName?.isEmpty == false ? trimmedName! : "CiliCili"
    }
    var nowPlayingPlaybackState: MPNowPlayingPlaybackState {
        switch playbackPhase {
        case .ended, .failed: return .stopped
        case .playing: return .playing
        case .idle: return wantsAutoplay ? .playing : .stopped
        default: return (wantsAutoplay || isPlaying) ? .playing : .paused
        }
    }
    var allowsAutoInlineSystemPictureInPicture: Bool {
        playbackContentMode != .audioOnly && isPictureInPictureEnabled && allowsAutomaticPictureInPictureFromInline
            && AVPictureInPictureController.isPictureInPictureSupported()
    }
    var usesBackgroundAudioDirectHandoffForNowPlaying: Bool {
        continuesPlaybackInBackground && !isPictureInPictureActive
            && (isAppInBackgroundForNowPlaying
                || (allowsForegroundNowPlayingPrepublication && !allowsAutoInlineSystemPictureInPicture))
    }
    var shouldPublishNowPlayingMetadata: Bool {
        PlayerNowPlayingPublicationPolicy.shouldPublish(
            isActive: ActivePlaybackCoordinator.shared.isActive(self), wantsAutoplay: wantsAutoplay,
            isPlaying: isPlaying, isTerminated: isTerminated, hasPlaybackFailure: errorMessage != nil,
            playbackContentMode: playbackContentMode, isLiveStream: isLiveStream,
            backgroundPlaybackEnabled: isBackgroundPlaybackEnabled,
            isAppInBackground: isAppInBackgroundForNowPlaying,
            retainsPausedSessionInBackground: hasPublishedNowPlayingInCurrentBackgroundSession
                && playbackPhase != .ended,
            allowsAutoInlinePictureInPicture: allowsAutoInlineSystemPictureInPicture,
            isPictureInPictureActive: isPictureInPictureActive,
            allowsForegroundPrepublication: allowsForegroundNowPlayingPrepublication)
    }
    func setTrackNavigationAvailability(hasPrevious: Bool, hasNext: Bool) {
        guard canRequestPreviousTrack != hasPrevious || canRequestNextTrack != hasNext else { return }
        canRequestPreviousTrack = hasPrevious
        canRequestNextTrack = hasNext
        syncRemotePlaybackControls()
    }
    func setBackgroundPlaybackEnabled(_ isEnabled: Bool) {
        isBackgroundPlaybackEnabled = isEnabled
        engine.setBackgroundPlaybackEnabled(continuesPlaybackInBackground)
        engine.setPreventsDisplaySleepDuringVideoPlayback(playbackContentMode != .audioOnly)
        if continuesPlaybackInBackground { prewarmNowPlayingArtworkIfNeeded() }
        syncRemotePlaybackControls(forceNowPlayingTimeUpdate: true)
    }
    func setResumesPlaybackOnAppReturnEnabled(_ isEnabled: Bool) {
        resumesPlaybackOnAppReturnEnabled = isEnabled
    }
    var continuesPlaybackInBackground: Bool {
        PlayerSystemMediaPresentationPolicy.continuesPlaybackInBackground(
            playbackContentMode: playbackContentMode, isLiveStream: isLiveStream,
            backgroundPlaybackEnabled: isBackgroundPlaybackEnabled)
    }
    var shouldContinuePlaybackInBackgroundForLifecycle: Bool { continuesPlaybackInBackground }
    func requestNextTrack() {
        guard canRequestNextTrack else { return }
        onNextTrackRequested?()
    }
    func requestPreviousTrack() {
        guard canRequestPreviousTrack else { return }
        onPreviousTrackRequested?()
    }
    func makePlaybackTransitionSnapshot() -> PlaybackTransitionSnapshot? {
        guard !isTerminated else { return nil }
        if let image = firstUsablePlaybackSnapshotImage(currentVideoFrameSnapshotImage(), currentSurfaceSnapshotImage())
        {
            rememberUsablePlaybackSnapshotImage(image)
            return PlaybackTransitionSnapshot(image: image, isVideoFrame: true)
        }
        guard let image = firstUsablePlaybackSnapshotImage(
                surfaceView?.makePlaybackTransitionSnapshotImage(), lastUsablePlaybackSnapshotImage) else { return nil }
        rememberUsablePlaybackSnapshotImage(image)
        return PlaybackTransitionSnapshot(image: image, isVideoFrame: false)
    }
    func makeCurrentVideoFrameTransitionSnapshot() -> PlaybackTransitionSnapshot? { makePlaybackTransitionSnapshot() }
    func makeCurrentVisibleSurfaceTransitionSnapshot() -> PlaybackTransitionSnapshot? {
        guard !isTerminated else { return nil }
        guard let image = firstUsablePlaybackSnapshotImage(
                currentSurfaceSnapshotImage(), surfaceView?.makePlaybackTransitionSnapshotImage()) else { return nil }
        rememberUsablePlaybackSnapshotImage(image)
        return PlaybackTransitionSnapshot(image: image, isVideoFrame: false)
    }
    func isSeekRecoverySnapshotReadyForReveal() -> Bool {
        guard !isTerminated else { return false }
        let snapshot = engine.snapshot(durationHint: durationHint)
        if let targetTime = pendingUserSeekRevealTargetTime {
            let pending = userSeekRevealMetric(targetTime: targetTime)
            return isSeekRecoveryFrameReadyForReveal(pending: pending, snapshot: snapshot)
                || hasSeekRecoveryPausedTargetFrameForReveal(pending: pending, snapshot: snapshot)
        }
        guard let pending = pendingSeekRecoveryMetric else {
            return makeCurrentVisibleSurfaceTransitionSnapshot() != nil
        }
        return isSeekRecoveryFrameReadyForReveal(pending: pending, snapshot: snapshot)
            || hasSeekRecoveryPausedTargetFrameForReveal(pending: pending, snapshot: snapshot)
    }
    func makeCurrentVideoFrameSnapshotView() -> UIView? {
        guard !isTerminated, let image = firstUsablePlaybackSnapshotImage(
                currentVideoFrameSnapshotImage(), currentSurfaceSnapshotImage()) else { return nil }
        rememberUsablePlaybackSnapshotImage(image)
        let imageView = UIImageView(image: image)
        imageView.backgroundColor = .black
        imageView.contentMode = .scaleAspectFit
        imageView.clipsToBounds = true
        imageView.isOpaque = true
        imageView.frame = CGRect(origin: .zero, size: image.size)
        return imageView
    }
    func captureCurrentFrameImage() -> UIImage? { surfaceView?.makePlaybackTransitionSnapshotImage() }
    func captureVideoFrameImage() -> UIImage? {
        guard !isTerminated else { return nil }
        return firstUsablePlaybackSnapshotImage(engine.currentVideoFrameImage(), engine.currentSurfaceSnapshotImage())
    }
    private func currentVideoFrameSnapshotImage() -> UIImage? { isTerminated ? nil : engine.currentVideoFrameImage() }
    func currentSurfaceSnapshotImage() -> UIImage? { isTerminated ? nil : engine.currentSurfaceSnapshotImage() }
    func firstUsablePlaybackSnapshotImage(
        _ first: @autoclosure () -> UIImage?, _ second: @autoclosure () -> UIImage? = nil,
        _ third: @autoclosure () -> UIImage? = nil) -> UIImage? {
        // Snapshot reads can rasterize a UIKit surface or convert a video buffer
        // on main. Evaluate a fallback only if the preceding image is unusable.
        if let image = first(), !image.biliLooksLikeBlackFrame { return image }
        if let image = second(), !image.biliLooksLikeBlackFrame { return image }
        if let image = third(), !image.biliLooksLikeBlackFrame { return image }
        return nil
    }
    func hasVisibleSeekRecoveryFrame(pending: PendingSeekRecoveryMetric, snapshot: PlayerPlaybackSnapshot)
        -> Bool {
        if let renderedVideoTime = snapshot.renderedVideoTime {
            guard isSeekRecoveryMatch(currentTime: renderedVideoTime, pending: pending) else {
                #if DEBUG
                    debugSeekRevealFields["blockingReason"] = "renderedTimeMismatch"
                #endif
                return false
            }
            return hasVisibleSeekRecoveryFrame()
        }
        if snapshot.requiresRenderedVideoTimeForRecovery {
            #if DEBUG
                debugSeekRevealFields["blockingReason"] = "renderedVideoTimeMissing"
            #endif
            return false
        }
        return hasVisibleSeekRecoveryFrame()
    }
    func hasVisibleSeekRecoveryFrame() -> Bool {
        let surfaceImage = currentSurfaceSnapshotImage()
        if let image = firstUsablePlaybackSnapshotImage(surfaceImage) {
            rememberUsablePlaybackSnapshotImage(image)
            return true
        }
        // If the current drawable surface is capturable but black, do not trust the
        // cached video frame: it may still be the frame from before the seek.
        guard surfaceImage == nil else {
            #if DEBUG
                debugSeekRevealFields["blockingReason"] = "surfaceBlack"
            #endif
            return false
        }
        if let image = firstUsablePlaybackSnapshotImage(
            surfaceView?.makePlaybackTransitionSnapshotImage(), currentVideoFrameSnapshotImage()) {
            rememberUsablePlaybackSnapshotImage(image)
            return true
        }
        #if DEBUG
            debugSeekRevealFields["blockingReason"] = "noUsableSurfaceOrVideoSnapshot"
        #endif
        return false
    }
    func rememberUsablePlaybackSnapshotImage(_ image: UIImage) {
        guard !image.biliLooksLikeBlackFrame else { return }
        lastUsablePlaybackSnapshotImage = image
    }
    func attachSurface(_ view: VideoSurfaceContainerView, prefersNativePlaybackControls: Bool = true,
        preservesReadinessDuringSurfaceHandoff: Bool = false, defersPublishedStateUpdates: Bool = false) {
        guard !isTerminated else {
            view.setNativePlaybackControllerEnabled(false)
            return }
        self.prefersNativePlaybackControls = prefersNativePlaybackControls
        surfaceReadinessResetTask?.cancel()
        surfaceReadinessResetTask = nil
        let isNewSurface = surfaceView !== view
        let preservesActiveCustomPictureInPictureLayer = pictureInPictureController?.isPictureInPictureActive == true
        let usesNativePlaybackControls = engine.usesNativePlaybackControls && prefersNativePlaybackControls
            && !preservesActiveCustomPictureInPictureLayer
        let shouldAttachDirectSurface = (!usesNativePlaybackControls && nativePlaybackController != nil)
            || preservesActiveCustomPictureInPictureLayer
        if isNewSurface || shouldAttachDirectSurface {
            PlayerMetricsLog.diagnostic(
                "surface attach view=\(ObjectIdentifier(view).hashValue) isNew=\(isNewSurface) preserve=\(preservesReadinessDuringSurfaceHandoff) hasPresented=\(hasPresentedPlayback) ready=\(isPlaybackSurfaceReady) currentReady=\(isCurrentPlaybackSurfaceReadyForDisplay) engineHasMedia=\(engine.hasMedia)"
            )
            #if DEBUG
                onVideoDetailPlaybackDiagnosticSurfaceEvent?(.attached(
                        surfaceID: ObjectIdentifier(view), playerID: debugAVPlayerIdentity,
                        playerItemID: debugAVPlayerItemIdentity))
            #endif
            cancelUserSeekRevealDeadline(reason: "surfaceChanged")
            surfaceAttachmentGeneration &+= 1
            let generation = surfaceAttachmentGeneration
            let nextReady = shouldPreservePlaybackReadinessDuringSurfaceHandoff(preservesReadinessDuringSurfaceHandoff)
            if isCurrentPlaybackSurfaceReadyForDisplay != nextReady {
                if defersPublishedStateUpdates {
                    DispatchQueue.main.async { [weak self] in
                        guard let self, !self.isTerminated, self.surfaceAttachmentGeneration == generation,
                            self.isCurrentPlaybackSurfaceReadyForDisplay != nextReady
                        else { return }
                        self.isCurrentPlaybackSurfaceReadyForDisplay = nextReady
                    }
                } else {
                    isCurrentPlaybackSurfaceReadyForDisplay = nextReady
                }
            }
        }
        surfaceView = view
        view.setVideoGravity(currentVideoGravity)
        view.setMirrorTransform(videoMirrorTransform)
        view.setAutomaticPictureInPictureFromInlineAllowed(allowsAutomaticPictureInPictureFromInline)
        view.setNativePlaybackControllerEnabled(usesNativePlaybackControls)
        if usesNativePlaybackControls {
            let controller = view.nativePlayerViewController
            nativePlaybackController = controller
            controller.delegate = self
            engine.attachNativePlaybackController(controller)
            releasePictureInPictureController()
            applyPictureInPicturePreferenceToNativePlaybackController()
        } else {
            if let nativePlaybackController {
                nativePlaybackController.delegate = nil
                nativePlaybackController.allowsPictureInPicturePlayback = false
                engine.detachNativePlaybackController(nativePlaybackController)
                self.nativePlaybackController = nil
            }
            engine.detachNativePlaybackController(view.nativePlayerViewController)
        }
        if isNewSurface || shouldAttachDirectSurface { engine.attachSurface(view.drawableView) }
        if !defersPublishedStateUpdates {
            view.setPictureInPictureEnabled(isPictureInPictureEnabled)
        }
        configurePictureInPictureIfNeeded()
        if isNewSurface || shouldAttachDirectSurface, engine.hasMedia { engine.refreshSurfaceLayout() }
        markSurfaceLayoutRefreshed()
        if isNewSurface || shouldAttachDirectSurface {
            if defersPublishedStateUpdates {
                let generation = surfaceAttachmentGeneration
                DispatchQueue.main.async { [weak self] in
                    guard let self, !self.isTerminated, self.hasCurrentSurface(generation: generation) else { return }
                    self.scheduleCurrentSurfaceReadinessConfirmationIfNeeded(generation: generation)
                    self.schedulePendingEngineFirstFrameConsumptionIfNeeded(generation: generation)
                    self.schedulePlaybackActivationAfterSurfaceAttachIfNeeded(generation: generation)
                    self.stabilizeSurfaceLayoutAfterGeometryChange()
                }
            } else {
                scheduleCurrentSurfaceReadinessConfirmationIfNeeded(generation: surfaceAttachmentGeneration)
                schedulePendingEngineFirstFrameConsumptionIfNeeded(generation: surfaceAttachmentGeneration)
                schedulePlaybackActivationAfterSurfaceAttachIfNeeded(generation: surfaceAttachmentGeneration)
                stabilizeSurfaceLayoutAfterGeometryChange()
            }
        }
    }
    func attachNativePlaybackController(_ controller: AVPlayerViewController) {
        guard !isTerminated else { return }
        if nativePlaybackController !== controller {
            nativePlaybackController?.delegate = nil
            isNativePictureInPictureActive = false
        }
        nativePlaybackController = controller
        controller.delegate = self
        engine.attachNativePlaybackController(controller)
        applyPictureInPicturePreferenceToNativePlaybackController()
        configurePictureInPictureIfNeeded()
        if engine.hasMedia { engine.refreshSurfaceLayout() }
    }
    func detachNativePlaybackController(_ controller: AVPlayerViewController) {
        if !isTerminated { engine.detachNativePlaybackController(controller) }
        if nativePlaybackController === controller {
            controller.delegate = nil
            nativePlaybackController = nil
            isNativePictureInPictureActive = false
            syncPictureInPictureState()
        }
    }
    func setVideoGravity(_ gravity: AVLayerVideoGravity) {
        guard !isTerminated else { return }
        let nextMode = PlayerVideoAspectMode(videoGravity: gravity)
        if videoAspectMode != nextMode { videoAspectMode = nextMode }
        let changed = currentVideoGravity != gravity
        currentVideoGravity = gravity
        surfaceView?.setVideoGravity(gravity)
        guard changed else { return }
        engine.setVideoGravity(gravity)
        engine.refreshSurfaceLayout()
        markSurfaceLayoutRefreshed()
    }
    func setVideoAspectMode(_ mode: PlayerVideoAspectMode) {
        guard !isTerminated else { return }
        if videoAspectMode != mode { videoAspectMode = mode }
        setVideoGravity(mode.videoGravity)
    }
    func setVideoMirrorTransform(_ transform: PlayerVideoMirrorTransform) {
        guard !isTerminated else { return }
        guard videoMirrorTransform != transform else { return }
        videoMirrorTransform = transform
        surfaceView?.setMirrorTransform(transform)
    }
    func toggleHorizontalMirror() {
        var next = videoMirrorTransform
        next.toggleHorizontal()
        setVideoMirrorTransform(next)
    }
    func toggleVerticalMirror() {
        var next = videoMirrorTransform
        next.toggleVertical()
        setVideoMirrorTransform(next)
    }
    func resetVideoMirrorTransform() {
        setVideoMirrorTransform(.identity)
    }
    func setFullscreenScreenLocked(_ locked: Bool) {
        guard isFullscreenScreenLocked != locked else { return }
        isFullscreenScreenLocked = locked
        let scene = surfaceHostWindowScene ?? UIApplication.shared.playbackDetailForegroundKeyWindow?.windowScene
        VideoFullscreenOrientationLease.shared.setOrientationLocked(locked, in: scene)
    }
    var isExternalPlaybackActive: Bool { engine.isExternalPlaybackActive }
    var usesLocalHLSBridgeForPlayback: Bool { engineDiagnostics.usesLocalHLSBridge }
    /// Recalls external AirPlay video to local display in-place (preserving direct MP4 with zero rebuffer),
    /// pauses local playback to avoid audio/video split if system audio route lingers on TV,
    /// and suppresses automatic re-engagement until user re-enters the cast page or connects a new AirPlay route.
    func exitAirPlayExternalPlaybackToLocal() {
        guard !isTerminated else { return }
        airPlayStore.setSuppressesAutomaticAirPlayExternalPlayback(true)
        airPlayDirectSwitchTask?.cancel()
        airPlayDirectSwitchTask = nil
        airPlayStore.setIsSwitchingAirPlayDirectStream(false)
        engine.setExternalPlaybackAllowed(false)
        isExternalPlaybackActivePublished = engine.isExternalPlaybackActive
        pause()
    }
    /// Re-enables AirPlay external playback eligibility when user explicitly re-enters the cast page or chooses AirPlay.
    func resumeAirPlayExternalPlaybackEligibility() {
        guard !isTerminated else { return }
        airPlayStore.setSuppressesAutomaticAirPlayExternalPlayback(false)
        if isUsingAirPlayDirectStream && !usesLocalHLSBridgeForPlayback {
            engine.setExternalPlaybackAllowed(true)
            isExternalPlaybackActivePublished = engine.isExternalPlaybackActive
        }
    }
    @discardableResult func switchToExternalDirectStream(url: URL, headers: [String: String]) -> Bool {
        guard !isTerminated else { return false }
        airPlayStore.setSuppressesAutomaticAirPlayExternalPlayback(false)
        let switched = engine.switchToExternalDirectStream(url: url, headers: headers)
        if switched {
            airPlayDirectStreamURL = url
            airPlayStore.setIsUsingAirPlayDirectStream(true)
            airPlayStore.setAirPlayDirectStreamErrorMessage(nil)
            diagnosticsStore.setEngineDiagnostics(engine.diagnostics)
            isExternalPlaybackActivePublished = engine.isExternalPlaybackActive
        }
        return switched
    }
    private func recordAirPlayResolvedQualityMetadata(
        from media: BiliAPIClient.CastResolvedMedia,
        requestedQuality: Int?
    ) {
        airPlayStore.setAirPlayDirectStreamQuality(media.actualQuality ?? requestedQuality)
        airPlayStore.setAirPlayDirectStreamQualityTitle(media.qualityTitle)
        if !media.availableQualities.isEmpty {
            airPlayStore.setAirPlayAvailableQualities(media.availableQualities)
        }
    }
    @discardableResult func ensureAirPlayDirectStreamIfNeeded(preferredQuality: Int? = nil) async -> String? {
        guard !isTerminated, !isAudioOnlyPlayback else { return nil }
        airPlayStore.setSuppressesAutomaticAirPlayExternalPlayback(false)
        if isUsingAirPlayDirectStream && !usesLocalHLSBridgeForPlayback {
            if preferredQuality == nil || airPlayDirectStreamQuality == preferredQuality {
                engine.setExternalPlaybackAllowed(true)
                isExternalPlaybackActivePublished = engine.isExternalPlaybackActive
                airPlayStore.setAirPlayDirectStreamErrorMessage(nil)
                return nil
            }
        }
        if let existingTask = airPlayDirectSwitchTask {
            return await existingTask.value
        }
        guard let resolver = resolveAirPlayDirectStream else { return nil }
        airPlayStore.setIsSwitchingAirPlayDirectStream(true)
        airPlayStore.setAirPlayDirectStreamErrorMessage(nil)
        let task = Task<String?, Never> { @MainActor [weak self] in
            guard let self else { return nil }
            defer {
                self.airPlayStore.setIsSwitchingAirPlayDirectStream(false)
                self.airPlayDirectSwitchTask = nil
            }
            do {
                let media = try await resolver(preferredQuality)
                guard !Task.isCancelled, !self.isTerminated else { return nil }
                self.airPlayDirectStreamURL = media.url
                self.recordAirPlayResolvedQualityMetadata(from: media, requestedQuality: preferredQuality)
                if self.engine.hasMedia {
                    self.mediaPreparationTask?.cancel()
                    self.mediaPreparationTask = nil
                    let switched = self.switchToExternalDirectStream(url: media.url, headers: [:])
                    if !switched {
                        let message = "当前画面暂无法准备隔空播放，请稍后重试"
                        self.airPlayStore.setAirPlayDirectStreamErrorMessage(message)
                        return message
                    }
                    return nil
                }
                self.airPlayStore.setIsUsingAirPlayDirectStream(true)
                if self.mediaPreparationTask != nil {
                    self.mediaPreparationTask?.cancel()
                    self.mediaPreparationTask = nil
                    self.mediaPreparationGeneration &+= 1
                    self.prepareMediaAndPlay()
                }
                return nil
            } catch {
                guard !Task.isCancelled, !self.isTerminated else { return nil }
                let message = error.localizedDescription
                self.airPlayStore.setAirPlayDirectStreamErrorMessage(message)
                return message
            }
        }
        airPlayDirectSwitchTask = task
        return await task.value
    }
    func switchAirPlayDirectStreamQuality(
        preferredQuality: Int,
        resolveMedia: ((_ preferredQuality: Int) async throws -> BiliAPIClient.CastResolvedMedia)? = nil
    ) async throws -> BiliAPIClient.CastResolvedMedia {
        guard !isTerminated, !isAudioOnlyPlayback else {
            throw BiliAPIError.emptyPlayURL
        }
        airPlayDirectSwitchTask?.cancel()
        airPlayDirectSwitchTask = nil
        airPlayStore.setIsSwitchingAirPlayDirectStream(true)
        airPlayStore.setAirPlayDirectStreamErrorMessage(nil)
        defer { airPlayStore.setIsSwitchingAirPlayDirectStream(false) }

        let media: BiliAPIClient.CastResolvedMedia
        if let resolveMedia {
            media = try await resolveMedia(preferredQuality)
        } else if let resolver = resolveAirPlayDirectStream {
            media = try await resolver(preferredQuality)
        } else {
            throw BiliAPIError.emptyPlayURL
        }
        guard !Task.isCancelled, !isTerminated else {
            throw CancellationError()
        }

        airPlayDirectStreamURL = media.url
        recordAirPlayResolvedQualityMetadata(from: media, requestedQuality: preferredQuality)
        if engine.hasMedia {
            mediaPreparationTask?.cancel()
            mediaPreparationTask = nil
            let switched = switchToExternalDirectStream(url: media.url, headers: [:])
            if !switched {
                let message = "当前画面暂无法切换清晰度，请稍后重试"
                airPlayStore.setAirPlayDirectStreamErrorMessage(message)
                throw NSError(
                    domain: "cc.bili.cast.airplay",
                    code: -1,
                    userInfo: [NSLocalizedDescriptionKey: message]
                )
            }
        } else {
            airPlayStore.setIsUsingAirPlayDirectStream(true)
            if mediaPreparationTask != nil {
                mediaPreparationTask?.cancel()
                mediaPreparationTask = nil
                mediaPreparationGeneration &+= 1
                prepareMediaAndPlay()
            }
        }
        return media
    }
    private func configureAirPlayRouteObservation() {
        airPlayRouteCancellable = DLNACastSessionManager.shared.$airPlayRouteName
            .removeDuplicates()
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] routeName in
                guard let self, !self.isTerminated else { return }
                guard routeName != nil else {
                    // System AirPlay route cleared: lift suppression so future Control Center AirPlay works normally.
                    self.airPlayStore.setSuppressesAutomaticAirPlayExternalPlayback(false)
                    return
                }
                guard !self.isAudioOnlyPlayback, !self.suppressesAutomaticAirPlayExternalPlayback else { return }
                guard ActivePlaybackCoordinator.shared.isActive(self) || self.engine.hasMedia || self.wantsAutoplay else {
                    return
                }
                Task { @MainActor [weak self] in
                    _ = await self?.ensureAirPlayDirectStreamIfNeeded()
                }
            }
    }
    func setContentOverlay(_ overlay: AnyView?) {
        guard !isTerminated else { return }
        engine.setContentOverlay(overlay)
        engine.refreshSurfaceLayout()
        markSurfaceLayoutRefreshed()
    }
    func setDanmakuControls(isEnabled: Bool, onToggle: (() -> Void)?, onShowSettings: (() -> Void)?) {
        guard !isTerminated else { return }
        engine.setDanmakuControls(isEnabled: isEnabled, onToggle: onToggle, onShowSettings: onShowSettings)
    }
    func setQualityControls(_ controls: PlayerQualityControls?) {
        guard !isTerminated else { return }
        engine.setQualityControls(controls)
    }
    func detachSurface(
        _ view: VideoSurfaceContainerView, preservesReadinessDuringSurfaceHandoff: Bool = false,
        defersPublishedStateUpdates: Bool = false
    ) {
        guard surfaceView === view else { return }
        PlayerMetricsLog.diagnostic(
            "surface detach view=\(ObjectIdentifier(view).hashValue) preserve=\(preservesReadinessDuringSurfaceHandoff) hasPresented=\(hasPresentedPlayback) ready=\(isPlaybackSurfaceReady) currentReady=\(isCurrentPlaybackSurfaceReadyForDisplay) engineHasMedia=\(engine.hasMedia)"
        )
        #if DEBUG
            onVideoDetailPlaybackDiagnosticSurfaceEvent?(.detached(
                    surfaceID: ObjectIdentifier(view), playerID: debugAVPlayerIdentity,
                    playerItemID: debugAVPlayerItemIdentity))
        #endif
        cancelUserSeekRevealDeadline(reason: "surfaceDetached")
        surfaceAttachmentGeneration &+= 1
        let generation = surfaceAttachmentGeneration
        surfaceReadinessConfirmationTask?.cancel()
        surfaceReadinessConfirmationTask = nil
        surfaceLayoutStabilizationTask?.cancel()
        surfaceLayoutStabilizationTask = nil
        let preservesReadiness = shouldPreservePlaybackReadinessDuringSurfaceHandoff(
            preservesReadinessDuringSurfaceHandoff)
        if isCurrentPlaybackSurfaceReadyForDisplay != preservesReadiness {
            if defersPublishedStateUpdates {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.surfaceAttachmentGeneration == generation,
                        self.isCurrentPlaybackSurfaceReadyForDisplay != preservesReadiness
                    else { return }
                    self.isCurrentPlaybackSurfaceReadyForDisplay = preservesReadiness
                }
            } else {
                isCurrentPlaybackSurfaceReadyForDisplay = preservesReadiness
            }
        }
        scheduleSurfaceReadinessResetIfNeeded(
            generation: generation,
            delayNanoseconds: preservesReadiness ? Self.surfaceHandoffReadinessResetDelayNanoseconds : 180_000_000,
            defersPublishedStateUpdates: defersPublishedStateUpdates)
        playbackRecoveryWatchdogTask?.cancel()
        playbackRecoveryWatchdogTask = nil
        if !isTerminated {
            engine.setContentOverlay(nil)
            engine.setDanmakuControls(isEnabled: false, onToggle: nil, onShowSettings: nil)
            engine.setQualityControls(nil)
            engine.detachNativePlaybackController(view.nativePlayerViewController)
            engine.detachSurface(view.drawableView)
        }
        view.setNativePlaybackControllerEnabled(false)
        if nativePlaybackController === view.nativePlayerViewController {
            nativePlaybackController?.delegate = nil
            nativePlaybackController = nil
            isNativePictureInPictureActive = false
        }
        surfaceView = nil
    }
    func beginSurfaceMigrationHold() {
        guard !isTerminated, hasPresentedPlayback, engine.hasMedia else { return }
        isSurfaceMigrating = true
        surfaceMigrationTask?.cancel()
        surfaceMigrationTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: Self.surfaceMigrationHoldNanoseconds)
            guard let self, !Task.isCancelled else { return }
            self.isSurfaceMigrating = false
            self.surfaceMigrationTask = nil
        }
    }
    func endSurfaceMigrationHold() {
        surfaceMigrationTask?.cancel()
        surfaceMigrationTask = nil
        isSurfaceMigrating = false
    }
    private func shouldPreservePlaybackReadinessDuringSurfaceHandoff(_ requested: Bool) -> Bool {
        requested && hasPresentedPlayback && isPlaybackSurfaceReady && engine.hasMedia && errorMessage == nil
            && !isTerminated
    }
    private func scheduleSurfaceReadinessResetIfNeeded(
        generation: Int, delayNanoseconds: UInt64 = 180_000_000, defersPublishedStateUpdates: Bool = false
    ) {
        surfaceReadinessResetTask?.cancel()
        guard hasPresentedPlayback, isPlaybackSurfaceReady else {
            if defersPublishedStateUpdates {
                surfaceReadinessResetTask = nil
                guard isPlaybackSurfaceReady || isCurrentPlaybackSurfaceReadyForDisplay else { return }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.surfaceAttachmentGeneration == generation, self.surfaceView == nil else {
                        return
                    }
                    if self.isPlaybackSurfaceReady { self.isPlaybackSurfaceReady = false }
                    if self.isCurrentPlaybackSurfaceReadyForDisplay {
                        self.isCurrentPlaybackSurfaceReadyForDisplay = false
                    }
                }
            } else {
                if isPlaybackSurfaceReady { isPlaybackSurfaceReady = false }
                if isCurrentPlaybackSurfaceReadyForDisplay { isCurrentPlaybackSurfaceReadyForDisplay = false }
                surfaceReadinessResetTask = nil
            }
            return }
        surfaceReadinessResetTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delayNanoseconds)
            guard let self, !Task.isCancelled, !self.isTerminated, self.surfaceAttachmentGeneration == generation,
                self.surfaceView == nil else { return }
            self.isPlaybackSurfaceReady = false
            self.isCurrentPlaybackSurfaceReadyForDisplay = false
            self.surfaceReadinessResetTask = nil
        }
    }
    private func scheduleCurrentSurfaceReadinessConfirmationIfNeeded(generation: Int) {
        surfaceReadinessConfirmationTask?.cancel()
        guard hasPresentedPlayback, isPlaybackSurfaceReady, hasCurrentSurface(generation: generation),
            !confirmCurrentSurfaceReady(generation: generation) else {
            surfaceReadinessConfirmationTask = nil
            return }
        surfaceReadinessConfirmationTask = Task { @MainActor [weak self] in
            defer { self?.clearSurfaceReadinessConfirmationTaskIfCurrent(generation: generation) }
            for delay in Self.currentSurfaceReadinessConfirmationDelays {
                try? await Task.sleep(nanoseconds: delay)
                guard let self, !Task.isCancelled, !self.isTerminated, self.hasCurrentSurface(generation: generation),
                    self.hasPresentedPlayback, self.isPlaybackSurfaceReady else { return }
                self.refreshSurfaceLayout()
                if self.confirmCurrentSurfaceReady(generation: generation) { return }
            }
            guard let self, !Task.isCancelled, !self.isTerminated, self.hasCurrentSurface(generation: generation),
                self.hasPresentedPlayback, self.isPlaybackSurfaceReady else { return }
            self.refreshSurfaceLayout()
            _ = self.confirmCurrentSurfaceReady(generation: generation)
        }
    }
    private func confirmCurrentSurfaceReady(generation: Int) -> Bool {
        guard !isAwaitingAppBackgroundSurfaceRecovery, hasCurrentSurface(generation: generation) else { return false }
        if let image = firstUsablePlaybackSnapshotImage(
            currentSurfaceSnapshotImage(), surfaceView?.makePlaybackTransitionSnapshotImage(),
            currentVideoFrameSnapshotImage()) {
            rememberUsablePlaybackSnapshotImage(image)
        } else if canTrustCurrentPlaybackSurfaceWithoutSnapshot(generation: generation) {
            PlayerMetricsLog.diagnostic(
                "surface ready trustedWithoutSnapshot generation=\(generation) hasPresented=\(hasPresentedPlayback) ready=\(isPlaybackSurfaceReady) phase=\(playbackPhase)"
            )
        } else { return false }
        isCurrentPlaybackSurfaceReadyForDisplay = true
        return true
    }
    private func canTrustCurrentPlaybackSurfaceWithoutSnapshot(generation: Int) -> Bool {
        hasCurrentSurface(generation: generation) && hasPresentedPlayback && isPlaybackSurfaceReady && engine.hasMedia
            && errorMessage == nil && !isPreparing && playbackPhase != .waitingForFirstFrame
    }
    func validateCurrentPlaybackSurfaceReadyForReveal() -> Bool {
        guard !isTerminated, surfaceView != nil else { return false }
        if makeCurrentVisibleSurfaceTransitionSnapshot() != nil {
            isCurrentPlaybackSurfaceReadyForDisplay = true
            PlayerMetricsLog.diagnostic(
                "surface reveal visibleSnapshot generation=\(surfaceAttachmentGeneration) layoutGeneration=\(surfaceLayoutGeneration)"
            )
            return true
        }
        guard canTrustCurrentPlaybackSurfaceWithoutSnapshot(generation: surfaceAttachmentGeneration),
            DispatchTime.now().uptimeNanoseconds >= currentSurfaceRevealHoldUntilNanoseconds else { return false }
        isCurrentPlaybackSurfaceReadyForDisplay = true
        PlayerMetricsLog.diagnostic(
            "surface reveal trustedAfterSettle generation=\(surfaceAttachmentGeneration) layoutGeneration=\(surfaceLayoutGeneration) phase=\(playbackPhase)"
        )
        return true
    }
    private func clearSurfaceReadinessConfirmationTaskIfCurrent(generation: Int) {
        guard hasCurrentSurface(generation: generation) else { return }
        surfaceReadinessConfirmationTask = nil
    }
    func refreshSurfaceLayout() {
        guard !isTerminated, surfaceView != nil else { return }
        engine.refreshSurfaceLayout()
        markSurfaceLayoutRefreshed()
    }
    func stabilizeSurfaceLayoutAfterGeometryChange() {
        guard !isTerminated, surfaceView != nil else { return }
        holdCurrentSurfaceRevealForGeometrySettle()
        surfaceLayoutStabilizationTask?.cancel()
        let generation = surfaceAttachmentGeneration
        surfaceLayoutStabilizationTask = Task { @MainActor [weak self] in
            defer { if self?.surfaceAttachmentGeneration == generation { self?.surfaceLayoutStabilizationTask = nil } }
            for delay in Self.surfaceLayoutStabilizationDelays {
                if delay > 0 { try? await Task.sleep(nanoseconds: delay) } else { await Task.yield() }
                guard let self, !Task.isCancelled, !self.isTerminated, self.hasCurrentSurface(generation: generation)
                else { return }
                self.refreshSurfaceLayout()
            }
        }
    }
    private func holdCurrentSurfaceRevealForGeometrySettle() {
        let holdUntil = DispatchTime.now().uptimeNanoseconds + Self.currentSurfaceRevealSettleDelayNanoseconds
        currentSurfaceRevealHoldUntilNanoseconds = max(currentSurfaceRevealHoldUntilNanoseconds, holdUntil)
    }
    func hasCurrentSurface(generation: Int) -> Bool {
        surfaceAttachmentGeneration == generation && surfaceView != nil
    }
    private func canPreparePlayback() -> Bool {
        !isTerminated && hasPlaybackActivationAuthority && allowsPlaybackInCurrentApplicationState
    }
    func canActivatePlayback() -> Bool {
        !isTerminated && surfaceView != nil && hasPlaybackActivationAuthority && allowsPlaybackInCurrentApplicationState
    }
    func canActivatePlayback(generation: Int) -> Bool {
        !isTerminated && hasCurrentSurface(generation: generation) && hasPlaybackActivationAuthority
            && allowsPlaybackInCurrentApplicationState
    }
    private var hasPlaybackActivationAuthority: Bool {
        ActivePlaybackCoordinator.shared.isActive(self) || hasPendingSeamlessPlaybackHandoff
    }
    private var hasPendingSeamlessPlaybackHandoff: Bool {
        guard let source = seamlessPlaybackHandoffSource else { return false }
        return source !== self && !source.isTerminated
    }
    var allowsPlaybackInCurrentApplicationState: Bool {
        playbackContentMode == .audioOnly || UIApplication.shared.applicationState == .active
            || isPictureInPictureActive || continuesPlaybackInBackground
    }
    private func markSurfaceLayoutRefreshed() {
        guard surfaceView != nil else { return }
        surfaceLayoutGeneration &+= 1
    }
    func playbackSnapshot() -> PlayerPlaybackSnapshot { engine.snapshot(durationHint: duration ?? durationHint) }
    func preferVideoRenditionInCurrentItem(_ variant: PlayVariant) -> Bool {
        guard streamSource.audioURL == variant.audioURL, streamSource.dynamicRange == variant.dynamicRange,
            Self.videoCodecFamily(streamSource.videoStream) == Self.videoCodecFamily(variant.videoStream),
            let videoURL = variant.videoURL, currentHLSVideoRenditionURLs.contains(videoURL),
            let bandwidth = variant.videoStream?.bandwidth ?? variant.bandwidth, bandwidth > 0 else { return false }
        let multiplier = PlaybackEnvironment.current.shouldPreferConservativePlayback ? 0.96 : 1.08
        engine.setPreferredPeakBitRate(Double(bandwidth) * multiplier)
        PlayerMetricsLog.record(.qualitySupplement, metricsID: metricsID, title: title,
            message: "manualInPlace q\(variant.quality) peak=\(Int((Double(bandwidth) * multiplier).rounded()))")
        return true
    }
    private var currentHLSVideoRenditionURLs: Set<URL> {
        var urls = Set<URL>()
        if let videoURL = streamSource.videoURL { urls.insert(videoURL) }
        streamSource.alternateVideoRenditions.forEach { urls.insert($0.videoURL) }
        return urls
    }
    private static func videoCodecFamily(_ stream: DASHStream?) -> String? {
        if let codecid = stream?.codecid {
            switch codecid {
            case 7: return "avc"
            case 12: return "hevc"
            case 13: return "av1"
            default: break
            }
        }
        let codec = (stream?.codecs ?? "").lowercased()
        if codec.contains("avc1") || codec.contains("avc3") { return "avc" }
        if codec.contains("hvc1") || codec.contains("hev1") || codec.contains("dvh1") || codec.contains("dvhe") {
            return "hevc"
        }
        if codec.contains("av01") { return "av1" }
        return nil
    }
    func clearMediaPreparationTaskIfCurrent(_ generation: Int) {
        guard generation == mediaPreparationGeneration else { return }
        mediaPreparationTask = nil
    }
    func rebuildMediaAfterPlaybackInterruption(allowsDetachedSurface: Bool = false) {
        guard !isTerminated else { return }
        guard mediaPreparationTask == nil else { return }
        cancelAppBackgroundResumeRecovery()
        let baselineSurfaceGeneration = surfaceAttachmentGeneration
        guard allowsDetachedSurface || hasCurrentSurface(generation: baselineSurfaceGeneration),
            ActivePlaybackCoordinator.shared.isActive(self) else { return }
        let restoreTime = currentTime
        isPreparing = false
        mediaPreparationGeneration &+= 1
        let preparationGeneration = mediaPreparationGeneration
        mediaPreparationTask = Task(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            do {
                try await self.engine.prepare(source: self.streamSourceForPreparation())
                guard !Task.isCancelled, !self.isTerminated, preparationGeneration == self.mediaPreparationGeneration,
                    allowsDetachedSurface || self.hasCurrentSurface(generation: baselineSurfaceGeneration),
                    ActivePlaybackCoordinator.shared.isActive(self) else {
                    self.clearMediaPreparationTaskIfCurrent(preparationGeneration)
                    return }
                self.clearMediaPreparationTaskIfCurrent(preparationGeneration)
                if restoreTime > 0, let time = self.engine.seek(toTime: restoreTime) {
                    self.updatePlaybackTime(time, force: true, countsAsNaturalPlayback: false)
                }
                if self.wantsAutoplay { self.startPreparedPlayback() } else { self.refreshPlaybackState() }
            } catch {
                guard !Task.isCancelled, !self.isTerminated, preparationGeneration == self.mediaPreparationGeneration,
                    allowsDetachedSurface || self.hasCurrentSurface(generation: baselineSurfaceGeneration),
                    ActivePlaybackCoordinator.shared.isActive(self) else {
                    self.clearMediaPreparationTaskIfCurrent(preparationGeneration)
                    return }
                self.clearMediaPreparationTaskIfCurrent(preparationGeneration)
                self.recordPlaybackFailure(message: error.localizedDescription, reason: self.engine.lastFailureReason)
                self.isPreparing = false
                self.onPlaybackFailureWithReason?(self.errorMessage, self.lastFailureReason)
                self.onPlaybackFailure?(self.errorMessage)
            }
        }
    }
    var standbyPreviewAVPlayer: AVPlayer? { engine.danmakuSyncPlayer }
    var currentBufferAheadSeconds: TimeInterval { engine.currentBufferAheadSeconds }
    /// Silently preloads and decodes the standby next video offscreen without activating audio focus or NowPlaying.
    func prepareForStandbyPrewarm(priority: TaskPriority = .utility) {
        guard !isTerminated, !engine.hasMedia, mediaPreparationTask == nil else { return }
        let hasPlayableSource =
            playbackContentMode == .audioOnly ? streamSource.audioURL != nil : streamSource.videoURL != nil
        guard hasPlayableSource else {
            didFailStandbyPrewarm = true
            return
        }
        isStandbyPrewarm = true
        isStandbyReady = false
        didFailStandbyPrewarm = false
        wantsAutoplay = false
        engine.setStandbyPrewarmMode(true)
        engine.setTemporaryAudioSuppressed(true)
        mediaPreparationGeneration &+= 1
        let preparationGeneration = mediaPreparationGeneration
        let preparationSource = streamSourceForPreparation()
        if engine.prepareSynchronouslyIfPossible(source: preparationSource) {
            diagnosticsStore.setPrepareElapsedMilliseconds(elapsedMilliseconds())
            isStandbyReady = true
            isPreparing = false
            return
        }
        mediaPreparationTask = Task(priority: priority) { [weak self] in
            guard let self else { return }
            do {
                try await self.engine.prepare(source: preparationSource)
                guard !Task.isCancelled, !self.isTerminated, preparationGeneration == self.mediaPreparationGeneration
                else {
                    self.clearMediaPreparationTaskIfCurrent(preparationGeneration)
                    return
                }
                self.clearMediaPreparationTaskIfCurrent(preparationGeneration)
                if self.isStandbyPrewarm {
                    self.diagnosticsStore.setPrepareElapsedMilliseconds(self.elapsedMilliseconds())
                    self.isStandbyReady = true
                    self.isPreparing = false
                } else if ActivePlaybackCoordinator.shared.isActive(self) {
                    self.diagnosticsStore.setPrepareElapsedMilliseconds(self.elapsedMilliseconds())
                    PlayerMetricsLog.record(
                        .prepareReturned, metricsID: self.metricsID, title: self.title, message: self.elapsedMessage())
                    if self.wantsAutoplay {
                        if self.canActivatePlayback() {
                            self.startPreparedPlayback()
                        } else {
                            self.isPreparing = false
                            self.isBuffering = false
                            self.isPlaying = true
                            self.playbackPhase = .waitingForFirstFrame
                            self.loadingProgressStore.setLoadingProgress(max(self.loadingProgress, 0.78))
                            self.engine.setTemporaryAudioSuppressed(self.surfaceView == nil)
                            PlayerMetricsLog.record(
                                .playRequested, metricsID: self.metricsID, title: self.title,
                                message: self.elapsedMessage())
                            self.engine.play()
                            self.engine.setPlaybackRate(self.playbackRate.rawValue)
                            self.refreshPlaybackState()
                            self.schedulePlaybackRecoveryWatchdog(reason: .firstFrame)
                        }
                    } else {
                        self.engine.setTemporaryAudioSuppressed(false)
                        self.isPreparing = false
                        self.refreshPlaybackState()
                    }
                }
            } catch {
                guard !Task.isCancelled, !self.isTerminated, preparationGeneration == self.mediaPreparationGeneration
                else {
                    self.clearMediaPreparationTaskIfCurrent(preparationGeneration)
                    return
                }
                self.clearMediaPreparationTaskIfCurrent(preparationGeneration)
                if self.isStandbyPrewarm {
                    self.didFailStandbyPrewarm = true
                    self.isPreparing = false
                } else {
                    self.recordPlaybackFailure(message: error.localizedDescription, reason: self.engine.lastFailureReason)
                    self.isPreparing = false
                    self.onPlaybackFailureWithReason?(self.errorMessage, self.lastFailureReason)
                    self.onPlaybackFailure?(self.errorMessage)
                }
            }
        }
    }
    /// Starts preparing a direct live stream immediately before the UIKit/SwiftUI player surface finishes mounting,
    /// shaving off surface-construction latency while keeping audio muted until the first frame presents.
    func prepareForImmediateLiveStartup() {
        guard !isTerminated, isLiveStream, playbackContentMode == .video, !engine.hasMedia,
            mediaPreparationTask == nil, allowsPlaybackInCurrentApplicationState,
            !DLNACastSessionManager.shared.isAirPlayRouteActive
        else { return }
        guard streamSource.videoURL != nil else { return }
        ActivePlaybackCoordinator.shared.activate(self)
        wantsAutoplay = true
        isPreparing = true
        loadingProgressStore.setLoadingProgress(max(loadingProgress, 0.12))
        playbackPhase = .preparing
        diagnosticsStore.setRecoveryAttemptCount(0)
        errorMessage = nil
        diagnosticsStore.setLastFailureReason(nil)
        engine.setTemporaryAudioSuppressed(true)
        mediaPreparationGeneration &+= 1
        let preparationGeneration = mediaPreparationGeneration
        pendingEngineFirstFrameTime = nil
        let preparationSource = streamSourceForPreparation()
        mediaPreparationTask = Task(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            do {
                try await self.engine.prepare(source: preparationSource)
                guard !Task.isCancelled, !self.isTerminated,
                    preparationGeneration == self.mediaPreparationGeneration,
                    ActivePlaybackCoordinator.shared.isActive(self)
                else {
                    self.clearMediaPreparationTaskIfCurrent(preparationGeneration)
                    return
                }
                self.diagnosticsStore.setPrepareElapsedMilliseconds(self.elapsedMilliseconds())
                self.clearMediaPreparationTaskIfCurrent(preparationGeneration)
                self.loadingProgressStore.setLoadingProgress(max(self.loadingProgress, 0.72))
                if self.wantsAutoplay, self.canActivatePlayback() {
                    self.startPreparedPlayback()
                } else {
                    self.refreshPlaybackState()
                }
            } catch {
                guard !Task.isCancelled, !self.isTerminated,
                    preparationGeneration == self.mediaPreparationGeneration,
                    ActivePlaybackCoordinator.shared.isActive(self)
                else {
                    self.clearMediaPreparationTaskIfCurrent(preparationGeneration)
                    return
                }
                self.diagnosticsStore.setPrepareElapsedMilliseconds(self.elapsedMilliseconds())
                self.clearMediaPreparationTaskIfCurrent(preparationGeneration)
                self.recordPlaybackFailure(message: error.localizedDescription, reason: self.engine.lastFailureReason)
                self.isPreparing = false
                self.onPlaybackFailureWithReason?(self.errorMessage, self.lastFailureReason)
                self.onPlaybackFailure?(self.errorMessage)
            }
        }
    }
    /// Promotes a standby pre-decoded player to the active foreground video and restores audio/playback cleanly.
    func promoteFromStandbyPrewarm(shouldAutoplay: Bool, playbackRate: BiliPlaybackRate) {
        guard !isTerminated else { return }
        metricsStartTime = CACurrentMediaTime()
        isStandbyPrewarm = false
        engine.setStandbyPrewarmMode(false)
        setPlaybackRate(playbackRate)
        setPlaybackIntent(shouldAutoplay)
        restoreAudioAfterCancelledNavigation()
        ActivePlaybackCoordinator.shared.activate(self)
        errorMessage = nil
        diagnosticsStore.setLastFailureReason(nil)
        syncRemotePlaybackControls()
        if engine.hasMedia {
            let standbyPrepareMs = prepareElapsedMilliseconds ?? 0
            diagnosticsStore.setPrepareElapsedMilliseconds(standbyPrepareMs)
            PlayerMetricsLog.record(
                .prepareReturned, metricsID: metricsID, title: title, message: "\(standbyPrepareMs)ms standby")
            if shouldAutoplay {
                if surfaceView != nil {
                    startPreparedPlayback()
                } else {
                    wantsAutoplay = true
                    isPreparing = false
                    isBuffering = false
                    isPlaying = true
                    playbackPhase = .waitingForFirstFrame
                    loadingProgressStore.setLoadingProgress(max(loadingProgress, 0.78))
                    engine.setTemporaryAudioSuppressed(true)
                    PlayerMetricsLog.record(
                        .playRequested, metricsID: metricsID, title: title, message: elapsedMessage())
                    engine.play()
                    engine.setPlaybackRate(playbackRate.rawValue)
                    refreshPlaybackState()
                    schedulePlaybackRecoveryWatchdog(reason: .firstFrame)
                }
            } else {
                engine.setTemporaryAudioSuppressed(false)
                isPreparing = false
                refreshPlaybackState()
            }
        } else if mediaPreparationTask != nil {
            isPreparing = true
            playbackPhase = .preparing
        } else if shouldAutoplay {
            play()
        }
    }
    func startSeamlessPlaybackHandoff(from source: PlayerStateViewModel) {
        guard !isTerminated, source !== self, !source.isTerminated, ActivePlaybackCoordinator.shared.isActive(source)
        else {
            play()
            return }
        seamlessPlaybackHandoffSource = source
        wantsAutoplay = true
        errorMessage = nil
        diagnosticsStore.setLastFailureReason(nil)
        engine.setTemporaryAudioSuppressed(true)
        syncRemotePlaybackControls()
        let hasPlayableSource =
            playbackContentMode == .audioOnly ? streamSource.audioURL != nil : streamSource.videoURL != nil
        guard hasPlayableSource else {
            seamlessPlaybackHandoffSource = nil
            play()
            return }
        if !engine.hasMedia {
            prepareMediaAndPlay()
            return }
        refreshSeamlessPlaybackHandoffResumeTarget()
        if !applyPendingStartupResumeIfPossible() { startPreparedPlayback() }
    }
    private func refreshSeamlessPlaybackHandoffResumeTarget() {
        guard let source = seamlessPlaybackHandoffSource, source !== self, !source.isTerminated else { return }
        let sourceSnapshot = source.playbackSnapshot()
        let sourceTime = max(sourceSnapshot.currentTime ?? 0, source.currentTime)
        guard sourceTime.isFinite, sourceTime > 0.25 else { return }
        pendingStartupResume = PendingStartupResume(time: sourceTime, reason: "seamlessPlaybackHandoff")
        didApplyResumeTime = true
        cancelStartupResumeRetryTask()
        PlayerMetricsLog.record(.resumeDecision, metricsID: metricsID, title: title,
            message: "player handoff aligned target=\(String(format: "%.2fs", sourceTime))")
    }
    func completeSeamlessPlaybackHandoffIfNeeded() {
        guard let source = seamlessPlaybackHandoffSource else { return }
        seamlessPlaybackHandoffSource = nil
        ActivePlaybackCoordinator.shared.activate(self)
        engine.play()
        engine.setPlaybackRate(playbackRate.rawValue)
        syncRemotePlaybackControls(forceNowPlayingTimeUpdate: true)
        PlayerMetricsLog.record(.playbackRecovery, metricsID: metricsID, title: title, message:
                "playbackHandoff completed from=\(source.playbackContentMode.rawValue) to=\(playbackContentMode.rawValue)"
        )
    }
    func prepareMediaAndPlay() {
        guard !isTerminated else { return }
        guard mediaPreparationTask == nil else { return }
        let hadSurfaceAtPrepareStart = surfaceView != nil
        let baselineSurfaceGeneration = surfaceAttachmentGeneration
        guard hadSurfaceAtPrepareStart
            ? canActivatePlayback(generation: baselineSurfaceGeneration)
            : canPreparePlayback()
        else { return }
        isPreparing = true
        loadingProgressStore.setLoadingProgress(max(loadingProgress, 0.12))
        playbackPhase = .preparing
        diagnosticsStore.setRecoveryAttemptCount(0)
        if !hadSurfaceAtPrepareStart {
            engine.setTemporaryAudioSuppressed(true)
        }
        PlayerMetricsLog.logger.info(
            "prepareRequested id=\(self.metricsID, privacy: .public) elapsedMs=\(PlayerMetricsLog.elapsedMilliseconds(since: self.metricsStartTime), format: .fixed(precision: 1), privacy: .public)"
        )
        PlayerMetricsLog.record(.prepareRequested, metricsID: metricsID, title: title, message: elapsedMessage())
        mediaPreparationGeneration &+= 1
        let preparationGeneration = mediaPreparationGeneration
        pendingEngineFirstFrameTime = nil
        let initialPreparationSource = streamSourceForPreparation()
        let prefersAirPlayDirectOnStartup = DLNACastSessionManager.shared.isAirPlayRouteActive
            && !suppressesAutomaticAirPlayExternalPlayback
            && !isAudioOnlyPlayback && airPlayDirectStreamURL == nil && resolveAirPlayDirectStream != nil
        if !prefersAirPlayDirectOnStartup, initialPreparationSource.resumeTime > 0.25 {
            startStartupMediaWarmup(for: initialPreparationSource)
        }
        if !prefersAirPlayDirectOnStartup,
            engine.prepareSynchronouslyIfPossible(source: initialPreparationSource)
        {
            PlayerMetricsLog.logger.info(
                "prepareReturnedSync id=\(self.metricsID, privacy: .public) elapsedMs=\(PlayerMetricsLog.elapsedMilliseconds(since: self.metricsStartTime), format: .fixed(precision: 1), privacy: .public)"
            )
            PlayerMetricsLog.record(
                .prepareReturned, metricsID: metricsID, title: title, message: elapsedMessage())
            diagnosticsStore.setPrepareElapsedMilliseconds(elapsedMilliseconds())
            loadingProgressStore.setLoadingProgress(max(loadingProgress, 0.72))
            refreshSeamlessPlaybackHandoffResumeTarget()
            if canActivatePlayback() {
                let didApplyPendingResume = applyPendingStartupResumeIfPossible()
                if !didApplyPendingResume {
                    if startupResumePolicy == .immediate { applyImmediateResumeTimeIfNeeded() }
                    if wantsAutoplay {
                        startPreparedPlayback()
                    } else {
                        isPreparing = false
                        refreshPlaybackState()
                    }
                }
            } else {
                isPreparing = false
                refreshPlaybackState()
            }
            return
        }
        mediaPreparationTask = Task(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            let signpostState = PlayerMetricsLog.beginSignpostedInterval(
                "PlayerPrepare", message: "id=\(self.metricsID) media=\(self.engine.hasMedia)")
            var signpostMessage = "id=\(self.metricsID) preparing"
            defer { PlayerMetricsLog.endSignpostedInterval("PlayerPrepare", signpostState, message: signpostMessage) }
            do {
                var effectivePreparationSource = initialPreparationSource
                if prefersAirPlayDirectOnStartup, let resolver = self.resolveAirPlayDirectStream {
                    self.airPlayStore.setIsSwitchingAirPlayDirectStream(true)
                    defer { self.airPlayStore.setIsSwitchingAirPlayDirectStream(false) }
                    if let media = try? await resolver(nil),
                       !Task.isCancelled, !self.isTerminated,
                       preparationGeneration == self.mediaPreparationGeneration
                    {
                        self.airPlayDirectStreamURL = media.url
                        self.recordAirPlayResolvedQualityMetadata(from: media, requestedQuality: nil)
                        self.airPlayStore.setIsUsingAirPlayDirectStream(true)
                        self.airPlayStore.setAirPlayDirectStreamErrorMessage(nil)
                        effectivePreparationSource = self.streamSourceForPreparation()
                    }
                }
                try await self.engine.prepare(source: effectivePreparationSource)
                let stillEligible = hadSurfaceAtPrepareStart
                    ? self.canActivatePlayback(generation: baselineSurfaceGeneration)
                    : self.canPreparePlayback()
                guard !Task.isCancelled, !self.isTerminated, preparationGeneration == self.mediaPreparationGeneration,
                    stillEligible else {
                    self.clearMediaPreparationTaskIfCurrent(preparationGeneration)
                    return }
                PlayerMetricsLog.logger.info(
                    "prepareReturned id=\(self.metricsID, privacy: .public) elapsedMs=\(PlayerMetricsLog.elapsedMilliseconds(since: self.metricsStartTime), format: .fixed(precision: 1), privacy: .public)"
                )
                PlayerMetricsLog.record(
                    .prepareReturned, metricsID: self.metricsID, title: self.title, message: self.elapsedMessage())
                self.diagnosticsStore.setPrepareElapsedMilliseconds(self.elapsedMilliseconds())
                self.clearMediaPreparationTaskIfCurrent(preparationGeneration)
                self.loadingProgressStore.setLoadingProgress(max(self.loadingProgress, 0.72))
                self.refreshSeamlessPlaybackHandoffResumeTarget()
                if self.canActivatePlayback() {
                    let didApplyPendingResume = self.applyPendingStartupResumeIfPossible()
                    if didApplyPendingResume {
                        // A cloud/local resume arrived while the engine was preparing.
                    } else if self.startupResumePolicy == .immediate { self.applyImmediateResumeTimeIfNeeded() }
                    if self.wantsAutoplay {
                        if !didApplyPendingResume { self.startPreparedPlayback() }
                    } else {
                        self.isPreparing = false
                        self.refreshPlaybackState()
                    }
                } else {
                    self.isPreparing = false
                    self.refreshPlaybackState()
                }
                signpostMessage = "id=\(self.metricsID) success elapsed=\(self.elapsedMessage())"
            } catch {
                let stillEligible = hadSurfaceAtPrepareStart
                    ? self.canActivatePlayback(generation: baselineSurfaceGeneration)
                    : self.canPreparePlayback()
                guard !Task.isCancelled, !self.isTerminated, preparationGeneration == self.mediaPreparationGeneration,
                    stillEligible else {
                    self.clearMediaPreparationTaskIfCurrent(preparationGeneration)
                    return }
                PlayerMetricsLog.logger.error(
                    "prepareFailed id=\(self.metricsID, privacy: .public) elapsedMs=\(PlayerMetricsLog.elapsedMilliseconds(since: self.metricsStartTime), format: .fixed(precision: 1), privacy: .public) error=\(error.localizedDescription, privacy: .public)"
                )
                PlayerMetricsLog.record(.failed, metricsID: self.metricsID, title: self.title,
                    message: "\(self.elapsedMessage()) \(error.localizedDescription)")
                self.diagnosticsStore.setPrepareElapsedMilliseconds(self.elapsedMilliseconds())
                self.clearMediaPreparationTaskIfCurrent(preparationGeneration)
                self.recordPlaybackFailure(message: error.localizedDescription, reason: self.engine.lastFailureReason)
                self.isPreparing = false
                self.onPlaybackFailureWithReason?(self.errorMessage, self.lastFailureReason)
                self.onPlaybackFailure?(self.errorMessage)
                signpostMessage = "id=\(self.metricsID) failed \(error.localizedDescription)"
            }
        }
    }
    func startStartupMediaWarmup(for source: PlayerStreamSource) {
        startupMediaWarmupTask?.cancel()
        startupMediaWarmupTask = nil
        let playbackTime = source.resumeTime > 0.25 ? source.resumeTime : nil
        guard let videoURL = source.videoURL, let audioURL = source.audioURL, let videoStream = source.videoStream,
            let audioStream = source.audioStream, videoStream.segmentBase?.indexByteRange != nil,
            audioStream.segmentBase?.indexByteRange != nil else { return }
        let videoTracks = [HLSBridgeTrack(
                url: videoURL, fallbackURLs: videoStream.backupPlayURLs(cdnPreference: source.cdnPreference),
                stream: videoStream, mediaType: .video, dynamicRange: source.dynamicRange)]
        let audioTrack = HLSBridgeTrack(url: audioURL,
            fallbackURLs: audioStream.fallbackPlayURLs(cdnPreference: source.cdnPreference, selectedURL: audioURL),
            stream: audioStream, mediaType: .audio)
        let headers = source.httpHeaders
        let metricsID = source.metricsID
        let title = source.title
        let targetDescription = playbackTime.map { String(format: "%.2fs", $0) } ?? "startup"
        PlayerMetricsLog.record(.manifestStage, metricsID: metricsID, title: title,
            message: "prepareWarm=queued target=\(targetDescription) video=\(videoTracks.count)")
        startupMediaWarmupTask = Task.detached(priority: .userInitiated) {
            [videoTracks, audioTrack, headers, metricsID, title, playbackTime] in
            let start = CACurrentMediaTime()
            let didWarm = await LocalHLSBridge.warmup(
                videoTracks: videoTracks, audioTrack: audioTrack, headers: headers, around: playbackTime,
                taskPriority: .userInitiated)
            guard !Task.isCancelled else { return }
            let elapsed = PlayerMetricsLog.elapsedMilliseconds(since: start)
            await PlayerMetricsLog.record(.manifestStage, metricsID: metricsID, title: title, message:
                    "prepareWarm=\(didWarm ? "ok" : "skip") target=\(targetDescription) elapsed=\(String(format: "%.0fms", elapsed))"
            )
        }
    }
    func streamSourceForPreparation() -> PlayerStreamSource {
        let baseSource: PlayerStreamSource = if let directURL = airPlayDirectStreamURL, !isAudioOnlyPlayback {
            streamSource.withDirectExternalStream(url: directURL, isLive: isLiveStream)
        } else {
            streamSource
        }
        let pendingResumeTime = pendingStartupResume?.time ?? 0
        let currentResumeTime = currentTime.isFinite ? max(currentTime, 0) : 0
        let resumeTarget: TimeInterval
        if currentResumeTime > 0.25 {
            resumeTarget = currentResumeTime
        } else if pendingResumeTime > 0.25 {
            resumeTarget = pendingResumeTime
        } else { resumeTarget = baseSource.resumeTime }
        guard resumeTarget.isFinite, resumeTarget > 0.25 else { return baseSource }
        return baseSource.withResumeTime(resumeTarget)
    }
    func seekRecoveryPreparationSource(targetTime: TimeInterval?) -> PlayerStreamSource {
        guard let targetTime, targetTime.isFinite, targetTime > 0.25 else { return streamSourceForPreparation() }
        return streamSourceForPreparation().withResumeTime(targetTime)
    }
    func startPreparedPlayback() {
        guard !isTerminated else { return }
        guard engine.hasMedia else { return }
        guard canActivatePlayback() else { return }
        wantsAutoplay = true
        isPreparing = false
        isBuffering = !hasPresentedPlayback || isAwaitingAppBackgroundSurfaceRecovery
        playbackPhase = hasPresentedPlayback && !isAwaitingAppBackgroundSurfaceRecovery
            ? .playing : (hasPresentedPlayback ? .buffering : .waitingForFirstFrame)
        loadingProgressStore.setLoadingProgress(max(loadingProgress, 0.78))
        isPlaying = true
        if !hasPresentedPlayback && !isStandbyReady { engine.setTemporaryAudioSuppressed(true) }
        if continuesPlaybackInBackground { prewarmNowPlayingArtworkIfNeeded() }
        PlayerMetricsLog.signpostEvent(
            "PlayerPlayback", message: "id=\(metricsID) start hasPresented=\(hasPresentedPlayback)")
        PlayerMetricsLog.logger.info(
            "playRequested id=\(self.metricsID, privacy: .public) elapsedMs=\(PlayerMetricsLog.elapsedMilliseconds(since: self.metricsStartTime), format: .fixed(precision: 1), privacy: .public)"
        )
        PlayerMetricsLog.record(.playRequested, metricsID: metricsID, title: title, message: elapsedMessage())
        #if DEBUG
            PlayerMetricsLog.recordStartupTraceEvent(
                metricsID: metricsID, event: "playIssued", fields: ["rate": String(playbackRate.rawValue)])
        #endif
        engine.play()
        engine.setPlaybackRate(playbackRate.rawValue)
        if startupResumePolicy == .deferred {
            applyResumeTimeIfNeeded()
        } else { scheduleImmediateResumeCorrectionIfNeeded() }
        refreshPlaybackState()
        invalidatePictureInPicturePlaybackState()
        schedulePlaybackRecoveryWatchdog(reason: hasPresentedPlayback ? .stall : .firstFrame)
    }
    private func bindEngine(_ engine: PlayerRenderingEngine, restoreVolumeState: Bool) {
        engine.setBackgroundPlaybackEnabled(continuesPlaybackInBackground)
        engine.setPreventsDisplaySleepDuringVideoPlayback(playbackContentMode != .audioOnly)
        engineCallbackGeneration &+= 1
        let callbackGeneration = engineCallbackGeneration
        if restoreVolumeState {
            engine.setVolume(volume)
            engine.setMuted(isMuted)
            engine.setPlaybackRate(playbackRate.rawValue)
        } else {
            volume = engine.volume
            isMuted = engine.isMuted
        }
        engine.onPlaybackStateChange = { [weak self] state in
            guard let self, self.isCurrentEngineCallbackGeneration(callbackGeneration) else { return }
            self.handleEnginePlaybackState(state)
        }
        engine.onPlaybackIntentChange = { [weak self] wantsPlayback in
            guard let self, self.isCurrentEngineCallbackGeneration(callbackGeneration) else { return }
            self.handleEnginePlaybackIntentChange(wantsPlayback)
        }
        engine.onLoadingProgressChange = { [weak self] progress in
            guard let self, self.isCurrentEngineCallbackGeneration(callbackGeneration) else { return }
            self.handleEngineLoadingProgress(progress)
        }
        engine.onFirstFrame = { [weak self] currentTime in
            guard let self, self.isCurrentEngineCallbackGeneration(callbackGeneration) else { return }
            self.handleEngineFirstFrame(currentTime)
        }
        engine.onExternalPlaybackActiveChange = { [weak self] isActive in
            guard let self, self.isCurrentEngineCallbackGeneration(callbackGeneration) else { return }
            if self.isExternalPlaybackActivePublished != isActive {
                self.isExternalPlaybackActivePublished = isActive
            }
            self.syncAppIdleTimer()
        }
        isExternalPlaybackActivePublished = engine.isExternalPlaybackActive
        engine.setViewModel(self)
        syncEngineDiagnostics(force: true)
        syncAppIdleTimer()
    }
    private func isCurrentEngineCallbackGeneration(_ generation: Int) -> Bool {
        !isTerminated && engineCallbackGeneration == generation
    }
}
