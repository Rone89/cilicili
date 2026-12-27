import Foundation
import OSLog
import QuartzCore
import os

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
