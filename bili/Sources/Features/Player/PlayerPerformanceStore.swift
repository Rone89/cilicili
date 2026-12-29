import Combine
import Foundation
import OSLog
import UIKit
import os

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
    nonisolated static let sessionsFileURL: URL = URL.cachesDirectory
        .appending(path: "PlayerPerformance", directoryHint: .isDirectory)
        .appending(path: "sessions-v2.json")
    nonisolated static func persistSynchronously(_ sessions: [PlayerPerformanceSession], forKey legacyDefaultsKey: String) {
        let url = sessionsFileURL
        if sessions.isEmpty {
            try? FileManager.default.removeItem(at: url)
            UserDefaults.standard.removeObject(forKey: legacyDefaultsKey)
            return
        }
        if let data = try? JSONEncoder.bili.encode(sessions) {
            try? FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: [.atomic])
            if UserDefaults.standard.object(forKey: legacyDefaultsKey) != nil {
                UserDefaults.standard.removeObject(forKey: legacyDefaultsKey)
            }
        }
    }
    func persist(_ sessions: [PlayerPerformanceSession], forKey legacyDefaultsKey: String) {
        Self.persistSynchronously(sessions, forKey: legacyDefaultsKey)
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
    private var activeUIObserverCount = 0
    var hasPendingPersistenceForTesting: Bool { hasPendingPersistence }
    private var performanceCopyLogTasks: [String: Task<Void, Never>] = [:]
    private var lastPerformanceCopyLogSignatures: [String: String] = [:]
    private init() { loadPersistedSessions() }
    func beginLiveUIObservation() { activeUIObserverCount += 1 }
    func endLiveUIObservation() { activeUIObserverCount = max(0, activeUIObserverCount - 1) }
    func record(_ kind: PlayerPerformanceEvent.Kind, metricsID: String, title: String? = nil, message: String? = nil) {
        if activeUIObserverCount > 0 { objectWillChange.send() }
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
        try? FileManager.default.removeItem(at: PlayerPerformanceSessionPersistenceWriter.sessionsFileURL)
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
        let fileURL = PlayerPerformanceSessionPersistenceWriter.sessionsFileURL
        guard Self.shouldAcceptPersistedSessions(
            persistedBuildVersion: persistedBuild, currentBuildVersion: currentBuild)
        else {
            try? FileManager.default.removeItem(at: fileURL)
            UserDefaults.standard.removeObject(forKey: Self.persistedSessionsKey)
            if let currentBuild, !currentBuild.isEmpty {
                UserDefaults.standard.set(currentBuild, forKey: Self.persistedSessionsBuildKey)
            }
            return
        }
        let rawData: Data? =
            (try? Data(contentsOf: fileURL, options: .mappedIfSafe))
            ?? UserDefaults.standard.data(forKey: Self.persistedSessionsKey)
        guard let data = rawData,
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
