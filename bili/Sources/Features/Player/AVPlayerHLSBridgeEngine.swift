import AVFoundation
import AVKit
import CoreImage
import CryptoKit
import Darwin
import Network
import OSLog
import SwiftUI
import UIKit

@MainActor final class AVPlayerHLSBridgeEngine: PlayerRenderingEngine {
    private static let interactiveSeekTolerance = CMTime(seconds: 0.35, preferredTimescale: 600)
    private static let nativeInteractiveSeekTolerance = CMTime(seconds: 2.0, preferredTimescale: 600)
    static let seekProtectionReleaseDelayNanoseconds: UInt64 = 900_000_000
    static let hdrFirstFrameTimeoutNanoseconds: UInt64 = 11_000_000_000
    static let terminalStallDelayNanoseconds: UInt64 = 14_000_000_000
    private static let itemReadinessTimeoutNanoseconds: UInt64 = 14_000_000_000
    static let loadedRangeContinuityTolerance: TimeInterval = 0.12
    private enum PrepareReadinessError: LocalizedError {
        case timedOut
        var errorDescription: String? { "AVPlayer 等待媒体就绪超时" }
    }
    let player = AVPlayer()
    let audioSession: PlaybackAudioSession
    weak var viewModel: PlayerStateViewModel?
    nonisolated(unsafe) var itemNotificationObservers: [NSObjectProtocol] = []
    var itemReadinessTimeoutTask, firstFrameWatchdogTask: Task<Void, Never>?
    var firstFrameWatchdogGeneration = 0
    private var playerObservers: [NSKeyValueObservation] = []
    var itemObservers: [NSKeyValueObservation] = []
    var layerReadyForDisplayObserver, controllerReadyForDisplayObserver: NSKeyValueObservation?
    nonisolated(unsafe) var periodicTimeObserver: Any?
    nonisolated private static let sharedVideoFrameContext = CIContext(options: [.cacheIntermediates: false])
    private nonisolated final class SendablePixelBufferBox: @unchecked Sendable {
        let buffer: CVPixelBuffer
        init(_ buffer: CVPixelBuffer) { self.buffer = buffer }
    }
    private weak var surfaceView: UIView?
    var playerLayer: AVPlayerLayer?
    weak var playerViewController: AVPlayerViewController?
    private var lastDisplayDynamicRangePolicySummary: String?
    var playerItem: AVPlayerItem?
    var videoOutput: AVPlayerItemVideoOutput?
    var lastVideoFrameImage: UIImage?
    var asyncFirstFrameSeedTask, recoveryFrameCacheTask, idleVideoOutputDetachTask: Task<Void, Never>?
    var didAttemptInitialRecoveryFrameSeed = false
    var source: PlayerStreamSource?
    var hlsBridge: LocalHLSBridge?
    private var liveHLSProxy: LiveHLSLocalPrefetchProxy?
    var currentItemCreatedAt: CFTimeInterval?
    private var didLogCurrentItemReady = false
    var mediaTimeOffset: TimeInterval = 0
    private var retainedAssets: [AVAsset] = []
    var currentRate: Float = 1
    var wantsPlayback = false
    var hasObservedActivePlaybackForCurrentIntent = false
    private var audioSessionActivationGeneration = 0
    private var synchronousActivationGeneration: Int?
    var isAwaitingAudioSessionActivation = false
    var didReportFirstFrame = false
    var lastPlaybackState: PlayerEnginePlaybackState = .idle
    private var videoGravity: AVLayerVideoGravity = .resizeAspect
    var isDirectLiveHLS = false
    private var didSeekDirectLiveHLS = false
    private var pendingExternalDirectStreamResumeTime: TimeInterval?
    var isPerformingSeek = false
    var seekGeneration = 0
    var isSeekProtectionActive = false
    var lastSeekFinishedAt: CFTimeInterval?
    var seekProtectionReleaseTask: Task<Void, Never>?
    var seekProtectionTargetTime: TimeInterval?
    var seekProtectionAppliedAt: CFTimeInterval?
    var seekWarmupTask: Task<Void, Never>?
    var seekWarmupGeneration = 0
    private var isLiveScrubSeekInFlight = false
    private var pendingLiveScrubSeekDisplayTime: TimeInterval?
    private var liveScrubSeekGeneration = 0
    var automaticallyWaitsBeforeSeekProtection: Bool?
    var terminalStallTask: Task<Void, Never>?
    var terminalStallGeneration = 0
    var isStartupFastStartActive = false
    private var isStandbyPrewarmMode = false
    var didPromoteFromStandbyPrewarm = false
    nonisolated static let standbyForwardBufferDuration: TimeInterval = 2.0
    var manualPreferredPeakBitRate: Double?
    var lastRecordedAccessLogStallCount = 0
    var lastPlaybackFailureReason: HLSBridgeFailureReason?
    var playbackGeneration = 0
    var playbackFailureRecoveryAttempts: [String: Int] = [:]
    var isPlaybackFailureRecoveryInProgress = false
    var isStopped = true
    private var targetVolume: Float = 1
    private var targetMuted = false
    private var isTemporaryAudioSuppressed = false
    private var isPictureInPictureEnabled = false
    private var allowsAutomaticPictureInPictureFromInline = true
    private(set) var isVideoSurfaceSuspendedForBackgroundPlayback = false

    var isCurrentVideoSurfaceHealthyForDisplay: Bool {
        guard !isStopped, !isVideoSurfaceSuspendedForBackgroundPlayback else { return false }
        if let playerViewController {
            return playerViewController.player === player && playerViewController.isReadyForDisplay
        }
        if let playerLayer {
            return playerLayer.player === player && playerLayer.isReadyForDisplay
        }
        return surfaceView == nil
    }
    private var contentOverlay: AnyView?
    private var contentOverlayHostingController: UIHostingController<AnyView>?
    private weak var contentOverlayContainerView: UIView?
    private var pendingSurfaceDetachTask: Task<Void, Never>?
    var shouldPrerollPausedRecoveryAfterSeek = false
    #if DEBUG
        var debugRecoveryTraceIdentity: String? { debugRecoveryTraceID }
        var debugRecoveryTraceID: String?
        var debugRecoveryType = ""
        var debugRecoveryStartedAt: Double = 0
        var debugRecoveryBaseline: Double = 0
        var debugRecoveryTarget: Double?
        var debugRecoverySeekCompleted = false
        var debugRecoveryPlayAt: Double?
        var debugRecoveryFrameObserved = false
        var debugRecoveryUIRevealed = false
        var debugRecoveryFrameTask: Task<Void, Never>?
        var debugRecoveryVideoObservation = RecoveryVideoObservation()
        var debugRecoveryWorkTimings: [String: RecoveryWorkTiming] = [:]
        private var debugAudioPhase = "other"
        var debugSeekProtectionTraceID: String?
    #endif
    var hasMedia: Bool { !isStopped && player.currentItem != nil }
    var needsMediaRecovery: Bool {
        guard let item = player.currentItem else { return false }
        return item.status == .failed
    }
    var playbackErrorMessage: String? { player.currentItem?.error?.localizedDescription }
    var lastFailureReason: HLSBridgeFailureReason? { lastPlaybackFailureReason }
    var supportsPictureInPicture: Bool { false }
    var isPictureInPictureActive: Bool { false }
    var usesNativePlaybackControls: Bool { true }
    var diagnostics: PlayerEngineDiagnostics {
        let isAudioOnly = source?.playbackContentMode == .audioOnly
        return PlayerEngineDiagnostics(
            engineName: "AVPlayer", playbackContentMode: source?.playbackContentMode ?? .video, decodePath: .avPlayer,
            playbackPipeline: diagnosticsPlaybackPipeline,
            codec: isAudioOnly ? source?.audioStream?.codecLabel : source?.videoStream?.codecLabel,
            videoCodecIdentifier: isAudioOnly ? nil : source?.videoStream?.codecs,
            audioCodecIdentifier: source?.audioStream?.codecs,
            videoCodecid: isAudioOnly ? nil : source?.videoStream?.codecid, audioCodecid: source?.audioStream?.codecid,
            resolution: isAudioOnly ? nil : source?.videoStream?.resolutionLabel,
            frameRate: isAudioOnly ? nil : source?.videoStream?.displayFrameRate,
            bandwidth: isAudioOnly ? source?.audioStream?.bandwidth : source?.videoStream?.bandwidth,
            dynamicRange: isAudioOnly ? .sdr : (source?.dynamicRange ?? .sdr), isDASH: source?.audioURL != nil,
            usesLocalHLSBridge: hlsBridge != nil, localPlaylistURL: diagnosticsLocalPlaylistURL,
            sourceVideoHost: isAudioOnly ? nil : source?.videoURL?.host, sourceAudioHost: source?.audioURL?.host,
            cellularBiliTrafficCompatibility: CellularBiliTrafficCompatibility.currentState,
            hlsVideoVariantCount: hlsBridge?.videoVariantCount ?? 0,
            hlsVideoVariantQualities: hlsBridge?.videoVariantQualities ?? [],
            hlsVideoVariantDetails: diagnosticVideoVariantDetails,
            preferredForwardBufferDuration: player.currentItem?.preferredForwardBufferDuration, maxBufferDuration: nil,
            asynchronousDecompressionEnabled: false, hardwareDecodeRequested: isAudioOnly
                ? source?.audioStream != nil : (source?.videoStream != nil || source?.audioURL != nil),
            isHardwareDecodeCompatible: isAudioOnly ? source?.audioStream?.isHardwareDecodingCompatibleAudio
                : source?.videoStream?.isHardwareDecodingCompatibleVideo,
            environmentSummary: PlaybackEnvironment.current.diagnosticSummary)
    }
    var presentationSize: CGSize {
        let size = player.currentItem?.presentationSize ?? .zero
        guard size.width > 0, size.height > 0 else { return .zero }
        return size
    }
    private var diagnosticVideoVariantDetails: [String] { hlsBridge?.videoVariantDetails ?? [] }
    private var diagnosticsPlaybackPipeline: PlayerEngineDiagnostics.PlaybackPipeline {
        if hlsBridge != nil { return .dashLocalHLS }
        if liveHLSProxy != nil { return .liveHLSProxy }
        return .directAVURLAsset
    }
    private var diagnosticsLocalPlaylistURL: String? { hlsBridge?.masterPlaylistURL.absoluteString }
    var volume: Float { targetVolume }
    var isMuted: Bool { targetMuted }
    var onPlaybackStateChange: (@MainActor (PlayerEnginePlaybackState) -> Void)?
    var onPlaybackIntentChange: (@MainActor (Bool) -> Void)?
    var onLoadingProgressChange: (@MainActor (Double) -> Void)?
    var onFirstFrame: (@MainActor (TimeInterval) -> Void)?
    var onExternalPlaybackActiveChange: (@MainActor (Bool) -> Void)?
    var danmakuSyncPlayer: AVPlayer? { player }
    #if DEBUG
        var debugPlayerIdentity: ObjectIdentifier? { ObjectIdentifier(player) }
        var debugPlayerItemIdentity: ObjectIdentifier? { player.currentItem.map { ObjectIdentifier($0) } }
        var debugCurrentPlayerItem: AVPlayerItem? { player.currentItem }
        var debugHasLocalBridgeSession: Bool { hlsBridge != nil }
        var debugLocalBridgeRequestCounts: (total: Int, manifests: Int)? { hlsBridge?.requestCountSnapshot() }
        var debugPlaybackRate: Float { currentRate }
        var debugActualPlayerRate: Float { player.rate }
    #endif
    var isExternalPlaybackActive: Bool { player.isExternalPlaybackActive }
    func setExternalPlaybackAllowed(_ allowed: Bool) {
        player.allowsExternalPlayback = allowed
        player.usesExternalPlaybackWhileExternalScreenIsActive = allowed
    }
    init(audioSession: PlaybackAudioSession = .shared) {
        self.audioSession = audioSession
        player.allowsExternalPlayback = false
        player.usesExternalPlaybackWhileExternalScreenIsActive = false
        observePlayerState()
    }
    deinit {
        #if DEBUG
            debugRecoveryFrameTask?.cancel()
            RecoveryTraceStore.shared.event(debugRecoveryTraceID, "sessionEnded", fields: ["reason": "engineDeinit"])
        #endif
        pendingSurfaceDetachTask?.cancel()
        itemObservers.removeAll()
        layerReadyForDisplayObserver = nil
        controllerReadyForDisplayObserver = nil
        itemNotificationObservers.forEach { NotificationCenter.default.removeObserver($0) }
        itemNotificationObservers.removeAll()
        if let periodicTimeObserver { player.removeTimeObserver(periodicTimeObserver) }
        seekProtectionReleaseTask?.cancel()
        seekWarmupTask?.cancel()
        terminalStallTask?.cancel()
        itemReadinessTimeoutTask?.cancel()
        firstFrameWatchdogTask?.cancel()
        recoveryFrameCacheTask?.cancel()
        liveHLSProxy?.stop()
    }
    func attachSurface(_ surface: UIView) {
        pendingSurfaceDetachTask?.cancel()
        pendingSurfaceDetachTask = nil
        isVideoSurfaceSuspendedForBackgroundPlayback = false
        surfaceView = surface
        PlaybackDiagnosticsExperiment.onDisplayPolicyChange = { [weak self] in self?.refreshDisplayDynamicRangePolicy()
        }
        PlaybackHitchMonitor.shared.setNetworkSnapshotProvider { [weak self] in
            self?.hlsBridge?.remoteDownloadSnapshot() ?? (0, 0, 0)
        }
        if let playerViewController {
            configureNativePlaybackController(playerViewController)
            removePlayerLayer()
        } else {
            let layer = ensurePlayerLayer(in: surface)
            layer.player = player
        }
        refreshSurfaceLayout()
    }
    func detachSurface(_ surface: UIView) {
        guard surfaceView === surface else { return }
        pendingSurfaceDetachTask?.cancel()
        let detachedSurface = surface
        pendingSurfaceDetachTask = Task { @MainActor [weak self, weak detachedSurface] in
            await Task.yield()
            guard let self, let detachedSurface, !Task.isCancelled,
                self.surfaceView == nil || self.surfaceView === detachedSurface else { return }
            self.removePlayerLayer()
            self.pendingSurfaceDetachTask = nil
        }
        surfaceView = nil
    }
    func refreshSurfaceLayout() {
        guard !isStopped else { return }
        AVPlayerLayoutCoordinator.shared.apply(playerLayer: playerLayer, in: surfaceView, gravity: videoGravity)
    }
    func recoverSurface() { recoverSurface(forcingControllerRebind: true) }
    func recoverSurfaceForSeekResume() { recoverSurface(forcingControllerRebind: false) }
    private func recoverSurface(forcingControllerRebind: Bool) {
        guard !isStopped else { return }
        isVideoSurfaceSuspendedForBackgroundPlayback = false
        #if DEBUG
            debugRecoveryEvent("recoverSurfaceStart", fields: [:])
            debugAudioPhase = "recoverSurface"
            defer {
                debugAudioPhase = "other"
                debugRecoveryEvent("recoverSurfaceComplete", fields: [:])
            }
        #endif
        configureAudioSession()
        if let playerViewController {
            let needsControllerRebind = forcingControllerRebind || playerViewController.player !== player
                || !playerViewController.isReadyForDisplay
            if needsControllerRebind {
                // AVPlayerViewController owns the active video layer for normal video
                // playback. Reassigning its player forces a fresh drawable after a
                // long screen lock, where the item can remain ready but its layer is
                // no longer rendering frames.
                if playerViewController.player != nil { playerViewController.player = nil }
                playerViewController.player = player
                configureNativePlaybackController(playerViewController)
                playerViewController.view.setNeedsLayout()
                playerViewController.view.setNeedsDisplay()
                playerViewController.view.layer.setNeedsDisplay()
            }
            return }
        guard let surfaceView else { return }
        let layer = ensurePlayerLayer(in: surfaceView)
        if layer.player != nil { layer.player = nil }
        layer.player = player
        layer.isHidden = false
        layer.opacity = 1
        refreshSurfaceLayout()
        layer.setNeedsLayout()
        layer.setNeedsDisplay()
    }
    private func cancelFrameSeedTasks() {
        asyncFirstFrameSeedTask?.cancel()
        asyncFirstFrameSeedTask = nil
        recoveryFrameCacheTask?.cancel()
        recoveryFrameCacheTask = nil
        idleVideoOutputDetachTask?.cancel()
        idleVideoOutputDetachTask = nil
        didAttemptInitialRecoveryFrameSeed = false
    }
    private func resetSeekProtectionAndWatchdogs() {
        seekProtectionReleaseTask?.cancel()
        seekProtectionReleaseTask = nil
        seekProtectionTargetTime = nil
        seekProtectionAppliedAt = nil
        automaticallyWaitsBeforeSeekProtection = nil
        lastSeekFinishedAt = nil
        isSeekProtectionActive = false
        cancelFirstFrameWatchdog()
        cancelTerminalStallWatchdog()
    }
    @discardableResult func refreshVideoOutputForPlaybackRecovery() -> Bool {
        guard source?.playbackContentMode != .audioOnly, !isStopped, let item = playerItem, player.currentItem === item
        else {
            recoverSurface()
            return false
        }
        cancelFrameSeedTasks()
        if let videoOutput { item.remove(videoOutput) }
        videoOutput = nil
        attachVideoOutput(to: item)
        recoverSurface()
        ensurePeriodicTimeObserver()
        scheduleIdleVideoOutputDetach(afterNanoseconds: 1_800_000_000, reason: "backgroundRecoverySettled")
        return true
    }
    @discardableResult func rebuildPlayerItemForPlaybackRecovery(at time: TimeInterval) -> TimeInterval? {
        guard !isStopped, let source, let bridge = hlsBridge, !isDirectLiveHLS,
            let oldItem = playerItem, player.currentItem === oldItem else { return nil }
        let startedAt = CACurrentMediaTime()
        let targetTime = time.isFinite ? max(time, 0) : 0
        let recoveryGeneration = playbackGeneration &+ 1
        var playlistComponents = URLComponents(url: bridge.masterPlaylistURL, resolvingAgainstBaseURL: false)
        var queryItems = playlistComponents?.queryItems ?? []
        queryItems.removeAll { $0.name == "recovery" }
        queryItems.append(URLQueryItem(name: "recovery", value: String(recoveryGeneration)))
        playlistComponents?.queryItems = queryItems
        let recoveryPlaylistURL = playlistComponents?.url ?? bridge.masterPlaylistURL
        let asset = AVURLAsset(url: recoveryPlaylistURL)
        let item = AVPlayerItem(asset: asset)
        Self.applyDolbyVisionMetadataPolicy(to: item, source: source)
        playbackGeneration = recoveryGeneration
        silencePlayerImmediately()
        player.cancelPendingPrerolls()
        oldItem.cancelPendingSeeks()
        if let videoOutput { oldItem.remove(videoOutput) }
        itemReadinessTimeoutTask?.cancel()
        itemReadinessTimeoutTask = nil
        cancelFrameSeedTasks()
        resetSeekProtectionAndWatchdogs()
        isPerformingSeek = false
        seekGeneration &+= 1
        videoOutput = nil
        didReportFirstFrame = false
        isStartupFastStartActive = true
        lastRecordedAccessLogStallCount = 0
        lastPlaybackFailureReason = nil
        removeCurrentItemObservers()
        removePeriodicTimeObserver()
        playerItem = item
        currentItemCreatedAt = CACurrentMediaTime()
        didLogCurrentItemReady = false
        retainedAssets = [asset]
        configureStartupBuffering(for: item, source: source)
        attachVideoOutput(to: item)
        player.replaceCurrentItem(with: item)
        oldItem.asset.cancelLoading()
        player.automaticallyWaitsToMinimizeStalling = NativePlaybackControlsExperiment.stored()
        ensurePeriodicTimeObserver()
        observeCurrentItem(item)
        scheduleItemReadinessTimeout(for: item, generation: recoveryGeneration)
        onLoadingProgressChange?(0.72)
        publishPlaybackState(.buffering)
        let restoredTime = seek(toTime: targetTime) ?? targetTime
        recoverSurface()
        if item.status == .readyToPlay { handleCurrentItemReadyToPlay(item) }
        recordPrepareStage(source: source, stage: "recovery-item", startedAt: startedAt,
            extra: "bridge=reused target=\(String(format: "%.2fs", restoredTime))")
        return restoredTime
    }
    @discardableResult func switchToExternalDirectStream(url: URL, headers: [String: String]) -> Bool {
        guard !isStopped else { return false }
        let rawSeconds = player.currentTime().seconds
        let resumeTarget = rawSeconds.isFinite ? max(rawSeconds - mediaTimeOffset, 0) : 0
        let shouldPlay = wantsPlayback || player.rate > 0 || (viewModel?.wantsAutoplay == true)
        let options: [String: Any]? = headers.isEmpty ? nil : ["AVURLAssetHTTPHeaderFieldsKey": headers]
        let asset = AVURLAsset(url: url, options: options)
        let item = AVPlayerItem(asset: asset)
        playbackGeneration &+= 1
        let generation = playbackGeneration
        let oldItem = playerItem
        itemReadinessTimeoutTask?.cancel()
        itemReadinessTimeoutTask = nil
        cancelFrameSeedTasks()
        resetSeekProtectionAndWatchdogs()
        removeCurrentItemObservers()
        removePeriodicTimeObserver()
        if let videoOutput, let oldItem { oldItem.remove(videoOutput) }
        oldItem?.cancelPendingSeeks()
        oldItem?.asset.cancelLoading()
        videoOutput = nil
        hlsBridge?.stop()
        hlsBridge = nil
        liveHLSProxy?.stop()
        liveHLSProxy = nil
        mediaTimeOffset = 0
        didReportFirstFrame = false
        lastPlaybackFailureReason = nil
        isStartupFastStartActive = false
        isDirectLiveHLS = (source?.isLiveStream == true) && (url.isLikelyHLSManifest || source?.isLiveHLS == true)
        didSeekDirectLiveHLS = false
        pendingExternalDirectStreamResumeTime = (resumeTarget > 1 && source?.isLiveStream != true) ? resumeTarget : nil
        playerItem = item
        currentItemCreatedAt = CACurrentMediaTime()
        didLogCurrentItemReady = false
        retainedAssets = [asset]
        isTemporaryAudioSuppressed = false
        wantsPlayback = shouldPlay
        player.allowsExternalPlayback = true
        player.usesExternalPlaybackWhileExternalScreenIsActive = true
        player.automaticallyWaitsToMinimizeStalling = true
        configureAudioSession()
        applyTargetAudioState()
        player.replaceCurrentItem(with: item)
        ensurePeriodicTimeObserver()
        observeCurrentItem(item)
        scheduleItemReadinessTimeout(for: item, generation: generation)
        publishPlaybackState(.buffering)
        if item.status == .readyToPlay {
            handleCurrentItemReadyToPlay(item)
        } else if shouldPlay {
            beginPlayback()
        }
        return true
    }
    @discardableResult func warmPausedPlaybackForRecovery() -> Bool {
        guard !isStopped, !wantsPlayback, let item = playerItem, player.currentItem === item else { return false }
        shouldPrerollPausedRecoveryAfterSeek = true
        if !isPerformingSeek { startPausedRecoveryPrerollIfNeeded() }
        deactivateAudioSessionIfPossible()
        return true
    }
    func setViewModel(_ viewModel: PlayerStateViewModel?) { self.viewModel = viewModel }
    func setVideoGravity(_ gravity: AVLayerVideoGravity) {
        guard videoGravity != gravity else { return }
        videoGravity = gravity
        playerViewController?.videoGravity = gravity
        playerLayer?.videoGravity = gravity
    }
    func setContentOverlay(_ overlay: AnyView?) {
        contentOverlay = overlay
        installContentOverlayIfPossible()
    }
    func attachNativePlaybackController(_ controller: AVPlayerViewController) {
        isVideoSurfaceSuspendedForBackgroundPlayback = false
        if playerViewController !== controller { releaseNativePlaybackController() }
        playerViewController = controller
        configureNativePlaybackController(controller)
        installContentOverlayIfPossible()
        removePlayerLayer()
    }
    func setPictureInPictureEnabled(_ isEnabled: Bool) {
        isPictureInPictureEnabled = isEnabled
        if let playerViewController { configureNativePlaybackController(playerViewController) }
    }
    func setAutomaticPictureInPictureFromInlineAllowed(_ isAllowed: Bool) {
        guard allowsAutomaticPictureInPictureFromInline != isAllowed else { return }
        allowsAutomaticPictureInPictureFromInline = isAllowed
        if let playerViewController { configureNativePlaybackController(playerViewController) }
    }
    func setBackgroundPlaybackEnabled(_ isEnabled: Bool) {
        // Configure before the app leaves the foreground. Skipping our own pause
        // alone leaves AVPlayer's automatic background policy free to stop video.
        // Changing this policy preserves the current item, buffer and play rate.
        player.audiovisualBackgroundPlaybackPolicy = isEnabled ? .continuesIfPossible : .automatic
    }
    func suspendVideoSurfaceForBackgroundPlayback() {
        // Disconnect visual sinks before AVKit/WindowServer tears down foreground
        // video surfaces so AVPlayer continues audio-only playback without stalling.
        isVideoSurfaceSuspendedForBackgroundPlayback = true
        if let playerViewController, playerViewController.player != nil { playerViewController.player = nil }
        if let playerLayer, playerLayer.player != nil { playerLayer.player = nil }
    }
    func restoreVideoSurfaceAfterBackgroundPlayback() {
        guard isVideoSurfaceSuspendedForBackgroundPlayback else { return }
        isVideoSurfaceSuspendedForBackgroundPlayback = false
        if let playerViewController {
            if playerViewController.player !== player { playerViewController.player = player }
            configureNativePlaybackController(playerViewController)
            playerViewController.view.setNeedsLayout()
            playerViewController.view.setNeedsDisplay()
            playerViewController.view.layer.setNeedsDisplay()
        } else if let surfaceView {
            let layer = ensurePlayerLayer(in: surfaceView)
            if layer.player !== player { layer.player = player }
            refreshSurfaceLayout()
        }
    }
    func detachNativePlaybackController(_ controller: AVPlayerViewController) {
        guard playerViewController === controller else { return }
        releaseNativePlaybackController()
    }
    /// Portrait paging reuses one AVKit controller. The previous model's deferred stop can run
    /// after the next engine has already attached its player to that same controller.
    private func releaseNativePlaybackController() {
        let controller = playerViewController
        controllerReadyForDisplayObserver = nil
        playerViewController = nil
        removeContentOverlayHostingController()
        if let controller, controller.player === player { controller.player = nil }
    }
    func prepareSynchronouslyIfPossible(source: PlayerStreamSource) -> Bool {
        guard source.playbackContentMode == .video,
            source.videoURL != nil,
            source.audioURL != nil,
            let videoStream = source.videoStream,
            let audioStream = source.audioStream,
            videoStream.segmentBase?.indexByteRange != nil,
            audioStream.segmentBase?.indexByteRange != nil,
            (try? Self.enforceHardwareDecodingCompatibility(for: source)) != nil
        else { return false }
        let nextGeneration = playbackGeneration &+ 1
        guard let manifest = BiliHLSManifestBuilder.makeSynchronouslyIfCached(
            source: source, shouldValidateHardwareDecoding: true,
            onRemoteFailure: { [weak self] reason in
                self?.handleHLSRemoteFailure(reason, generation: nextGeneration)
            }),
            let bridge = manifest.bridge
        else { return false }

        let prepareStart = CACurrentMediaTime()
        playbackGeneration = nextGeneration
        let generation = nextGeneration
        isStopped = false
        isVideoSurfaceSuspendedForBackgroundPlayback = false
        invalidateAudioSessionActivation()
        tearDownCurrentItemForReplacement()
        audioSession.prewarmIfNeeded()
        self.source = source
        PlayerMetricsLog.record(.manifestStage, metricsID: source.metricsID, title: source.title,
            message: "streamInfo" + " video=\(source.videoStream?.codecs ?? "-")"
                + " res=\(source.videoStream?.resolutionLabel ?? "-")" + " fps=\(source.videoStream?.frameRate ?? "-")"
                + " audio=\(source.audioStream?.codecs ?? "-")" + " range=\(source.dynamicRange.rawValue)"
                + " hw=\(source.videoStream?.isHardwareDecodingCompatibleVideo ?? false)")
        let recoveryKey = playbackFailureRecoveryKey(for: source)
        if !isPlaybackFailureRecoveryInProgress { playbackFailureRecoveryAttempts[recoveryKey] = 0 }
        wantsPlayback = false
        didReportFirstFrame = false
        didSeekDirectLiveHLS = false
        isStartupFastStartActive = false
        didPromoteFromStandbyPrewarm = false
        manualPreferredPeakBitRate = nil
        lastRecordedAccessLogStallCount = 0
        lastPlaybackFailureReason = nil
        seekWarmupTask?.cancel()
        seekWarmupTask = nil
        resetSeekProtectionAndWatchdogs()
        applyTargetAudioState()
        onLoadingProgressChange?(0.18)
        recordPrepareStage(source: source, stage: "start-sync", startedAt: prepareStart)
        publishPlaybackState(.preparing)

        let prepared = Self.makePreparedItem(
            url: manifest.masterPlaylistURL, bridge: bridge, source: source, traceAsset: "localHLS",
            traceTrack: "audioVideo", appliesDolbyVision: true)
        onLoadingProgressChange?(0.58)
        recordPrepareStage(
            source: source, stage: "item-sync", startedAt: prepareStart,
            extra: "directLive=false bridge=true assets=\(prepared.assets.count)")
        removeCurrentItemObservers()
        playerItem = prepared.item
        hlsBridge = bridge
        liveHLSProxy = nil
        pendingExternalDirectStreamResumeTime = nil
        player.allowsExternalPlayback = false
        player.usesExternalPlaybackWhileExternalScreenIsActive = false
        currentItemCreatedAt = prepared.createdAt
        didLogCurrentItemReady = false
        mediaTimeOffset = bridge.mediaTimeOffset
        retainedAssets = prepared.assets
        isDirectLiveHLS = false
        isStartupFastStartActive = true
        let item = prepared.item
        configureStartupBuffering(for: item, source: source)
        attachVideoOutput(to: item)
        player.replaceCurrentItem(with: item)
        recordPrepareStage(
            source: source, stage: "installed-sync", startedAt: prepareStart,
            extra: "buffer=\(String(format: "%.2f", item.preferredForwardBufferDuration))s peak=\(Int(item.preferredPeakBitRate.rounded())) fastStart=true")
        player.automaticallyWaitsToMinimizeStalling =
            isStandbyPrewarmMode
            ? true
            : LiveHLSFastStartPolicy.waitsToMinimizeStallingDuringStartup(
                isDirectLiveHLS: false, isLiveStream: source.isLiveStream,
                isStartupFastStartActive: true,
                fallback: NativePlaybackControlsExperiment.stored())
        ensurePeriodicTimeObserver()
        if let playerViewController {
            configureNativePlaybackController(playerViewController)
        } else if let surfaceView {
            ensurePlayerLayer(in: surfaceView).player = player
            refreshSurfaceLayout()
        }
        observeCurrentItem(item)
        scheduleItemReadinessTimeout(for: item, generation: generation)
        onLoadingProgressChange?(0.72)
        if item.status == .readyToPlay {
            onLoadingProgressChange?(0.86)
            handleCurrentItemReadyToPlay(item)
        }
        return true
    }
    func prepare(source: PlayerStreamSource) async throws {
        let prepareStart = CACurrentMediaTime()
        let signpostState = PlayerMetricsLog.beginSignpostedInterval(
            "AVPlayerBridgePrepare", message: "id=\(source.metricsID) dash=\(source.audioURL != nil)")
        var signpostMessage = "id=\(source.metricsID) preparing"
        defer {
            PlayerMetricsLog.endSignpostedInterval("AVPlayerBridgePrepare", signpostState, message: signpostMessage)
        }
        playbackGeneration &+= 1
        let generation = playbackGeneration
        isStopped = false
        isVideoSurfaceSuspendedForBackgroundPlayback = false
        invalidateAudioSessionActivation()
        tearDownCurrentItemForReplacement()
        audioSession.prewarmIfNeeded()
        self.source = source
        PlayerMetricsLog.record(.manifestStage, metricsID: source.metricsID, title: source.title,
            message: "streamInfo" + " video=\(source.videoStream?.codecs ?? "-")"
                + " res=\(source.videoStream?.resolutionLabel ?? "-")" + " fps=\(source.videoStream?.frameRate ?? "-")"
                + " audio=\(source.audioStream?.codecs ?? "-")" + " range=\(source.dynamicRange.rawValue)"
                + " hw=\(source.videoStream?.isHardwareDecodingCompatibleVideo ?? false)")
        let recoveryKey = playbackFailureRecoveryKey(for: source)
        if !isPlaybackFailureRecoveryInProgress { playbackFailureRecoveryAttempts[recoveryKey] = 0 }
        wantsPlayback = false
        didReportFirstFrame = false
        didSeekDirectLiveHLS = false
        isStartupFastStartActive = false
        didPromoteFromStandbyPrewarm = false
        manualPreferredPeakBitRate = nil
        lastRecordedAccessLogStallCount = 0
        lastPlaybackFailureReason = nil
        seekWarmupTask?.cancel()
        seekWarmupTask = nil
        resetSeekProtectionAndWatchdogs()
        applyTargetAudioState()
        onLoadingProgressChange?(0.18)
        recordPrepareStage(source: source, stage: "start", startedAt: prepareStart)
        publishPlaybackState(.preparing)
        let prepared: PreparedPlayerItem
        do {
            prepared = try await Self.makePlayerItem(source: source,
                onRemoteFailure: { [weak self] reason in self?.handleHLSRemoteFailure(reason, generation: generation) })
        } catch {
            lastPlaybackFailureReason = prepareFailureReason(for: error, source: source)
            throw error
        }
        guard !Task.isCancelled, isCurrentPlaybackGeneration(generation) else {
            discardPreparedPlayerItem(prepared)
            signpostMessage = "id=\(source.metricsID) cancelled"
            return }
        onLoadingProgressChange?(0.58)
        recordPrepareStage(source: source, stage: "item", startedAt: prepareStart, extra:
                "directLive=\(prepared.isDirectLiveHLS) bridge=\(prepared.bridge != nil) assets=\(prepared.assets.count)"
        )
        removeCurrentItemObservers()
        playerItem = prepared.item
        hlsBridge = prepared.bridge
        liveHLSProxy = prepared.liveProxy
        pendingExternalDirectStreamResumeTime = nil
        let allowsDirectAirPlay = prepared.bridge == nil && prepared.liveProxy == nil && source.httpHeaders.isEmpty
        player.allowsExternalPlayback = allowsDirectAirPlay
        player.usesExternalPlaybackWhileExternalScreenIsActive = allowsDirectAirPlay
        currentItemCreatedAt = prepared.createdAt
        didLogCurrentItemReady = false
        mediaTimeOffset = prepared.bridge?.mediaTimeOffset ?? 0
        retainedAssets = prepared.assets
        isDirectLiveHLS = prepared.isDirectLiveHLS
        isStartupFastStartActive = !prepared.isDirectLiveHLS || LiveHLSFastStartPolicy.activatesForDirectLiveHLS(
                isDirectLiveHLS: prepared.isDirectLiveHLS, isLiveStream: source.isLiveStream)
        let item = prepared.item
        configureStartupBuffering(for: item, source: source)
        attachVideoOutput(to: item)
        player.replaceCurrentItem(with: item)
        recordPrepareStage(source: source, stage: "installed", startedAt: prepareStart, extra:
                "buffer=\(String(format: "%.2f", item.preferredForwardBufferDuration))s peak=\(Int(item.preferredPeakBitRate.rounded())) fastStart=\(isStartupFastStartActive)"
        )
        player.automaticallyWaitsToMinimizeStalling =
            isStandbyPrewarmMode
            ? true
            : LiveHLSFastStartPolicy.waitsToMinimizeStallingDuringStartup(
                isDirectLiveHLS: isDirectLiveHLS, isLiveStream: source.isLiveStream,
                isStartupFastStartActive: isStartupFastStartActive,
                fallback: NativePlaybackControlsExperiment.stored())
        ensurePeriodicTimeObserver()
        if let playerViewController {
            configureNativePlaybackController(playerViewController)
        } else if let surfaceView {
            ensurePlayerLayer(in: surfaceView).player = player
            refreshSurfaceLayout()
        }
        observeCurrentItem(item)
        scheduleItemReadinessTimeout(for: item, generation: generation)
        onLoadingProgressChange?(0.72)
        guard !Task.isCancelled, isCurrentPlaybackGeneration(generation), isCurrentPlayerItem(item) else {
            signpostMessage = "id=\(source.metricsID) cancelled"
            return }
        if item.status == .readyToPlay {
            onLoadingProgressChange?(0.86)
            handleCurrentItemReadyToPlay(item)
        }
        signpostMessage =
            "id=\(source.metricsID) installed elapsed=\(String(format: "%.1f", PlayerMetricsLog.elapsedMilliseconds(since: prepareStart)))ms"
        recordPrepareStage(source: source, stage: "installed-ready-deferred", startedAt: prepareStart)
    }
    func play() {
        guard !isStopped, let item = player.currentItem else { return }
        #if DEBUG
            debugAudioPhase = "play"
            defer { debugAudioPhase = "other" }
        #endif
        let measuresResumeCommand = didReportFirstFrame && !wantsPlayback
        let playCommandStartedAt = CACurrentMediaTime()
        var audioSessionFinishedAt = playCommandStartedAt
        defer {
            if measuresResumeCommand, let source {
                let finishedAt = CACurrentMediaTime()
                let audioMilliseconds = (audioSessionFinishedAt - playCommandStartedAt) * 1_000
                let postAudioMilliseconds = (finishedAt - audioSessionFinishedAt) * 1_000
                let totalMilliseconds = (finishedAt - playCommandStartedAt) * 1_000
                PlayerMetricsLog.record(.playbackRecovery, metricsID: source.metricsID, title: source.title,
                    message: "stage=resumePlayCommand" + " audioSession=\(String(format: "%.0f", audioMilliseconds))ms"
                        + " postAudio=\(String(format: "%.0f", postAudioMilliseconds))ms"
                        + " total=\(String(format: "%.0f", totalMilliseconds))ms")
            }
        }
        shouldPrerollPausedRecoveryAfterSeek = false
        wantsPlayback = true
        hasObservedActivePlaybackForCurrentIntent = player.rate > 0 || player.timeControlStatus == .playing
        configureAudioSession()
        audioSessionFinishedAt = CACurrentMediaTime()
        applyTargetAudioState()
        guard !isAwaitingAudioSessionActivation else {
            publishPlaybackState(.buffering)
            return }
        guard item.status == .readyToPlay else {
            if let source {
                item.canUseNetworkResourcesForLiveStreamingWhilePaused = isDirectLiveHLS
                item.preferredForwardBufferDuration = preferredForwardBufferDuration(for: source)
            }
            if item.status == .unknown { beginPlayback() }
            onLoadingProgressChange?(0.72)
            publishPlaybackState(.buffering)
            return }
        if let source {
            item.canUseNetworkResourcesForLiveStreamingWhilePaused = isDirectLiveHLS
            if isStartupFastStartActive {
                item.preferredForwardBufferDuration = preferredForwardBufferDuration(for: source)
            } else { applyRateAwareBuffering() }
        }
        beginPlayback()
        scheduleTerminalStallWatchdog(reason: "play")
        let currentTime = displayTime(fromPlayerTime: player.currentTime().seconds)
        if player.rate > 0 || player.timeControlStatus == .playing {
            onLoadingProgressChange?(0.98)
            publishPlaybackState(.playing)
        } else {
            onLoadingProgressChange?(0.86)
            publishPlaybackState(.buffering)
        }
        reportFirstFrameIfPossible(currentTime: currentTime)
    }
    private func resetActivePlaybackIntentState() {
        invalidateAudioSessionActivation()
        shouldPrerollPausedRecoveryAfterSeek = false
        wantsPlayback = false
        hasObservedActivePlaybackForCurrentIntent = false
        cancelTerminalStallWatchdog()
    }
    private func cancelNavigationItemBuffering() {
        guard let item = player.currentItem else { return }
        item.cancelPendingSeeks()
        item.canUseNetworkResourcesForLiveStreamingWhilePaused = false
        item.preferredForwardBufferDuration = 0.001
    }
    func pause() { pause(deactivatesAudioSession: true, notifiesStateChange: true) }
    func pauseForUserScrub() { pause(deactivatesAudioSession: false, notifiesStateChange: false) }
    private func pause(deactivatesAudioSession: Bool, notifiesStateChange: Bool) {
        guard !isStopped else { return }
        PlaybackHitchMonitor.shared.stop(owner: self)
        resetActivePlaybackIntentState()
        player.pause()
        if deactivatesAudioSession { deactivateAudioSessionIfPossible() }
        if notifiesStateChange { publishPlaybackState(.paused) } else { lastPlaybackState = .paused }
    }
    func pauseForAppBackground() {
        #if DEBUG
            debugRecoveryEvent("sessionEnded", fields: ["reason": "appBackground"])
        #endif
        guard !isStopped else { return }
        resetActivePlaybackIntentState()
        player.rate = 0
        player.pause()
        player.cancelPendingPrerolls()
        deactivateAudioSessionIfPossible()
        publishPlaybackState(.paused)
    }
    func pauseForNavigation() {
        #if DEBUG
            debugRecoveryEvent("sessionEnded", fields: ["reason": "itemOrSessionTransition"])
        #endif
        guard !isStopped else { return }
        resetActivePlaybackIntentState()
        player.rate = 0
        player.pause()
        cancelNavigationItemBuffering()
        player.cancelPendingPrerolls()
        publishPlaybackState(.paused)
    }
    func suspendForNavigation() {
        #if DEBUG
            debugRecoveryEvent("sessionEnded", fields: ["reason": "itemOrSessionTransition"])
        #endif
        guard !isStopped else { return }
        resetActivePlaybackIntentState()
        silencePlayerImmediately()
        cancelNavigationItemBuffering()
        publishPlaybackState(.paused)
    }
    func stop() {
        #if DEBUG
            debugRecoveryEvent("sessionEnded", fields: ["reason": "itemOrSessionTransition"])
        #endif
        PlaybackHitchMonitor.shared.stop(owner: self)
        PlaybackHitchMonitor.shared.setNetworkSnapshotProvider(nil)
        playbackGeneration &+= 1
        isStopped = true
        isVideoSurfaceSuspendedForBackgroundPlayback = false
        resetActivePlaybackIntentState()
        pendingSurfaceDetachTask?.cancel()
        pendingSurfaceDetachTask = nil
        isPlaybackFailureRecoveryInProgress = false
        tearDownCurrentItemForReplacement()
        source = nil
        removePlayerLayer()
        releaseNativePlaybackController()
        contentOverlay = nil
        layerReadyForDisplayObserver = nil
        deactivateAudioSessionIfPossible()
        publishPlaybackState(.idle)
    }
    func setPlaybackRate(_ rate: Double) {
        let normalizedRate = max(Float(rate), 0.1)
        guard abs(currentRate - normalizedRate) > 0.001 else { return }
        currentRate = normalizedRate
        player.defaultRate = normalizedRate
        applyRateAwareBuffering()
        applyRateAwareAudioPitchAlgorithm()
        if player.rate > 0 { player.rate = currentRate }
        syncProxyPlaybackTransferState()
    }
    func setTemporaryPlaybackRate(_ rate: Double) {
        let normalizedRate = max(Float(rate), 0.1)
        guard abs(currentRate - normalizedRate) > 0.001 else { return }
        currentRate = normalizedRate
        player.defaultRate = normalizedRate
        if player.rate > 0 { player.rate = normalizedRate }
        syncProxyPlaybackTransferState()
    }
    func setPreferredPeakBitRate(_ bitRate: Double?) {
        guard !isDirectLiveHLS else { return }
        manualPreferredPeakBitRate = bitRate
        if let bitRate, let item = player.currentItem {
            item.preferredPeakBitRate = bitRate
        } else if let item = player.currentItem, let source {
            configureStartupBuffering(for: item, source: source)
            applyRateAwareBuffering()
        }
    }
    func setVolume(_ volume: Float) {
        targetVolume = min(max(volume, 0), 1)
        applyTargetAudioState()
    }
    func setMuted(_ isMuted: Bool) {
        targetMuted = isMuted
        applyTargetAudioState()
    }
    func setTemporaryAudioSuppressed(_ isSuppressed: Bool) {
        isTemporaryAudioSuppressed = isSuppressed
        if isSuppressed {
            player.isMuted = true
            player.volume = 0
        } else { applyTargetAudioState() }
    }
    private func performTrackedSeek(
        playerTarget: TimeInterval, displayTarget: TimeInterval, toleranceBefore: CMTime, toleranceAfter: CMTime,
        warmsTarget: Bool) -> TimeInterval {
        let seekPlaybackGeneration = playbackGeneration
        let generation = beginSeekTransaction(targetDisplayTime: displayTarget)
        if wantsPlayback || isPerformingSeek { publishPlaybackState(.buffering) }
        if warmsTarget { warmSeekTargetIfNeeded(displayTarget) }
        player.currentItem?.cancelPendingSeeks()
        player.seek(to: CMTime(seconds: playerTarget, preferredTimescale: 600), toleranceBefore: toleranceBefore,
            toleranceAfter: toleranceAfter) { [weak self] finished in
            Task { @MainActor [weak self] in
                guard let self, self.isCurrentPlaybackGeneration(seekPlaybackGeneration) else { return }
                self.finishSeekTransaction(generation: generation, finished: finished, shouldResume: self.wantsPlayback)
            }
        }
        return displayTarget
    }
    func seek(toTime time: TimeInterval) -> TimeInterval? {
        guard !isStopped, player.currentItem != nil else { return nil }
        let target = playerTime(fromDisplayTime: max(time, 0))
        return performTrackedSeek(
            playerTarget: target, displayTarget: displayTime(fromPlayerTime: target), toleranceBefore: .zero,
            toleranceAfter: .zero, warmsTarget: true)
    }
    func seekToLiveEdge() -> TimeInterval? {
        guard !isStopped, let item = player.currentItem, let range = item.seekableTimeRanges.last?.timeRangeValue else {
            return nil
        }
        let start = range.start.seconds
        let duration = range.duration.seconds
        guard start.isFinite, duration.isFinite, duration > 0 else { return nil }
        let playerTarget = max(start + duration - 1.0, start)
        return performTrackedSeek(playerTarget: playerTarget, displayTarget: displayTime(fromPlayerTime: playerTarget),
            toleranceBefore: CMTime(seconds: 0.5, preferredTimescale: 600), toleranceAfter: .zero, warmsTarget: false)
    }
    func seek(toProgress progress: Double, duration: TimeInterval?) -> TimeInterval? {
        guard !isStopped, player.currentItem != nil else { return nil }
        let resolvedDuration = resolvedDuration(durationHint: duration)
        guard resolvedDuration > 0 else { return nil }
        let displayTarget = alignedInteractiveSeekTime(min(max(progress, 0), 1) * resolvedDuration)
        return performTrackedSeek(
            playerTarget: playerTime(fromDisplayTime: displayTarget), displayTarget: displayTarget,
            toleranceBefore: Self.interactiveSeekTolerance, toleranceAfter: Self.interactiveSeekTolerance,
            warmsTarget: true)
    }
    func seek(by interval: TimeInterval, from currentTime: TimeInterval, duration: TimeInterval?) -> TimeInterval? {
        guard !isStopped, player.currentItem != nil else { return nil }
        let resolvedDuration = resolvedDuration(durationHint: duration)
        let target = resolvedDuration > 0
            ? min(max(currentTime + interval, 0), resolvedDuration) : max(currentTime + interval, 0)
        let displayTarget = alignedInteractiveSeekTime(displayTime(fromPlayerTime: playerTime(fromDisplayTime: target)))
        return performTrackedSeek(
            playerTarget: playerTime(fromDisplayTime: displayTarget), displayTarget: displayTarget,
            toleranceBefore: Self.interactiveSeekTolerance, toleranceAfter: Self.interactiveSeekTolerance,
            warmsTarget: true)
    }
    func scrubLivePreview(toProgress progress: Double, duration: TimeInterval?) {
        guard !isStopped, player.currentItem != nil else { return }
        let resolvedDuration = resolvedDuration(durationHint: duration)
        guard resolvedDuration > 0 else { return }
        let displayTarget = min(max(progress, 0), 1) * resolvedDuration
        pendingLiveScrubSeekDisplayTime = displayTarget
        guard !isLiveScrubSeekInFlight else { return }
        dispatchNextLiveScrubSeek()
    }
    func isTimeBuffered(_ time: TimeInterval) -> Bool {
        guard !isStopped, time.isFinite, time >= 0, let item = player.currentItem else { return false }
        let targetPlayerTime = playerTime(fromDisplayTime: time)
        let tolerance: TimeInterval = 0.4
        return item.loadedTimeRanges.contains { value in
            let range = value.timeRangeValue
            let start = range.start.seconds
            let end = start + range.duration.seconds
            guard start.isFinite, end.isFinite else { return false }
            return targetPlayerTime >= start - tolerance && targetPlayerTime <= end - 0.1
        }
    }
    var currentBufferAheadSeconds: TimeInterval {
        guard !isStopped, let item = player.currentItem else { return 0 }
        return bufferAhead(for: item)
    }
    private func dispatchNextLiveScrubSeek() {
        guard !isStopped, player.currentItem != nil, let displayTarget = pendingLiveScrubSeekDisplayTime else { return }
        pendingLiveScrubSeekDisplayTime = nil
        isLiveScrubSeekInFlight = true
        liveScrubSeekGeneration &+= 1
        let scrubGeneration = liveScrubSeekGeneration
        let seekPlaybackGeneration = playbackGeneration
        let targetPlayerTime = CMTime(seconds: playerTime(fromDisplayTime: displayTarget), preferredTimescale: 600)
        player.currentItem?.cancelPendingSeeks()
        player.seek(to: targetPlayerTime, toleranceBefore: .positiveInfinity, toleranceAfter: .positiveInfinity) {
            [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isCurrentPlaybackGeneration(seekPlaybackGeneration),
                    self.liveScrubSeekGeneration == scrubGeneration else { return }
                self.isLiveScrubSeekInFlight = false
                if self.pendingLiveScrubSeekDisplayTime != nil { self.dispatchNextLiveScrubSeek() }
            }
        }
    }
    private func cancelLiveScrubPreview() {
        liveScrubSeekGeneration &+= 1
        isLiveScrubSeekInFlight = false
        pendingLiveScrubSeekDisplayTime = nil
    }
    func seekAfterUserScrub(toProgress progress: Double, duration: TimeInterval?) async -> TimeInterval? {
        guard !isStopped, player.currentItem != nil else { return nil }
        cancelLiveScrubPreview()
        let resolvedDuration = resolvedDuration(durationHint: duration)
        guard resolvedDuration > 0 else { return nil }
        let requestedDisplayTarget = min(max(progress, 0), 1) * resolvedDuration
        let displayTarget = alignedInteractiveSeekTime(requestedDisplayTarget)
        let target = playerTime(fromDisplayTime: displayTarget)
        let targetTime = CMTime(seconds: target, preferredTimescale: 600)
        let seekTolerance =
            playerViewController == nil ? Self.interactiveSeekTolerance : Self.nativeInteractiveSeekTolerance
        #if DEBUG
            let recoveryID = debugRecoveryTraceID
            debugRecoveryTarget = displayTarget
            debugRecoverySeekCompleted = false
            debugRecoveryEvent("seekAligned",
                fields: ["rawTarget": String(requestedDisplayTarget), "alignedTarget": String(displayTarget),
                    "toleranceBefore": String(seekTolerance.seconds), "toleranceAfter": String(seekTolerance.seconds),])
            hlsBridge?.debugAttachRecovery(traceID: recoveryID, target: displayTarget)
        #endif
        wantsPlayback = false
        let seekPlaybackGeneration = playbackGeneration
        let generation = beginSeekTransaction(targetDisplayTime: displayTarget)
        publishPlaybackState(.buffering)
        warmSeekTargetIfNeeded(displayTarget)
        player.currentItem?.cancelPendingSeeks()
        #if DEBUG
            RecoveryTraceStore.shared.event(recoveryID, "seekCall")
        #endif
        let finished = await withCheckedContinuation { continuation in
            player.seek(to: targetTime, toleranceBefore: seekTolerance, toleranceAfter: seekTolerance) { finished in
                #if DEBUG
                    RecoveryTraceStore.shared.event(
                        recoveryID, "seekCompletion", fields: ["finished": String(finished)])
                #endif
                continuation.resume(returning: finished)
            }
        }
        guard isCurrentPlaybackGeneration(seekPlaybackGeneration), seekGeneration == generation else { return nil }
        #if DEBUG
            if debugRecoveryTraceID == recoveryID {
                debugRecoverySeekCompleted = finished
                if finished { debugStartRecoveryFrameObservation() }
            }
        #endif
        let landedDisplayTime: TimeInterval
        if playerViewController != nil, finished {
            let actual = displayTime(fromPlayerTime: player.currentTime().seconds)
            landedDisplayTime = (actual.isFinite && actual >= 0) ? actual : displayTarget
        } else { landedDisplayTime = displayTarget }
        finishSeekTransaction(generation: generation, finished: finished, shouldResume: false)
        return finished ? landedDisplayTime : nil
    }
    func recoveryBufferSnapshot() -> PlayerPlaybackSnapshot? {
        guard let item = player.currentItem else { return nil }
        let time = displayTime(fromPlayerTime: player.currentTime().seconds)
        let duration = resolvedDuration(durationHint: nil)
        return PlayerPlaybackSnapshot(
            currentTime: time.isFinite && time >= 0 ? time : nil, duration: duration > 0 ? duration : nil,
            isPlaying: player.rate > 0, isSeekable: item.status == .readyToPlay,
            bufferedRanges: bufferedRanges(for: item), bufferObservationAvailable: true)
    }
    func snapshot(durationHint: TimeInterval?) -> PlayerPlaybackSnapshot {
        let currentSeconds = displayTime(fromPlayerTime: player.currentTime().seconds)
        let durationSeconds = resolvedDuration(durationHint: durationHint)
        let item = player.currentItem
        if item != nil, hlsBridge != nil {
            syncProxyPlaybackTransferState()
        }
        let status = item?.status
        let isActivelySeeking = isPerformingSeek || viewModel?.isUserSeeking == true
        return PlayerPlaybackSnapshot(
            currentTime: currentSeconds.isFinite && currentSeconds >= 0 ? currentSeconds : nil,
            renderedVideoTime: shouldReportRenderedVideoTimeForSeekRecovery ? sampledRenderedVideoTime(
                    cachesFrameImage: !isActivelySeeking && playerViewController == nil, prefersAsyncFrameCache: true)
                : nil, requiresRenderedVideoTimeForRecovery: shouldReportRenderedVideoTimeForSeekRecovery,
            duration: durationSeconds > 0 ? durationSeconds : durationHint, isPlaying: player.rate > 0,
            isSeekable: status == .readyToPlay || (durationHint ?? 0) > 0,
            bufferedRanges: item.map(bufferedRanges(for:)) ?? [], bufferObservationAvailable: item != nil)
    }
    func currentVideoFrameImage() -> UIImage? {
        guard let videoOutput, player.currentItem === playerItem else { return lastVideoFrameImage }
        let hostTime = CACurrentMediaTime()
        let hostItemTime = videoOutput.itemTime(forHostTime: hostTime)
        var displayTime = CMTime.invalid
        #if DEBUG
            let copyStartedAt = debugRecoveryTraceID.map { _ in CACurrentMediaTime() }
        #endif
        let copiedPixelBuffer = videoOutput.copyPixelBuffer(forItemTime: hostItemTime, itemTimeForDisplay: &displayTime)
        #if DEBUG
            debugRecordRecoveryWork("frameImageCopy", startedAt: copyStartedAt)
        #endif
        if let pixelBuffer = copiedPixelBuffer {
            #if DEBUG
                debugObserveRecoveryVideoSample(
                    displayTime.isValid ? self.displayTime(fromPlayerTime: displayTime.seconds) : nil,
                    origin: .frameImage)
            #endif
            return cacheVideoFrameImage(from: pixelBuffer)
        }
        let currentItemTime = player.currentTime()
        #if DEBUG
            let fallbackCopyStartedAt = debugRecoveryTraceID.map { _ in CACurrentMediaTime() }
        #endif
        let fallbackPixelBuffer = videoOutput.copyPixelBuffer(forItemTime: currentItemTime, itemTimeForDisplay: nil)
        #if DEBUG
            debugRecordRecoveryWork("frameImageCopy", startedAt: fallbackCopyStartedAt)
        #endif
        guard let pixelBuffer = fallbackPixelBuffer else { return lastVideoFrameImage }
        return cacheVideoFrameImage(from: pixelBuffer)
    }
    func currentRenderedVideoTime() -> TimeInterval? { sampledRenderedVideoTime(cachesFrameImage: false) }
    func sampledRenderedVideoTime(cachesFrameImage: Bool, prefersAsyncFrameCache: Bool = false) -> TimeInterval?
    {
        guard let videoOutput, player.currentItem === playerItem else { return nil }
        let hostItemTime = videoOutput.itemTime(forHostTime: CACurrentMediaTime())
        var itemDisplayTime = CMTime.invalid
        #if DEBUG
            let copyStartedAt = debugRecoveryTraceID.map { _ in CACurrentMediaTime() }
        #endif
        let copiedPixelBuffer = videoOutput.copyPixelBuffer(
            forItemTime: hostItemTime, itemTimeForDisplay: &itemDisplayTime)
        #if DEBUG
            debugRecordRecoveryWork(cachesFrameImage ? "snapshotCopy" : "renderedTimeCopy", startedAt: copyStartedAt)
        #endif
        guard let pixelBuffer = copiedPixelBuffer else {
            #if DEBUG
                debugObserveRecoveryVideoSample(nil, origin: cachesFrameImage ? .snapshot : .renderedTime)
            #endif
            return nil
        }
        #if DEBUG
            debugObserveRecoveryVideoSample(
                itemDisplayTime.isValid ? displayTime(fromPlayerTime: itemDisplayTime.seconds) : nil,
                origin: cachesFrameImage ? .snapshot : .renderedTime)
        #endif
        if cachesFrameImage {
            if prefersAsyncFrameCache {
                let fastBlackCheck = Self.pixelBufferLooksLikeBlackFrame(pixelBuffer)
                if fastBlackCheck == false {
                    seedRecoveryFrameImageAsynchronously(from: pixelBuffer, requiresBlackFrameCheck: false)
                } else if fastBlackCheck == nil {
                    seedRecoveryFrameImageAsynchronously(from: pixelBuffer, requiresBlackFrameCheck: true)
                }
            } else { _ = cacheVideoFrameImage(from: pixelBuffer) }
        }
        let playerTime =
            itemDisplayTime.isValid && itemDisplayTime.seconds.isFinite ? itemDisplayTime.seconds : hostItemTime.seconds
        let renderedTime = displayTime(fromPlayerTime: playerTime)
        guard renderedTime.isFinite, renderedTime >= 0 else { return nil }
        return renderedTime
    }
    func currentSurfaceSnapshotImage() -> UIImage? {
        #if DEBUG
            let startedAt = debugRecoveryTraceID.map { _ in CACurrentMediaTime() }
            defer { debugRecordRecoveryWork("surfaceSnapshot", startedAt: startedAt) }
        #endif
        return surfaceView?.biliRenderedSnapshotImage()
    }
    func pictureInPictureContentSource() -> AVPictureInPictureController.ContentSource? {
        guard let playerLayer else { return nil }
        return AVPictureInPictureController.ContentSource(playerLayer: playerLayer)
    }
    func togglePictureInPicture() {}
    func invalidatePictureInPicturePlaybackState() {}
    func beginPlayback() {
        guard !isStopped, player.currentItem != nil else { return }
        startPlaybackImmediately()
    }
    nonisolated static func usesImmediatePlaybackStart(
        isDirectLiveHLS: Bool, isLiveStream: Bool, isStartupFastStartActive: Bool
    ) -> Bool {
        if isDirectLiveHLS {
            return LiveHLSFastStartPolicy.usesImmediatePlayback(
                isDirectLiveHLS: true, isLiveStream: isLiveStream, isStartupFastStartActive: isStartupFastStartActive)
        }
        return isStartupFastStartActive
    }
    nonisolated static func shouldApplyAutomaticPeakBitRateCap(usesLocalHLSBridge: Bool) -> Bool {
        !usesLocalHLSBridge
    }
    private func startPlaybackImmediately() {
        guard !isStopped, player.currentItem != nil else { return }
        guard !isAwaitingAudioSessionActivation, !audioSession.isDeactivating else { return }
        if let source, !source.isLiveStream, source.playbackContentMode == .video {
            PlaybackHitchMonitor.shared.start(owner: self, metricsID: source.metricsID, quality: source.videoStream?.id,
                dynamicRange: source.dynamicRange)
        }
        applyTargetAudioState()
        #if DEBUG
            if debugRecoveryTraceID != nil, debugRecoveryPlayAt == nil {
                debugRecoveryPlayAt = CACurrentMediaTime()
                RecoveryTraceStore.shared.event(debugRecoveryTraceID, "playCalled", at: debugRecoveryPlayAt!)
                debugStartRecoveryFrameObservation()
            }
        #endif
        player.defaultRate = currentRate
        if Self.usesImmediatePlaybackStart(
            isDirectLiveHLS: isDirectLiveHLS, isLiveStream: source?.isLiveStream == true,
            isStartupFastStartActive: isStartupFastStartActive)
        {
            player.playImmediately(atRate: currentRate)
        } else if player.rate > 0 {
            if abs(player.rate - currentRate) > 0.001 { player.rate = currentRate }
        } else {
            player.play()
        }
        #if DEBUG
            debugObserveRecoveryStatus(
                player.timeControlStatus, reason: player.reasonForWaitingToPlay?.rawValue, at: CACurrentMediaTime())
        #endif
    }
    private func applyTargetAudioState() {
        guard !isTemporaryAudioSuppressed else {
            player.volume = 0
            player.isMuted = true
            return }
        player.volume = targetVolume
        player.isMuted = targetMuted
    }
    private func silencePlayerImmediately() {
        shouldPrerollPausedRecoveryAfterSeek = false
        player.isMuted = true
        player.volume = 0
        player.rate = 0
        player.pause()
        player.cancelPendingPrerolls()
    }
    private func tearDownCurrentItemForReplacement() {
        #if DEBUG
            debugRecoveryEvent("sessionEnded", fields: ["reason": "itemOrSessionTransition"])
        #endif
        let oldItem = player.currentItem
        let oldBridge = hlsBridge
        let oldLiveProxy = liveHLSProxy
        silencePlayerImmediately()
        oldItem?.cancelPendingSeeks()
        oldItem?.asset.cancelLoading()
        if let videoOutput { oldItem?.remove(videoOutput) }
        itemReadinessTimeoutTask?.cancel()
        itemReadinessTimeoutTask = nil
        cancelFrameSeedTasks()
        videoOutput = nil
        lastVideoFrameImage = nil
        removeCurrentItemObservers()
        removePeriodicTimeObserver()
        if oldItem != nil { player.replaceCurrentItem(with: nil) }
        oldBridge?.stop()
        oldLiveProxy?.stop()
        playerItem = nil
        hlsBridge = nil
        liveHLSProxy = nil
        currentItemCreatedAt = nil
        didLogCurrentItemReady = false
        mediaTimeOffset = 0
        retainedAssets = []
        isDirectLiveHLS = false
        didSeekDirectLiveHLS = false
        pendingExternalDirectStreamResumeTime = nil
        didReportFirstFrame = false
        cancelLiveScrubPreview()
        isPerformingSeek = false
        seekGeneration &+= 1
        resetSeekProtectionAndWatchdogs()
        isStartupFastStartActive = false
        didPromoteFromStandbyPrewarm = false
        manualPreferredPeakBitRate = nil
        lastRecordedAccessLogStallCount = 0
    }
    private func attachVideoOutput(to item: AVPlayerItem) {
        guard source?.playbackContentMode != .audioOnly else {
            videoOutput = nil
            return }
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: nil)
        output.suppressesPlayerRendering = false
        item.add(output)
        videoOutput = output
    }
    func ensureVideoOutputAttached(to item: AVPlayerItem) {
        guard source?.playbackContentMode != .audioOnly else { return }
        if let existing = videoOutput, item.outputs.contains(where: { $0 === existing }) { return }
        attachVideoOutput(to: item)
    }
    /// Keeping `AVPlayerItemVideoOutput` attached for the lifetime of its `AVPlayerItem` avoids forcing
    /// AVFoundation / FigVideoQueue to rebuild the active display pipeline (which causes a 2–6 frame black flash
    /// ~16–50ms after first frame presentation on iOS 26/27). Cleanup still occurs on item replacement / stop.
    nonisolated static let shouldDetachVideoOutputDuringActivePlayback = false
    func detachVideoOutputIfIdle(reason: String) {
        guard Self.shouldDetachVideoOutputDuringActivePlayback else { return }
        guard didReportFirstFrame, !shouldReportRenderedVideoTimeForSeekRecovery,
            recoveryFrameCacheTask == nil, asyncFirstFrameSeedTask == nil,
            lastVideoFrameImage != nil || didAttemptInitialRecoveryFrameSeed
        else { return }
        #if DEBUG
            if debugRecoveryTraceID != nil { return }
        #endif
        guard let output = videoOutput else { return }
        playerItem?.remove(output)
        if let currentItem = player.currentItem, currentItem !== playerItem {
            currentItem.remove(output)
        }
        videoOutput = nil
        PlayerMetricsLog.logger.info("avPlayerVideoOutput detached reason=\(reason, privacy: .public)")
    }
    func scheduleIdleVideoOutputDetach(afterNanoseconds delay: UInt64, reason: String) {
        idleVideoOutputDetachTask?.cancel()
        let generation = playbackGeneration
        idleVideoOutputDetachTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delay)
            guard let self, !Task.isCancelled, self.isCurrentPlaybackGeneration(generation) else { return }
            self.idleVideoOutputDetachTask = nil
            self.detachVideoOutputIfIdle(reason: reason)
        }
    }
    nonisolated static func makeRecoveryImage(from pixelBuffer: CVPixelBuffer, maxDimension: CGFloat = 720) -> UIImage?
    {
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        guard width > 0, height > 0 else { return nil }
        var ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        let longestSide = max(width, height)
        if CGFloat(longestSide) > maxDimension, maxDimension > 0 {
            let scale = maxDimension / CGFloat(longestSide)
            ciImage = ciImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        }
        let rect = ciImage.extent.integral
        guard !rect.isEmpty, let cgImage = sharedVideoFrameContext.createCGImage(ciImage, from: rect) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }
    nonisolated static func pixelBufferLooksLikeBlackFrame(_ pixelBuffer: CVPixelBuffer) -> Bool? {
        guard CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        let gridSize = 8
        func evaluateGrid(width: Int, height: Int, lumaAt: (Int, Int) -> Int) -> Bool {
            var lumaSum = 0
            var brightPixelCount = 0
            for row in 0..<gridSize {
                let clampedY = min((row * height) / gridSize + max(height / (gridSize * 2), 0), height - 1)
                for col in 0..<gridSize {
                    let clampedX = min((col * width) / gridSize + max(width / (gridSize * 2), 0), width - 1)
                    let luma = lumaAt(clampedX, clampedY)
                    lumaSum += luma
                    if luma > 18 { brightPixelCount += 1 }
                }
            }
            return Double(lumaSum) / Double(gridSize * gridSize) < 10 && brightPixelCount <= 1
        }
        let pixelFormat = CVPixelBufferGetPixelFormatType(pixelBuffer)
        switch pixelFormat {
        case kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange:
            guard let baseAddress = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0) else { return nil }
            let width = CVPixelBufferGetWidthOfPlane(pixelBuffer, 0)
            let height = CVPixelBufferGetHeightOfPlane(pixelBuffer, 0)
            let bytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0)
            guard width > 0, height > 0, bytesPerRow >= width else { return nil }
            let ptr = baseAddress.assumingMemoryBound(to: UInt8.self)
            let isVideoRange = pixelFormat == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            return evaluateGrid(width: width, height: height) { x, y in
                let rawY = Int(ptr[y * bytesPerRow + x])
                return isVideoRange ? max(0, (rawY - 16) * 255 / 219) : rawY
            }
        case kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr10BiPlanarFullRange:
            guard let baseAddress = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0) else { return nil }
            let width = CVPixelBufferGetWidthOfPlane(pixelBuffer, 0)
            let height = CVPixelBufferGetHeightOfPlane(pixelBuffer, 0)
            let bytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0)
            guard width > 0, height > 0, bytesPerRow >= width * 2 else { return nil }
            let isVideoRange = pixelFormat == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
            return evaluateGrid(width: width, height: height) { x, y in
                let rawY8 = Int(baseAddress.advanced(by: y * bytesPerRow).assumingMemoryBound(to: UInt16.self)[x] >> 8)
                return isVideoRange ? max(0, (rawY8 - 16) * 255 / 219) : rawY8
            }
        case kCVPixelFormatType_32BGRA:
            guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else { return nil }
            let width = CVPixelBufferGetWidth(pixelBuffer)
            let height = CVPixelBufferGetHeight(pixelBuffer)
            let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
            guard width > 0, height > 0, bytesPerRow >= width * 4 else { return nil }
            let ptr = baseAddress.assumingMemoryBound(to: UInt8.self)
            return evaluateGrid(width: width, height: height) { x, y in
                let offset = y * bytesPerRow + x * 4
                return (Int(ptr[offset + 2]) * 299 + Int(ptr[offset + 1]) * 587 + Int(ptr[offset]) * 114) / 1000
            }
        default: return nil
        }
    }
    private func makeImage(from pixelBuffer: CVPixelBuffer) -> UIImage? {
        #if DEBUG
            let startedAt = debugRecoveryTraceID.map { _ in CACurrentMediaTime() }
            defer { debugRecordRecoveryWork("frameImageConvert", startedAt: startedAt) }
        #endif
        return Self.makeRecoveryImage(from: pixelBuffer)
    }
    private func cacheVideoFrameImage(from pixelBuffer: CVPixelBuffer) -> UIImage? {
        let fastBlackCheck = Self.pixelBufferLooksLikeBlackFrame(pixelBuffer)
        guard let image = makeImage(from: pixelBuffer) else { return lastVideoFrameImage }
        // Do not replace a usable recovery frame with a transient black decoder
        // output. The old image is only used while a locked screen is recovering.
        #if DEBUG
            let checkStartedAt = debugRecoveryTraceID.map { _ in CACurrentMediaTime() }
        #endif
        let looksLikeBlackFrame = fastBlackCheck ?? image.biliLooksLikeBlackFrame
        #if DEBUG
            debugRecordRecoveryWork("blackFrameCheck", startedAt: checkStartedAt)
        #endif
        if !looksLikeBlackFrame { lastVideoFrameImage = image }
        return image
    }
    private func seedRecoveryFrameImageAsynchronously(from pixelBuffer: CVPixelBuffer, requiresBlackFrameCheck: Bool) {
        asyncFirstFrameSeedTask?.cancel()
        let generation = playbackGeneration
        let item = playerItem
        let box = SendablePixelBufferBox(pixelBuffer)
        asyncFirstFrameSeedTask = Task { @MainActor [weak self, weak item] in
            let image: UIImage? = await Task.detached(priority: .utility) {
                guard !Task.isCancelled else { return nil }
                return Self.makeRecoveryImage(from: box.buffer)
            }.value
            guard let self, !Task.isCancelled, self.isCurrentPlaybackGeneration(generation), self.playerItem === item,
                self.player.currentItem === item else { return }
            self.asyncFirstFrameSeedTask = nil
            if let image, !(requiresBlackFrameCheck && image.biliLooksLikeBlackFrame) {
                self.lastVideoFrameImage = image
            }
            self.didAttemptInitialRecoveryFrameSeed = true
            self.detachVideoOutputIfIdle(reason: "asyncFirstFrameSeedFinished")
        }
    }
    func isCurrentPlaybackGeneration(_ generation: Int) -> Bool {
        !isStopped && generation == playbackGeneration
    }
    func isCurrentPlayerItem(_ item: AVPlayerItem) -> Bool {
        !isStopped && player.currentItem === item && playerItem === item
    }
    private func scheduleItemReadinessTimeout(for item: AVPlayerItem, generation: Int) {
        itemReadinessTimeoutTask?.cancel()
        itemReadinessTimeoutTask = Task { @MainActor [weak self, weak item] in
            try? await Task.sleep(nanoseconds: Self.itemReadinessTimeoutNanoseconds)
            guard let self, let item, !Task.isCancelled, self.isCurrentPlaybackGeneration(generation),
                self.isCurrentPlayerItem(item), item.status == .unknown else { return }
            let message = PrepareReadinessError.timedOut.localizedDescription
            self.lastPlaybackFailureReason = HLSBridgeFailureReason(
                layer: .avPlayerItem, category: .timeout, statusCode: nil,
                urlHost: self.source?.videoURL?.host?.lowercased(), rangeDescription: nil,
                underlyingDescription: message)
            if self.isLikelyLocalProxyFailure(item: item),
                await self.recoverFromPlaybackFailureIfPossible(
                    item: item, errorMessage: message, reason: "readinessTimeout")
            {
                return
            }
            self.publishPlaybackState(.failed(message))
        }
    }
    private func handleHLSRemoteFailure(_ reason: HLSBridgeFailureReason, generation: Int) {
        guard isCurrentPlaybackGeneration(generation), !isStopped, reason.shouldFailPlaybackImmediately else { return }
        lastPlaybackFailureReason = reason
        itemReadinessTimeoutTask?.cancel()
        itemReadinessTimeoutTask = nil
        cancelTerminalStallWatchdog()
        publishPlaybackState(.failed(reason.playbackMessage))
    }
    private func handleCurrentItemReadyToPlay(_ item: AVPlayerItem) {
        guard isCurrentPlayerItem(item) else { return }
        #if DEBUG
            if let metricsID = source?.metricsID {
                PlayerMetricsLog.recordStartupTraceEvent(
                    metricsID: metricsID, event: "readyToPlay", fields: ["status": "ready"])
            }
        #endif
        if !didLogCurrentItemReady, let currentItemCreatedAt, hlsBridge != nil {
            didLogCurrentItemReady = true
            let requests = hlsBridge?.requestCountSnapshot() ?? (total: 0, manifests: 0)
            PlayerMetricsLog.logger.info(
                "[DASH-HLS] itemReady elapsedMs=\(PlayerMetricsLog.elapsedMilliseconds(since: currentItemCreatedAt), format: .fixed(precision: 1), privacy: .public) localhostTotal=\(requests.total, privacy: .public) localhostManifests=\(requests.manifests, privacy: .public)"
            )
        }
        itemReadinessTimeoutTask?.cancel()
        itemReadinessTimeoutTask = nil
        scheduleFirstFrameWatchdogIfNeeded(reason: "item-ready")
        seekDirectLiveHLSToLiveEdgeIfNeeded(item)
        if let pendingResume = pendingExternalDirectStreamResumeTime {
            pendingExternalDirectStreamResumeTime = nil
            if pendingResume > 1 {
                _ = seek(toTime: pendingResume)
            }
        }
        if wantsPlayback || player.rate > 0 || player.timeControlStatus == .waitingToPlayAtSpecifiedRate {
            if player.rate > 0 || player.timeControlStatus == .playing {
                publishPlaybackState(.playing)
                reportFirstFrameIfPossible()
                maybeReleaseSeekProtectionIfReady(for: item, reason: "item-ready")
            } else {
                if wantsPlayback { beginPlayback() }
                publishPlaybackState(.buffering)
                scheduleTerminalStallWatchdog(reason: "item-ready-waiting")
            }
        } else {
            publishPlaybackState(.ready)
            if isStandbyPrewarmMode && !wantsPlayback && !isStopped {
                player.preroll(atRate: 1.0) { _ in }
            }
        }
    }
    func isCurrentPlayerLayer(_ identity: ObjectIdentifier) -> Bool {
        guard let playerLayer else { return false }
        return ObjectIdentifier(playerLayer) == identity
    }
    func isCurrentPlayerViewController(_ identity: ObjectIdentifier) -> Bool {
        guard let playerViewController else { return false }
        return ObjectIdentifier(playerViewController) == identity
    }
    private func discardPreparedPlayerItem(_ prepared: PreparedPlayerItem) {
        prepared.bridge?.stop()
        prepared.liveProxy?.stop()
        prepared.item.cancelPendingSeeks()
        prepared.item.asset.cancelLoading()
        prepared.assets.forEach { $0.cancelLoading() }
    }
    private func seekDirectLiveHLSToLiveEdgeIfNeeded(_ item: AVPlayerItem) {
        guard isCurrentPlayerItem(item) else { return }
        guard isDirectLiveHLS, !didSeekDirectLiveHLS else { return }
        if LiveHLSFastStartPolicy.defersInitialLiveEdgeSeek(streamFormat: source?.liveHLSFormat) {
            didSeekDirectLiveHLS = true
            if let source {
                PlayerMetricsLog.record(.startupBreakdown, metricsID: source.metricsID, title: source.title,
                    message: "directLiveHLSInitialEdgeSeek=deferred format=\(source.liveHLSFormat ?? "-")")
            }
            return }
        guard let range = item.seekableTimeRanges.last?.timeRangeValue else { return }
        let start = range.start.seconds
        let duration = range.duration.seconds
        guard start.isFinite, duration.isFinite, duration > 0 else { return }
        didSeekDirectLiveHLS = true
        let liveEdge = max(start + duration - 1.0, start)
        PlayerMetricsLog.logger.info(
            "directLiveHLSSeekToEdge start=\(start, format: .fixed(precision: 2), privacy: .public) duration=\(duration, format: .fixed(precision: 2), privacy: .public) target=\(liveEdge, format: .fixed(precision: 2), privacy: .public)"
        )
        player.seek(to: CMTime(seconds: liveEdge, preferredTimescale: 600),
            toleranceBefore: CMTime(seconds: 0.5, preferredTimescale: 600), toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.wantsPlayback, self.isCurrentPlayerItem(item) else { return }
                self.beginPlayback()
            }
        }
    }
    private func configureNativePlaybackController(_ controller: AVPlayerViewController) {
        if controller.player !== player { controller.player = player }
        applyDisplayDynamicRangePolicy(to: controller)
        if controller.videoGravity != videoGravity { controller.videoGravity = videoGravity }
        let effectivePictureInPictureEnabled =
            (controller as? NativeFullScreenPlayerViewController)?.nativeAllowsPictureInPicturePlaybackOverride
            ?? isPictureInPictureEnabled
        let isPictureInPictureAllowed =
            effectivePictureInPictureEnabled && AVPictureInPictureController.isPictureInPictureSupported()
        controller.allowsPictureInPicturePlayback = isPictureInPictureAllowed
        controller.canStartPictureInPictureAutomaticallyFromInline =
            isPictureInPictureAllowed && isPictureInPictureEnabled && allowsAutomaticPictureInPictureFromInline
        controller.requiresLinearPlayback = false
        controller.updatesNowPlayingInfoCenter = false
        controller.view.backgroundColor = .black
        observeControllerReadyForDisplay(controller)
        if controller.isReadyForDisplay { reportFirstFrameIfPossible() }
    }
    private func installContentOverlayIfPossible() {
        guard let overlay = contentOverlay, let playerViewController,
            let containerView = playerViewController.contentOverlayView else {
            if contentOverlay == nil { removeContentOverlayHostingController() }
            return }
        if contentOverlayContainerView !== containerView { removeContentOverlayHostingController() }
        containerView.backgroundColor = .clear
        containerView.isOpaque = false
        containerView.isUserInteractionEnabled = true
        if let contentOverlayHostingController {
            contentOverlayHostingController.rootView = overlay
            contentOverlayHostingController.view.isUserInteractionEnabled = false
        } else {
            let hostingController = UIHostingController(rootView: overlay)
            hostingController.view.translatesAutoresizingMaskIntoConstraints = false
            hostingController.view.backgroundColor = .clear
            hostingController.view.isOpaque = false
            hostingController.view.isUserInteractionEnabled = false
            containerView.addSubview(hostingController.view)
            NSLayoutConstraint.activate([
                hostingController.view.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
                hostingController.view.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
                hostingController.view.topAnchor.constraint(equalTo: containerView.topAnchor),
                hostingController.view.bottomAnchor.constraint(equalTo: containerView.bottomAnchor), ])
            contentOverlayHostingController = hostingController
            contentOverlayContainerView = containerView
        }
    }
    private func removeContentOverlayHostingController() {
        guard let contentOverlayHostingController else {
            contentOverlayContainerView = nil
            return }
        if contentOverlayHostingController.parent != nil { contentOverlayHostingController.willMove(toParent: nil) }
        contentOverlayHostingController.view.removeFromSuperview()
        if contentOverlayHostingController.parent != nil { contentOverlayHostingController.removeFromParent() }
        self.contentOverlayHostingController = nil
        contentOverlayContainerView = nil
    }
    private func removePlayerLayer() {
        playerLayer?.player = nil
        playerLayer?.removeFromSuperlayer()
        layerReadyForDisplayObserver = nil
        playerLayer = nil
    }
    private func ensurePlayerLayer(in surface: UIView) -> AVPlayerLayer {
        if let playerLayer {
            if playerLayer.superlayer !== surface.layer {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                playerLayer.removeFromSuperlayer()
                surface.layer.insertSublayer(playerLayer, at: 0)
                CATransaction.commit()
            }
            if playerLayer.player == nil { playerLayer.player = player }
            if layerReadyForDisplayObserver == nil { observeLayerReadyForDisplay(playerLayer) }
            applyDisplayDynamicRangePolicy(to: playerLayer)
            AVPlayerLayoutCoordinator.shared.apply(playerLayer: playerLayer, in: surface, gravity: videoGravity)
            return playerLayer
        }
        let layer = AVPlayerLayer(player: player)
        layer.videoGravity = videoGravity
        layer.backgroundColor = UIColor.black.cgColor
        applyDisplayDynamicRangePolicy(to: layer)
        AVPlayerLayoutCoordinator.shared.apply(playerLayer: layer, in: surface, gravity: videoGravity)
        layer.needsDisplayOnBoundsChange = false
        layer.actions = ["bounds": NSNull(), "position": NSNull(), "frame": NSNull()]
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        surface.layer.insertSublayer(layer, at: 0)
        CATransaction.commit()
        playerLayer = layer
        observeLayerReadyForDisplay(layer)
        if layer.isReadyForDisplay { reportFirstFrameIfPossible() }
        return layer
    }
    private func refreshDisplayDynamicRangePolicy() {
        if let playerViewController { applyDisplayDynamicRangePolicy(to: playerViewController) }
        if let playerLayer { applyDisplayDynamicRangePolicy(to: playerLayer) }
    }
    private func applyDisplayDynamicRangePolicy(to controller: AVPlayerViewController) {
        let isHDR = source?.dynamicRange.isHDR == true
        let preferredRange: AVDisplayDynamicRange = isHDR ? .high : .standard
        if controller.preferredDisplayDynamicRange != preferredRange {
            controller.preferredDisplayDynamicRange = preferredRange
        }
        let toneMapMode: CALayer.ToneMapMode = isHDR ? .never : .automatic
        if controller.view.layer.toneMapMode != toneMapMode { controller.view.layer.toneMapMode = toneMapMode }
        logDisplayDynamicRangePolicyIfNeeded(target: "controller", isHDR: isHDR)
    }
    private func applyDisplayDynamicRangePolicy(to layer: AVPlayerLayer) {
        let isHDR = source?.dynamicRange.isHDR == true
        let preferredRange: CALayer.DynamicRange =
            isHDR ? (PlaybackDiagnosticsExperiment.constrainedHighHDR ? .constrainedHigh : .high) : .standard
        if layer.preferredDynamicRange != preferredRange { layer.preferredDynamicRange = preferredRange }
        let toneMapMode: CALayer.ToneMapMode = isHDR ? .never : .automatic
        if layer.toneMapMode != toneMapMode { layer.toneMapMode = toneMapMode }
        logDisplayDynamicRangePolicyIfNeeded(target: "layer", isHDR: isHDR)
    }
    private func logDisplayDynamicRangePolicyIfNeeded(target: String, isHDR: Bool) {
        let summary =
            "target=\(target) hdr=\(isHDR) preferred=\(isHDR ? "high" : "standard") toneMap=\(isHDR ? "never" : "automatic")"
        guard lastDisplayDynamicRangePolicySummary != summary else { return }
        lastDisplayDynamicRangePolicySummary = summary
        PlayerMetricsLog.logger.info("avPlayerDisplayDynamicRangePolicy \(summary, privacy: .public)")
        guard let metricsID = source?.metricsID, !metricsID.isEmpty else { return }
        Task { @MainActor [summary] in
            PlayerMetricsLog.record(.manifestStage, metricsID: metricsID, message: "displayPolicy \(summary)")
        }
    }
    private func invalidateAudioSessionActivation() {
        audioSessionActivationGeneration &+= 1
        isAwaitingAudioSessionActivation = false
    }
    private func configureAudioSession() {
        audioSessionActivationGeneration &+= 1
        let generation = audioSessionActivationGeneration
        // A synchronous completion returns to the caller that is already preparing playback.
        synchronousActivationGeneration = generation
        defer { synchronousActivationGeneration = nil }
        isAwaitingAudioSessionActivation = true
        #if DEBUG
            let phase = debugAudioPhase
            let traceID = debugRecoveryTraceID
            RecoveryTraceStore.shared.event(traceID, "audioSessionActivationStart", fields: ["phase": phase])
        #endif
        audioSession.activate(when: { [weak self] in
                guard let self, !self.isStopped, self.audioSessionActivationGeneration == generation else {
                    return false
                }
                if self.synchronousActivationGeneration != generation, let viewModel = self.viewModel {
                    let isActive = ActivePlaybackCoordinator.shared.isActive(viewModel)
                    if !isActive { self.isAwaitingAudioSessionActivation = false }
                    return isActive
                }
                return true
            }, completion: { [weak self] succeeded in
                guard let self else { return }
                self.isAwaitingAudioSessionActivation = false
                #if DEBUG
                    RecoveryTraceStore.shared.event(traceID, "audioSessionActivationComplete",
                        fields: ["phase": phase, "succeeded": String(succeeded)])
                #endif
                // As before, playback can proceed if the system declines activation.
                if self.synchronousActivationGeneration != generation, self.wantsPlayback { self.beginPlayback() }
            })
    }
    func deactivateAudioSessionIfPossible() {
        guard let viewModel, ActivePlaybackCoordinator.shared.isActive(viewModel) else { return }
        let sampleID = viewModel.manualPauseAudioDeactivationSampleID
        audioSession.deactivate { [weak viewModel] milliseconds, succeeded in
            guard let sampleID else { return }
            viewModel?.recordManualPauseAudioDeactivation(
                milliseconds: milliseconds, succeeded: succeeded, sampleID: sampleID)
        }
    }
    nonisolated static func preservesStandbyBufferOnPromotion(
        hasPreparedItem: Bool, isItemReady: Bool, bufferedAheadSeconds: TimeInterval
    ) -> Bool {
        guard hasPreparedItem else { return false }
        return isItemReady || (bufferedAheadSeconds.isFinite && bufferedAheadSeconds >= 0.5)
    }
    func setStandbyPrewarmMode(_ enabled: Bool) {
        guard isStandbyPrewarmMode != enabled else { return }
        let wasStandby = isStandbyPrewarmMode
        isStandbyPrewarmMode = enabled
        if enabled {
            didPromoteFromStandbyPrewarm = false
        } else if wasStandby {
            didPromoteFromStandbyPrewarm = Self.preservesStandbyBufferOnPromotion(
                hasPreparedItem: playerItem != nil,
                isItemReady: playerItem?.status == .readyToPlay,
                bufferedAheadSeconds: currentBufferAheadSeconds)
            player.automaticallyWaitsToMinimizeStalling =
                LiveHLSFastStartPolicy.waitsToMinimizeStallingDuringStartup(
                    isDirectLiveHLS: isDirectLiveHLS, isLiveStream: source?.isLiveStream ?? false,
                    isStartupFastStartActive: isStartupFastStartActive,
                    fallback: NativePlaybackControlsExperiment.stored())
        }
        guard let item = playerItem else { return }
        if enabled {
            player.automaticallyWaitsToMinimizeStalling = true
            item.preferredForwardBufferDuration = Self.standbyForwardBufferDuration
        } else if let source {
            configureStartupBuffering(for: item, source: source)
        }
    }
    func configureStartupBuffering(for item: AVPlayerItem, source: PlayerStreamSource) {
        let environment = PlaybackEnvironment.current
        if isStandbyPrewarmMode {
            item.preferredForwardBufferDuration = Self.standbyForwardBufferDuration
        } else {
            item.preferredForwardBufferDuration = preferredForwardBufferDuration(for: source, environment: environment)
        }
        applyRateAwareAudioPitchAlgorithm(to: item)
        item.canUseNetworkResourcesForLiveStreamingWhilePaused = isDirectLiveHLS
        if let manualPreferredPeakBitRate {
            item.preferredPeakBitRate = manualPreferredPeakBitRate
        } else if !Self.shouldApplyAutomaticPeakBitRateCap(usesLocalHLSBridge: hlsBridge != nil) {
            item.preferredPeakBitRate = 0
        } else if let bandwidth = source.videoStream?.bandwidth, bandwidth > 0 {
            let peakBitRateMultiplier = environment.shouldPreferConservativePlayback ? 0.92 : 1.05
            item.preferredPeakBitRate = Double(bandwidth) * peakBitRateMultiplier
        } else if source.audioURL == nil { item.preferredPeakBitRate = 0 }
    }
    func recordPrepareStage(
        source: PlayerStreamSource, stage: String, startedAt: CFTimeInterval, extra: String? = nil) {
        let elapsedMilliseconds = PlayerMetricsLog.elapsedMilliseconds(since: startedAt)
        PlayerMetricsLog.logger.info(
            "avPlayerBridgePrepareStage id=\(source.metricsID, privacy: .public) stage=\(stage, privacy: .public) elapsedMs=\(elapsedMilliseconds, format: .fixed(precision: 1), privacy: .public)"
        )
        var message = "bridge=\(stage) elapsed=\(String(format: "%.0fms", elapsedMilliseconds))"
        if let videoCodec = source.videoStream?.codecLabel, !videoCodec.isEmpty { message += " codec=\(videoCodec)" }
        if let resolution = source.videoStream?.resolutionLabel, !resolution.isEmpty { message += " res=\(resolution)" }
        if let extra, !extra.isEmpty { message += " \(extra)" }
        PlayerMetricsLog.record(.startupBreakdown, metricsID: source.metricsID, title: source.title, message: message)
    }
    func preferredForwardBufferDuration(
        for source: PlayerStreamSource, environment: PlaybackEnvironment = .current) -> TimeInterval {
        if isStartupFastStartActive, currentRate < 1.75 {
            if didPromoteFromStandbyPrewarm {
                return max(environment.startupForwardBufferDuration, Self.standbyForwardBufferDuration)
            }
            return environment.startupForwardBufferDuration
        }
        let baseDuration = source.audioURL == nil
            ? environment.preferredForwardBufferDuration : environment.separatedTrackForwardBufferDuration
        guard currentRate >= 1.75, !isDirectLiveHLS else { return baseDuration }
        let highRateMultiplier: Double = currentRate >= 2.5 ? 1.5 : 1.0
        return max(baseDuration, environment.highRateForwardBufferDuration * highRateMultiplier)
    }
    func applyRateAwareBuffering() {
        guard let item = player.currentItem, let source else { return }
        if isSeekProtectionActive {
            applySeekProtection(to: item, source: source, shouldRecordMetric: false)
            return }
        item.preferredForwardBufferDuration = preferredForwardBufferDuration(for: source)
    }
    static func preferredAudioTimePitchAlgorithm(forRate rate: Float) -> AVAudioTimePitchAlgorithm {
        rate > 2.0 ? .varispeed : .timeDomain
    }
    private func applyRateAwareAudioPitchAlgorithm() {
        guard let item = player.currentItem else { return }
        applyRateAwareAudioPitchAlgorithm(to: item)
    }
    private func applyRateAwareAudioPitchAlgorithm(to item: AVPlayerItem) {
        let desiredAlgorithm = Self.preferredAudioTimePitchAlgorithm(forRate: currentRate)
        if item.audioTimePitchAlgorithm != desiredAlgorithm { item.audioTimePitchAlgorithm = desiredAlgorithm }
    }
    #if DEBUG
        func debugInstallCurrentItemForRateTest(_ item: AVPlayerItem, preferredForwardBufferDuration: TimeInterval,
            audioTimePitchAlgorithm: AVAudioTimePitchAlgorithm? = nil) {
            playerItem = item
            item.preferredForwardBufferDuration = preferredForwardBufferDuration
            if let audioTimePitchAlgorithm {
                item.audioTimePitchAlgorithm = audioTimePitchAlgorithm
            } else { applyRateAwareAudioPitchAlgorithm(to: item) }
            player.replaceCurrentItem(with: item)
        }
        var debugDefaultRate: Float { player.defaultRate }
    #endif
    private func observePlayerState() {
        playerObservers = [player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] player, _ in
                let status = player.timeControlStatus
                #if DEBUG
                    let observedAt = CACurrentMediaTime()
                    let reason = player.reasonForWaitingToPlay?.rawValue
                #endif
                Task { @MainActor [weak self] in
                    guard let self, !self.isStopped, player.currentItem === self.playerItem else { return }
                    #if DEBUG
                        self.debugObserveRecoveryStatus(status, reason: reason, at: observedAt)
                    #endif
                    // A newer pause/play can run before this actor hop. Use
                    // the current state, not the KVO event's obsolete snapshot.
                    self.handleTimeControlStatus(player.timeControlStatus)
                }
            }, player.observe(\.rate, options: [.new]) { [weak self] player, _ in
                Task { @MainActor [weak self] in
                    guard let self, !self.isStopped, player.currentItem === self.playerItem else { return }
                    let rate = player.rate
                    let itemStatus = player.currentItem?.status
                    let timeControlStatus = player.timeControlStatus
                    let currentSeconds = player.currentTime().seconds
                    if rate > 0 {
                        self.hasObservedActivePlaybackForCurrentIntent = true
                        self.cancelTerminalStallWatchdog()
                        self.updatePlaybackIntent(true)
                        self.publishPlaybackState(.playing)
                        self.reportFirstFrameIfPossible(currentTime: self.displayTime(fromPlayerTime: currentSeconds))
                        self.maybeReleaseSeekProtectionIfReady(reason: "rate")
                    } else if timeControlStatus == .paused, itemStatus == .readyToPlay {
                        self.handlePausedTimeControlStatus(itemStatus: itemStatus)
                    } else if self.wantsPlayback, itemStatus == .readyToPlay,
                        timeControlStatus == .waitingToPlayAtSpecifiedRate {
                        self.publishPlaybackState(.buffering)
                        self.scheduleTerminalStallWatchdog(reason: "rate-waiting")
                    }
                }
            }, player.observe(\.isExternalPlaybackActive, options: [.initial, .new]) { [weak self] player, _ in
                Task { @MainActor [weak self] in
                    guard let self, !self.isStopped else { return }
                    self.onExternalPlaybackActiveChange?(player.isExternalPlaybackActive)
                }
            }, ]
        #if DEBUG
            playerObservers.append(player.observe(\.reasonForWaitingToPlay, options: [.new]) { [weak self] player, _ in
                    let observedAt = CACurrentMediaTime()
                    let reason = player.reasonForWaitingToPlay?.rawValue
                    let status = player.timeControlStatus
                    Task { @MainActor [weak self] in
                        self?.debugObserveRecoveryStatus(status, reason: reason, at: observedAt)
                    }
                })
        #endif
    }
    private func observeCurrentItem(_ item: AVPlayerItem) {
        itemObservers = [item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
                let status = item.status
                let rawErrorMessage = item.error?.localizedDescription
                Task { @MainActor [weak self] in
                    guard let self, self.isCurrentPlayerItem(item) else { return }
                    switch status {
                    case .readyToPlay: self.handleCurrentItemReadyToPlay(item)
                    case .failed: self.itemReadinessTimeoutTask?.cancel()
                        self.itemReadinessTimeoutTask = nil
                        self.cancelTerminalStallWatchdog()
                        self.logPlayerItemFailure(item)
                        self.lastPlaybackFailureReason = self.playbackFailureReason(
                            for: item, fallback: rawErrorMessage)
                        let errorMessage = self.normalizedPlaybackFailureMessage(for: item, fallback: rawErrorMessage)
                        if await self.recoverFromPlaybackFailureIfPossible(
                            item: item, errorMessage: errorMessage, reason: "status")
                        { return }
                        self.publishPlaybackState(.failed(errorMessage))
                    case .unknown: break
                    @unknown default: break
                    }
                }
            }, item.observe(\.isPlaybackLikelyToKeepUp, options: [.new]) { [weak self] item, _ in
                let isPlaybackLikelyToKeepUp = item.isPlaybackLikelyToKeepUp
                Task { @MainActor [weak self] in
                    guard let self, self.wantsPlayback, self.isCurrentPlayerItem(item) else { return }
                    if isPlaybackLikelyToKeepUp {
                        self.cancelTerminalStallWatchdog()
                        self.beginPlayback()
                        self.publishPlaybackState(.playing)
                        self.maybeReleaseSeekProtectionIfReady(for: item, reason: "keepup")
                    } else {
                        self.publishPlaybackState(.buffering)
                        self.scheduleTerminalStallWatchdog(reason: "keepup-false")
                    }
                }
            }, item.observe(\.loadedTimeRanges, options: [.initial, .new]) { [weak self] item, _ in
                Task { @MainActor [weak self] in
                    guard let self, self.isCurrentPlayerItem(item) else { return }
                    self.handleLoadedTimeRangesChanged(for: item)
                }
            }, item.observe(\.isPlaybackBufferEmpty, options: [.new]) { [weak self] item, _ in
                let isPlaybackBufferEmpty = item.isPlaybackBufferEmpty
                Task { @MainActor [weak self] in
                    guard let self, self.wantsPlayback, isPlaybackBufferEmpty, self.isCurrentPlayerItem(item) else {
                        return }
                    self.publishPlaybackState(.buffering)
                    self.scheduleTerminalStallWatchdog(reason: "buffer-empty")
                }
            }, item.observe(\.seekableTimeRanges, options: [.new]) { [weak self] item, _ in
                Task { @MainActor [weak self] in
                    guard let self, self.isCurrentPlayerItem(item) else { return }
                    self.seekDirectLiveHLSToLiveEdgeIfNeeded(item)
                }
            }, ]
        func observeNotification(
            _ name: Notification.Name, handler: @escaping @MainActor (AVPlayerHLSBridgeEngine, String?) async -> Void
        ) {
            itemNotificationObservers.append(
                NotificationCenter.default.addObserver(forName: name, object: item, queue: .main) {
                    [weak self] notification in
                    let failure = notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
                    let message = failure?.localizedDescription
                    Task { @MainActor [weak self] in
                        guard let self, self.isCurrentPlayerItem(item) else { return }
                        await handler(self, message)
                    }
                })
        }
        observeNotification(.AVPlayerItemDidPlayToEndTime) { engine, _ in
            engine.cancelTerminalStallWatchdog()
            engine.wantsPlayback = false
            engine.hasObservedActivePlaybackForCurrentIntent = false
            engine.publishPlaybackState(.ended)
        }
        observeNotification(.AVPlayerItemFailedToPlayToEndTime) { engine, rawErrorMessage in
            engine.cancelTerminalStallWatchdog()
            engine.logPlayerItemFailure(item)
            engine.lastPlaybackFailureReason = engine.playbackFailureReason(for: item, fallback: rawErrorMessage)
            let errorMessage = engine.normalizedPlaybackFailureMessage(for: item, fallback: rawErrorMessage)
            if await engine.recoverFromPlaybackFailureIfPossible(
                item: item, errorMessage: errorMessage, reason: "failedToEnd")
            { return }
            engine.publishPlaybackState(.failed(errorMessage))
        }
        observeNotification(.AVPlayerItemPlaybackStalled) { engine, _ in
            guard engine.wantsPlayback else { return }
            engine.publishPlaybackState(.buffering)
            engine.scheduleTerminalStallWatchdog(reason: "playback-stalled")
        }
        observeNotification(.AVPlayerItemNewAccessLogEntry) { engine, _ in
            engine.recordAccessLogEntry(for: item)
        }
    }
    private func logPlayerItemFailure(_ item: AVPlayerItem) {
        let event = item.errorLog()?.events.last
        PlayerMetricsLog.logger.error(
            "playerItemFailed error=\(item.error?.localizedDescription ?? "-", privacy: .public) status=\(event?.errorStatusCode ?? 0, privacy: .public) domain=\(event?.errorDomain ?? "-", privacy: .public) comment=\(event?.errorComment ?? "-", privacy: .public) uri=\(event?.uri ?? "-", privacy: .private)"
        )
    }
    private func normalizedPlaybackFailureMessage(for item: AVPlayerItem, fallback: String?) -> String? {
        if let reason = hlsBridge?.recentRemoteFailureReason() { return reason.playbackMessage }
        if let statusCode = item.errorLog()?.events.last?.errorStatusCode,
            let message = HLSBridgeRemoteFailure.playbackMessage(forHTTPStatus: statusCode)
        { return message }
        guard let fallback, !fallback.isEmpty else { return nil }
        return fallback
    }
    private func playbackFailureReason(for item: AVPlayerItem, fallback: String?) -> HLSBridgeFailureReason? {
        if let reason = hlsBridge?.recentRemoteFailureReason() { return reason }
        if let statusCode = item.errorLog()?.events.last?.errorStatusCode {
            return HLSBridgeRemoteFailure.reason(forHTTPStatus: statusCode)
        }
        if let error = item.error { return HLSBridgeRemoteFailure.reason(for: error) }
        guard let fallback, !fallback.isEmpty else { return nil }
        return HLSBridgeFailureReason(
            layer: .avPlayerItem, category: .unknown, statusCode: nil, urlHost: nil, rangeDescription: nil,
            underlyingDescription: fallback)
    }
}

extension URL {
    fileprivate var isLikelyHLSManifest: Bool {
        pathExtension.localizedCaseInsensitiveCompare("m3u8") == .orderedSame
            || absoluteString.range(of: ".m3u8", options: .caseInsensitive) != nil
    }
}
