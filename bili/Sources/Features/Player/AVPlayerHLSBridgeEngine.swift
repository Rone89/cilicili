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
    private static let seekProtectionReleaseDelayNanoseconds: UInt64 = 900_000_000
    private static let hdrFirstFrameTimeoutNanoseconds: UInt64 = 11_000_000_000
    private static let terminalStallDelayNanoseconds: UInt64 = 14_000_000_000
    private static let itemReadinessTimeoutNanoseconds: UInt64 = 14_000_000_000
    private static let loadedRangeContinuityTolerance: TimeInterval = 0.12
    private enum PrepareReadinessError: LocalizedError {
        case timedOut
        var errorDescription: String? { "AVPlayer 等待媒体就绪超时" }
    }
    private let player = AVPlayer()
    private let audioSession: PlaybackAudioSession
    private weak var viewModel: PlayerStateViewModel?
    nonisolated(unsafe) private var itemNotificationObservers: [NSObjectProtocol] = []
    private var itemReadinessTimeoutTask, firstFrameWatchdogTask: Task<Void, Never>?
    private var firstFrameWatchdogGeneration = 0
    private var playerObservers: [NSKeyValueObservation] = []
    private var itemObservers: [NSKeyValueObservation] = []
    private var layerReadyForDisplayObserver, controllerReadyForDisplayObserver: NSKeyValueObservation?
    nonisolated(unsafe) private var periodicTimeObserver: Any?
    nonisolated private static let sharedVideoFrameContext = CIContext(options: [.cacheIntermediates: false])
    private final class SendablePixelBufferBox: @unchecked Sendable {
        let buffer: CVPixelBuffer
        init(_ buffer: CVPixelBuffer) { self.buffer = buffer }
    }
    private weak var surfaceView: UIView?
    private var playerLayer: AVPlayerLayer?
    private weak var playerViewController: AVPlayerViewController?
    private var lastDisplayDynamicRangePolicySummary: String?
    private var playerItem: AVPlayerItem?
    private var videoOutput: AVPlayerItemVideoOutput?
    private var lastVideoFrameImage: UIImage?
    private var asyncFirstFrameSeedTask, recoveryFrameCacheTask, idleVideoOutputDetachTask: Task<Void, Never>?
    private var didAttemptInitialRecoveryFrameSeed = false
    private var source: PlayerStreamSource?
    private var hlsBridge: LocalHLSBridge?
    private var liveHLSProxy: LiveHLSLocalPrefetchProxy?
    private var currentItemCreatedAt: CFTimeInterval?
    private var didLogCurrentItemReady = false
    private var mediaTimeOffset: TimeInterval = 0
    private var retainedAssets: [AVAsset] = []
    private var currentRate: Float = 1
    private var wantsPlayback = false
    private var hasObservedActivePlaybackForCurrentIntent = false
    private var audioSessionActivationGeneration = 0
    private var isAwaitingAudioSessionActivation = false
    private var didReportFirstFrame = false
    private var lastPlaybackState: PlayerEnginePlaybackState = .idle
    private var videoGravity: AVLayerVideoGravity = .resizeAspect
    private var isDirectLiveHLS = false
    private var didSeekDirectLiveHLS = false
    private var pendingExternalDirectStreamResumeTime: TimeInterval?
    private var isPerformingSeek = false
    private var seekGeneration = 0
    private var isSeekProtectionActive = false
    private var lastSeekFinishedAt: CFTimeInterval?
    private var seekProtectionReleaseTask: Task<Void, Never>?
    private var seekProtectionTargetTime: TimeInterval?
    private var seekProtectionAppliedAt: CFTimeInterval?
    private var seekWarmupTask: Task<Void, Never>?
    private var seekWarmupGeneration = 0
    private var isLiveScrubSeekInFlight = false
    private var pendingLiveScrubSeekDisplayTime: TimeInterval?
    private var liveScrubSeekGeneration = 0
    private var automaticallyWaitsBeforeSeekProtection: Bool?
    private var terminalStallTask: Task<Void, Never>?
    private var terminalStallGeneration = 0
    private var isStartupFastStartActive = false
    private var isStandbyPrewarmMode = false
    private var didPromoteFromStandbyPrewarm = false
    nonisolated static let standbyForwardBufferDuration: TimeInterval = 2.0
    private var manualPreferredPeakBitRate: Double?
    private var lastRecordedAccessLogStallCount = 0
    private var lastPlaybackFailureReason: HLSBridgeFailureReason?
    private var playbackGeneration = 0
    private var playbackFailureRecoveryAttempts: [String: Int] = [:]
    private var isPlaybackFailureRecoveryInProgress = false
    private var isStopped = true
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
    private var shouldPrerollPausedRecoveryAfterSeek = false
    #if DEBUG
        var debugRecoveryTraceIdentity: String? { debugRecoveryTraceID }
        private var debugRecoveryTraceID: String?
        private var debugRecoveryType = ""
        private var debugRecoveryStartedAt: Double = 0
        private var debugRecoveryBaseline: Double = 0
        private var debugRecoveryTarget: Double?
        private var debugRecoverySeekCompleted = false
        private var debugRecoveryPlayAt: Double?
        private var debugRecoveryFrameObserved = false
        private var debugRecoveryUIRevealed = false
        private var debugRecoveryFrameTask: Task<Void, Never>?
        private var debugRecoveryVideoObservation = RecoveryVideoObservation()
        private var debugRecoveryWorkTimings: [String: RecoveryWorkTiming] = [:]
        private var debugAudioPhase = "other"
        private var debugSeekProtectionTraceID: String?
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
    private func sampledRenderedVideoTime(cachesFrameImage: Bool, prefersAsyncFrameCache: Bool = false) -> TimeInterval?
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
    private func beginPlayback() {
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
    private func ensureVideoOutputAttached(to item: AVPlayerItem) {
        guard source?.playbackContentMode != .audioOnly else { return }
        if let existing = videoOutput, item.outputs.contains(where: { $0 === existing }) { return }
        attachVideoOutput(to: item)
    }
    /// Keeping `AVPlayerItemVideoOutput` attached for the lifetime of its `AVPlayerItem` avoids forcing
    /// AVFoundation / FigVideoQueue to rebuild the active display pipeline (which causes a 2–6 frame black flash
    /// ~16–50ms after first frame presentation on iOS 26/27). Cleanup still occurs on item replacement / stop.
    nonisolated static let shouldDetachVideoOutputDuringActivePlayback = false
    private func detachVideoOutputIfIdle(reason: String) {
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
    private func scheduleIdleVideoOutputDetach(afterNanoseconds delay: UInt64, reason: String) {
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
    private func isCurrentPlaybackGeneration(_ generation: Int) -> Bool {
        !isStopped && generation == playbackGeneration
    }
    private func isCurrentPlayerItem(_ item: AVPlayerItem) -> Bool {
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
    private func isCurrentPlayerLayer(_ identity: ObjectIdentifier) -> Bool {
        guard let playerLayer else { return false }
        return ObjectIdentifier(playerLayer) == identity
    }
    private func isCurrentPlayerViewController(_ identity: ObjectIdentifier) -> Bool {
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
        var isReturningSynchronously = true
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
                if !isReturningSynchronously, let viewModel = self.viewModel {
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
                if !isReturningSynchronously, self.wantsPlayback { self.beginPlayback() }
            })
        isReturningSynchronously = false
    }
    private func deactivateAudioSessionIfPossible() {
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
    private func configureStartupBuffering(for item: AVPlayerItem, source: PlayerStreamSource) {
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
    private func recordPrepareStage(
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
    private func preferredForwardBufferDuration(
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
    private func applyRateAwareBuffering() {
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
            _ name: Notification.Name, handler: @escaping @MainActor (AVPlayerHLSBridgeEngine,
                Notification) async -> Void
        ) {
            itemNotificationObservers.append(
                NotificationCenter.default.addObserver(forName: name, object: item, queue: .main) {
                    [weak self] notification in
                    Task { @MainActor [weak self] in
                        guard let self, self.isCurrentPlayerItem(item) else { return }
                        await handler(self, notification)
                    }
                })
        }
        observeNotification(.AVPlayerItemDidPlayToEndTime) { engine, _ in
            engine.cancelTerminalStallWatchdog()
            engine.wantsPlayback = false
            engine.hasObservedActivePlaybackForCurrentIntent = false
            engine.publishPlaybackState(.ended)
        }
        observeNotification(.AVPlayerItemFailedToPlayToEndTime) { engine, notification in
            let rawErrorMessage = (notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error)?
                .localizedDescription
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
    private func prepareFailureReason(for error: Error, source: PlayerStreamSource) -> HLSBridgeFailureReason {
        if error is CancellationError {
            return HLSBridgeFailureReason(
                layer: .local, category: .cancelled, statusCode: nil, urlHost: sourceFailureHost(source),
                rangeDescription: nil, underlyingDescription: error.localizedDescription)
        }
        if let failure = error as? HLSBridgeRemoteFailure { return failure.reason }
        if let streamError = error as? HLSRangeStreamError { return HLSBridgeRemoteFailure.reason(for: streamError) }
        if let urlError = error as? URLError {
            return HLSBridgeFailureReason(
                layer: .remoteRange, category: HLSBridgeRemoteFailure.reason(for: urlError).category, statusCode: nil,
                urlHost: sourceFailureHost(source), rangeDescription: nil,
                underlyingDescription: urlError.localizedDescription)
        }
        let category: HLSBridgeRemoteFailureCategory
        if let engineError = error as? PlayerEngineError {
            switch engineError {
            case .missingVideoURL, .missingAudioURL: category = .invalidResponse
            case .unsupportedMedia: category = .hardwareDecodeRejected
            }
        } else { category = HLSBridgeRemoteFailure.reason(for: error).category }
        return HLSBridgeFailureReason(
            layer: .local, category: category, statusCode: nil, urlHost: sourceFailureHost(source),
            rangeDescription: nil, underlyingDescription: error.localizedDescription)
    }
    private func sourceFailureHost(_ source: PlayerStreamSource) -> String? {
        let sourceURL = source.playbackContentMode == .audioOnly ? source.audioURL : source.videoURL
        return sourceURL?.host?.lowercased()
    }
    private func isLikelyLocalProxyFailure(item: AVPlayerItem?) -> Bool {
        guard let hlsBridge else { return false }
        if hlsBridge.recentRemoteFailureReason() != nil { return false }
        if hlsBridge.requestCountSnapshot().total == 0 { return true }
        if let error = item?.error as NSError? {
            let errorCodes = [NSURLErrorCannotConnectToHost, NSURLErrorNetworkConnectionLost]
            let isLoopbackErrorURI = item?.errorLog()?.events.last?.uri?.contains("127.0.0.1") == true
            if isLoopbackErrorURI {
                if error.domain == NSURLErrorDomain && errorCodes.contains(error.code) { return true }
                if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError,
                    underlying.domain == NSURLErrorDomain && errorCodes.contains(underlying.code)
                {
                    return true
                }
            }
        }
        return false
    }
    private func shouldAttemptSameSourceRecovery(item: AVPlayerItem, errorMessage: String?) -> Bool {
        if isLikelyLocalProxyFailure(item: item) { return true }
        if let lastPlaybackFailureReason, !lastPlaybackFailureReason.allowsSameSourceRecovery { return false }
        if let statusCode = item.errorLog()?.events.last?.errorStatusCode,
            !HLSBridgeRemoteFailure.allowsSameSourceRecovery(forHTTPStatus: statusCode)
        { return false }
        if let errorMessage, !HLSBridgeRemoteFailure.allowsSameSourceRecovery(forPlaybackMessage: errorMessage) {
            return false
        }
        return true
    }
    private func recoverFromPlaybackFailureIfPossible(item: AVPlayerItem, errorMessage: String?, reason: String) async
        -> Bool {
        guard !isPlaybackFailureRecoveryInProgress else {
            PlayerMetricsLog.record(.network, metricsID: source?.metricsID ?? "-", title: source?.title,
                message: "hlsRecover=alreadyInProgress reason=\(reason)")
            return true
        }
        guard isCurrentPlayerItem(item), let source else { return false }
        let recoveryGeneration = playbackGeneration
        guard source.audioURL != nil || hlsBridge != nil else { return false }
        let isLocalProxyFailure = isLikelyLocalProxyFailure(item: item)
        guard shouldAttemptSameSourceRecovery(item: item, errorMessage: errorMessage) else {
            if !isLocalProxyFailure {
                await recordPlaybackFailureAvoidance(source: source, reason: reason, errorMessage: errorMessage)
            }
            guard isCurrentPlayerItem(item), recoveryGeneration == playbackGeneration else { return true }
            PlayerMetricsLog.record(.network, metricsID: source.metricsID, title: source.title,
                message: "hlsRecover=skip reason=\(reason) error=\(errorMessage ?? "-")")
            return false
        }
        let recoveryKey = playbackFailureRecoveryKey(for: source)
        let attempt = playbackFailureRecoveryAttempts[recoveryKey] ?? 0
        guard attempt < 2 else { return false }
        playbackFailureRecoveryAttempts[recoveryKey] = attempt + 1
        isPlaybackFailureRecoveryInProgress = true
        defer { isPlaybackFailureRecoveryInProgress = false }
        let restoreTime = snapshot(durationHint: source.durationHint).currentTime
            ?? displayTime(fromPlayerTime: player.currentTime().seconds)
        let recoverySource = source.withResumeTime(max(restoreTime, 0))
        let shouldResume = wantsPlayback || player.rate > 0
        let restoreRate = currentRate
        publishPlaybackState(.buffering)
        onLoadingProgressChange?(0.16)
        if isLocalProxyFailure {
            await LocalHLSBridge.resetSharedProxyListener(reason: "player-\(reason)")
        } else {
            await recordPlaybackFailureAvoidance(source: source, reason: reason, errorMessage: errorMessage)
        }
        guard isCurrentPlayerItem(item), recoveryGeneration == playbackGeneration else { return true }
        PlayerMetricsLog.record(.network, metricsID: source.metricsID, title: source.title, message:
                "hlsRecover reason=\(reason) localProxy=\(isLocalProxyFailure) attempt=\(attempt + 1) time=\(String(format: "%.2fs", max(restoreTime, 0)))"
        )
        let preparedRecoveryGeneration = recoveryGeneration &+ 1
        do {
            try await prepare(source: recoverySource)
            guard !Task.isCancelled, !isStopped, playbackGeneration == preparedRecoveryGeneration else { return true }
            setPlaybackRate(Double(restoreRate))
            if restoreTime > 0.35 { _ = seek(toTime: restoreTime) }
            if shouldResume { play() } else { pause() }
            PlayerMetricsLog.record(.network, metricsID: source.metricsID, title: source.title,
                message: "hlsRecover=ok attempt=\(attempt + 1)")
            return true
        } catch {
            guard !Task.isCancelled, !isStopped, playbackGeneration == preparedRecoveryGeneration else { return true }
            PlayerMetricsLog.logger.error(
                "hlsRecoverFailed attempt=\(attempt + 1, privacy: .public) error=\(error.localizedDescription, privacy: .public)"
            )
            PlayerMetricsLog.record(.network, metricsID: source.metricsID, title: source.title,
                message: "hlsRecover=failed attempt=\(attempt + 1) \(error.localizedDescription)")
            return false
        }
    }
    private func recordPlaybackFailureAvoidance(source: PlayerStreamSource, reason: String, errorMessage: String?) async
    {
        let networkClass = PlaybackEnvironment.current.networkClass
        var seenHosts = Set<String>()
        var hosts = [String]()
        for url in [source.videoURL, source.audioURL] {
            guard let url, let rawHost = URLComponents(url: url, resolvingAgainstBaseURL: false)?.host else { continue }
            let host = rawHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !host.isEmpty, seenHosts.insert(host).inserted else { continue }
            hosts.append(host)
        }
        let messageReason = ["player-\(reason)", errorMessage?.isEmpty == false ? "error" : nil].compactMap { $0 }
            .joined(separator: "-")
        for host in hosts {
            await HLSSourcePreferenceCache.shared.recordSessionAvoidance(
                host: host, reason: messageReason, metricsID: source.metricsID, title: source.title,
                networkClass: networkClass)
        }
    }
    private func playbackFailureRecoveryKey(for source: PlayerStreamSource) -> String {
        [source.metricsID, source.videoURL?.absoluteString ?? "-", source.audioURL?.absoluteString ?? "-"].joined(
            separator: "|")
    }
    private func recordAccessLogEntry(for item: AVPlayerItem) {
        guard let source, let event = item.accessLog()?.events.last else { return }
        let observedKbps = Int((event.observedBitrate / 1_000).rounded())
        let indicatedKbps = Int((event.indicatedBitrate / 1_000).rounded())
        let transferMilliseconds = Int((event.transferDuration * 1_000).rounded())
        let startupMilliseconds = Int((event.startupTime * 1_000).rounded())
        let server = event.serverAddress ?? "-"
        let stallDelta = max(event.numberOfStalls - lastRecordedAccessLogStallCount, 0)
        lastRecordedAccessLogStallCount = max(lastRecordedAccessLogStallCount, event.numberOfStalls)
        let feedbackHost = recordPlaybackURLFeedback(
            source: source, observedKilobitsPerSecond: observedKbps, transferMilliseconds: transferMilliseconds,
            bytes: event.numberOfBytesTransferred, stallDelta: stallDelta)
        let message = ["observedKbps=\(max(observedKbps, 0))", "indicatedKbps=\(max(indicatedKbps, 0))",
            "stalls=\(event.numberOfStalls)", "stallDelta=\(stallDelta)", "transfer=\(max(transferMilliseconds, 0))ms",
            "startup=\(max(startupMilliseconds, 0))ms", "bytes=\(event.numberOfBytesTransferred)",
            "requests=\(event.numberOfMediaRequests)", "host=\(feedbackHost ?? "-")", "server=\(server)",
        ].joined(separator: " ")
        PlayerMetricsLog.record(.accessLog, metricsID: source.metricsID, title: source.title, message: message)
    }
    private func recordPlaybackURLFeedback(
        source: PlayerStreamSource, observedKilobitsPerSecond: Int, transferMilliseconds: Int, bytes: Int64,
        stallDelta: Int) -> String? {
        let networkClass = PlaybackEnvironment.current.networkClass
        guard observedKilobitsPerSecond > 0 || bytes > 0 || stallDelta > 0 else { return nil }
        guard let videoURL = source.videoURL ?? source.audioURL else { return nil }
        PlaybackURLPreferenceStore.shared.recordPlaybackFeedback(
            url: videoURL, observedKilobitsPerSecond: max(observedKilobitsPerSecond, 0),
            transferMilliseconds: max(transferMilliseconds, 0), bytes: max(bytes, 0), stallCount: stallDelta,
            networkClass: networkClass)
        if stallDelta > 0, let audioURL = source.audioURL, audioURL.host?.lowercased() != videoURL.host?.lowercased() {
            PlaybackURLPreferenceStore.shared.recordPlaybackFeedback(
                url: audioURL, observedKilobitsPerSecond: 0, transferMilliseconds: max(transferMilliseconds, 0),
                bytes: 0, stallCount: stallDelta, networkClass: networkClass)
        }
        if stallDelta > 0 {
            let videoHost = videoURL.host
            let audioHost = source.audioURL?.host
            Task {
                await HLSSourcePreferenceCache.shared.recordSessionAvoidance(
                    host: videoHost, reason: "accesslog-stall-\(stallDelta)", metricsID: source.metricsID,
                    title: source.title, networkClass: networkClass)
                if audioHost?.lowercased() != videoHost?.lowercased() {
                    await HLSSourcePreferenceCache.shared.recordSessionAvoidance(
                        host: audioHost, reason: "accesslog-stall-\(stallDelta)", metricsID: source.metricsID,
                        title: source.title, networkClass: networkClass)
                }
            }
        }
        return videoURL.host
    }
    private func observeLayerReadyForDisplay(_ layer: AVPlayerLayer) {
        layerReadyForDisplayObserver = layer.observe(\.isReadyForDisplay, options: [.new]) { [weak self] layer, _ in
            guard layer.isReadyForDisplay else { return }
            let layerIdentity = ObjectIdentifier(layer)
            Task { @MainActor [weak self] in
                guard let self, !self.isStopped, self.isCurrentPlayerLayer(layerIdentity),
                    self.player.currentItem === self.playerItem else { return }
                self.reportFirstFrameIfPossible()
            }
        }
    }
    private func observeControllerReadyForDisplay(_ controller: AVPlayerViewController) {
        guard controllerReadyForDisplayObserver == nil else { return }
        controllerReadyForDisplayObserver = controller.observe(\.isReadyForDisplay, options: [.new]) {
            [weak self] controller, _ in
            let controllerIdentity = ObjectIdentifier(controller)
            Task { @MainActor [weak self, weak controller] in
                guard let self, controller?.isReadyForDisplay == true, !self.isStopped,
                    self.isCurrentPlayerViewController(controllerIdentity), self.player.currentItem === self.playerItem
                else { return }
                self.reportFirstFrameIfPossible()
            }
        }
    }
    private func ensurePeriodicTimeObserver() {
        guard periodicTimeObserver == nil else { return }
        periodicTimeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { [weak self] time in
            let seconds = time.seconds
            MainActor.assumeIsolated {
                guard let self, !self.isStopped, self.player.currentItem === self.playerItem else { return }
                self.reportFirstFrameIfPossible(currentTime: self.displayTime(fromPlayerTime: seconds))
            }
        }
    }
    private func removePeriodicTimeObserver() {
        guard let periodicTimeObserver else { return }
        player.removeTimeObserver(periodicTimeObserver)
        self.periodicTimeObserver = nil
    }
    private func removeCurrentItemObservers() {
        itemObservers.removeAll()
        itemNotificationObservers.forEach { NotificationCenter.default.removeObserver($0) }
        itemNotificationObservers.removeAll()
    }
    private func beginSeekTransaction(targetDisplayTime: TimeInterval?) -> Int {
        seekGeneration &+= 1
        isPerformingSeek = true
        if let targetDisplayTime, targetDisplayTime.isFinite, targetDisplayTime >= 0 {
            seekProtectionTargetTime = targetDisplayTime
        } else { seekProtectionTargetTime = nil }
        idleVideoOutputDetachTask?.cancel()
        idleVideoOutputDetachTask = nil
        if let item = player.currentItem { ensureVideoOutputAttached(to: item) }
        if let item = player.currentItem, let source {
            applySeekProtection(to: item, source: source, shouldRecordMetric: true)
        }
        onLoadingProgressChange?(0.12)
        syncProxyPlaybackTransferState(bufferAheadOverride: 0)
        return seekGeneration
    }
    private func finishSeekTransaction(generation: Int, finished: Bool, shouldResume: Bool) {
        guard !isStopped else { return }
        guard generation == seekGeneration else { return }
        isPerformingSeek = false
        if finished { lastSeekFinishedAt = CACurrentMediaTime() }
        if let item = player.currentItem { updateLoadingProgress(for: item) } else { syncProxyPlaybackTransferState() }
        guard finished else {
            shouldPrerollPausedRecoveryAfterSeek = false
            releaseSeekProtection(reason: "cancelled")
            return }
        guard shouldResume else {
            releaseSeekProtection(reason: "paused")
            startPausedRecoveryPrerollIfNeeded()
            return }
        shouldPrerollPausedRecoveryAfterSeek = false
        scheduleSeekProtectionRelease(generation: generation)
        beginPlayback()
        if let item = player.currentItem { maybeReleaseSeekProtectionIfReady(for: item, reason: "finish") }
    }
    private func startPausedRecoveryPrerollIfNeeded() {
        guard shouldPrerollPausedRecoveryAfterSeek else { return }
        shouldPrerollPausedRecoveryAfterSeek = false
        guard !isStopped, !wantsPlayback, let item = playerItem, player.currentItem === item else { return }
        let generation = playbackGeneration
        let startedAt = CACurrentMediaTime()
        player.preroll(atRate: max(currentRate, 1)) { [weak self, weak item] finished in
            Task { @MainActor [weak self, weak item] in
                guard let self, let item, finished, !self.wantsPlayback, self.isCurrentPlaybackGeneration(generation),
                    self.isCurrentPlayerItem(item) else { return }
                self.onLoadingProgressChange?(0.92)
                self.publishPlaybackState(.ready)
                self.recoverSurface()
                self.deactivateAudioSessionIfPossible()
                guard let source = self.source else { return }
                self.recordPrepareStage(source: source, stage: "paused-recovery-preroll", startedAt: startedAt)
            }
        }
    }
    private var shouldReportRenderedVideoTimeForSeekRecovery: Bool {
        guard source?.playbackContentMode != .audioOnly else { return false }
        if isPerformingSeek || isSeekProtectionActive || viewModel?.isUserSeeking == true { return true }
        guard let lastSeekFinishedAt else { return false }
        return CACurrentMediaTime() - lastSeekFinishedAt <= 1.2
    }
    private func applySeekProtection(to item: AVPlayerItem, source: PlayerStreamSource, shouldRecordMetric: Bool) {
        guard !isDirectLiveHLS else { return }
        let wasActive = isSeekProtectionActive
        isSeekProtectionActive = true
        seekProtectionAppliedAt = CACurrentMediaTime()
        #if DEBUG
            debugSeekProtectionTraceID = debugRecoveryTraceID
            debugRecoveryEvent("seekProtectOn", fields: [:])
        #endif
        seekProtectionReleaseTask?.cancel()
        seekProtectionReleaseTask = nil
        let environment = PlaybackEnvironment.current
        let currentBuffer = preferredForwardBufferDuration(for: source, environment: environment)
        let protectedBuffer = min(max(currentBuffer, 3.0), 6.0)
        item.preferredForwardBufferDuration = protectedBuffer
        if !wasActive { automaticallyWaitsBeforeSeekProtection = player.automaticallyWaitsToMinimizeStalling }
        player.automaticallyWaitsToMinimizeStalling = NativePlaybackControlsExperiment.stored()
        if manualPreferredPeakBitRate == nil,
            Self.shouldApplyAutomaticPeakBitRateCap(usesLocalHLSBridge: hlsBridge != nil),
            let bandwidth = source.videoStream?.bandwidth, bandwidth > 0
        {
            let multiplier: Double = currentRate >= 1.75 ? 0.9 : 1.0
            item.preferredPeakBitRate = Double(bandwidth) * multiplier
        }
        guard shouldRecordMetric, !wasActive else { return }
        PlayerMetricsLog.record(.network, metricsID: source.metricsID, title: source.title, message:
                "seekProtect=on buffer=\(String(format: "%.1f", protectedBuffer))s peak=\(Int(item.preferredPeakBitRate.rounded()))"
        )
    }
    private func scheduleSeekProtectionRelease(generation: Int) {
        seekProtectionReleaseTask?.cancel()
        seekProtectionReleaseTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: Self.seekProtectionReleaseDelayNanoseconds)
            guard let self, !Task.isCancelled, !self.isStopped, generation == self.seekGeneration else { return }
            self.releaseSeekProtection(reason: "timeout")
        }
    }
    private func releaseSeekProtection(reason: String) {
        guard isSeekProtectionActive else { return }
        #if DEBUG
            RecoveryTraceStore.shared.event(debugSeekProtectionTraceID, "seekProtectOff", fields: ["reason": reason])
            debugSeekProtectionTraceID = nil
        #endif
        isSeekProtectionActive = false
        seekProtectionReleaseTask?.cancel()
        seekProtectionReleaseTask = nil
        let elapsedMilliseconds = seekProtectionAppliedAt.map {
            Int(PlayerMetricsLog.elapsedMilliseconds(since: $0).rounded())
        }
        seekProtectionTargetTime = nil
        seekProtectionAppliedAt = nil
        if let automaticallyWaitsBeforeSeekProtection {
            player.automaticallyWaitsToMinimizeStalling = automaticallyWaitsBeforeSeekProtection
            self.automaticallyWaitsBeforeSeekProtection = nil
        } else { player.automaticallyWaitsToMinimizeStalling = !isStartupFastStartActive && !isDirectLiveHLS }
        guard let item = player.currentItem, let source else { return }
        configureStartupBuffering(for: item, source: source)
        applyRateAwareBuffering()
        scheduleIdleVideoOutputDetach(afterNanoseconds: 1_350_000_000, reason: "seekRecoveryEnded")
        PlayerMetricsLog.record(.network, metricsID: source.metricsID, title: source.title, message:
                "seekProtect=off reason=\(reason) elapsed=\(elapsedMilliseconds.map { "\($0)ms" } ?? "-") buffer=\(String(format: "%.1f", item.preferredForwardBufferDuration))s peak=\(Int(item.preferredPeakBitRate.rounded()))"
        )
    }
    private func scheduleTerminalStallWatchdog(reason: String) {
        guard terminalStallTask == nil, wantsPlayback, !isPerformingSeek, !isSeekProtectionActive, player.rate == 0,
            player.timeControlStatus == .waitingToPlayAtSpecifiedRate, let item = player.currentItem,
            isCurrentPlayerItem(item), item.status == .readyToPlay, !item.isPlaybackLikelyToKeepUp else { return }
        terminalStallGeneration &+= 1
        let stallGeneration = terminalStallGeneration
        let generation = playbackGeneration
        let startedAt = CACurrentMediaTime()
        terminalStallTask = Task { @MainActor [weak self, weak item] in
            try? await Task.sleep(nanoseconds: Self.terminalStallDelayNanoseconds)
            guard let self else { return }
            defer { if self.terminalStallGeneration == stallGeneration { self.terminalStallTask = nil } }
            guard let item, !Task.isCancelled, self.terminalStallGeneration == stallGeneration,
                self.shouldTreatPlaybackAsTerminallyStalled(item: item, generation: generation) else { return }
            await self.handleTerminalPlaybackStall(item: item, reason: reason, startedAt: startedAt)
        }
    }
    private func cancelTerminalStallWatchdog() {
        terminalStallGeneration &+= 1
        terminalStallTask?.cancel()
        terminalStallTask = nil
    }
    private func shouldTreatPlaybackAsTerminallyStalled(item: AVPlayerItem, generation: Int) -> Bool {
        guard isCurrentPlaybackGeneration(generation), isCurrentPlayerItem(item), wantsPlayback, !isPerformingSeek,
            !isSeekProtectionActive, player.rate == 0, player.timeControlStatus == .waitingToPlayAtSpecifiedRate,
            item.status == .readyToPlay, !item.isPlaybackLikelyToKeepUp else { return false }
        return bufferAhead(for: item) < 0.45
    }
    private func handleTerminalPlaybackStall(item: AVPlayerItem, reason: String, startedAt: CFTimeInterval) async {
        guard isCurrentPlayerItem(item), let source else { return }
        let elapsedMilliseconds = Int(PlayerMetricsLog.elapsedMilliseconds(since: startedAt).rounded())
        let message = "播放长时间无进展"
        lastPlaybackFailureReason = HLSBridgeFailureReason(
            layer: .avPlayerItem, category: .terminalStall, statusCode: nil,
            urlHost: source.videoURL?.host?.lowercased(), rangeDescription: nil, underlyingDescription: message)
        PlayerMetricsLog.logger.error(
            "avPlayerTerminalStall reason=\(reason, privacy: .public) elapsedMs=\(elapsedMilliseconds, privacy: .public) id=\(source.metricsID, privacy: .public)"
        )
        PlayerMetricsLog.record(.network, metricsID: source.metricsID, title: source.title, message:
                "terminalStall reason=\(reason) elapsed=\(elapsedMilliseconds)ms buffer=\(String(format: "%.2fs", bufferAhead(for: item)))"
        )
        if await recoverFromPlaybackFailureIfPossible(
            item: item, errorMessage: message, reason: "terminalStall-\(reason)")
        { return }
        guard isCurrentPlayerItem(item) else { return }
        publishPlaybackState(.failed(message))
    }
    private func handleLoadedTimeRangesChanged(for item: AVPlayerItem) {
        updateLoadingProgress(for: item)
        if wantsPlayback, player.timeControlStatus == .waitingToPlayAtSpecifiedRate, !item.isPlaybackLikelyToKeepUp {
            scheduleTerminalStallWatchdog(reason: "buffer-waiting")
        } else if player.rate > 0 || item.isPlaybackLikelyToKeepUp { cancelTerminalStallWatchdog() }
        maybeReleaseSeekProtectionIfReady(for: item, reason: "buffer")
    }
    private func maybeReleaseSeekProtectionIfReady(for item: AVPlayerItem? = nil, reason: String) {
        guard isSeekProtectionActive, !isPerformingSeek else { return }
        let resolvedItem = item ?? player.currentItem
        guard let resolvedItem, player.currentItem === resolvedItem else { return }
        if player.timeControlStatus == .playing {
            releaseSeekProtection(reason: reason)
            return }
        if resolvedItem.isPlaybackLikelyToKeepUp {
            releaseSeekProtection(reason: reason)
            return }
        guard let targetTime = seekProtectionTargetTime else { return }
        let coverage = seekProtectionBufferCoverage(for: resolvedItem, around: targetTime)
        guard coverage >= 0.62 else { return }
        releaseSeekProtection(reason: "\(reason)-coverage\(Int((coverage * 100).rounded()))")
    }
    private func seekProtectionBufferCoverage(for item: AVPlayerItem, around targetTime: TimeInterval) -> Double {
        PlayerPlaybackSnapshot(currentTime: nil, duration: nil, isPlaying: player.rate > 0, isSeekable: true,
            bufferedRanges: bufferedRanges(for: item)
        ).bufferedCoverageProgress(around: targetTime, preroll: 0.25, forward: 1.45)
    }
    private func updateLoadingProgress(for item: AVPlayerItem) {
        guard player.currentItem === item else { return }
        let bufferAhead = bufferAhead(for: item)
        let targetBuffer = max(item.preferredForwardBufferDuration, 1)
        let progress = min(max(bufferAhead / targetBuffer, item.isPlaybackBufferEmpty ? 0 : 0.12), 1)
        onLoadingProgressChange?(progress)
        syncProxyPlaybackTransferState(bufferAheadOverride: bufferAhead)
    }
    private func syncProxyPlaybackTransferState(bufferAheadOverride: TimeInterval? = nil) {
        guard let hlsBridge else { return }
        let ahead: TimeInterval
        if let bufferAheadOverride {
            ahead = bufferAheadOverride
        } else if let item = player.currentItem {
            ahead = bufferAhead(for: item)
        } else {
            ahead = 0
        }
        let effectiveRate = Double(max(currentRate, player.rate, 0.5))
        hlsBridge.updatePlaybackTransferState(
            bufferAheadSeconds: ahead, playbackRate: effectiveRate, isSeeking: isPerformingSeek)
    }
    private func bufferAhead(for item: AVPlayerItem) -> TimeInterval {
        guard player.currentItem === item else { return 0 }
        let currentSeconds = player.currentTime().seconds
        guard currentSeconds.isFinite, currentSeconds >= 0 else { return 0 }
        let ranges = item.loadedTimeRanges.map(\.timeRangeValue).compactMap {
            range -> (start: TimeInterval, end: TimeInterval)? in
            let start = range.start.seconds
            let end = range.end.seconds
            guard start.isFinite, end.isFinite, end > start else { return nil }
            return (start, end)
        }.sorted { lhs, rhs in
            if lhs.start == rhs.start { return lhs.end < rhs.end }
            return lhs.start < rhs.start
        }
        guard !ranges.isEmpty else { return 0 }
        let tolerance = Self.loadedRangeContinuityTolerance
        guard let containingIndex = ranges.firstIndex(where: { range in
                range.start - tolerance <= currentSeconds && currentSeconds <= range.end + tolerance
            }) else { return 0 }
        var bufferedEnd = max(ranges[containingIndex].end, currentSeconds)
        for range in ranges[(containingIndex + 1)...] {
            guard range.start <= bufferedEnd + tolerance else { break }
            bufferedEnd = max(bufferedEnd, range.end)
        }
        return max(bufferedEnd - currentSeconds, 0)
    }
    private func bufferedRanges(for item: AVPlayerItem) -> [PlayerBufferedRange] {
        item.loadedTimeRanges.map(\.timeRangeValue).compactMap { range -> PlayerBufferedRange? in
            let start = displayTime(fromPlayerTime: range.start.seconds)
            let end = displayTime(fromPlayerTime: range.end.seconds)
            guard start.isFinite, end.isFinite, end > start else { return nil }
            return PlayerBufferedRange(start: max(start, 0), end: max(end, 0))
        }
    }
    private func handleTimeControlStatus(_ status: AVPlayer.TimeControlStatus) {
        guard !isStopped, player.currentItem != nil else { return }
        switch status {
        case .paused: handlePausedTimeControlStatus(itemStatus: player.currentItem?.status)
        case .waitingToPlayAtSpecifiedRate: if wantsPlayback || isPerformingSeek {
                publishPlaybackState(.buffering)
                scheduleTerminalStallWatchdog(reason: "timeControl-waiting")
            }
        case .playing: guard player.rate > 0 else { return }
            hasObservedActivePlaybackForCurrentIntent = true
            cancelTerminalStallWatchdog()
            updatePlaybackIntent(true)
            publishPlaybackState(.playing)
            reportFirstFrameIfPossible()
            maybeReleaseSeekProtectionIfReady(reason: "playing")
        @unknown default: break
        }
    }
    private func handlePausedTimeControlStatus(itemStatus: AVPlayerItem.Status?) {
        if Self.shouldTreatExternalPauseAsPausedIntent(
            wantsPlayback: wantsPlayback, hasObservedActivePlayback: hasObservedActivePlaybackForCurrentIntent,
            isPerformingSeek: isPerformingSeek, isAwaitingAudioSessionActivation: isAwaitingAudioSessionActivation,
            isAudioSessionDeactivating: audioSession.isDeactivating, lastPlaybackState: lastPlaybackState,
            itemStatus: itemStatus) {
            hasObservedActivePlaybackForCurrentIntent = false
            cancelTerminalStallWatchdog()
            updatePlaybackIntent(false)
            publishPlaybackState(.paused)
            return }
        if isPerformingSeek || wantsPlayback {
            publishPlaybackState(.buffering)
        } else {
            cancelTerminalStallWatchdog()
            updatePlaybackIntent(false)
            publishPlaybackState(.paused)
        }
    }
    nonisolated static func shouldTreatExternalPauseAsPausedIntent(
        wantsPlayback: Bool, hasObservedActivePlayback: Bool, isPerformingSeek: Bool,
        isAwaitingAudioSessionActivation: Bool, isAudioSessionDeactivating: Bool,
        lastPlaybackState: PlayerEnginePlaybackState, itemStatus: AVPlayerItem.Status?) -> Bool {
        wantsPlayback && hasObservedActivePlayback && !isPerformingSeek && !isAwaitingAudioSessionActivation
            && !isAudioSessionDeactivating && lastPlaybackState != .ended && itemStatus == .readyToPlay
    }
    private func updatePlaybackIntent(_ wantsPlayback: Bool) {
        guard self.wantsPlayback != wantsPlayback else { return }
        self.wantsPlayback = wantsPlayback
        onPlaybackIntentChange?(wantsPlayback)
    }
    private func reportFirstFrameIfPossible(currentTime: TimeInterval? = nil) {
        guard !isStopped, let item = player.currentItem else { return }
        guard !didReportFirstFrame else { return }
        if source?.playbackContentMode == .audioOnly {
            guard item.status == .readyToPlay, player.rate > 0 || player.timeControlStatus == .playing else { return }
            didReportFirstFrame = true
            hlsBridge?.endStartupMediaHedge()
            cancelTerminalStallWatchdog()
            cancelFirstFrameWatchdog()
            removePeriodicTimeObserver()
            let resolvedTime = currentTime ?? displayTime(fromPlayerTime: player.currentTime().seconds)
            onFirstFrame?(resolvedTime.isFinite ? max(resolvedTime, 0) : 0)
            restoreSteadyStateBufferingAfterFirstFrame()
            return }
        let isBaseLayerReady = playerViewController?.isReadyForDisplay == true || playerLayer?.isReadyForDisplay == true
        // A layer can retain `isReadyForDisplay == true` across a long lock or an
        // item replacement even while it has no fresh drawable. Pair it with a
        // new video-output frame so first-frame and recovery state cannot expose
        // a black AVPlayerLayer prematurely.
        let hasFreshBaseVideoFrame =
            sampledRenderedVideoTime(cachesFrameImage: true, prefersAsyncFrameCache: true) != nil
        guard isBaseLayerReady && hasFreshBaseVideoFrame else { return }
        didReportFirstFrame = true
        hlsBridge?.endStartupMediaHedge()
        cancelTerminalStallWatchdog()
        cancelFirstFrameWatchdog()
        removePeriodicTimeObserver()
        if let currentItemCreatedAt, hlsBridge != nil {
            let requests = hlsBridge?.requestCountSnapshot() ?? (total: 0, manifests: 0)
            PlayerMetricsLog.logger.info(
                "[DASH-HLS] firstFrame elapsedMs=\(PlayerMetricsLog.elapsedMilliseconds(since: currentItemCreatedAt), format: .fixed(precision: 1), privacy: .public) localhostTotal=\(requests.total, privacy: .public) localhostManifests=\(requests.manifests, privacy: .public)"
            )
        }
        if asyncFirstFrameSeedTask == nil, lastVideoFrameImage == nil {
            scheduleRecoveryFrameCacheSeed()
        } else if asyncFirstFrameSeedTask == nil {
            didAttemptInitialRecoveryFrameSeed = true
            detachVideoOutputIfIdle(reason: "firstFrameReady")
        }
        let resolvedTime = currentTime ?? displayTime(fromPlayerTime: player.currentTime().seconds)
        onFirstFrame?(resolvedTime.isFinite ? max(resolvedTime, 0) : 0)
        restoreSteadyStateBufferingAfterFirstFrame()
    }
    private func scheduleRecoveryFrameCacheSeed() {
        guard lastVideoFrameImage == nil else {
            recoveryFrameCacheTask?.cancel()
            recoveryFrameCacheTask = nil
            didAttemptInitialRecoveryFrameSeed = true
            detachVideoOutputIfIdle(reason: "recoverySeedAlreadyCached")
            return }
        recoveryFrameCacheTask?.cancel()
        let generation = playbackGeneration
        let item = playerItem
        recoveryFrameCacheTask = Task { @MainActor [weak self, weak item] in
            // The output may not be readable in the same run loop as the layer's
            // first drawable. A few short retries provide a frame for lock-screen
            // recovery without continuously converting video frames to UIImage.
            for delay: UInt64 in [40_000_000, 140_000_000, 420_000_000, 900_000_000] {
                try? await Task.sleep(nanoseconds: delay)
                guard let self, !Task.isCancelled, self.isCurrentPlaybackGeneration(generation),
                    self.playerItem === item, self.player.currentItem === item else { return }
                if self.lastVideoFrameImage != nil {
                    self.recoveryFrameCacheTask = nil
                    self.didAttemptInitialRecoveryFrameSeed = true
                    self.detachVideoOutputIfIdle(reason: "recoverySeedCached")
                    return }
                _ = self.currentVideoFrameImage()
                if self.lastVideoFrameImage != nil {
                    self.recoveryFrameCacheTask = nil
                    self.didAttemptInitialRecoveryFrameSeed = true
                    self.detachVideoOutputIfIdle(reason: "recoverySeedCaptured")
                    return }
            }
            guard let self, self.isCurrentPlaybackGeneration(generation) else { return }
            self.recoveryFrameCacheTask = nil
            self.didAttemptInitialRecoveryFrameSeed = true
            self.detachVideoOutputIfIdle(reason: "recoverySeedExhausted")
        }
    }
    private func scheduleFirstFrameWatchdogIfNeeded(reason: String) {
        guard firstFrameWatchdogTask == nil, !didReportFirstFrame, wantsPlayback, source?.dynamicRange.isHDR == true,
            let item = player.currentItem, isCurrentPlayerItem(item) else { return }
        firstFrameWatchdogGeneration &+= 1
        let generation = playbackGeneration
        let watchdogGeneration = firstFrameWatchdogGeneration
        let startedAt = CACurrentMediaTime()
        firstFrameWatchdogTask = Task { @MainActor [weak self, weak item] in
            try? await Task.sleep(nanoseconds: Self.hdrFirstFrameTimeoutNanoseconds)
            guard let self else { return }
            defer { if self.firstFrameWatchdogGeneration == watchdogGeneration { self.firstFrameWatchdogTask = nil } }
            guard let item, !Task.isCancelled, !self.didReportFirstFrame, self.wantsPlayback,
                self.isCurrentPlaybackGeneration(generation), self.isCurrentPlayerItem(item),
                self.source?.dynamicRange.isHDR == true else { return }
            await self.handleHDRFirstFrameTimeout(item: item, reason: reason, startedAt: startedAt)
        }
    }
    private func cancelFirstFrameWatchdog() {
        firstFrameWatchdogGeneration &+= 1
        firstFrameWatchdogTask?.cancel()
        firstFrameWatchdogTask = nil
    }
    private func handleHDRFirstFrameTimeout(item: AVPlayerItem, reason: String, startedAt: CFTimeInterval) async {
        guard isCurrentPlayerItem(item), let source else { return }
        let elapsedMilliseconds = Int(PlayerMetricsLog.elapsedMilliseconds(since: startedAt).rounded())
        let dynamicRangeTitle = source.dynamicRange == .dolbyVision ? "杜比视界" : "HDR"
        let message = "\(dynamicRangeTitle) 首帧超时"
        lastPlaybackFailureReason = HLSBridgeFailureReason(
            layer: .avPlayerItem, category: .decoderFailed, statusCode: nil,
            urlHost: source.videoURL?.host?.lowercased(), rangeDescription: nil, underlyingDescription: message)
        PlayerMetricsLog.logger.error(
            "avPlayerHDRFirstFrameTimeout dynamicRange=\(source.dynamicRange.rawValue, privacy: .public) reason=\(reason, privacy: .public) elapsedMs=\(elapsedMilliseconds, privacy: .public) id=\(source.metricsID, privacy: .public)"
        )
        PlayerMetricsLog.record(.network, metricsID: source.metricsID, title: source.title, message:
                "hdrFirstFrameTimeout dynamicRange=\(source.dynamicRange.rawValue) reason=\(reason) elapsed=\(elapsedMilliseconds)ms status=\(item.status.rawValue) keepUp=\(item.isPlaybackLikelyToKeepUp) buffer=\(String(format: "%.2fs", bufferAhead(for: item)))"
        )
        if await recoverFromPlaybackFailureIfPossible(item: item, errorMessage: message, reason: "hdrFirstFrameTimeout")
        { return }
        publishPlaybackState(.failed(message))
    }
    private func restoreSteadyStateBufferingAfterFirstFrame() {
        didPromoteFromStandbyPrewarm = false
        guard isStartupFastStartActive else { return }
        isStartupFastStartActive = false
        // Live startup can play immediately. Once a frame is visible, AVPlayer
        // must retain playback intent and resume on its own if the buffer runs out.
        player.automaticallyWaitsToMinimizeStalling = true
        guard !isSeekProtectionActive, let item = player.currentItem, let source = self.source else { return }
        configureStartupBuffering(for: item, source: source)
        applyRateAwareBuffering()
        scheduleIdleVideoOutputDetach(afterNanoseconds: 1_350_000_000, reason: "seekRecoveryEnded")
        PlayerMetricsLog.record(.startupBreakdown, metricsID: source.metricsID, title: source.title, message:
                "bridge=steadyBuffer buffer=\(String(format: "%.2fs", item.preferredForwardBufferDuration)) waits=\(player.automaticallyWaitsToMinimizeStalling)"
        )
    }
    private func publishPlaybackState(_ state: PlayerEnginePlaybackState) {
        switch state {
        case .buffering, .playing: scheduleFirstFrameWatchdogIfNeeded(reason: "state")
        default: break
        }
        guard state != lastPlaybackState else { return }
        lastPlaybackState = state
        onPlaybackStateChange?(state)
    }
    private func resolvedDuration(durationHint: TimeInterval?) -> TimeInterval {
        let itemDuration = player.currentItem?.duration.seconds ?? 0
        if mediaTimeOffset > 0 {
            if let durationHint, durationHint > 0 { return durationHint }
            if let sourceDurationHint = source?.durationHint, sourceDurationHint > 0 { return sourceDurationHint }
            if itemDuration.isFinite, itemDuration > mediaTimeOffset { return itemDuration - mediaTimeOffset }
        }
        if itemDuration.isFinite, itemDuration > 0 { return itemDuration }
        return durationHint ?? source?.durationHint ?? 0
    }
    private func alignedInteractiveSeekTime(_ displayTime: TimeInterval) -> TimeInterval {
        guard displayTime.isFinite, displayTime > 0 else { return 0 }
        guard let alignedTime = hlsBridge?.alignedSeekTime(near: displayTime), alignedTime.isFinite, alignedTime >= 0
        else { return displayTime }
        return alignedTime
    }
    private func warmSeekTargetIfNeeded(_ displayTime: TimeInterval) {
        guard displayTime.isFinite, displayTime >= 0 else { return }
        guard let hlsBridge else { return }
        seekWarmupGeneration &+= 1
        let generation = seekWarmupGeneration
        let metricsID = source?.metricsID
        #if DEBUG
            let recoveryTraceID = debugRecoveryTraceID
            RecoveryTraceStore.shared.event(recoveryTraceID, "seekWarmStarted", fields: ["target": String(displayTime)])
        #endif
        seekWarmupTask?.cancel()
        seekWarmupTask = Task(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            #if DEBUG
                await hlsBridge.warmSeekTarget(
                    around: displayTime, metricsID: metricsID, recoveryTraceID: recoveryTraceID)
            #else
                await hlsBridge.warmSeekTarget(around: displayTime, metricsID: metricsID)
            #endif
            guard !Task.isCancelled, self.seekWarmupGeneration == generation else { return }
            self.seekWarmupTask = nil
        }
    }
    #if DEBUG
        func debugBeginRecoveryTrace(type: String, at: Double, fields: [String: String]) {
            guard !isStopped, player.currentItem != nil, source?.isLiveStream != true,
                source?.playbackContentMode != .audioOnly else { return }
            debugRecoveryEvent("superseded", fields: [:])
            debugRecoveryType = type
            debugRecoveryStartedAt = at
            debugRecoveryBaseline = displayTime(fromPlayerTime: player.currentTime().seconds)
            debugRecoveryTarget = nil
            debugRecoverySeekCompleted = false
            debugRecoveryPlayAt = nil
            debugRecoveryFrameObserved = false
            debugRecoveryUIRevealed = false
            debugRecoveryVideoObservation = RecoveryVideoObservation()
            debugRecoveryWorkTimings.removeAll(keepingCapacity: true)
            let environment = PlaybackEnvironment.current
            let flags = NetworkPathSnapshot.shared.recoveryDiagnosticsFlags
            var context = fields
            context["networkClass"] = String(describing: environment.networkClass)
            context["isConstrained"] = flags.map { String($0.isConstrained) } ?? "-"
            context["isExpensive"] = flags.map { String($0.isExpensive) } ?? "-"
            context["lowPowerMode"] = String(environment.isLowPowerModeEnabled)
            context["currentTime"] = String(debugRecoveryBaseline)
            context["frameObservation"] = "videoOutput+surfaceReady"
            if let item = player.currentItem {
                let coverage = RecoveryTraceDiagnostics.bufferCoverage(currentTime: player.currentTime().seconds,
                    ranges: item.loadedTimeRanges.map { value in
                        let range = value.timeRangeValue
                        return .init(start: range.start.seconds, duration: range.duration.seconds)
                    })
                context["bufferAheadAtResume"] = String(coverage.ahead)
                context["bufferCoveredAtResume"] = String(coverage.covered)
            }
            debugRecoveryTraceID = RecoveryTraceStore.shared.start(
                type: type, metricsID: source?.metricsID, at: at, fields: context)
            hlsBridge?.debugAttachRecovery(traceID: debugRecoveryTraceID, target: nil)
        }
        func debugRecoveryEvent(_ name: String, fields: [String: String] = [:]) {
            guard let id = debugRecoveryTraceID else { return }
            if debugRecoveryType == "userSeek", ["uiReveal", "sessionEnded", "superseded"].contains(name) {
                debugRecordRecoveryVideoObservationSummary(traceID: id, boundary: name)
            }
            RecoveryTraceStore.shared.event(id, name, fields: fields)
            if name == "uiReveal" { debugRecoveryUIRevealed = true }
            if name == "sessionEnded" || name == "superseded" || (name == "uiReveal" && debugRecoveryFrameObserved) {
                debugRecoveryFrameTask?.cancel()
                debugRecoveryFrameTask = nil
                hlsBridge?.debugDetachRecovery(traceID: id)
                debugRecoveryTraceID = nil
            }
        }
        private func debugObserveRecoveryStatus(_ status: AVPlayer.TimeControlStatus, reason: String?, at: Double) {
            guard let id = debugRecoveryTraceID, at >= debugRecoveryStartedAt else { return }
            let event = status == .playing ? "playing" : status == .waitingToPlayAtSpecifiedRate ? "waiting" : "paused"
            // Discard queued status callbacks from before the trace's playback command.
            if event == "playing", debugRecoveryPlayAt.map({ at < $0 }) ?? true { return }
            RecoveryTraceStore.shared.event(id, event, at: at, fields: ["reason": reason ?? "-"])
            RecoveryTraceStore.shared.event(id, "waitingReason", at: at, fields: ["reason": reason ?? "-"])
        }
        private func debugStartRecoveryFrameObservation() {
            guard let id = debugRecoveryTraceID, !debugRecoveryFrameObserved, debugRecoveryFrameTask == nil else {
                return }
            debugRecoveryFrameTask = Task { @MainActor [weak self] in
                // Short-lived DEBUG sampling uses the existing output; no image conversion or rendering changes.
                for _ in 0..<900 {
                    guard !Task.isCancelled, self?.debugPollRecoveryFrame(traceID: id) == true else { return }
                    try? await Task.sleep(nanoseconds: 16_666_667)
                }
                self?.debugRecoveryEvent("frameObservationTimeout", fields: [:])
                self?.debugRecoveryEvent("sessionEnded", fields: ["reason": "frameObservationTimeout"])
            }
        }
        private func debugObserveRecoveryVideoSample(_ frameTime: Double?, origin: RecoveryVideoObservation.Origin) {
            guard let id = debugRecoveryTraceID, debugRecoveryType == "userSeek", debugRecoverySeekCompleted,
                debugRecoveryPlayAt != nil else { return }
            let surfaceReady = playerViewController?.isReadyForDisplay == true || playerLayer?.isReadyForDisplay == true
            let qualifies = frameTime.map {
                    surfaceReady && RecoveryTraceDiagnostics.isRecoveryFrame(
                            type: debugRecoveryType, frameTime: $0, baseline: debugRecoveryBaseline,
                            target: debugRecoveryTarget, seekCompleted: true, playCalled: true)
                } ?? false
            let at = CACurrentMediaTime()
            if let event = debugRecoveryVideoObservation.observe(
                frameTime: frameTime, qualifies: qualifies, origin: origin, at: at) {
                let status = player.timeControlStatus
                let statusLabel =
                    status == .playing ? "playing" : status == .waitingToPlayAtSpecifiedRate ? "waiting" : "paused"
                RecoveryTraceStore.shared.event(id, event, at: at,
                    fields: ["origin": origin.rawValue, "frameTime": frameTime.map { String($0) } ?? "-",
                        "timeControlStatus": statusLabel,
                        "waitingReason": player.reasonForWaitingToPlay?.rawValue ?? "-", "targetWindowSeconds": "0.75",
                        "observation": "videoOutputTimestampNotDisplayPresentation", ])
            }
        }
        private func debugRecordRecoveryWork(_ prefix: String, startedAt: Double?) {
            guard debugRecoveryTraceID != nil, let startedAt else { return }
            debugRecoveryWorkTimings[prefix, default: RecoveryWorkTiming()].record(
                startedAt: startedAt, completedAt: CACurrentMediaTime())
        }
        private func debugRecordRecoveryVideoObservationSummary(traceID: String, boundary: String) {
            var fields = debugRecoveryVideoObservation.fields
            for prefix in ["snapshotCopy", "renderedTimeCopy", "frameImageCopy", "debugPollCopy", "frameImageConvert",
                "blackFrameCheck", "surfaceSnapshot", ] {
                fields.merge((debugRecoveryWorkTimings[prefix] ?? RecoveryWorkTiming()).fields(prefix: prefix)) {
                    _, new in new
                }
            }
            fields["workTimingScope"] = "activeRecoveryTraceExistingReads"
            fields["uiRevealMeaning"] = "seekStateClearedNotDisplayPresentation"
            fields["boundary"] = boundary
            RecoveryTraceStore.shared.event(traceID, "videoObservationSummary", fields: fields)
        }
        private func debugPollRecoveryFrame(traceID: String) -> Bool {
            guard debugRecoveryTraceID == traceID, !isStopped, !debugRecoveryFrameObserved, let output = videoOutput,
                player.currentItem === playerItem else { return false }
            let itemTime = output.itemTime(forHostTime: CACurrentMediaTime())
            guard output.hasNewPixelBuffer(forItemTime: itemTime) else {
                debugObserveRecoveryVideoSample(nil, origin: .debugPoll)
                return true
            }
            var displayTime = CMTime.invalid
            let copyStartedAt = CACurrentMediaTime()
            let hasPixelBuffer = output.copyPixelBuffer(forItemTime: itemTime, itemTimeForDisplay: &displayTime) != nil
            debugRecordRecoveryWork("debugPollCopy", startedAt: copyStartedAt)
            debugObserveRecoveryVideoSample(
                hasPixelBuffer && displayTime.isValid ? self.displayTime(fromPlayerTime: displayTime.seconds) : nil,
                origin: .debugPoll)
            guard hasPixelBuffer, displayTime.isValid, displayTime.seconds.isFinite else { return true }
            let frameTime = self.displayTime(fromPlayerTime: displayTime.seconds)
            guard playerViewController?.isReadyForDisplay == true || playerLayer?.isReadyForDisplay == true else {
                return true
            }
            guard RecoveryTraceDiagnostics.isRecoveryFrame(
                    type: debugRecoveryType, frameTime: frameTime, baseline: debugRecoveryBaseline,
                    target: debugRecoveryTarget, seekCompleted: debugRecoverySeekCompleted,
                    playCalled: debugRecoveryPlayAt != nil) else { return true }
            // A cached frame at the old playhead is not evidence of moving/target video.
            guard abs(frameTime - debugRecoveryBaseline) > 0.001 else { return true }
            debugRecoveryFrameObserved = true
            if debugRecoveryType == "manualResume" {
                debugRecordRecoveryVideoObservationSummary(traceID: traceID, boundary: "firstNewFrame")
            }
            RecoveryTraceStore.shared.event(
                traceID, debugRecoveryType == "manualResume" ? "firstNewFrame" : "firstTargetFrame",
                fields: ["frameTime": String(frameTime), "observation": "videoOutput+surfaceReady"])
            debugRecoveryFrameTask = nil
            if debugRecoveryType == "manualResume" || debugRecoveryUIRevealed {
                if debugRecoveryType == "userSeek", debugRecoveryUIRevealed {
                    debugRecordRecoveryVideoObservationSummary(traceID: traceID, boundary: "firstFrameAfterUI")
                }
                hlsBridge?.debugDetachRecovery(traceID: traceID)
                debugRecoveryTraceID = nil
            }
            return false
        }
    #endif
    private func playerTime(fromDisplayTime time: TimeInterval) -> TimeInterval {
        guard mediaTimeOffset > 0 else { return time }
        return max(time, 0) + mediaTimeOffset
    }
    private func displayTime(fromPlayerTime time: TimeInterval) -> TimeInterval {
        guard time.isFinite, time >= 0 else { return time }
        guard mediaTimeOffset > 0 else { return time }
        return max(time - mediaTimeOffset, 0)
    }
    private static func makePreparedItem(
        url: URL, options: [String: Any]? = nil, bridge: LocalHLSBridge? = nil,
        liveProxy: LiveHLSLocalPrefetchProxy? = nil, isDirectLiveHLS: Bool = false,
        source: PlayerStreamSource, traceAsset: String, traceTrack: String, appliesDolbyVision: Bool
    ) -> PreparedPlayerItem {
        let asset = AVURLAsset(url: url, options: options)
        let item = AVPlayerItem(asset: asset)
        #if DEBUG
            PlayerMetricsLog.recordStartupTraceEvent(metricsID: source.metricsID, event: "playerItemCreated",
                fields: ["asset": traceAsset, "track": traceTrack])
        #endif
        if appliesDolbyVision { applyDolbyVisionMetadataPolicy(to: item, source: source) }
        item.preferredForwardBufferDuration =
            isDirectLiveHLS ? 0.5 : PlaybackEnvironment.current.startupForwardBufferDuration
        return PreparedPlayerItem(
            item: item, bridge: bridge, liveProxy: liveProxy, assets: [asset], isDirectLiveHLS: isDirectLiveHLS)
    }
    private static func makeDirectOrProxiedLiveItem(
        url: URL, headers: [String: String], source: PlayerStreamSource, traceTrack: String, appliesDolbyVision: Bool
    ) async -> PreparedPlayerItem {
        let isDirectLiveHLS = source.durationHint == nil
            && (url.isLikelyHLSManifest || (source.isLiveStream && source.isLiveHLS))
        if isDirectLiveHLS,
            LiveHLSLocalPrefetchPolicy.shouldUsePrefetchProxy(
                url: url, isLiveStream: source.isLiveStream, isLiveHLS: source.isLiveHLS,
                formatName: source.liveHLSFormat, environment: .current)
        {
            do {
                let proxy = try LiveHLSLocalPrefetchProxy(
                    primaryURL: url, fallbackURLs: source.liveFallbackURLs, headers: headers,
                    metricsID: source.metricsID, warmStartup: source.liveWarmStartup)
                let localPlaylistURL = try await proxy.start()
                PlayerMetricsLog.logger.info(
                    "[LiveHLSProxy] started id=\(source.metricsID, privacy: .public) host=\(url.host ?? "-", privacy: .public) fallbacks=\(source.liveFallbackURLs.count, privacy: .public)"
                )
                return makePreparedItem(
                    url: localPlaylistURL, options: nil, liveProxy: proxy, isDirectLiveHLS: true, source: source,
                    traceAsset: "liveHLSProxy", traceTrack: traceTrack, appliesDolbyVision: appliesDolbyVision)
            } catch {
                PlayerMetricsLog.logger.error(
                    "[LiveHLSProxy] fallbackDirect id=\(source.metricsID, privacy: .public) error=\(error.localizedDescription, privacy: .public)"
                )
            }
        }
        let directOptions: [String: Any]? = headers.isEmpty ? nil : ["AVURLAssetHTTPHeaderFieldsKey": headers]
        return makePreparedItem(
            url: url, options: directOptions, isDirectLiveHLS: isDirectLiveHLS, source: source,
            traceAsset: isDirectLiveHLS ? "directLiveHLS" : "direct", traceTrack: traceTrack,
            appliesDolbyVision: appliesDolbyVision)
    }
    private static func makePlayerItem(source: PlayerStreamSource, onRemoteFailure: HLSRemoteFailureHandler? = nil)
        async throws -> PreparedPlayerItem {
        try enforceHardwareDecodingCompatibility(for: source)
        let headers = source.httpHeaders
        if source.playbackContentMode == .audioOnly {
            guard let audioURL = source.audioURL else { throw BiliHLSManifestBuilderError.missingAudioURL }
            if source.audioStream?.segmentBase?.indexByteRange != nil {
                let manifest = try await BiliHLSManifestBuilder.make(
                    source: source, shouldValidateHardwareDecoding: true, includesAlternateVideoRenditions: false,
                    onRemoteFailure: onRemoteFailure)
                return makePreparedItem(
                    url: manifest.masterPlaylistURL, bridge: manifest.bridge, source: source, traceAsset: "localHLS",
                    traceTrack: "audio", appliesDolbyVision: false)
            }
            return await makeDirectOrProxiedLiveItem(
                url: audioURL, headers: headers, source: source, traceTrack: "audio", appliesDolbyVision: false)
        }
        guard let videoURL = source.videoURL else { throw PlayerEngineError.missingVideoURL }
        if source.audioURL != nil {
            guard let videoStream = source.videoStream, let audioStream = source.audioStream,
                videoStream.segmentBase?.indexByteRange != nil, audioStream.segmentBase?.indexByteRange != nil
            else { throw PlayerEngineError.unsupportedMedia }
            do {
                let manifest = try await BiliHLSManifestBuilder.make(
                    source: source, shouldValidateHardwareDecoding: true, onRemoteFailure: onRemoteFailure)
                guard let bridge = manifest.bridge else { throw PlayerEngineError.unsupportedMedia }
                return makePreparedItem(
                    url: manifest.masterPlaylistURL, bridge: bridge, source: source, traceAsset: "localHLS",
                    traceTrack: "audioVideo", appliesDolbyVision: true)
            } catch {
                PlayerMetricsLog.logger.error(
                    "avPlayerLocalHLSBridgeRejected reason=\(error.localizedDescription, privacy: .public)")
                throw error
            }
        }
        return await makeDirectOrProxiedLiveItem(
            url: videoURL, headers: headers, source: source, traceTrack: "video", appliesDolbyVision: true)
    }
    private nonisolated static func applyDolbyVisionMetadataPolicy(to item: AVPlayerItem, source: PlayerStreamSource) {
        guard source.dynamicRange == .dolbyVision else { return }
        if #available(iOS 14.1, *) { item.appliesPerFrameHDRDisplayMetadata = false }
    }
    private nonisolated static func enforceHardwareDecodingCompatibility(for source: PlayerStreamSource) throws {
        if source.playbackContentMode == .video {
            if let videoStream = source.videoStream {
                guard videoStream.isHardwareDecodingCompatibleVideo else {
                    PlayerMetricsLog.logger.error(
                        "hardwareDecodeRejected media=video codec=\(videoStream.codecs ?? "-", privacy: .public) codecid=\(videoStream.codecid ?? -1, privacy: .public)"
                    )
                    throw PlayerEngineError.unsupportedMedia
                }
            } else if source.audioURL != nil {
                PlayerMetricsLog.logger.error("hardwareDecodeRejected media=video codec=missing")
                throw PlayerEngineError.unsupportedMedia
            }
        }
        if let audioStream = source.audioStream, !audioStream.isHardwareDecodingCompatibleAudio {
            PlayerMetricsLog.logger.error(
                "hardwareDecodeRejected media=audio codec=\(audioStream.codecs ?? "-", privacy: .public) codecid=\(audioStream.codecid ?? -1, privacy: .public)"
            )
            throw PlayerEngineError.unsupportedMedia
        }
    }
}

private struct PreparedPlayerItem {
    let item: AVPlayerItem
    let bridge: LocalHLSBridge?
    var liveProxy: LiveHLSLocalPrefetchProxy? = nil
    let assets: [AVAsset]
    let isDirectLiveHLS: Bool
    let createdAt: CFTimeInterval = CACurrentMediaTime()
}

extension URL {
    fileprivate var isLikelyHLSManifest: Bool {
        pathExtension.localizedCaseInsensitiveCompare("m3u8") == .orderedSame
            || absoluteString.range(of: ".m3u8", options: .caseInsensitive) != nil
    }
}

nonisolated enum LocalHLSSessionPathRouter {
    static func baseURL(port: UInt16, sessionID: String) -> URL? {
        URL(string: "http://127.0.0.1:\(port)/s/\(sessionID)")
    }

    static func split(path: String) -> (sessionID: String, relativePath: String)? {
        guard path.hasPrefix("/s/") else { return nil }
        let remainder = path.dropFirst(3)
        guard let slashIndex = remainder.firstIndex(of: "/") else { return nil }
        let sessionID = String(remainder[..<slashIndex])
        guard !sessionID.isEmpty else { return nil }
        let relativePath = String(remainder[slashIndex...])
        return (sessionID, relativePath)
    }
}

nonisolated enum HLSStartupFirstSegmentPrefetchPolicy {
    struct Target: Equatable, Sendable {
        let urls: [URL]
        let range: HTTPByteRange
        let isVideo: Bool
    }

    static func fetchStrategy(
        sourceURLCount: Int, environment: PlaybackEnvironment = .current
    ) -> HLSByteRangeFetchStrategy {
        (sourceURLCount > 1 && !environment.shouldPreferConservativePlayback) ? .fastFallback : .sequential
    }

    static func maxPrefetchBytes(isVideo: Bool, environment: PlaybackEnvironment = .current) -> Int64 {
        if isVideo {
            return 512 * 1024
        }
        return environment.shouldPreferConservativePlayback ? 256 * 1024 : 512 * 1024
    }

    static func shouldPrefetchFirstSegment(
        range: HTTPByteRange, isVideo: Bool, environment: PlaybackEnvironment = .current
    ) -> Bool {
        range.length > 0 && range.length <= maxPrefetchBytes(isVideo: isVideo, environment: environment)
    }

    static func targets(for plan: HLSBridgeRoutePlan, environment: PlaybackEnvironment = .current) -> [Target] {
        var result: [Target] = []
        if let firstAudio = plan.audioRendition.references.first,
            shouldPrefetchFirstSegment(range: firstAudio.range, isVideo: false, environment: environment)
        {
            let urls = ([plan.audioRendition.sourceURL] + plan.audioRendition.fallbackSourceURLs).removingDuplicates()
            if !urls.isEmpty {
                result.append(Target(urls: urls, range: firstAudio.range, isVideo: false))
            }
        }
        if let primaryVideo = plan.videoRenditions.first,
            let firstVideo = primaryVideo.references.first,
            shouldPrefetchFirstSegment(range: firstVideo.range, isVideo: true, environment: environment)
        {
            let urls = ([primaryVideo.sourceURL] + primaryVideo.fallbackSourceURLs).removingDuplicates()
            if !urls.isEmpty {
                result.append(Target(urls: urls, range: firstVideo.range, isVideo: true))
            }
        }
        return result
    }
}

struct LocalHLSBridge: Sendable {
    let masterPlaylistURL: URL
    let mediaTimeOffset, videoClockDelay: TimeInterval
    let videoVariantCount: Int
    let videoVariantQualities: [Int]
    let videoVariantDetails: [String]
    let routePlanCacheState, serverCacheState: String
    private let seekPlanner: HLSBridgeSeekPlanner?
    private let server: LocalHLSProxyServer
    private let startupPrefetchTask: Task<Void, Never>?
    #if DEBUG
        nonisolated func debugAttachRecovery(traceID: String?, target: Double?) {
            guard let traceID else { return }
            var targets: [RecoveryRangeScope.Identity] = []
            if let target, let seekPlanner {
                for (track, map) in [("video", seekPlanner.video), ("audio", Optional(seekPlanner.audio))] {
                    if let map, let url = map.sourceURLs.first,
                        let range = map.warmRanges(around: target).dropFirst().first
                    { targets.append(RecoveryRangeScope.identity(url: url, track: track, range: range)) }
                }
            }
            server.recoveryScope.attach(traceID: traceID, targets: targets)
        }
        nonisolated func debugDetachRecovery(traceID: String?) { server.recoveryScope.detach(traceID: traceID) }
    #endif
    nonisolated func updateMetricsID(_ metricsID: String?) { server.updateMetricsID(metricsID) }
    nonisolated func updateRemoteFailureHandler(_ handler: HLSRemoteFailureHandler?) {
        server.updateRemoteFailureHandler(handler)
    }
    nonisolated func updateHeaders(_ headers: [String: String]) { server.updateHeaders(headers) }
    nonisolated func recentRemoteFailureReason() -> HLSBridgeFailureReason? { server.recentRemoteFailureReason() }
    nonisolated func requestCountSnapshot() -> (total: Int, manifests: Int) { server.requestCountSnapshot() }
    nonisolated func endStartupMediaHedge() { server.endStartupMediaHedge() }
    nonisolated func updatePlaybackTransferState(bufferAheadSeconds: Double, playbackRate: Double, isSeeking: Bool) {
        server.updatePlaybackTransferState(
            bufferAheadSeconds: bufferAheadSeconds, playbackRate: playbackRate, isSeeking: isSeeking)
    }
    nonisolated func remoteDownloadSnapshot() -> (bytes: Int, active: Int, peak: Int) {
        let snapshot = server.downloadStats.snapshot()
        return (snapshot.bytes, snapshot.active, snapshot.peak)
    }
    nonisolated func withCacheDiagnostics(routePlanState: String, serverState: String) -> LocalHLSBridge {
        LocalHLSBridge(
            masterPlaylistURL: masterPlaylistURL, mediaTimeOffset: mediaTimeOffset, videoClockDelay: videoClockDelay,
            videoVariantCount: videoVariantCount, videoVariantQualities: videoVariantQualities,
            videoVariantDetails: videoVariantDetails, routePlanCacheState: routePlanState,
            serverCacheState: serverState, seekPlanner: seekPlanner, server: server,
            startupPrefetchTask: startupPrefetchTask)
    }
    nonisolated func stop() {
        startupPrefetchTask?.cancel()
        server.stop()
    }
    nonisolated func alignedSeekTime(near playbackTime: TimeInterval) -> TimeInterval? {
        seekPlanner?.alignedSeekTime(near: playbackTime)
    }
    nonisolated func warmSeekTarget(
        around playbackTime: TimeInterval, metricsID: String?, recoveryTraceID: String? = nil) async {
        guard let seekPlanner else { return }
        #if DEBUG
            await seekPlanner.warm(around: playbackTime, metricsID: metricsID, recoveryScope: server.recoveryScope,
                recoveryTraceID: recoveryTraceID)
        #else
            await seekPlanner.warm(around: playbackTime, metricsID: metricsID)
        #endif
    }
    nonisolated static func prewarmSharedProxyListener() {
        LocalHLSSharedListenerHub.shared.prewarm()
    }
    nonisolated static func handleAppDidEnterBackground() {
        LocalHLSSharedListenerHub.shared.handleAppDidEnterBackground()
        Task(priority: .utility) {
            await LocalHLSBridgeInstanceCache.shared.removeAll()
        }
    }
    nonisolated static func handleAppWillEnterForeground() {
        LocalHLSSharedListenerHub.shared.handleAppWillEnterForeground()
        Task(priority: .utility) {
            await LocalHLSBridgeInstanceCache.shared.removeAll()
        }
    }
    nonisolated static func markSharedProxyNeedsLivenessProbe() {
        LocalHLSSharedListenerHub.shared.markNeedsLivenessProbe()
    }
    nonisolated static func resetSharedProxyListener(reason: String) async {
        await LocalHLSSharedListenerHub.shared.resetListenerAndWait(reason: reason)
        await LocalHLSBridgeInstanceCache.shared.removeAll()
    }
    nonisolated static func isLoopbackPortAcceptingConnections(_ port: UInt16) -> Bool {
        LocalHLSSharedListenerHub.isLoopbackPortAcceptingConnections(port)
    }
    nonisolated static func sharedProxyListenerSnapshot() -> (port: UInt16?, sessionCount: Int, needsProbe: Bool) {
        LocalHLSSharedListenerHub.shared.debugSnapshot()
    }
    nonisolated static func ensureSharedProxyListeningPort() async throws -> UInt16 {
        try await LocalHLSSharedListenerHub.shared.ensureListeningPort()
    }
    nonisolated static func preconnectPreferredMediaHosts(force: Bool = false) async {
        let origins = await HLSSourcePreferenceCache.shared.topPreferredHostOrigins(limit: 2)
        guard !origins.isEmpty else { return }
        let lease = BiliPlaybackNetworkSessionPool.shared.playbackDataSessionLease()
        _ = await BiliNetworkPreconnectCoordinator.shared.preconnect(
            urls: origins, using: lease.session, assumesHTTP3: true, force: force)
    }
    nonisolated static func make(
        videoTrack: HLSBridgeTrack, audioTrack: HLSBridgeTrack, durationHint: TimeInterval?, headers: [String: String],
        metricsID: String? = nil, onRemoteFailure: HLSRemoteFailureHandler? = nil, storesBridgeForReuse: Bool = false
    ) async throws -> LocalHLSBridge {
        try await make(videoTracks: [videoTrack], audioTrack: audioTrack, durationHint: durationHint, headers: headers,
            metricsID: metricsID, onRemoteFailure: onRemoteFailure, storesBridgeForReuse: storesBridgeForReuse)
    }
    nonisolated static func make(videoTracks: [HLSBridgeTrack], audioTrack: HLSBridgeTrack, durationHint: TimeInterval?,
        headers: [String: String], metricsID: String? = nil, onRemoteFailure: HLSRemoteFailureHandler? = nil,
        storesBridgeForReuse: Bool = false) async throws -> LocalHLSBridge {
        guard let primaryVideoTrack = videoTracks.first else { throw PlayerEngineError.missingVideoURL }
        let start = CACurrentMediaTime()
        PlayerMetricsLog.logger.info(
            "hlsBridgeMakeStart videoQ=\(primaryVideoTrack.stream?.id ?? -1, privacy: .public) videoVariants=\(videoTracks.count, privacy: .public) audioBandwidth=\(audioTrack.stream?.bandwidth ?? 0, privacy: .public)"
        )
        await recordManifestStage(metricsID: metricsID, "plannedVideo=\(qualitySummary(for: videoTracks))")
        #if DEBUG
            await recordManifestStage(metricsID: metricsID, "manifestBuildStart")
        #endif
        let (plan, planState) = try await routePlan(
            videoTracks: videoTracks, audioTrack: audioTrack, durationHint: durationHint, headers: headers,
            metricsID: metricsID)
        #if DEBUG
            await recordManifestStage(metricsID: metricsID, "routePlanReady state=\(planState)")
        #endif
        let cacheKey = bridgeCacheKey(videoTracks: videoTracks, audioTrack: audioTrack, headers: headers)
        let bridgeResult: (bridge: LocalHLSBridge, state: LocalHLSBridgeInstanceCache.State)
        if let cacheKey {
            bridgeResult = try await LocalHLSBridgeInstanceCache.shared.cachedOrBuild(
                for: cacheKey, storesForReuse: storesBridgeForReuse
            ) { try await build(from: plan, headers: headers, metricsID: metricsID, onRemoteFailure: onRemoteFailure) }
        } else {
            bridgeResult = (
                try await build(from: plan, headers: headers, metricsID: metricsID, onRemoteFailure: onRemoteFailure),
                .miss)
        }
        let bridge = bridgeResult.bridge.withCacheDiagnostics(
            routePlanState: planState, serverState: bridgeResult.state.rawValue)
        bridge.updateMetricsID(metricsID)
        bridge.updateHeaders(headers)
        bridge.updateRemoteFailureHandler(onRemoteFailure)
        let elapsedMilliseconds = PlayerMetricsLog.elapsedMilliseconds(since: start)
        #if DEBUG
            await recordManifestStage(
                metricsID: metricsID, "bridgeRoutesReady routePlan=\(planState) server=\(bridgeResult.state.rawValue)")
        #endif
        PlayerMetricsLog.logger.info(
            "hlsBridgeMakeReady routePlan=\(planState, privacy: .public) server=\(bridgeResult.state.rawValue, privacy: .public) elapsedMs=\(elapsedMilliseconds, format: .fixed(precision: 1), privacy: .public)"
        )
        #if DEBUG
            await recordManifestStage(metricsID: metricsID,
                "manifestBuildComplete bridge=\(planState) server=\(bridgeResult.state.rawValue) total=\(formatMilliseconds(elapsedMilliseconds))"
            )
        #endif
        return bridge
    }
    @discardableResult nonisolated static func prebuildBridge(
        videoTracks: [HLSBridgeTrack], audioTrack: HLSBridgeTrack, durationHint: TimeInterval?,
        headers: [String: String], metricsID: String? = nil, waitsForDemuxWarmup _: Bool = true) async -> Bool {
        do {
            _ = try await make(
                videoTracks: videoTracks, audioTrack: audioTrack, durationHint: durationHint, headers: headers,
                metricsID: metricsID, storesBridgeForReuse: true)
            return true
        } catch {
            PlayerMetricsLog.logger.info(
                "hlsBridgePrebuildFailed error=\(error.localizedDescription, privacy: .public)")
            return false
        }
    }
    nonisolated static func makeAudioOnly(
        audioTrack: HLSBridgeTrack, durationHint: TimeInterval?, headers: [String: String], metricsID: String? = nil,
        onRemoteFailure: HLSRemoteFailureHandler? = nil) async throws -> LocalHLSBridge {
        let start = CACurrentMediaTime()
        let rendition = try await makeRendition(
            for: audioTrack, durationHint: durationHint, headers: headers, metricsID: metricsID)
        let server = try LocalHLSProxyServer.make(
            headers: headers, metricsID: metricsID, onRemoteFailure: onRemoteFailure)
        let renderedPlaylists = try await server.start { baseURL in
            renderAudioOnlyPlaylists(rendition: rendition, baseURL: baseURL)
        }
        let elapsedMilliseconds = PlayerMetricsLog.elapsedMilliseconds(since: start)
        PlayerMetricsLog.logger.info(
            "audioOnlyHLSReady elapsedMs=\(elapsedMilliseconds, format: .fixed(precision: 1), privacy: .public) routes=\(renderedPlaylists.routes.count, privacy: .public) codec=\(rendition.codec, privacy: .public)"
        )
        await recordManifestStage(metricsID: metricsID,
            "audioOnly=ready \(formatMilliseconds(elapsedMilliseconds)) refs=\(rendition.references.count)")
        return LocalHLSBridge(
            masterPlaylistURL: renderedPlaylists.masterPlaylistURL, mediaTimeOffset: 0, videoClockDelay: 0,
            videoVariantCount: 0, videoVariantQualities: [], videoVariantDetails: [], routePlanCacheState: "audioOnly",
            serverCacheState: "miss", seekPlanner: HLSBridgeSeekPlanner(
                video: nil, audio: rendition.seekMap(includeExtraSegment: false), headers: headers), server: server,
            startupPrefetchTask: nil)
    }
    @discardableResult nonisolated static func prebuildRoutePlan(
        videoTrack: HLSBridgeTrack, audioTrack: HLSBridgeTrack, durationHint: TimeInterval?, headers: [String: String],
        metricsID: String? = nil, priority: TaskPriority = .utility) async -> Bool {
        await prebuildRoutePlan(
            videoTracks: [videoTrack], audioTrack: audioTrack, durationHint: durationHint, headers: headers,
            metricsID: metricsID, priority: priority)
    }
    @discardableResult nonisolated static func prebuildRoutePlan(
        videoTracks: [HLSBridgeTrack], audioTrack: HLSBridgeTrack, durationHint: TimeInterval?,
        headers: [String: String], metricsID: String? = nil, priority: TaskPriority = .utility) async -> Bool {
        guard let primaryVideoTrack = videoTracks.first else { return false }
        guard let cacheKey = bridgeCacheKey(videoTracks: videoTracks, audioTrack: audioTrack, headers: headers) else {
            return false
        }
        LocalHLSSharedListenerHub.shared.prewarm()
        let start = CACurrentMediaTime()
        do {
            let state = try await HLSBridgeRoutePlanCache.shared.prebuild(for: cacheKey, priority: priority) {
                try await makeRoutePlan(
                    videoTracks: videoTracks, audioTrack: audioTrack, durationHint: durationHint, headers: headers,
                    metricsID: metricsID)
            }
            let elapsedMilliseconds = PlayerMetricsLog.elapsedMilliseconds(since: start)
            PlayerMetricsLog.logger.info(
                "hlsBridgeRoutePlanPrebuild state=\(state.rawValue, privacy: .public) videoQ=\(primaryVideoTrack.stream?.id ?? -1, privacy: .public) elapsedMs=\(elapsedMilliseconds, format: .fixed(precision: 1), privacy: .public)"
            )
            await recordManifestStage(
                metricsID: metricsID, "routePrebuild=\(state.rawValue) \(formatMilliseconds(elapsedMilliseconds))")
            return state != .skippedPending
        } catch {
            PlayerMetricsLog.logger.info(
                "hlsBridgeRoutePlanPrebuildFailed videoQ=\(primaryVideoTrack.stream?.id ?? -1, privacy: .public) error=\(error.localizedDescription, privacy: .public)"
            )
            return false
        }
    }
    private nonisolated static func routePlan(
        videoTracks: [HLSBridgeTrack], audioTrack: HLSBridgeTrack, durationHint: TimeInterval?,
        headers: [String: String], metricsID: String?) async throws -> (HLSBridgeRoutePlan, String) {
        guard let cacheKey = bridgeCacheKey(videoTracks: videoTracks, audioTrack: audioTrack, headers: headers) else {
            let plan = try await makeRoutePlan(
                videoTracks: videoTracks, audioTrack: audioTrack, durationHint: durationHint, headers: headers,
                metricsID: metricsID)
            return (plan, "uncached")
        }
        let result = try await HLSBridgeRoutePlanCache.shared.cachedOrBuild(for: cacheKey) {
            try await makeRoutePlan(
                videoTracks: videoTracks, audioTrack: audioTrack, durationHint: durationHint, headers: headers,
                metricsID: metricsID)
        }
        return (result.plan.rebindingSources(videoTracks: videoTracks, audioTrack: audioTrack), result.state.rawValue)
    }
    private nonisolated static func makeRoutePlan(
        videoTracks: [HLSBridgeTrack], audioTrack: HLSBridgeTrack, durationHint: TimeInterval?,
        headers: [String: String], metricsID: String?) async throws -> HLSBridgeRoutePlan {
        guard !videoTracks.isEmpty else { throw PlayerEngineError.missingVideoURL }
        let start = CACurrentMediaTime()
        PlayerMetricsLog.logger.info(
            "hlsBridgeRoutePlanBuildStart videoVariants=\(videoTracks.count, privacy: .public)")
        async let audioRenditionTask = makeRendition(
            for: audioTrack, durationHint: durationHint, headers: headers, metricsID: metricsID)
        let videoRenditions = try await makeVideoRenditions(
            for: videoTracks, durationHint: durationHint, headers: headers, metricsID: metricsID)
        let audioRendition = try await audioRenditionTask
        let renditionMilliseconds = PlayerMetricsLog.elapsedMilliseconds(since: start)
        PlayerMetricsLog.logger.info(
            "hlsBridgeRenditionsReady elapsedMs=\(renditionMilliseconds, format: .fixed(precision: 1), privacy: .public) videoVariants=\(videoRenditions.count, privacy: .public) videoRefs=\(videoRenditions.first?.references.count ?? 0, privacy: .public) audioRefs=\(audioRendition.references.count, privacy: .public)"
        )
        await recordManifestStage(metricsID: metricsID,
            "renditions=\(formatMilliseconds(renditionMilliseconds)) video=\(qualitySummary(for: videoRenditions)) videoRefs=\(videoRenditions.first?.references.count ?? 0) audioRefs=\(audioRendition.references.count)"
        )
        return HLSBridgeRoutePlan(videoRenditions: videoRenditions, audioRendition: audioRendition,
            masterPlaylistVersion: masterPlaylistVersion(for: videoRenditions))
    }
    private nonisolated static func makeVideoRenditions(
        for tracks: [HLSBridgeTrack], durationHint: TimeInterval?, headers: [String: String], metricsID: String?
    ) async throws -> [HLSRendition] {
        guard let primaryTrack = tracks.first else { return [] }
        let primaryRendition = try await makeRendition(
            for: primaryTrack, durationHint: durationHint, headers: headers, metricsID: metricsID)
        let alternateTracks = Array(tracks.dropFirst())
        guard !alternateTracks.isEmpty else { return [primaryRendition] }
        let waitBudget = optionalVideoRenditionPostPrimaryWaitNanoseconds
        guard waitBudget > 0 else {
            await recordManifestStage(metricsID: metricsID, "alternateVideo=deferred")
            return [primaryRendition]
        }
        let alternateTask = Task(priority: .utility) {
            await makeOptionalVideoRenditions(
                for: alternateTracks, durationHint: durationHint, headers: headers, metricsID: metricsID)
        }
        defer { alternateTask.cancel() }
        let alternateRenditions = await optionalVideoRenditions(from: alternateTask, waitBudget: waitBudget)
        return [primaryRendition] + alternateRenditions
    }
    private nonisolated static func optionalVideoRenditions(from task: Task<[HLSRendition], Never>, waitBudget: UInt64)
        async -> [HLSRendition] {
        guard waitBudget > 0 else { return [] }
        let timeoutTask = Task(priority: .utility) { () -> [HLSRendition] in
            try? await Task.sleep(nanoseconds: waitBudget)
            return []
        }
        defer { timeoutTask.cancel() }
        return await withTaskGroup(of: [HLSRendition].self, returning: [HLSRendition].self) { group in
            group.addTask { await task.value }
            group.addTask { await timeoutTask.value }
            let renditions = await group.next() ?? []
            group.cancelAll()
            return renditions
        }
    }
    nonisolated static func prewarmSharedProxyListenerForTesting() async throws {
        _ = try await LocalHLSSharedListenerHub.shared.ensureListeningPort()
    }
    nonisolated static func makeSynchronouslyIfCached(
        videoTracks: [HLSBridgeTrack], audioTrack: HLSBridgeTrack, headers: [String: String],
        metricsID: String? = nil, onRemoteFailure: HLSRemoteFailureHandler? = nil
    ) -> LocalHLSBridge? {
        guard let primaryTrack = videoTracks.first else { return nil }
        let resolvedPlan: HLSBridgeRoutePlan? = {
            if let cacheKey = bridgeCacheKey(videoTracks: videoTracks, audioTrack: audioTrack, headers: headers),
                let hit = HLSBridgeRoutePlanCache.shared.peek(for: cacheKey)
            {
                return hit
            }
            if videoTracks.count > 1,
                let primaryKey = bridgeCacheKey(videoTracks: [primaryTrack], audioTrack: audioTrack, headers: headers)
            {
                return HLSBridgeRoutePlanCache.shared.peek(for: primaryKey)
            }
            return nil
        }()
        guard let rawPlan = resolvedPlan else { return nil }
        let plan = rawPlan.rebindingSources(videoTracks: videoTracks, audioTrack: audioTrack)
        guard let videoRendition = plan.videoRenditions.first,
            let server = try? LocalHLSProxyServer.make(
                headers: headers, metricsID: metricsID, onRemoteFailure: onRemoteFailure),
            let renderedPlaylists = server.startSynchronouslyIfReady(renderPlaylists: { baseURL in
                renderPlaylists(from: plan, baseURL: baseURL)
            })
        else { return nil }
        let videoRenditions = plan.videoRenditions
        let audioRendition = plan.audioRendition
        let startupPrefetchTask = startFirstSegmentSpeculativePrefetch(for: plan, headers: headers, metricsID: metricsID)
        Task.detached(priority: .userInitiated) {
            await startStreamingFirstSegmentSpeculativePrefetch(
                for: plan, server: server, headers: headers, metricsID: metricsID)
        }
        return LocalHLSBridge(
            masterPlaylistURL: renderedPlaylists.masterPlaylistURL, mediaTimeOffset: 0, videoClockDelay: 0,
            videoVariantCount: videoRenditions.count, videoVariantQualities: videoRenditions.compactMap(\.quality),
            videoVariantDetails: videoRenditions.map(\.diagnosticSummary), routePlanCacheState: "syncHit",
            serverCacheState: "syncReady",
            seekPlanner: HLSBridgeSeekPlanner(
                video: videoRendition.seekMap(includeExtraSegment: true),
                audio: audioRendition.seekMap(includeExtraSegment: false), headers: headers),
            server: server, startupPrefetchTask: startupPrefetchTask)
    }
    private nonisolated static func build(from plan: HLSBridgeRoutePlan, headers: [String: String], metricsID: String?,
        onRemoteFailure: HLSRemoteFailureHandler?) async throws -> LocalHLSBridge {
        guard let videoRendition = plan.videoRenditions.first else { throw PlayerEngineError.missingVideoURL }
        let start = CACurrentMediaTime()
        let videoRenditions = plan.videoRenditions
        let audioRendition = plan.audioRendition
        let server = try LocalHLSProxyServer.make(
            headers: headers, metricsID: metricsID, onRemoteFailure: onRemoteFailure)
        let renderedPlaylists = try await server.start { baseURL in renderPlaylists(from: plan, baseURL: baseURL) }
        let masterPlaylistURL = renderedPlaylists.masterPlaylistURL
        let routes = renderedPlaylists.routes
        let serverMilliseconds = PlayerMetricsLog.elapsedMilliseconds(since: start)
        PlayerMetricsLog.logger.info(
            "hlsBridgeServerReady elapsedMs=\(serverMilliseconds, format: .fixed(precision: 1), privacy: .public) dynamicRange=\(videoRendition.dynamicRange.rawValue, privacy: .public) codec=\(videoRendition.codec, privacy: .public) version=\(plan.masterPlaylistVersion, privacy: .public) variants=\(videoRenditions.count, privacy: .public) routes=\(routes.count, privacy: .public)"
        )
        let dolbyVisionManifestSummary = videoRenditions.filter { $0.dynamicRange == .dolbyVision }.map { rendition in
            "q\(rendition.quality ?? -1) source=\(rendition.codec) hls=\(rendition.hlsAdvertisedCodec) range=\(rendition.hlsVideoRangeValue ?? "-")"
        }.joined(separator: ";")
        if !dolbyVisionManifestSummary.isEmpty {
            PlayerMetricsLog.logger.info("hlsBridgeDolbyVisionManifest \(dolbyVisionManifestSummary, privacy: .public)")
        }
        let hdrManifestSummary = videoRenditions.filter { $0.dynamicRange.isHDR }.map { rendition in
            "q\(rendition.quality ?? -1) range=\(rendition.hlsVideoRangeValue ?? "-") color=\(rendition.videoColorInformation?.diagnosticSummary ?? "-") codec=\(rendition.hlsAdvertisedCodec)"
        }.joined(separator: ";")
        await recordManifestStage(metricsID: metricsID,
            "server=\(formatMilliseconds(serverMilliseconds)) routes=\(routes.count) variants=\(videoRenditions.count) codec=\(videoRendition.codec) version=\(plan.masterPlaylistVersion)\(hdrManifestSummary.isEmpty ? "" : " hdr=\(hdrManifestSummary)")"
        )
        let originalMediaTimeOffset =
            [videoRendition.mediaTimeOffset, audioRendition.mediaTimeOffset].filter { $0.isFinite && $0 > 0 }.min() ?? 0
        let originalVideoClockDelay = normalizedVideoClockDelay(
            audioStart: audioRendition.mediaTimeOffset, videoStart: videoRendition.mediaTimeOffset)
        if abs(originalVideoClockDelay) > 0.001 || originalMediaTimeOffset > 0.001 {
            PlayerMetricsLog.logger.info(
                "hlsBridgeTimelineNormalize audioStart=\(audioRendition.mediaTimeOffset, format: .fixed(precision: 3), privacy: .public) videoStart=\(videoRendition.mediaTimeOffset, format: .fixed(precision: 3), privacy: .public) originalVideoDelay=\(originalVideoClockDelay, format: .fixed(precision: 3), privacy: .public)"
            )
        }
        let startupPrefetchTask = startFirstSegmentSpeculativePrefetch(for: plan, headers: headers, metricsID: metricsID)
        await startStreamingFirstSegmentSpeculativePrefetch(
            for: plan, server: server, headers: headers, metricsID: metricsID)
        return LocalHLSBridge(masterPlaylistURL: masterPlaylistURL, mediaTimeOffset: 0, videoClockDelay: 0,
            videoVariantCount: videoRenditions.count, videoVariantQualities: videoRenditions.compactMap(\.quality),
            videoVariantDetails: videoRenditions.map(\.diagnosticSummary), routePlanCacheState: "-",
            serverCacheState: "-", seekPlanner: HLSBridgeSeekPlanner(
                video: videoRendition.seekMap(includeExtraSegment: true),
                audio: audioRendition.seekMap(includeExtraSegment: false), headers: headers), server: server,
            startupPrefetchTask: startupPrefetchTask)
    }
    #if DEBUG
        nonisolated static func makeForTesting(
            from plan: HLSBridgeRoutePlan, headers: [String: String] = [:], metricsID: String? = nil,
            onRemoteFailure: HLSRemoteFailureHandler? = nil) async throws -> LocalHLSBridge {
            try await build(from: plan, headers: headers, metricsID: metricsID, onRemoteFailure: onRemoteFailure)
        }
    #endif
    nonisolated static func renderPlaylists(from plan: HLSBridgeRoutePlan, baseURL: URL) -> HLSBridgeRenderedPlaylists {
        let audioRendition = plan.audioRendition
        let audioPlaylistURL = baseURL.appendingPathComponent("audio.m3u8")
        let masterPlaylistURL = baseURL.appendingPathComponent("master.m3u8")
        let audioPlaylist = audioRendition.playlist(baseURL: baseURL, routePrefix: "audio")
        let videoPlaylistEntries = plan.videoRenditions.enumerated().map { index, rendition in
            let routePrefix = videoRoutePrefix(for: index)
            let playlistURL = baseURL.appendingPathComponent("\(routePrefix).m3u8")
            return """
                #EXT-X-STREAM-INF:BANDWIDTH=\(rendition.bandwidth),CODECS="\(rendition.hlsAdvertisedCodec),\(audioRendition.codec)",AUDIO="audio"\(rendition.hlsResolutionAttribute)\(rendition.hlsFrameRateAttribute)\(rendition.hlsVideoRangeAttribute)
                \(playlistURL.absoluteString)
                """
        }.joined(separator: "\n")
        let masterPlaylist = """
            #EXTM3U
            #EXT-X-VERSION:\(plan.masterPlaylistVersion)
            #EXT-X-INDEPENDENT-SEGMENTS
            #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="audio",NAME="audio",DEFAULT=YES,AUTOSELECT=YES,URI="\(audioPlaylistURL.absoluteString)"
            \(videoPlaylistEntries)
            """
        var routes: [String: HLSProxyRoute] = [
            "/master.m3u8": .data(Data(masterPlaylist.utf8), contentType: "application/vnd.apple.mpegurl"),
            "/audio.m3u8": .data(Data(audioPlaylist.utf8), contentType: "application/vnd.apple.mpegurl"), ]
        for (index, rendition) in plan.videoRenditions.enumerated() {
            let routePrefix = videoRoutePrefix(for: index)
            let playlist = rendition.playlist(baseURL: baseURL, routePrefix: routePrefix)
            routes["/\(routePrefix).m3u8"] = .data(Data(playlist.utf8), contentType: "application/vnd.apple.mpegurl")
            rendition.registerRoutes(routePrefix: routePrefix, into: &routes)
        }
        audioRendition.registerRoutes(routePrefix: "audio", into: &routes)
        return HLSBridgeRenderedPlaylists(masterPlaylistURL: masterPlaylistURL, routes: routes)
    }
    nonisolated static func renderAudioOnlyPlaylists(rendition: HLSRendition, baseURL: URL)
        -> HLSBridgeRenderedPlaylists {
        let audioPlaylistURL = baseURL.appendingPathComponent("audio.m3u8")
        let masterPlaylistURL = baseURL.appendingPathComponent("master.m3u8")
        let masterPlaylist = """
            #EXTM3U
            #EXT-X-VERSION:7
            #EXT-X-INDEPENDENT-SEGMENTS
            #EXT-X-STREAM-INF:BANDWIDTH=\(rendition.bandwidth),CODECS="\(rendition.codec)"
            \(audioPlaylistURL.absoluteString)
            """
        var routes: [String: HLSProxyRoute] = [
            "/master.m3u8": .data(Data(masterPlaylist.utf8), contentType: "application/vnd.apple.mpegurl"),
            "/audio.m3u8": .data(Data(rendition.playlist(baseURL: baseURL, routePrefix: "audio").utf8),
                contentType: "application/vnd.apple.mpegurl"), ]
        rendition.registerRoutes(routePrefix: "audio", into: &routes)
        return HLSBridgeRenderedPlaylists(masterPlaylistURL: masterPlaylistURL, routes: routes)
    }
    private nonisolated static func normalizedVideoClockDelay(audioStart: TimeInterval, videoStart: TimeInterval)
        -> TimeInterval {
        guard audioStart.isFinite, videoStart.isFinite else { return 0 }
        let delay = audioStart - videoStart
        guard delay.isFinite, abs(delay) <= 60 else { return 0 }
        return abs(delay) < 0.001 ? 0 : delay
    }
    private nonisolated static func videoRoutePrefix(for index: Int) -> String {
        index == 0 ? "video" : "video-\(index)"
    }
    private nonisolated static func qualitySummary(for tracks: [HLSBridgeTrack]) -> String {
        let qualities = tracks.compactMap { $0.stream?.id }
        guard !qualities.isEmpty else { return "-" }
        return qualities.map { "q\($0)" }.joined(separator: "/")
    }
    private nonisolated static func qualitySummary(for renditions: [HLSRendition]) -> String {
        let qualities = renditions.compactMap(\.quality)
        guard !qualities.isEmpty else { return "-" }
        return qualities.map { "q\($0)" }.joined(separator: "/")
    }
    private nonisolated static func masterPlaylistVersion(for videoRenditions: [HLSRendition]) -> Int {
        if videoRenditions.contains(where: { !$0.hlsVideoRangeAttribute.isEmpty }) { return 8 }
        return 7
    }
    private nonisolated static func recordManifestStage(
        metricsID: String?, _ message: String, at timestamp: CFTimeInterval? = nil) async {
        guard let metricsID, !metricsID.isEmpty else { return }
        #if DEBUG
            let eventTime = timestamp ?? CACurrentMediaTime()
            let timestampedMessage = "\(message) monoMs=\(String(format: "%.3f", eventTime * 1_000))"
            let stageEvent = RelatedPrefetchDiagnostics.stageEvent(from: message)
            Task { @MainActor in
                let didRecordTraceEvent = PlayerMetricsLog.recordStartupTraceEvent(
                    metricsID: metricsID, event: stageEvent.name, fields: stageEvent.fields, kind: .manifestStage,
                    at: eventTime)
                if !didRecordTraceEvent {
                    PlayerMetricsLog.record(.manifestStage, metricsID: metricsID, message: timestampedMessage)
                }
            }
        #else
            await PlayerMetricsLog.record(.manifestStage, metricsID: metricsID, message: message)
        #endif
    }
    private nonisolated static func makeOptionalVideoRenditions(
        for tracks: [HLSBridgeTrack], durationHint: TimeInterval?, headers: [String: String], metricsID: String?
    ) async -> [HLSRendition] {
        guard !tracks.isEmpty else { return [] }
        let budget = optionalVideoRenditionBudgetNanoseconds
        let results = await withTaskGroup(of: (Int, HLSRendition)?.self, returning: [(Int, HLSRendition)].self) {
            group in
            for (index, track) in tracks.enumerated() {
                group.addTask {
                    await makeOptionalVideoRendition(
                        for: track, index: index, durationHint: durationHint, headers: headers, metricsID: metricsID,
                        budget: budget)
                }
            }
            var renditions = [(Int, HLSRendition)]()
            for await result in group { if let result { renditions.append(result) } }
            return renditions
        }
        let renditions = results.sorted { $0.0 < $1.0 }.map(\.1)
        if renditions.count < tracks.count {
            await recordManifestStage(metricsID: metricsID, "alternateVideo=\(renditions.count)/\(tracks.count)")
        }
        return renditions
    }
    private nonisolated static func makeOptionalVideoRendition(
        for track: HLSBridgeTrack, index: Int, durationHint: TimeInterval?, headers: [String: String],
        metricsID: String?, budget: UInt64) async -> (Int, HLSRendition)? {
        let buildTask = Task(priority: .utility) { () -> HLSRendition? in
            guard !Task.isCancelled else { return nil }
            do {
                return try await makeRendition(
                    for: track, durationHint: durationHint, headers: headers, metricsID: metricsID)
            } catch {
                PlayerMetricsLog.logger.info(
                    "hlsBridgeAlternateVideoSkipped q=\(track.stream?.id ?? -1, privacy: .public) error=\(error.localizedDescription, privacy: .public)"
                )
                return nil
            }
        }
        let timeoutTask = Task(priority: .utility) { () -> HLSRendition? in
            try? await Task.sleep(nanoseconds: budget)
            return nil
        }
        let rendition = await withTaskGroup(of: HLSRendition?.self, returning: HLSRendition?.self) { group in
            group.addTask { await buildTask.value }
            group.addTask { await timeoutTask.value }
            let firstResult = await group.next() ?? nil
            group.cancelAll()
            buildTask.cancel()
            timeoutTask.cancel()
            return firstResult
        }
        guard let rendition else {
            PlayerMetricsLog.logger.info(
                "hlsBridgeAlternateVideoTimedOut q=\(track.stream?.id ?? -1, privacy: .public)")
            return nil
        }
        return (index, rendition)
    }
    private nonisolated static var optionalVideoRenditionBudgetNanoseconds: UInt64 {
        switch PlaybackEnvironment.current.networkClass {
        case .wifi: return 260_000_000
        case .unknown: return 180_000_000
        case .cellular, .constrained: return 120_000_000
        }
    }
    private nonisolated static var optionalVideoRenditionPostPrimaryWaitNanoseconds: UInt64 {
        guard !AVPlayerStartupPathOptimizationExperiment.stored() else { return 0 }
        switch PlaybackEnvironment.current.networkClass {
        case .wifi: return 220_000_000
        case .unknown: return 160_000_000
        case .cellular, .constrained: return 100_000_000
        }
    }
    private nonisolated static func formatMilliseconds(_ value: Double) -> String {
        let rounded = Int(value.rounded())
        if rounded >= 1000 { return String(format: "%.2fs", Double(rounded) / 1000) }
        return "\(rounded)ms"
    }
    private nonisolated static func startFirstSegmentSpeculativePrefetch(
        for plan: HLSBridgeRoutePlan, headers: [String: String], metricsID: String?
    ) -> Task<Void, Never>? {
        let targets = HLSStartupFirstSegmentPrefetchPolicy.targets(for: plan)
        guard !targets.isEmpty else { return nil }
        return Task.detached(priority: .userInitiated) {
            await withTaskGroup(of: Void.self) { group in
                for target in targets {
                    group.addTask {
                        guard !Task.isCancelled, let primaryURL = target.urls.first else { return }
                        if await VideoRangeCache.shared.data(url: primaryURL, range: target.range) != nil {
                            return
                        }
                        do {
                            let policy = HLSRemoteByteRangeRequestPolicy.bootstrapFetchPolicy(
                                urlCount: target.urls.count, environment: PlaybackEnvironment.current)
                            _ = try await HLSRequestPriorityScheduler.shared.withPermit(
                                priority: .urgent, isAudio: !target.isVideo, deadlineSeconds: 4.0
                            ) {
                                try await fetchByteRange(
                                    target.range, from: target.urls, headers: headers, policy: policy)
                            }
                            await recordManifestStage(
                                metricsID: metricsID,
                                "\(target.isVideo ? "video" : "audio")Seg0Prefetch=ready bytes=\(target.range.length)")
                        } catch {}
                    }
                }
            }
        }
    }
    private nonisolated static func startStreamingFirstSegmentSpeculativePrefetch(
        for plan: HLSBridgeRoutePlan, server: LocalHLSProxyServer, headers: [String: String], metricsID: String?
    ) async {
        let environment = PlaybackEnvironment.current
        guard let primaryVideo = plan.videoRenditions.first,
            let firstVideo = primaryVideo.references.first,
            HLSStartupStreamingPrefetchPolicy.shouldPrefetchStreamingFirstSegment(
                range: firstVideo.range, isVideo: true, environment: environment)
        else { return }
        let canonicalURLs = ([primaryVideo.sourceURL] + primaryVideo.fallbackSourceURLs).removingDuplicates()
        guard let primaryURL = canonicalURLs.first else { return }
        if await VideoRangeCache.shared.data(url: primaryURL, range: firstVideo.range) != nil {
            return
        }
        let preferredURLs = await HLSSourcePreferenceCache.shared.preferredURLs(
            for: canonicalURLs, networkClass: environment.networkClass)
        let selectedURL = preferredURLs.first ?? primaryURL
        let prefetch = HLSStartupPrefetchedStream(
            sourceURL: selectedURL,
            range: firstVideo.range,
            headers: headers,
            unclaimedExpiryNanoseconds: HLSStartupStreamingPrefetchPolicy.unclaimedExpiryNanoseconds(
                environment: environment))
        server.installStartupStreamingPrefetch(prefetch)
        await recordManifestStage(
            metricsID: metricsID,
            "videoSeg0StreamPrefetch=started bytes=\(firstVideo.range.length) host=\(selectedURL.host ?? "-")")
    }
    nonisolated static func startupWarmRanges(
        initialization: HTTPByteRange,
        references: [SIDXParser.Reference],
        isVideo: Bool = true,
        environment: PlaybackEnvironment = .current
    ) -> [HTTPByteRange] {
        var ranges = [initialization]
        if let first = references.first,
            HLSStartupFirstSegmentPrefetchPolicy.shouldPrefetchFirstSegment(
                range: first.range, isVideo: isVideo, environment: environment)
        {
            ranges.append(first.range)
        }
        return ranges
    }
    private nonisolated static func warmRanges(
        _ ranges: [HTTPByteRange], from urls: [URL], headers: [String: String], strategy: HLSByteRangeFetchStrategy,
        delayStepNanoseconds: UInt64 = 180_000_000) async {
        await withTaskGroup(of: Void.self) { group in
            for (index, range) in ranges.enumerated() {
                group.addTask {
                    if index > 0 { try? await Task.sleep(nanoseconds: UInt64(index) * delayStepNanoseconds) }
                    await warmRange(range, from: urls, headers: headers, strategy: strategy)
                }
            }
        }
    }
    private nonisolated static func warmRange(
        _ range: HTTPByteRange?, from urls: [URL], headers: [String: String], strategy: HLSByteRangeFetchStrategy
    ) async {
        guard let range else { return }
        _ = try? await HLSRequestPriorityScheduler.shared.withPermit(
            priority: .prefetch, isAudio: false, deadlineSeconds: .infinity
        ) {
            try await fetchByteRange(range, from: urls, headers: headers, strategy: strategy)
        }
    }
    private nonisolated static func makeRendition(
        for track: HLSBridgeTrack, durationHint: TimeInterval?, headers: [String: String], metricsID: String?
    ) async throws -> HLSRendition {
        guard let segmentBase = track.stream?.segmentBase, let initialization = segmentBase.initializationByteRange,
            let indexRange = segmentBase.indexByteRange else { throw PlayerEngineError.unsupportedMedia }
        let start = CACurrentMediaTime()
        let mediaType = track.mediaType.logLabel
        PlayerMetricsLog.logger.info(
            "hlsBridgeRenditionStart media=\(mediaType, privacy: .public) quality=\(track.stream?.id ?? -1, privacy: .public) index=\(indexRange.start, privacy: .public)-\(indexRange.endInclusive, privacy: .public)"
        )
        let renditionResult = try await HLSRenditionCache.shared.cachedOrBuild(
            for: renditionCacheKey(for: track, initialization: initialization, indexRange: indexRange)) {
            let fetchStart = CACurrentMediaTime()
            let sourceURLs = [track.url] + track.fallbackURLs
            #if DEBUG
                func bootstrapSuffix(_ kind: String) -> String { kind == "initialization" ? "Init" : "Index" }
                let onBootstrapRequestStart: @Sendable (String, HTTPByteRange) async -> Void = { kind, range in
                    await Self.recordManifestStage(metricsID: metricsID,
                        "\(mediaType)\(bootstrapSuffix(kind))RangeRequestStart range=\(range.start)-\(range.endInclusive) bytes=\(range.length) rangeKind=\(kind) initRange=\(initialization.start)-\(initialization.endInclusive) indexRange=\(indexRange.start)-\(indexRange.endInclusive) cdn=\(RelatedPrefetchDiagnostics.cdnHostLabel(track.url.host))"
                    )
                }
                let onBootstrapFirstByte: @Sendable (String, URL, Int, Double, CFTimeInterval) async -> Void = {
                    kind, url, byteCount, elapsedMilliseconds, timestamp in
                    await Self.recordManifestStage(metricsID: metricsID,
                        "\(mediaType)\(bootstrapSuffix(kind))RangeFirstByte rangeKind=\(kind) source=network cdn=\(RelatedPrefetchDiagnostics.cdnHostLabel(url.host)) firstByteCount=\(byteCount) ttfbMs=\(formatMilliseconds(elapsedMilliseconds))",
                        at: timestamp)
                }
                let onBootstrapComplete:
                    @Sendable (String, VideoRangeCacheFetchSource, URL, Int, Double) async -> Void = {
                        kind, source, url, bytes, elapsedMilliseconds in
                        let sourceLabel = source == .remote ? "network" : (source == .cache ? "memoryCache" : "joined")
                        await Self.recordManifestStage(metricsID: metricsID,
                            "\(mediaType)\(bootstrapSuffix(kind))RangeComplete rangeKind=\(kind) source=\(sourceLabel) cdn=\(RelatedPrefetchDiagnostics.cdnHostLabel(url.host)) bytes=\(bytes) elapsedMs=\(formatMilliseconds(elapsedMilliseconds))"
                        )
                    }
            #else
                let onBootstrapRequestStart: (@Sendable (String, HTTPByteRange) async -> Void)? = nil
                let onBootstrapFirstByte: (@Sendable (String, URL, Int, Double, CFTimeInterval) async -> Void)? = nil
                let onBootstrapComplete:
                    (@Sendable (String, VideoRangeCacheFetchSource, URL, Int, Double) async -> Void)? = nil
            #endif
            let bootstrapPayload = try await fetchRenditionBootstrapPayload(
                initialization: initialization, indexRange: indexRange, from: sourceURLs, headers: headers,
                onRequestStart: onBootstrapRequestStart, onFirstByte: onBootstrapFirstByte,
                onComplete: onBootstrapComplete)
            let initializationData = try await resolvedInitializationData(
                bootstrapPayload.initializationData, for: track, initialization: initialization, from: sourceURLs,
                headers: headers, onRequestStart: onBootstrapRequestStart, onFirstByte: onBootstrapFirstByte,
                onComplete: onBootstrapComplete)
            let bootstrapMilliseconds = PlayerMetricsLog.elapsedMilliseconds(since: fetchStart)
            await recordManifestStage(metricsID: metricsID,
                "\(mediaType)Boot=\(bootstrapPayload.mode) \(formatMilliseconds(PlayerMetricsLog.elapsedMilliseconds(since: fetchStart)))"
            )
            #if DEBUG
                await recordManifestStage(metricsID: metricsID,
                    "sidxFetch media=\(mediaType) mode=\(bootstrapPayload.mode) indexBytes=\(bootstrapPayload.indexData.count) initBytes=\(initializationData?.count ?? 0) elapsedMs=\(formatMilliseconds(bootstrapMilliseconds))"
                )
            #endif
            PlayerMetricsLog.logger.info(
                "hlsBridgeIndexFetched media=\(mediaType, privacy: .public) mode=\(bootstrapPayload.mode, privacy: .public) bytes=\(bootstrapPayload.indexData.count, privacy: .public) initBytes=\(initializationData?.count ?? 0, privacy: .public) elapsedMs=\(PlayerMetricsLog.elapsedMilliseconds(since: fetchStart), format: .fixed(precision: 1), privacy: .public)"
            )
            let parseStart = CACurrentMediaTime()
            #if DEBUG
                await recordManifestStage(
                    metricsID: metricsID, "\(mediaType)SIDXParseStart bytes=\(bootstrapPayload.indexData.count)")
            #endif
            let references = try SIDXParser.parseReferences(
                from: bootstrapPayload.indexData, sidxStartOffset: indexRange.start)
            let parseMilliseconds = PlayerMetricsLog.elapsedMilliseconds(since: parseStart)
            #if DEBUG
                await recordManifestStage(metricsID: metricsID,
                    "sidxParse media=\(mediaType) refs=\(references.count) elapsedMs=\(formatMilliseconds(parseMilliseconds))"
                )
            #endif
            guard !references.isEmpty else { throw PlayerEngineError.unsupportedMedia }
            let timelineStart = CACurrentMediaTime()
            let resolvedTimelineOffset = await startupTimelineOffset(
                for: track, references: references, headers: headers, metricsID: metricsID)
            let timelineMilliseconds = PlayerMetricsLog.elapsedMilliseconds(since: timelineStart)
            let indexPreparationMilliseconds = PlayerMetricsLog.elapsedMilliseconds(since: parseStart)
            let mapStart = CACurrentMediaTime()
            #if DEBUG
                await recordManifestStage(metricsID: metricsID, "\(mediaType)SegmentMapStart refs=\(references.count)")
            #endif
            let rendition = try makeRendition(
                for: track, initialization: initialization, initializationData: initializationData,
                references: references, durationHint: durationHint, timelineOffsetOverride: resolvedTimelineOffset)
            #if DEBUG
                await recordManifestStage(metricsID: metricsID,
                    "segmentMap media=\(mediaType) refs=\(references.count) elapsedMs=\(formatMilliseconds(PlayerMetricsLog.elapsedMilliseconds(since: mapStart))) timelineMs=\(formatMilliseconds(timelineMilliseconds))"
                )
            #endif
            PlayerMetricsLog.logger.info(
                "hlsBridgeIndexParsed media=\(mediaType, privacy: .public) refs=\(references.count, privacy: .public) elapsedMs=\(indexPreparationMilliseconds, format: .fixed(precision: 1), privacy: .public)"
            )
            return rendition
        }
        let rendition = renditionResult.rendition.rebindingSources(url: track.url, fallbackURLs: track.fallbackURLs)
        let elapsedMilliseconds = PlayerMetricsLog.elapsedMilliseconds(since: start)
        await recordManifestStage(metricsID: metricsID,
            "\(mediaType)RenditionReady cache=\(renditionResult.state.rawValue) refs=\(rendition.references.count) elapsedMs=\(formatMilliseconds(elapsedMilliseconds))"
        )
        PlayerMetricsLog.logger.info(
            "hlsBridgeRenditionReady media=\(mediaType, privacy: .public) state=\(renditionResult.state.rawValue, privacy: .public) elapsedMs=\(elapsedMilliseconds, format: .fixed(precision: 1), privacy: .public)"
        )
        await recordManifestStage(metricsID: metricsID,
            "\(mediaType)=\(renditionResult.state.rawValue) \(formatMilliseconds(elapsedMilliseconds)) refs=\(rendition.references.count)"
        )
        return rendition
    }
    private struct HLSRenditionBootstrapPayload: Sendable {
        let initializationData: Data?
        let indexData: Data
        let mode: String
    }
    private nonisolated static func fetchRenditionBootstrapPayload(
        initialization: HTTPByteRange, indexRange: HTTPByteRange, from urls: [URL], headers: [String: String],
        onRequestStart: (@Sendable (String, HTTPByteRange) async -> Void)? = nil,
        onFirstByte: (@Sendable (String, URL, Int, Double, CFTimeInterval) async -> Void)? = nil,
        onComplete: (@Sendable (String, VideoRangeCacheFetchSource, URL, Int, Double) async -> Void)? = nil
    ) async throws -> HLSRenditionBootstrapPayload {
        let strategy = bootstrapFetchStrategy(urlCount: urls.count)
        if let combinedRange = combinedBootstrapRange(initialization: initialization, indexRange: indexRange) {
            do {
                await onRequestStart?("combinedInitAndIndex", combinedRange)
                let combinedData = try await fetchByteRange(
                    combinedRange, from: urls, headers: headers, policy: strategy,
                    onFirstByte: onFirstByte.map { callback in
                        { url, count, ttfb, at in
                            await callback("combinedInitAndIndex", url, count, ttfb, at)
                        }
                    }, onComplete: { source, url, count, elapsed in
                        await onComplete?("combinedInitAndIndex", source, url, count, elapsed)
                    })
                if let initializationData = dataSlice(for: initialization, in: combinedData, baseRange: combinedRange),
                    let indexData = dataSlice(for: indexRange, in: combinedData, baseRange: combinedRange) {
                    return HLSRenditionBootstrapPayload(initializationData: initializationData, indexData: indexData,
                        mode: "\(strategy.fetchStrategy.logLabel)+init")
                }
            } catch {
                PlayerMetricsLog.logger.info(
                    "hlsBridgeBootstrapCombinedFallback range=\(combinedRange.start, privacy: .public)-\(combinedRange.endInclusive, privacy: .public) error=\(error.localizedDescription, privacy: .public)"
                )
            }
        }
        await onRequestStart?("indexOnly", indexRange)
        let indexData = try await fetchByteRange(indexRange, from: urls, headers: headers, policy: strategy,
            onFirstByte: onFirstByte.map { callback in
                { url, count, ttfb, at in await callback("indexOnly", url, count, ttfb, at) }
            },
            onComplete: { source, url, count, elapsed in await onComplete?("indexOnly", source, url, count, elapsed) })
        return HLSRenditionBootstrapPayload(
            initializationData: nil, indexData: indexData, mode: strategy.fetchStrategy.logLabel)
    }
    nonisolated static func allowsCellularStartupTailRescue(environment: PlaybackEnvironment) -> Bool {
        environment.networkClass == .cellular
            && !environment.isLowPowerModeEnabled
            && !environment.isThermallyConstrained
    }
    nonisolated static func startupHedgeDelayNanoseconds(
        for environment: PlaybackEnvironment = .current
    ) -> UInt64 {
        LocalHLSProxyServer.startupHedgeDelayNanoseconds(for: environment)
    }
    nonisolated static func shouldHedgeStartupRange(
        path: String, sourceURLCount: Int, environment: PlaybackEnvironment, startupMediaHedgeActive: Bool
    ) -> Bool {
        LocalHLSProxyServer.shouldHedgeStartupRange(
            path: path, sourceURLCount: sourceURLCount, environment: environment,
            startupMediaHedgeActive: startupMediaHedgeActive)
    }
    nonisolated static func shouldSessionAvoidSlowStartupHost(
        path: String, elapsedMilliseconds: Double, bytes: Int, sourceURLCount: Int, environment: PlaybackEnvironment
    ) -> Bool {
        LocalHLSProxyServer.shouldSessionAvoidSlowStartupHost(
            path: path, elapsedMilliseconds: elapsedMilliseconds, bytes: bytes,
            sourceURLCount: sourceURLCount, environment: environment)
    }
    nonisolated static func bootstrapCombinedLimits(
        environment: PlaybackEnvironment = .current
    ) -> (maxRangeBytes: Int64, maxGapBytes: Int64) {
        if !environment.shouldPreferConservativePlayback {
            return (maxWiFiBootstrapCombinedRangeBytes, maxWiFiBootstrapCombinedGapBytes)
        }
        if allowsCellularStartupTailRescue(environment: environment) {
            return (maxCellularBootstrapCombinedRangeBytes, maxCellularBootstrapCombinedGapBytes)
        }
        return (maxBootstrapCombinedRangeBytes, maxBootstrapCombinedGapBytes)
    }
    nonisolated static func combinedBootstrapRange(
        initialization: HTTPByteRange, indexRange: HTTPByteRange, environment: PlaybackEnvironment = .current
    ) -> HTTPByteRange? {
        guard initialization.length > 0, indexRange.length > 0 else { return nil }
        let lowerBound = min(initialization.start, indexRange.start)
        let upperBound = max(initialization.endInclusive, indexRange.endInclusive)
        guard upperBound >= lowerBound else { return nil }
        let gap: Int64
        if initialization.endInclusive < indexRange.start {
            gap = indexRange.start - initialization.endInclusive - 1
        } else if indexRange.endInclusive < initialization.start {
            gap = initialization.start - indexRange.endInclusive - 1
        } else { gap = 0 }
        let combinedLength = upperBound - lowerBound + 1
        let limits = bootstrapCombinedLimits(environment: environment)
        guard gap <= limits.maxGapBytes, combinedLength <= limits.maxRangeBytes else { return nil }
        return HTTPByteRange(start: lowerBound, endInclusive: upperBound)
    }
    private nonisolated static func dataSlice(for range: HTTPByteRange, in data: Data, baseRange: HTTPByteRange)
        -> Data? {
        guard range.start >= baseRange.start, range.endInclusive <= baseRange.endInclusive,
            let lowerBound = Int(exactly: range.start - baseRange.start), let length = Int(exactly: range.length),
            length > 0, lowerBound >= 0, lowerBound + length <= data.count else { return nil }
        return data.subdata(in: lowerBound..<(lowerBound + length))
    }
    private nonisolated static func bootstrapFetchStrategy(urlCount: Int) -> HLSBootstrapFetchPolicy {
        HLSRemoteByteRangeRequestPolicy.bootstrapFetchPolicy(
            urlCount: urlCount, environment: PlaybackEnvironment.current)
    }
    private nonisolated static let maxBootstrapCombinedRangeBytes: Int64 = 256 * 1024
    private nonisolated static let maxBootstrapCombinedGapBytes: Int64 = 32 * 1024
    private nonisolated static let maxCellularBootstrapCombinedRangeBytes: Int64 = 384 * 1024
    private nonisolated static let maxCellularBootstrapCombinedGapBytes: Int64 = 48 * 1024
    private nonisolated static let maxWiFiBootstrapCombinedRangeBytes: Int64 = 512 * 1024
    private nonisolated static let maxWiFiBootstrapCombinedGapBytes: Int64 = 64 * 1024
    fileprivate nonisolated static func fetchByteRange(_ range: HTTPByteRange, from url: URL, headers: [String: String])
        async throws -> Data {
        try await VideoRangeCache.shared.cachedOrFetch(url: url, range: range) {
            try await fetchRemoteByteRangeWithRetry(range, from: url, headers: headers, policy: .default(for: range))
        }
    }
    fileprivate nonisolated static func fetchByteRange(
        _ range: HTTPByteRange, from urls: [URL], headers: [String: String],
        strategy: HLSByteRangeFetchStrategy = .sequential,
        onFirstByte: (@Sendable (URL, Int, Double, CFTimeInterval) async -> Void)? = nil,
        onComplete: (@Sendable (VideoRangeCacheFetchSource, URL, Int, Double) async -> Void)? = nil
    ) async throws -> Data {
        try await fetchByteRange(range, from: urls, headers: headers,
            policy: HLSBootstrapFetchPolicy(fetchStrategy: strategy, remoteRequestPolicy: .default(for: range)),
            onFirstByte: onFirstByte, onComplete: onComplete)
    }
    fileprivate nonisolated static func fetchByteRange(
        _ range: HTTPByteRange, from urls: [URL], headers: [String: String], policy: HLSBootstrapFetchPolicy,
        onFirstByte: (@Sendable (URL, Int, Double, CFTimeInterval) async -> Void)? = nil,
        onComplete: (@Sendable (VideoRangeCacheFetchSource, URL, Int, Double) async -> Void)? = nil
    ) async throws -> Data {
        let canonicalSourceURLs = urls.removingDuplicates()
        guard let primaryURL = canonicalSourceURLs.first else { throw PlayerEngineError.unsupportedMedia }
        let networkClass = PlaybackEnvironment.current.networkClass
        let sourceURLs = await HLSSourcePreferenceCache.shared.preferredURLs(
            for: canonicalSourceURLs, networkClass: networkClass)
        guard policy.fetchStrategy.isFastFallback, sourceURLs.count > 1 else {
            return try await fetchByteRangeSequential(range, from: sourceURLs, primaryURL: primaryURL, headers: headers,
                remoteRequestPolicy: policy.remoteRequestPolicy, networkClass: networkClass, onFirstByte: onFirstByte,
                onComplete: onComplete)
        }
        return try await fetchByteRangeFastFallback(range, from: sourceURLs, primaryURL: primaryURL, headers: headers,
            remoteRequestPolicy: policy.remoteRequestPolicy, networkClass: networkClass, onFirstByte: onFirstByte,
            onComplete: onComplete)
    }
    private nonisolated static func fetchByteRangeSequential(
        _ range: HTTPByteRange, from sourceURLs: [URL], primaryURL: URL, headers: [String: String],
        remoteRequestPolicy: HLSRemoteByteRangeRequestPolicy, networkClass: PlaybackEnvironment.NetworkClass,
        onFirstByte: (@Sendable (URL, Int, Double, CFTimeInterval) async -> Void)?,
        onComplete: (@Sendable (VideoRangeCacheFetchSource, URL, Int, Double) async -> Void)?) async throws -> Data {
        guard !sourceURLs.isEmpty else { throw PlayerEngineError.unsupportedMedia }
        var lastError: Error?
        for (index, url) in sourceURLs.enumerated() {
            try Task.checkCancellation()
            let fetchStart = CACurrentMediaTime()
            do {
                let cacheResult = try await VideoRangeCache.shared.cachedOrFetchWithSource(url: url, range: range) {
                    try await fetchRemoteByteRangeWithRetry(
                        range, from: url, headers: headers, policy: remoteRequestPolicy, onFirstByte: onFirstByte)
                }
                let data = cacheResult.data
                await onComplete?(
                    cacheResult.source, url, data.count, PlayerMetricsLog.elapsedMilliseconds(since: fetchStart))
                if cacheResult.source == .remote {
                    await HLSSourcePreferenceCache.shared.recordResult(url: url, for: sourceURLs,
                        elapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: fetchStart),
                        bytes: Int64(data.count), succeeded: true, networkClass: networkClass)
                }
                if index > 0 {
                    if cacheResult.source == .remote {
                        await HLSSourcePreferenceCache.shared.recordPreferredURL(
                            url, for: sourceURLs, networkClass: networkClass)
                    }
                    await VideoRangeCache.shared.store(data, url: primaryURL, range: range)
                    PlayerMetricsLog.logger.info(
                        "hlsBridgeByteRangeFallbackSuccess fallbackIndex=\(index, privacy: .public) range=\(range.start, privacy: .public)-\(range.endInclusive, privacy: .public)"
                    )
                }
                return data
            } catch {
                await HLSSourcePreferenceCache.shared.recordFailure(url: url, for: sourceURLs,
                    elapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: fetchStart), error: error,
                    networkClass: networkClass)
                lastError = error
                guard index < sourceURLs.count - 1, !Task.isCancelled else { break }
                PlayerMetricsLog.logger.info(
                    "hlsBridgeByteRangeFallbackSwitch fallbackIndex=\(index + 1, privacy: .public) range=\(range.start, privacy: .public)-\(range.endInclusive, privacy: .public) error=\(error.localizedDescription, privacy: .public)"
                )
            }
        }
        throw lastError ?? PlayerEngineError.unsupportedMedia
    }
    private nonisolated static func fetchByteRangeFastFallback(
        _ range: HTTPByteRange, from sourceURLs: [URL], primaryURL: URL, headers: [String: String],
        remoteRequestPolicy: HLSRemoteByteRangeRequestPolicy, networkClass: PlaybackEnvironment.NetworkClass,
        onFirstByte: (@Sendable (URL, Int, Double, CFTimeInterval) async -> Void)?,
        onComplete: (@Sendable (VideoRangeCacheFetchSource, URL, Int, Double) async -> Void)?) async throws -> Data {
        let fallbackStart = CACurrentMediaTime()
        let result: Result<(index: Int, data: Data, source: VideoRangeCacheFetchSource), Error> = await withTaskGroup(
            of: Result<(index: Int, data: Data, source: VideoRangeCacheFetchSource), Error>.self) { group in
            for (index, url) in sourceURLs.enumerated() {
                group.addTask(priority: .userInitiated) {
                    var fetchStart = CACurrentMediaTime()
                    do {
                        if index > 0 {
                            let delay = remoteRequestPolicy.fastFallbackDelayNanoseconds(forSourceIndex: index)
                            try await Task.sleep(nanoseconds: delay)
                        }
                        // CDN scoring measures request work, excluding fallback scheduling delay.
                        fetchStart = CACurrentMediaTime()
                        let cacheResult = try await VideoRangeCache.shared.cachedOrFetchWithSource(
                            url: url, range: range) {
                            try await fetchRemoteByteRangeWithRetry(
                                range, from: url, headers: headers, policy: remoteRequestPolicy,
                                onFirstByte: onFirstByte)
                        }
                        let data = cacheResult.data
                        if cacheResult.source == .remote {
                            await HLSSourcePreferenceCache.shared.recordResult(url: url, for: sourceURLs,
                                elapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: fetchStart),
                                bytes: Int64(data.count), succeeded: true, networkClass: networkClass)
                        }
                        #if DEBUG
                            RecoveryRangeTaskContext.current?.record("rangeCandidateReady", url: url, range: range,
                                fields: ["candidateIndex": String(index), "source": cacheResult.source == .cache
                                        ? "cache" : cacheResult.source == .pending ? "joined" : "network", ])
                        #endif
                        return .success((index, data, cacheResult.source))
                    } catch {
                        #if DEBUG
                            RecoveryRangeTaskContext.current?.record("rangeCandidateFailed", url: url, range: range,
                                fields: ["candidateIndex": String(index), "cancelled": String(
                                        error is CancellationError || (error as? URLError)?.code == .cancelled), ])
                        #endif
                        await HLSSourcePreferenceCache.shared.recordFailure(url: url, for: sourceURLs,
                            elapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: fetchStart), error: error,
                            networkClass: networkClass)
                        return .failure(error)
                    }
                }
            }
            var lastError: Error?
            for await result in group {
                switch result {
                case .success(let payload):
                    #if DEBUG
                        RecoveryRangeTaskContext.current?.record(
                            "rangeFallbackWinner", url: sourceURLs[safe: payload.index], range: range,
                            fields: ["candidateIndex": String(payload.index)])
                    #endif
                    group.cancelAll()
                    return Result<(index: Int, data: Data, source: VideoRangeCacheFetchSource), Error>.success(payload)
                case .failure(let error): lastError = error
                }
            }
            return .failure(lastError ?? PlayerEngineError.unsupportedMedia)
        }
        #if DEBUG
            RecoveryRangeTaskContext.current?.record("rangeFallbackGroupExited")
        #endif
        switch result {
        case .success(let payload): if let url = sourceURLs[safe: payload.index] {
                await onComplete?(
                    payload.source, url, payload.data.count, PlayerMetricsLog.elapsedMilliseconds(since: fallbackStart))
            }
            if payload.source == .remote, let preferredURL = sourceURLs[safe: payload.index] {
                await HLSSourcePreferenceCache.shared.recordPreferredURL(
                    preferredURL, for: sourceURLs, networkClass: networkClass)
            }
            if payload.index > 0 {
                await VideoRangeCache.shared.store(payload.data, url: primaryURL, range: range)
                PlayerMetricsLog.logger.info(
                    "hlsBridgeByteRangeFastFallbackSuccess fallbackIndex=\(payload.index, privacy: .public) range=\(range.start, privacy: .public)-\(range.endInclusive, privacy: .public)"
                )
            }
            return payload.data
        case .failure(let error): throw error
        }
    }
    private nonisolated static func fetchRemoteByteRangeWithRetry(
        _ range: HTTPByteRange, from url: URL, headers: [String: String], policy: HLSRemoteByteRangeRequestPolicy,
        onFirstByte: (@Sendable (URL, Int, Double, CFTimeInterval) async -> Void)? = nil) async throws -> Data {
        var lastError: Error?
        for attempt in 0..<policy.attempts {
            do {
                return try await fetchRemoteByteRange(
                    range, from: url, headers: headers, timeoutInterval: policy.timeoutInterval(for: range),
                    onFirstByte: onFirstByte)
            } catch {
                lastError = error
                guard attempt < policy.attempts - 1, !Task.isCancelled else { break }
                PlayerMetricsLog.logger.info(
                    "hlsBridgeByteRangeRetry attempt=\(attempt + 1, privacy: .public) range=\(range.start, privacy: .public)-\(range.endInclusive, privacy: .public) error=\(error.localizedDescription, privacy: .public)"
                )
                try? await Task.sleep(nanoseconds: policy.retryDelayNanoseconds)
            }
        }
        throw lastError ?? PlayerEngineError.unsupportedMedia
    }
    fileprivate nonisolated static func fetchRemoteByteRange(
        _ range: HTTPByteRange, from url: URL, headers: [String: String]) async throws -> Data {
        try await fetchRemoteByteRange(range, from: url, headers: headers,
            timeoutInterval: HLSRemoteByteRangeRequestPolicy.default(for: range).timeoutInterval(for: range))
    }
    fileprivate nonisolated static func fetchRemoteByteRange(
        _ range: HTTPByteRange, from url: URL, headers: [String: String], timeoutInterval: TimeInterval,
        onFirstByte: (@Sendable (URL, Int, Double, CFTimeInterval) async -> Void)? = nil) async throws -> Data {
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.timeoutInterval = timeoutInterval
        request.networkServiceType = .video
        headers.forEach { request.setValue($0.value, forHTTPHeaderField: $0.key) }
        request.setValue("bytes=\(range.start)-\(range.endInclusive)", forHTTPHeaderField: "Range")
        let data: Data
        let response: URLResponse
        do {
            let lease = BiliPlaybackNetworkSessionPool.shared.playbackDataSessionLease()
            defer { withExtendedLifetime(lease) {} }
            let session = lease.session
            if let onFirstByte, range.length <= 16 * 1024 {
                // This buffered helper primarily fetches small SIDX/init ranges.
                // Keep byte-wise diagnostics bounded so larger media responses
                // retain the normal `data(for:)` path and its transfer behavior.
                let requestStart = CACurrentMediaTime()
                let (bytes, receivedResponse) = try await session.bytes(for: request)
                response = receivedResponse
                var collected = Data()
                collected.reserveCapacity(Int(range.length))
                var didReportFirstByte = false
                for try await byte in bytes {
                    if !didReportFirstByte {
                        didReportFirstByte = true
                        let firstByteAt = CACurrentMediaTime()
                        await onFirstByte(url, 1, max((firstByteAt - requestStart) * 1_000, 0), firstByteAt)
                    }
                    collected.append(byte)
                }
                data = collected
            } else { (data, response) = try await session.data(for: request) }
        } catch let error as URLError { throw HLSBridgeRemoteFailure.urlSession(error, url: url, range: range) } catch {
            throw error
        }
        do { try HLSRemoteRangeResponseValidator.validate(response, requestedRange: range, url: url) } catch {
            if let httpResponse = response as? HTTPURLResponse {
                PlayerMetricsLog.logger.error(
                    "hlsBridgeByteRangeHTTPError status=\(httpResponse.statusCode, privacy: .public) range=\(range.start, privacy: .public)-\(range.endInclusive, privacy: .public) url=\(url.absoluteString, privacy: .private)"
                )
            }
            throw error
        }
        guard !data.isEmpty else {
            PlayerMetricsLog.logger.error(
                "hlsBridgeByteRangeEmptyResponse range=\(range.start, privacy: .public)-\(range.endInclusive, privacy: .public) url=\(url.absoluteString, privacy: .private)"
            )
            throw HLSBridgeRemoteFailure.emptyResponse(url: url, range: range)
        }
        return data
    }
    @discardableResult nonisolated static func warmup(
        videoTrack: HLSBridgeTrack, audioTrack: HLSBridgeTrack?, headers: [String: String],
        around playbackTime: TimeInterval? = nil, taskPriority: TaskPriority = .utility) async -> Bool {
        await warmup(videoTracks: [videoTrack], audioTrack: audioTrack, headers: headers, around: playbackTime,
            taskPriority: taskPriority)
    }
    nonisolated static func warmStartupPackets(
        videoTrack: HLSBridgeTrack, audioTrack: HLSBridgeTrack, headers: [String: String]
    ) async -> HLSStartupPacketWarmupResult {
        async let videoReady = warmup(track: videoTrack, headers: headers)
        async let audioReady = warmup(track: audioTrack, headers: headers)
        let result = await (videoReady, audioReady)
        return HLSStartupPacketWarmupResult(videoReady: result.0, audioReady: result.1)
    }
    @discardableResult nonisolated static func warmup(
        videoTracks: [HLSBridgeTrack], audioTrack: HLSBridgeTrack?, headers: [String: String],
        around playbackTime: TimeInterval? = nil, taskPriority: TaskPriority = .utility) async -> Bool {
        let tracks = videoTracks + [audioTrack].compactMap { $0 }
        guard !tracks.isEmpty else { return false }
        return await withTaskGroup(of: Bool.self, returning: Bool.self) { group in
            for track in tracks {
                group.addTask(priority: taskPriority) {
                    await warmup(track: track, headers: headers, around: playbackTime)
                }
            }
            var didWarm = false
            for await result in group where result { didWarm = true }
            return didWarm
        }
    }
    nonisolated static func clearWarmupCache(for mediaURLs: Set<String> = []) async {
        guard !mediaURLs.isEmpty else {
            await HLSBridgeRoutePlanCache.shared.removeAll()
            await LocalHLSBridgeInstanceCache.shared.removeAll()
            await HLSRenditionCache.shared.removeAll()
            return }
        await HLSBridgeRoutePlanCache.shared.removeAll(containingAny: mediaURLs)
        await LocalHLSBridgeInstanceCache.shared.removeAll(containingAny: mediaURLs)
        await HLSRenditionCache.shared.removeAll(containingAny: mediaURLs)
    }
    nonisolated static func sourceDiagnostics(for urls: [URL]) async -> [HLSBridgeSourceDiagnosticsSnapshot] {
        await HLSSourcePreferenceCache.shared.diagnostics(for: urls)
    }
    nonisolated static func flushSourcePreferencesForBackground() async {
        await HLSSourcePreferenceCache.shared.flushPendingPersist()
    }
    private nonisolated static func warmup(
        track: HLSBridgeTrack, headers: [String: String], around playbackTime: TimeInterval? = nil) async -> Bool {
        guard let segmentBase = track.stream?.segmentBase, let initialization = segmentBase.initializationByteRange,
            let indexRange = segmentBase.indexByteRange else { return false }
        do {
            let sourceURLs = [track.url] + track.fallbackURLs
            let renditionResult = try await HLSRenditionCache.shared.cachedOrBuild(
                for: renditionCacheKey(for: track, initialization: initialization, indexRange: indexRange)) {
                let bootstrapPayload = try await fetchRenditionBootstrapPayload(
                    initialization: initialization, indexRange: indexRange, from: sourceURLs, headers: headers)
                let initializationData = try await resolvedInitializationData(
                    bootstrapPayload.initializationData, for: track, initialization: initialization, from: sourceURLs,
                    headers: headers)
                let references = try SIDXParser.parseReferences(
                    from: bootstrapPayload.indexData, sidxStartOffset: indexRange.start)
                guard !references.isEmpty else { throw PlayerEngineError.unsupportedMedia }
                let resolvedTimelineOffset = await startupTimelineOffset(
                    for: track, references: references, headers: headers, metricsID: nil)
                return try makeRendition(
                    for: track, initialization: initialization, initializationData: initializationData,
                    references: references, durationHint: nil, timelineOffsetOverride: resolvedTimelineOffset)
            }
            let strategy = bootstrapFetchStrategy(urlCount: sourceURLs.count)
            await warmRanges(warmRanges(
                    initialization: initialization, references: renditionResult.rendition.references,
                    mediaTimeOffset: renditionResult.rendition.mediaTimeOffset,
                    isVideo: track.mediaType.isVideo,
                    includeExtraVideoSegment: track.mediaType.isVideo, around: playbackTime), from: sourceURLs,
                headers: headers, strategy: strategy.fetchStrategy, delayStepNanoseconds: 0)
            return true
        } catch { return false }
    }
    private nonisolated static func warmRanges(
        initialization: HTTPByteRange, references: [SIDXParser.Reference], mediaTimeOffset: TimeInterval,
        isVideo: Bool, includeExtraVideoSegment: Bool, around playbackTime: TimeInterval?) -> [HTTPByteRange] {
        guard let playbackTime, playbackTime.isFinite, playbackTime > 0 else {
            return startupWarmRanges(initialization: initialization, references: references, isVideo: isVideo)
        }
        guard !references.isEmpty else { return [initialization] }
        let targetTime = max(0, playbackTime + mediaTimeOffset)
        let startIndex = references.lastIndex { reference in reference.startTime <= targetTime } ?? 0
        let segmentCount = includeExtraVideoSegment ? 3 : 2
        let endIndex = min(references.count, startIndex + segmentCount)
        return [initialization] + references[startIndex..<endIndex].map(\.range)
    }
    private nonisolated static func makeRendition(
        for track: HLSBridgeTrack, initialization: HTTPByteRange, initializationData: Data?,
        references: [SIDXParser.Reference], durationHint: TimeInterval?,
        timelineOffsetOverride: HLSRenditionTimelineOffset?) throws -> HLSRendition {
        let timelineOffset = timelineOffsetOverride
            ?? HLSRenditionTimelineOffset(baseMediaDecodeTimeTicks: references.first?.startTimeTicks ?? 0)
        let mediaTimeOffsetTicks = timelineOffset.baseMediaDecodeTimeTicks
        let timescale = references.first?.timescale ?? 0
        let mediaTimeOffset = timescale > 0
            ? TimeInterval(mediaTimeOffsetTicks) / TimeInterval(timescale) : references.first?.startTime ?? 0
        let dolbyVisionConfiguration = dolbyVisionConfiguration(for: track, initializationData: initializationData)
        let streamCodec = normalizedCodec(track.stream?.codecs, mediaType: track.mediaType)
        let usesHEVCCompatibleHLS = track.dynamicRange == .dolbyVision && dolbyVisionConfiguration == nil
            ? false : usesHEVCCompatibleHLS(for: track, codec: streamCodec)
        let hevcInitializationNormalization = dolbyVisionConfiguration == nil && usesHEVCCompatibleHLS
            ? DolbyVisionCodecConfiguration.normalizedHEVCInitializationDataForHLS(
                initializationData, dynamicRange: track.dynamicRange) : nil
        let initializationNormalization =
            dolbyVisionConfiguration?.normalizedInitializationDataForHLS(initializationData)
            ?? hevcInitializationNormalization
        let normalizedInitializationData = initializationNormalization?.data ?? initializationData
        let videoColorInformation = track.mediaType.isVideo ? DolbyVisionCodecConfiguration.videoColorInformation(
                from: normalizedInitializationData ?? initializationData) : nil
        let hlsBaseLayerCodec = initializationNormalization?.hlsBaseLayerCodec
            ?? (usesHEVCCompatibleHLS ? DolbyVisionCodecConfiguration.hlsCompatibleHEVCCodec(
                    from: streamCodec, initializationData: initializationData) : nil)
        let rendition = HLSRendition(
            sourceURL: track.url, fallbackSourceURLs: track.fallbackURLs, mediaType: track.mediaType,
            quality: track.stream?.id, initialization: initialization, initializationData: normalizedInitializationData,
            references: references, targetDuration: max(references.map(\.duration).max() ?? durationHint ?? 1, 1),
            bandwidth: max(track.stream?.bandwidth ?? 0, 128_000), codec: streamCodec, mediaTimeOffset: mediaTimeOffset,
            baseMediaDecodeTimeOffsetTicks: timelineOffset.baseMediaDecodeTimeTicks, dynamicRange: track.dynamicRange,
            dolbyVisionConfiguration: dolbyVisionConfiguration, videoColorInformation: videoColorInformation,
            hlsBaseLayerCodec: hlsBaseLayerCodec, dimensions: track.stream?.hlsDimensions,
            frameRate: DASHStream.numericFrameRate(from: track.stream?.frameRate))
        if let dolbyVisionConfiguration {
            PlayerMetricsLog.logger.info(
                "hlsBridgeDolbyVisionConfigured q=\(track.stream?.id ?? -1, privacy: .public) sourceCodec=\(rendition.codec, privacy: .public) baseCodec=\(rendition.hlsCompatibleBaseLayerCodec, privacy: .public) box=\(dolbyVisionConfiguration.boxType, privacy: .public) profile=\(dolbyVisionConfiguration.profile, privacy: .public) level=\(dolbyVisionConfiguration.level, privacy: .public) compatibility=\(dolbyVisionConfiguration.baseLayerSignalCompatibilityID, privacy: .public) color=\(videoColorInformation?.diagnosticSummary ?? "-", privacy: .public) sampleEntry=\(initializationNormalization?.originalSampleEntryType ?? "-", privacy: .public) hlsSampleEntry=\(initializationNormalization?.hlsSampleEntryType ?? "-", privacy: .public) initRewrite=\(initializationNormalization?.didRewriteSampleEntry == true, privacy: .public) hlsCodec=\(rendition.hlsAdvertisedCodec, privacy: .public) videoRange=\(rendition.hlsVideoRangeValue ?? "-", privacy: .public)"
            )
        } else if usesHEVCCompatibleHLS {
            PlayerMetricsLog.logger.info(
                "hlsBridgeHEVCConfigured q=\(track.stream?.id ?? -1, privacy: .public) dynamicRange=\(track.dynamicRange.rawValue, privacy: .public) color=\(videoColorInformation?.diagnosticSummary ?? "-", privacy: .public) sourceCodec=\(rendition.codec, privacy: .public) hlsCodec=\(rendition.hlsAdvertisedCodec, privacy: .public) videoRange=\(rendition.hlsVideoRangeValue ?? "-", privacy: .public) sampleEntry=\(initializationNormalization?.originalSampleEntryType ?? "-", privacy: .public) hlsSampleEntry=\(initializationNormalization?.hlsSampleEntryType ?? "-", privacy: .public) initRewrite=\(initializationNormalization?.didRewriteSampleEntry == true, privacy: .public)"
            )
        }
        return rendition
    }
    private nonisolated static func resolvedInitializationData(
        _ existingData: Data?, for track: HLSBridgeTrack, initialization: HTTPByteRange, from sourceURLs: [URL],
        headers: [String: String], onRequestStart: (@Sendable (String, HTTPByteRange) async -> Void)? = nil,
        onFirstByte: (@Sendable (String, URL, Int, Double, CFTimeInterval) async -> Void)? = nil,
        onComplete: (@Sendable (String, VideoRangeCacheFetchSource, URL, Int, Double) async -> Void)? = nil
    ) async throws -> Data? {
        guard existingData == nil, track.mediaType.isVideo, track.dynamicRange.isHDR else { return existingData }
        await onRequestStart?("initialization", initialization)
        return try await fetchByteRange(initialization, from: sourceURLs, headers: headers,
            policy: bootstrapFetchStrategy(urlCount: sourceURLs.count),
            onFirstByte: onFirstByte.map { callback in
                { url, count, ttfb, at in await callback("initialization", url, count, ttfb, at) }
            },
            onComplete: { source, url, count, elapsed in
                await onComplete?("initialization", source, url, count, elapsed)
            })
    }
    private nonisolated static func dolbyVisionConfiguration(for track: HLSBridgeTrack, initializationData: Data?)
        -> DolbyVisionCodecConfiguration? {
        guard track.mediaType.isVideo, track.dynamicRange == .dolbyVision else { return nil }
        guard let configuration = DolbyVisionCodecConfiguration.parse(from: initializationData) else {
            PlayerMetricsLog.logger.info(
                "hlsBridgeDolbyVisionFallback reason=missingConfiguration codec=\(track.stream?.codecs ?? "-", privacy: .public) q=\(track.stream?.id ?? -1, privacy: .public)"
            )
            return nil
        }
        return configuration
    }
    private nonisolated static func usesHEVCCompatibleHLS(for track: HLSBridgeTrack, codec: String) -> Bool {
        guard track.mediaType.isVideo else { return false }
        let lowercasedCodec = codec.lowercased()
        return track.dynamicRange.isHDR || track.stream?.isHEVCVideoCodec == true || lowercasedCodec.contains("hvc1")
            || lowercasedCodec.contains("hev1") || lowercasedCodec.contains("dvh1") || lowercasedCodec.contains("dvhe")
    }
    private nonisolated static func startupTimelineOffset(
        for track: HLSBridgeTrack, references: [SIDXParser.Reference], headers _: [String: String], metricsID: String?
    ) async -> HLSRenditionTimelineOffset? {
        guard let firstReference = references.first else { return nil }
        await recordManifestStage(metricsID: metricsID, "\(track.mediaType.logLabel)Probe=sidx")
        return HLSRenditionTimelineOffset(baseMediaDecodeTimeTicks: firstReference.startTimeTicks)
    }
    private nonisolated static func renditionCacheKey(
        for track: HLSBridgeTrack, initialization: HTTPByteRange, indexRange: HTTPByteRange) -> String {
        let mediaType = switch track.mediaType {
            case .audio: "audio"
            case .video: "video"
            }
        return ["timeline-v24-canonical-media-identity", mediaType, track.canonicalMediaCacheIdentity,
            "\(initialization.start)-\(initialization.endInclusive)", "\(indexRange.start)-\(indexRange.endInclusive)",
            "\(track.stream?.bandwidth ?? 0)", track.stream?.codecs ?? "", track.dynamicRange.rawValue,
        ].joined(separator: "|")
    }
    private nonisolated static func bridgeTrackCacheKey(for track: HLSBridgeTrack) -> String? {
        guard let segmentBase = track.stream?.segmentBase, let initialization = segmentBase.initializationByteRange,
            let indexRange = segmentBase.indexByteRange else { return nil }
        let mediaType = switch track.mediaType {
            case .audio: "audio"
            case .video: "video"
            }
        let stableMediaIdentity: String = {
            if let rawBase = track.stream?.baseURL, let baseURL = URL(string: rawBase) {
                return VideoRangeCache.canonicalMediaIdentity(for: baseURL)
            }
            return track.canonicalMediaCacheIdentity
        }()
        return ["route-track-v3-canonical", mediaType, stableMediaIdentity,
            "\(initialization.start)-\(initialization.endInclusive)", "\(indexRange.start)-\(indexRange.endInclusive)",
            "\(track.stream?.bandwidth ?? 0)", track.stream?.codecs ?? "", track.dynamicRange.rawValue,
        ].joined(separator: "|")
    }
    private nonisolated static func bridgeCacheKey(
        videoTracks: [HLSBridgeTrack], audioTrack: HLSBridgeTrack, headers: [String: String]) -> String? {
        let videoKeys = videoTracks.compactMap(bridgeTrackCacheKey(for:))
        guard videoKeys.count == videoTracks.count, let audioKey = bridgeTrackCacheKey(for: audioTrack) else {
            return nil
        }
        let headerKey = headerCacheKey(headers)
        return ["route-plan-v8-media-identity", videoKeys.joined(separator: "@@"), audioKey, headerKey].joined(
            separator: "||")
    }
    private nonisolated static func headerCacheKey(_ headers: [String: String]) -> String {
        guard !headers.isEmpty else { return "-" }
        return headers.filter { key, _ in key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() != "cookie" }
            .map { key, value in
                let normalizedKey = key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                return "\(normalizedKey)=sha256:\(sha256Hex(value))"
            }.sorted().joined(separator: "&")
    }
    private nonisolated static func sha256Hex(_ value: String) -> String {
        BiliFastHexEncoder.sha256LowercaseHex(value)
    }
    private nonisolated static func normalizedCodec(_ codec: String?, mediaType: HLSBridgeTrack.MediaType) -> String {
        guard let codec, !codec.isEmpty else {
            switch mediaType {
            case .audio: return "mp4a.40.2"
            case .video: return "hvc1.1.6.L120.B0"
            }
        }
        return codec
    }
    nonisolated static func formatDuration(_ duration: TimeInterval) -> String {
        let clamped = max(duration, 0.001)
        let micros = Int64((clamped * 1_000_000.0).rounded(.toNearestOrEven))
        let whole = micros / 1_000_000
        let frac = Int(micros % 1_000_000)
        if frac >= 100_000 { return "\(whole).\(frac)" }
        if frac >= 10_000 { return "\(whole).0\(frac)" }
        if frac >= 1_000 { return "\(whole).00\(frac)" }
        if frac >= 100 { return "\(whole).000\(frac)" }
        if frac >= 10 { return "\(whole).0000\(frac)" }
        return "\(whole).00000\(frac)"
    }
}

enum HLSPlaylistAttributeFormatter {
    nonisolated static func frameRateAttribute(for frameRate: Double?) -> String {
        guard let frameRate, frameRate.isFinite, frameRate > 0 else { return "" }
        let millis = Int((frameRate * 1000.0).rounded(.toNearestOrEven))
        guard millis > 0 else { return "" }
        let whole = millis / 1000
        let frac = millis % 1000
        if frac == 0 { return ",FRAME-RATE=\(whole)" }
        let padded: String
        if frac >= 100 {
            padded = String(frac)
        } else if frac >= 10 {
            padded = "0\(frac)"
        } else {
            padded = "00\(frac)"
        }
        var trimmed = padded
        while trimmed.last == "0" { trimmed.removeLast() }
        return ",FRAME-RATE=\(whole).\(trimmed)"
    }
}

extension BiliVideoDynamicRange: Codable {}

extension HTTPByteRange: Codable {
    private enum CodingKeys: String, CodingKey { case start, endInclusive }
    nonisolated init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(start: c.decode(Int64.self, forKey: .start), endInclusive: c.decode(Int64.self,
            forKey: .endInclusive))
    }
    nonisolated func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(start, forKey: .start)
        try c.encode(endInclusive, forKey: .endInclusive)
    }
}

nonisolated struct HLSRendition: Codable, Sendable {
    let sourceURL: URL
    let fallbackSourceURLs: [URL]
    let mediaType: HLSBridgeTrack.MediaType
    let quality: Int?
    let initialization: HTTPByteRange
    let initializationData: Data?
    let references: [SIDXParser.Reference]
    let targetDuration: TimeInterval
    let bandwidth: Int
    let codec: String
    let mediaTimeOffset: TimeInterval
    let baseMediaDecodeTimeOffsetTicks: UInt64
    let dynamicRange: BiliVideoDynamicRange
    let dolbyVisionConfiguration: DolbyVisionCodecConfiguration?
    let videoColorInformation: VideoColorInformation?
    let hlsBaseLayerCodec: String?
    let dimensions: CGSize?
    let frameRate: Double?
    nonisolated init(sourceURL: URL, fallbackSourceURLs: [URL], mediaType: HLSBridgeTrack.MediaType, quality: Int?,
        initialization: HTTPByteRange, initializationData: Data?, references: [SIDXParser.Reference],
        targetDuration: TimeInterval, bandwidth: Int, codec: String, mediaTimeOffset: TimeInterval,
        baseMediaDecodeTimeOffsetTicks: UInt64, dynamicRange: BiliVideoDynamicRange,
        dolbyVisionConfiguration: DolbyVisionCodecConfiguration?, videoColorInformation: VideoColorInformation? = nil,
        hlsBaseLayerCodec: String?, dimensions: CGSize?, frameRate: Double?) {
        self.sourceURL = sourceURL
        self.fallbackSourceURLs = fallbackSourceURLs
        self.mediaType = mediaType
        self.quality = quality
        self.initialization = initialization
        self.initializationData = initializationData
        self.references = references
        self.targetDuration = targetDuration
        self.bandwidth = bandwidth
        self.codec = codec
        self.mediaTimeOffset = mediaTimeOffset
        self.baseMediaDecodeTimeOffsetTicks = baseMediaDecodeTimeOffsetTicks
        self.dynamicRange = dynamicRange
        self.dolbyVisionConfiguration = dolbyVisionConfiguration
        self.videoColorInformation = videoColorInformation
        self.hlsBaseLayerCodec = hlsBaseLayerCodec
        self.dimensions = dimensions
        self.frameRate = frameRate
    }
    nonisolated func rebindingSources(url: URL, fallbackURLs: [URL]) -> HLSRendition {
        if sourceURL == url && fallbackSourceURLs == fallbackURLs { return self }
        return HLSRendition(
            sourceURL: url, fallbackSourceURLs: fallbackURLs, mediaType: mediaType, quality: quality,
            initialization: initialization, initializationData: initializationData, references: references,
            targetDuration: targetDuration, bandwidth: bandwidth, codec: codec, mediaTimeOffset: mediaTimeOffset,
            baseMediaDecodeTimeOffsetTicks: baseMediaDecodeTimeOffsetTicks, dynamicRange: dynamicRange,
            dolbyVisionConfiguration: dolbyVisionConfiguration, videoColorInformation: videoColorInformation,
            hlsBaseLayerCodec: hlsBaseLayerCodec, dimensions: dimensions, frameRate: frameRate)
    }
    nonisolated var hlsCompatibleBaseLayerCodec: String {
        hlsBaseLayerCodec ?? DolbyVisionCodecConfiguration.hlsCompatibleBaseLayerCodec(from: codec)
    }
    nonisolated var hlsAdvertisedCodec: String {
        if dynamicRange == .dolbyVision, let dolbyVisionConfiguration {
            return dolbyVisionConfiguration.hlsAdvertisedCodec(baseLayerCodec: hlsCompatibleBaseLayerCodec)
        }
        if mediaType.isVideo, let hlsBaseLayerCodec { return hlsBaseLayerCodec }
        return codec
    }
    nonisolated var hlsVideoRangeAttribute: String {
        guard let hlsVideoRangeValue else { return "" }
        return ",VIDEO-RANGE=\(hlsVideoRangeValue)"
    }
    nonisolated var hlsVideoRangeValue: String? {
        if dynamicRange == .dolbyVision {
            return videoColorInformation?.hlsVideoRangeAttribute ?? dolbyVisionConfiguration?.hlsVideoRangeAttribute
        }
        // 非杜比轨（HDR10 / HLG）此前只依赖 init 段的 colr box。B 站部分 HDR10 流的
        // colr 缺失或 transfer 非 PQ/HLG 时，VIDEO-RANGE 会整个消失，AVPlayer 因此
        // 按 SDR 渲染（清晰度可选、能播，但没有 HDR 效果）。这里先信任 colr，再按
        // B 站权威画质码兜底，避免仅凭标题猜测动态范围。
        return videoColorInformation?.hlsVideoRangeAttribute
            ?? Self.hlsVideoRangeFallback(dynamicRange: dynamicRange, quality: quality)
    }
    /// B 站 HDR 真彩（125）与 HDR Vivid（129）均为 BT.2020 + PQ；其余 HDR10 场景
    /// 不做猜测，保持 nil 交给 init 段 colr 判定。
    nonisolated static func hlsVideoRangeFallback(dynamicRange: BiliVideoDynamicRange, quality: Int?) -> String? {
        switch dynamicRange {
        case .hlg: return "HLG"
        case .hdr10: guard let quality, quality == 125 || quality == 129 else { return nil }
            return "PQ"
        default: return nil
        }
    }
    nonisolated var hlsResolutionAttribute: String {
        guard mediaType.isVideo, let dimensions, dimensions.width > 0, dimensions.height > 0 else { return "" }
        return ",RESOLUTION=\(Int(dimensions.width))x\(Int(dimensions.height))"
    }
    nonisolated var hlsFrameRateAttribute: String {
        guard mediaType.isVideo else { return "" }
        return HLSPlaylistAttributeFormatter.frameRateAttribute(for: frameRate)
    }
    nonisolated var diagnosticSummary: String {
        var parts = [quality.map { "q\($0)" } ?? "q-", hlsAdvertisedCodec]
        if let videoRange = hlsVideoRangeValue { parts.append(videoRange) }
        if let videoColorInformation { parts.append("color=\(videoColorInformation.transferCharacteristics)") }
        return parts.joined(separator: " ")
    }
    nonisolated func playlist(baseURL: URL, routePrefix: String) -> String {
        let initURL = mediaURL(baseURL: baseURL, routePrefix: routePrefix, component: "init.mp4")
        let segmentPrefix = mediaURL(baseURL: baseURL, routePrefix: routePrefix, component: "segment-").absoluteString
        var output = ""
        output.reserveCapacity(192 + references.count * (segmentPrefix.utf8.count + 32))
        output += "#EXTM3U\n"
        output += "#EXT-X-VERSION:7\n"
        output += "#EXT-X-INDEPENDENT-SEGMENTS\n"
        output += "#EXT-X-PLAYLIST-TYPE:VOD\n"
        output += "#EXT-X-TARGETDURATION:\(Int(ceil(targetDuration)))\n"
        output += "#EXT-X-MAP:URI=\"\(initURL.absoluteString)\"\n"
        if references.isEmpty {
            output += "\n"
        } else {
            for (index, reference) in references.enumerated() {
                output += "#EXTINF:"
                output += LocalHLSBridge.formatDuration(reference.duration)
                output += ",\n"
                output += segmentPrefix
                output += String(index)
                output += ".m4s\n"
            }
        }
        output += "#EXT-X-ENDLIST"
        return output
    }
    nonisolated func registerRoutes(routePrefix: String, into routes: inout [String: HLSProxyRoute]) {
        let contentType = switch mediaType {
            case .audio: "audio/mp4"
            case .video: "video/mp4"
            }
        routes.reserveCapacity(routes.count + references.count + 1)
        let routeBase = "/media/\(routePrefix)/"
        if let initializationData {
            routes["\(routeBase)init.mp4"] = .data(initializationData, contentType: contentType)
        } else {
            routes["\(routeBase)init.mp4"] = .remoteByteRange(
                url: sourceURL, fallbackURLs: fallbackSourceURLs, range: initialization, contentType: contentType,
                transform: nil)
        }
        let segmentTransform = baseMediaDecodeTimeOffsetTicks > 0
            ? HLSMediaSegmentTransform(baseMediaDecodeTimeOffset: baseMediaDecodeTimeOffsetTicks) : nil
        let segmentRoutePrefix = "\(routeBase)segment-"
        for (index, reference) in references.enumerated() {
            routes["\(segmentRoutePrefix)\(index).m4s"] = .remoteByteRange(
                url: sourceURL, fallbackURLs: fallbackSourceURLs, range: reference.range, contentType: contentType,
                transform: segmentTransform, bandwidth: bandwidth)
        }
    }
    nonisolated func seekMap(includeExtraSegment: Bool) -> HLSBridgeSeekMap {
        HLSBridgeSeekMap(
            sourceURLs: ([sourceURL] + fallbackSourceURLs).removingDuplicates(), initialization: initialization,
            segments: references.map {
                HLSBridgeSeekSegment(
                    startTime: max($0.startTime - mediaTimeOffset, 0), duration: $0.duration, range: $0.range)
            }, includeExtraSegment: includeExtraSegment)
    }
    nonisolated private func mediaURL(baseURL: URL, routePrefix: String, component: String) -> URL {
        baseURL.appendingPathComponent("media").appendingPathComponent(routePrefix).appendingPathComponent(component)
    }
}

struct HLSBridgeRoutePlan: Sendable {
    let videoRenditions: [HLSRendition]
    let audioRendition: HLSRendition
    let masterPlaylistVersion: Int

    nonisolated func rebindingSources(videoTracks: [HLSBridgeTrack], audioTrack: HLSBridgeTrack) -> HLSBridgeRoutePlan {
        let reboundVideos = videoRenditions.enumerated().map { index, rendition -> HLSRendition in
            guard let track = videoTracks[safe: index] else { return rendition }
            return rendition.rebindingSources(url: track.url, fallbackURLs: track.fallbackURLs)
        }
        let reboundAudio = audioRendition.rebindingSources(url: audioTrack.url, fallbackURLs: audioTrack.fallbackURLs)
        return HLSBridgeRoutePlan(
            videoRenditions: reboundVideos, audioRendition: reboundAudio, masterPlaylistVersion: masterPlaylistVersion)
    }
}

struct HLSBridgeRenderedPlaylists: Sendable {
    let masterPlaylistURL: URL
    let routes: [String: HLSProxyRoute]
}

nonisolated private final class HLSContinuationResumeGate: @unchecked Sendable {
    private let lock = NSLock()
    private var didResume = false
    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !didResume else { return false }
        didResume = true
        return true
    }
}

private struct HLSBridgeSeekPlanner: Sendable {
    let video: HLSBridgeSeekMap?
    let audio: HLSBridgeSeekMap
    let headers: [String: String]
    nonisolated func alignedSeekTime(near playbackTime: TimeInterval) -> TimeInterval? {
        (video ?? audio).alignedSeekTime(near: playbackTime)
    }
    nonisolated func warm(
        around playbackTime: TimeInterval, metricsID: String?, recoveryScope: RecoveryRangeScope? = nil,
        recoveryTraceID: String? = nil) async {
        guard !Task.isCancelled else { return }
        let start = CACurrentMediaTime()
        let videoRanges = video?.warmRanges(around: playbackTime) ?? []
        let audioRanges = audio.warmRanges(around: playbackTime)
        guard !videoRanges.isEmpty || !audioRanges.isEmpty else { return }
        await withTaskGroup(of: Bool.self) { group in
            if !videoRanges.isEmpty, !Task.isCancelled {
                group.addTask(priority: .utility) {
                    guard let video else { return false }
                    return await Self.warm(
                        ranges: videoRanges, map: video, headers: headers, track: "video", recoveryScope: recoveryScope,
                        recoveryTraceID: recoveryTraceID)
                }
            }
            if !audioRanges.isEmpty, !Task.isCancelled {
                group.addTask(priority: .utility) {
                    await Self.warm(
                        ranges: audioRanges, map: audio, headers: headers, track: "audio", recoveryScope: recoveryScope,
                        recoveryTraceID: recoveryTraceID)
                }
            }
            var didWarm = false
            for await result in group where result {
                guard !Task.isCancelled else { return }
                didWarm = true
            }
            guard didWarm else { return }
            let elapsed = PlayerMetricsLog.elapsedMilliseconds(since: start)
            await MainActor.run {
                PlayerMetricsLog.record(.mediaCache, metricsID: metricsID ?? "hls-seek-warm", message:
                        "seekWarm target=\(String(format: "%.2fs", playbackTime)) elapsed=\(String(format: "%.0fms", elapsed))"
                )
            }
        }
    }
    private nonisolated static func warm(
        ranges: [HTTPByteRange], map: HLSBridgeSeekMap, headers: [String: String], track: String,
        recoveryScope: RecoveryRangeScope?, recoveryTraceID: String?) async -> Bool {
        guard !map.sourceURLs.isEmpty else { return false }
        var didWarm = false
        for range in ranges {
            guard !Task.isCancelled else { return didWarm }
            #if DEBUG
                let ticket = map.sourceURLs.first.flatMap { url in
                    recoveryScope?.begin(
                        identity: RecoveryRangeScope.identity(url: url, track: track, range: range), origin: "warm",
                        traceID: recoveryTraceID)
                }
                let onFirstByte: (@Sendable (URL, Int, Double, CFTimeInterval) async -> Void)? = {
                    sourceURL, count, _, at in
                    recoveryScope?.event(
                        ticket, "rangeFirstByte", source: "network", bytes: count, host: sourceURL.host, at: at)
                }
                let onComplete: (@Sendable (VideoRangeCacheFetchSource, URL, Int, Double) async -> Void)? = {
                    source, sourceURL, count, _ in
                    recoveryScope?.event(ticket, "rangeComplete",
                        source: source == .cache ? "cache" : source == .pending ? "joined" : "network", bytes: count,
                        host: sourceURL.host)
                }
            #else
                let onFirstByte: (@Sendable (URL, Int, Double, CFTimeInterval) async -> Void)? = nil
                let onComplete: (@Sendable (VideoRangeCacheFetchSource, URL, Int, Double) async -> Void)? = nil
            #endif
            do {
                #if DEBUG
                    _ = try await RecoveryRangeTaskContext.$current.withValue(ticket.map { .init(ticket: $0) }) {
                        return try await LocalHLSBridge.fetchByteRange(
                            range, from: map.sourceURLs, headers: headers, strategy: .fastFallback,
                            onFirstByte: onFirstByte, onComplete: onComplete)
                    }
                #else
                    _ = try await LocalHLSBridge.fetchByteRange(
                        range, from: map.sourceURLs, headers: headers, strategy: .fastFallback,
                        onFirstByte: onFirstByte, onComplete: onComplete)
                #endif
                guard !Task.isCancelled else { return didWarm }
                didWarm = true
            } catch {
                #if DEBUG
                    recoveryScope?.event(ticket, RecoveryTraceDiagnostics.rangeFailureEvent(error), source: "unknown")
                #endif
            }
        }
        return didWarm
    }
}

#if DEBUG
    enum LocalLiveHLSProxyTesting {
        nonisolated static func listenerRequiredLocalEndpoint() throws -> NWEndpoint? {
            try HLSLoopbackEndpointPolicy.tcpListenerParameters().requiredLocalEndpoint
        }
        nonisolated static func allowsConnectionEndpoint(_ endpoint: NWEndpoint) -> Bool {
            HLSLoopbackEndpointPolicy.allows(endpoint)
        }
    }
#endif

nonisolated private struct HLSTimedCache<Value: Sendable>: Sendable {
    struct Entry: Sendable {
        var value: Value
        var date: Date
    }
    let ttl: TimeInterval
    let maxCount: Int
    private(set) var entries: [String: Entry] = [:]
    mutating func value(for key: String, touch: Bool = true, onEvict: ((Value) -> Void)? = nil) -> Value? {
        trimExpired(onEvict: onEvict)
        guard var entry = entries[key] else { return nil }
        if touch {
            entry.date = Date()
            entries[key] = entry
        }
        return entry.value
    }
    mutating func removeValue(forKey key: String) -> Value? { entries.removeValue(forKey: key)?.value }
    mutating func insert(_ value: Value, for key: String, date: Date = Date(), onEvict: ((Value) -> Void)? = nil) {
        entries[key] = Entry(value: value, date: date)
        trimIfNeeded(onEvict: onEvict)
    }
    mutating func removeAll(onEvict: ((Value) -> Void)? = nil) {
        if let onEvict { entries.values.forEach { onEvict($0.value) } }
        entries.removeAll()
    }
    mutating func trimExpired(onEvict: ((Value) -> Void)? = nil) {
        let expiry = Date().addingTimeInterval(-ttl)
        for (key, entry) in entries where entry.date < expiry {
            if let removed = entries.removeValue(forKey: key) { onEvict?(removed.value) }
        }
    }
    mutating func trimIfNeeded(onEvict: ((Value) -> Void)? = nil) {
        trimExpired(onEvict: onEvict)
        guard entries.count > maxCount else { return }
        let keptKeys = Set(entries.sorted { $0.value.date > $1.value.date }.prefix(maxCount).map(\.key))
        for key in Array(entries.keys) where !keptKeys.contains(key) {
            if let removed = entries.removeValue(forKey: key) { onEvict?(removed.value) }
        }
    }
    static func keyMatches(_ key: String, mediaURLs: Set<String>) -> Bool {
        mediaURLs.contains { key.contains($0) }
    }
}

private actor HLSRenditionCache {
    static let shared = HLSRenditionCache()
    enum State: String, Sendable { case hit, disk, pending, miss }
    private struct PersistedEntry: Codable, Sendable {
        let date: Date
        let rendition: HLSRendition
    }
    private struct PendingBuild {
        let id = UUID()
        let task: Task<HLSRendition, Error>
    }
    private let ttl: TimeInterval = 30 * 60
    private let maxDiskCount = 192
    private let fileManager = FileManager.default
    private let rootURL: URL
    private var memory = HLSTimedCache<HLSRendition>(ttl: 30 * 60, maxCount: 96)
    private var pendingBuilds: [String: PendingBuild] = [:]
    private var storeCountSinceDiskTrim = 0
    private var diskTrimTask: Task<Void, Never>?
    init() {
        rootURL = fileManager.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent(
            "HLSRenditionCache-v2", isDirectory: true)
    }
    func cachedOrBuild(for key: String, builder: @escaping @Sendable () async throws -> HLSRendition) async throws -> (
        rendition: HLSRendition, state: State) {
        if let hit = memory.value(for: key) { return (hit, .hit) }
        if let persisted = loadPersistedEntry(for: key) {
            memory.insert(persisted.rendition, for: key, date: persisted.date)
            return (persisted.rendition, .disk)
        }
        if let pendingBuild = pendingBuilds[key] {
            let joinTimeout = HLSCachePendingWaiter.pendingJoinTimeoutNanoseconds()
            do {
                return (try await HLSCachePendingWaiter.value(
                        of: pendingBuild.task, timeout: joinTimeout), .pending)
            } catch HLSCachePendingWaiter.Timeout.timedOut {
                let rescueTask = Task.detached(priority: .userInitiated) { try await builder() }
                let (rendition, rescued) = try await HLSCachePendingWaiter.race(
                    existing: pendingBuild.task, rescue: rescueTask)
                if rescued {
                    if pendingBuilds[key]?.id == pendingBuild.id { pendingBuilds[key] = nil }
                    let now = Date()
                    memory.insert(rendition, for: key, date: now)
                    storePersistedEntry(PersistedEntry(date: now, rendition: rendition), for: key)
                    return (rendition, .miss)
                }
                return (rendition, .pending)
            } catch {
                if pendingBuilds[key]?.id == pendingBuild.id { pendingBuilds[key] = nil }
                throw error
            }
        }
        let pendingBuild = PendingBuild(task: Task.detached(priority: .userInitiated) { try await builder() })
        pendingBuilds[key] = pendingBuild
        do {
            let rendition = try await pendingBuild.task.value
            pendingBuilds[key] = nil
            let now = Date()
            memory.insert(rendition, for: key, date: now)
            storePersistedEntry(PersistedEntry(date: now, rendition: rendition), for: key)
            return (rendition, .miss)
        } catch {
            pendingBuilds[key] = nil
            throw error
        }
    }
    func removeAll() {
        pendingBuilds.values.forEach { $0.task.cancel() }
        pendingBuilds.removeAll()
        memory.removeAll()
        try? fileManager.removeItem(at: rootURL)
    }
    func removeAll(containingAny mediaURLs: Set<String>) {
        guard !mediaURLs.isEmpty else { return }
        var matchTokens = mediaURLs
        for raw in mediaURLs {
            if let url = URL(string: raw) { matchTokens.insert(VideoRangeCache.canonicalMediaIdentity(for: url)) }
        }
        let keys = Set(memory.entries.keys).union(pendingBuilds.keys).filter {
            HLSTimedCache<HLSRendition>.keyMatches($0, mediaURLs: matchTokens)
        }
        for key in keys {
            pendingBuilds.removeValue(forKey: key)?.task.cancel()
            _ = memory.removeValue(forKey: key)
            try? fileManager.removeItem(at: cacheFileURL(for: key))
        }
        guard let files = try? fileManager.contentsOfDirectory(at: rootURL, includingPropertiesForKeys: nil) else {
            return }
        for fileURL in files {
            guard let data = try? Data(contentsOf: fileURL, options: .mappedIfSafe),
                let entry = try? JSONDecoder.bili.decode(PersistedEntry.self, from: data) else { continue }
            var sourceTokens = Set(([entry.rendition.sourceURL] + entry.rendition.fallbackSourceURLs)
                .map(\.absoluteString))
            sourceTokens.insert(VideoRangeCache.canonicalMediaIdentity(for: entry.rendition.sourceURL))
            if !sourceTokens.isDisjoint(with: matchTokens) { try? fileManager.removeItem(at: fileURL) }
        }
    }
    private func loadPersistedEntry(for key: String) -> PersistedEntry? {
        let fileURL = cacheFileURL(for: key)
        guard let data = try? Data(contentsOf: fileURL, options: .mappedIfSafe),
            let persisted = try? JSONDecoder.bili.decode(PersistedEntry.self, from: data) else { return nil }
        guard persisted.date >= Date().addingTimeInterval(-ttl) else {
            try? fileManager.removeItem(at: fileURL)
            return nil
        }
        return persisted
    }
    private func storePersistedEntry(_ persisted: PersistedEntry, for key: String) {
        let fileURL = cacheFileURL(for: key)
        Task.detached(priority: .utility) {
            do {
                try FileManager.default.createDirectory(
                    at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try JSONEncoder.bili.encode(persisted).write(to: fileURL, options: .atomic)
            } catch {}
        }
        storeCountSinceDiskTrim += 1
        guard diskTrimTask == nil, storeCountSinceDiskTrim >= 16 else { return }
        let actor = self
        diskTrimTask = Task.detached(priority: .utility) {
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            await actor.trimDiskAndResetCounter()
        }
    }
    private func trimDiskAndResetCounter() {
        defer {
            diskTrimTask = nil
            storeCountSinceDiskTrim = 0
        }
        guard let files = try? fileManager.contentsOfDirectory(
                at: rootURL, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let expiry = Date().addingTimeInterval(-ttl)
        let entries = files.compactMap { url -> (url: URL, date: Date)? in
            guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey]) else { return nil }
            return (url, values.contentModificationDate ?? .distantPast)
        }
        for entry in entries where entry.date < expiry { try? fileManager.removeItem(at: entry.url) }
        let retained = entries.filter { $0.date >= expiry }
        guard retained.count > maxDiskCount else { return }
        for entry in retained.sorted(by: { $0.date < $1.date }).prefix(retained.count - maxDiskCount) {
            try? fileManager.removeItem(at: entry.url)
        }
    }
    private func cacheFileURL(for key: String) -> URL {
        rootURL.appendingPathComponent("\(Self.stableCacheHash(key)).json")
    }
    private nonisolated static func stableCacheHash(_ string: String) -> String {
        let value = string.utf8.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
        return String(value, radix: 16)
    }
}

nonisolated private final class PendingWaiterState<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?
    private var finishedResult: Result<T, Error>?
    private var remainingFailures: Int
    private var lastError: Error?
    init(expectedFailureCount: Int = 1) { self.remainingFailures = max(expectedFailureCount, 1) }
    func install(_ continuation: CheckedContinuation<T, Error>) {
        lock.lock()
        if let result = finishedResult {
            lock.unlock()
            continuation.resume(with: result)
            return }
        self.continuation = continuation
        lock.unlock()
    }
    @discardableResult func succeed(_ value: T) -> Bool {
        lock.lock()
        guard finishedResult == nil else {
            lock.unlock()
            return false
        }
        finishedResult = .success(value)
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.resume(returning: value)
        return true
    }
    @discardableResult func fail(_ error: Error, immediate: Bool = false) -> Bool {
        lock.lock()
        guard finishedResult == nil else {
            lock.unlock()
            return false
        }
        lastError = error
        remainingFailures -= 1
        guard immediate || remainingFailures <= 0 else {
            lock.unlock()
            return false
        }
        let finalError = lastError ?? error
        finishedResult = .failure(finalError)
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.resume(throwing: finalError)
        return true
    }
}

nonisolated enum HLSCachePendingWaiter {
    enum Timeout: Error { case timedOut }
    static func pendingJoinTimeoutNanoseconds(for environment: PlaybackEnvironment = .current) -> UInt64 {
        switch environment.networkClass {
        case .wifi: return 260_000_000
        case .unknown: return 420_000_000
        case .cellular: return 700_000_000
        case .constrained: return 900_000_000
        }
    }
    /// 真正支持在 `timeout` 到期时立即脱离慢 `Task.value` 返回超时（不会像 `withThrowingTaskGroup`
    /// 那样在退出作用域时隐式死等非结构化 `task.value` 完成）。
    static func value<T: Sendable>(of task: Task<T, Error>, timeout: UInt64) async throws -> T {
        try Task.checkCancellation()
        let state = PendingWaiterState<T>(expectedFailureCount: 1)
        let timerTask = Task.detached(priority: .userInitiated) {
            do {
                try await Task.sleep(nanoseconds: timeout)
                state.fail(Timeout.timedOut, immediate: true)
            } catch {}
        }
        let watcherTask = Task.detached(priority: .userInitiated) {
            do {
                let value = try await task.value
                timerTask.cancel()
                state.succeed(value)
            } catch {
                timerTask.cancel()
                state.fail(error, immediate: true)
            }
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in state.install(continuation) }
        } onCancel: {
            timerTask.cancel()
            watcherTask.cancel()
            state.fail(CancellationError(), immediate: true)
        }
    }
    /// 当既有 `pending` 任务超过等待阈值时，并发发起高优救援任务并立刻返回最先成功者，
    /// 绝不等待慢的 `existing.value` 结束。
    static func race<T: Sendable>(existing: Task<T, Error>, rescue: Task<T, Error>) async throws -> (
        value: T, rescued: Bool) {
        try Task.checkCancellation()
        let state = PendingWaiterState<(value: T, rescued: Bool)>(expectedFailureCount: 2)
        let existingWatcher = Task.detached(priority: .userInitiated) {
            do {
                let value = try await existing.value
                if state.succeed((value: value, rescued: false)) { rescue.cancel() }
            } catch { state.fail(error, immediate: false) }
        }
        let rescueWatcher = Task.detached(priority: .userInitiated) {
            do {
                let value = try await rescue.value
                _ = state.succeed((value: value, rescued: true))
            } catch { state.fail(error, immediate: false) }
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in state.install(continuation) }
        } onCancel: {
            rescue.cancel()
            existingWatcher.cancel()
            rescueWatcher.cancel()
            state.fail(CancellationError(), immediate: true)
        }
    }
}

private actor HLSBridgeRoutePlanCache {
    static let shared = HLSBridgeRoutePlanCache()
    enum State: String, Sendable { case hit, pending, miss, skippedPending }
    private struct PendingBuild {
        let id = UUID()
        let task: Task<HLSBridgeRoutePlan, Error>
    }
    private struct SyncPlanEntry: Sendable {
        let plan: HLSBridgeRoutePlan
        let expiresAt: CFTimeInterval
    }
    private static let cacheTTLSeconds: CFTimeInterval = 6 * 60
    private static let maxEntriesCount = 40
    private var memory = HLSTimedCache<HLSBridgeRoutePlan>(ttl: 6 * 60, maxCount: 40)
    private var pendingBuilds: [String: PendingBuild] = [:]
    private nonisolated let syncMirror = OSAllocatedUnfairLock<[String: SyncPlanEntry]>(initialState: [:])

    nonisolated func peek(for key: String, now: CFTimeInterval = CACurrentMediaTime()) -> HLSBridgeRoutePlan? {
        syncMirror.withLock { map in
            guard let entry = map[key], entry.expiresAt > now else { return nil }
            return entry.plan
        }
    }

    private nonisolated func recordSyncPlan(_ plan: HLSBridgeRoutePlan, for key: String) {
        let now = CACurrentMediaTime()
        let expiresAt = now + Self.cacheTTLSeconds
        syncMirror.withLock { map in
            if map.count >= Self.maxEntriesCount {
                map = map.filter { $0.value.expiresAt > now }
            }
            map[key] = SyncPlanEntry(plan: plan, expiresAt: expiresAt)
            if map.count > Self.maxEntriesCount,
                let oldestKey = map.min(by: { $0.value.expiresAt < $1.value.expiresAt })?.key
            {
                map.removeValue(forKey: oldestKey)
            }
        }
    }

    func cachedOrBuild(for key: String, builder: @escaping @Sendable () async throws -> HLSBridgeRoutePlan) async throws
        -> (plan: HLSBridgeRoutePlan, state: State) {
        if let hit = memory.value(for: key) {
            recordSyncPlan(hit, for: key)
            return (hit, .hit)
        }
        if let pendingBuild = pendingBuilds[key] {
            let joinTimeout = HLSCachePendingWaiter.pendingJoinTimeoutNanoseconds()
            do {
                let plan = try await HLSCachePendingWaiter.value(
                    of: pendingBuild.task, timeout: joinTimeout)
                recordSyncPlan(plan, for: key)
                return (plan, .pending)
            } catch HLSCachePendingWaiter.Timeout.timedOut {
                let rescueTask = Task.detached(priority: .userInitiated) { try await builder() }
                let (plan, rescued) = try await HLSCachePendingWaiter.race(
                    existing: pendingBuild.task, rescue: rescueTask)
                recordSyncPlan(plan, for: key)
                if rescued {
                    if pendingBuilds[key]?.id == pendingBuild.id { pendingBuilds[key] = nil }
                    memory.insert(plan, for: key)
                    return (plan, .skippedPending)
                }
                return (plan, .pending)
            } catch {
                if pendingBuilds[key]?.id == pendingBuild.id { pendingBuilds[key] = nil }
                throw error
            }
        }
        let pendingBuild = PendingBuild(task: Task.detached(priority: .userInitiated) { try await builder() })
        pendingBuilds[key] = pendingBuild
        do {
            let plan = try await pendingBuild.task.value
            pendingBuilds[key] = nil
            memory.insert(plan, for: key)
            recordSyncPlan(plan, for: key)
            return (plan, .miss)
        } catch {
            pendingBuilds[key] = nil
            throw error
        }
    }
    func prebuild(
        for key: String, priority: TaskPriority = .utility,
        builder: @escaping @Sendable () async throws -> HLSBridgeRoutePlan
    ) async throws -> State {
        if let hit = memory.value(for: key) {
            recordSyncPlan(hit, for: key)
            return .hit
        }
        guard pendingBuilds[key] == nil else { return .skippedPending }
        let pendingBuild = PendingBuild(task: Task.detached(priority: priority) { try await builder() })
        pendingBuilds[key] = pendingBuild
        do {
            let plan = try await pendingBuild.task.value
            if pendingBuilds[key]?.id == pendingBuild.id { pendingBuilds[key] = nil }
            memory.insert(plan, for: key)
            recordSyncPlan(plan, for: key)
            return .miss
        } catch {
            if pendingBuilds[key]?.id == pendingBuild.id { pendingBuilds[key] = nil }
            throw error
        }
    }
    func removeAll() {
        pendingBuilds.values.forEach { $0.task.cancel() }
        pendingBuilds.removeAll()
        memory.removeAll()
        syncMirror.withLock { $0.removeAll() }
    }
    func removeAll(containingAny mediaURLs: Set<String>) {
        guard !mediaURLs.isEmpty else { return }
        var matchTokens = mediaURLs
        for raw in mediaURLs {
            if let url = URL(string: raw) { matchTokens.insert(VideoRangeCache.canonicalMediaIdentity(for: url)) }
        }
        var removedKeys: [String] = []
        for key in Set(memory.entries.keys).union(pendingBuilds.keys) {
            let matchesKey = HLSTimedCache<HLSBridgeRoutePlan>.keyMatches(key, mediaURLs: matchTokens)
            let matchesPlanSources: Bool = {
                guard let plan = memory.entries[key]?.value else { return false }
                let allURLs = plan.videoRenditions.flatMap { [$0.sourceURL] + $0.fallbackSourceURLs }
                    + [plan.audioRendition.sourceURL] + plan.audioRendition.fallbackSourceURLs
                return allURLs.contains {
                    matchTokens.contains($0.absoluteString)
                        || matchTokens.contains(VideoRangeCache.canonicalMediaIdentity(for: $0))
                }
            }()
            guard matchesKey || matchesPlanSources else { continue }
            pendingBuilds.removeValue(forKey: key)?.task.cancel()
            _ = memory.removeValue(forKey: key)
            removedKeys.append(key)
        }
        if !removedKeys.isEmpty {
            syncMirror.withLock { map in
                for key in removedKeys { map.removeValue(forKey: key) }
            }
        }
    }
}

private actor LocalHLSBridgeInstanceCache {
    static let shared = LocalHLSBridgeInstanceCache()
    enum State: String, Sendable { case hit, pending, miss }
    private struct PendingBuild {
        let id = UUID()
        let storesForReuse: Bool
        let task: Task<LocalHLSBridge, Error>
    }
    private var memory = HLSTimedCache<LocalHLSBridge>(ttl: 90, maxCount: 6)
    private var pendingBuilds: [String: PendingBuild] = [:]
    func cachedOrBuild(
        for key: String, storesForReuse: Bool, builder: @escaping @Sendable () async throws -> LocalHLSBridge
    ) async throws -> (bridge: LocalHLSBridge, state: State) {
        memory.trimExpired { $0.stop() }
        if storesForReuse {
            if let hit = memory.value(for: key) { return (hit, .hit) }
        } else if let hit = memory.removeValue(forKey: key) { return (hit, .hit) }
        if let pendingBuild = pendingBuilds[key] {
            if !storesForReuse, pendingBuild.storesForReuse { pendingBuilds[key] = nil }
            do {
                let bridge = try await pendingBuild.task.value
                if pendingBuilds[key]?.id == pendingBuild.id {
                    pendingBuilds[key] = nil
                    if storesForReuse, pendingBuild.storesForReuse {
                        memory.insert(bridge, for: key) { $0.stop() }
                    }
                }
                return (bridge, .pending)
            } catch {
                if pendingBuilds[key]?.id == pendingBuild.id { pendingBuilds[key] = nil }
                throw error
            }
        }
        let pendingBuild = PendingBuild(
            storesForReuse: storesForReuse, task: Task.detached(priority: .userInitiated) { try await builder() })
        pendingBuilds[key] = pendingBuild
        do {
            let bridge = try await pendingBuild.task.value
            if pendingBuilds[key]?.id == pendingBuild.id {
                pendingBuilds[key] = nil
                if storesForReuse { memory.insert(bridge, for: key) { $0.stop() } }
            }
            return (bridge, .miss)
        } catch {
            if pendingBuilds[key]?.id == pendingBuild.id { pendingBuilds[key] = nil }
            throw error
        }
    }
    func removeAll() {
        pendingBuilds.values.forEach { $0.task.cancel() }
        pendingBuilds.removeAll()
        memory.removeAll { $0.stop() }
    }
    func removeAll(containingAny mediaURLs: Set<String>) {
        guard !mediaURLs.isEmpty else { return }
        for key in Set(memory.entries.keys).union(pendingBuilds.keys)
        where HLSTimedCache<LocalHLSBridge>.keyMatches(key, mediaURLs: mediaURLs) {
            pendingBuilds.removeValue(forKey: key)?.task.cancel()
            memory.removeValue(forKey: key)?.stop()
        }
    }
}

actor HLSSourcePreferenceCache {
    static let shared = HLSSourcePreferenceCache()
    private let ttl: TimeInterval = 24 * 60 * 60
    private let sessionAvoidanceTTL: TimeInterval = 10 * 60
    private let maxCount = 256
    private let maxHostScoreCount = 192
    private let fileManager = FileManager.default
    private let storeURL, hostScoreStoreURL: URL
    private var entries: [String: Entry] = [:]
    private var hostScores: [String: HostScore] = [:]
    private var sessionAvoidance: [String: SessionAvoidance] = [:]
    private var hasLoadedStore = false
    private var persistTask: Task<Void, Never>?
    private var persistDirty = false
    init(directory: URL? = nil) {
        let defaultDirectory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let directory = directory ?? defaultDirectory
        // Old host-only observations have no reliable network attribution.
        storeURL = directory.appendingPathComponent("HLSSourcePreferenceCache-v2.json")
        hostScoreStoreURL = directory.appendingPathComponent("HLSSourceScores-v2.json")
    }
    func topPreferredHostOrigins(
        limit: Int = 2,
        networkClass: PlaybackEnvironment.NetworkClass = PlaybackEnvironment.current.networkClass
    ) -> [URL] {
        loadStoreIfNeeded()
        trimExpired()
        guard limit > 0 else { return [] }
        let now = Date()
        let prefix = "\(networkClass.rawValue)|"
        let rankedHosts = hostScores.compactMap { key, score -> (host: String, rankScore: Double)? in
            guard key.hasPrefix(prefix), score.successCount > 0 else { return nil }
            let host = String(key.dropFirst(prefix.count))
            guard !host.isEmpty else { return nil }
            if let avoidance = sessionAvoidance[hostScoreKey(host, networkClass: networkClass)],
                avoidance.expiresAt > now
            {
                return nil
            }
            return (host, score.rankScore)
        }.sorted { $0.rankScore < $1.rankScore }
        return rankedHosts.prefix(limit).compactMap { URL(string: "https://\($0.host)/") }
    }
    func preferredURLs(
        for urls: [URL], networkClass: PlaybackEnvironment.NetworkClass = PlaybackEnvironment.current.networkClass
    ) -> [URL] {
        loadStoreIfNeeded()
        trimExpired()
        guard urls.count > 1 else { return urls }
        let scoredURLs = urls.enumerated().map { index, url -> (index: Int, url: URL, score: Double?) in
            guard let host = url.host, let hostScore = hostScores[hostScoreKey(host, networkClass: networkClass)] else {
                return (index, url, nil)
            }
            return (index, url, hostScore.rankScore)
        }
        let urlsWithScores = scoredURLs.filter { $0.score != nil }
        if !urlsWithScores.isEmpty {
            let ordered = scoredURLs.sorted { lhs, rhs in
                let leftScore = lhs.score ?? HostScore.unmeasuredRankScore
                let rightScore = rhs.score ?? HostScore.unmeasuredRankScore
                if abs(leftScore - rightScore) > 0.01 { return leftScore < rightScore }
                if (lhs.score == nil) != (rhs.score == nil) { return lhs.index < rhs.index }
                return lhs.index < rhs.index
            }.map(\.url)
            return applyingCellularBiliTrafficCompatibility(
                to: demoteSessionAvoidedHosts(ordered, networkClass: networkClass), networkClass: networkClass)
        }
        guard let preferredURL = preferredURL(for: urls, networkClass: networkClass),
            let preferredIndex = urls.firstIndex(of: preferredURL), preferredIndex > 0 else {
            return applyingCellularBiliTrafficCompatibility(
                to: demoteSessionAvoidedHosts(urls, networkClass: networkClass), networkClass: networkClass)
        }
        var reordered = urls
        let preferred = reordered.remove(at: preferredIndex)
        reordered.insert(preferred, at: 0)
        return applyingCellularBiliTrafficCompatibility(
            to: demoteSessionAvoidedHosts(reordered, networkClass: networkClass), networkClass: networkClass)
    }
    private func applyingCellularBiliTrafficCompatibility(to urls: [URL], networkClass: PlaybackEnvironment.NetworkClass
    ) -> [URL] {
        guard CellularBiliTrafficCompatibility.currentState.isActive else { return urls }
        let availableURLs = urls.filter { !isSessionAvoided($0.host, networkClass: networkClass) }
        let avoidedURLs = urls.filter { isSessionAvoided($0.host, networkClass: networkClass) }
        return CellularBiliTrafficCompatibility.prioritizedURLsForCurrentEnvironment(availableURLs) + avoidedURLs
    }
    func recordPreferredURL(_ url: URL, for urls: [URL],
        networkClass: PlaybackEnvironment.NetworkClass = PlaybackEnvironment.current.networkClass) {
        loadStoreIfNeeded()
        guard urls.contains(url) else { return }
        let now = Date()
        entries[exactCacheKey(for: urls, networkClass: networkClass)] = Entry(
            preferredURLString: url.absoluteString, date: now)
        if let hostKey = hostCacheKey(for: urls, networkClass: networkClass) {
            entries[hostKey] = Entry(preferredURLString: url.absoluteString, date: now)
        }
        trimExpired()
        trimIfNeeded()
        persistDirty = true
        schedulePersist()
    }
    func recordResult(url: URL, for urls: [URL], elapsedMilliseconds: Double, bytes: Int64, succeeded: Bool,
        failureReason: String? = nil, failurePenaltyMultiplier: Int = 1, metricsID: String? = nil, title: String? = nil,
        networkClass: PlaybackEnvironment.NetworkClass = PlaybackEnvironment.current.networkClass) {
        loadStoreIfNeeded()
        guard urls.contains(url), let host = url.host else { return }
        let now = Date()
        var score = hostScores[hostScoreKey(host, networkClass: networkClass)] ?? HostScore()
        score.record(elapsedMilliseconds: elapsedMilliseconds, bytes: bytes, succeeded: succeeded, date: now)
        PlaybackURLPreferenceStore.shared.record(
            url: url, elapsedMilliseconds: elapsedMilliseconds, bytes: bytes, succeeded: succeeded,
            networkClass: networkClass)
        hostScores[hostScoreKey(host, networkClass: networkClass)] = score
        if succeeded {
            clearSessionAvoidance(for: host, networkClass: networkClass)
            entries[exactCacheKey(for: urls, networkClass: networkClass)] = Entry(
                preferredURLString: url.absoluteString, date: now)
            if let hostKey = hostCacheKey(for: urls, networkClass: networkClass) {
                entries[hostKey] = Entry(preferredURLString: url.absoluteString, date: now)
            }
        } else {
            markSessionAvoidedHost(
                host, reason: failureReason ?? "range-failed", penaltyMultiplier: max(failurePenaltyMultiplier, 1),
                metricsID: metricsID, title: title, networkClass: networkClass)
        }
        trimExpired()
        trimIfNeeded()
        trimHostScoresIfNeeded()
        persistDirty = true
        schedulePersist()
    }
    func recordFailure(url: URL, for urls: [URL], elapsedMilliseconds: Double, error: Error, metricsID: String? = nil,
        title: String? = nil, networkClass: PlaybackEnvironment.NetworkClass = PlaybackEnvironment.current.networkClass
    ) {
        guard HLSBridgeRemoteFailure.shouldRecordSourceFailure(error) else { return }
        recordResult(url: url, for: urls, elapsedMilliseconds: elapsedMilliseconds, bytes: 0, succeeded: false,
            failureReason: HLSBridgeRemoteFailure.sourceAvoidanceReason(for: error),
            failurePenaltyMultiplier: HLSBridgeRemoteFailure.sourceAvoidancePenaltyMultiplier(for: error),
            metricsID: metricsID, title: title, networkClass: networkClass)
    }
    func recordSessionAvoidance(host: String?, reason: String, metricsID: String?, title: String? = nil,
        networkClass: PlaybackEnvironment.NetworkClass = PlaybackEnvironment.current.networkClass) {
        loadStoreIfNeeded()
        guard let host else { return }
        markSessionAvoidedHost(
            host, reason: reason, penaltyMultiplier: 2, metricsID: metricsID, title: title, networkClass: networkClass)
    }
    func diagnostics(
        for urls: [URL], networkClass: PlaybackEnvironment.NetworkClass = PlaybackEnvironment.current.networkClass
    ) -> [HLSBridgeSourceDiagnosticsSnapshot] {
        loadStoreIfNeeded()
        trimExpired()
        let orderedURLs = preferredURLs(for: urls.removingDuplicates(), networkClass: networkClass)
        let now = Date()
        var seenHosts = Set<String>()
        return orderedURLs.enumerated().compactMap { index, url -> HLSBridgeSourceDiagnosticsSnapshot? in
            guard let host = normalizedHost(url.host), seenHosts.insert(host).inserted else { return nil }
            let score = hostScores[hostScoreKey(host, networkClass: networkClass)]
            let avoidance = sessionAvoidance[hostScoreKey(host, networkClass: networkClass)]
            let isAvoided = avoidance.map { $0.expiresAt > now } ?? false
            return HLSBridgeSourceDiagnosticsSnapshot(
                host: host, order: index + 1, averageMilliseconds: score.map { Int($0.averageMilliseconds.rounded()) },
                averageKilobytesPerSecond: Int((score?.averageKilobytesPerSecond ?? 0).rounded()),
                successCount: score?.successCount ?? 0, failureCount: score?.failureCount ?? 0,
                isSessionAvoided: isAvoided, avoidanceReason: isAvoided ? avoidance?.reason : nil,
                avoidanceExpiresAt: isAvoided ? avoidance?.expiresAt : nil)
        }
    }
    private func preferredURL(for urls: [URL], networkClass: PlaybackEnvironment.NetworkClass) -> URL? {
        let keys = [
            exactCacheKey(for: urls, networkClass: networkClass), hostCacheKey(for: urls, networkClass: networkClass),
        ].compactMap { $0 }
        for key in keys {
            guard let entry = entries[key], let url = URL(string: entry.preferredURLString) else { continue }
            if urls.contains(url) { return url }
            if let host = url.host, let matchingURL = urls.first(where: { $0.host == host }) { return matchingURL }
        }
        return nil
    }
    private func exactCacheKey(for urls: [URL], networkClass: PlaybackEnvironment.NetworkClass) -> String {
        "\(networkClass.performanceSampleKey)|exact|" + urls.map(\.absoluteString).joined(separator: "|")
    }
    private func hostCacheKey(for urls: [URL], networkClass: PlaybackEnvironment.NetworkClass) -> String? {
        let hosts = urls.compactMap(\.host)
        guard hosts.count > 1 else { return nil }
        return "\(networkClass.performanceSampleKey)|host|" + hosts.joined(separator: "|")
    }
    private func demoteSessionAvoidedHosts(_ urls: [URL], networkClass: PlaybackEnvironment.NetworkClass) -> [URL] {
        trimSessionAvoidance()
        guard !sessionAvoidance.isEmpty else { return urls }
        var preferred: [URL] = []
        var avoided: [URL] = []
        for url in urls {
            if isSessionAvoided(url.host, networkClass: networkClass) {
                avoided.append(url)
            } else { preferred.append(url) }
        }
        guard !preferred.isEmpty else { return urls }
        return preferred + avoided
    }
    private func markSessionAvoidedHost(
        _ host: String, reason: String, penaltyMultiplier: Int, metricsID: String?, title: String?,
        networkClass: PlaybackEnvironment.NetworkClass) {
        guard let host = normalizedHost(host) else { return }
        let key = hostScoreKey(host, networkClass: networkClass)
        trimSessionAvoidance()
        let existing = sessionAvoidance[key]
        let failureCount = min((existing?.failureCount ?? 0) + max(penaltyMultiplier, 1), 8)
        let penaltySeconds = min(sessionAvoidanceTTL, 90 + TimeInterval(failureCount) * 75)
        let expiresAt = Date().addingTimeInterval(penaltySeconds)
        sessionAvoidance[key] = SessionAvoidance(reason: reason, failureCount: failureCount, expiresAt: expiresAt)
        PlayerMetricsLog.logger.info(
            "hlsSourceSessionAvoid host=\(host, privacy: .public) network=\(networkClass.performanceSampleKey, privacy: .public) reason=\(reason, privacy: .public) failures=\(failureCount, privacy: .public) ttl=\(Int(penaltySeconds), privacy: .public)s"
        )
        if let metricsID {
            Task { @MainActor in
                PlayerMetricsLog.record(.network, metricsID: metricsID, title: title, message:
                        "sessionAvoid host=\(host) network=\(networkClass.performanceSampleKey) reason=\(reason) failures=\(failureCount) ttl=\(Int(penaltySeconds))s"
                )
            }
        }
    }
    private func clearSessionAvoidance(for host: String, networkClass: PlaybackEnvironment.NetworkClass) {
        guard let host = normalizedHost(host) else { return }
        let key = hostScoreKey(host, networkClass: networkClass)
        sessionAvoidance[key] = nil
    }
    private func isSessionAvoided(_ host: String?, networkClass: PlaybackEnvironment.NetworkClass) -> Bool {
        guard let host = normalizedHost(host) else { return false }
        let key = hostScoreKey(host, networkClass: networkClass)
        guard let avoidance = sessionAvoidance[key] else { return false }
        return avoidance.expiresAt > Date()
    }
    private func hostScoreKey(_ host: String, networkClass: PlaybackEnvironment.NetworkClass) -> String {
        "\(networkClass.performanceSampleKey)|\(host.lowercased())"
    }
    private func normalizedHost(_ host: String?) -> String? {
        let trimmed = host?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }
    private func trimSessionAvoidance() {
        let now = Date()
        sessionAvoidance = sessionAvoidance.filter { $0.value.expiresAt > now }
    }
    private func trimExpired() {
        let expiry = Date().addingTimeInterval(-ttl)
        entries = entries.filter { $0.value.date >= expiry }
        hostScores = hostScores.filter { $0.value.date >= expiry }
        trimSessionAvoidance()
    }
    private func trimIfNeeded() {
        guard entries.count > maxCount else { return }
        let keptKeys = Set(entries.sorted { $0.value.date > $1.value.date }.prefix(maxCount).map(\.key))
        entries = entries.filter { keptKeys.contains($0.key) }
    }
    private func trimHostScoresIfNeeded() {
        guard hostScores.count > maxHostScoreCount else { return }
        let keptKeys = Set(hostScores.sorted { $0.value.date > $1.value.date }.prefix(maxHostScoreCount).map(\.key))
        hostScores = hostScores.filter { keptKeys.contains($0.key) }
    }
    private func loadStoreIfNeeded() {
        guard !hasLoadedStore else { return }
        hasLoadedStore = true
        if let data = try? Data(contentsOf: storeURL),
            let persisted = try? JSONDecoder.bili.decode([String: Entry].self, from: data)
        { entries = persisted }
        if let data = try? Data(contentsOf: hostScoreStoreURL),
            let persistedScores = try? JSONDecoder.bili.decode([String: HostScore].self, from: data)
        { hostScores = persistedScores }
        trimExpired()
        trimIfNeeded()
        trimHostScoresIfNeeded()
    }
    nonisolated static let persistDebounceNanoseconds: UInt64 = 8_000_000_000
    private func schedulePersist() {
        guard persistTask == nil else { return }
        let actor = self
        let storeURL = storeURL
        let hostScoreStoreURL = hostScoreStoreURL
        let debounce = Self.persistDebounceNanoseconds
        persistTask = Task.detached(priority: .utility) {
            try? await Task.sleep(nanoseconds: debounce)
            guard !Task.isCancelled else { return }
            let entries = await actor.persistenceSnapshotForWrite()
            Self.writePersistedEntries(
                entries.entries, hostScores: entries.hostScores, to: storeURL, hostScoreStoreURL: hostScoreStoreURL)
            await actor.completePersist()
        }
    }
    func flushPendingPersist() {
        guard persistDirty || persistTask != nil else { return }
        persistTask?.cancel()
        persistTask = nil
        persistDirty = false
        Self.writePersistedEntries(
            entries, hostScores: hostScores, to: storeURL, hostScoreStoreURL: hostScoreStoreURL)
    }
    private func persistenceSnapshotForWrite() async -> PersistenceSnapshot {
        persistDirty = false
        return PersistenceSnapshot(entries: entries, hostScores: hostScores)
    }
    private func completePersist() async {
        persistTask = nil
        if persistDirty { schedulePersist() }
    }
    nonisolated private static func writePersistedEntries(
        _ entries: [String: Entry], hostScores: [String: HostScore], to storeURL: URL, hostScoreStoreURL: URL) {
        do {
            try FileManager.default.createDirectory(
                at: storeURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder.bili.encode(entries)
            try data.write(to: storeURL, options: .atomic)
            let scoreData = try JSONEncoder.bili.encode(hostScores)
            try scoreData.write(to: hostScoreStoreURL, options: .atomic)
        } catch {}
    }
    private struct PersistenceSnapshot: Sendable {
        let entries: [String: Entry]
        let hostScores: [String: HostScore]
    }
    private struct Entry: Codable, Sendable {
        let preferredURLString: String
        let date: Date
    }
    private struct SessionAvoidance: Sendable {
        var reason: String
        var failureCount: Int
        var expiresAt: Date
    }
    private struct HostScore: Codable, Sendable {
        var averageMilliseconds, averageKilobytesPerSecond: Double
        var successCount, failureCount: Int
        var date: Date
        init(averageMilliseconds: Double = 900, averageKilobytesPerSecond: Double = 0, successCount: Int = 0,
            failureCount: Int = 0, date: Date = .distantPast) {
            self.averageMilliseconds = averageMilliseconds
            self.averageKilobytesPerSecond = averageKilobytesPerSecond
            self.successCount = successCount
            self.failureCount = failureCount
            self.date = date
        }
        var rankScore: Double {
            let attempts = max(successCount + failureCount, 1)
            let failureRate = Double(failureCount) / Double(attempts)
            let throughputBonus = min(averageKilobytesPerSecond / 256.0, 300)
            return averageMilliseconds + failureRate * 900 - throughputBonus
        }
        static var unmeasuredRankScore: Double { 900 }
        mutating func record(elapsedMilliseconds: Double, bytes: Int64, succeeded: Bool, date: Date) {
            let boundedElapsed = min(max(elapsedMilliseconds, 10), 8_000)
            let alpha = successCount + failureCount == 0 ? 1.0 : 0.28
            averageMilliseconds = averageMilliseconds * (1 - alpha) + boundedElapsed * alpha
            if succeeded {
                successCount += 1
                if bytes > 0, boundedElapsed > 0 {
                    let kbps = (Double(bytes) / 1024.0) / max(boundedElapsed / 1000.0, 0.001)
                    let throughputAlpha = averageKilobytesPerSecond <= 0 ? 1.0 : 0.24
                    averageKilobytesPerSecond =
                        averageKilobytesPerSecond * (1 - throughputAlpha) + kbps * throughputAlpha
                }
            } else { failureCount += 1 }
            if successCount + failureCount > 80 {
                successCount = max(successCount / 2, succeeded ? 1 : 0)
                failureCount = failureCount / 2
            }
            self.date = date
        }
    }
}

nonisolated private final class LocalHLSSharedListenerHub: @unchecked Sendable {
    static let shared = LocalHLSSharedListenerHub()
    let queue = DispatchQueue(label: "cc.bili.local-hls-hub", qos: .userInitiated)
    private var listener: NWListener?
    private var listeningPort: UInt16?
    private var isStartingListener = false
    private var needsLivenessProbeBeforeReuse = false
    private var pendingReadyContinuations: [CheckedContinuation<UInt16, Error>] = []
    private var sessions: [String: LocalHLSProxyServer] = [:]
    private var activeConnections: [ObjectIdentifier: NWConnection] = [:]
    private var connectionSessionIDs: [ObjectIdentifier: String] = [:]

    static func isLoopbackPortAcceptingConnections(_ port: UInt16, timeoutMilliseconds: Int32 = 120) -> Bool {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { Darwin.close(fd) }
        let flags = Darwin.fcntl(fd, F_GETFL, 0)
        if flags >= 0 {
            _ = Darwin.fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let connectResult = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if connectResult == 0 { return true }
        guard errno == EINPROGRESS else { return false }
        var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
        let pollResult = Darwin.poll(&pfd, 1, timeoutMilliseconds)
        guard pollResult > 0, (pfd.revents & Int16(POLLOUT)) != 0 else { return false }
        var socketError: Int32 = 0
        var errorLength = socklen_t(MemoryLayout<Int32>.size)
        let optResult = Darwin.getsockopt(fd, SOL_SOCKET, SO_ERROR, &socketError, &errorLength)
        return optResult == 0 && socketError == 0
    }

    func prewarm() {
        Task.detached(priority: .utility) {
            _ = try? await self.ensureListeningPort()
        }
    }

    func handleAppDidEnterBackground() {
        queue.async {
            self.needsLivenessProbeBeforeReuse = true
            if self.sessions.isEmpty {
                self.teardownListenerLocked(error: CancellationError(), cancelsConnections: true)
            }
        }
    }

    func handleAppWillEnterForeground() {
        queue.async {
            self.needsLivenessProbeBeforeReuse = true
            if self.sessions.isEmpty {
                self.teardownListenerLocked(error: CancellationError(), cancelsConnections: true)
                self.prewarm()
            }
        }
    }

    func markNeedsLivenessProbe() {
        queue.async {
            self.needsLivenessProbeBeforeReuse = true
        }
    }

    func resetListener(reason: String) {
        queue.async {
            PlayerMetricsLog.logger.info("hlsProxySharedListenerReset reason=\(reason, privacy: .public)")
            self.teardownListenerLocked(error: CancellationError(), cancelsConnections: true)
        }
    }

    func resetListenerAndWait(reason: String) async {
        await withCheckedContinuation { continuation in
            queue.async {
                PlayerMetricsLog.logger.info("hlsProxySharedListenerReset reason=\(reason, privacy: .public)")
                self.teardownListenerLocked(error: CancellationError(), cancelsConnections: true)
                continuation.resume()
            }
        }
    }

    func debugSnapshot() -> (port: UInt16?, sessionCount: Int, needsProbe: Bool) {
        queue.sync {
            (listeningPort, sessions.count, needsLivenessProbeBeforeReuse)
        }
    }

    private func teardownListenerLocked(error: Error?, cancelsConnections: Bool) {
        let oldListener = self.listener
        self.listener = nil
        self.listeningPort = nil
        self.isStartingListener = false
        self.needsLivenessProbeBeforeReuse = false
        oldListener?.stateUpdateHandler = nil
        oldListener?.newConnectionHandler = nil
        oldListener?.cancel()
        if cancelsConnections {
            let connections = Array(self.activeConnections.values)
            self.activeConnections.removeAll()
            self.connectionSessionIDs.removeAll()
            connections.forEach { $0.cancel() }
        }
        if let error {
            self.failPendingContinuations(error)
        }
    }

    func ensureListeningPort() async throws -> UInt16 {
        let probeCandidate: UInt16? = await withCheckedContinuation { continuation in
            queue.async {
                if let port = self.listeningPort, self.needsLivenessProbeBeforeReuse {
                    continuation.resume(returning: port)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
        var probeIsAlive: Bool?
        if let port = probeCandidate {
            probeIsAlive = await Task.detached(priority: .userInitiated) {
                Self.isLoopbackPortAcceptingConnections(port)
            }.value
        }
        return try await withCheckedThrowingContinuation { continuation in
            queue.async {
                if let probedPort = probeCandidate, let isAlive = probeIsAlive, self.listeningPort == probedPort {
                    if isAlive {
                        self.needsLivenessProbeBeforeReuse = false
                    } else {
                        PlayerMetricsLog.logger.error(
                            "hlsProxySharedListenerDefunct port=\(probedPort, privacy: .public)")
                        self.teardownListenerLocked(error: nil, cancelsConnections: true)
                    }
                }
                if let listeningPort = self.listeningPort {
                    continuation.resume(returning: listeningPort)
                    return
                }
                self.pendingReadyContinuations.append(continuation)
                guard !self.isStartingListener else { return }
                do {
                    let listener = try NWListener(using: HLSLoopbackEndpointPolicy.tcpListenerParameters(), on: .any)
                    self.listener = listener
                    self.isStartingListener = true
                    listener.stateUpdateHandler = { [weak self] state in
                        guard let self, self.listener === listener else { return }
                        switch state {
                        case .ready:
                            guard let port = listener.port?.rawValue else {
                                self.teardownListenerLocked(
                                    error: PlayerEngineError.unsupportedMedia, cancelsConnections: true)
                                return
                            }
                            self.listeningPort = port
                            self.isStartingListener = false
                            self.needsLivenessProbeBeforeReuse = false
                            let waiters = self.pendingReadyContinuations
                            self.pendingReadyContinuations.removeAll()
                            waiters.forEach { $0.resume(returning: port) }
                        case .waiting(let error):
                            PlayerMetricsLog.logger.error(
                                "hlsProxySharedListenerWaiting error=\(error.localizedDescription, privacy: .public)")
                            self.teardownListenerLocked(error: error, cancelsConnections: true)
                        case .failed(let error):
                            PlayerMetricsLog.logger.error(
                                "hlsProxySharedListenerFailed error=\(error.localizedDescription, privacy: .public)")
                            self.teardownListenerLocked(error: error, cancelsConnections: true)
                        case .cancelled:
                            self.teardownListenerLocked(error: CancellationError(), cancelsConnections: false)
                        default:
                            break
                        }
                    }
                    listener.newConnectionHandler = { [weak self] connection in
                        self?.handleConnection(connection)
                    }
                    listener.start(queue: self.queue)
                } catch {
                    self.teardownListenerLocked(error: error, cancelsConnections: false)
                }
            }
        }
    }

    func registerSession(_ server: LocalHLSProxyServer, sessionID: String) async throws -> URL {
        let port = try await ensureListeningPort()
        guard let baseURL = LocalHLSSessionPathRouter.baseURL(port: port, sessionID: sessionID) else {
            throw PlayerEngineError.unsupportedMedia
        }
        queue.sync {
            sessions[sessionID] = server
        }
        return baseURL
    }

    func registerSessionSynchronouslyIfReady(_ server: LocalHLSProxyServer, sessionID: String) -> URL? {
        queue.sync {
            guard let port = listeningPort, !needsLivenessProbeBeforeReuse,
                let baseURL = LocalHLSSessionPathRouter.baseURL(port: port, sessionID: sessionID)
            else { return nil }
            sessions[sessionID] = server
            return baseURL
        }
    }

    func unregisterSession(sessionID: String) {
        queue.async {
            self.sessions[sessionID] = nil
            let matchingIDs = self.connectionSessionIDs.compactMap { id, owner in
                owner == sessionID ? id : nil
            }
            for id in matchingIDs {
                self.connectionSessionIDs[id] = nil
                if let connection = self.activeConnections.removeValue(forKey: id) {
                    connection.cancel()
                }
            }
        }
    }

    func isConnectionActive(_ identifier: ObjectIdentifier) -> Bool {
        activeConnections[identifier] != nil
    }

    func resumeKeepAlive(connection: NWConnection, trailingData: Data) {
        queue.async {
            guard self.isConnectionActive(ObjectIdentifier(connection)) else {
                connection.cancel()
                return
            }
            self.continueReceiving(from: connection, bufferedData: trailingData)
        }
    }

    private func failPendingContinuations(_ error: Error) {
        let waiters = pendingReadyContinuations
        pendingReadyContinuations.removeAll()
        waiters.forEach { $0.resume(throwing: error) }
    }

    private func handleConnection(_ connection: NWConnection) {
        guard HLSLoopbackEndpointPolicy.allows(connection.endpoint) else {
            PlayerMetricsLog.logger.error(
                "hlsProxyRejectedNonLoopback endpoint=\(String(describing: connection.endpoint), privacy: .private)")
            connection.cancel()
            return
        }
        let identifier = ObjectIdentifier(connection)
        activeConnections[identifier] = connection
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .cancelled, .failed:
                self?.queue.async { [weak self] in
                    guard let self else { return }
                    self.activeConnections[identifier] = nil
                    let sessionID = self.connectionSessionIDs.removeValue(forKey: identifier)
                    if let sessionID, let session = self.sessions[sessionID] {
                        session.cancelActiveRequest(for: identifier)
                    }
                    #if DEBUG
                        for session in self.sessions.values {
                            session.recoveryScope.connectionClosed(identifier)
                        }
                    #endif
                }
            default:
                break
            }
        }
        connection.start(queue: queue)
        receiveRequest(from: connection, accumulatedData: Data())
    }

    private func receiveRequest(from connection: NWConnection, accumulatedData: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) {
            [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }
            if error != nil {
                connection.cancel()
                return
            }
            var requestData = accumulatedData
            if let data { requestData.append(data) }
            if let headerEndRange = requestData.range(of: Data("\r\n\r\n".utf8)) {
                let singleRequestData = Data(requestData[..<headerEndRange.upperBound])
                let trailingData = Data(requestData[headerEndRange.upperBound...])
                self.dispatchRequest(to: connection, requestData: singleRequestData, trailingData: trailingData)
            } else if isComplete && requestData.isEmpty {
                connection.cancel()
            } else if isComplete || requestData.count > 64 * 1024 {
                self.sendHubError(400, reason: "Bad Request", to: connection)
            } else {
                self.receiveRequest(from: connection, accumulatedData: requestData)
            }
        }
    }

    private func continueReceiving(from connection: NWConnection, bufferedData: Data) {
        guard isConnectionActive(ObjectIdentifier(connection)) else {
            connection.cancel()
            return
        }
        if let headerEndRange = bufferedData.range(of: Data("\r\n\r\n".utf8)) {
            let singleRequestData = Data(bufferedData[..<headerEndRange.upperBound])
            let remainingData = Data(bufferedData[headerEndRange.upperBound...])
            dispatchRequest(to: connection, requestData: singleRequestData, trailingData: remainingData)
            return
        }
        receiveRequest(from: connection, accumulatedData: bufferedData)
    }

    private func dispatchRequest(to connection: NWConnection, requestData: Data, trailingData: Data = Data()) {
        guard let request = HLSProxyRequest(data: requestData) else {
            PlayerMetricsLog.logger.error("hlsProxyBadRequest")
            sendHubError(400, reason: "Bad Request", to: connection)
            return
        }
        guard let routed = LocalHLSSessionPathRouter.split(path: request.path),
            let session = sessions[routed.sessionID], !session.isSessionClosed
        else {
            sendHubError(404, reason: "Not Found", to: connection)
            return
        }
        connectionSessionIDs[ObjectIdentifier(connection)] = routed.sessionID
        session.handleRoutedRequest(request, relativePath: routed.relativePath, connection: connection, trailingData: trailingData)
    }

    private func sendHubError(_ statusCode: Int, reason: String, to connection: NWConnection) {
        let errorResponse = HLSProxyHTTPResponseBuilder.errorResponse(statusCode: statusCode, reason: reason)
        var response = HLSProxyHTTPResponse(
            statusLine: errorResponse.response.statusLine, headers: errorResponse.response.headers
        ).headerData
        response.append(errorResponse.body)
        connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
    }
}

nonisolated private final class LocalHLSProxyServer: @unchecked Sendable {
    nonisolated final class RemoteDownloadStats: @unchecked Sendable {
        struct Snapshot {
            let bytes, active, peak: Int
        }
        private struct State {
            var bytes = 0
            var active = 0
            var peak = 0
        }
        private let lock = OSAllocatedUnfairLock(initialState: State())
        nonisolated func started() {
            lock.withLock {
                $0.active += 1
                $0.peak = max($0.peak, $0.active)
            }
        }
        nonisolated func finished(bytes: Int) {
            lock.withLock {
                $0.active = max(0, $0.active - 1)
                $0.bytes += max(bytes, 0)
            }
        }
        nonisolated func snapshot() -> Snapshot {
            lock.withLock { Snapshot(bytes: $0.bytes, active: $0.active, peak: $0.peak) }
        }
    }
    nonisolated let downloadStats = RemoteDownloadStats()
    #if DEBUG
        let recoveryScope = RecoveryRangeScope()
    #endif
    nonisolated private static let maxStreamingCacheBytes: Int64 = 24 * 1024 * 1024
    nonisolated(unsafe) private var headers: [String: String]
    nonisolated(unsafe) private var metricsID: String?
    private let sessionID = String(UUID().uuidString.prefix(8))
    private let hub = LocalHLSSharedListenerHub.shared
    private let queue: DispatchQueue
    private let failureStore = HLSProxyFailureStore()
    nonisolated(unsafe) private var remoteFailureHandler: HLSRemoteFailureHandler?
    nonisolated(unsafe) private var routes: [String: HLSProxyRoute] = [:]
    nonisolated(unsafe) private var isStarted = false
    nonisolated(unsafe) private var isClosed = false
    nonisolated var isSessionClosed: Bool { isClosed }
    nonisolated(unsafe) private var totalRequestCount = 0
    nonisolated(unsafe) private var manifestRequestCount = 0
    // 启动期（首帧前）让任意媒体段（含恢复位置 segment-N）都享受 CDN 对冲；
    // 首帧后切换为实时 Deadline 感知模式，仅在 Seek 或低缓冲/高倍速即将追上缓冲边界时精准救场。
    private struct ActiveRequestRegistry {
        var isClosed = false
        var tasks: [ObjectIdentifier: (id: UUID, task: Task<Void, Never>)] = [:]
        var finishedBeforeRegister = Set<UUID>()
    }
    nonisolated private let activeRequests = OSAllocatedUnfairLock(initialState: ActiveRequestRegistry())
    nonisolated private let startupMediaHedgeState = OSAllocatedUnfairLock(initialState: true)
    nonisolated private let startupStreamingPrefetchSlot = HLSStartupPrefetchedStreamSlot()
    nonisolated private let playbackTransferState = OSAllocatedUnfairLock(
        initialState: HLSPlaybackTransferSnapshot.startupDefault)
    nonisolated var isStartupMediaHedgeActive: Bool { startupMediaHedgeState.withLock { $0 } }
    nonisolated func installStartupStreamingPrefetch(_ prefetch: HLSStartupPrefetchedStream) {
        guard !isClosed else {
            prefetch.cancelIfUnclaimed()
            return
        }
        startupStreamingPrefetchSlot.install(prefetch)
    }
    nonisolated func endStartupMediaHedge() {
        startupMediaHedgeState.withLock { $0 = false }
        startupStreamingPrefetchSlot.cancelIfUnclaimed()
        playbackTransferState.withLock { state in
            state = HLSPlaybackTransferSnapshot(
                bufferAheadSeconds: state.bufferAheadSeconds,
                playbackRate: state.playbackRate,
                isSeeking: state.isSeeking,
                isStartupPending: false,
                updatedAt: CACurrentMediaTime())
        }
    }
    nonisolated func updatePlaybackTransferState(bufferAheadSeconds: Double, playbackRate: Double, isSeeking: Bool) {
        let isStartupPending = startupMediaHedgeState.withLock { $0 }
        playbackTransferState.withLock { state in
            state = HLSPlaybackTransferSnapshot(
                bufferAheadSeconds: max(bufferAheadSeconds, 0),
                playbackRate: max(playbackRate, 0.5),
                isSeeking: isSeeking,
                isStartupPending: isStartupPending,
                updatedAt: CACurrentMediaTime())
        }
    }
    nonisolated func playbackTransferSnapshot() -> HLSPlaybackTransferSnapshot {
        playbackTransferState.withLock { $0 }
    }
    nonisolated private init(headers: [String: String], metricsID: String?, onRemoteFailure: HLSRemoteFailureHandler?)
        throws {
        self.headers = headers
        self.metricsID = metricsID
        self.remoteFailureHandler = onRemoteFailure
        self.queue = hub.queue
    }
    nonisolated private func registerActiveRequestTask(
        _ task: Task<Void, Never>, connectionID: ObjectIdentifier, requestID: UUID
    ) {
        let action = activeRequests.withLock { state -> (cancelNew: Bool, previousTask: Task<Void, Never>?) in
            if state.finishedBeforeRegister.remove(requestID) != nil {
                return (false, nil)
            }
            if state.isClosed {
                return (true, nil)
            }
            let previous = state.tasks.updateValue((id: requestID, task: task), forKey: connectionID)?.task
            return (false, previous)
        }
        action.previousTask?.cancel()
        if action.cancelNew { task.cancel() }
    }
    nonisolated private func finishActiveRequestTask(connectionID: ObjectIdentifier, requestID: UUID) {
        activeRequests.withLock { state in
            if let existing = state.tasks[connectionID] {
                if existing.id == requestID {
                    state.tasks.removeValue(forKey: connectionID)
                }
            } else if !state.isClosed {
                state.finishedBeforeRegister.insert(requestID)
            }
        }
    }
    nonisolated func cancelActiveRequest(for connectionID: ObjectIdentifier) {
        let task = activeRequests.withLock { state -> Task<Void, Never>? in
            state.tasks.removeValue(forKey: connectionID)?.task
        }
        task?.cancel()
    }
    nonisolated private func cancelAllActiveRequests() {
        let tasks = activeRequests.withLock { state -> [Task<Void, Never>] in
            state.isClosed = true
            let all = state.tasks.values.map(\.task)
            state.tasks.removeAll(keepingCapacity: false)
            state.finishedBeforeRegister.removeAll(keepingCapacity: false)
            return all
        }
        tasks.forEach { $0.cancel() }
    }
    deinit {
        cancelAllActiveRequests()
        startupStreamingPrefetchSlot.cancelIfUnclaimed()
        hub.unregisterSession(sessionID: sessionID)
    }
    nonisolated func stop() {
        cancelAllActiveRequests()
        startupStreamingPrefetchSlot.cancelIfUnclaimed()
        queue.async { [weak self] in
            guard let self else { return }
            if !self.isClosed, self.isStarted {
                PlayerMetricsLog.logger.info(
                    "[DASH-HLS] localhost requests total=\(self.totalRequestCount, privacy: .public) manifests=\(self.manifestRequestCount, privacy: .public)"
                )
            }
            self.isClosed = true
            self.isStarted = false
            self.startupStreamingPrefetchSlot.cancelIfUnclaimed()
            self.routes.removeAll(keepingCapacity: false)
            self.hub.unregisterSession(sessionID: self.sessionID)
        }
    }
    nonisolated static func make(
        headers: [String: String], metricsID: String? = nil, onRemoteFailure: HLSRemoteFailureHandler? = nil
    ) throws -> LocalHLSProxyServer {
        try LocalHLSProxyServer(headers: headers, metricsID: metricsID, onRemoteFailure: onRemoteFailure)
    }
    nonisolated func updateMetricsID(_ metricsID: String?) {
        queue.async { [weak self] in self?.metricsID = metricsID }
    }
    nonisolated func requestCountSnapshot() -> (total: Int, manifests: Int) {
        queue.sync { (totalRequestCount, manifestRequestCount) }
    }
    nonisolated func updateHeaders(_ headers: [String: String]) {
        queue.async { [weak self] in self?.headers = headers }
    }
    nonisolated func updateRemoteFailureHandler(_ handler: HLSRemoteFailureHandler?) {
        queue.async { [weak self] in self?.remoteFailureHandler = handler }
    }
    nonisolated func recentRemoteFailureReason() -> HLSBridgeFailureReason? { failureStore.recentReason() }
    nonisolated private func notifyRemoteFailure(_ reason: HLSBridgeFailureReason) {
        guard let remoteFailureHandler else { return }
        Task { @MainActor in remoteFailureHandler(reason) }
    }
    nonisolated func start(renderPlaylists: @escaping @Sendable (URL) -> HLSBridgeRenderedPlaylists) async throws
        -> HLSBridgeRenderedPlaylists {
        let baseURL = try await hub.registerSession(self, sessionID: sessionID)
        let renderedPlaylists = renderPlaylists(baseURL)
        return try queue.sync {
            guard !isClosed, !isStarted else { throw PlayerEngineError.unsupportedMedia }
            isStarted = true
            routes = renderedPlaylists.routes
            return renderedPlaylists
        }
    }
    nonisolated func startSynchronouslyIfReady(
        renderPlaylists: (URL) -> HLSBridgeRenderedPlaylists
    ) -> HLSBridgeRenderedPlaylists? {
        guard let baseURL = hub.registerSessionSynchronouslyIfReady(self, sessionID: sessionID) else { return nil }
        let renderedPlaylists = renderPlaylists(baseURL)
        return queue.sync {
            guard !isClosed, !isStarted else { return nil }
            isStarted = true
            routes = renderedPlaylists.routes
            return renderedPlaylists
        }
    }
    nonisolated private func continueReceiving(from connection: NWConnection, bufferedData: Data) {
        hub.resumeKeepAlive(connection: connection, trailingData: bufferedData)
    }
    nonisolated func handleRoutedRequest(
        _ originalRequest: HLSProxyRequest, relativePath: String, connection: NWConnection,
        trailingData: Data = Data()
    ) {
        let request = originalRequest
        let connectionID = ObjectIdentifier(connection)
        let requestStart = CACurrentMediaTime()
        guard request.method == "GET" || request.method == "HEAD" else {
            PlayerMetricsLog.logger.error(
                "hlsProxyMethodRejected method=\(request.method, privacy: .public) path=\(relativePath, privacy: .public)"
            )
            sendError(405, reason: "Method Not Allowed", to: connection)
            return }
        guard let route = routes[relativePath] else {
            PlayerMetricsLog.logger.error(
                "hlsProxyRouteMiss method=\(request.method, privacy: .public) path=\(request.path, privacy: .public)")
            sendError(404, reason: "Not Found", to: connection)
            return }
        totalRequestCount += 1
        if request.path.hasSuffix(".m3u8") { manifestRequestCount += 1 }
        switch route {
        case .data(let data, let contentType): PlayerMetricsLog.logger.debug(
                "hlsProxyServeData method=\(request.method, privacy: .public) path=\(request.path, privacy: .public) type=\(contentType, privacy: .public) bytes=\(data.count, privacy: .public)"
            )
            sendData(data, contentType: contentType, request: request, to: connection,
                closesConnection: request.shouldCloseConnection, trailingData: trailingData)
            Task.detached(priority: .utility) { [metricsID] in
                await HLSProxyStartupMetrics.shared.record(metricsID: metricsID, path: request.path, bytes: data.count,
                    elapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: requestStart), source: "data")
            }
        case .remoteByteRange(let url, let fallbackURLs, let sourceRange, let contentType, let transform,
            let bandwidth):
            let requestID = UUID()
            let task = Task.detached(priority: .userInitiated) { [headers] in
                defer { self.finishActiveRequestTask(connectionID: connectionID, requestID: requestID) }
                await self.serveRemoteByteRange(
                    url: url, fallbackURLs: fallbackURLs, sourceRange: sourceRange, contentType: contentType,
                    transform: transform, trackBitrateBps: bandwidth, request: request, headers: headers,
                    connectionID: connectionID, to: connection, trailingData: trailingData)
            }
            registerActiveRequestTask(task, connectionID: connectionID, requestID: requestID)
        }
    }
    nonisolated private func enqueueSendData(
        _ data: Data, contentType: String, request: HLSProxyRequest, totalLength: Int64, servedRange: HTTPByteRange?,
        connectionID: ObjectIdentifier, to connection: NWConnection, trailingData: Data) {
        queue.async {
            guard self.isConnectionActive(connectionID) else {
                connection.cancel()
                return
            }
            self.sendData(
                data, contentType: contentType, request: request, totalLength: totalLength, servedRange: servedRange,
                to: connection, closesConnection: request.shouldCloseConnection, trailingData: trailingData)
        }
    }
    nonisolated private func continueConnectionIfKeptAlive(
        _ keptAlive: Bool, connectionID: ObjectIdentifier, connection: NWConnection, trailingData: Data) {
        guard keptAlive else { return }
        queue.async { [weak self] in
            guard let self, self.isConnectionActive(connectionID) else {
                connection.cancel()
                return }
            self.continueReceiving(from: connection, bufferedData: trailingData)
        }
    }
    nonisolated private func recordProxyRangeMetrics(
        path: String, cacheSource: String, startupSource: String?, bytes: Int, elapsedMilliseconds: Double,
        traceSource: String? = nil, traceBytes: Int? = nil, cdnHost: String? = nil, includesTraceElapsed: Bool = true
    ) async {
        await HLSProxyCacheMetrics.shared.record(metricsID: metricsID, path: path, source: cacheSource, bytes: bytes,
            elapsedMilliseconds: elapsedMilliseconds)
        if let startupSource {
            await HLSProxyStartupMetrics.shared.record(
                metricsID: metricsID, path: path, bytes: bytes, elapsedMilliseconds: elapsedMilliseconds,
                source: startupSource)
        }
        #if DEBUG
            if let traceSource, let media = Self.startupRangeLabel(for: path), let metricsID {
                var fields = ["source": traceSource, "bytes": String(traceBytes ?? bytes)]
                if let cdnHost {
                    fields["cdn"] = RelatedPrefetchDiagnostics.cdnHostLabel(cdnHost)
                } else { fields["ttfbMs"] = "-" }
                if includesTraceElapsed { fields["elapsedMs"] = String(format: "%.1f", elapsedMilliseconds) }
                PlayerMetricsLog.enqueueStartupTraceEvent(
                    metricsID: metricsID, event: "\(media)RangeComplete", fields: fields, kind: .manifestStage)
            }
        #endif
    }
    nonisolated private func serveRemoteByteRange(
        url: URL, fallbackURLs: [URL], sourceRange: HTTPByteRange, contentType: String,
        transform: HLSMediaSegmentTransform?, trackBitrateBps: Int = 0, request: HLSProxyRequest,
        headers: [String: String], connectionID: ObjectIdentifier, to connection: NWConnection,
        trailingData: Data = Data()) async {
        let start = CACurrentMediaTime()
        let resolvedRange = request.range?.clamped(toLength: sourceRange.length)
        let fetchRange: HTTPByteRange = if transform != nil {
                sourceRange
            } else if let resolvedRange {
                HTTPByteRange(start: sourceRange.start + resolvedRange.start,
                    endInclusive: sourceRange.start + resolvedRange.endInclusive)
            } else { sourceRange }
        let sourceURLs = ([url] + fallbackURLs).removingDuplicates()
        if request.path.contains("/media/video/segment-"), !request.path.contains("/segment-0.m4s") {
            startupStreamingPrefetchSlot.cancelIfUnclaimed()
        }
        #if DEBUG
            let recoveryTicket = recoveryScope.begin(identity: RecoveryRangeScope.identity(
                    url: url, track: request.path.contains("/media/audio/") ? "audio" : "video", range: fetchRange),
                origin: "player")
            let recoveryRequestID = recoveryTicket?.requestID
            recoveryScope.associateConnection(connectionID, requestID: recoveryRequestID)
            defer { recoveryScope.event(recoveryTicket, "rangeEnded") }
            if let media = Self.startupRangeLabel(for: request.path), let metricsID {
                PlayerMetricsLog.enqueueStartupTraceEvent(metricsID: metricsID, event: "\(media)RangeRequested",
                    fields: ["source": "pending", "requestedBytes": String(fetchRange.length),
                        "cdn": RelatedPrefetchDiagnostics.cdnHostLabel(url.host),
                        "rangeKind": request.path.hasSuffix("/init.mp4") ? "initialization"
                            : (request.path.contains("/segment-0.m4s") ? "firstMediaSegment" : "other"),
                    ], kind: .manifestStage)
            }
        #else
            let recoveryRequestID: String? = nil
        #endif
        let startupMetricsID = metricsID
        if let cached = await cachedRange(fetchRange, sourceURLs: sourceURLs, transform: transform) {
            #if DEBUG
                recoveryScope.event(recoveryTicket, "rangeFirstByte", source: "cache", bytes: cached.count)
                recoveryScope.event(recoveryTicket, "rangeComplete", source: "cache", bytes: cached.count)
            #endif
            let responseData = responseData(from: cached, servedRange: resolvedRange, transform: transform)
            let elapsedMilliseconds = PlayerMetricsLog.elapsedMilliseconds(since: start)
            PlayerMetricsLog.logger.info(
                "hlsProxyRangeCacheHit path=\(request.path, privacy: .public) bytes=\(responseData.count, privacy: .public) elapsedMs=\(elapsedMilliseconds, format: .fixed(precision: 1), privacy: .public)"
            )
            await recordProxyRangeMetrics(
                path: request.path, cacheSource: "cache", startupSource: "cache", bytes: responseData.count,
                elapsedMilliseconds: elapsedMilliseconds, traceSource: "mediaCache")
            enqueueSendData(responseData, contentType: contentType, request: request, totalLength: sourceRange.length,
                servedRange: resolvedRange, connectionID: connectionID, to: connection, trailingData: trailingData)
            return }
        do {
            let fetchStart = CACurrentMediaTime()
            let transferSnapshot = playbackTransferSnapshot()
            let isAudioRequest = request.path.contains("/media/audio/")
            let requestPriority: HLSRequestPriorityScheduler.PriorityClass =
                request.path.hasSuffix("/init.mp4") ? .critical : .urgent
            downloadStats.started()
            defer { downloadStats.finished(bytes: Int(clamping: fetchRange.length)) }
            if shouldStreamRemoteRange(request: request, range: fetchRange, transform: transform) {
                try await HLSRequestPriorityScheduler.shared.withPermit(
                    priority: requestPriority, isAudio: isAudioRequest,
                    deadlineSeconds: transferSnapshot.effectiveDeadlineSeconds
                ) {
                    #if DEBUG
                        try await RecoveryRangeTaskContext.$current.withValue(recoveryTicket.map { .init(ticket: $0) }) {
                            try await streamRemoteByteRange(
                                fetchRange, from: sourceURLs, primaryURL: url, contentType: contentType,
                                transform: transform, trackBitrateBps: trackBitrateBps, request: request,
                                headers: headers, totalLength: sourceRange.length, servedRange: resolvedRange,
                                connectionID: connectionID, to: connection, trailingData: trailingData,
                                recoveryRequestID: recoveryRequestID)
                        }
                    #else
                        try await streamRemoteByteRange(
                            fetchRange, from: sourceURLs, primaryURL: url, contentType: contentType,
                            transform: transform, trackBitrateBps: trackBitrateBps, request: request,
                            headers: headers, totalLength: sourceRange.length, servedRange: resolvedRange,
                            connectionID: connectionID, to: connection, trailingData: trailingData,
                            recoveryRequestID: recoveryRequestID)
                    #endif
                }
                PlayerMetricsLog.logger.info(
                    "hlsProxyRangeStreamed path=\(request.path, privacy: .public) bytes=\(fetchRange.length, privacy: .public) elapsedMs=\(PlayerMetricsLog.elapsedMilliseconds(since: fetchStart), format: .fixed(precision: 1), privacy: .public)"
                )
                return }
            let fetchStrategy = startupFetchStrategy(
                for: request.path, sourceURLCount: sourceURLs.count, isAudio: isAudioRequest,
                transferSnapshot: transferSnapshot)
            let isStartupCritical = Self.isStartupCriticalMediaPath(request.path)
            let fetchEnvironment = PlaybackEnvironment.current
            let remoteRequestPolicy: HLSRemoteByteRangeRequestPolicy
            if isStartupCritical && !fetchEnvironment.shouldPreferConservativePlayback {
                remoteRequestPolicy = .startupIndex(urlCount: sourceURLs.count)
            } else if isStartupCritical, LocalHLSBridge.allowsCellularStartupTailRescue(environment: fetchEnvironment) {
                remoteRequestPolicy = .cellularStartupIndex(urlCount: sourceURLs.count)
            } else {
                remoteRequestPolicy = .default(for: fetchRange)
            }
            let fetchPolicy = HLSBootstrapFetchPolicy(
                fetchStrategy: fetchStrategy, remoteRequestPolicy: remoteRequestPolicy)
            let fetchedData: Data = try await HLSRequestPriorityScheduler.shared.withPermit(
                priority: requestPriority, isAudio: isAudioRequest,
                deadlineSeconds: transferSnapshot.effectiveDeadlineSeconds
            ) {
                #if DEBUG
                    let rangeLabel = Self.startupRangeLabel(for: request.path)
                    let onFirstByte: (@Sendable (URL, Int, Double, CFTimeInterval) async -> Void)? = {
                        [recoveryScope] sourceURL, count, ttfb, at in
                        recoveryScope.event(
                            recoveryTicket, "rangeFirstByte", source: "network", bytes: count, host: sourceURL.host, at: at)
                        if let rangeLabel, let startupMetricsID {
                            PlayerMetricsLog.enqueueStartupTraceEvent(
                                metricsID: startupMetricsID, event: "\(rangeLabel)FirstByte", fields: [
                                    "source": "network", "cdn": RelatedPrefetchDiagnostics.cdnHostLabel(sourceURL.host),
                                    "firstByteCount": String(count), "ttfbMs": String(format: "%.1f", ttfb),
                                ], kind: .manifestStage, at: at)
                        }
                    }
                    let onComplete: (@Sendable (VideoRangeCacheFetchSource, URL, Int, Double) async -> Void)? = {
                        [recoveryScope] source, sourceURL, count, elapsed in
                        recoveryScope.event(recoveryTicket, "rangeComplete",
                            source: source == .cache ? "cache" : source == .pending ? "joined" : "network", bytes: count,
                            host: sourceURL.host)
                        if let rangeLabel, let startupMetricsID {
                            let sourceLabel = source == .remote ? "network" : (source == .cache ? "memoryCache" : "joined")
                            PlayerMetricsLog.enqueueStartupTraceEvent(
                                metricsID: startupMetricsID, event: "\(rangeLabel)RangeComplete", fields: [
                                    "source": sourceLabel, "cdn": RelatedPrefetchDiagnostics.cdnHostLabel(sourceURL.host),
                                    "bytes": String(count), "elapsedMs": String(format: "%.1f", elapsed),
                                ], kind: .manifestStage)
                        }
                    }
                    return try await RecoveryRangeTaskContext.$current.withValue(
                        recoveryTicket.map { .init(ticket: $0) }) {
                        try await LocalHLSBridge.fetchByteRange(fetchRange, from: sourceURLs, headers: headers,
                            policy: fetchPolicy, onFirstByte: onFirstByte, onComplete: onComplete)
                    }
                #else
                    return try await LocalHLSBridge.fetchByteRange(
                        fetchRange, from: sourceURLs, headers: headers, policy: fetchPolicy,
                        onFirstByte: nil, onComplete: nil)
                #endif
            }
            let transformedData = transform?.apply(to: fetchedData) ?? fetchedData
            let data = responseData(from: transformedData, servedRange: resolvedRange, transform: transform)
            let elapsedMilliseconds = PlayerMetricsLog.elapsedMilliseconds(since: start)
            PlayerMetricsLog.logger.info(
                "hlsProxyRangeFetched path=\(request.path, privacy: .public) bytes=\(data.count, privacy: .public) fetchMs=\(PlayerMetricsLog.elapsedMilliseconds(since: fetchStart), format: .fixed(precision: 1), privacy: .public) elapsedMs=\(elapsedMilliseconds, format: .fixed(precision: 1), privacy: .public)"
            )
            await recordProxyRangeMetrics(
                path: request.path, cacheSource: "fetch", startupSource: "fetch", bytes: data.count,
                elapsedMilliseconds: elapsedMilliseconds)
            enqueueSendData(data, contentType: contentType, request: request, totalLength: sourceRange.length,
                servedRange: resolvedRange, connectionID: connectionID, to: connection, trailingData: trailingData)
        } catch {
            #if DEBUG
                recoveryScope.event(recoveryTicket, RecoveryTraceDiagnostics.rangeFailureEvent(error))
            #endif
            if Task.isCancelled || error is CancellationError || isClosed {
                queue.async { connection.cancel() }
                return
            }
            let proxyFailure = HLSBridgeRemoteFailure.proxyHTTPStatus(for: error)
            let failureReason = HLSBridgeRemoteFailure.reason(for: error)
            failureStore.record(failureReason)
            notifyRemoteFailure(failureReason)
            PlayerMetricsLog.logger.error(
                "hlsProxyRemoteFetchFailed path=\(request.path, privacy: .public) range=\(fetchRange.start, privacy: .public)-\(fetchRange.endInclusive, privacy: .public) status=\(proxyFailure.statusCode, privacy: .public) url=\(url.absoluteString, privacy: .private) error=\(error.localizedDescription, privacy: .public)"
            )
            queue.async {
                guard self.isConnectionActive(connectionID) else {
                    connection.cancel()
                    return
                }
                self.sendError(proxyFailure.statusCode, reason: proxyFailure.reason, to: connection)
            }
        }
    }
    nonisolated private func responseData(
        from data: Data, servedRange: HTTPByteRange?, transform: HLSMediaSegmentTransform?) -> Data {
        guard transform != nil, let servedRange else { return data }
        guard let lowerBound = Int(exactly: servedRange.start),
            let upperBoundInclusive = Int(exactly: servedRange.endInclusive), lowerBound >= 0,
            upperBoundInclusive >= lowerBound, upperBoundInclusive < data.count else { return Data() }
        return data.subdata(in: lowerBound..<(upperBoundInclusive + 1))
    }
    nonisolated private func cachedRange(_ range: HTTPByteRange, sourceURLs: [URL], transform: HLSMediaSegmentTransform?
    ) async -> Data? {
        for url in sourceURLs {
            if let cached = await VideoRangeCache.shared.data(url: url, range: range) {
                return transform?.apply(to: cached) ?? cached
            }
        }
        return nil
    }
    nonisolated private func startupFetchStrategy(
        for path: String, sourceURLCount: Int = 1, isAudio: Bool = false,
        transferSnapshot: HLSPlaybackTransferSnapshot = .startupDefault
    ) -> HLSByteRangeFetchStrategy {
        let environment = PlaybackEnvironment.current
        let allowsCellularRescue =
            sourceURLCount > 1 && LocalHLSBridge.allowsCellularStartupTailRescue(environment: environment)
        if environment.shouldPreferConservativePlayback && !allowsCellularRescue { return .sequential }
        if !environment.shouldPreferConservativePlayback && path.hasSuffix("/init.mp4") { return .fastFallback }
        if allowsCellularRescue && Self.isStartupCriticalMediaPath(path) { return .fastFallback }
        if HLSTransferPaceMeter.shared.shouldTriggerSteadyStateHedge(
            snapshot: transferSnapshot, sourceURLCount: sourceURLCount, environment: environment, isAudio: isAudio)
        {
            return .fastFallback
        }
        return .sequential
    }
    nonisolated private func shouldStreamRemoteRange(
        request: HLSProxyRequest, range: HTTPByteRange, transform: HLSMediaSegmentTransform?) -> Bool {
        if PlaybackDiagnosticsExperiment.forceNonStreamingRanges { return false }
        guard case nil = request.range else { return false }
        guard request.method == "GET" else { return false }
        if request.path.contains("/media/video") { return range.length > 512 * 1024 }
        return request.path.contains("/media/audio/")
            && (request.path.contains("/segment-0.m4s") || request.path.contains("/segment-1.m4s"))
            && range.length >= 128 * 1024
    }
    nonisolated private func startupChunkSize(for path: String, transform: HLSMediaSegmentTransform?) -> Int {
        if transform != nil { return 16 * 1024 }
        if path.contains("/media/audio/") { return 12 * 1024 }
        if path.contains("/segment-0.m4s") || path.contains("/segment-1.m4s") { return 8 * 1024 }
        return 32 * 1024
    }
    nonisolated private static func isStartupCriticalMediaPath(_ path: String) -> Bool {
        path.hasSuffix("/init.mp4") || path.contains("/segment-0.m4s") || path.contains("/segment-1.m4s")
    }
    nonisolated private static func startupRangeLabel(for path: String) -> String? {
        let track: String
        if path.contains("/media/video/") {
            track = "video"
        } else if path.contains("/media/audio/") {
            track = "audio"
        } else { return nil }
        if path.hasSuffix("/init.mp4") { return "\(track)Init" }
        guard path.contains("/segment-0.m4s") else { return nil }
        if path.contains("/segment-0.m4s") { return "\(track)Media" }
        return nil
    }
    nonisolated fileprivate static func shouldSessionAvoidSlowStartupHost(
        path: String, elapsedMilliseconds: Double, bytes: Int, sourceURLCount: Int, environment: PlaybackEnvironment
    ) -> Bool {
        let allowsRescue =
            !environment.shouldPreferConservativePlayback
            || LocalHLSBridge.allowsCellularStartupTailRescue(environment: environment)
        guard sourceURLCount > 1, isStartupCriticalMediaPath(path), allowsRescue else {
            return false
        }
        if path.hasSuffix("/init.mp4") {
            let initThreshold: Double = environment.networkClass == .cellular ? 1_100 : 850
            return elapsedMilliseconds >= initThreshold
        }
        let kilobytesPerSecond = bytes > 0 && elapsedMilliseconds > 0
            ? (Double(bytes) / 1024.0) / max(elapsedMilliseconds / 1000.0, 0.001) : 0
        let threshold: Double = path.contains("/segment-0.m4s") ? 2_200 : 2_800
        return elapsedMilliseconds >= threshold && kilobytesPerSecond < 768
    }
    nonisolated fileprivate static func startupHedgeDelayNanoseconds(
        for environment: PlaybackEnvironment = .current
    ) -> UInt64 {
        switch environment.networkClass {
        case .wifi: return 190_000_000
        case .cellular: return (environment.isLowPowerModeEnabled || environment.isThermallyConstrained)
            ? 520_000_000 : 220_000_000
        case .constrained: return 620_000_000
        case .unknown: return 260_000_000
        }
    }
    nonisolated private static var startupHedgeDelayNanoseconds: UInt64 {
        startupHedgeDelayNanoseconds(for: .current)
    }
    nonisolated private static func isMediaSegmentPath(_ path: String) -> Bool {
        path.contains("/segment-") && path.hasSuffix(".m4s")
    }
    nonisolated fileprivate static func shouldHedgeStartupRange(
        path: String, sourceURLCount: Int, environment: PlaybackEnvironment, startupMediaHedgeActive: Bool) -> Bool {
        let allowsRescue =
            !environment.shouldPreferConservativePlayback
            || LocalHLSBridge.allowsCellularStartupTailRescue(environment: environment)
        guard sourceURLCount > 1, allowsRescue else { return false }
        // 从头播的 init/seg0/seg1 始终延迟对冲；启动期内（首帧前）恢复位置等
        // 任意媒体段也允许延迟对冲，避免慢 CDN 下单源硬等（正常蜂窝 520ms 延迟，快源零额外流量）。
        return isStartupCriticalMediaPath(path) || (startupMediaHedgeActive && isMediaSegmentPath(path))
    }
    nonisolated private static func slowStartupAvoidanceReason(path: String, elapsedMilliseconds: Double) -> String {
        let bucket: String
        if path.hasSuffix("/init.mp4") {
            bucket = "init"
        } else if path.contains("/segment-0.m4s") {
            bucket = "seg0"
        } else if path.contains("/segment-1.m4s") {
            bucket = "seg1"
        } else { bucket = "startup" }
        return "\(bucket)-slow-\(Int(elapsedMilliseconds.rounded()))ms"
    }
    #if DEBUG
        nonisolated private func makeStreamingFirstByteHandler(
            traceSource: String, path: String, startupMetricsID: String?, recoveryTicket: RecoveryRangeScope.Ticket?
        ) -> (@Sendable (URL, Int, Double, CFTimeInterval) -> Void) {
            let scope = recoveryScope
            return { sourceURL, firstChunkBytes, ttfbMilliseconds, firstByteAt in
                scope.event(
                    recoveryTicket, "rangeFirstByte", source: "network", bytes: firstChunkBytes, host: sourceURL.host,
                    at: firstByteAt)
                if let media = Self.startupRangeLabel(for: path), let startupMetricsID {
                    PlayerMetricsLog.enqueueStartupTraceEvent(metricsID: startupMetricsID, event: "\(media)FirstByte",
                        fields: ["source": traceSource, "cdn": RelatedPrefetchDiagnostics.cdnHostLabel(sourceURL.host),
                            "firstChunkBytes": String(firstChunkBytes),
                            "ttfbMs": String(format: "%.1f", ttfbMilliseconds),], kind: .manifestStage, at: firstByteAt)
                }
            }
        }
    #endif
    nonisolated private func persistUnreservedStreamCachePayload(
        _ cacheData: VideoRangeStreamCachePayload?, url: URL, primaryURL: URL, range: HTTPByteRange, path: String,
        isHedge: Bool) async {
        guard let cacheData else { return }
        do {
            let data = try cacheData.loadData()
            await VideoRangeCache.shared.store(data, url: url, range: range)
            if url != primaryURL { await VideoRangeCache.shared.store(data, url: primaryURL, range: range) }
        } catch {
            if isHedge {
                PlayerMetricsLog.logger.error(
                    "hlsProxyStartupHedgeCacheWriteFailed path=\(path, privacy: .public) error=\(error.localizedDescription, privacy: .public)"
                )
            } else {
                PlayerMetricsLog.logger.error(
                    "hlsProxyRangeStreamCacheWriteFailed path=\(path, privacy: .public) error=\(error.localizedDescription, privacy: .public)"
                )
            }
        }
        cacheData.cleanup()
    }
    nonisolated private func streamHedgedStartupRange(
        _ range: HTTPByteRange, canonicalURLs: [URL], sourceURLs: [URL], environment: PlaybackEnvironment,
        primaryURL: URL, contentType: String, transform: HLSMediaSegmentTransform?, request: HLSProxyRequest,
        headers: [String: String], totalLength: Int64, servedRange: HTTPByteRange?, connectionID: ObjectIdentifier,
        to connection: NWConnection, trailingData: Data = Data(), recoveryRequestID: String? = nil) async throws {
        #if DEBUG
            let recoveryTicket = recoveryScope.ticket(for: recoveryRequestID)
        #endif
        let networkClass = environment.networkClass
        let streamStart = CACurrentMediaTime()
        let closesConnection = request.shouldCloseConnection || transform != nil
        let responseHeader = streamingHeaderData(
            contentType: contentType, request: request, responseLength: range.length, totalLength: totalLength,
            servedRange: servedRange, closesConnection: closesConnection)
        let startupMetricsID = metricsID
        #if DEBUG
            let onFirstByteReceived = makeStreamingFirstByteHandler(
                traceSource: "networkHedge", path: request.path, startupMetricsID: startupMetricsID,
                recoveryTicket: recoveryTicket)
        #else
            let onFirstByteReceived: (@Sendable (URL, Int, Double, CFTimeInterval) -> Void)? = nil
        #endif
        let transferSnapshot = playbackTransferSnapshot()
        let adaptiveHedgeDelay = HLSTransferPaceMeter.shared.adaptiveHedgeDelayNanoseconds(
            baseDelayNanoseconds: Self.startupHedgeDelayNanoseconds(for: environment),
            environment: environment,
            snapshot: transferSnapshot)
        let result = try await HLSRemoteRangeStreamer.streamHedged(
            range: range, from: sourceURLs, headers: headers, responseHeader: responseHeader, connection: connection,
            cacheLimit: Self.maxStreamingCacheBytes,
            startupChunkSize: startupChunkSize(for: request.path, transform: transform), transform: transform,
            closesConnection: closesConnection, hedgeDelayNanoseconds: adaptiveHedgeDelay,
            transferSnapshot: transferSnapshot, environment: environment,
            onFirstByteReceived: onFirstByteReceived) { bytes in
            await HLSProxyStartupMetrics.shared.record(metricsID: startupMetricsID, path: request.path, bytes: bytes,
                elapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: streamStart), source: "startupHedge")
        }
        continueConnectionIfKeptAlive(
            result.keptConnectionAlive, connectionID: connectionID, connection: connection, trailingData: trailingData)
        #if DEBUG
            recoveryScope.event(recoveryTicket, "rangeComplete", source: "network", bytes: result.bytesReceived)
            let receivedBytesForDiagnostics: Int? = result.bytesReceived
        #else
            let receivedBytesForDiagnostics: Int? = nil
        #endif
        let elapsedMilliseconds = PlayerMetricsLog.elapsedMilliseconds(since: streamStart)
        let streamedBytes = result.cachePayload?.byteCount ?? Int(range.length)
        let selectedURL = result.sourceURL
        for stalledURL in result.stalledURLs.removingDuplicates() where stalledURL != selectedURL {
            await HLSSourcePreferenceCache.shared.recordSessionAvoidance(
                host: stalledURL.host, reason: "midstream-stall", metricsID: metricsID, networkClass: networkClass)
        }
        let shouldAvoidSlowStartupHost = Self.shouldSessionAvoidSlowStartupHost(
            path: request.path, elapsedMilliseconds: elapsedMilliseconds, bytes: streamedBytes,
            sourceURLCount: canonicalURLs.count, environment: environment)
        let allowsSpeedSample =
            result.resumedCount == 0 || result.finalLegBytes >= HLSMidStreamResumePolicy.minimumSpeedSampleBytes
        if allowsSpeedSample {
            await HLSSourcePreferenceCache.shared.recordResult(
                url: selectedURL, for: canonicalURLs, elapsedMilliseconds: elapsedMilliseconds, bytes: Int64(streamedBytes),
                succeeded: true, metricsID: metricsID, networkClass: networkClass)
        }
        if shouldAvoidSlowStartupHost {
            let reason = Self.slowStartupAvoidanceReason(path: request.path, elapsedMilliseconds: elapsedMilliseconds)
            await HLSSourcePreferenceCache.shared.recordSessionAvoidance(
                host: selectedURL.host, reason: reason, metricsID: metricsID, networkClass: networkClass)
        } else {
            await HLSSourcePreferenceCache.shared.recordPreferredURL(
                selectedURL, for: canonicalURLs, networkClass: networkClass)
        }
        await recordProxyRangeMetrics(
            path: request.path, cacheSource: "startupHedge", startupSource: "startupHedge", bytes: streamedBytes,
            elapsedMilliseconds: elapsedMilliseconds, traceSource: "startupHedge",
            traceBytes: receivedBytesForDiagnostics, cdnHost: selectedURL.host)
        await persistUnreservedStreamCachePayload(
            result.cachePayload, url: selectedURL, primaryURL: primaryURL, range: range, path: request.path,
            isHedge: true)
        await PlayerMetricsLog.record(.network, metricsID: metricsID ?? request.path, message:
                "deadlineHedge winner=\(selectedURL.host ?? "-") index=\(result.sourceIndex) delay=\(Int(adaptiveHedgeDelay / 1_000_000))ms first=\(Int(result.firstChunkElapsedMilliseconds.rounded()))ms total=\(Int(elapsedMilliseconds.rounded()))ms resumes=\(result.resumedCount)"
        )
    }
    nonisolated private func streamParallelRange(
        _ range: HTTPByteRange, plan: HLSParallelChunkPlan, canonicalURLs: [URL], sourceURLs: [URL],
        environment: PlaybackEnvironment, transferSnapshot: HLSPlaybackTransferSnapshot, primaryURL: URL,
        contentType: String, transform: HLSMediaSegmentTransform?, request: HLSProxyRequest, headers: [String: String],
        totalLength: Int64, servedRange: HTTPByteRange?, connectionID: ObjectIdentifier, to connection: NWConnection,
        trailingData: Data = Data(), recoveryRequestID: String? = nil) async throws {
        #if DEBUG
            let recoveryTicket = recoveryScope.ticket(for: recoveryRequestID)
        #endif
        let networkClass = environment.networkClass
        let streamStart = CACurrentMediaTime()
        let closesConnection = request.shouldCloseConnection || transform != nil
        let responseHeader = streamingHeaderData(
            contentType: contentType, request: request, responseLength: range.length, totalLength: totalLength,
            servedRange: servedRange, closesConnection: closesConnection)
        let startupMetricsID = metricsID
        #if DEBUG
            let onFirstByteReceived = makeStreamingFirstByteHandler(
                traceSource: "parallelRange", path: request.path, startupMetricsID: startupMetricsID,
                recoveryTicket: recoveryTicket)
        #else
            let onFirstByteReceived: (@Sendable (URL, Int, Double, CFTimeInterval) -> Void)? = nil
        #endif
        let result = try await HLSRemoteRangeStreamer.streamParallel(
            range: range, plan: plan, from: sourceURLs, headers: headers, responseHeader: responseHeader,
            connection: connection, cacheLimit: Self.maxStreamingCacheBytes, transform: transform,
            closesConnection: closesConnection, transferSnapshot: transferSnapshot, environment: environment,
            onFirstByteReceived: onFirstByteReceived) { bytes in
            await HLSProxyStartupMetrics.shared.record(
                metricsID: startupMetricsID, path: request.path, bytes: bytes,
                elapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: streamStart), source: "parallelRange")
        }
        continueConnectionIfKeptAlive(
            result.keptConnectionAlive, connectionID: connectionID, connection: connection, trailingData: trailingData)
        #if DEBUG
            recoveryScope.event(recoveryTicket, "rangeComplete", source: "network", bytes: result.bytesReceived)
            let receivedBytesForDiagnostics: Int? = result.bytesReceived
        #else
            let receivedBytesForDiagnostics: Int? = nil
        #endif
        let elapsedMilliseconds = PlayerMetricsLog.elapsedMilliseconds(since: streamStart)
        let streamedBytes = result.cachePayload?.byteCount ?? Int(range.length)
        let resolvedURL = result.finalSourceURL
        for stalledURL in result.stalledURLs.removingDuplicates() where stalledURL != resolvedURL {
            await HLSSourcePreferenceCache.shared.recordSessionAvoidance(
                host: stalledURL.host, reason: "parallel-piece-stall", metricsID: metricsID, networkClass: networkClass)
        }
        await HLSSourcePreferenceCache.shared.recordPreferredURL(
            resolvedURL, for: canonicalURLs, networkClass: networkClass)
        await recordProxyRangeMetrics(
            path: request.path, cacheSource: "parallelRange", startupSource: "parallelRange", bytes: streamedBytes,
            elapsedMilliseconds: elapsedMilliseconds, traceSource: "parallelRange",
            traceBytes: receivedBytesForDiagnostics, cdnHost: resolvedURL.host)
        await persistUnreservedStreamCachePayload(
            result.cachePayload, url: resolvedURL, primaryURL: primaryURL, range: range, path: request.path,
            isHedge: false)
        await PlayerMetricsLog.record(
            .network, metricsID: metricsID ?? request.path,
            message:
                "parallelRange pieces=\(plan.pieces.count) conc=\(plan.maxConcurrency) retries=\(result.resumedCount) bytes=\(streamedBytes / 1024)KB total=\(Int(elapsedMilliseconds.rounded()))ms"
        )
    }
    nonisolated private func streamPrefetchedStartupRange(
        _ prefetched: HLSStartupPrefetchedStream, range: HTTPByteRange, canonicalURLs: [URL], sourceURLs: [URL],
        environment: PlaybackEnvironment, transferSnapshot: HLSPlaybackTransferSnapshot, primaryURL: URL,
        contentType: String, transform: HLSMediaSegmentTransform?, request: HLSProxyRequest, headers: [String: String],
        totalLength: Int64, servedRange: HTTPByteRange?, connectionID: ObjectIdentifier, to connection: NWConnection,
        trailingData: Data = Data(), recoveryRequestID: String? = nil) async throws {
        #if DEBUG
            let recoveryTicket = recoveryScope.ticket(for: recoveryRequestID)
        #endif
        let networkClass = environment.networkClass
        let claimTime = CACurrentMediaTime()
        let leadMilliseconds = max((claimTime - prefetched.startedAt) * 1_000, 0)
        let closesConnection = request.shouldCloseConnection || transform != nil
        let responseHeader = streamingHeaderData(
            contentType: contentType, request: request, responseLength: range.length, totalLength: totalLength,
            servedRange: servedRange, closesConnection: closesConnection)
        let startupMetricsID = metricsID
        #if DEBUG
            let onFirstByteReceived = makeStreamingFirstByteHandler(
                traceSource: "startupStreamPrefetch", path: request.path, startupMetricsID: startupMetricsID,
                recoveryTicket: recoveryTicket)
        #else
            let onFirstByteReceived: (@Sendable (URL, Int, Double, CFTimeInterval) -> Void)? = nil
        #endif
        let alternateURLs = sourceURLs.filter { $0 != prefetched.sourceURL }
        let allowsStartupHedge =
            !alternateURLs.isEmpty
            && (!environment.shouldPreferConservativePlayback
                || LocalHLSBridge.allowsCellularStartupTailRescue(environment: environment))
        let result: HLSRemoteRangeStreamer.StreamResult
        if allowsStartupHedge {
            let adaptiveHedgeDelay = HLSTransferPaceMeter.shared.adaptiveHedgeDelayNanoseconds(
                baseDelayNanoseconds: Self.startupHedgeDelayNanoseconds(for: environment),
                environment: environment,
                snapshot: transferSnapshot)
            result = try await HLSRemoteRangeStreamer.streamPrefetchedWithHedge(
                prefetchedStream: prefetched.stream, prefetchedURL: prefetched.sourceURL,
                prefetchedStartedAt: prefetched.startedAt, alternateURLs: alternateURLs, range: range,
                headers: headers, responseHeader: responseHeader, connection: connection,
                cacheLimit: Self.maxStreamingCacheBytes,
                startupChunkSize: startupChunkSize(for: request.path, transform: transform), transform: transform,
                closesConnection: closesConnection, hedgeDelayNanoseconds: adaptiveHedgeDelay,
                transferSnapshot: transferSnapshot, environment: environment,
                onFirstByteReceived: onFirstByteReceived) { bytes in
                await HLSProxyStartupMetrics.shared.record(
                    metricsID: startupMetricsID, path: request.path, bytes: bytes,
                    elapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: claimTime),
                    source: "startupStreamPrefetch")
            }
        } else {
            let handoffTransport = HLSStartupPrefetchedLegTransport(initialStream: prefetched.stream)
            result = try await HLSRemoteRangeStreamer.stream(
                range: range, from: prefetched.sourceURL, fallbackURLs: alternateURLs, headers: headers,
                responseHeader: responseHeader, connection: connection, cacheLimit: Self.maxStreamingCacheBytes,
                startupChunkSize: startupChunkSize(for: request.path, transform: transform), transform: transform,
                closesConnection: closesConnection, transferSnapshot: transferSnapshot, environment: environment,
                transport: handoffTransport, initialLegStartedAt: prefetched.startedAt,
                onFirstByteReceived: onFirstByteReceived) { bytes in
                await HLSProxyStartupMetrics.shared.record(
                    metricsID: startupMetricsID, path: request.path, bytes: bytes,
                    elapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: claimTime),
                    source: "startupStreamPrefetch")
            }
        }
        continueConnectionIfKeptAlive(
            result.keptConnectionAlive, connectionID: connectionID, connection: connection, trailingData: trailingData)
        #if DEBUG
            recoveryScope.event(recoveryTicket, "rangeComplete", source: "network", bytes: result.bytesReceived)
            let receivedBytesForDiagnostics: Int? = result.bytesReceived
        #else
            let receivedBytesForDiagnostics: Int? = nil
        #endif
        let claimElapsedMilliseconds = PlayerMetricsLog.elapsedMilliseconds(since: claimTime)
        let upstreamElapsedMilliseconds = max((CACurrentMediaTime() - prefetched.startedAt) * 1_000, 1)
        let streamedBytes = result.cachePayload?.byteCount ?? Int(range.length)
        let selectedURL = result.finalSourceURL
        for stalledURL in result.stalledURLs.removingDuplicates() where stalledURL != selectedURL {
            await HLSSourcePreferenceCache.shared.recordSessionAvoidance(
                host: stalledURL.host, reason: "midstream-stall", metricsID: metricsID, networkClass: networkClass)
        }
        let shouldAvoidSlowStartupHost = Self.shouldSessionAvoidSlowStartupHost(
            path: request.path, elapsedMilliseconds: upstreamElapsedMilliseconds, bytes: streamedBytes,
            sourceURLCount: canonicalURLs.count, environment: environment)
        let allowsSpeedSample =
            result.resumedCount == 0 || result.finalLegBytes >= HLSMidStreamResumePolicy.minimumSpeedSampleBytes
        if allowsSpeedSample {
            await HLSSourcePreferenceCache.shared.recordResult(
                url: selectedURL, for: canonicalURLs, elapsedMilliseconds: upstreamElapsedMilliseconds,
                bytes: Int64(streamedBytes), succeeded: true, metricsID: metricsID, networkClass: networkClass)
        }
        if shouldAvoidSlowStartupHost {
            let reason = Self.slowStartupAvoidanceReason(
                path: request.path, elapsedMilliseconds: upstreamElapsedMilliseconds)
            await HLSSourcePreferenceCache.shared.recordSessionAvoidance(
                host: selectedURL.host, reason: reason, metricsID: metricsID, networkClass: networkClass)
        } else {
            await HLSSourcePreferenceCache.shared.recordPreferredURL(
                selectedURL, for: canonicalURLs, networkClass: networkClass)
        }
        await recordProxyRangeMetrics(
            path: request.path, cacheSource: "startupStreamPrefetch", startupSource: "startupStreamPrefetch",
            bytes: streamedBytes, elapsedMilliseconds: claimElapsedMilliseconds, traceSource: "startupStreamPrefetch",
            traceBytes: receivedBytesForDiagnostics, cdnHost: selectedURL.host)
        await persistUnreservedStreamCachePayload(
            result.cachePayload, url: selectedURL, primaryURL: primaryURL, range: range, path: request.path,
            isHedge: false)
        await PlayerMetricsLog.record(
            .network, metricsID: metricsID ?? request.path,
            message:
                "startupStreamPrefetch host=\(selectedURL.host ?? "-") lead=\(Int(leadMilliseconds.rounded()))ms claimTotal=\(Int(claimElapsedMilliseconds.rounded()))ms upstream=\(Int(upstreamElapsedMilliseconds.rounded()))ms bytes=\(streamedBytes / 1024)KB resumes=\(result.resumedCount)"
        )
    }
    nonisolated private func streamRemoteByteRange(
        _ range: HTTPByteRange, from urls: [URL], primaryURL: URL, contentType: String,
        transform: HLSMediaSegmentTransform?, trackBitrateBps: Int = 0, request: HLSProxyRequest,
        headers: [String: String], totalLength: Int64, servedRange: HTTPByteRange?, connectionID: ObjectIdentifier,
        to connection: NWConnection, trailingData: Data = Data(), recoveryRequestID: String? = nil) async throws {
        #if DEBUG
            let recoveryTicket = recoveryScope.ticket(for: recoveryRequestID)
        #endif
        let canonicalURLs = urls.removingDuplicates()
        let environment = PlaybackEnvironment.current
        let networkClass = environment.networkClass
        let transferSnapshot = playbackTransferSnapshot()
        let isAudio = request.path.contains("/media/audio/")
        var sourceURLs = await HLSSourcePreferenceCache.shared.preferredURLs(
            for: canonicalURLs, networkClass: networkClass)
        if !isAudio, request.path.contains("/segment-0.m4s"),
            let prefetched = startupStreamingPrefetchSlot.claim(range: range, canonicalURLs: canonicalURLs)
        {
            #if DEBUG
                RecoveryRangeTaskContext.current?.record(
                    "rangeTaskUnreserved", fields: ["transport": "startupStreamPrefetch"])
            #endif
            do {
                try await streamPrefetchedStartupRange(
                    prefetched, range: range, canonicalURLs: canonicalURLs, sourceURLs: sourceURLs,
                    environment: environment, transferSnapshot: transferSnapshot, primaryURL: primaryURL,
                    contentType: contentType, transform: transform, request: request, headers: headers,
                    totalLength: totalLength, servedRange: servedRange, connectionID: connectionID, to: connection,
                    trailingData: trailingData, recoveryRequestID: recoveryRequestID)
                return
            } catch {
                if error is HLSRangeStreamError || Task.isCancelled {
                    throw error
                }
                let failedElapsedMs = max((CACurrentMediaTime() - prefetched.startedAt) * 1_000, 0)
                await HLSSourcePreferenceCache.shared.recordFailure(
                    url: prefetched.sourceURL, for: canonicalURLs, elapsedMilliseconds: failedElapsedMs,
                    error: error, metricsID: metricsID, networkClass: networkClass)
                PlayerMetricsLog.logger.info(
                    "hlsProxyStartupStreamingPrefetchFallback path=\(request.path, privacy: .public) host=\(prefetched.sourceURL.host ?? "-", privacy: .public) error=\(error.localizedDescription, privacy: .public)"
                )
                let alternateCandidates = sourceURLs.filter { $0 != prefetched.sourceURL }
                if !alternateCandidates.isEmpty {
                    sourceURLs = alternateCandidates + [prefetched.sourceURL]
                }
            }
        }
        if !isAudio,
            let parallelPlan = HLSParallelChunkPolicy.plan(
                range: range, sourceURLCount: sourceURLs.count, trackBitrateBps: trackBitrateBps,
                paceState: HLSTransferPaceMeter.shared.snapshot(), snapshot: transferSnapshot,
                environment: environment, isAudio: false)
        {
            #if DEBUG
                RecoveryRangeTaskContext.current?.record(
                    "rangeTaskUnreserved",
                    fields: ["transport": "parallelRange", "pieces": String(parallelPlan.pieces.count)])
            #endif
            try await streamParallelRange(
                range, plan: parallelPlan, canonicalURLs: canonicalURLs, sourceURLs: sourceURLs,
                environment: environment, transferSnapshot: transferSnapshot, primaryURL: primaryURL,
                contentType: contentType, transform: transform, request: request, headers: headers,
                totalLength: totalLength, servedRange: servedRange, connectionID: connectionID, to: connection,
                trailingData: trailingData, recoveryRequestID: recoveryRequestID)
            return
        }
        let shouldHedge = Self.shouldHedgeStartupRange(
            path: request.path, sourceURLCount: canonicalURLs.count, environment: environment,
            startupMediaHedgeActive: isStartupMediaHedgeActive)
            || (Self.isMediaSegmentPath(request.path)
                && HLSTransferPaceMeter.shared.shouldTriggerSteadyStateHedge(
                    snapshot: transferSnapshot, sourceURLCount: canonicalURLs.count, environment: environment,
                    isAudio: isAudio))
        if shouldHedge {
            #if DEBUG
                RecoveryRangeTaskContext.current?.record(
                    "rangeTaskUnreserved", fields: ["transport": "hedgedStreaming"])
            #endif
            try await streamHedgedStartupRange(
                range, canonicalURLs: canonicalURLs, sourceURLs: sourceURLs, environment: environment,
                primaryURL: primaryURL, contentType: contentType, transform: transform, request: request,
                headers: headers, totalLength: totalLength, servedRange: servedRange, connectionID: connectionID,
                to: connection, trailingData: trailingData, recoveryRequestID: recoveryRequestID)
            return }
        var lastError: Error?
        for (index, url) in sourceURLs.enumerated() {
            try Task.checkCancellation()
            let reservation = await VideoRangeCache.shared.reserveExternalFetch(
                url: url, range: range, maxCacheBytes: Self.maxStreamingCacheBytes)
            switch reservation {
            case .cached(let data):
                #if DEBUG
                    recoveryScope.event(recoveryTicket, "rangeFirstByte", source: "cache", bytes: data.count)
                    recoveryScope.event(recoveryTicket, "rangeComplete", source: "cache", bytes: data.count)
                #endif
                let cachedStart = CACurrentMediaTime()
                let responseData = transform?.apply(to: data) ?? data
                enqueueSendData(responseData, contentType: contentType, request: request, totalLength: totalLength,
                    servedRange: servedRange, connectionID: connectionID, to: connection, trailingData: trailingData)
                PlayerMetricsLog.logger.info(
                    "hlsProxyRangeStreamCacheHit path=\(request.path, privacy: .public) bytes=\(responseData.count, privacy: .public)"
                )
                await recordProxyRangeMetrics(
                    path: request.path, cacheSource: "streamCache", startupSource: "streamCache",
                    bytes: responseData.count,
                    elapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: cachedStart),
                    traceSource: "mediaCache", includesTraceElapsed: false)
                return case .pending(let task):
                do {
                    let joinedStart = CACurrentMediaTime()
                    #if DEBUG
                        recoveryScope.event(recoveryTicket, "rangeSource", source: "joined")
                    #endif
                    let data = try await task.value
                    #if DEBUG
                        recoveryScope.event(recoveryTicket, "rangeComplete", source: "joined", bytes: data.count)
                    #endif
                    let responseData = transform?.apply(to: data) ?? data
                    enqueueSendData(responseData, contentType: contentType, request: request, totalLength: totalLength,
                        servedRange: servedRange, connectionID: connectionID, to: connection,
                            trailingData: trailingData)
                    PlayerMetricsLog.logger.info(
                        "hlsProxyRangeStreamJoined path=\(request.path, privacy: .public) bytes=\(responseData.count, privacy: .public)"
                    )
                    await recordProxyRangeMetrics(
                        path: request.path, cacheSource: "streamJoin", startupSource: "streamJoin",
                        bytes: responseData.count,
                        elapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: joinedStart),
                        traceSource: "joined", includesTraceElapsed: false)
                    return } catch {
                    lastError = error
                    guard index < sourceURLs.count - 1, !Task.isCancelled else { break }
                    continue
                }
            case .unreserved, .reserved: break
            }
            do {
                let streamStart = CACurrentMediaTime()
                let closesConnection = request.shouldCloseConnection || transform != nil
                let responseHeader = streamingHeaderData(
                    contentType: contentType, request: request, responseLength: range.length, totalLength: totalLength,
                    servedRange: servedRange, closesConnection: closesConnection)
                let startupMetricsID = metricsID
                #if DEBUG
                    let onFirstByteReceived = makeStreamingFirstByteHandler(
                        traceSource: "network", path: request.path, startupMetricsID: startupMetricsID,
                        recoveryTicket: recoveryTicket)
                #else
                    let onFirstByteReceived: (@Sendable (URL, Int, Double, CFTimeInterval) -> Void)? = nil
                #endif
                let midStreamFallbackURLs =
                    Array(sourceURLs.dropFirst(index + 1)) + Array(sourceURLs.prefix(index))
                let streamResult = try await HLSRemoteRangeStreamer.stream(
                    range: range, from: url, fallbackURLs: midStreamFallbackURLs, headers: headers,
                    responseHeader: responseHeader, connection: connection,
                    cacheLimit: Self.maxStreamingCacheBytes,
                    startupChunkSize: startupChunkSize(for: request.path, transform: transform), transform: transform,
                    closesConnection: closesConnection, transferSnapshot: transferSnapshot, environment: environment,
                    onFirstByteReceived: onFirstByteReceived) { bytes in
                    await HLSProxyStartupMetrics.shared.record(
                        metricsID: startupMetricsID, path: request.path, bytes: bytes,
                        elapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: streamStart), source: "stream")
                }
                continueConnectionIfKeptAlive(
                    streamResult.keptConnectionAlive, connectionID: connectionID, connection: connection,
                    trailingData: trailingData)
                let streamElapsed = PlayerMetricsLog.elapsedMilliseconds(since: streamStart)
                let cacheData = streamResult.cachePayload
                let streamedBytes = streamResult.cachePayload?.byteCount ?? Int(range.length)
                let resolvedURL = streamResult.finalSourceURL
                #if DEBUG
                    let receivedBytesForDiagnostics: Int? = streamResult.bytesReceived
                    recoveryScope.event(
                        recoveryTicket, "rangeComplete", source: "network", bytes: streamResult.bytesReceived)
                #else
                    let receivedBytesForDiagnostics: Int? = nil
                #endif
                for stalledURL in streamResult.stalledURLs.removingDuplicates() where stalledURL != resolvedURL {
                    await HLSSourcePreferenceCache.shared.recordSessionAvoidance(
                        host: stalledURL.host, reason: "midstream-resume", metricsID: metricsID,
                        networkClass: networkClass)
                }
                if streamResult.resumedCount > 0 {
                    await PlayerMetricsLog.record(
                        .network, metricsID: metricsID ?? request.path,
                        message:
                            "midStreamResume resumes=\(streamResult.resumedCount) from=\(url.host ?? "-") to=\(resolvedURL.host ?? "-") bytes=\(streamedBytes / 1024)KB total=\(Int(streamElapsed.rounded()))ms"
                    )
                }
                let shouldAvoidSlowStartupHost = Self.shouldSessionAvoidSlowStartupHost(
                    path: request.path, elapsedMilliseconds: streamElapsed, bytes: streamedBytes,
                    sourceURLCount: canonicalURLs.count, environment: environment)
                let allowsSpeedSample =
                    streamResult.resumedCount == 0
                    || streamResult.finalLegBytes >= HLSMidStreamResumePolicy.minimumSpeedSampleBytes
                if allowsSpeedSample {
                    await HLSSourcePreferenceCache.shared.recordResult(
                        url: resolvedURL, for: canonicalURLs, elapsedMilliseconds: streamElapsed,
                        bytes: Int64(streamedBytes), succeeded: true, metricsID: metricsID, networkClass: networkClass)
                }
                if shouldAvoidSlowStartupHost {
                    let reason = Self.slowStartupAvoidanceReason(path: request.path, elapsedMilliseconds: streamElapsed)
                    await HLSSourcePreferenceCache.shared.recordSessionAvoidance(
                        host: resolvedURL.host, reason: reason, metricsID: metricsID, networkClass: networkClass)
                    await PlayerMetricsLog.record(.network, metricsID: metricsID ?? request.path,
                        message: "startupAvoid host=\(resolvedURL.host ?? "-") reason=\(reason) bytes=\(streamedBytes / 1024)KB"
                    )
                }
                if request.path.contains("/segment-0.m4s") || request.path.contains("/init.mp4") {
                    await PlayerMetricsLog.record(.network, metricsID: metricsID ?? request.path,
                        message: "host=\(resolvedURL.host ?? "-") \(Int(streamElapsed.rounded()))ms \(streamedBytes / 1024)KB")
                }
                await recordProxyRangeMetrics(
                    path: request.path, cacheSource: "stream", startupSource: nil, bytes: streamedBytes,
                    elapsedMilliseconds: streamElapsed, traceSource: "network", traceBytes: receivedBytesForDiagnostics)
                if !shouldAvoidSlowStartupHost {
                    await HLSSourcePreferenceCache.shared.recordPreferredURL(
                        resolvedURL, for: canonicalURLs, networkClass: networkClass)
                }
                if case .reserved(let token) = reservation {
                    if let cacheData {
                        do {
                            let data = try cacheData.loadData()
                            await VideoRangeCache.shared.finishExternalFetch(token, data: data)
                            if resolvedURL != url {
                                await VideoRangeCache.shared.store(data, url: resolvedURL, range: range)
                            }
                        } catch { await VideoRangeCache.shared.failExternalFetch(token, error: error) }
                    } else {
                        await VideoRangeCache.shared.failExternalFetch(token, error: HLSRangeStreamError.notCacheable)
                    }
                    cacheData?.cleanup()
                } else {
                    await persistUnreservedStreamCachePayload(
                        cacheData, url: resolvedURL, primaryURL: primaryURL, range: range, path: request.path,
                        isHedge: false)
                }
                if index > 0 {
                    PlayerMetricsLog.logger.info(
                        "hlsProxyRangeStreamFallbackSuccess fallbackIndex=\(index, privacy: .public) path=\(request.path, privacy: .public)"
                    )
                }
                return } catch {
                if case .reserved(let token) = reservation {
                    await VideoRangeCache.shared.failExternalFetch(token, error: error)
                }
                await HLSSourcePreferenceCache.shared.recordFailure(
                    url: url, for: canonicalURLs, elapsedMilliseconds: 0, error: error, metricsID: metricsID,
                    networkClass: networkClass)
                lastError = error
                if let streamError = error as? HLSRangeStreamError, !streamError.isRetryable { break }
                guard index < sourceURLs.count - 1, !Task.isCancelled else { break }
                PlayerMetricsLog.logger.info(
                    "hlsProxyRangeStreamFallbackSwitch fallbackIndex=\(index + 1, privacy: .public) path=\(request.path, privacy: .public) error=\(error.localizedDescription, privacy: .public)"
                )
            }
        }
        throw lastError ?? PlayerEngineError.unsupportedMedia
    }
    nonisolated private func streamingHeaderData(
        contentType: String, request: HLSProxyRequest, responseLength: Int64, totalLength: Int64,
        servedRange: HTTPByteRange?, closesConnection: Bool = true) -> Data {
        HLSProxyHTTPResponseBuilder.dataResponse(
            contentType: contentType, request: request, responseLength: responseLength, totalLength: totalLength,
            servedRange: servedRange, closesConnection: closesConnection).headerData
    }
    nonisolated private func sendData(
        _ data: Data, contentType: String, request: HLSProxyRequest, totalLength: Int64? = nil,
        servedRange: HTTPByteRange? = nil, to connection: NWConnection, closesConnection: Bool = true,
        trailingData: Data = Data()) {
        let body = request.method == "HEAD" ? Data() : data
        let response = HLSProxyHTTPResponseBuilder.dataResponse(
            contentType: contentType, request: request, responseLength: Int64(data.count), totalLength: totalLength,
            servedRange: servedRange, closesConnection: closesConnection)
        sendResponse(statusLine: response.statusLine, headers: response.headers, body: body, to: connection,
            closesConnection: closesConnection, trailingData: trailingData)
    }
    nonisolated private func sendError(_ statusCode: Int, reason: String, to connection: NWConnection) {
        let errorResponse = HLSProxyHTTPResponseBuilder.errorResponse(statusCode: statusCode, reason: reason)
        sendResponse(statusLine: errorResponse.response.statusLine, headers: errorResponse.response.headers,
            body: errorResponse.body, to: connection)
    }
    nonisolated private func sendResponse(
        statusLine: String, headers: [String: String], body: Data, to connection: NWConnection,
        closesConnection: Bool = true, trailingData: Data = Data()) {
        var response = HLSProxyHTTPResponse(statusLine: statusLine, headers: headers).headerData
        response.append(body)
        connection.send(content: response, completion: .contentProcessed { [weak self] error in
                guard error == nil, !closesConnection, let self else {
                    connection.cancel()
                    return }
                self.continueReceiving(from: connection, bufferedData: trailingData)
            })
    }
    nonisolated private func isConnectionActive(_ identifier: ObjectIdentifier) -> Bool {
        !isClosed && hub.isConnectionActive(identifier)
    }
}
