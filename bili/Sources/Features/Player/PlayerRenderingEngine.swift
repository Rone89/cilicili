import AVFoundation
import AVKit
import Combine
import Foundation
import OSLog
import SwiftUI
import UIKit

struct PlayerVideoRenditionSource: Equatable, Sendable {
    let quality: Int
    let title: String
    let videoURL: URL
    let videoStream: DASHStream
    let dynamicRange: BiliVideoDynamicRange
}

enum PlayerPlaybackContentMode: String, Equatable, Sendable {
    case video, audioOnly
    var diagnosticTitle: String { self == .video ? "视频" : "听视频" }
}

struct PlayerStreamSource: Equatable, Sendable {
    let metricsID: String
    let videoURL, audioURL: URL?
    let videoStream, audioStream: DASHStream?
    let alternateVideoRenditions: [PlayerVideoRenditionSource]
    let referer: String
    let httpHeaders: [String: String]
    let title: String
    let durationHint: TimeInterval?
    let isLiveStream, isLiveHLS: Bool
    let liveHLSFormat: String?
    let resumeTime: TimeInterval
    let dynamicRange: BiliVideoDynamicRange
    let cdnPreference: PlaybackCDNPreference
    var playbackContentMode: PlayerPlaybackContentMode = .video
    var liveFallbackURLs: [URL] = []
    var liveWarmStartup: LiveHLSWarmStartupPayload? = nil
    func withResumeTime(_ resumeTime: TimeInterval) -> PlayerStreamSource {
        PlayerStreamSource(metricsID: metricsID, videoURL: videoURL, audioURL: audioURL, videoStream: videoStream,
            audioStream: audioStream, alternateVideoRenditions: alternateVideoRenditions, referer: referer,
            httpHeaders: httpHeaders, title: title, durationHint: durationHint, isLiveStream: isLiveStream,
            isLiveHLS: isLiveHLS, liveHLSFormat: liveHLSFormat, resumeTime: max(resumeTime, 0),
            dynamicRange: dynamicRange, cdnPreference: cdnPreference, playbackContentMode: playbackContentMode,
            liveFallbackURLs: liveFallbackURLs, liveWarmStartup: liveWarmStartup)
    }
    func withDirectExternalStream(url: URL, isLive: Bool) -> PlayerStreamSource {
        let lowercasedPath = url.pathExtension.lowercased()
        let isHLSURL = lowercasedPath == "m3u8" || url.absoluteString.lowercased().contains(".m3u8")
        return PlayerStreamSource(metricsID: metricsID, videoURL: url, audioURL: nil, videoStream: nil,
            audioStream: nil, alternateVideoRenditions: [], referer: referer,
            httpHeaders: [:], title: title, durationHint: durationHint, isLiveStream: isLive,
            isLiveHLS: isLive && (isLiveHLS || isHLSURL), liveHLSFormat: liveHLSFormat,
            resumeTime: resumeTime, dynamicRange: .sdr, cdnPreference: cdnPreference,
            playbackContentMode: playbackContentMode)
    }
}

struct PlayerBufferedRange: Equatable, Sendable {
    let start, end: TimeInterval
    var duration: TimeInterval { max(end - start, 0) }
    func intersectionDuration(from lowerBound: TimeInterval, to upperBound: TimeInterval) -> TimeInterval {
        max(min(end, upperBound) - max(start, lowerBound), 0)
    }
}

struct PlayerPlaybackSnapshot: Equatable, Sendable {
    let currentTime: TimeInterval?
    var renderedVideoTime: TimeInterval? = nil
    var requiresRenderedVideoTimeForRecovery = false
    let duration: TimeInterval?
    let isPlaying, isSeekable: Bool
    let bufferedRanges: [PlayerBufferedRange]
    var bufferObservationAvailable = false
    func bufferedCoverageProgress(
        around targetTime: TimeInterval, preroll: TimeInterval = 0.45, forward: TimeInterval = 2.2) -> Double {
        guard targetTime.isFinite, targetTime >= 0 else { return 0 }
        let lowerBound = max(targetTime - max(preroll, 0), 0)
        let upperBound = max(targetTime + max(forward, 0), lowerBound + 0.1)
        let neededDuration = max(upperBound - lowerBound, 0.1)
        let coveredDuration = bufferedRanges.reduce(0) {
            $0 + $1.intersectionDuration(from: lowerBound, to: upperBound)
        }
        return min(max(coveredDuration / neededDuration, 0), 1)
    }
}

struct PlayerEngineDiagnostics: Equatable, Sendable {
    enum PlaybackPipeline: String, Sendable {
        case unknown, dashLocalHLS, liveHLSProxy, directAVURLAsset
        var title: String {
            switch self {
            case .unknown: "未知"
            case .dashLocalHLS: "DASH/fMP4 -> 本地 HLS -> AVPlayer"
            case .liveHLSProxy: "远端 HLS -> 本地代理 -> AVPlayer"
            case .directAVURLAsset: "直连 AVURLAsset -> AVPlayer"
            }
        }
    }
    enum DecodePath: String, Sendable {
        case unknown, avPlayer
        var title: String { self == .avPlayer ? "AVPlayer / 系统解码" : "未知" }
    }
    var engineName: String
    var playbackContentMode: PlayerPlaybackContentMode = .video
    var decodePath: DecodePath
    var playbackPipeline: PlaybackPipeline
    var codec, videoCodecIdentifier, audioCodecIdentifier: String?
    var videoCodecid, audioCodecid: Int?
    var resolution, frameRate: String?
    var bandwidth: Int?
    var dynamicRange: BiliVideoDynamicRange
    var isDASH, usesLocalHLSBridge: Bool
    var localPlaylistURL, sourceVideoHost, sourceAudioHost: String?
    var cellularBiliTrafficCompatibility: CellularBiliTrafficCompatibility.RuntimeState = .inactive
    var hlsVideoVariantCount: Int
    var hlsVideoVariantQualities: [Int]
    var hlsVideoVariantDetails: [String]
    var preferredForwardBufferDuration, maxBufferDuration: TimeInterval?
    var asynchronousDecompressionEnabled, hardwareDecodeRequested: Bool
    var isHardwareDecodeCompatible: Bool?
    var environmentSummary: String?
    static let empty = PlayerEngineDiagnostics(
        engineName: "未创建", decodePath: .unknown, playbackPipeline: .unknown, codec: nil, videoCodecIdentifier: nil,
        audioCodecIdentifier: nil, videoCodecid: nil, audioCodecid: nil, resolution: nil, frameRate: nil,
        bandwidth: nil, dynamicRange: .sdr, isDASH: false, usesLocalHLSBridge: false, localPlaylistURL: nil,
        sourceVideoHost: nil, sourceAudioHost: nil, cellularBiliTrafficCompatibility: .inactive,
        hlsVideoVariantCount: 0, hlsVideoVariantQualities: [], hlsVideoVariantDetails: [],
        preferredForwardBufferDuration: nil, maxBufferDuration: nil, asynchronousDecompressionEnabled: false,
        hardwareDecodeRequested: false, isHardwareDecodeCompatible: nil, environmentSummary: nil)
    var compactDescription: String {
        var parts = [engineName, decodePath.title, playbackPipeline.title]
        if playbackContentMode == .audioOnly { parts.append(playbackContentMode.diagnosticTitle) }
        for item in [codec, resolution, frameRate] {
            if let item, !item.isEmpty { parts.append(item) }
        }
        if asynchronousDecompressionEnabled { parts.append("AsyncVT") }
        if hardwareDecodeRequested { parts.append("硬解") }
        if let isHardwareDecodeCompatible { parts.append(isHardwareDecodeCompatible ? "硬解兼容" : "硬解不兼容") }
        if usesLocalHLSBridge { parts.append("HLSBridge") }
        if hlsVideoVariantCount > 1 { parts.append("\(hlsVideoVariantCount)档") }
        if !hlsVideoVariantQualities.isEmpty {
            parts.append(hlsVideoVariantQualities.map { "q\($0)" }.joined(separator: "/"))
        }
        if !hlsVideoVariantDetails.isEmpty { parts.append(hlsVideoVariantDetails.joined(separator: "/")) }
        return parts.joined(separator: " · ")
    }
    var sourceDynamicRangeTitle: String {
        switch dynamicRange {
        case .sdr: "SDR"
        case .hdr10: "HDR10"
        case .hlg: "HLG"
        case .dolbyVision: "Dolby Vision"
        }
    }
    var renderedDynamicRangeTitle: String {
        guard usesLocalHLSBridge, let hlsRange = hlsRenderedDynamicRangeTitle else { return sourceDynamicRangeTitle }
        if dynamicRange == .dolbyVision, hlsRange != sourceDynamicRangeTitle {
            return hlsRange.contains("Dolby Vision") ? hlsRange : "\(hlsRange) (Dolby Vision 基层)"
        }
        return hlsRange
    }
    private var hlsRenderedDynamicRangeTitle: String? {
        let details = hlsVideoVariantDetails.joined(separator: " ")
        if details.contains("HLG") || details.contains("color=18") { return "HLG" }
        if details.contains("PQ") || details.contains("color=16") {
            return dynamicRange == .dolbyVision ? "Dolby Vision" : "HDR10"
        }
        return nil
    }
}

nonisolated enum PlayerEnginePlaybackState: Equatable, Sendable {
    case idle, preparing, ready, buffering, playing, paused, ended
    case failed(String?)
}

enum PlayerPlaybackPhase: Equatable, Sendable {
    case idle, preparing, ready, waitingForFirstFrame, buffering, seeking, playing, paused, recovering, ended
    case failed(String?)
    var diagnosticTitle: String {
        switch self {
        case .idle: "空闲"
        case .preparing: "准备中"
        case .ready: "已就绪"
        case .waitingForFirstFrame: "等待首帧"
        case .buffering: "缓冲中"
        case .seeking: "跳转中"
        case .playing: "播放中"
        case .paused: "已暂停"
        case .recovering: "恢复中"
        case .ended: "已结束"
        case .failed: "失败"
        }
    }
}

enum PlayerEngineError: LocalizedError {
    case missingVideoURL, missingAudioURL, unsupportedMedia
    var errorDescription: String? {
        switch self {
        case .missingVideoURL: "没有可播放的视频地址"
        case .missingAudioURL: "没有可播放的音频地址"
        case .unsupportedMedia: "当前视频流暂不支持播放"
        }
    }
}

struct PlayerQualityControls {
    let title: String
    let items: [PlayerQualityControlItem]
    var isEmpty: Bool { items.isEmpty }
}

struct PlayerQualityControlItem: Identifiable {
    let id, title, systemImage: String
    let isSelected, isDisabled: Bool
    let action: @MainActor () -> Void
}

@MainActor protocol PlayerRenderingEngine: AnyObject, Sendable {
    var hasMedia: Bool { get }
    var needsMediaRecovery: Bool { get }
    var playbackErrorMessage: String? { get }
    var lastFailureReason: HLSBridgeFailureReason? { get }
    var supportsPictureInPicture: Bool { get }
    var isPictureInPictureActive: Bool { get }
    var usesNativePlaybackControls: Bool { get }
    var diagnostics: PlayerEngineDiagnostics { get }
    var presentationSize: CGSize { get }
    var danmakuSyncPlayer: AVPlayer? { get }
    var volume: Float { get }
    var isMuted: Bool { get }
    var onPlaybackStateChange: (@MainActor (PlayerEnginePlaybackState) -> Void)? { get set }
    var onPlaybackIntentChange: (@MainActor (Bool) -> Void)? { get set }
    var onLoadingProgressChange: (@MainActor (Double) -> Void)? { get set }
    var onFirstFrame: (@MainActor (TimeInterval) -> Void)? { get set }
    #if DEBUG
        func debugBeginRecoveryTrace(type: String, at: Double, fields: [String: String])
        func debugRecoveryEvent(_ name: String, fields: [String: String])
        var debugPlayerIdentity: ObjectIdentifier? { get }
        var debugPlayerItemIdentity: ObjectIdentifier? { get }
    #endif
    var isVideoSurfaceSuspendedForBackgroundPlayback: Bool { get }
    var isCurrentVideoSurfaceHealthyForDisplay: Bool { get }
    func attachSurface(_ surface: UIView)
    func detachSurface(_ surface: UIView)
    func refreshSurfaceLayout()
    func recoverSurface()
    func recoverSurfaceForSeekResume()
    @discardableResult func refreshVideoOutputForPlaybackRecovery() -> Bool
    @discardableResult func rebuildPlayerItemForPlaybackRecovery(at time: TimeInterval) -> TimeInterval?
    @discardableResult func warmPausedPlaybackForRecovery() -> Bool
    func setViewModel(_ viewModel: PlayerStateViewModel?)
    func setVideoGravity(_ gravity: AVLayerVideoGravity)
    func setContentOverlay(_ overlay: AnyView?)
    func setDanmakuControls(isEnabled: Bool, onToggle: (() -> Void)?, onShowSettings: (() -> Void)?)
    func setQualityControls(_ controls: PlayerQualityControls?)
    func attachNativePlaybackController(_ controller: AVPlayerViewController)
    func detachNativePlaybackController(_ controller: AVPlayerViewController)
    func prepareSynchronouslyIfPossible(source: PlayerStreamSource) -> Bool
    func prepare(source: PlayerStreamSource) async throws
    func play()
    func pause()
    func pauseForUserScrub()
    func pauseForAppBackground()
    func pauseForNavigation()
    func suspendForNavigation()
    func stop()
    func setPlaybackRate(_ rate: Double)
    func setTemporaryPlaybackRate(_ rate: Double)
    func setPreferredPeakBitRate(_ bitRate: Double?)
    func setVolume(_ volume: Float)
    func setMuted(_ isMuted: Bool)
    func setTemporaryAudioSuppressed(_ isSuppressed: Bool)
    func setStandbyPrewarmMode(_ enabled: Bool)
    func setPictureInPictureEnabled(_ isEnabled: Bool)
    func setAutomaticPictureInPictureFromInlineAllowed(_ isAllowed: Bool)
    func setBackgroundPlaybackEnabled(_ isEnabled: Bool)
    func suspendVideoSurfaceForBackgroundPlayback()
    func restoreVideoSurfaceAfterBackgroundPlayback()
    func seek(toTime time: TimeInterval) -> TimeInterval?
    func seekToLiveEdge() -> TimeInterval?
    func seek(toProgress progress: Double, duration: TimeInterval?) -> TimeInterval?
    func seek(by interval: TimeInterval, from currentTime: TimeInterval, duration: TimeInterval?) -> TimeInterval?
    func scrubLivePreview(toProgress progress: Double, duration: TimeInterval?)
    func seekAfterUserScrub(toProgress progress: Double, duration: TimeInterval?) async -> TimeInterval?
    func isTimeBuffered(_ time: TimeInterval) -> Bool
    var currentBufferAheadSeconds: TimeInterval { get }
    func snapshot(durationHint: TimeInterval?) -> PlayerPlaybackSnapshot
    func recoveryBufferSnapshot() -> PlayerPlaybackSnapshot?
    func currentRenderedVideoTime() -> TimeInterval?
    func currentVideoFrameImage() -> UIImage?
    func currentSurfaceSnapshotImage() -> UIImage?
    func pictureInPictureContentSource() -> AVPictureInPictureController.ContentSource?
    func togglePictureInPicture()
    func stopPictureInPictureIfNeeded()
    func invalidatePictureInPicturePlaybackState()
    var isExternalPlaybackActive: Bool { get }
    var onExternalPlaybackActiveChange: (@MainActor (Bool) -> Void)? { get set }
    func setExternalPlaybackAllowed(_ allowed: Bool)
    @discardableResult func switchToExternalDirectStream(url: URL, headers: [String: String]) -> Bool
}

extension PlayerRenderingEngine {
    func prepareSynchronouslyIfPossible(source _: PlayerStreamSource) -> Bool { false }
    var isVideoSurfaceSuspendedForBackgroundPlayback: Bool { false }
    var isCurrentVideoSurfaceHealthyForDisplay: Bool { true }
    func recoveryBufferSnapshot() -> PlayerPlaybackSnapshot? { nil }
    var danmakuSyncPlayer: AVPlayer? { nil }
    #if DEBUG
        func debugBeginRecoveryTrace(type: String, at: Double, fields: [String: String]) {}
        func debugRecoveryEvent(_ name: String, fields: [String: String] = [:]) {}
        var debugPlayerIdentity: ObjectIdentifier? { nil }
        var debugPlayerItemIdentity: ObjectIdentifier? { nil }
    #endif
    func pauseForUserScrub() { pause() }
    func recoverSurfaceForSeekResume() { recoverSurface() }
    func scrubLivePreview(toProgress _: Double, duration _: TimeInterval?) {}
    func isTimeBuffered(_: TimeInterval) -> Bool { false }
    var currentBufferAheadSeconds: TimeInterval { 0 }
    func pauseForAppBackground() { pause() }
    func setStandbyPrewarmMode(_ enabled: Bool) {}
    @discardableResult func refreshVideoOutputForPlaybackRecovery() -> Bool {
        recoverSurface()
        return false
    }
    @discardableResult func rebuildPlayerItemForPlaybackRecovery(at _: TimeInterval) -> TimeInterval? { nil }
    @discardableResult func warmPausedPlaybackForRecovery() -> Bool { false }
    var presentationSize: CGSize { .zero }
    func setPictureInPictureEnabled(_: Bool) {}
    func setAutomaticPictureInPictureFromInlineAllowed(_: Bool) {}
    func setBackgroundPlaybackEnabled(_: Bool) {}
    func suspendVideoSurfaceForBackgroundPlayback() {}
    func restoreVideoSurfaceAfterBackgroundPlayback() {}
    func stopPictureInPictureIfNeeded() {
        if isPictureInPictureActive { togglePictureInPicture() }
    }
    func suspendForNavigation() {
        pauseForNavigation()
        setTemporaryAudioSuppressed(true)
    }
    func setTemporaryAudioSuppressed(_ isSuppressed: Bool) {
        if isSuppressed {
            setMuted(true)
            setVolume(0)
        }
    }
    func currentVideoFrameImage() -> UIImage? { nil }
    func currentRenderedVideoTime() -> TimeInterval? { nil }
    func currentSurfaceSnapshotImage() -> UIImage? { nil }
    func setContentOverlay(_: AnyView?) {}
    func setDanmakuControls(isEnabled _: Bool, onToggle _: (() -> Void)?, onShowSettings _: (() -> Void)?) {}
    func setQualityControls(_: PlayerQualityControls?) {}
    func setTemporaryPlaybackRate(_ rate: Double) { setPlaybackRate(rate) }
    var isExternalPlaybackActive: Bool { false }
    var onExternalPlaybackActiveChange: (@MainActor (Bool) -> Void)? {
        get { nil }
        set {}
    }
    func setExternalPlaybackAllowed(_: Bool) {}
    @discardableResult func switchToExternalDirectStream(url _: URL, headers _: [String: String]) -> Bool { false }
}

extension UIImage {
    var biliLooksLikeBlackFrame: Bool {
        guard let cgImage else { return false }
        let width = 8
        let height = 8
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(
                data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return false }
        context.interpolationQuality = .low
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        var brightPixelCount = 0
        var lumaSum = 0
        for index in stride(from: 0, to: pixels.count, by: 4) {
            let luma = (Int(pixels[index]) * 299 + Int(pixels[index + 1]) * 587 + Int(pixels[index + 2]) * 114) / 1000
            lumaSum += luma
            if luma > 18 { brightPixelCount += 1 }
        }
        return Double(lumaSum) / Double(width * height) < 10 && brightPixelCount <= 1
    }
}

@MainActor extension UIView {
    func biliRenderedSnapshotImage() -> UIImage? {
        layoutIfNeeded()
        guard bounds.width > 1, bounds.height > 1 else { return nil }
        let format = UIGraphicsImageRendererFormat.default()
        format.opaque = true
        format.scale = window?.screen.scale ?? traitCollection.displayScale
        return UIGraphicsImageRenderer(bounds: bounds, format: format).image { context in
            UIColor.black.setFill()
            context.fill(bounds)
            if !drawHierarchy(in: bounds, afterScreenUpdates: false) { layer.render(in: context.cgContext) }
        }
    }
}

@MainActor enum DefaultPlayerRenderingEngine {
    static func make() -> PlayerRenderingEngine { AVPlayerHLSBridgeEngine() }
}

enum PlayerMetricsLog {
    nonisolated static let logger = Logger(subsystem: "cc.bili", category: "PlayerMetrics")
    nonisolated static let signposter = OSSignposter(logger: logger)
    struct RelatedCandidateClickContext: Sendable {
        let traceID, bvid: String
        let cid: Int
        let clickedAt: CFTimeInterval
        let state, source: String
        let requestedQuality: Int?
        let requestedCodec: String?
    }
    #if DEBUG
        @MainActor private static var startupTraceIDs: [String: String] = [:]
        @MainActor private static var startupTraceStartedAt: [String: CFTimeInterval] = [:]
        @MainActor private static var startupTraceOrder: [String] = []
        @MainActor private static var relatedCandidateTraces: [String: RelatedCandidateTrace] = [:]
        @MainActor private static var relatedCandidateTraceOrder: [String] = []
        @MainActor private static var latestRelatedTraceByCandidate: [String: String] = [:]
        @MainActor private static var relatedPrefetchTraceIDsByEvent: [String: Set<String>] = [:]
        private struct RelatedCandidateTrace {
            let traceID, bvid: String
            let cid: Int
            let source: String
            let createdAt: CFTimeInterval
            var visibleAt, selectedAt: CFTimeInterval?
            let requestedQuality: Int?
            let requestedCodec: String?
            var state: String
            var stateChangedAt: CFTimeInterval
            var clickedAt: CFTimeInterval?
            var consumed: Bool
            var events: [String]
        }
        @MainActor static func beginStartupTrace(metricsID: String, traceID: String) {
            startupTraceIDs[metricsID] = traceID
            startupTraceStartedAt[metricsID] = CACurrentMediaTime()
            startupTraceOrder.removeAll { $0 == metricsID }
            startupTraceOrder.append(metricsID)
            while startupTraceOrder.count > 64 {
                let expiredMetricsID = startupTraceOrder.removeFirst()
                startupTraceIDs[expiredMetricsID] = nil
                startupTraceStartedAt[expiredMetricsID] = nil
            }
        }
        @MainActor private static func associateStartupTraceIfNeeded(metricsID: String, traceID: String) {
            if startupTraceIDs[metricsID] != traceID { beginStartupTrace(metricsID: metricsID, traceID: traceID) }
        }
        @MainActor static func ensureRelatedCandidateTrace(
            bvid: String, cid: Int, source: String, requestedQuality: Int?, requestedCodec: String?, visible: Bool,
            at timestamp: CFTimeInterval = CACurrentMediaTime()) -> String {
            let key = relatedCandidateKey(bvid: bvid, cid: cid)
            if let existingID = latestRelatedTraceByCandidate[key], var existing = relatedCandidateTraces[existingID],
                timestamp >= existing.createdAt, timestamp - existing.createdAt < 120, !existing.consumed {
                if visible, existing.visibleAt == nil {
                    existing.visibleAt = timestamp
                    relatedCandidateTraces[existingID] = existing
                    trackRelatedPrefetchEvent("candidateVisible", traceID: existingID)
                    emitRelatedCandidateEvent(
                        traceID: existingID, bvid: bvid, cid: cid, source: existing.source, event: "candidateVisible",
                        at: timestamp, fields: ["visibility": "lazyTaskAppeared"])
                }
                return existingID
            }
            let traceID = String(UUID().uuidString.prefix(8)).lowercased()
            relatedCandidateTraces[traceID] = RelatedCandidateTrace(
                traceID: traceID, bvid: bvid, cid: cid, source: source, createdAt: timestamp,
                visibleAt: visible ? timestamp : nil, selectedAt: visible ? nil : timestamp,
                requestedQuality: requestedQuality, requestedCodec: requestedCodec,
                state: visible ? "visible" : "selected", stateChangedAt: timestamp, clickedAt: nil, consumed: false,
                events: [])
            latestRelatedTraceByCandidate[key] = traceID
            relatedCandidateTraceOrder.removeAll { $0 == traceID }
            relatedCandidateTraceOrder.append(traceID)
            let event = visible ? "candidateVisible" : "candidateSelected"
            trackRelatedPrefetchEvent(event, traceID: traceID)
            emitRelatedCandidateEvent(
                traceID: traceID, bvid: bvid, cid: cid, source: source, event: event, at: timestamp,
                fields: visible ? ["visibility": "lazyTaskAppeared"] : ["selection": "relatedStartup"])
            trimRelatedCandidateTraces()
            return traceID
        }
        @MainActor static func markRelatedCandidateSelected(
            traceID: String, fields: [String: String] = [:], at timestamp: CFTimeInterval = CACurrentMediaTime()) {
            guard var trace = relatedCandidateTraces[traceID] else { return }
            associateStartupTraceIfNeeded(metricsID: trace.bvid, traceID: traceID)
            guard trace.selectedAt == nil else { return }
            trace.selectedAt = timestamp
            trace.state = "selected"
            trace.stateChangedAt = timestamp
            relatedCandidateTraces[traceID] = trace
            trackRelatedPrefetchEvent("candidateSelected", traceID: traceID)
            emitRelatedCandidateEvent(
                traceID: traceID, bvid: trace.bvid, cid: trace.cid, source: trace.source, event: "candidateSelected",
                at: timestamp, fields: fields)
        }
        @MainActor static func updateRelatedCandidateTrace(
            traceID: String, event: String, state: String, fields: [String: String] = [:],
            at timestamp: CFTimeInterval = CACurrentMediaTime()) {
            guard var trace = relatedCandidateTraces[traceID] else { return }
            let preserveExistingProgress =
                event == "prefetchScheduled" && ["running", "completed", "completedUncached"].contains(trace.state)
            if !preserveExistingProgress { trace.state = state }
            trace.stateChangedAt = timestamp
            relatedCandidateTraces[traceID] = trace
            trackRelatedPrefetchEvent(event, traceID: traceID)
            emitRelatedCandidateEvent(
                traceID: traceID, bvid: trace.bvid, cid: trace.cid, source: trace.source, event: event, at: timestamp,
                fields: fields)
        }
        @MainActor static func markRelatedCandidateClicked(bvid: String, cid: Int) {
            let key = relatedCandidateKey(bvid: bvid, cid: cid)
            let timestamp = CACurrentMediaTime()
            guard let traceID = latestRelatedTraceByCandidate[key], var trace = relatedCandidateTraces[traceID] else {
                diagnostic(
                    "[StartupTrace] candidate=\(bvid):\(cid) event=userClicked source=relatedRow traceID=unmatched")
                return }
            trace.clickedAt = timestamp
            relatedCandidateTraces[traceID] = trace
            trackRelatedPrefetchEvent("userClicked", traceID: traceID)
            emitRelatedCandidateEvent(
                traceID: traceID, bvid: bvid, cid: cid, source: trace.source, event: "userClicked", at: timestamp,
                fields: ["prefetchStateAtClick": trace.state])
        }
        @MainActor static func takeRelatedCandidateClickContext(bvid: String, cid: Int?
        ) -> RelatedCandidateClickContext? {
            let exactTraceID = cid.flatMap {
                $0 > 0 ? latestRelatedTraceByCandidate[relatedCandidateKey(bvid: bvid, cid: $0)] : nil
            }
            let traceID = exactTraceID
                ?? relatedCandidateTraces.values.filter { $0.bvid == bvid && $0.clickedAt != nil && !$0.consumed }
                    .max { ($0.clickedAt ?? 0) < ($1.clickedAt ?? 0) }?.traceID
            guard let traceID, var trace = relatedCandidateTraces[traceID], let clickedAt = trace.clickedAt,
                !trace.consumed, CACurrentMediaTime() - clickedAt < 120 else { return nil }
            trace.consumed = true
            relatedCandidateTraces[traceID] = trace
            return RelatedCandidateClickContext(
                traceID: trace.traceID, bvid: trace.bvid, cid: trace.cid, clickedAt: clickedAt, state: trace.state,
                source: trace.source, requestedQuality: trace.requestedQuality, requestedCodec: trace.requestedCodec)
        }
        @MainActor @discardableResult static func recordStartupTraceEvent(
            metricsID: String, event: String, fields: [String: String] = [:],
            kind: PlayerPerformanceEvent.Kind = .startupScheduler, at timestamp: CFTimeInterval = CACurrentMediaTime()
        ) -> Bool {
            guard let traceID = startupTraceIDs[metricsID] else { return false }
            var values = ["event=\(event)", "traceID=\(traceID)", "monoMs=\(String(format: "%.3f", timestamp * 1_000))",
            ]
            if let startedAt = startupTraceStartedAt[metricsID] {
                values.append("elapsedMs=\(String(format: "%.1f", max((timestamp - startedAt) * 1_000, 0)))")
            }
            values.append(contentsOf: fields.keys.sorted().map { "\($0)=\(fields[$0] ?? "-")" })
            record(kind, metricsID: metricsID, message: values.joined(separator: " "))
            return true
        }
        nonisolated static func enqueueStartupTraceEvent(
            metricsID: String, event: String, fields: [String: String] = [:],
            kind: PlayerPerformanceEvent.Kind = .manifestStage, at timestamp: CFTimeInterval = CACurrentMediaTime()) {
            Task { @MainActor in
                recordStartupTraceEvent(metricsID: metricsID, event: event, fields: fields, kind: kind, at: timestamp)
            }
        }
        @MainActor static func relatedPrefetchFunnelSummary() -> String {
            let names = [
                "candidateVisible", "candidateSelected", "prefetchScheduled", "prefetchStarted", "prefetchNotScheduled",
                "prefetchCompleted", "prefetchFailed", "prefetchCancelled", "userClicked", "clickState.completed",
                "clickState.completedUncached", "clickState.running", "clickState.scheduled", "clickState.notScheduled",
                "clickState.failed", "clickState.cancelled", "clickState.expired", "clickState.evicted",
                "consume.completedCacheHit", "consume.pendingJoin", "consume.missNoPrefetch", "consume.unknownMiss",
                "consume.missExpired", "consume.missEvicted", "consume.missDifferentIdentity",
                "consume.missDifferentQuality", "consume.missDifferentCodec", "consume.prefetchFailed",
                "consume.completedUncached", "lead.lt200ms", "lead.200-500ms", "lead.500-1000ms", "lead.1-2s",
                "lead.gt2s", "lead.unknown", "qualityMatch.true", "qualityMatch.false", "codecPolicyMatch.true",
                "codecPolicyMatch.false", "preloadSource.relatedRow", "preloadSource.relatedStartup",
                "preloadSource.startup", "preloadSource.home", "preloadSource.dynamic", "preloadSource.history",
                "preloadSource.manual", "preloadSource.other", ]
            return names.map { "\($0)=\(relatedPrefetchTraceIDsByEvent[$0]?.count ?? 0)" }.joined(separator: ",")
        }
        @MainActor static func recordRelatedCandidateClickResolution(
            traceID: String, stateAtClick: String, consumeResult: String, leadBucket: String, qualityMatch: Bool?,
            codecPolicyMatch: Bool?, preloadSource: String, at timestamp: CFTimeInterval) {
            for name in ["clickState.\(stateAtClick)", "consume.\(consumeResult)", "lead.\(leadBucket)",
                "preloadSource.\(preloadSource)", ] {
                trackRelatedPrefetchEvent(name, traceID: traceID)
            }
            if let qualityMatch { trackRelatedPrefetchEvent("qualityMatch.\(qualityMatch)", traceID: traceID) }
            if let codecPolicyMatch {
                trackRelatedPrefetchEvent("codecPolicyMatch.\(codecPolicyMatch)", traceID: traceID)
            }
            guard let trace = relatedCandidateTraces[traceID] else { return }
            emitRelatedCandidateEvent(
                traceID: traceID, bvid: trace.bvid, cid: trace.cid, source: trace.source, event: "foregroundConsume",
                at: timestamp, fields: [
                    "stateAtClick": stateAtClick, "consumeResult": consumeResult, "prefetchLeadTimeBucket": leadBucket,
                    "qualityMatch": qualityMatch.map { $0 ? "true" : "false" } ?? "unknown",
                    "codecPolicyMatch": codecPolicyMatch.map { $0 ? "true" : "false" } ?? "unknown",
                    "preloadSource": preloadSource, ])
            if let trace = relatedCandidateTraces[traceID], !trace.events.isEmpty {
                PlayerPerformanceStore.shared.record(.startupScheduler, metricsID: trace.bvid,
                    message: "relatedPrefetchTrace " + trace.events.joined(separator: "\n"))
            }
        }
        @MainActor private static func emitRelatedCandidateEvent(
            traceID: String, bvid: String, cid: Int, source: String, event: String, at timestamp: CFTimeInterval,
            fields: [String: String]) {
            let elapsed = max((timestamp - (relatedCandidateTraces[traceID]?.createdAt ?? timestamp)) * 1_000, 0)
            let values = ["[StartupTrace]", "traceID=\(traceID)", "candidate=\(bvid):\(cid)", "traceSource=\(source)",
                    "event=\(event)", "elapsedMs=\(String(format: "%.1f", elapsed))",
                    "monoMs=\(String(format: "%.3f", timestamp * 1_000))",
                ] + fields.keys.sorted().map { "\($0)=\(fields[$0] ?? "-")" }
            let message = values.joined(separator: " ")
            if var trace = relatedCandidateTraces[traceID] {
                trace.events.append(message)
                if trace.events.count > 24 { trace.events.removeFirst(trace.events.count - 24) }
                relatedCandidateTraces[traceID] = trace
            }
            diagnostic(message)
        }
        @MainActor private static func relatedCandidateKey(bvid: String, cid: Int) -> String { "\(bvid):\(cid)" }
        @MainActor private static func trackRelatedPrefetchEvent(_ event: String, traceID: String) {
            var traceIDs = relatedPrefetchTraceIDsByEvent[event, default: []]
            guard traceIDs.count < 4_096 || traceIDs.contains(traceID) else { return }
            traceIDs.insert(traceID)
            relatedPrefetchTraceIDsByEvent[event] = traceIDs
        }
        @MainActor private static func trimRelatedCandidateTraces() {
            while relatedCandidateTraceOrder.count > 96 {
                let removedID = relatedCandidateTraceOrder.removeFirst()
                if let removed = relatedCandidateTraces.removeValue(forKey: removedID),
                    latestRelatedTraceByCandidate[relatedCandidateKey(bvid: removed.bvid, cid: removed.cid)]
                        == removedID {
                    latestRelatedTraceByCandidate[relatedCandidateKey(bvid: removed.bvid, cid: removed.cid)] = nil
                }
            }
        }
    #endif
    nonisolated static func beginSignpostedInterval(_ name: StaticString, message _: String? = nil
    ) -> OSSignpostIntervalState {
        signposter.beginInterval(name)
    }
    nonisolated static func endSignpostedInterval(
        _ name: StaticString, _ state: OSSignpostIntervalState, message _: String? = nil) {
        signposter.endInterval(name, state)
    }
    nonisolated static func signpostEvent(_ name: StaticString, message _: String? = nil) { signposter.emitEvent(name) }
    nonisolated static func withSignpostedInterval<T>(
        _ name: StaticString, message: String? = nil, _ operation: () throws -> T) rethrows -> T {
        let state = beginSignpostedInterval(name, message: message)
        defer { endSignpostedInterval(name, state) }
        return try operation()
    }
    nonisolated static func withSignpostedInterval<T>(
        _ name: StaticString, message: String? = nil, _ operation: () async throws -> T) async rethrows -> T {
        let state = beginSignpostedInterval(name, message: message)
        defer { endSignpostedInterval(name, state) }
        return try await operation()
    }
    @MainActor static func record(
        _ event: PlayerPerformanceEvent.Kind, metricsID: String, title: String? = nil, message: String? = nil) {
        #if DEBUG
            var enrichedMessage = message
            if let traceID = startupTraceIDs[metricsID], enrichedMessage?.contains("traceID=") != true {
                enrichedMessage = [enrichedMessage, "traceID=\(traceID)"].compactMap { $0 }.joined(separator: " ")
            }
            let traceField = startupTraceIDs[metricsID].map { "traceID=\($0)" }
        #else
            let enrichedMessage = message
        #endif
        PlayerPerformanceStore.shared.record(event, metricsID: metricsID, title: title, message: enrichedMessage)
        var diagnosticFields = [
            "event=\(event.title)", "metricsID=\(metricsID)", title.map { "title=\(shortTitle($0))" },
            enrichedMessage.map { "message=\($0)" }, ]
        #if DEBUG
            diagnosticFields.insert(traceField, at: 2)
            if event == .firstFrame {
                startupTraceIDs[metricsID] = nil
                startupTraceOrder.removeAll { $0 == metricsID }
            }
        #endif
        diagnostic(diagnosticFields.compactMap { $0 }.joined(separator: " "))
    }
    nonisolated static func diagnostic(_ message: String) {
        let line = "\(PlayerDiagnosticsTimestampFormatter.iso8601UTCString()) \(message)"
        Task.detached(priority: .utility) { await PlayerDiagnosticsFileWriter.shared.enqueue(line) }
    }
    nonisolated static func elapsedMilliseconds(since start: CFTimeInterval) -> Double {
        (CACurrentMediaTime() - start) * 1000
    }
    nonisolated static func shortTitle(_ title: String) -> String {
        let trimmed = title.replacingOccurrences(of: "\n", with: " ")
        return trimmed.count <= 36 ? trimmed : "\(trimmed.prefix(36))..."
    }
}

nonisolated enum PlayerDiagnosticsTimestampFormatter {
    static func iso8601UTCString(for date: Date = Date()) -> String {
        var seconds = time_t(floor(date.timeIntervalSince1970))
        var utcTime = tm()
        gmtime_r(&seconds, &utcTime)
        let year = max(0, min(9999, Int(utcTime.tm_year) + 1900))
        let month = max(1, min(12, Int(utcTime.tm_mon) + 1))
        let day = max(1, min(31, Int(utcTime.tm_mday)))
        let hour = max(0, min(23, Int(utcTime.tm_hour)))
        let minute = max(0, min(59, Int(utcTime.tm_min)))
        let second = max(0, min(60, Int(utcTime.tm_sec)))
        let bytes: [UInt8] = [
            UInt8(48 + (year / 1000) % 10), UInt8(48 + (year / 100) % 10), UInt8(48 + (year / 10) % 10),
            UInt8(48 + year % 10), 45, UInt8(48 + (month / 10) % 10), UInt8(48 + month % 10), 45,
            UInt8(48 + (day / 10) % 10), UInt8(48 + day % 10), 84, UInt8(48 + (hour / 10) % 10), UInt8(48 + hour % 10),
            58, UInt8(48 + (minute / 10) % 10), UInt8(48 + minute % 10), 58, UInt8(48 + (second / 10) % 10),
            UInt8(48 + second % 10), 90, ]
        return String(decoding: bytes, as: UTF8.self)
    }
}

nonisolated enum PlayerDiagnosticsLogMaintenance {
    static let defaultMaximumFileBytes = 1_536 * 1024
    static let defaultRetainedFileBytes = 768 * 1024
    static func excludeFromBackupIfNeeded(at url: URL) {
        var resourceValues = URLResourceValues()
        resourceValues.isExcludedFromBackup = true
        var mutableURL = url
        try? mutableURL.setResourceValues(resourceValues)
    }
    @discardableResult static func trimIfNeeded(
        at url: URL, maximumBytes: Int = defaultMaximumFileBytes, retainedBytes: Int = defaultRetainedFileBytes
    ) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        let safeMaximumBytes = max(1, maximumBytes)
        let safeRetainedBytes = max(1, min(retainedBytes, safeMaximumBytes))
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
            let fileSize = (attributes[.size] as? NSNumber)?.intValue, fileSize > safeMaximumBytes,
            let handle = try? FileHandle(forReadingFrom: url) else { return false }
        let readOffset = UInt64(max(0, fileSize - safeRetainedBytes))
        let rawTail: Data
        do {
            try handle.seek(toOffset: readOffset)
            rawTail = try handle.readToEnd() ?? Data()
            try handle.close()
        } catch {
            try? handle.close()
            return false
        }
        var trimmedData = rawTail
        if readOffset > 0, let newlineIndex = rawTail.firstIndex(of: 0x0A) {
            let nextIndex = rawTail.index(after: newlineIndex)
            if nextIndex < rawTail.endIndex { trimmedData = Data(rawTail[nextIndex...]) }
        }
        guard (try? trimmedData.write(to: url, options: .atomic)) != nil else { return false }
        excludeFromBackupIfNeeded(at: url)
        return true
    }
}

actor PlayerDiagnosticsFileWriter {
    static let shared = PlayerDiagnosticsFileWriter()
    nonisolated static let defaultFlushDelayNanoseconds: UInt64 = 3_000_000_000
    nonisolated static let defaultMaximumPendingLineCount = 96
    private let fileName: String
    private let directoryURLOverride: URL?
    private let flushDelayNanoseconds: UInt64
    private let maximumPendingLineCount: Int
    private let trimCheckByteInterval = 64 * 1024
    private var pendingLines: [String] = []
    private var flushTask: Task<Void, Never>?
    private var bytesWrittenSinceLastTrimCheck = 0
    init(
        fileName: String = "player-diagnostics.log",
        directoryURL: URL? = nil,
        flushDelayNanoseconds: UInt64 = defaultFlushDelayNanoseconds,
        maximumPendingLineCount: Int = defaultMaximumPendingLineCount
    ) {
        self.fileName = fileName
        self.directoryURLOverride = directoryURL
        self.flushDelayNanoseconds = flushDelayNanoseconds
        self.maximumPendingLineCount = max(1, maximumPendingLineCount)
    }
    var pendingLineCount: Int { pendingLines.count }
    func enqueue(_ line: String) {
        pendingLines.append(line)
        if pendingLines.count >= maximumPendingLineCount {
            flushTask?.cancel()
            flushTask = nil
            flush()
            return }
        guard flushTask == nil else { return }
        let delay = flushDelayNanoseconds
        flushTask = Task.detached(priority: .utility) { [weak self] in
            try? await Task.sleep(nanoseconds: delay)
            if !Task.isCancelled { await self?.flush() }
        }
    }
    func flushNow() {
        flushTask?.cancel()
        flushTask = nil
        flush()
    }
    func performStartupMaintenance() {
        guard let directory = resolvedDirectoryURL() else {
            return }
        let url = directory.appendingPathComponent(fileName)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        PlayerDiagnosticsLogMaintenance.excludeFromBackupIfNeeded(at: url)
        _ = PlayerDiagnosticsLogMaintenance.trimIfNeeded(at: url)
        bytesWrittenSinceLastTrimCheck = 0
    }
    private func resolvedDirectoryURL() -> URL? {
        directoryURLOverride ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
    }
    private func flush() {
        flushTask = nil
        guard !pendingLines.isEmpty,
            let directory = resolvedDirectoryURL() else { return }
        let lines = pendingLines
        pendingLines.removeAll(keepingCapacity: true)
        guard let data = (lines.joined(separator: "\n") + "\n").data(using: .utf8) else { return }
        #if DEBUG
            print(lines.map { "[PlayerDiagnostics] \($0)" }.joined(separator: "\n") + "\n", terminator: "")
        #endif
        let url = directory.appendingPathComponent(fileName)
        guard FileManager.default.fileExists(atPath: url.path) else {
            if (try? data.write(to: url, options: .atomic)) != nil {
                PlayerDiagnosticsLogMaintenance.excludeFromBackupIfNeeded(at: url)
                bytesWrittenSinceLastTrimCheck = data.count
            }
            return }
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        defer { try? handle.close() }
        handle.seekToEndOfFile()
        handle.write(data)
        bytesWrittenSinceLastTrimCheck += data.count
        if bytesWrittenSinceLastTrimCheck >= trimCheckByteInterval {
            bytesWrittenSinceLastTrimCheck = 0
            _ = PlayerDiagnosticsLogMaintenance.trimIfNeeded(at: url)
        }
    }
}

struct PlayerPerformanceEvent: Identifiable, Equatable {
    enum Kind: Equatable, Sendable {
        case routeOpen, detailLoadStart, detailLoaded, playURLStart, playURLLoaded, playerCreated
        case prepareRequested, mediaPrepared, prepareReturned, playRequested, firstFrame
        case startupBreakdown, startupScheduler, buffering, failed, network, accessLog, decodeLog
        case mediaCache, playbackHitch, manifestStage, qualitySupplement, resumeDecision, resumeRecovery
        case manualResumeRecovery, seek, seekRecovery, speedBoost, playbackRecovery
        var title: String {
            switch self {
            case .manifestStage: "Manifest"
            case .qualitySupplement: "Supplement"
            case .resumeDecision: "续播"
            case .resumeRecovery: "续播验证"
            case .manualResumeRecovery: "手动续播"
            case .seek: "Seek"
            case .seekRecovery: "Seek 恢复"
            case .speedBoost: "倍速"
            case .playbackRecovery: "播放恢复"
            case .routeOpen: "打开视频"
            case .detailLoadStart: "详情开始"
            case .detailLoaded: "详情完成"
            case .playURLStart: "播放地址开始"
            case .playURLLoaded: "播放地址完成"
            case .playerCreated: "播放器创建"
            case .prepareRequested: "Prepare 开始"
            case .mediaPrepared: "媒体准备完成"
            case .prepareReturned: "Prepare 返回"
            case .playRequested: "播放请求"
            case .firstFrame: "首帧"
            case .startupBreakdown: "首帧分段"
            case .startupScheduler: "首帧调度"
            case .buffering: "缓冲"
            case .failed: "失败"
            case .network: "网络"
            case .accessLog: "AccessLog"
            case .decodeLog: "Decode"
            case .mediaCache: "媒体缓存"
            case .playbackHitch: "卡顿"
            }
        }
    }
    let id = UUID()
    let date = Date()
    let kind: Kind
    let metricsID: String
    let title, message: String?
}

struct PlayerPerformanceTimelineEntry: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    let date: Date
    let elapsedMilliseconds: Int?
    let title: String
    let message: String?
    var compactDescription: String {
        let elapsed = elapsedMilliseconds.map { "\($0)ms" } ?? "-"
        guard let message, !message.isEmpty else { return "\(elapsed) \(title)" }
        return "\(elapsed) \(title) · \(message)"
    }
}

struct PlayerPerformanceSampleGroup: Identifiable, Equatable {
    static let minimumReliableSampleCount = 5
    let id: String
    let quality: Int?
    let cdnKey, cdnTitle, networkKey, networkTitle, startupSourceKey, startupSourceTitle, codecKey, codecTitle: String
    let avPlayerStartupPathOptimizationExperimentEnabled: Bool?
    let playerCreationModeKey, playerCreationModeTitle: String
    let piliPlusStylePlayURLSelectionExperimentEnabled, relatedEarlyPlayURLPrefetchExperimentEnabled: Bool?
    let relatedStartupPackageWarmupExperimentEnabled: Bool?
    let playURLSelectionStrategyKey, playURLSelectionStrategyTitle: String
    let sampleCount: Int
    let lastUpdatedAt: Date
    let averageDetailMilliseconds, averagePlayURLMilliseconds, averagePrepareMilliseconds: Int?
    let averageFirstFrameMilliseconds, p50FirstFrameMilliseconds, p90FirstFrameMilliseconds: Int?
    let averagePlayerFirstFrameMilliseconds, averageSeekRecoveryMilliseconds: Int?
    let averageSeekBufferReadyCoveragePercent, averageObservedBitrateKilobitsPerSecond: Int?
    let slowStartupCount, failedCount, bufferCount, seekCount, seekRecoverySlowCount, accessLogStallCount: Int
    let speedBoostInterruptionCount: Int
    var qualityTitle: String {
        guard let quality else { return "未知画质" }
        switch quality {
        case 127: return "8K"
        case 126: return "杜比视界"
        case 125: return "HDR"
        case 120: return "4K"
        case 116: return "1080P 高帧率"
        case 112: return "1080P 高码率"
        case 80: return "1080P"
        case 74: return "720P 高帧率"
        case 64: return "720P"
        case 32: return "480P"
        case 16: return "360P"
        case 6: return "240P"
        default: return "Q\(quality)"
        }
    }
    var title: String { "\(qualityTitle) · \(codecTitle)" }
    var subtitle: String {
        let sampleText = hasSufficientSamples ? "\(sampleCount) 次样本" : "\(sampleCount) 次样本（样本偏少）"
        return [cdnTitle, networkTitle, startupSourceTitle,
            AVPlayerStartupPathOptimizationExperiment.sampleGroupStateTitle(
                for: avPlayerStartupPathOptimizationExperimentEnabled), playerCreationModeTitle,
            PiliPlusStylePlayURLSelectionExperiment.sampleGroupStateTitle(
                for: piliPlusStylePlayURLSelectionExperimentEnabled),
            RelatedPlaybackEarlyPlayURLPrefetchPolicy.diagnosticStateTitle(
                for: relatedEarlyPlayURLPrefetchExperimentEnabled),
            RelatedPlaybackStartupPackageWarmupPolicy.diagnosticStateTitle(
                for: relatedStartupPackageWarmupExperimentEnabled), playURLSelectionStrategyTitle, sampleText,
        ].joined(separator: " · ")
    }
    var hasSufficientSamples: Bool { sampleCount >= Self.minimumReliableSampleCount }
    static func median(_ values: [Int]) -> Int? {
        guard !values.isEmpty else { return nil }
        let sortedValues = values.sorted()
        let middleIndex = sortedValues.count / 2
        return sortedValues.count.isMultiple(of: 2)
            ? Int((Double(sortedValues[middleIndex - 1]) + Double(sortedValues[middleIndex])) / 2)
            : sortedValues[middleIndex]
    }
    var issueCount: Int {
        slowStartupCount + failedCount + bufferCount + seekRecoverySlowCount + accessLogStallCount
            + speedBoostInterruptionCount
    }
    var recommendationScore: Int {
        let startup = averageFirstFrameMilliseconds ?? averagePlayerFirstFrameMilliseconds ?? 1_600
        return startup + (averagePlayURLMilliseconds ?? 600) / 2 + (averagePrepareMilliseconds ?? 600) / 3
            + slowStartupCount * 800 + failedCount * 1_600 + bufferCount * 450 + seekRecoverySlowCount * 700
            + accessLogStallCount * 700 + speedBoostInterruptionCount * 450
    }
}

private struct RunningIntAverage {
    var sum = 0
    var count = 0
    mutating func add(_ value: Int?) {
        guard let value else { return }
        sum += value
        count += 1
    }
    var average: Int? { count > 0 ? Int((Double(sum) / Double(count)).rounded()) : nil }
}

private struct PlayerPerformanceSampleGroupAccumulator {
    let id: String
    let quality: Int?
    let cdnKey, cdnTitle, networkKey, networkTitle, startupSourceKey, startupSourceTitle, codecKey, codecTitle: String
    let avPlayerStartupPathOptimizationExperimentEnabled: Bool?
    let playerCreationModeKey, playerCreationModeTitle: String
    let piliPlusStylePlayURLSelectionExperimentEnabled, relatedEarlyPlayURLPrefetchExperimentEnabled: Bool?
    let relatedStartupPackageWarmupExperimentEnabled: Bool?
    let playURLSelectionStrategyKey, playURLSelectionStrategyTitle: String
    var sampleCount = 0
    var lastUpdatedAt = Date.distantPast
    var detail = RunningIntAverage()
    var playURL = RunningIntAverage()
    var prepare = RunningIntAverage()
    var firstFrame = RunningIntAverage()
    var firstFrameValues: [Int] = []
    var playerFirstFrame = RunningIntAverage()
    var seekRecovery = RunningIntAverage()
    var seekBufferReadyCoverage = RunningIntAverage()
    var observedBitrate = RunningIntAverage()
    var slowStartupCount = 0
    var failedCount = 0
    var bufferCount = 0
    var seekCount = 0
    var seekRecoverySlowCount = 0
    var accessLogStallCount = 0
    var speedBoostInterruptionCount = 0
    mutating func record(_ session: PlayerPerformanceSession) {
        sampleCount += 1
        lastUpdatedAt = max(lastUpdatedAt, session.lastUpdatedAt)
        detail.add(session.detailLoadMilliseconds)
        playURL.add(session.playURLMilliseconds)
        prepare.add(session.prepareMilliseconds)
        firstFrame.add(session.firstFrameTotalMilliseconds)
        if let total = session.firstFrameTotalMilliseconds { firstFrameValues.append(total) }
        playerFirstFrame.add(session.firstFramePlayerMilliseconds)
        seekRecovery.add(session.lastSeekRecoveryMilliseconds)
        seekBufferReadyCoverage.add(session.lastSeekBufferReadyCoveragePercent)
        observedBitrate.add(session.observedBitrateKilobitsPerSecond)
        if session.failureMessage != nil { failedCount += 1 }
        if isSlowStartup(session) { slowStartupCount += 1 }
        bufferCount += session.bufferCount
        seekCount += session.seekCount
        seekRecoverySlowCount += session.seekRecoverySlowCount
        accessLogStallCount += session.accessLogStallCount ?? 0
        speedBoostInterruptionCount += session.speedBoostInterruptionCount
    }
    func makeGroup() -> PlayerPerformanceSampleGroup {
        PlayerPerformanceSampleGroup(
            id: id, quality: quality, cdnKey: cdnKey, cdnTitle: cdnTitle, networkKey: networkKey,
            networkTitle: networkTitle, startupSourceKey: startupSourceKey, startupSourceTitle: startupSourceTitle,
            codecKey: codecKey, codecTitle: codecTitle,
            avPlayerStartupPathOptimizationExperimentEnabled: avPlayerStartupPathOptimizationExperimentEnabled,
            playerCreationModeKey: playerCreationModeKey, playerCreationModeTitle: playerCreationModeTitle,
            piliPlusStylePlayURLSelectionExperimentEnabled: piliPlusStylePlayURLSelectionExperimentEnabled,
            relatedEarlyPlayURLPrefetchExperimentEnabled: relatedEarlyPlayURLPrefetchExperimentEnabled,
            relatedStartupPackageWarmupExperimentEnabled: relatedStartupPackageWarmupExperimentEnabled,
            playURLSelectionStrategyKey: playURLSelectionStrategyKey,
            playURLSelectionStrategyTitle: playURLSelectionStrategyTitle, sampleCount: sampleCount,
            lastUpdatedAt: lastUpdatedAt, averageDetailMilliseconds: detail.average,
            averagePlayURLMilliseconds: playURL.average, averagePrepareMilliseconds: prepare.average,
            averageFirstFrameMilliseconds: firstFrame.average,
            p50FirstFrameMilliseconds: PlayerPerformanceSampleGroup.median(firstFrameValues),
            p90FirstFrameMilliseconds: percentile90(in: firstFrameValues),
            averagePlayerFirstFrameMilliseconds: playerFirstFrame.average,
            averageSeekRecoveryMilliseconds: seekRecovery.average,
            averageSeekBufferReadyCoveragePercent: seekBufferReadyCoverage.average,
            averageObservedBitrateKilobitsPerSecond: observedBitrate.average,
            slowStartupCount: slowStartupCount, failedCount: failedCount, bufferCount: bufferCount,
            seekCount: seekCount, seekRecoverySlowCount: seekRecoverySlowCount,
            accessLogStallCount: accessLogStallCount, speedBoostInterruptionCount: speedBoostInterruptionCount)
    }
    private func isSlowStartup(_ session: PlayerPerformanceSession) -> Bool {
        session.firstFrameTotalMilliseconds.map { $0 >= 2_000 } == true
            || session.firstFramePlayerMilliseconds.map { $0 >= 1_500 } == true
            || session.playURLMilliseconds.map { $0 >= 1_000 } == true
            || session.prepareMilliseconds.map { $0 >= 1_400 } == true
    }
    private func percentile90(in values: [Int]) -> Int? {
        guard !values.isEmpty else { return nil }
        let sortedValues = values.sorted()
        let index = min(max(Int((Double(sortedValues.count) * 0.9).rounded(.up)) - 1, 0), sortedValues.count - 1)
        return sortedValues[index]
    }
}

private actor PlayerPerformanceSessionPersistenceWriter {
    static let shared = PlayerPerformanceSessionPersistenceWriter()
    nonisolated static func persistSynchronously(_ sessions: [PlayerPerformanceSession], forKey key: String) {
        if let data = try? JSONEncoder.bili.encode(sessions) { UserDefaults.standard.set(data, forKey: key) }
    }
    func persist(_ sessions: [PlayerPerformanceSession], forKey key: String) {
        Self.persistSynchronously(sessions, forKey: key)
    }
}

struct PlayerStartupPerformanceSample: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var date = Date()
    let firstFrameTotalMilliseconds, firstFramePlayerMilliseconds, prepareToFrameMilliseconds: Int?
    let playToFrameMilliseconds, endpointMilliseconds, layerMilliseconds, readyMilliseconds, renderMilliseconds: Int?
    let decodedMilliseconds, ksRenderMilliseconds, ffmpegMilliseconds: Int?
    var ffmpegOpenMilliseconds: Int? = nil
    var ffmpegFindMilliseconds: Int? = nil
    var ffmpegReadyMilliseconds: Int? = nil
    let frameDecodedMilliseconds, frameFetchedMilliseconds, displayEnqueueMilliseconds, metalDrawMilliseconds: Int?
    var probe: String? = nil
    let codec: String?
    var frameRate: String? = nil
    let resolution: String?
    let breakdownMessage: String
}

struct PlayerPerformanceSession: Identifiable, Codable, Equatable, Sendable {
    let id: String
    var metricsID: String { id }
    var title: String?
    var openedAt, detailStartedAt, playURLStartedAt, playURLLoadedAt, playerCreatedAt, prepareStartedAt: Date?
    var prepareReturnedAt, playRequestedAt, firstFrameAt: Date?
    var lastUpdatedAt = Date()
    var eventCount = 0
    var detailLoadMilliseconds, playURLMilliseconds, mediaPreparedMilliseconds, prepareMilliseconds: Int?
    var resumeApplyMilliseconds: Int?
    var resumeRecoveryCount = 0
    var resumeRecoverySlowCount = 0
    var lastResumeRecoveryMilliseconds, firstFrameTotalMilliseconds, firstFramePlayerMilliseconds: Int?
    var bufferCount = 0
    var seekCount = 0
    var seekRecoveryCount = 0
    var seekRecoverySlowCount = 0
    var lastSeekRecoveryMilliseconds: Int?
    var speedBoostCount = 0
    var speedBoostInterruptionCount = 0
    var lastBufferMessage, networkMessage, hlsStartupMessage, startupSchedulerMessage: String?
    var relatedPrefetchTraceMessage, accessLogMessage, decodeLogMessage: String?
    var observedBitrateKilobitsPerSecond, indicatedBitrateKilobitsPerSecond, accessLogStallCount: Int?
    var accessLogTransferMilliseconds: Int?
    var accessLogBytesTransferred: Int64?
    var accessLogMediaRequestCount: Int?
    var mediaCacheMessage, manifestStageMessage, qualitySupplementMessage, resumeDecisionMessage: String?
    var resumeRecoveryMessage, manualResumeRecoveryMessage, seekMessage, seekRecoveryMessage, speedBoostMessage: String?
    var playbackRecoveryCount = 0
    var playbackRecoveryFailureCount = 0
    var playbackRecoveryMessage, cdnHostMessage, selectedQualityMessage, detailSourceMessage: String?
    var prepareStageMessage, startupGapMessage, startupBreakdownMessage: String?
    var startupQuality, startupTargetQuality: Int?
    var startupCodec, startupDecisionMessage, startupCDNKey, startupCDNTitle, startupNetworkKey: String?
    var startupNetworkTitle: String?
    var avPlayerStartupPathOptimizationExperimentEnabled: Bool?
    var startupPlayerCreationMode: String?
    var piliPlusStylePlayURLSelectionExperimentEnabled, relatedEarlyPlayURLPrefetchExperimentEnabled: Bool?
    var relatedStartupPackageWarmupExperimentEnabled: Bool?
    var startupSource, startupPlayURLSource: String?
    var startupPlayURLVariantCount: Int?
    var startupRoutePlanState: String?
    var startupRoutePlanMilliseconds: Int?
    var startupRoutePrebuildState: String?
    var startupRoutePrebuildMilliseconds: Int?
    var startupPackageRoutePlanState, startupPackageRangeState, startupRangeWarmState: String?
    var startupRangeWarmMilliseconds: Int?
    var startupPackageMessage: String?
    var lastSeekBufferReadyCoveragePercent: Int?
    var failureMessage: String?
    var recentStartupSamples: [PlayerStartupPerformanceSample] = []
    var timeline: [PlayerPerformanceTimelineEntry] = []
    func sanitizedForPersistence() -> PlayerPerformanceSession {
        var copy = self
        copy.timeline = []
        return copy
    }
}

struct PlayerPerformanceStoreUpdate { let metricsID: String? }

enum PlayerPerformanceCopyTextFormatter {
    private static let recoveryBaselineRunID = UUID().uuidString
    static func millisecondsText(_ value: Int?) -> String {
        guard let value else { return "-" }
        return value >= 1000 ? String(format: "%.2fs", Double(value) / 1000) : "\(value)ms"
    }
    static func performanceLogCopyText(
        sessions: [PlayerPerformanceSession], sampleGroups: [PlayerPerformanceSampleGroup],
        relatedPrefetchFunnelSummary: String? = nil) -> String {
        let reportableSessions = sessions.filter(isReportableSession)
        let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "-"
        let appBuild = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "-"
        var sections = ["CiliCili 播放性能日志", "generated: \(copyDateFormatter.string(from: Date()))",
            "recoveryBaselineSchema: 1 exportRunID: \(recoveryBaselineRunID)",
            "exportApp: \(appVersion) build: \(appBuild)",
            "device: \(UIDevice.current.model) system: \(UIDevice.current.systemVersion)",
            "recoveryEvidence: sampled video-output timestamps / seek state; not display presentation",
            "sessions: \(reportableSessions.count)", ]
        if let relatedPrefetchFunnelSummary, !relatedPrefetchFunnelSummary.isEmpty {
            sections.append("relatedPrefetchFunnel:\n  \(relatedPrefetchFunnelSummary)")
        }
        if !sampleGroups.isEmpty {
            let sampleLines = sampleGroups.map { group in
                "  \(group.title) · \(group.subtitle)\n    totalFirstFrameAvg=\(millisecondsText(group.averageFirstFrameMilliseconds)) p50=\(millisecondsText(group.p50FirstFrameMilliseconds)) p90=\(millisecondsText(group.p90FirstFrameMilliseconds)) playerFirstFrame=\(millisecondsText(group.averagePlayerFirstFrameMilliseconds)) playURL=\(millisecondsText(group.averagePlayURLMilliseconds)) prepare=\(millisecondsText(group.averagePrepareMilliseconds)) buffers=\(group.bufferCount) slow=\(group.slowStartupCount) failures=\(group.failedCount)"
            }
            sections.append((["启动样本"] + sampleLines).joined(separator: "\n"))
        }
        if reportableSessions.isEmpty {
            sections.append("暂无性能样本")
        } else {
            sections.append("最近播放会话")
            sections.append(
                contentsOf: reportableSessions.map { performanceCopyText(metricsID: $0.metricsID, session: $0) })
        }
        #if DEBUG
            let recoveryText = RecoveryTraceStore.shared.exportText()
            if !recoveryText.isEmpty { sections.append(recoveryText) }
        #endif
        return redactedDiagnosticText(sections.joined(separator: "\n\n"))
    }
    nonisolated static func isReportableSession(_ session: PlayerPerformanceSession) -> Bool {
        session.playURLMilliseconds != nil || session.prepareMilliseconds != nil
            || session.firstFrameTotalMilliseconds != nil || session.firstFramePlayerMilliseconds != nil
            || !session.recentStartupSamples.isEmpty || session.failureMessage != nil
    }
    static func performanceCopyText(metricsID: String, session: PlayerPerformanceSession?) -> String {
        guard let session else { return "播放性能\nmetricsID: \(metricsID)\n暂无性能样本" }
        var lines = ["播放性能测试结果", "metricsID: \(metricsID)", "title: \(session.title ?? "-")",
            "updated: \(copyDateFormatter.string(from: session.lastUpdatedAt))", "current:",
            "  totalFirstFrame: \(millisecondsText(session.firstFrameTotalMilliseconds))",
            "  playerFirstFrame: \(millisecondsText(session.firstFramePlayerMilliseconds))",
            "  detail: \(millisecondsText(session.detailLoadMilliseconds))",
            "  playURL: \(millisecondsText(session.playURLMilliseconds))",
            "  startupSource: \(session.startupSource ?? "-")",
            "  playURLSource: \(session.startupPlayURLSource ?? "-")",
            "  playURLVariants: \(session.startupPlayURLVariantCount.map(String.init) ?? "-")",
            "  startupPathOptimization: \(AVPlayerStartupPathOptimizationExperiment.diagnosticStateTitle(for: session.avPlayerStartupPathOptimizationExperimentEnabled))",
            "  playerCreationMode: \(AVPlayerStartupPathOptimizationExperiment.playerCreationMode(session.startupPlayerCreationMode).key)",
            "  piliPlusStyleAV1PlayURLSelection: \(PiliPlusStylePlayURLSelectionExperiment.diagnosticStateTitle(for: session.piliPlusStylePlayURLSelectionExperimentEnabled))",
            "  relatedEarlyPlayURLPrefetch: \(RelatedPlaybackEarlyPlayURLPrefetchPolicy.diagnosticStateTitle(for: session.relatedEarlyPlayURLPrefetchExperimentEnabled))",
            "  relatedStartupPackageWarmup: \(RelatedPlaybackStartupPackageWarmupPolicy.diagnosticStateTitle(for: session.relatedStartupPackageWarmupExperimentEnabled))",
            "  prepare: \(millisecondsText(session.prepareMilliseconds))",
            "  quality: \(session.startupQuality.map(String.init) ?? "-")",
            "  codec: \(session.startupCodec ?? latestSampleValue(session.recentStartupSamples, \.codec) ?? "-")",
            "  fps: \(latestSampleValue(session.recentStartupSamples, \.frameRate) ?? "-")",
            "  resolution: \(latestSampleValue(session.recentStartupSamples, \.resolution) ?? "-")", ]
        for (title, value) in [("startupBreakdown", session.startupBreakdownMessage),
            ("startupGaps", session.startupGapMessage), ("hlsStartup", session.hlsStartupMessage),
            ("startupScheduler", session.startupSchedulerMessage),
            ("relatedPrefetchTrace", session.relatedPrefetchTraceMessage),
            ("manifestStage", session.manifestStageMessage), ("cdnHost", session.cdnHostMessage),
            ("playbackFeedback", session.networkMessage), ("accessLog", session.accessLogMessage),
            ("mediaCache", session.mediaCacheMessage), ("playbackRecovery", session.playbackRecoveryMessage),
            ("manualResumeRecovery", session.manualResumeRecoveryMessage), ("failure", session.failureMessage), ] {
            appendDiagnosticSection(title, value, to: &lines)
        }
        let samples = session.recentStartupSamples
        let comparableSamples = comparableStartupSamples(from: samples)
        let stableSamples = stableStartupSamples(from: samples)
        let ignoredSampleCount = max(samples.count - comparableSamples.count, 0)
        let coldSampleCount = max(comparableSamples.count - stableSamples.count, 0)
        let sampleFilter = startupSampleFilterText(for: samples) ?? "-"
        lines.append(
            "recentSamples(count=\(samples.count), comparable=\(comparableSamples.count), stable=\(stableSamples.count), filter=\(sampleFilter), ignored=\(ignoredSampleCount), cold=\(coldSampleCount)):"
        )
        for summary in startupSampleSummaries(from: stableSamples) {
            lines.append(
                "  \(summary.title): min=\(millisecondsText(summary.minimumMilliseconds)) avg=\(millisecondsText(summary.averageMilliseconds)) max=\(millisecondsText(summary.maximumMilliseconds))"
            )
        }
        if !samples.isEmpty {
            lines.append("sampleDetails:")
            let comparableIDs = Set(comparableSamples.map(\.id))
            let stableIDs = Set(stableSamples.map(\.id))
            for (index, sample) in samples.enumerated() {
                let sampleStatus =
                    stableIDs.contains(sample.id) ? "stable" : (comparableIDs.contains(sample.id) ? "cold" : "other")
                lines.append(["  #\(index + 1)", copyDateFormatter.string(from: sample.date), "status=\(sampleStatus)",
                        "player=\(millisecondsText(sample.firstFramePlayerMilliseconds))",
                        "total=\(millisecondsText(sample.firstFrameTotalMilliseconds))",
                        "ready=\(millisecondsText(sample.readyMilliseconds))",
                        "ffmpeg=\(millisecondsText(sample.ffmpegMilliseconds))",
                        "open=\(millisecondsText(sample.ffmpegOpenMilliseconds))",
                        "find=\(millisecondsText(sample.ffmpegFindMilliseconds))",
                        "ffReady=\(millisecondsText(sample.ffmpegReadyMilliseconds))",
                        "render=\(millisecondsText(sample.renderMilliseconds))",
                        "layer=\(millisecondsText(sample.layerMilliseconds))",
                        "endpoint=\(millisecondsText(sample.endpointMilliseconds))",
                        "frame=\(millisecondsText(sample.frameDecodedMilliseconds))",
                        "fetch=\(millisecondsText(sample.frameFetchedMilliseconds))",
                        "enq=\(millisecondsText(sample.displayEnqueueMilliseconds))",
                        "metal=\(millisecondsText(sample.metalDrawMilliseconds))", "probe=\(sample.probe ?? "-")",
                        "fps=\(sample.frameRate ?? "-")", "codec=\(sample.codec ?? "-")",
                        "res=\(sample.resolution ?? "-")", ].joined(separator: " "))
            }
        }
        return redactedDiagnosticText(lines.joined(separator: "\n"))
    }
    private struct SampleMetricSummary {
        let id, title: String
        let minimumMilliseconds, averageMilliseconds, maximumMilliseconds: Int
    }
    private static func latestSampleValue(
        _ samples: [PlayerStartupPerformanceSample], _ keyPath: KeyPath<PlayerStartupPerformanceSample, String?>
    ) -> String? { samples.last?[keyPath: keyPath] }
    private static func appendDiagnosticSection(_ title: String, _ message: String?, to lines: inout [String]) {
        guard let message, !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        lines.append("\(title):")
        for line in message.components(separatedBy: .newlines) { lines.append("  \(line)") }
    }
    private static let diagnosticRedactionURLRegex = try? NSRegularExpression(pattern: #"https?://[^\s]+"#)
    static func redactedDiagnosticText(_ text: String) -> String {
        guard text.contains("://"), let expression = diagnosticRedactionURLRegex else { return text }
        let matches = expression.matches(in: text, range: NSRange(text.startIndex..., in: text))
        return matches.reversed().reduce(text) { result, match in
            guard let range = Range(match.range, in: result) else { return result }
            let replacement = URL(string: String(result[range]))?.host.map { "URL[host=\($0)]" } ?? "URL[redacted]"
            var redacted = result
            redacted.replaceSubrange(range, with: replacement)
            return redacted
        }
    }
    private static func startupSampleSummaries(from samples: [PlayerStartupPerformanceSample]) -> [SampleMetricSummary]
    {
        [("player", "播放器", \PlayerStartupPerformanceSample.firstFramePlayerMilliseconds),
            ("ready", "ready", \.readyMilliseconds), ("ffmpeg", "ffmpeg", \.ffmpegMilliseconds),
            ("ffOpen", "open", \.ffmpegOpenMilliseconds), ("ffFind", "find", \.ffmpegFindMilliseconds),
            ("ffReady", "ffReady", \.ffmpegReadyMilliseconds), ("render", "render", \.renderMilliseconds),
            ("layer", "layer", \.layerMilliseconds), ("endpoint", "endpoint", \.endpointMilliseconds),
            ("frameDone", "frame", \.frameDecodedMilliseconds), ("fetch", "fetch", \.frameFetchedMilliseconds),
            ("enqueue", "enq", \.displayEnqueueMilliseconds),
        ].compactMap { summary(id: $0.0, title: $0.1, samples: samples, value: $0.2) }
    }
    private static func comparableStartupSamples(from samples: [PlayerStartupPerformanceSample]
    ) -> [PlayerStartupPerformanceSample] {
        guard let latest = samples.last else { return samples }
        return samples.filter {
            $0.codec == latest.codec && $0.resolution == latest.resolution && $0.frameRate == latest.frameRate
                && $0.probe == latest.probe
        }
    }
    private static func stableStartupSamples(from samples: [PlayerStartupPerformanceSample]
    ) -> [PlayerStartupPerformanceSample] {
        let comparableSamples = comparableStartupSamples(from: samples)
        guard comparableSamples.count >= 3 else { return comparableSamples }
        let playerLimit = outlierLimit(
            for: comparableSamples.compactMap(\.firstFramePlayerMilliseconds), minimumHeadroom: 180, multiplier: 2)
        let readyLimit = outlierLimit(
            for: comparableSamples.compactMap(\.readyMilliseconds), minimumHeadroom: 180, multiplier: 2)
        let ffmpegLimit = outlierLimit(
            for: comparableSamples.compactMap(\.ffmpegMilliseconds), minimumHeadroom: 180, multiplier: 3)
        let stableSamples = comparableSamples.filter { sample in
            !isAboveOutlierLimit(sample.firstFramePlayerMilliseconds, limit: playerLimit)
                && !isAboveOutlierLimit(sample.readyMilliseconds, limit: readyLimit)
                && !isAboveOutlierLimit(sample.ffmpegMilliseconds, limit: ffmpegLimit)
        }
        return stableSamples.count >= 2 ? stableSamples : comparableSamples
    }
    private static func startupSampleFilterText(for samples: [PlayerStartupPerformanceSample]) -> String? {
        guard let latest = samples.last else { return nil }
        return "\(latest.codec ?? "-") \(latest.resolution ?? "-") \(latest.frameRate.map { "\($0)fps" } ?? "-") \(latest.probe ?? "-")"
    }
    private static let copyDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }()
    private static func outlierLimit(for values: [Int], minimumHeadroom: Int, multiplier: Double) -> Int? {
        guard !values.isEmpty else { return nil }
        let sortedValues = values.sorted()
        let middle = sortedValues.count / 2
        let median = sortedValues.count.isMultiple(of: 2)
            ? Int((Double(sortedValues[middle - 1] + sortedValues[middle]) / 2).rounded()) : sortedValues[middle]
        return max(Int((Double(median) * multiplier).rounded()), median + minimumHeadroom)
    }
    private static func isAboveOutlierLimit(_ value: Int?, limit: Int?) -> Bool {
        guard let value, let limit else { return false }
        return value > limit
    }
    private static func summary(id: String, title: String, samples: [PlayerStartupPerformanceSample],
        value: KeyPath<PlayerStartupPerformanceSample, Int?>) -> SampleMetricSummary? {
        let values = samples.compactMap { $0[keyPath: value] }
        guard !values.isEmpty else { return nil }
        let average = Int((Double(values.reduce(0, +)) / Double(values.count)).rounded())
        return SampleMetricSummary(
            id: id, title: title, minimumMilliseconds: values.min() ?? average, averageMilliseconds: average,
            maximumMilliseconds: values.max() ?? average)
    }
}

@MainActor final class PlayerPerformanceStore: ObservableObject {
    static let shared = PlayerPerformanceStore()
    nonisolated static let startupSchedulerDiagnosticPartLimit = 10
    nonisolated static let persistDebounceNanoseconds: UInt64 = 3_000_000_000
    private static let persistedSessionsKey = "cc.bili.player.performance.sessions.v2"
    private static let persistedSessionsBuildKey = "cc.bili.player.performance.sessions.build.v1"
    private nonisolated static var currentBuildVersion: String? {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    nonisolated static func shouldAcceptPersistedSessions(
        persistedBuildVersion: String?, currentBuildVersion: String?
    ) -> Bool {
        guard let current = currentBuildVersion?.trimmingCharacters(in: .whitespacesAndNewlines), !current.isEmpty else {
            return true
        }
        guard let persisted = persistedBuildVersion?.trimmingCharacters(in: .whitespacesAndNewlines), !persisted.isEmpty
        else { return false }
        return persisted == current
    }
    private static let persistedSessionMaxAge: TimeInterval = 7 * 24 * 60 * 60
    private static let performanceOverlayEnabledKey = "cc.bili.playback.performanceOverlayEnabled.v1"
    private(set) var events: [PlayerPerformanceEvent] = []
    private(set) var sessions: [PlayerPerformanceSession] = []
    let updates = PassthroughSubject<PlayerPerformanceStoreUpdate, Never>()
    private let maxEventCount = 160
    private let maxSessionCount = 48
    private let maxPersistedSessionCount = 48
    private var sessionsByID: [String: PlayerPerformanceSession] = [:]
    private var persistTask: Task<Void, Never>?
    private var persistGeneration = 0
    private var hasPendingPersistence = false
    var hasPendingPersistenceForTesting: Bool { hasPendingPersistence }
    private var performanceCopyLogTasks: [String: Task<Void, Never>] = [:]
    private var lastPerformanceCopyLogSignatures: [String: String] = [:]
    private init() { loadPersistedSessions() }
    func record(_ kind: PlayerPerformanceEvent.Kind, metricsID: String, title: String? = nil, message: String? = nil) {
        objectWillChange.send()
        let event = PlayerPerformanceEvent(kind: kind, metricsID: metricsID, title: title, message: message)
        events.append(event)
        if events.count > maxEventCount { events.removeFirst(events.count - maxEventCount) }
        updateSession(with: event)
        updates.send(PlayerPerformanceStoreUpdate(metricsID: metricsID))
    }
    func session(for metricsID: String) -> PlayerPerformanceSession? { sessionsByID[metricsID] }
    func mostRecentSession() -> PlayerPerformanceSession? { sessions.first }
    func performanceLogCopyText() -> String {
        #if DEBUG
            let funnel: String? = PlayerMetricsLog.relatedPrefetchFunnelSummary()
        #else
            let funnel: String? = nil
        #endif
        return PlayerPerformanceCopyTextFormatter.performanceLogCopyText(
            sessions: sessions, sampleGroups: startupSampleGroups(limit: maxSessionCount),
            relatedPrefetchFunnelSummary: funnel)
    }
    func startupSampleGroups(limit: Int = 8) -> [PlayerPerformanceSampleGroup] {
        var accumulators: [String: PlayerPerformanceSampleGroupAccumulator] = [:]
        for session in sessions where Self.hasStartupSample(session) {
            let quality = session.startupQuality
            let cdnKey = session.startupCDNKey ?? "unknown"
            let cdnTitle = session.startupCDNTitle ?? "未知 CDN"
            let networkKey = session.startupNetworkKey ?? "unknown"
            let networkTitle = session.startupNetworkTitle ?? "未知网络"
            let startupSource = Self.startupSource(for: session)
            let codec = Self.startupCodec(for: session)
            let experimentState = AVPlayerStartupPathOptimizationExperiment.diagnosticStateTitle(
                for: session.avPlayerStartupPathOptimizationExperimentEnabled)
            let playerCreationMode = AVPlayerStartupPathOptimizationExperiment.playerCreationMode(
                session.startupPlayerCreationMode)
            let playURLSelectionStrategy = PiliPlusStylePlayURLSelectionExperiment.sampleGroupStrategy(
                startupSchedulerMessage: session.startupSchedulerMessage,
                isEnabled: session.piliPlusStylePlayURLSelectionExperimentEnabled)
            let scopedID = [quality.map(String.init) ?? "unknown", cdnKey, networkKey, startupSource.key, codec.key,
                experimentState, playerCreationMode.key, PiliPlusStylePlayURLSelectionExperiment.diagnosticStateTitle(
                    for: session.piliPlusStylePlayURLSelectionExperimentEnabled),
                RelatedPlaybackEarlyPlayURLPrefetchPolicy.diagnosticStateTitle(
                    for: session.relatedEarlyPlayURLPrefetchExperimentEnabled),
                RelatedPlaybackStartupPackageWarmupPolicy.diagnosticStateTitle(
                    for: session.relatedStartupPackageWarmupExperimentEnabled), playURLSelectionStrategy.key,
            ].joined(separator: "|")
            var accumulator = accumulators[scopedID] ?? PlayerPerformanceSampleGroupAccumulator(
                    id: scopedID, quality: quality, cdnKey: cdnKey, cdnTitle: cdnTitle, networkKey: networkKey,
                    networkTitle: networkTitle, startupSourceKey: startupSource.key,
                    startupSourceTitle: startupSource.title, codecKey: codec.key, codecTitle: codec.title,
                    avPlayerStartupPathOptimizationExperimentEnabled: session
                        .avPlayerStartupPathOptimizationExperimentEnabled,
                    playerCreationModeKey: playerCreationMode.key, playerCreationModeTitle: playerCreationMode.title,
                    piliPlusStylePlayURLSelectionExperimentEnabled: session
                        .piliPlusStylePlayURLSelectionExperimentEnabled,
                    relatedEarlyPlayURLPrefetchExperimentEnabled: session.relatedEarlyPlayURLPrefetchExperimentEnabled,
                    relatedStartupPackageWarmupExperimentEnabled: session.relatedStartupPackageWarmupExperimentEnabled,
                    playURLSelectionStrategyKey: playURLSelectionStrategy.key,
                    playURLSelectionStrategyTitle: playURLSelectionStrategy.title)
            accumulator.record(session)
            accumulators[scopedID] = accumulator
        }
        let groups = accumulators.values.map { $0.makeGroup() }.sorted { lhs, rhs in
            if lhs.recommendationScore != rhs.recommendationScore {
                return lhs.recommendationScore < rhs.recommendationScore
            }
            return lhs.sampleCount != rhs.sampleCount
                ? lhs.sampleCount > rhs.sampleCount : lhs.lastUpdatedAt > rhs.lastUpdatedAt
        }
        return Array(groups.prefix(limit))
    }
    private static func startupSource(for session: PlayerPerformanceSession) -> (key: String, title: String) {
        let source = (session.startupSource ?? session.startupPlayURLSource ?? "unknown")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        switch source.lowercased() {
        case "network": return ("network", "网络请求")
        case "cache": return ("cache", "缓存")
        case "pendingcache": return ("pendingcache", "等待缓存")
        default: return (source.isEmpty ? "unknown" : source.lowercased(), source.isEmpty ? "未知来源" : source)
        }
    }
    private static func startupCodec(for session: PlayerPerformanceSession) -> (key: String, title: String) {
        let codec = (session.startupCodec ?? session.recentStartupSamples.last?.codec)?
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        if codec.contains("av01") || codec.contains("av1") { return ("av1", "AV1") }
        if codec.contains("hvc") || codec.contains("hev") { return ("hevc", "HEVC") }
        if codec.contains("avc") || codec.contains("h264") { return ("avc", "AVC") }
        return (codec.isEmpty ? "unknown" : codec, codec.isEmpty ? "未知编码" : codec.uppercased())
    }
    func clear() {
        objectWillChange.send()
        persistTask?.cancel()
        persistTask = nil
        hasPendingPersistence = false
        persistGeneration &+= 1
        for task in performanceCopyLogTasks.values { task.cancel() }
        performanceCopyLogTasks.removeAll()
        lastPerformanceCopyLogSignatures.removeAll()
        events.removeAll()
        sessions.removeAll()
        sessionsByID.removeAll()
        UserDefaults.standard.removeObject(forKey: Self.persistedSessionsKey)
        if let build = Self.currentBuildVersion, !build.isEmpty {
            UserDefaults.standard.set(build, forKey: Self.persistedSessionsBuildKey)
        }
        updates.send(PlayerPerformanceStoreUpdate(metricsID: nil))
    }
    private nonisolated static func hasStartupSample(_ session: PlayerPerformanceSession) -> Bool {
        session.startupBreakdownMessage != nil || session.firstFrameTotalMilliseconds != nil
            || session.firstFramePlayerMilliseconds != nil || session.playURLMilliseconds != nil
            || session.prepareMilliseconds != nil || session.accessLogMessage != nil || session.failureMessage != nil
    }
    private func updateSession(with event: PlayerPerformanceEvent) {
        var session = sessionsByID[event.metricsID] ?? PlayerPerformanceSession(id: event.metricsID)
        if let title = event.title, !title.isEmpty { session.title = title }
        if shouldResetPlaybackAttempt(for: event.kind, session: session) { resetPlaybackAttempt(&session) }
        if session.eventCount == 0 {
            session.avPlayerStartupPathOptimizationExperimentEnabled =
                AVPlayerStartupPathOptimizationExperiment.stored()
            session.piliPlusStylePlayURLSelectionExperimentEnabled = PiliPlusStylePlayURLSelectionExperiment.stored()
            session.relatedEarlyPlayURLPrefetchExperimentEnabled = true
            session.relatedStartupPackageWarmupExperimentEnabled = true
        }
        session.lastUpdatedAt = event.date
        session.eventCount += 1
        switch event.kind {
        case .routeOpen: session.openedAt = event.date
        case .detailLoadStart: session.openedAt = session.openedAt ?? event.date
            session.detailStartedAt = event.date
        case .detailLoaded: if let start = session.detailStartedAt {
                session.detailLoadMilliseconds = Self.milliseconds(from: start, to: event.date)
            }
            session.detailSourceMessage = event.message ?? session.detailSourceMessage
        case .playURLStart: session.playURLStartedAt = event.date
        case .playURLLoaded: session.playURLLoadedAt = event.date
            if let start = session.playURLStartedAt {
                session.playURLMilliseconds = Self.milliseconds(from: start, to: event.date)
            }
            session.selectedQualityMessage = event.message ?? session.selectedQualityMessage
            if let message = event.message { Self.updatePlayURLStartupFields(message, in: &session) }
        case .playerCreated: if session.firstFrameTotalMilliseconds == nil {
                session.playerCreatedAt = session.playerCreatedAt ?? event.date
            }
            if let message = event.message, !message.isEmpty { session.selectedQualityMessage = message }
        case .prepareRequested: if session.firstFrameTotalMilliseconds == nil {
                session.prepareStartedAt = event.date
            }
        case .mediaPrepared: if session.firstFrameTotalMilliseconds == nil {
                session.mediaPreparedMilliseconds = Self.firstMilliseconds(in: event.message)
                session.prepareStageMessage = event.message ?? session.prepareStageMessage
            }
        case .prepareReturned: guard session.firstFrameTotalMilliseconds == nil else { break }
            session.prepareReturnedAt = event.date
            session.prepareMilliseconds = session.prepareStartedAt.map { Self.milliseconds(from: $0, to: event.date) }
                ?? Self.firstMilliseconds(in: event.message)
        case .playRequested: if session.firstFrameTotalMilliseconds == nil {
                session.playRequestedAt = session.playRequestedAt ?? event.date
            }
        case .firstFrame: guard session.firstFrameTotalMilliseconds == nil else { break }
            session.firstFrameAt = event.date
            if let openedAt = session.openedAt ?? session.detailStartedAt ?? session.playURLStartedAt
                ?? session.playerCreatedAt ?? session.prepareStartedAt {
                session.firstFrameTotalMilliseconds = Self.milliseconds(from: openedAt, to: event.date)
            }
            if let playerMilliseconds = Self.firstMilliseconds(in: event.message) {
                session.firstFramePlayerMilliseconds = playerMilliseconds
            }
        case .startupBreakdown: session.startupBreakdownMessage = Self.startupBreakdownMessage(
                baseMessage: event.message ?? session.startupBreakdownMessage, for: session)
            if let message = event.message {
                let tokens = Self.keyValueTokens(in: message)
                session.detailLoadMilliseconds =
                    session.detailLoadMilliseconds ?? Self.millisecondsValue(for: "detail", in: tokens)
                session.playURLMilliseconds =
                    session.playURLMilliseconds ?? Self.millisecondsValue(for: "playurl", in: tokens)
                session.prepareMilliseconds =
                    session.prepareMilliseconds ?? Self.millisecondsValue(for: "prepare", in: tokens)
                session.firstFramePlayerMilliseconds =
                    session.firstFramePlayerMilliseconds ?? Self.millisecondsValue(for: "firstFrame", in: tokens)
                session.startupQuality = Self.integerValue(for: "q", in: tokens) ?? session.startupQuality
                if let targetQuality = Self.integerValue(for: "targetQ", in: tokens), targetQuality > 0 {
                    session.startupTargetQuality = targetQuality
                }
                if let cdnKey = tokens["cdn"], !cdnKey.isEmpty {
                    session.startupCDNKey = cdnKey
                    session.startupCDNTitle = PlaybackCDNPreference(rawValue: cdnKey)?.title ?? cdnKey
                }
                if let networkKey = tokens["network"], !networkKey.isEmpty {
                    session.startupNetworkKey = networkKey
                    session.startupNetworkTitle = Self.networkTitle(for: networkKey)
                }
                if let source = tokens["source"], source != "-" { session.startupSource = source }
                Self.updateStartupCodec(tokens["codec"], in: &session)
                Self.appendStartupSampleIfNeeded(event: event, tokens: tokens, message: message, to: &session)
            }
        case .startupScheduler: if let message = event.message, message.hasPrefix("relatedPrefetchTrace ") {
                session.relatedPrefetchTraceMessage = String(message.dropFirst("relatedPrefetchTrace ".count))
            } else {
                session.startupSchedulerMessage = Self.appendDiagnosticMessage(
                    session.startupSchedulerMessage, event.message, maxParts: Self.startupSchedulerDiagnosticPartLimit)
            }
        case .buffering: session.bufferCount += 1
            session.lastBufferMessage = event.message ?? session.lastBufferMessage
        case .network: if let message = event.message, message.hasPrefix("HLS ") {
                session.hlsStartupMessage = message
            } else {
                session.networkMessage = Self.appendDiagnosticMessage(
                    session.networkMessage, event.message, maxParts: 4)
            }
            if let message = event.message, let host = Self.host(in: message) { session.cdnHostMessage = host }
        case .accessLog: if let message = event.message {
                let tokens = Self.keyValueTokens(in: message)
                session.observedBitrateKilobitsPerSecond =
                    Self.integerValue(for: "observedKbps", in: tokens) ?? session.observedBitrateKilobitsPerSecond
                session.indicatedBitrateKilobitsPerSecond =
                    Self.integerValue(for: "indicatedKbps", in: tokens) ?? session.indicatedBitrateKilobitsPerSecond
                if let stalls = Self.integerValue(for: "stalls", in: tokens) {
                    session.accessLogStallCount = max(session.accessLogStallCount ?? 0, stalls)
                }
                session.accessLogTransferMilliseconds =
                    Self.millisecondsValue(for: "transfer", in: tokens) ?? session.accessLogTransferMilliseconds
                if let bytes = Self.tokenValue(for: "bytes", in: tokens).flatMap(Int64.init) {
                    session.accessLogBytesTransferred = bytes
                }
                session.accessLogMediaRequestCount =
                    Self.integerValue(for: "requests", in: tokens) ?? session.accessLogMediaRequestCount
                if let host = tokens["host"], !host.isEmpty, host != "-" { session.cdnHostMessage = host }
                session.accessLogMessage = Self.appendDiagnosticMessage(session.accessLogMessage, message, maxParts: 3)
            }
        case .decodeLog: session.decodeLogMessage = Self.appendDiagnosticMessage(
                session.decodeLogMessage, event.message, maxParts: 4)
        case .mediaCache: session.mediaCacheMessage = event.message ?? session.mediaCacheMessage
        case .playbackHitch: break
        case .manifestStage:
            session.manifestStageMessage = Self.appendManifestStageMessage(session.manifestStageMessage, event.message)
            if let message = event.message { Self.updateManifestStartupFields(message, in: &session) }
        case .qualitySupplement: session.qualitySupplementMessage = event.message ?? session.qualitySupplementMessage
            if let message = event.message { Self.updateStartupQualityFields(message, in: &session) }
        case .resumeDecision: if event.message?.contains("player applied") == true,
                let applyMilliseconds = Self.firstMilliseconds(in: event.message) {
                session.resumeApplyMilliseconds = applyMilliseconds
            }
            session.resumeDecisionMessage = Self.appendDiagnosticMessage(
                session.resumeDecisionMessage, event.message, maxParts: 5)
        case .resumeRecovery: session.resumeRecoveryCount += 1
            Self.recordRecoverySample(message: event.message, lastMilliseconds: &session.lastResumeRecoveryMilliseconds,
                slowCount: &session.resumeRecoverySlowCount)
            session.resumeRecoveryMessage = Self.appendDiagnosticMessage(
                session.resumeRecoveryMessage, event.message, maxParts: 4)
        case .manualResumeRecovery: session.manualResumeRecoveryMessage = Self.appendDiagnosticMessage(
                session.manualResumeRecoveryMessage, event.message, maxParts: 16)
        case .seek: if event.message?.contains("bufferReady") == true {
                let tokens = Self.keyValueTokens(in: event.message ?? "")
                session.lastSeekBufferReadyCoveragePercent =
                    Self.percentageValue(for: "coverage", in: tokens) ?? session.lastSeekBufferReadyCoveragePercent
            } else if event.message?.hasPrefix("scrub ") != true { session.seekCount += 1 }
            session.seekMessage = Self.appendDiagnosticMessage(session.seekMessage, event.message, maxParts: 16)
        case .seekRecovery: session.seekRecoveryCount += 1
            Self.recordRecoverySample(message: event.message, lastMilliseconds: &session.lastSeekRecoveryMilliseconds,
                slowCount: &session.seekRecoverySlowCount)
            session.seekRecoveryMessage = Self.appendDiagnosticMessage(
                session.seekRecoveryMessage, event.message, maxParts: 16)
        case .speedBoost:
            let message = event.message ?? ""
            if message.hasPrefix("event=begin") || message.hasPrefix("begin ") { session.speedBoostCount += 1 }
            if message.contains("interrupted=true") { session.speedBoostInterruptionCount += 1 }
            session.speedBoostMessage = Self.appendDiagnosticMessage(
                session.speedBoostMessage, event.message, maxParts: 4)
        case .playbackRecovery: session.playbackRecoveryCount += 1
            if let message = event.message, message.contains("status=failed") || message.contains("status=ignored")
                    || message.contains("status=exhausted") {
                session.playbackRecoveryFailureCount += 1
            }
            session.playbackRecoveryMessage = Self.appendDiagnosticMessage(
                session.playbackRecoveryMessage, event.message, maxParts: 6)
        case .failed: session.failureMessage = event.message
        }
        session.startupGapMessage = Self.startupGapMessage(for: session)
        if session.startupBreakdownMessage != nil {
            session.startupBreakdownMessage = Self.startupBreakdownMessage(
                baseMessage: session.startupBreakdownMessage, for: session)
        }
        appendTimelineEvent(event, to: &session)
        sessionsByID[event.metricsID] = session
        if let first = sessions.first, first.id == event.metricsID,
            sessions.count == 1 || session.lastUpdatedAt >= sessions[1].lastUpdatedAt
        {
            sessions[0] = session
        } else {
            if let existingIndex = sessions.firstIndex(where: { $0.id == event.metricsID }) {
                sessions.remove(at: existingIndex)
            }
            if let insertIndex = sessions.firstIndex(where: { session.lastUpdatedAt > $0.lastUpdatedAt }) {
                sessions.insert(session, at: insertIndex)
            } else {
                sessions.append(session)
            }
            trimSessionsIfNeeded()
        }
        schedulePersist()
        schedulePerformanceCopyLogIfNeeded(after: event.kind, for: session)
    }
    nonisolated static func evictionIndex(in sessions: [PlayerPerformanceSession]) -> Int? {
        guard !sessions.isEmpty else { return nil }
        return sessions.lastIndex { !PlayerPerformanceCopyTextFormatter.isReportableSession($0) }
            ?? sessions.indices.last
    }
    private func trimSessionsIfNeeded() {
        while sessions.count > maxSessionCount, let evictIndex = Self.evictionIndex(in: sessions) {
            let evicted = sessions.remove(at: evictIndex)
            sessionsByID.removeValue(forKey: evicted.id)
        }
    }
    private static func recordRecoverySample(message: String?, lastMilliseconds: inout Int?, slowCount: inout Int) {
        if message?.contains("recovered=false") == true {
            slowCount += 1
        } else if let recoveryMilliseconds = firstMilliseconds(in: message) {
            lastMilliseconds = recoveryMilliseconds
            if recoveryMilliseconds >= 1_250 { slowCount += 1 }
        }
    }
    private func schedulePerformanceCopyLogIfNeeded(
        after kind: PlayerPerformanceEvent.Kind, for session: PlayerPerformanceSession) {
        let shouldSchedule: Bool = switch kind {
            case .firstFrame, .startupBreakdown, .startupScheduler, .network, .manifestStage, .failed: true
            default: false
            }
        guard shouldSchedule, UserDefaults.standard.bool(forKey: Self.performanceOverlayEnabledKey),
            Self.hasPerformanceCopyPayload(session) else { return }
        let metricsID = session.id
        let signature = Self.performanceCopyLogSignature(for: session)
        guard lastPerformanceCopyLogSignatures[metricsID] != signature else { return }
        performanceCopyLogTasks[metricsID]?.cancel()
        performanceCopyLogTasks[metricsID] = Task { @MainActor [weak self, metricsID] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled, let self, UserDefaults.standard.bool(forKey: Self.performanceOverlayEnabledKey),
                let latestSession = self.sessionsByID[metricsID], Self.hasPerformanceCopyPayload(latestSession)
            else { return }
            let latestSignature = Self.performanceCopyLogSignature(for: latestSession)
            guard self.lastPerformanceCopyLogSignatures[metricsID] != latestSignature else {
                self.performanceCopyLogTasks[metricsID] = nil
                return }
            self.lastPerformanceCopyLogSignatures[metricsID] = latestSignature
            Self.logPerformanceCopyText(metricsID: metricsID,
                text: PlayerPerformanceCopyTextFormatter.performanceCopyText(
                    metricsID: metricsID, session: latestSession))
            self.performanceCopyLogTasks[metricsID] = nil
        }
    }
    private static func hasPerformanceCopyPayload(_ session: PlayerPerformanceSession) -> Bool {
        session.firstFrameTotalMilliseconds != nil || session.firstFramePlayerMilliseconds != nil
            || !session.recentStartupSamples.isEmpty || session.failureMessage != nil
    }
    private static func performanceCopyLogSignature(for session: PlayerPerformanceSession) -> String {
        let head: [String] = [
            session.firstFrameAt.map { String($0.timeIntervalSince1970) } ?? "-",
            session.recentStartupSamples.last?.id.uuidString ?? "-",
            session.firstFrameTotalMilliseconds.map(String.init) ?? "-",
            session.firstFramePlayerMilliseconds.map(String.init) ?? "-",
            session.playURLMilliseconds.map(String.init) ?? "-", session.prepareMilliseconds.map(String.init) ?? "-",
            session.startupQuality.map(String.init) ?? "-", session.startupPlayerCreationMode ?? "-",
        ]
        let tail: [String] = [
            session.piliPlusStylePlayURLSelectionExperimentEnabled.map(String.init) ?? "-",
            session.relatedEarlyPlayURLPrefetchExperimentEnabled.map(String.init) ?? "-",
            session.relatedStartupPackageWarmupExperimentEnabled.map(String.init) ?? "-",
            session.startupGapMessage ?? "-", session.startupBreakdownMessage ?? "-",
            session.hlsStartupMessage ?? "-", session.startupSchedulerMessage ?? "-",
            session.manifestStageMessage ?? "-", session.failureMessage ?? "-",
        ]
        return (head + tail).joined(separator: "\n")
    }
    private static func logPerformanceCopyText(metricsID: String, text: String) {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        PlayerMetricsLog.logger.notice(
            "perfCopyBegin metricsID=\(metricsID, privacy: .public) lines=\(lines.count, privacy: .public)")
        for (lineIndex, line) in lines.enumerated() {
            let chunks = chunks(for: line, maxLength: 700)
            for (chunkIndex, chunk) in chunks.enumerated() {
                PlayerMetricsLog.logger.notice(
                    "perfCopyLine metricsID=\(metricsID, privacy: .public) line=\(lineIndex + 1, privacy: .public) chunk=\(chunkIndex + 1, privacy: .public)/\(chunks.count, privacy: .public) text=\(chunk, privacy: .public)"
                )
            }
        }
        PlayerMetricsLog.logger.notice("perfCopyEnd metricsID=\(metricsID, privacy: .public)")
    }
    private static func chunks(for text: String, maxLength: Int) -> [String] {
        guard text.count > maxLength else { return [text] }
        var chunks: [String] = []
        var start = text.startIndex
        while start < text.endIndex {
            let end = text.index(start, offsetBy: maxLength, limitedBy: text.endIndex) ?? text.endIndex
            chunks.append(String(text[start..<end]))
            start = end
        }
        return chunks
    }
    private func loadPersistedSessions() {
        let currentBuild = Self.currentBuildVersion
        let persistedBuild = UserDefaults.standard.string(forKey: Self.persistedSessionsBuildKey)
        guard Self.shouldAcceptPersistedSessions(
            persistedBuildVersion: persistedBuild, currentBuildVersion: currentBuild)
        else {
            UserDefaults.standard.removeObject(forKey: Self.persistedSessionsKey)
            if let currentBuild, !currentBuild.isEmpty {
                UserDefaults.standard.set(currentBuild, forKey: Self.persistedSessionsBuildKey)
            }
            return
        }
        guard let data = UserDefaults.standard.data(forKey: Self.persistedSessionsKey),
            let persisted = try? JSONDecoder.bili.decode([PlayerPerformanceSession].self, from: data) else { return }
        let cutoff = Date().addingTimeInterval(-Self.persistedSessionMaxAge)
        sessions = Array(persisted.filter { $0.lastUpdatedAt >= cutoff }
                .sorted { $0.lastUpdatedAt > $1.lastUpdatedAt }.prefix(maxSessionCount))
        sessionsByID = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0) })
    }
    private func sanitizedSessionsForPersistence() -> [PlayerPerformanceSession] {
        let cutoff = Date().addingTimeInterval(-Self.persistedSessionMaxAge)
        return sessions
            .filter { Self.hasStartupSample($0) && $0.lastUpdatedAt >= cutoff }.prefix(maxPersistedSessionCount)
            .map { $0.sanitizedForPersistence() }
    }
    private func schedulePersist() {
        hasPendingPersistence = true
        persistTask?.cancel()
        persistGeneration &+= 1
        let generation = persistGeneration
        let debounce = Self.persistDebounceNanoseconds
        persistTask = Task { @MainActor [weak self, generation] in
            try? await Task.sleep(nanoseconds: debounce)
            guard !Task.isCancelled, let self, self.persistGeneration == generation else { return }
            self.hasPendingPersistence = false
            let persistedSessions = self.sanitizedSessionsForPersistence()
            if let build = Self.currentBuildVersion, !build.isEmpty {
                UserDefaults.standard.set(build, forKey: Self.persistedSessionsBuildKey)
            }
            await PlayerPerformanceSessionPersistenceWriter.shared.persist(
                persistedSessions, forKey: Self.persistedSessionsKey)
            if !Task.isCancelled, self.persistGeneration == generation { self.persistTask = nil }
        }
    }
    func flushPendingPersistenceForBackground() {
        guard hasPendingPersistence || persistTask != nil else { return }
        persistTask?.cancel()
        persistTask = nil
        hasPendingPersistence = false
        persistGeneration &+= 1
        if let build = Self.currentBuildVersion, !build.isEmpty {
            UserDefaults.standard.set(build, forKey: Self.persistedSessionsBuildKey)
        }
        PlayerPerformanceSessionPersistenceWriter.persistSynchronously(
            sanitizedSessionsForPersistence(), forKey: Self.persistedSessionsKey)
    }
    private static func milliseconds(from start: Date, to end: Date) -> Int {
        Int((end.timeIntervalSince(start) * 1000).rounded())
    }
    private func appendTimelineEvent(_ event: PlayerPerformanceEvent, to session: inout PlayerPerformanceSession) {
        let startedAt =
            session.openedAt ?? session.detailStartedAt ?? session.playURLStartedAt ?? session.playerCreatedAt
            ?? event.date
        let message = event.message?.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(
            in: .whitespacesAndNewlines)
        session.timeline.append(PlayerPerformanceTimelineEntry(
                date: event.date, elapsedMilliseconds: Self.milliseconds(from: startedAt, to: event.date),
                title: event.kind.title, message: message?.isEmpty == true ? nil : message))
        if session.timeline.count > 18 { session.timeline.removeFirst(session.timeline.count - 18) }
    }
    private func shouldResetPlaybackAttempt(for kind: PlayerPerformanceEvent.Kind, session: PlayerPerformanceSession
    ) -> Bool {
        let hasPriorPlayURLOrPlayback =
            session.playURLStartedAt != nil || session.playerCreatedAt != nil || session.prepareStartedAt != nil
            || session.playRequestedAt != nil || session.firstFrameTotalMilliseconds != nil
            || session.failureMessage != nil
        switch kind {
        case .routeOpen: return true
        case .detailLoadStart: return session.detailStartedAt != nil || hasPriorPlayURLOrPlayback
        case .playURLStart: return hasPriorPlayURLOrPlayback
        default: return false
        }
    }
    private func resetPlaybackAttempt(_ session: inout PlayerPerformanceSession) {
        var next = PlayerPerformanceSession(id: session.id)
        next.title = session.title
        next.lastUpdatedAt = session.lastUpdatedAt
        next.recentStartupSamples = session.recentStartupSamples
        session = next
    }
    private static func startupGapMessage(for session: PlayerPerformanceSession) -> String? {
        let pairs: [(String, Date?, Date?)] = [("open>detail", session.openedAt, session.detailStartedAt),
            ("detail>url", session.detailStartedAt, session.playURLStartedAt),
            ("url>player", session.playURLLoadedAt, session.playerCreatedAt),
            ("player>prepare", session.playerCreatedAt, session.prepareStartedAt),
            ("prepare>play", session.prepareReturnedAt, session.playRequestedAt),
            ("play>frame", session.playRequestedAt, session.firstFrameAt), ]
        let parts = pairs.compactMap { label, start, end -> String? in
            guard let start, let end else { return nil }
            return "\(label) \(max(milliseconds(from: start, to: end), 0))ms"
        }
        return parts.isEmpty ? nil : parts.joined(separator: " | ")
    }
    private static func appendStartupSampleIfNeeded(
        event: PlayerPerformanceEvent, tokens: [String: String], message: String,
        to session: inout PlayerPerformanceSession) {
        guard tokenValue(for: "ksStartup", in: tokens) == "firstFrame" else { return }
        let sample = PlayerStartupPerformanceSample(
            date: event.date, firstFrameTotalMilliseconds: session.firstFrameTotalMilliseconds,
            firstFramePlayerMilliseconds: millisecondsValue(for: "firstFrame", in: tokens)
                ?? session.firstFramePlayerMilliseconds,
            prepareToFrameMilliseconds: millisecondsValue(for: "prepareToFrame", in: tokens),
            playToFrameMilliseconds: millisecondsValue(for: "playToFrame", in: tokens),
            endpointMilliseconds: millisecondsValue(for: "endpoint", in: tokens),
            layerMilliseconds: millisecondsValue(for: "layer", in: tokens),
            readyMilliseconds: millisecondsValue(for: "ready", in: tokens),
            renderMilliseconds: millisecondsValue(for: "renderAfterReady", in: tokens),
            decodedMilliseconds: millisecondsValue(for: "decodedFrame", in: tokens),
            ksRenderMilliseconds: millisecondsValue(for: "ksRender", in: tokens),
            ffmpegMilliseconds: millisecondsValue(for: "ffmpeg", in: tokens),
            ffmpegOpenMilliseconds: millisecondsValue(for: "ffOpen", in: tokens),
            ffmpegFindMilliseconds: millisecondsValue(for: "ffFind", in: tokens),
            ffmpegReadyMilliseconds: millisecondsValue(for: "ffReady", in: tokens),
            frameDecodedMilliseconds: millisecondsValue(for: "frameDecoded", in: tokens),
            frameFetchedMilliseconds: millisecondsValue(for: "frameFetched", in: tokens),
            displayEnqueueMilliseconds: millisecondsValue(for: "displayEnq", in: tokens),
            metalDrawMilliseconds: millisecondsValue(for: "metalDraw", in: tokens),
            probe: tokenValue(for: "probe", in: tokens), codec: tokenValue(for: "codec", in: tokens),
            frameRate: tokenValue(for: "fps", in: tokens), resolution: tokenValue(for: "res", in: tokens),
            breakdownMessage: message)
        session.recentStartupSamples.append(sample)
        if session.recentStartupSamples.count > 5 {
            session.recentStartupSamples.removeFirst(session.recentStartupSamples.count - 5)
        }
    }
    private static func startupBreakdownMessage(baseMessage: String?, for session: PlayerPerformanceSession
    ) -> String? {
        guard let baseMessage, !baseMessage.isEmpty else { return nil }
        var tokens = keyValueTokens(in: baseMessage)
        appendMillisecondsToken(
            "prepareToPlay", from: session.prepareReturnedAt, to: session.playRequestedAt, tokens: &tokens)
        appendMillisecondsToken("playToFrame", from: session.playRequestedAt, to: session.firstFrameAt, tokens: &tokens)
        appendMillisecondsToken(
            "prepareToFrame", from: session.prepareReturnedAt, to: session.firstFrameAt, tokens: &tokens)
        guard !tokens.isEmpty else { return baseMessage }
        var orderedKeys = baseMessage.split(separator: " ").compactMap { token -> String? in
            let parts = token.split(separator: "=", maxSplits: 1)
            return parts.count == 2 ? String(parts[0]) : nil
        }
        for key in ["prepareToPlay", "playToFrame", "prepareToFrame"]
        where tokens[key] != nil && !orderedKeys.contains(key) {
            orderedKeys.append(key)
        }
        var seenKeys = Set<String>()
        let orderedParts = orderedKeys.compactMap { key -> String? in
            guard seenKeys.insert(key).inserted, let value = tokens[key], !value.isEmpty else { return nil }
            return "\(key)=\(value)"
        }
        return orderedParts.isEmpty ? baseMessage : orderedParts.joined(separator: " ")
    }
    private static func appendMillisecondsToken(
        _ key: String, from start: Date?, to end: Date?, tokens: inout [String: String]) {
        guard tokens[key] == nil, let start, let end else { return }
        tokens[key] = "\(max(milliseconds(from: start, to: end), 0))ms"
    }
    private static func updatePlayURLStartupFields(_ message: String, in session: inout PlayerPerformanceSession) {
        let tokens = keyValueTokens(in: message)
        let resolvedSource =
            tokenValue(for: "source", in: tokens).flatMap { $0 != "-" ? $0 : nil } ?? legacyPlayURLSource(in: message)
        if let resolvedSource {
            session.startupPlayURLSource = resolvedSource
            session.startupSource = session.startupSource ?? resolvedSource
        }
        if let variantCount = integerValue(for: "variants", in: tokens) ?? legacyFirstInteger(in: message) {
            session.startupPlayURLVariantCount = variantCount
        }
    }
    private static func updateManifestStartupFields(_ message: String, in session: inout PlayerPerformanceSession) {
        let tokens = keyValueTokens(in: message)
        updateStartupCodec(tokenValue(for: "codec", in: tokens), in: &session)
        if message.hasPrefix("startupWarmWait"), let mode = tokenValue(for: "mode", in: tokens) {
            session.startupPlayerCreationMode = mode
        }
        if message.hasPrefix("startupPackage") {
            session.startupPackageMessage = message
            if let routePlan = tokenValue(for: "routePlan", in: tokens) {
                session.startupPackageRoutePlanState = routePlan
            }
            if let ranges = tokenValue(for: "ranges", in: tokens) { session.startupPackageRangeState = ranges }
        }
        if let bridgeState = tokenValue(for: "bridge", in: tokens), bridgeState != "steadyBuffer" {
            session.startupRoutePlanState = bridgeState
            session.startupRoutePlanMilliseconds =
                millisecondsValue(for: "total", in: tokens) ?? session.startupRoutePlanMilliseconds
        }
        if let routePrebuildState = tokenValue(for: "routePrebuild", in: tokens) {
            session.startupRoutePrebuildState = routePrebuildState
            session.startupRoutePrebuildMilliseconds =
                firstMilliseconds(in: message) ?? session.startupRoutePrebuildMilliseconds
        }
        if let warmValue = tokenValue(for: "startupWarm", in: tokens) {
            session.startupRangeWarmState = warmValue == "skip" ? "skip" : "ready"
            session.startupRangeWarmMilliseconds =
                millisecondsValue(for: "startupWarm", in: tokens) ?? session.startupRangeWarmMilliseconds
        }
    }
    private static func updateStartupCodec(_ value: String?, in session: inout PlayerPerformanceSession) {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty, value != "-" else {
            return }
        session.startupCodec = session.startupCodec ?? value
    }
    private static func updateStartupQualityFields(_ message: String, in session: inout PlayerPerformanceSession) {
        guard message.hasPrefix("startupQuality") else { return }
        if let transition = qualityTransition(in: message) {
            session.startupQuality = transition.from
            session.startupTargetQuality = transition.to
        }
        session.startupDecisionMessage = appendDiagnosticMessage(session.startupDecisionMessage, message, maxParts: 4)
    }
    private static func legacyPlayURLSource(in message: String) -> String? {
        if message.contains("pending cache") { return "pendingCache" }
        if message.contains("缓存档位") { return "playableCache" }
        if message.contains("deferred cache") { return "cacheFallbackAfterNetworkFailure" }
        if message.contains("stale playable cache") { return "stalePlayableCacheAfterNetworkFailure" }
        if message.contains("memory playable cache") { return "memoryPlayableCacheAfterNetworkFailure" }
        if message.contains("recovered") { return message.split(separator: " ").first.map(String.init) }
        return message.contains("可播放档位") ? "networkOrCache" : nil
    }
    private static let qualityTransitionRegex = try? NSRegularExpression(pattern: #"q?(\d+)->q?(\d+)"#)
    private static let legacyFirstIntegerRegex = try? NSRegularExpression(pattern: #"(\d+)"#)
    private static let firstMillisecondsRegex = try? NSRegularExpression(pattern: #"(\d+(?:\.\d+)?)ms"#)
    private static let hostTokenRegex = try? NSRegularExpression(pattern: #"host=([^\s]+)"#)
    private static func firstRegexGroup(_ regex: NSRegularExpression?, in message: String) -> String? {
        guard let regex, let match = regex.firstMatch(in: message, range: NSRange(message.startIndex..., in: message)),
            let range = Range(match.range(at: 1), in: message) else { return nil }
        return String(message[range])
    }
    private static func qualityTransition(in message: String) -> (from: Int, to: Int)? {
        guard let regex = qualityTransitionRegex,
            let match = regex.firstMatch(in: message, range: NSRange(message.startIndex..., in: message)),
            let fromRange = Range(match.range(at: 1), in: message),
            let toRange = Range(match.range(at: 2), in: message),
            let from = Int(message[fromRange]), let to = Int(message[toRange]) else { return nil }
        return (from, to)
    }
    private static func legacyFirstInteger(in message: String) -> Int? {
        firstRegexGroup(legacyFirstIntegerRegex, in: message).flatMap(Int.init)
    }
    private static func firstMilliseconds(in message: String?) -> Int? {
        message.flatMap { firstRegexGroup(firstMillisecondsRegex, in: $0) }.flatMap(Double.init)
            .map { Int($0.rounded()) }
    }
    private static func host(in message: String) -> String? {
        message.contains("host=") ? firstRegexGroup(hostTokenRegex, in: message) : nil
    }
    private static func keyValueTokens(in message: String) -> [String: String] {
        var tokens: [String: String] = [:]
        for rawPart in message.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" }) {
            guard let separatorIndex = rawPart.firstIndex(of: "=") else { continue }
            let rawKey = String(rawPart[..<separatorIndex])
            let rawValue = String(rawPart[rawPart.index(after: separatorIndex)...]).trimmingCharacters(
                in: .whitespacesAndNewlines)
            guard !rawKey.isEmpty, !rawValue.isEmpty else { continue }
            tokens[rawKey] = rawValue
            tokens[rawKey.lowercased()] = rawValue
        }
        return tokens
    }
    private static func integerValue(for key: String, in tokens: [String: String]) -> Int? {
        tokenValue(for: key, in: tokens).flatMap(Int.init)
    }
    private static func millisecondsValue(for key: String, in tokens: [String: String]) -> Int? {
        guard var value = tokenValue(for: key, in: tokens)?.lowercased().replacingOccurrences(of: ",", with: ""),
            value != "n/a", value != "-" else { return nil }
        var multiplier: Double = 1
        if value.hasSuffix("ms") {
            value.removeLast(2)
        } else if value.hasSuffix("s") {
            value.removeLast()
            multiplier = 1_000
        }
        return Double(value).map { Int(($0 * multiplier).rounded()) }
    }
    private static func percentageValue(for key: String, in tokens: [String: String]) -> Int? {
        guard var value = tokenValue(for: key, in: tokens)?.lowercased().replacingOccurrences(of: ",", with: ""),
            value != "n/a", value != "-" else { return nil }
        if value.hasSuffix("%") { value.removeLast() }
        return Double(value).map { Int((($0 <= 1 ? $0 * 100 : $0)).rounded()) }
    }
    private static func tokenValue(for key: String, in tokens: [String: String]) -> String? {
        tokens[key] ?? tokens[key.lowercased()]
    }
    private static func networkTitle(for key: String) -> String {
        switch key {
        case "wifi": "Wi-Fi"
        case "cellular": "蜂窝网络"
        case "constrained": "受限网络"
        case "unknown": "未知网络"
        default: key
        }
    }
    private static func appendDiagnosticMessage(_ current: String?, _ next: String?, maxParts: Int) -> String? {
        guard let next, !next.isEmpty else { return current }
        var parts = current?.components(separatedBy: " | ") ?? []
        parts.removeAll { $0 == next }
        parts.append(next)
        if parts.count > maxParts { parts.removeFirst(parts.count - maxParts) }
        return parts.joined(separator: " | ")
    }
    private static func appendManifestStageMessage(_ current: String?, _ next: String?) -> String? {
        guard let next, !next.isEmpty else { return current }
        let pinnedKeys: Set<String> = [
            "startupWarmWait", "startupPrebuild", "ffDemuxWarm", "startupPackage", "prepareWarm", ]
        let nextKey = diagnosticKey(in: next)
        var parts = current?.components(separatedBy: " | ") ?? []
        parts.removeAll { part in
            if part == next { return true }
            guard let nextKey, pinnedKeys.contains(nextKey) else { return false }
            return diagnosticKey(in: part) == nextKey
        }
        parts.append(next)
        while parts.count > 32 {
            if let removableIndex = parts.firstIndex(where: { part in
                diagnosticKey(in: part).map { !pinnedKeys.contains($0) } ?? true
            }) {
                parts.remove(at: removableIndex)
            } else { parts.removeFirst() }
        }
        return parts.joined(separator: " | ")
    }
    private static func diagnosticKey(in message: String) -> String? {
        guard let firstToken = message.split(separator: " ").first,
            let key = firstToken.split(separator: "=", maxSplits: 1).first, !key.isEmpty else { return nil }
        return String(key)
    }
}
