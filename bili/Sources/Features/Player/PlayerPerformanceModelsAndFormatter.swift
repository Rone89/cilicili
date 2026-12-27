import Foundation
import SwiftUI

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
