import AVFoundation
import AVKit
import CoreImage
import CryptoKit
import Darwin
import Network
import OSLog
import SwiftUI
import UIKit
import os

@MainActor final class AVPlayerHLSBridgeEngine: PlayerRenderingEngine {
    static let interactiveSeekTolerance = CMTime(seconds: 0.35, preferredTimescale: 600)
    static let nativeInteractiveSeekTolerance = CMTime(seconds: 2.0, preferredTimescale: 600)
    static let seekProtectionReleaseDelayNanoseconds: UInt64 = 900_000_000
    static let hdrFirstFrameTimeoutNanoseconds: UInt64 = 11_000_000_000
    static let terminalStallDelayNanoseconds: UInt64 = 14_000_000_000
    static let itemReadinessTimeoutNanoseconds: UInt64 = 14_000_000_000
    static let loadedRangeContinuityTolerance: TimeInterval = 0.12
    enum PrepareReadinessError: LocalizedError {
        case timedOut
        var errorDescription: String? { "AVPlayer 等待媒体就绪超时" }
    }
    let player = AVPlayer()
    let audioSession: PlaybackAudioSession
    weak var viewModel: PlayerStateViewModel?
    nonisolated(unsafe) var itemNotificationObservers: [NSObjectProtocol] = []
    var itemReadinessTimeoutTask, firstFrameWatchdogTask, firstFrameProbeTask: Task<Void, Never>?
    var firstFrameWatchdogGeneration = 0
    var playerObservers: [NSKeyValueObservation] = []
    var itemObservers: [NSKeyValueObservation] = []
    var layerReadyForDisplayObserver, controllerReadyForDisplayObserver: NSKeyValueObservation?
    nonisolated(unsafe) var periodicTimeObserver: Any?
    nonisolated static let sharedVideoFrameContext = CIContext(options: [.cacheIntermediates: false])
    nonisolated final class SendablePixelBufferBox: @unchecked Sendable {
        let buffer: CVPixelBuffer
        init(_ buffer: CVPixelBuffer) { self.buffer = buffer }
    }
    weak var surfaceView: UIView?
    var playerLayer: AVPlayerLayer?
    weak var playerViewController: AVPlayerViewController?
    var lastDisplayDynamicRangePolicySummary: String?
    var playerItem: AVPlayerItem?
    var videoOutput: AVPlayerItemVideoOutput?
    var lastVideoFrameImage: UIImage?
    var asyncFirstFrameSeedTask, recoveryFrameCacheTask, idleVideoOutputDetachTask: Task<Void, Never>?
    var didAttemptInitialRecoveryFrameSeed = false
    var source: PlayerStreamSource?
    var hlsBridge: LocalHLSBridge?
    var liveHLSProxy: LiveHLSLocalPrefetchProxy?
    var currentItemCreatedAt: CFTimeInterval?
    var didLogCurrentItemReady = false
    var mediaTimeOffset: TimeInterval = 0
    var retainedAssets: [AVAsset] = []
    var currentRate: Float = 1
    var wantsPlayback = false
    var hasObservedActivePlaybackForCurrentIntent = false
    var audioSessionActivationGeneration = 0
    var synchronousActivationGeneration: Int?
    var isAwaitingAudioSessionActivation = false
    var didReportFirstFrame = false
    var lastPlaybackState: PlayerEnginePlaybackState = .idle
    var videoGravity: AVLayerVideoGravity = .resizeAspect
    var isDirectLiveHLS = false
    var didSeekDirectLiveHLS = false
    var pendingExternalDirectStreamResumeTime: TimeInterval?
    var isPerformingSeek = false
    var seekGeneration = 0
    var isSeekProtectionActive = false
    var lastSeekFinishedAt: CFTimeInterval?
    var seekProtectionReleaseTask: Task<Void, Never>?
    var seekProtectionTargetTime: TimeInterval?
    var seekProtectionAppliedAt: CFTimeInterval?
    let seekWarmups = HLSSeekWarmups()
    var isLiveScrubSeekInFlight = false
    var pendingLiveScrubSeekDisplayTime: TimeInterval?
    var liveScrubSeekGeneration = 0
    var automaticallyWaitsBeforeSeekProtection: Bool?
    var terminalStallTask: Task<Void, Never>?
    var terminalStallGeneration = 0
    var isStartupFastStartActive = false
    var isStandbyPrewarmMode = false
    var didPromoteFromStandbyPrewarm = false
    nonisolated static let standbyForwardBufferDuration: TimeInterval = 2.0
    var manualPreferredPeakBitRate: Double?
    var lastRecordedAccessLogStallCount = 0
    var lastPlaybackFailureReason: HLSBridgeFailureReason?
    var playbackGeneration = 0
    nonisolated let playbackCommandGenerationLock = OSAllocatedUnfairLock(initialState: UInt64(0))
    var lastExplicitPauseAt: CFTimeInterval?
    var isWithinExplicitPauseKVOGrace: Bool {
        guard !wantsPlayback, let pausedAt = lastExplicitPauseAt else { return false }
        return CACurrentMediaTime() - pausedAt < 0.35
    }
    func advancePlaybackCommandGeneration() {
        playbackCommandGenerationLock.withLock { $0 &+= 1 }
    }
    var playbackFailureRecoveryAttempts: [String: Int] = [:]
    var isPlaybackFailureRecoveryInProgress = false
    var isStopped = true
    var targetVolume: Float = 1
    var targetMuted = false
    var isTemporaryAudioSuppressed = false
    var isPictureInPictureEnabled = false
    var allowsAutomaticPictureInPictureFromInline = true
    var isVideoSurfaceSuspendedForBackgroundPlayback = false
    var videoSurfaceSuspendedAt: CFTimeInterval?
    var isWithinBackgroundSurfaceSuspendGrace: Bool {
        guard isVideoSurfaceSuspendedForBackgroundPlayback, let suspendedAt = videoSurfaceSuspendedAt else {
            return false
        }
        return CACurrentMediaTime() - suspendedAt < 0.5
    }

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
    var contentOverlay: AnyView?
    var contentOverlayHostingController: UIHostingController<AnyView>?
    weak var contentOverlayContainerView: UIView?
    var pendingSurfaceDetachTask: Task<Void, Never>?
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
        var debugAudioPhase = "other"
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
    var diagnosticVideoVariantDetails: [String] { hlsBridge?.videoVariantDetails ?? [] }
    var diagnosticsPlaybackPipeline: PlayerEngineDiagnostics.PlaybackPipeline {
        if hlsBridge != nil { return .dashLocalHLS }
        if liveHLSProxy != nil { return .liveHLSProxy }
        return .directAVURLAsset
    }
    var diagnosticsLocalPlaylistURL: String? { hlsBridge?.masterPlaylistURL.absoluteString }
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
    func setPreventsDisplaySleepDuringVideoPlayback(_ enabled: Bool) {
        player.preventsDisplaySleepDuringVideoPlayback = enabled
    }
    init(audioSession: PlaybackAudioSession = .shared) {
        self.audioSession = audioSession
        player.allowsExternalPlayback = false
        player.usesExternalPlaybackWhileExternalScreenIsActive = false
        player.preventsDisplaySleepDuringVideoPlayback = true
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
        terminalStallTask?.cancel()
        itemReadinessTimeoutTask?.cancel()
        firstFrameWatchdogTask?.cancel()
        firstFrameProbeTask?.cancel()
        recoveryFrameCacheTask?.cancel()
        liveHLSProxy?.stop()
    }
    func resetPlaybackStateForPrepare(
        source: PlayerStreamSource, generation: Int, startStage: String, startedAt: CFTimeInterval
    ) {
        playbackGeneration = generation
        isStopped = false
        isVideoSurfaceSuspendedForBackgroundPlayback = false
        invalidateAudioSessionActivation()
        tearDownCurrentItemForReplacement()
        audioSession.prewarmIfNeeded()
        self.source = source
        setPreventsDisplaySleepDuringVideoPlayback(source.playbackContentMode != .audioOnly)
        PlayerMetricsLog.record(.manifestStage, metricsID: source.metricsID, title: source.title,
            message: "streamInfo" + " video=\(source.videoStream?.codecs ?? "-")"
                + " res=\(source.videoStream?.resolutionLabel ?? "-")" + " fps=\(source.videoStream?.frameRate ?? "-")"
                + " audio=\(source.audioStream?.codecs ?? "-")" + " range=\(source.dynamicRange.rawValue)"
                + " hw=\(source.videoStream?.isHardwareDecodingCompatibleVideo ?? false)")
        let recoveryKey = playbackFailureRecoveryKey(for: source)
        if !isPlaybackFailureRecoveryInProgress { playbackFailureRecoveryAttempts[recoveryKey] = 0 }
        wantsPlayback = false
        lastExplicitPauseAt = nil
        advancePlaybackCommandGeneration()
        didReportFirstFrame = false
        didSeekDirectLiveHLS = false
        isStartupFastStartActive = false
        didPromoteFromStandbyPrewarm = false
        manualPreferredPeakBitRate = nil
        lastRecordedAccessLogStallCount = 0
        lastPlaybackFailureReason = nil
        resetSeekProtectionAndWatchdogs()
        applyTargetAudioState()
        onLoadingProgressChange?(0.18)
        recordPrepareStage(source: source, stage: startStage, startedAt: startedAt)
        publishPlaybackState(.preparing)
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
        let generation = nextGeneration
        resetPlaybackStateForPrepare(
            source: source, generation: generation, startStage: "start-sync", startedAt: prepareStart)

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
        let generation = playbackGeneration &+ 1
        resetPlaybackStateForPrepare(
            source: source, generation: generation, startStage: "start", startedAt: prepareStart)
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
}
