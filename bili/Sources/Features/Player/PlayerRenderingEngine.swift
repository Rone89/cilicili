import AVFoundation
import AVKit
import Foundation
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
    func setPreventsDisplaySleepDuringVideoPlayback(_ enabled: Bool)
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
    func setPreventsDisplaySleepDuringVideoPlayback(_: Bool) {}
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
