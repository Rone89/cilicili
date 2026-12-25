import Combine
import Foundation
import SwiftUI
import UIKit

nonisolated struct VideoDetailPerformanceExperimentSnapshot: Equatable, Sendable {
    var directUIKitSurfaceEnabled = false
    var narrowPlayerOverlayObservationEnabled = false
    var isBareSurfaceTransitionActive = false
    var overlayPublishCount = 0
    var overlayDeferredCount = 0
    var overlayFlushCount = 0
    var playerStatePublishCount = 0
    var settingsStatePublishCount = 0
    var playerRebindCount = 0
    var rotationTransitionCount = 0
    var lastBareSurfaceDurationMilliseconds = 0
    var totalBareSurfaceDurationMilliseconds = 0
    var lastEvent = "运行中"
}

@MainActor final class VideoDetailPerformanceExperimentState: ObservableObject {
    @Published private(set) var snapshot: VideoDetailPerformanceExperimentSnapshot
    private var bareSurfaceTransitionBeganAt: Date?
    private var pendingPlayerStatePublishCount = 0
    private var pendingSettingsStatePublishCount = 0
    private var observationCountFlushTask: Task<Void, Never>?
    init(directUIKitSurfaceEnabled: Bool = false, narrowPlayerOverlayObservationEnabled: Bool = false) {
        snapshot = VideoDetailPerformanceExperimentSnapshot(
            directUIKitSurfaceEnabled: directUIKitSurfaceEnabled,
            narrowPlayerOverlayObservationEnabled: narrowPlayerOverlayObservationEnabled)
    }
    func setBareSurfaceTransitionActive(_ active: Bool) {
        let now = Date()
        update { snap in
            guard snap.isBareSurfaceTransitionActive != active else { return }
            snap.isBareSurfaceTransitionActive = active
            if active {
                bareSurfaceTransitionBeganAt = now
                snap.rotationTransitionCount += 1
                snap.lastEvent = "旋转中：冻结叠层刷新"
            } else {
                let elapsed =
                    bareSurfaceTransitionBeganAt.map { max(0, Int((now.timeIntervalSince($0) * 1_000).rounded())) } ?? 0
                bareSurfaceTransitionBeganAt = nil
                if elapsed > 0 {
                    snap.lastBareSurfaceDurationMilliseconds = elapsed
                    snap.totalBareSurfaceDurationMilliseconds += elapsed
                }
                snap.lastEvent = "旋转结束：恢复叠层刷新"
            }
        }
    }
    func recordOverlayPublish() {
        update {
            $0.overlayPublishCount += 1
            $0.lastEvent = "叠层快照已发布"
        }
    }
    func recordOverlayDeferred() {
        update {
            $0.overlayDeferredCount += 1
            $0.lastEvent = "旋转中暂存叠层更新"
        }
    }
    func recordOverlayFlush() {
        update {
            $0.overlayFlushCount += 1
            $0.lastEvent = "恢复后合并发布叠层更新"
        }
    }
    func recordPlayerStatePublish() {
        guard snapshot.narrowPlayerOverlayObservationEnabled else { return }
        pendingPlayerStatePublishCount += 1
        scheduleObservationCountFlush()
    }
    func recordSettingsStatePublish() {
        guard snapshot.narrowPlayerOverlayObservationEnabled else { return }
        pendingSettingsStatePublishCount += 1
        scheduleObservationCountFlush()
    }
    func recordPlayerRebind() {
        guard snapshot.narrowPlayerOverlayObservationEnabled else { return }
        update {
            $0.playerRebindCount += 1
            $0.lastEvent = "播放器已原位重绑"
        }
    }
    private func scheduleObservationCountFlush() {
        guard observationCountFlushTask == nil else { return }
        observationCountFlushTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard let self, !Task.isCancelled else { return }
            self.observationCountFlushTask = nil
            let playerCount = self.pendingPlayerStatePublishCount
            let settingsCount = self.pendingSettingsStatePublishCount
            self.pendingPlayerStatePublishCount = 0
            self.pendingSettingsStatePublishCount = 0
            guard playerCount > 0 || settingsCount > 0 else { return }
            self.update {
                $0.playerStatePublishCount += playerCount
                $0.settingsStatePublishCount += settingsCount
            }
        }
    }
    private func update(_ transform: (inout VideoDetailPerformanceExperimentSnapshot) -> Void) {
        var next = snapshot
        transform(&next)
        if next != snapshot { snapshot = next }
    }
    deinit { observationCountFlushTask?.cancel() }
}

extension VideoDetailViewModel {
    var performanceTestMediaURLs: Set<String> {
        var urls = currentPlayURLData?.playbackMediaURLStrings ?? []
        playVariants.forEach { variant in
            [variant.videoURL, variant.audioURL].compactMap { $0 }.forEach { urls.insert($0.absoluteString) }
            [variant.videoStream, variant.audioStream].compactMap { $0 }.forEach { stream in
                if URL(string: stream.baseURL) != nil { urls.insert(stream.baseURL) }
                stream.backupURL?.forEach { if URL(string: $0) != nil { urls.insert($0) } }
            }
        }
        return urls
    }
}

struct PrepareStageMetric: Hashable {
    let name, value: String
    var milliseconds: Int? {
        let numericText = value.replacingOccurrences(of: "ms", with: "").replacingOccurrences(of: "s", with: "")
        guard let number = Double(numericText) else { return nil }
        return value.hasSuffix("s") ? Int((number * 1000).rounded()) : Int(number.rounded())
    }
}

struct StartupWaterfallStage: Identifiable, Hashable {
    let id, title: String
    let start, end: Date
    var milliseconds: Int { max(Int((end.timeIntervalSince(start) * 1000).rounded()), 0) }
}

struct StartupSampleMetricSummary: Identifiable, Hashable {
    let id, title: String
    let minimumMilliseconds, averageMilliseconds, maximumMilliseconds: Int
}

enum PlayerPerformanceOverlayFormatting {
    static var panelBackground: Color { Color(uiColor: .secondarySystemBackground) }
    static var sectionBackground: Color { Color(uiColor: .tertiarySystemBackground) }
    static var panelStroke: Color { Color(uiColor: .separator) }
    static func shortMetricsID(_ metricsID: String) -> String {
        metricsID.count > 8 ? String(metricsID.suffix(8)) : metricsID
    }
    static func millisecondsText(_ value: Int?) -> String {
        guard let value else { return "-" }
        return value >= 1000 ? String(format: "%.2fs", Double(value) / 1000) : "\(value)ms"
    }
    static func positiveMillisecondsText(_ milliseconds: Int) -> String {
        milliseconds > 0 ? millisecondsText(milliseconds) : "-"
    }
    static func metricColor(_ value: Int?) -> Color {
        guard let value else { return .secondary }
        return value >= 2500 ? .red : (value >= 1400 ? .orange : .green)
    }
    static func counterColor(for session: PlayerPerformanceSession) -> Color {
        (session.bufferCount > 0 || session.speedBoostInterruptionCount > 0 || session.resumeRecoverySlowCount > 0
            || session.seekRecoverySlowCount > 0) ? .orange : .secondary
    }
    static func startupWaterfallBarWidth(milliseconds: Int, maxMilliseconds: Int) -> CGFloat {
        max(4, min(70, CGFloat(milliseconds) / CGFloat(max(maxMilliseconds, 1)) * 70))
    }
    static func prepareStageMetrics(from message: String) -> [PrepareStageMetric] {
        let metrics = message.split(separator: " ").compactMap { token -> PrepareStageMetric? in
            let parts = token.split(separator: "=", maxSplits: 1)
            return parts.count == 2 ? PrepareStageMetric(name: String(parts[0]), value: String(parts[1])) : nil
        }
        return metrics.isEmpty ? [PrepareStageMetric(name: "prepare", value: message)] : metrics
    }
    static func startupBreakdownMetrics(from message: String) -> [PrepareStageMetric] {
        var values: [String: String] = [:]
        for token in message.split(separator: " ") {
            let parts = token.split(separator: "=", maxSplits: 1)
            if parts.count == 2 { values[String(parts[0])] = String(parts[1]) }
        }
        let displayNames: [String: String] = [
            "ksStartup": "stage", "renderAfterReady": "render", "decodedFrame": "decoded", "ffOpen": "open",
            "ffFind": "find", "layerCreate": "layerNew", "viewInstall": "viewAdd", "codecCreate": "codec",
            "readVideo": "readV", "readAudio": "readA", "decodeVideo": "decodeV", "decodeAudio": "decodeA",
            "frameDecoded": "frameDone", "frameFetched": "fetch", "displayEnq": "enq", "metalDrawable": "drawable",
            "decodeReady": "decodeDone", "fetchGap": "done>fetch", "enqueueGap": "fetch>enq", "prepareCall": "prepare",
            "prepareToPlay": "prepare>play", "playToFrame": "play>frame", "prepareToFrame": "prepare>frame",
            "endpointKind": "endpointType",
        ]
        let preferredKeys = [
            "ksStartup", "firstFrame", "prepareToFrame", "playToFrame", "prepareToPlay", "ready", "renderAfterReady",
            "decodedFrame", "ksRender", "ffmpeg", "ffOpen", "ffFind", "ffReady", "endpoint", "layer", "layerCreate",
            "viewInstall", "ksLayer", "playerNew", "playerInit", "audioSession", "audioOut", "itemInit", "ffGlobal",
            "videoOut", "bindOut", "prepareCall", "codecCreate", "readVideo", "readAudio", "decodeVideo", "decodeAudio",
            "playable", "frameDecoded", "frameFetched", "displayEnq", "metalDrawable", "metalDraw", "decodeReady",
            "fetchGap", "enqueueGap", "metalWait", "probe", "endpointKind", "variants", "codec", "fps", "res", "time",
        ]
        return preferredKeys.compactMap { key in
            guard let value = values[key], !value.isEmpty else { return nil }
            return PrepareStageMetric(name: displayNames[key] ?? key, value: value)
        }
    }
    static func millisecondsValue(from text: String) -> Int? {
        if text.hasSuffix("ms") { return Int(text.dropLast(2)) }
        if text.hasSuffix("s"), let seconds = Double(text.dropLast()) { return Int((seconds * 1_000).rounded()) }
        return nil
    }
    static func startupWaterfallStages(for session: PlayerPerformanceSession) -> [StartupWaterfallStage] {
        let pairs: [(String, String, Date?, Date?)] = [
            ("open-detail", "打开", session.openedAt, session.detailStartedAt),
            ("detail-url", "详情", session.detailStartedAt, session.playURLStartedAt),
            ("url-load", "取流", session.playURLStartedAt, session.playURLLoadedAt),
            ("player", "建播放器", session.playURLLoadedAt, session.playerCreatedAt),
            ("prepare", "准备", session.prepareStartedAt, session.prepareReturnedAt),
            ("first-frame", "首帧", session.playRequestedAt, session.firstFrameAt),
        ]
        return pairs.compactMap { id, title, start, end in
            guard let start, let end else { return nil }
            return StartupWaterfallStage(id: id, title: title, start: start, end: end)
        }
    }
    static func startupSampleSummaries(from samples: [PlayerStartupPerformanceSample]) -> [StartupSampleMetricSummary] {
        let specs: [(String, String, KeyPath<PlayerStartupPerformanceSample, Int?>)] = [
            ("player", "播放器", \.firstFramePlayerMilliseconds), ("ready", "ready", \.readyMilliseconds),
            ("ffmpeg", "ffmpeg", \.ffmpegMilliseconds), ("ffOpen", "open", \.ffmpegOpenMilliseconds),
            ("ffFind", "find", \.ffmpegFindMilliseconds), ("ffReady", "ffReady", \.ffmpegReadyMilliseconds),
            ("render", "render", \.renderMilliseconds), ("layer", "layer", \.layerMilliseconds),
            ("endpoint", "endpoint", \.endpointMilliseconds), ("frameDone", "frame", \.frameDecodedMilliseconds),
            ("fetch", "fetch", \.frameFetchedMilliseconds), ("enqueue", "enq", \.displayEnqueueMilliseconds),
        ]
        return specs.compactMap { id, title, keyPath in
            let values = samples.compactMap { $0[keyPath: keyPath] }
            guard !values.isEmpty else { return nil }
            let average = Int((Double(values.reduce(0, +)) / Double(values.count)).rounded())
            return StartupSampleMetricSummary(
                id: id, title: title, minimumMilliseconds: values.min() ?? average, averageMilliseconds: average,
                maximumMilliseconds: values.max() ?? average)
        }
    }
    static func comparableStartupSamples(from samples: [PlayerStartupPerformanceSample])
        -> [PlayerStartupPerformanceSample]
    {
        guard let latest = samples.last else { return samples }
        return samples.filter {
            $0.codec == latest.codec && $0.resolution == latest.resolution && $0.frameRate == latest.frameRate
                && $0.probe == latest.probe
        }
    }
    static func stableStartupSamples(from samples: [PlayerStartupPerformanceSample]) -> [PlayerStartupPerformanceSample]
    {
        let comparable = comparableStartupSamples(from: samples)
        guard comparable.count >= 3 else { return comparable }
        let playerLimit = outlierLimit(for: comparable.compactMap(\.firstFramePlayerMilliseconds), multiplier: 2)
        let readyLimit = outlierLimit(for: comparable.compactMap(\.readyMilliseconds), multiplier: 2)
        let ffmpegLimit = outlierLimit(for: comparable.compactMap(\.ffmpegMilliseconds), multiplier: 3)
        let stable = comparable.filter {
            !isAboveOutlierLimit($0.firstFramePlayerMilliseconds, limit: playerLimit)
                && !isAboveOutlierLimit($0.readyMilliseconds, limit: readyLimit)
                && !isAboveOutlierLimit($0.ffmpegMilliseconds, limit: ffmpegLimit)
        }
        return stable.count >= 2 ? stable : comparable
    }
    static func startupSampleFilterText(for samples: [PlayerStartupPerformanceSample]) -> String? {
        guard let latest = samples.last else { return nil }
        return
            "\(latest.codec ?? "-") \(latest.resolution ?? "-") \(latest.frameRate.map { "\($0)fps" } ?? "-") \(latest.probe ?? "-")"
    }
    fileprivate static func codecIdentifierText(_ codec: String?, codecid: Int?) -> String? {
        [PlaybackNetworkDiagnosticFormat.nilIfEmpty(codec), codecid.map { "codecid=\($0)" }].compactMap { $0 }.joined(
            separator: " "
        ).nilIfEmpty
    }
    fileprivate static func dynamicRangeTitle(_ dynamicRange: BiliVideoDynamicRange) -> String {
        switch dynamicRange {
        case .sdr: "SDR"
        case .hdr10: "HDR10"
        case .hlg: "HLG"
        case .dolbyVision: "Dolby Vision"
        }
    }
    private static func outlierLimit(for values: [Int], multiplier: Double) -> Int? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        let median =
            sorted.count.isMultiple(of: 2) ? Int((Double(sorted[mid - 1] + sorted[mid]) / 2).rounded()) : sorted[mid]
        return max(Int((Double(median) * multiplier).rounded()), median + 180)
    }
    private static func isAboveOutlierLimit(_ value: Int?, limit: Int?) -> Bool {
        guard let value, let limit else { return false }
        return value > limit
    }
}

@MainActor enum PlayerPerformanceOverlayDiagnosticsCopyTextFormatter {
    static func text(
        metricsID: String, session: PlayerPerformanceSession?,
        diagnosticsStore: VideoDetailNetworkDiagnosticsRenderStore, playerViewModel: PlayerStateViewModel?,
        experimentSnapshot: VideoDetailPerformanceExperimentSnapshot = VideoDetailPerformanceExperimentSnapshot()
    ) -> String {
        var sections = [
            liveDiagnosticsText(
                metricsID: metricsID, diagnosticsStore: diagnosticsStore, playerViewModel: playerViewModel),
            experimentText(experimentSnapshot),
            PlayerPerformanceCopyTextFormatter.performanceCopyText(metricsID: metricsID, session: session),
        ]
        if let session, !session.timeline.isEmpty {
            sections.append(
                (["最近播放时间线"] + session.timeline.suffix(16).map { "  \($0.compactDescription)" }).joined(separator: "\n")
            )
        }
        return sections.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.joined(separator: "\n\n")
    }
    static func redactedHost(_ host: String?) -> String {
        guard let host, !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "-" }
        let components = host.lowercased().split(separator: ".").map(String.init)
        if components.allSatisfy({ Int($0) != nil }) { return "<redacted-ip>" }
        return components.count >= 2 ? "*." + components.suffix(2).joined(separator: ".") : "<redacted>"
    }
    static func redactedSourceHosts(videoHost: String?, audioHost: String?) -> String {
        let video = redactedHost(videoHost)
        let audio = redactedHost(audioHost)
        return (audio != "-" && audio != video) ? "video=\(video) audio=\(audio)" : "video=\(video)"
    }
    static func failureActionHint(for reason: HLSBridgeFailureReason) -> String {
        switch reason.category {
        case .authDenied: "鉴权被拒绝，优先检查 Cookie/登录态并重新获取 playurl。"
        case .urlExpired: "播放地址过期，优先重新拉取 playurl 并重建本地 HLS。"
        case .rangeUnsupported: "CDN Range 响应异常，优先切 backupUrl 或刷新 CDN。"
        case .rateLimited: "CDN 限流，优先刷新 CDN 或稍后重试。"
        case .serverUnavailable, .timeout, .network, .invalidResponse: "网络/CDN/proxy 层异常，优先查看 Range、backupUrl 和弱网状态。"
        case .codecUnsupported, .hardwareDecodeRejected, .decoderFailed: "解码或格式不兼容，优先切同清晰度 H.264/SDR。"
        case .terminalStall: "AVPlayer 卡在终态缓冲，优先重建 item 或切换备用流。"
        case .cancelled: "播放请求已取消，通常由切页、返回或新播放请求触发。"
        case .unknown: "未知失败，优先结合 timeline、accessLog 和 proxy 日志定位。"
        }
    }
    private static func experimentText(_ snap: VideoDetailPerformanceExperimentSnapshot) -> String {
        let narrow = snap.narrowPlayerOverlayObservationEnabled
        return [
            "视频详情页刷新优化", "enabled: true", "contentShell: narrowObservation",
            "playerSurface: \(snap.directUIKitSurfaceEnabled ? "directUIKit" : "swiftUIBridge")",
            "playerOverlayObservation: \(narrow ? "narrow" : "legacy")",
            "playerOverlayLifecycle: \(narrow ? "stableOverlay" : "identityRebuild")",
            "playerReplacementStrategy: \(narrow ? "inPlaceRebind" : "legacyRebuild")",
            "playbackClockObservation: leafControls", "rotationStrategy: videoSurfaceFirst",
            "bareSurfaceTransition: \(snap.isBareSurfaceTransitionActive ? "true" : "false")",
            "rotationTransitionCount: \(snap.rotationTransitionCount)",
            "lastBareSurfaceDuration: \(PlayerPerformanceOverlayFormatting.positiveMillisecondsText(snap.lastBareSurfaceDurationMilliseconds))",
            "totalBareSurfaceDuration: \(PlayerPerformanceOverlayFormatting.positiveMillisecondsText(snap.totalBareSurfaceDurationMilliseconds))",
            "overlayPublishCount: \(snap.overlayPublishCount)",
            "playerStatePublishCount: \(snap.playerStatePublishCount)",
            "settingsStatePublishCount: \(snap.settingsStatePublishCount)",
            "playerRebindCount: \(snap.playerRebindCount)", "overlayDeferredCount: \(snap.overlayDeferredCount)",
            "overlayFlushCount: \(snap.overlayFlushCount)", "lastEvent: \(snap.lastEvent)",
        ].joined(separator: "\n")
    }
    private static let liveDiagnosticsDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }()
    private static func liveDiagnosticsText(
        metricsID: String, diagnosticsStore: VideoDetailNetworkDiagnosticsRenderStore,
        playerViewModel: PlayerStateViewModel?
    ) -> String {
        let formatter = liveDiagnosticsDateFormatter
        let selectedStream = selectedStreamText(
            diagnosticsStore.selectedPlayVariant, playbackContentMode: playerViewModel?.playbackContentMode ?? .video,
            requestedAudioStream: playerViewModel?.requestedAudioStream, includeCodecTags: true)
        var lines = [
            "播放现场诊断", "generated: \(formatter.string(from: Date()))", "metricsID: \(metricsID)",
            "video: \(diagnosticsStore.videoTitle.isEmpty ? "-" : diagnosticsStore.videoTitle)",
            "selectedQuality: \(diagnosticsStore.selectedPlayVariant.map { "q\($0.quality) \($0.title)" } ?? "-")",
            "selectedStream: \(selectedStream)",
            "playURLSource: \(PlaybackNetworkDiagnosticFormat.playURLSourceTitle(diagnosticsStore.lastPlayURLSource))",
            "playURLElapsed: \(PlaybackNetworkDiagnosticFormat.formattedMilliseconds(diagnosticsStore.playURLElapsedMilliseconds))",
            "detailElapsed: \(PlaybackNetworkDiagnosticFormat.formattedMilliseconds(diagnosticsStore.detailLoadElapsedMilliseconds))",
        ]
        appendOptional("fallback", diagnosticsStore.playbackFallbackMessage, to: &lines)
        guard let playerViewModel else {
            lines.append("player: unavailable")
            return lines.joined(separator: "\n")
        }
        let d = playerViewModel.engineDiagnostics
        let net = NetworkPathSnapshot.shared
        lines += [
            "playbackContentMode: \(d.playbackContentMode.diagnosticTitle)",
            "playerState: \(PlaybackNetworkPlayerDiagnosticSnapshot.playerStateTitle(playerViewModel))",
            "playbackPhase: \(playerViewModel.playbackPhase.diagnosticTitle)",
            "systemNetworkPath: \(net.diagnosticPathStatus)",
            "physicalNetworkPaths: \(net.diagnosticConnectivityEvidence)",
            "offlineNoticeCondition: \(net.networkUnavailable.map { $0 ? "true" : "false" } ?? "unknown")",
            "engine: \(d.engineName)", "decodePath: \(d.decodePath.title)",
            "playbackPipeline: \(d.playbackPipeline.title)", "engineCompact: \(d.compactDescription)",
            "sourceDynamicRange: \(d.sourceDynamicRangeTitle)", "actualDynamicRange: \(d.renderedDynamicRangeTitle)",
            "actualCodec: \(d.codec ?? "-")",
        ]
        appendOptional(
            "actualVideoCodecs",
            PlayerPerformanceOverlayFormatting.codecIdentifierText(d.videoCodecIdentifier, codecid: d.videoCodecid),
            to: &lines)
        appendOptional(
            "actualAudioCodecs",
            PlayerPerformanceOverlayFormatting.codecIdentifierText(d.audioCodecIdentifier, codecid: d.audioCodecid),
            to: &lines)
        lines += [
            "actualResolution: \(d.resolution ?? "-")", "actualFrameRate: \(d.frameRate ?? "-")",
            "actualBandwidth: \(d.bandwidth.map(String.init) ?? "-")",
            "usesLocalHLSBridge: \(d.usesLocalHLSBridge ? "true" : "false")",
        ]
        appendOptional("localPlaylist", d.localPlaylistURL, to: &lines)
        lines += [
            "sourceHosts: \(redactedSourceHosts(videoHost: d.sourceVideoHost, audioHost: d.sourceAudioHost))",
            "cellularBiliTrafficCompatibility: \(d.cellularBiliTrafficCompatibility.diagnosticSummary)",
            "sourceHostClasses: \(CellularBiliTrafficCompatibility.sourceHostSummary(videoHost: d.sourceVideoHost, audioHost: d.sourceAudioHost))",
        ]
        if d.cellularBiliTrafficCompatibility.isActive {
            lines.append(
                "externalMediaRoute: \(CellularBiliTrafficCompatibility.hasExternalMediaHost(videoHost: d.sourceVideoHost, audioHost: d.sourceAudioHost) ? "active" : "none")"
            )
        }
        lines.append("hlsVariants: \(PlaybackNetworkDiagnosticFormat.hlsVariantText(d))")
        if !d.hlsVideoVariantDetails.isEmpty {
            lines.append("hlsVariantDetails: \(d.hlsVideoVariantDetails.joined(separator: " | "))")
        }
        lines += [
            "hardwareDecodeRequested: \(d.hardwareDecodeRequested ? "true" : "false")",
            "hardwareDecodeCompatible: \(PlaybackNetworkPlayerDiagnosticSnapshot.hardwareCompatibilityTitle(d.isHardwareDecodeCompatible))",
            "asyncDecompression: \(d.asynchronousDecompressionEnabled ? "true" : "false")",
            "prepareElapsed: \(PlaybackNetworkDiagnosticFormat.formattedMilliseconds(playerViewModel.prepareElapsedMilliseconds))",
            "firstFrameElapsed: \(PlaybackNetworkDiagnosticFormat.formattedMilliseconds(playerViewModel.firstFrameElapsedMilliseconds))",
            "bufferingCount: \(playerViewModel.bufferingCount)",
            "lastBufferingElapsed: \(PlaybackNetworkDiagnosticFormat.formattedMilliseconds(playerViewModel.lastBufferingElapsedMilliseconds))",
        ]
        appendOptional("playerError", playerViewModel.errorMessage, to: &lines)
        if let reason = playerViewModel.lastFailureReason {
            lines += [
                "failureLayer: \(reason.layer.rawValue)", "failureCategory: \(reason.category.rawValue)",
                "failureUserMessage: \(reason.playbackMessage)",
                "failureHTTPStatus: \(reason.statusCode.map(String.init) ?? "-")",
                "failureHost: \(redactedHost(reason.urlHost))", "failureRange: \(reason.rangeDescription ?? "-")",
                "failureUnderlying: \(reason.underlyingDescription ?? "-")",
                "failureActionHint: \(failureActionHint(for: reason))",
                "failureRecovery: sameSource=\(reason.allowsSameSourceRecovery) rebuild=\(reason.isRecoverableByRebuild)",
            ]
        }
        return lines.joined(separator: "\n")
    }
    fileprivate static func selectedStreamText(
        _ variant: PlayVariant?, playbackContentMode: PlayerPlaybackContentMode, requestedAudioStream: DASHStream?,
        includeCodecTags: Bool
    ) -> String {
        guard let variant else { return includeCodecTags ? "-" : "未获取" }
        if playbackContentMode == .audioOnly {
            let audio = requestedAudioStream ?? variant.audioStream
            var parts = ["仅音频"]
            if let codec = PlaybackNetworkDiagnosticFormat.nilIfEmpty(audio?.codecLabel) { parts.append(codec) }
            if let bw = audio?.bandwidth, bw > 0 { parts.append(String(format: "%.2f Mbps", Double(bw) / 1_000_000)) }
            if includeCodecTags, let codecs = audio?.codecs, !codecs.isEmpty { parts.append("audioCodecs=\(codecs)") }
            return parts.joined(separator: " · ")
        }
        var parts = [
            PlayerPerformanceOverlayFormatting.dynamicRangeTitle(variant.dynamicRange),
            PlaybackNetworkDiagnosticFormat.nilIfEmpty(variant.codec) ?? "codec未知",
            PlaybackNetworkDiagnosticFormat.nilIfEmpty(variant.resolution) ?? "分辨率未知",
            PlaybackNetworkDiagnosticFormat.frameRateTitle(for: variant),
            PlaybackNetworkDiagnosticFormat.bandwidthTitle(for: variant),
        ]
        if let vCodecs = variant.videoStream?.codecs, !vCodecs.isEmpty {
            parts.append(includeCodecTags ? "videoCodecs=\(vCodecs)" : vCodecs)
        }
        if includeCodecTags, let aCodecs = variant.audioStream?.codecs, !aCodecs.isEmpty {
            parts.append("audioCodecs=\(aCodecs)")
        }
        return parts.joined(separator: " · ")
    }
    private static func appendOptional(_ title: String, _ value: String?, to lines: inout [String]) {
        if let value = PlaybackNetworkDiagnosticFormat.nilIfEmpty(value) { lines.append("\(title): \(value)") }
    }
}

private struct PlayerPerformanceOverlayDiagnosticRow: Identifiable, Equatable {
    let id, title, value: String
    let style: Style
    enum Style: Equatable { case normal, warning, failure, secondary }
    var color: Color {
        switch style {
        case .normal: .primary
        case .warning: .orange
        case .failure: .red
        case .secondary: .secondary
        }
    }
}

extension View {
    fileprivate func performanceSectionCard(
        cornerRadius: CGFloat = 7, horizontal: CGFloat = 7, vertical: CGFloat = 6, stroke: Color? = nil
    ) -> some View {
        padding(.horizontal, horizontal).padding(.vertical, vertical).background(
            PlayerPerformanceOverlayFormatting.sectionBackground,
            in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        ).overlay {
            if let stroke {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).stroke(stroke, lineWidth: 0.7)
            }
        }
    }
}

private struct PlayerPerformanceOverlayObservedLiveDiagnosticsSection: View {
    @ObservedObject var diagnosticsStore: VideoDetailNetworkDiagnosticsRenderStore
    @ObservedObject var playerViewModel: PlayerStateViewModel
    @ObservedObject private var playerDiagnosticsStore: PlayerDiagnosticsStore
    init(diagnosticsStore: VideoDetailNetworkDiagnosticsRenderStore, playerViewModel: PlayerStateViewModel) {
        self.diagnosticsStore = diagnosticsStore
        self.playerViewModel = playerViewModel
        self._playerDiagnosticsStore = ObservedObject(wrappedValue: playerViewModel.diagnosticsStore)
    }
    var body: some View {
        liveDiagnosticsCardView(
            rows: buildLiveDiagnosticRows(diagnosticsStore: diagnosticsStore, playerViewModel: playerViewModel),
            isFailure: playerViewModel.errorMessage?.isEmpty == false || playerDiagnosticsStore.lastFailureReason != nil)
    }
}

private struct PlayerPerformanceOverlayEngineDiagnosticsText: View {
    @ObservedObject var diagnosticsStore: PlayerDiagnosticsStore
    var body: some View {
        Text(diagnosticsStore.engineDiagnostics.compactDescription).foregroundStyle(.secondary).lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private func liveDiagnosticsCardView(rows: [PlayerPerformanceOverlayDiagnosticRow], isFailure: Bool) -> some View {
    VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 6) {
            Image(systemName: isFailure ? "exclamationmark.triangle.fill" : "stethoscope").font(
                .caption2.weight(.semibold)
            ).foregroundStyle(isFailure ? .orange : .secondary)
            Text("现场诊断").font(.caption2.weight(.semibold))
            Spacer(minLength: 0)
        }
        ForEach(rows) { row in
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(row.title).foregroundStyle(.secondary).frame(width: 58, alignment: .leading)
                Text(row.value).foregroundStyle(row.color).lineLimit(nil).fixedSize(horizontal: false, vertical: true)
            }.font(.caption2.monospacedDigit())
        }
    }.frame(maxWidth: .infinity, alignment: .leading).performanceSectionCard(
        cornerRadius: 10, horizontal: 8, vertical: 8,
        stroke: isFailure ? Color.orange.opacity(0.35) : Color(uiColor: .separator).opacity(0.55))
}

@MainActor private func buildLiveDiagnosticRows(
    diagnosticsStore: VideoDetailNetworkDiagnosticsRenderStore, playerViewModel: PlayerStateViewModel?
) -> [PlayerPerformanceOverlayDiagnosticRow] {
    var rows = [PlayerPerformanceOverlayDiagnosticRow]()
    func add(
        _ id: String, _ title: String, _ value: String, _ style: PlayerPerformanceOverlayDiagnosticRow.Style = .normal
    ) { rows.append(PlayerPerformanceOverlayDiagnosticRow(id: id, title: title, value: value, style: style)) }
    func addOpt(
        _ id: String, _ title: String, _ value: String?, _ style: PlayerPerformanceOverlayDiagnosticRow.Style = .normal
    ) { if let v = PlaybackNetworkDiagnosticFormat.nilIfEmpty(value) { add(id, title, v, style) } }
    let variant = diagnosticsStore.selectedPlayVariant
    add("video", "视频", PlaybackNetworkDiagnosticFormat.nilIfEmpty(diagnosticsStore.videoTitle) ?? "-")
    add(
        "quality", "清晰度",
        variant.map { v in
            var parts = ["q\(v.quality)", v.title]
            if let badge = v.qualityBadge, !parts.contains(badge) { parts.append(badge) }
            return parts.joined(separator: " · ")
        } ?? "未选择")
    add(
        "request", "请求流",
        PlayerPerformanceOverlayDiagnosticsCopyTextFormatter.selectedStreamText(
            variant, playbackContentMode: playerViewModel?.playbackContentMode ?? .video,
            requestedAudioStream: playerViewModel?.requestedAudioStream, includeCodecTags: false))
    add(
        "playurl", "取流",
        "\(PlaybackNetworkDiagnosticFormat.playURLSourceTitle(diagnosticsStore.lastPlayURLSource)) · \(PlaybackNetworkDiagnosticFormat.formattedMilliseconds(diagnosticsStore.playURLElapsedMilliseconds))",
        .secondary)
    guard let playerViewModel else {
        addOpt("fallback", "降级", diagnosticsStore.playbackFallbackMessage, .warning)
        return rows
    }
    let d = playerViewModel.engineDiagnostics
    let phaseStyle: PlayerPerformanceOverlayDiagnosticRow.Style = {
        switch playerViewModel.playbackPhase {
        case .failed: return .failure
        case .buffering, .preparing, .recovering, .waitingForFirstFrame: return .warning
        default: return .normal
        }
    }()
    add("content-mode", "模式", d.playbackContentMode.diagnosticTitle)
    add("state", "状态", PlaybackNetworkPlayerDiagnosticSnapshot.playerStateTitle(playerViewModel))
    add("phase", "阶段", playerViewModel.playbackPhase.diagnosticTitle, phaseStyle)
    add("engine", "引擎", d.engineName)
    add("decode", "解码", d.decodePath.title)
    add("pipeline", "链路", d.playbackPipeline.title, .secondary)
    add(
        "actual", "实际流",
        {
            if d.playbackContentMode == .audioOnly {
                var parts = [PlaybackNetworkDiagnosticFormat.nilIfEmpty(d.codec) ?? "codec未知"]
                if let bw = d.bandwidth, bw > 0 { parts.append(String(format: "%.2f Mbps", Double(bw) / 1_000_000)) }
                return parts.joined(separator: " · ")
            }
            let bwText = d.bandwidth.map { String(format: "%.2f Mbps", Double($0) / 1_000_000) } ?? "带宽未知"
            return [
                d.renderedDynamicRangeTitle, PlaybackNetworkDiagnosticFormat.nilIfEmpty(d.codec) ?? "codec未知",
                PlaybackNetworkDiagnosticFormat.nilIfEmpty(d.resolution) ?? "分辨率未知",
                PlaybackNetworkDiagnosticFormat.nilIfEmpty(d.frameRate).map { "\($0)fps" } ?? "帧率未知",
                (d.bandwidth ?? 0) > 0 ? bwText : (d.bandwidth != nil ? "未知" : "带宽未知"),
            ].joined(separator: " · ")
        }())
    if d.renderedDynamicRangeTitle != d.sourceDynamicRangeTitle {
        add("source-range", "源动态范围", d.sourceDynamicRangeTitle, .secondary)
    }
    add(
        "codecs", "编码",
        {
            let a = PlayerPerformanceOverlayFormatting.codecIdentifierText(
                d.audioCodecIdentifier, codecid: d.audioCodecid)
            if d.playbackContentMode == .audioOnly { return a ?? "A 未知" }
            let v =
                PlayerPerformanceOverlayFormatting.codecIdentifierText(d.videoCodecIdentifier, codecid: d.videoCodecid)
                ?? "未知"
            return a.map { "V \(v) · A \($0)" } ?? "V \(v)"
        }(), .secondary)
    if let localURL = d.localPlaylistURL { add("local-hls", "本地HLS", localURL, .secondary) }
    add(
        "source-hosts", "源Host",
        PlayerPerformanceOverlayDiagnosticsCopyTextFormatter.redactedSourceHosts(
            videoHost: d.sourceVideoHost, audioHost: d.sourceAudioHost), .secondary)
    add(
        "hardware", "硬解",
        "\(d.hardwareDecodeRequested ? "请求硬解" : "未请求硬解") · 兼容 \(PlaybackNetworkPlayerDiagnosticSnapshot.hardwareCompatibilityTitle(d.isHardwareDecodeCompatible)) · \(d.asynchronousDecompressionEnabled ? "AsyncVT" : "同步")",
        d.isHardwareDecodeCompatible == false ? .failure : .secondary)
    if d.hlsVideoVariantCount > 0 { add("hls", "HLS", PlaybackNetworkDiagnosticFormat.hlsVariantText(d), .secondary) }
    if !d.hlsVideoVariantDetails.isEmpty {
        add("hls-details", "HLS编码", d.hlsVideoVariantDetails.joined(separator: " | "), .secondary)
    }
    addOpt("error", "错误", playerViewModel.errorMessage, .failure)
    addOpt("fallback", "降级", diagnosticsStore.playbackFallbackMessage, .warning)
    if let reason = playerViewModel.lastFailureReason {
        add("reason", "失败层", "\(reason.layer.rawValue) / \(reason.category.rawValue)", .failure)
        add("message", "说明", reason.playbackMessage, .warning)
        addOpt("status", "HTTP", reason.statusCode.map(String.init), .warning)
        addOpt(
            "host", "Host", PlayerPerformanceOverlayDiagnosticsCopyTextFormatter.redactedHost(reason.urlHost),
            .secondary)
        addOpt("range", "Range", reason.rangeDescription, .secondary)
        addOpt("underlying", "底层", reason.underlyingDescription, .warning)
        add(
            "action-hint", "判断", PlayerPerformanceOverlayDiagnosticsCopyTextFormatter.failureActionHint(for: reason),
            .warning)
    }
    return rows
}

struct VideoDetailPerformanceOverlayContainer: View {
    @ObservedObject var store: VideoDetailNetworkDiagnosticsRenderStore
    @ObservedObject var experimentState: VideoDetailPerformanceExperimentState
    let panelWidth: CGFloat
    let maximumHeight: CGFloat
    var body: some View {
        PlayerPerformanceOverlay(
            diagnosticsStore: store, playerViewModel: store.playerViewModel,
            experimentSnapshot: experimentState.snapshot, panelWidth: panelWidth, maximumHeight: maximumHeight)
    }
}

nonisolated enum PlayerPerformanceOverlayHitTargetPolicy {
    static let copyButtonMinTouchSide: CGFloat = 44
}

struct PlayerPerformanceOverlay: View {
    @StateObject private var sessionObserver: PlayerPerformanceSessionObserver
    @ObservedObject var diagnosticsStore: VideoDetailNetworkDiagnosticsRenderStore
    let playerViewModel: PlayerStateViewModel?
    let experimentSnapshot: VideoDetailPerformanceExperimentSnapshot
    let panelWidth, maximumHeight: CGFloat
    @State private var didCopy = false
    init(
        diagnosticsStore: VideoDetailNetworkDiagnosticsRenderStore, playerViewModel: PlayerStateViewModel?,
        experimentSnapshot: VideoDetailPerformanceExperimentSnapshot = VideoDetailPerformanceExperimentSnapshot(),
        panelWidth: CGFloat = 300, maximumHeight: CGFloat = 420
    ) {
        self.diagnosticsStore = diagnosticsStore
        self.playerViewModel = playerViewModel
        self.experimentSnapshot = experimentSnapshot
        self.panelWidth = panelWidth
        self.maximumHeight = maximumHeight
        _sessionObserver = StateObject(
            wrappedValue: PlayerPerformanceSessionObserver(metricsID: diagnosticsStore.metricsID))
    }
    private var session: PlayerPerformanceSession? { sessionObserver.session }
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Capsule().fill(.secondary.opacity(0.45)).frame(width: 36, height: 4).frame(maxWidth: .infinity)
            headerRow
            Divider().opacity(0.55)
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 7) {
                    liveDiagnosticsSection
                    experimentSection
                    if let session {
                        metricsGrid(session)
                        samplesSection(session.recentStartupSamples)
                        startupWaterfallSection(session)
                        diagnosticsSection(session)
                        countersRow(session)
                        terminalSection(session)
                    } else {
                        Text("等待播放事件").font(.caption2).foregroundStyle(.secondary)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.scrollIndicators(.visible).frame(maxHeight: max(maximumHeight - 44, 160), alignment: .top)
        }.padding(.horizontal, 14).padding(.vertical, 12).frame(width: panelWidth, alignment: .topLeading).frame(
            maxHeight: maximumHeight, alignment: .topLeading
        ).background(
            PlayerPerformanceOverlayFormatting.panelBackground,
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        ).overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(
                PlayerPerformanceOverlayFormatting.panelStroke, lineWidth: 0.7)
        }.shadow(color: .black.opacity(0.22), radius: 18, y: 8).onChange(of: diagnosticsStore.metricsID) { _, id in
            sessionObserver.updateContext(metricsID: id)
        }
    }
    private var headerRow: some View {
        HStack(spacing: 6) {
            Image(systemName: "waveform.path.ecg.rectangle").font(.caption2.weight(.bold))
            Text("播放性能").font(.caption.weight(.semibold))
            Spacer(minLength: 8)
            Text(PlayerPerformanceOverlayFormatting.shortMetricsID(diagnosticsStore.metricsID)).font(
                .caption2.monospaced()
            ).foregroundStyle(.secondary)
            Button {
                UIPasteboard.general.string = PlayerPerformanceOverlayDiagnosticsCopyTextFormatter.text(
                    metricsID: diagnosticsStore.metricsID, session: session, diagnosticsStore: diagnosticsStore,
                    playerViewModel: playerViewModel, experimentSnapshot: experimentSnapshot)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                AccessibilityNotification.Announcement("已复制诊断日志").post()
                didCopy = true
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(2))
                    didCopy = false
                }
            } label: {
                Image(systemName: didCopy ? "checkmark.circle.fill" : "doc.on.doc")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(didCopy ? .green : .secondary)
                    .frame(
                        minWidth: PlayerPerformanceOverlayHitTargetPolicy.copyButtonMinTouchSide,
                        minHeight: PlayerPerformanceOverlayHitTargetPolicy.copyButtonMinTouchSide
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.vertical, -10)
            .padding(.trailing, -10)
            .accessibilityLabel(didCopy ? "已复制诊断日志" : "复制诊断日志")
        }
    }
    @ViewBuilder private var liveDiagnosticsSection: some View {
        if let playerViewModel {
            PlayerPerformanceOverlayObservedLiveDiagnosticsSection(
                diagnosticsStore: diagnosticsStore, playerViewModel: playerViewModel)
        } else {
            liveDiagnosticsCardView(
                rows: buildLiveDiagnosticRows(diagnosticsStore: diagnosticsStore, playerViewModel: nil),
                isFailure: diagnosticsStore.playbackFallbackMessage?.isEmpty == false)
        }
    }
    private var experimentSection: some View {
        let snap = experimentSnapshot
        let rows: [(String, String)] = [
            ("状态", snap.isBareSurfaceTransitionActive ? "旋转中，叠层冻结" : "运行中"), ("内容外壳", "窄观察"),
            ("视频画面", snap.directUIKitSurfaceEnabled ? "UIKit 直连" : "SwiftUI 桥接"),
            ("播放叠层", snap.narrowPlayerOverlayObservationEnabled ? "窄刷新" : "兼容刷新"),
            ("叠层保留", snap.narrowPlayerOverlayObservationEnabled ? "稳定叠层" : "按播放器重建"),
            ("播放器替换", snap.narrowPlayerOverlayObservationEnabled ? "原位重绑 \(snap.playerRebindCount) 次" : "兼容重建"),
            ("进度刷新", "叶子控件"), ("旋转策略", "视频层优先"), ("旋转次数", "\(snap.rotationTransitionCount)"),
            (
                "最近冻结",
                PlayerPerformanceOverlayFormatting.positiveMillisecondsText(snap.lastBareSurfaceDurationMilliseconds)
            ),
            (
                "累计冻结",
                PlayerPerformanceOverlayFormatting.positiveMillisecondsText(snap.totalBareSurfaceDurationMilliseconds)
            ), ("叠层发布", "\(snap.overlayPublishCount)"), ("播放状态", "\(snap.playerStatePublishCount)"),
            ("设置状态", "\(snap.settingsStatePublishCount)"), ("旋转暂存", "\(snap.overlayDeferredCount)"),
            ("恢复合并", "\(snap.overlayFlushCount)"), ("最近事件", snap.lastEvent),
        ]
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "rectangle.on.rectangle.angled").font(.caption2.weight(.semibold)).foregroundStyle(
                    .secondary)
                Text("刷新优化").font(.caption2.weight(.semibold))
                Spacer(minLength: 0)
            }
            ForEach(rows, id: \.0) { title, value in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(title).foregroundStyle(.secondary).frame(width: 58, alignment: .leading)
                    Text(value).foregroundStyle(.primary).lineLimit(nil).fixedSize(horizontal: false, vertical: true)
                }.font(.caption2.monospacedDigit())
            }
        }.frame(maxWidth: .infinity, alignment: .leading).performanceSectionCard(
            cornerRadius: 10, horizontal: 8, vertical: 8, stroke: Color(uiColor: .separator).opacity(0.55))
    }
    private func metricsGrid(_ session: PlayerPerformanceSession) -> some View {
        let cells: [(String, Int?)] = [
            ("总首帧", session.firstFrameTotalMilliseconds), ("播放器", session.firstFramePlayerMilliseconds),
            ("Detail", session.detailLoadMilliseconds), ("取流", session.playURLMilliseconds),
            ("Prepare", session.prepareMilliseconds), ("续播", session.resumeApplyMilliseconds),
            ("续验", session.lastResumeRecoveryMilliseconds),
        ]
        return LazyVGrid(
            columns: [GridItem(.fixed(74), spacing: 8), GridItem(.fixed(74), spacing: 8)], alignment: .leading,
            spacing: 6
        ) {
            ForEach(cells, id: \.0) { title, ms in
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.caption2).foregroundStyle(.secondary)
                    Text(PlayerPerformanceOverlayFormatting.millisecondsText(ms)).font(
                        .caption2.monospacedDigit().weight(.semibold)
                    ).foregroundStyle(PlayerPerformanceOverlayFormatting.metricColor(ms))
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
    private func samplesSection(_ samples: [PlayerStartupPerformanceSample]) -> some View {
        let comparable = PlayerPerformanceOverlayFormatting.comparableStartupSamples(from: samples)
        let stable = PlayerPerformanceOverlayFormatting.stableStartupSamples(from: samples)
        let summaries = PlayerPerformanceOverlayFormatting.startupSampleSummaries(from: stable)
        let ignoredCount = max(samples.count - comparable.count, 0)
        let coldCount = max(comparable.count - stable.count, 0)
        let noteText: String? = PlayerPerformanceOverlayFormatting.startupSampleFilterText(for: samples).map { filter in
            var parts = [filter]
            if coldCount > 0 { parts.append("统计已排除 \(coldCount) 条冷启动样本") }
            if ignoredCount > 0 { parts.append("另忽略 \(ignoredCount) 条不同清晰度/编码样本") }
            if coldCount == 0 && ignoredCount == 0 { parts.append("样本一致") }
            return parts.joined(separator: " · ")
        }
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Label("稳定 \(stable.count)/\(comparable.count) 次首帧", systemImage: "clock.arrow.circlepath").font(
                    .caption2.weight(.semibold)
                ).foregroundStyle(.secondary)
                Spacer(minLength: 4)
                if let latest = samples.last?.firstFramePlayerMilliseconds {
                    Text("last \(PlayerPerformanceOverlayFormatting.millisecondsText(latest))").font(
                        .caption2.monospacedDigit().weight(.semibold)
                    ).foregroundStyle(PlayerPerformanceOverlayFormatting.metricColor(latest))
                }
            }
            if summaries.isEmpty {
                Text("反复进入同一个视频后会自动累计样本").font(.caption2).foregroundStyle(.secondary)
            } else {
                LazyVGrid(
                    columns: [
                        GridItem(.flexible(minimum: 48), spacing: 6), GridItem(.fixed(44), spacing: 6),
                        GridItem(.fixed(44), spacing: 6), GridItem(.fixed(44), spacing: 6),
                    ], alignment: .leading, spacing: 4
                ) {
                    ForEach(["项", "min", "avg", "max"], id: \.self) { hdr in
                        Text(hdr).font(.system(size: 9, weight: .semibold, design: .rounded)).foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                    ForEach(summaries) { summary in
                        Text(summary.title).font(.system(size: 10, weight: .medium, design: .rounded)).foregroundStyle(
                            .secondary
                        ).lineLimit(1).minimumScaleFactor(0.7)
                        sampleValue(summary.minimumMilliseconds)
                        sampleValue(summary.averageMilliseconds)
                        sampleValue(summary.maximumMilliseconds)
                    }
                }
                if let noteText {
                    Text(noteText).font(.system(size: 9, weight: .medium, design: .rounded)).foregroundStyle(.secondary)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
            }
        }.performanceSectionCard()
    }
    private func sampleValue(_ ms: Int) -> some View {
        Text(PlayerPerformanceOverlayFormatting.millisecondsText(ms)).font(
            .system(size: 10, weight: .semibold, design: .monospaced)
        ).foregroundStyle(PlayerPerformanceOverlayFormatting.metricColor(ms)).lineLimit(1).minimumScaleFactor(0.65)
    }
    @ViewBuilder private func startupWaterfallSection(_ session: PlayerPerformanceSession) -> some View {
        let stages = PlayerPerformanceOverlayFormatting.startupWaterfallStages(for: session)
        if !stages.isEmpty {
            let maxMS = max(stages.map(\.milliseconds).max() ?? 1, 1)
            VStack(alignment: .leading, spacing: 4) {
                Text("First frame").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(stages) { stage in
                    HStack(spacing: 5) {
                        Text(stage.title).font(.system(size: 10, weight: .medium, design: .rounded)).foregroundStyle(
                            .secondary
                        ).lineLimit(1).frame(width: 48, alignment: .leading)
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.secondary.opacity(0.13)).frame(width: 70, height: 5)
                            Capsule().fill(
                                PlayerPerformanceOverlayFormatting.metricColor(stage.milliseconds).opacity(0.88)
                            ).frame(
                                width: PlayerPerformanceOverlayFormatting.startupWaterfallBarWidth(
                                    milliseconds: stage.milliseconds, maxMilliseconds: maxMS), height: 5)
                        }
                        Spacer(minLength: 2)
                        Text(PlayerPerformanceOverlayFormatting.millisecondsText(stage.milliseconds)).font(
                            .system(size: 10, weight: .semibold, design: .monospaced)
                        ).foregroundStyle(PlayerPerformanceOverlayFormatting.metricColor(stage.milliseconds)).lineLimit(
                            1
                        ).frame(width: 43, alignment: .trailing)
                    }
                }
            }.performanceSectionCard()
        }
    }
    private func diagnosticsSection(_ session: PlayerPerformanceSession) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let detailSource = session.detailSourceMessage { diagLabel(detailSource, "doc.text.magnifyingglass") }
            if let playerViewModel {
                PlayerPerformanceOverlayEngineDiagnosticsText(diagnosticsStore: playerViewModel.diagnosticsStore)
            }
            if let decodeLog = session.decodeLogMessage {
                diagLabel(
                    decodeLog, "cpu", color: decodeLog.localizedCaseInsensitiveContains("success") ? .green : .orange,
                    monospaced: true)
            }
            if let cdnHost = session.cdnHostMessage { diagLabel(cdnHost, "network") }
            if let msg = session.networkMessage { diagText(msg) }
            if let msg = session.hlsStartupMessage { diagText(msg) }
            if let msg = session.accessLogMessage {
                diagText(msg, color: (session.accessLogStallCount ?? 0) > 0 ? .orange : .secondary)
            }
            if let msg = session.mediaCacheMessage { diagText(msg) }
            if let msg = session.manifestStageMessage { diagText(msg) }
            if let msg = session.resumeDecisionMessage { diagLabel(msg, "clock.arrow.circlepath", monospaced: true) }
            if let msg = session.resumeRecoveryMessage {
                diagLabel(
                    msg, "checkmark.circle", color: session.resumeRecoverySlowCount > 0 ? .orange : .secondary,
                    monospaced: true)
            }
            if let msg = session.manualResumeRecoveryMessage { diagLabel(msg, "play.circle", monospaced: true) }
            if let msg = session.seekMessage { diagLabel(msg, "forward.frame", monospaced: true) }
            if let msg = session.seekRecoveryMessage {
                diagLabel(
                    msg, "speedometer", color: session.seekRecoverySlowCount > 0 ? .orange : .secondary,
                    monospaced: true)
            }
            if let msg = session.speedBoostMessage {
                diagLabel(
                    msg, "forward.fill", color: session.speedBoostInterruptionCount > 0 ? .orange : .secondary,
                    monospaced: true)
            }
            if let breakdown = session.startupBreakdownMessage { startupBreakdownSection(breakdown) }
            if let prepareMsg = session.prepareStageMessage { prepareStagesSection(prepareMsg) }
            if let gapMsg = session.startupGapMessage {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Startup gaps").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    diagText(gapMsg)
                }.performanceSectionCard()
            }
        }.font(.caption2)
    }
    private func diagText(_ text: String, color: Color = .secondary) -> some View {
        Text(text).font(.caption2.monospacedDigit()).foregroundStyle(color).lineLimit(nil).fixedSize(
            horizontal: false, vertical: true)
    }
    private func diagLabel(_ text: String, _ icon: String, color: Color = .secondary, monospaced: Bool = false)
        -> some View
    {
        Label(text, systemImage: icon).font(monospaced ? .caption2.monospacedDigit() : .caption2).foregroundStyle(color)
            .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
    }
    private func startupBreakdownSection(_ message: String) -> some View {
        let metrics = PlayerPerformanceOverlayFormatting.startupBreakdownMetrics(from: message)
        return VStack(alignment: .leading, spacing: 5) {
            Label("Startup breakdown", systemImage: "chart.bar.xaxis").font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            if metrics.isEmpty {
                Text(message).font(.system(size: 10, weight: .regular, design: .monospaced)).foregroundStyle(.secondary)
                    .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
            } else {
                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)],
                    alignment: .leading, spacing: 4
                ) {
                    ForEach(metrics, id: \.name) { m in
                        stageMetricRow(
                            name: m.name, value: m.value,
                            ms: PlayerPerformanceOverlayFormatting.millisecondsValue(from: m.value), nameScale: 0.7,
                            valScale: 0.65)
                    }
                }
            }
        }.performanceSectionCard()
    }
    private func prepareStagesSection(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Prepare stages").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], alignment: .leading,
                spacing: 4
            ) {
                ForEach(PlayerPerformanceOverlayFormatting.prepareStageMetrics(from: message), id: \.name) { s in
                    stageMetricRow(name: s.name, value: s.value, ms: s.milliseconds, nameScale: 0.75, valScale: 0.75)
                }
            }
        }.performanceSectionCard()
    }
    private func stageMetricRow(name: String, value: String, ms: Int?, nameScale: CGFloat, valScale: CGFloat)
        -> some View
    {
        HStack(spacing: 3) {
            Text(name).font(.system(size: 10, weight: .medium, design: .rounded)).foregroundStyle(.secondary).lineLimit(
                1
            ).minimumScaleFactor(nameScale)
            Spacer(minLength: 2)
            Text(value).font(.system(size: 10, weight: .semibold, design: .monospaced)).foregroundStyle(
                PlayerPerformanceOverlayFormatting.metricColor(ms)
            ).lineLimit(1).minimumScaleFactor(valScale)
        }
    }
    private func countersRow(_ session: PlayerPerformanceSession) -> some View {
        HStack(spacing: 8) {
            Text("缓冲 \(session.bufferCount)")
            if session.resumeRecoveryCount > 0 { Text("续验 \(session.resumeRecoveryCount)") }
            Text("Seek \(session.seekCount)")
            if session.seekRecoveryCount > 0 { Text("恢复 \(session.seekRecoveryCount)") }
            if session.playbackRecoveryCount > 0 { Text("播恢 \(session.playbackRecoveryCount)") }
            if session.speedBoostCount > 0 { Text("倍速 \(session.speedBoostCount)") }
            if session.speedBoostInterruptionCount > 0 { Text("中断 \(session.speedBoostInterruptionCount)") }
            if let quality = session.selectedQualityMessage { Text(quality).lineLimit(1) }
        }.font(.caption2).foregroundStyle(PlayerPerformanceOverlayFormatting.counterColor(for: session))
    }
    private func terminalSection(_ session: PlayerPerformanceSession) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let msg = session.qualitySupplementMessage { diagText(msg, color: .orange) }
            if let failure = session.failureMessage {
                Text(failure).font(.caption2).foregroundStyle(.red).lineLimit(nil).fixedSize(
                    horizontal: false, vertical: true)
            }
        }
    }
}
