import CryptoKit
import Foundation
import QuartzCore
import os

#if DEBUG
    import OSLog
#endif

private nonisolated let recoveryTraceMaximumEventCount = 160

private nonisolated func recoveryTraceSHA256Hex(_ value: String) -> String {
    BiliFastHexEncoder.sha256LowercaseHex(value)
}

private nonisolated func recoveryTraceSanitizedKey(_ key: String) -> String {
    let safe = key.trimmingCharacters(in: .whitespacesAndNewlines).map { ch in
        ch.isLetter || ch.isNumber || ch == "_" || ch == "-" || ch == "." ? String(ch) : "_"
    }.joined()
    let prefix = String(safe.prefix(64))
    return prefix.isEmpty ? "-" : prefix
}

private nonisolated func recoveryTraceSanitizedValue(_ value: String, key: String) -> String {
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return "-" }
    let loweredKey = key.lowercased()
    let loweredValue = trimmed.lowercased()
    let sensitiveKeys = ["url", "cookie", "token", "authorization", "referer", "secret", "password", "resourceid"]
    if loweredKey == "resource" || sensitiveKeys.contains(where: { loweredKey.contains($0) })
        || loweredValue.contains("http://") || loweredValue.contains("https://") {
        return "sha256:\(recoveryTraceSHA256Hex(trimmed))"
    }
    let flattened = String(
        trimmed.map { $0.isWhitespace || $0 == "=" || $0 == "|" ? "_" : String($0) }.joined().prefix(256))
    return flattened.isEmpty ? "-" : flattened
}

private nonisolated func recoveryTraceSanitizedFields(_ fields: [String: String]) -> [String: String] {
    var result: [String: String] = [:]
    for key in fields.keys.sorted() {
        let safeKey = recoveryTraceSanitizedKey(key)
        result[safeKey] = recoveryTraceSanitizedValue(fields[key] ?? "", key: safeKey)
    }
    return result
}

private nonisolated func recoveryTraceDouble(_ value: String?) -> Double? {
    guard let value, value != "-", let number = Double(value), number.isFinite else { return nil }
    return number
}

private nonisolated func recoveryTraceBoolean(_ value: String?) -> String? {
    guard let value else { return nil }
    switch value.lowercased() {
    case "true", "yes", "1": return "true"
    case "false", "no", "0": return "false"
    case "unknown", "-": return "unknown"
    default: return nil
    }
}

private nonisolated func recoveryTraceDuration(_ seconds: Double?) -> String {
    guard let seconds, seconds.isFinite, seconds >= 0 else { return "-" }
    return String(format: "%.1fms", locale: Locale(identifier: "en_US_POSIX"), seconds * 1_000)
}

private nonisolated func recoveryTraceTime(_ seconds: Double) -> String {
    seconds.isFinite ? String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), seconds) : "-"
}

private nonisolated func recoveryTraceNormalized(_ value: String?) -> String? {
    guard let value else { return nil }
    let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        .replacingOccurrences(of: "_", with: "").replacingOccurrences(of: "-", with: "")
    return normalized.isEmpty || normalized == "-" ? nil : normalized
}

nonisolated enum RecoveryTraceDiagnostics {
    struct LoadedRange: Equatable, Sendable {
        let start, duration: Double
    }
    static func bufferCoverage(currentTime: Double, ranges: [LoadedRange]) -> (ahead: Double, covered: Bool) {
        guard currentTime.isFinite else { return (0, false) }
        var containingEnd: Double?
        for range in ranges where range.start.isFinite && range.duration.isFinite && range.duration > 0 {
            let end = range.start + range.duration
            guard end.isFinite, currentTime >= range.start, currentTime <= end else { continue }
            if containingEnd == nil || end > containingEnd! { containingEnd = end }
        }
        guard let containingEnd else { return (0, false) }
        return (max(0, containingEnd - currentTime), true)
    }
    static func rangeFailureEvent(_ error: Error) -> String {
        error is CancellationError || (error as? URLError)?.code == .cancelled ? "rangeCancelled" : "rangeFailed"
    }
    static func rangeSource(_ raw: String?) -> String {
        guard let raw else { return "unknown" }
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "cache", "diskcache", "memorycache", "mediacache": return "cache"
        case "join", "streamjoin", "pending", "joined": return "joined"
        case "network", "stream", "fetch", "miss": return "network"
        default: return "unknown"
        }
    }
    static func sameRange(warmResource: String?, warmStart: Int64?, warmLength: Int64?, playerResource: String?,
        playerStart: Int64?, playerLength: Int64?) -> Bool? {
        guard let warmResource = warmResource?.trimmedNil, let playerResource = playerResource?.trimmedNil,
            let warmStart, let warmLength, let playerStart, let playerLength, warmStart >= 0, playerStart >= 0,
            warmLength > 0, playerLength > 0
        else { return nil }
        return warmResource == playerResource && warmStart == playerStart && warmLength == playerLength
    }
    static func isRecoveryFrame(type: String, frameTime: Double, baseline: Double, target: Double?,
        seekCompleted: Bool, playCalled: Bool) -> Bool {
        guard frameTime.isFinite, baseline.isFinite, target.map(\.isFinite) ?? true else { return false }
        switch type {
        case "manualResume": return playCalled && frameTime > baseline + 0.001
        case "userSeek":
            guard seekCompleted, let target else { return false }
            return abs(frameTime - target) <= 0.75
        default: return false
        }
    }
}

nonisolated struct RecoveryVideoObservation {
    enum Origin: String, CaseIterable, Sendable { case snapshot, renderedTime, frameImage, debugPoll }
    struct Sample: Equatable, Sendable {
        let at, mediaTime: Double
        let origin: Origin
    }
    private struct Counts {
        var reads = 0, missing = 0, rejected = 0, repeated = 0
        var lastAt, lastMediaTime, maxGap: Double?
    }
    private var counts: [Origin: Counts] = [:]
    private var comparisonSample: Sample?
    private var lastAt: Double?
    private(set) var firstAvailable: Sample?
    private(set) var firstAdvancing: Sample?
    mutating func observe(frameTime: Double?, qualifies: Bool, origin: Origin, at: Double) -> String? {
        guard at.isFinite, lastAt.map({ at >= $0 }) ?? true else { return nil }
        lastAt = at
        var values = counts[origin] ?? Counts()
        values.reads += 1
        if let previousAt = values.lastAt { values.maxGap = max(values.maxGap ?? 0, at - previousAt) }
        values.lastAt = at
        defer { counts[origin] = values }
        guard let frameTime else {
            values.missing += 1
            return nil
        }
        guard qualifies, frameTime.isFinite, frameTime >= 0 else {
            values.rejected += 1
            return nil
        }
        if let previousTime = values.lastMediaTime, abs(frameTime - previousTime) <= 0.001 { values.repeated += 1 }
        values.lastMediaTime = frameTime
        let sample = Sample(at: at, mediaTime: frameTime, origin: origin)
        guard let previous = comparisonSample else {
            comparisonSample = sample
            firstAvailable = sample
            return "targetVideoAvailable"
        }
        guard firstAdvancing == nil else { return nil }
        if frameTime < previous.mediaTime - 0.001 {
            comparisonSample = sample
        } else if frameTime > previous.mediaTime + 0.001 {
            firstAdvancing = sample
            return "targetVideoAdvanceObserved"
        }
        return nil
    }
    var fields: [String: String] {
        var fields = [
            "availableAt": firstAvailable.map { String($0.at) } ?? "-",
            "availableOrigin": firstAvailable?.origin.rawValue ?? "-",
            "advancingAt": firstAdvancing.map { String($0.at) } ?? "-",
            "advancingOrigin": firstAdvancing?.origin.rawValue ?? "-",
            "observation": "videoOutputTimestampNotDisplayPresentation", ]
        for origin in Origin.allCases {
            let prefix = origin.rawValue
            guard let value = counts[origin] else {
                for suffix in ["Reads", "Missing", "Rejected", "Repeated", "MaxGapMs"] {
                    fields["\(prefix)\(suffix)"] = "-"
                }
                continue
            }
            fields["\(prefix)Reads"] = String(value.reads)
            fields["\(prefix)Missing"] = String(value.missing)
            fields["\(prefix)Rejected"] = String(value.rejected)
            fields["\(prefix)Repeated"] = String(value.repeated)
            fields["\(prefix)MaxGapMs"] = value.maxGap.map { String($0 * 1_000) } ?? "-"
        }
        return fields
    }
}

nonisolated struct RecoveryTraceRecord: Equatable, Sendable {
    struct Event: Equatable, Sendable {
        let name: String
        let at: Double
        let fields: [String: String]
        init(name: String, at: Double, fields: [String: String] = [:]) {
            self.name = recoveryTraceSanitizedKey(name)
            self.at = at
            self.fields = recoveryTraceSanitizedFields(fields)
        }
    }
    let id, type: String
    let metricsID: String?
    let startedAt: Double
    let fields: [String: String]
    private(set) var events: [Event]
    init(id: String, type: String, metricsID: String?, startedAt: Double, fields: [String: String] = [:],
        events: [Event] = []) {
        self.id = recoveryTraceSanitizedValue(id, key: "id")
        self.type = recoveryTraceSanitizedValue(type, key: "type")
        self.metricsID = metricsID.map { recoveryTraceSanitizedValue($0, key: "metricsID") }
        self.startedAt = startedAt
        self.fields = recoveryTraceSanitizedFields(fields)
        self.events = Array(events.filter { $0.at.isFinite }.suffix(recoveryTraceMaximumEventCount))
    }
    mutating func record(name: String, at: Double, fields: [String: String] = [:]) {
        guard at.isFinite else { return }
        let event = Event(name: name, at: at, fields: fields)
        if ["waiting", "waitingReason", "playing"].contains(event.name), let last = events.last,
            last.name == event.name, last.fields == event.fields
        { return }
        events.append(event)
        events.sort { $0.at < $1.at }
        if events.count > recoveryTraceMaximumEventCount {
            events.removeSubrange(1...events.count - recoveryTraceMaximumEventCount)
        }
    }
    var summary: String {
        let resumeEvent = firstEvent(named: ["resumeRequested", "resumeStart", "start"])
        let seekRequested = firstEvent(named: ["seekRequested", "seekStart"])
        let seekAligned = firstEvent(named: ["seekAligned"])
        let seekCall = firstEvent(named: ["seekCall"])
        let seekCompletion = firstEvent(named: ["seekCompletion"], after: seekCall?.at)
        let recoverSurfaceStart = firstEvent(named: ["recoverSurfaceStart"])
        let recoverSurfaceComplete = firstEvent(named: ["recoverSurfaceComplete"], after: recoverSurfaceStart?.at)
        let playCalled = firstEvent(named: ["playCalled"], after: resumeEvent?.at)
        let playing = firstEvent(named: ["playing"], after: playCalled?.at)
        let firstNewFrame = firstEvent(named: ["firstNewFrame"], after: resumeEvent?.at)
        let firstTargetFrame = firstEvent(named: ["firstTargetFrame"], after: seekRequested?.at)
        let firstFrame = type == "userSeek" ? (firstTargetFrame ?? firstNewFrame) : (firstNewFrame ?? firstTargetFrame)
        let uiReveal = firstEvent(named: ["uiReveal"], after: seekRequested?.at)
        let videoObservation = events.last { $0.name == "videoObservationSummary" }?.fields
        let revealTiming = events.last { $0.name == "uiRevealTiming" }?.fields
        let videoAvailableAt = recoveryTraceDouble(videoObservation?["availableAt"])
        let videoAdvancingAt = recoveryTraceDouble(videoObservation?["advancingAt"])
        let uiAdvanceConfirmation = events.first {
            $0.name == "uiRevealDecision" && $0.fields["hasAdvancingRenderedFrames"] == "true"
        }
        let resumeAnchor = resumeEvent?.at ?? (startedAt.isFinite ? startedAt : nil)
        let pauseDuration = resumeEvent.flatMap { event -> Double? in
            guard let pauseStartedAt = recoveryTraceDouble(event.fields["pauseStartedAt"]), pauseStartedAt.isFinite,
                event.at >= pauseStartedAt
            else { return nil }
            return event.at - pauseStartedAt
        }
        let seekCallToCompletion =
            seekCompletion.flatMap {
                recoveryTraceBoolean($0.fields["finished"]) == "true" ? duration(from: seekCall?.at, to: $0.at) : nil
            }
        let videoRange = targetRangeMetric(track: "video")
        let audioRange = targetRangeMetric(track: "audio")
        let audioConfigDurations = orderedAudioActivationDurations()
        let lastRevealDecision = events.last { $0.name == "uiRevealDecision" }?.fields
        let hasRevealDecision = lastRevealDecision != nil
        let hasTimeoutFallback = events.contains {
            $0.name == "uiRevealDecision" && $0.fields["decision"] == "timeoutFallback"
        }
        let terminal =
            events.reversed().first {
                ["cancel", "cancelled", "canceled", "superseded", "sessionEnded"].contains($0.name)
            }?.name ?? "-"
        let eventTimes = events.map { "\($0.name)@\(recoveryTraceTime($0.at))" }.joined(separator: ",")
        var parts = [
            "[RecoveryTraceSummary]", "type=\(type)", "id=\(id)", "metricsID=\(metricsID ?? "-")",
            "fields=\(summaryFields(fields))", "pauseDuration=\(recoveryTraceDuration(pauseDuration))",
            "audioActivationPlay=\(recoveryTraceDuration(audioActivationDuration(phase: "play")))",
            "audioActivationRecoverSurface=\(recoveryTraceDuration(audioActivationDuration(phase: "recoverSurface")))",
            "audioActivationOther=\(recoveryTraceDuration(audioActivationDuration(phase: "other")))",
            "audioConfig1=\(recoveryTraceDuration(audioConfigDurations.count > 0 ? audioConfigDurations[0] : nil))",
            "audioConfig2=\(recoveryTraceDuration(audioConfigDurations.count > 1 ? audioConfigDurations[1] : nil))",
            "resumeToPlayCalled=\(recoveryTraceDuration(duration(from: resumeAnchor, to: playCalled?.at)))",
            "playCalledToPlaying=\(recoveryTraceDuration(duration(from: playCalled?.at, to: playing?.at)))",
            "playCalledToFirstFrame=\(recoveryTraceDuration(duration(from: playCalled?.at, to: firstFrame?.at)))",
            "resumeToFirstFrame=\(recoveryTraceDuration(duration(from: resumeAnchor, to: firstFrame?.at)))",
            "seekCallToCompletion=\(recoveryTraceDuration(seekCallToCompletion))",
            "recoverSurfaceMs=\(recoveryTraceDuration(duration(from: recoverSurfaceStart?.at, to: recoverSurfaceComplete?.at)))",
            "seekRequestedToFirstTargetFrame=\(recoveryTraceDuration(duration(from: seekRequested?.at, to: firstTargetFrame?.at)))",
            "firstTargetFrameToUIReveal=\(recoveryTraceDuration(duration(from: firstTargetFrame?.at, to: uiReveal?.at)))",
            "seekRequestedToUIReveal=\(recoveryTraceDuration(duration(from: seekRequested?.at, to: uiReveal?.at)))",
            "targetVideoAvailableToAdvance=\(recoveryTraceDuration(duration(from: videoAvailableAt, to: videoAdvancingAt)))",
            "playToVideoAdvanceObserved=\(recoveryTraceDuration(duration(from: playCalled?.at, to: videoAdvancingAt)))",
            "playingToVideoAdvanceObserved=\(recoveryTraceDuration(duration(from: playing?.at, to: videoAdvancingAt)))",
            "videoAdvanceToUIConfirmation=\(recoveryTraceDuration(duration(from: videoAdvancingAt, to: uiAdvanceConfirmation?.at)))",
            "videoAdvanceToUIReveal=\(recoveryTraceDuration(duration(from: videoAdvancingAt, to: uiReveal?.at)))",
            "videoAvailableOrigin=\(videoObservation?["availableOrigin"] ?? "-")",
            "videoAdvancingOrigin=\(videoObservation?["advancingOrigin"] ?? "-")",
            "targetVideoRangeSource=\(videoRange.source)", "targetVideoRangeTTFB=\(videoRange.ttfb)",
            "targetAudioRangeSource=\(audioRange.source)", "targetAudioRangeTTFB=\(audioRange.ttfb)",
            "seekWarmSource=\(seekWarmSource())", "warmAndPlayerSameRange=\(warmAndPlayerSameRange())",
            "oldRangeStillActive=\(oldRangeStillActiveValue())", "waitingReason=\(waitingReasonValue())",
            "uiRevealLastDecision=\(lastRevealDecision?["decision"] ?? "-")",
            "uiRevealLastReason=\(lastRevealDecision?["reason"] ?? "-")",
            "uiRevealResetCount=\(lastRevealDecision?["resetCount"] ?? "-")",
            "uiRevealTimeoutFallback=\(hasRevealDecision ? String(hasTimeoutFallback) : "-")",
            "terminal=\(terminal)", "events=\(eventTimes.isEmpty ? "-" : eventTimes)",
            "pauseStartedAt=\(resumeEvent?.fields["pauseStartedAt"] ?? "-")",
            "currentTime=\(resumeEvent?.fields["currentTime"] ?? "-")",
            "bufferAheadAtResume=\(resumeEvent?.fields["bufferAheadAtResume"] ?? "-")",
            "bufferCoveredAtResume=\(resumeEvent?.fields["bufferCoveredAtResume"] ?? "-")",
            "rawTarget=\(seekRequested?.fields["rawTarget"] ?? "-")",
            "wasPlayingBeforeSeek=\(seekRequested?.fields["wasPlayingBeforeSeek"] ?? "-")",
            "alignedTarget=\(seekAligned?.fields["alignedTarget"] ?? "-")",
            "toleranceBefore=\(seekAligned?.fields["toleranceBefore"] ?? "-")",
            "toleranceAfter=\(seekAligned?.fields["toleranceAfter"] ?? "-")", ]
        for prefix in ["snapshotCopy", "renderedTimeCopy", "frameImageCopy", "debugPollCopy", "frameImageConvert",
            "blackFrameCheck", "surfaceSnapshot"] {
            for suffix in ["Count", "TotalMs", "MeanMs", "MaxMs"] {
                let key = prefix + suffix
                parts.append("\(key)=\(videoObservation?[key] ?? "-")")
            }
        }
        for key in [
            "uiEvaluationCount", "uiEvaluationTotalMs", "uiEvaluationMeanMs", "uiEvaluationMaxMs",
            "uiEvaluationMaxGapMs", "settleDeadlineOvershootMs",
        ] { parts.append("\(key)=\(revealTiming?[key] ?? "-")") }
        parts.append(
            "settleDeadlineToUIReveal=\(recoveryTraceDuration(duration(from: recoveryTraceDouble(revealTiming?["settleDeadlineAt"]), to: uiReveal?.at)))"
        )
        parts.append("uiRevealObservation=\(uiReveal?.fields["observation"] ?? "-")")
        return parts.joined(separator: " ")
    }
    private func summaryFields(_ values: [String: String]) -> String {
        values.isEmpty ? "-" : values.keys.sorted().compactMap { k in values[k].map { "\(k)=\($0)" } }.joined(separator: ",")
    }
    private func firstEvent(named names: [String], after: Double? = nil) -> Event? {
        events.first { names.contains($0.name) && (after == nil || $0.at >= after!) }
    }
    private func duration(from start: Double?, to end: Double?) -> Double? {
        guard let start, let end, start.isFinite, end.isFinite, end >= start else { return nil }
        return end - start
    }
    private func normalizedPhase(_ value: String?) -> String? {
        switch recoveryTraceNormalized(value) {
        case "play": "play"
        case "recoversurface": "recoverSurface"
        case "other": "other"
        default: nil
        }
    }
    private func audioActivationDuration(phase: String) -> Double? {
        let starts = events.filter {
            $0.name == "audioSessionActivationStart" && normalizedPhase($0.fields["phase"]) == phase
        }
        let completes = events.filter {
            $0.name == "audioSessionActivationComplete" && normalizedPhase($0.fields["phase"]) == phase
        }
        var idx = 0
        for start in starts {
            while idx < completes.count, completes[idx].at < start.at { idx += 1 }
            guard idx < completes.count else { continue }
            if let result = duration(from: start.at, to: completes[idx].at) { return result }
            idx += 1
        }
        return nil
    }
    private func orderedAudioActivationDurations() -> [Double] {
        let starts = events.filter { $0.name == "audioSessionActivationStart" }
        let completes = events.filter { $0.name == "audioSessionActivationComplete" }
        var used: Set<Int> = []
        var durations: [Double] = []
        for start in starts {
            guard let phase = normalizedPhase(start.fields["phase"]),
                let idx = completes.indices.first(where: {
                    !used.contains($0) && completes[$0].at >= start.at
                        && normalizedPhase(completes[$0].fields["phase"]) == phase
                })
            else { continue }
            used.insert(idx)
            if let result = duration(from: start.at, to: completes[idx].at) { durations.append(result) }
        }
        return durations
    }
    private func rangeRequest(for event: Event) -> Event? {
        guard let requestID = event.fields["requestID"], requestID != "-" else { return nil }
        return events.first { $0.name == "rangeRequested" && $0.fields["requestID"] == requestID }
    }
    private func targetPlayerRangeEvents(name: String, track: String) -> [Event] {
        events.filter { event in
            guard event.name == name, recoveryTraceNormalized(event.fields["track"]) == track else { return false }
            let request = rangeRequest(for: event)
            let origin =
                recoveryTraceNormalized(event.fields["origin"]) ?? recoveryTraceNormalized(request?.fields["origin"])
            return origin == "player" && isTargetRange(event)
        }
    }
    private func targetRangeMetric(track: String) -> (source: String, ttfb: String) {
        guard let request = targetPlayerRangeEvents(name: "rangeRequested", track: track).first,
            let requestID = request.fields["requestID"]
        else { return ("-", "-") }
        let results = events.filter {
            $0.fields["requestID"] == requestID && ["rangeFirstByte", "rangeComplete", "rangeSource"].contains($0.name)
        }
        let source =
            results.lazy.map { RecoveryTraceDiagnostics.rangeSource($0.fields["source"]) }.first { $0 != "unknown" }
            ?? "unknown"
        guard source == "network",
            let firstByte = results.first(where: {
                $0.name == "rangeFirstByte" && RecoveryTraceDiagnostics.rangeSource($0.fields["source"]) == "network"
            })
        else { return (source, "-") }
        return (source, recoveryTraceDuration(duration(from: request.at, to: firstByte.at)))
    }
    private func seekWarmSource() -> String {
        for event in events where ["rangeFirstByte", "rangeComplete"].contains(event.name)
            && recoveryTraceNormalized(event.fields["origin"]) == "warm" && isTargetRange(event) {
            if let raw = event.fields["source"], raw != "-" { return RecoveryTraceDiagnostics.rangeSource(raw) }
        }
        return "-"
    }
    private func isTargetRange(_ event: Event) -> Bool {
        recoveryTraceBoolean(event.fields["target"]) == "true"
            || recoveryTraceBoolean(rangeRequest(for: event)?.fields["target"]) == "true"
    }
    private func warmAndPlayerSameRange() -> String {
        for event in events.reversed() where isTargetRange(event) && event.fields["origin"] == "player" {
            if let value = recoveryTraceBoolean(event.fields["warmAndPlayerSameRange"]) { return value }
        }
        let warm = events.filter {
            $0.name == "rangeRequested" && recoveryTraceNormalized($0.fields["origin"]) == "warm"
        }
        let player = events.filter {
            $0.name == "rangeRequested" && recoveryTraceNormalized($0.fields["origin"]) == "player" && isTargetRange($0)
        }
        guard !warm.isEmpty, !player.isEmpty else { return "-" }
        var sawUnknown = false
        for warmEvent in warm {
            for playerEvent in player where warmEvent.fields["track"] == playerEvent.fields["track"] {
                let result = RecoveryTraceDiagnostics.sameRange(
                    warmResource: warmEvent.fields["resource"], warmStart: Int64(warmEvent.fields["start"] ?? ""),
                    warmLength: Int64(warmEvent.fields["length"] ?? ""),
                    playerResource: playerEvent.fields["resource"],
                    playerStart: Int64(playerEvent.fields["start"] ?? ""),
                    playerLength: Int64(playerEvent.fields["length"] ?? ""))
                if result == true { return "true" }
                if result == nil { sawUnknown = true }
            }
        }
        return sawUnknown ? "unknown" : "false"
    }
    private func oldRangeStillActiveValue() -> String {
        if let value = recoveryTraceBoolean(fields["oldRangeStillActive"]) { return value }
        for event in events.reversed() {
            if let value = recoveryTraceBoolean(event.fields["oldRangeStillActive"])
                ?? recoveryTraceBoolean(event.fields["active"])
            { return value }
            if event.name == "oldRangeStillActive", let value = recoveryTraceBoolean(event.fields["value"]) {
                return value
            }
        }
        return "-"
    }
    private func waitingReasonValue() -> String {
        for event in events.reversed() where event.name == "waiting" || event.name == "waitingReason" {
            if let reason = event.fields["reason"], reason != "-" { return reason }
        }
        return "-"
    }
    var exportText: String {
        (events.map { recoveryTraceEventLine(id: id, type: type, event: $0) } + [summary]).joined(separator: "\n")
    }
}

private nonisolated func recoveryTraceEventLine(id: String, type: String, event: RecoveryTraceRecord.Event) -> String {
    let fieldText = event.fields.keys.sorted().compactMap { k in event.fields[k].map { "\(k)=\($0)" } }.joined(
        separator: ",")
    return
        "[RecoveryTrace] id=\(id) type=\(type) at=\(recoveryTraceTime(event.at)) event=\(event.name) fields=\(fieldText.isEmpty ? "-" : fieldText)"
}

#if DEBUG
    nonisolated final class RecoveryTraceStore: Sendable {
        static let shared = RecoveryTraceStore()
        private struct State: Sendable {
            var records: [String: RecoveryTraceRecord] = [:]
            var order: [String] = []
        }
        private let state = OSAllocatedUnfairLock(initialState: State())
        private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "bili", category: "RecoveryTrace")
        init() {}
        func start(type: String, metricsID: String?, at: Double = CACurrentMediaTime(), fields: [String: String] = [:])
            -> String {
            let id = UUID().uuidString
            var record = RecoveryTraceRecord(id: id, type: type, metricsID: metricsID, startedAt: at, fields: fields)
            let initialEventName =
                type == "manualResume" ? "resumeRequested" : (type == "userSeek" ? "seekRequested" : "start")
            record.record(name: initialEventName, at: at, fields: fields)
            let initialEventLine = record.events.last.map {
                recoveryTraceEventLine(id: record.id, type: record.type, event: $0)
            }
            let frozenRecord = record
            state.withLock { s in
                s.records[id] = frozenRecord
                s.order.append(id)
                while s.order.count > 80 { s.records[s.order.removeFirst()] = nil }
            }
            if let initialEventLine { logger.debug("\(initialEventLine, privacy: .public)") }
            return id
        }
        func event(_ id: String?, _ name: String, at: Double = CACurrentMediaTime(), fields: [String: String] = [:]) {
            guard let id else { return }
            let (eventLine, summaryLine): (String?, String?) = state.withLock { s in
                guard var record = s.records[id] else { return (nil, nil) }
                record.record(name: name, at: at, fields: fields)
                s.records[id] = record
                let line = recoveryTraceEventLine(
                    id: record.id, type: record.type, event: .init(name: name, at: at, fields: fields))
                let summary = shouldLogSummary(for: record, eventName: name) ? record.summary : nil
                return (line, summary)
            }
            if let eventLine { logger.debug("\(eventLine, privacy: .public)") }
            if let summaryLine { logger.info("\(summaryLine, privacy: .public)") }
        }
        func summary(_ id: String) -> String? { state.withLock { $0.records[id]?.summary } }
        func exportText() -> String {
            state.withLock { s in s.order.compactMap { s.records[$0]?.exportText } }.joined(separator: "\n")
        }
        private func shouldLogSummary(for record: RecoveryTraceRecord, eventName: String) -> Bool {
            (eventName == "firstNewFrame" && record.type == "manualResume")
                || ((eventName == "uiReveal" || eventName == "firstTargetFrame") && record.type == "userSeek")
                || ["cancel", "cancelled", "canceled", "superseded", "sessionEnded"].contains(eventName)
        }
    }
#endif

nonisolated final class RecoveryRangeScope: Sendable {
    #if DEBUG
        struct Identity: Hashable, Sendable {
            let resource, track: String
            let start, length: Int64
            let host: String
        }
        struct Ticket: Sendable {
            let traceID, requestID: String
            let identity: Identity
            let origin: String
            let target: Bool
            let sameWarmRange: String
        }
        private struct ActiveRequest: Sendable {
            let ticket: Ticket
            var source: String
        }
        private struct PendingEvent: Sendable {
            let traceID, name: String
            let at: Double
            let fields: [String: String]
        }
        private struct State: Sendable {
            var attachedTraceID: String?
            var attachedTargets: [Identity] = []
            var activeRequests: [String: ActiveRequest] = [:]
            var activeRequestOrder: [String] = []
            var connectionRequestIDs: [ObjectIdentifier: String] = [:]
            var connectionOrder: [ObjectIdentifier] = []
            var warmedIdentities: [Identity] = []
            var terminalRequestIDs: Set<String> = []
            var terminalRequestOrder: [String] = []
        }
        private static let maximumActiveRequestCount = 256
        private static let terminalEventNames: Set<String> = [
            "rangeComplete", "rangeFailed", "rangeCancelled", "rangeEnded"]
        private static let sourceEventNames: Set<String> = ["rangeSource", "rangeFirstByte", "rangeComplete"]
        private let state = OSAllocatedUnfairLock(initialState: State())
        init() {}
        nonisolated static func identity(url: URL, track: String, range: HTTPByteRange) -> Identity {
            Identity(resource: recoveryTraceSHA256Hex(url.absoluteString), track: track, start: range.start,
                length: range.length, host: sanitizedHost(url.host))
        }
        nonisolated func attach(traceID: String, targets: [Identity], at: Double = CACurrentMediaTime()) {
            let oldRequestCount: Int? = state.withLock { s in
                if s.attachedTraceID == traceID {
                    s.attachedTargets = targets
                    return nil
                }
                let oldCount = s.activeRequests.values.filter { $0.ticket.traceID != traceID }.count
                s.attachedTraceID = traceID
                s.attachedTargets = targets
                s.warmedIdentities.removeAll(keepingCapacity: true)
                return oldCount
            }
            guard let oldRequestCount, !traceID.isEmpty else { return }
            RecoveryTraceStore.shared.event(
                traceID, "previousSeekRangeStillActiveAtNewSeek", at: at, fields: [
                    "oldRangeStillActive": oldRequestCount > 0 ? "true" : "false",
                    "oldRequestCount": String(oldRequestCount), ])
        }
        nonisolated func detach(traceID: String?) {
            state.withLock { s in
                guard s.attachedTraceID == traceID else { return }
                s.attachedTraceID = nil
                s.attachedTargets.removeAll(keepingCapacity: true)
                s.warmedIdentities.removeAll(keepingCapacity: true)
            }
        }
        nonisolated func begin(identity: Identity, origin: String, traceID: String? = nil,
            at: Double = CACurrentMediaTime()) -> Ticket? {
            let result: (ticket: Ticket, fields: [String: String]?) = state.withLock { s in
                let selectedTraceID = traceID ?? s.attachedTraceID ?? ""
                let usesAttached = traceID == nil || traceID == s.attachedTraceID
                let isTarget = usesAttached && s.attachedTargets.contains { Self.matchesTarget(identity, target: $0) }
                let sameWarmRange = !usesAttached ? "unknown" : s.warmedIdentities.contains(identity)
                        ? "true" : (s.warmedIdentities.contains { $0.track == identity.track } ? "false" : "unknown")
                let ticket = Ticket(traceID: selectedTraceID, requestID: UUID().uuidString, identity: identity,
                    origin: origin, target: isTarget, sameWarmRange: sameWarmRange)
                s.activeRequests[ticket.requestID] = ActiveRequest(ticket: ticket, source: "unknown")
                s.activeRequestOrder.append(ticket.requestID)
                while s.activeRequestOrder.count > Self.maximumActiveRequestCount {
                    let requestID = s.activeRequestOrder.removeFirst()
                    s.activeRequests[requestID] = nil
                    removeConnections(for: requestID, from: &s)
                }
                if usesAttached, traceID != nil, !selectedTraceID.isEmpty, !s.warmedIdentities.contains(identity) {
                    s.warmedIdentities.append(identity)
                    while s.warmedIdentities.count > Self.maximumActiveRequestCount { s.warmedIdentities.removeFirst() }
                }
                let fields = fields(for: ticket, source: "unknown", warmJoinConfirmed: "unknown")
                return (ticket, selectedTraceID.isEmpty ? nil : fields)
            }
            if let fields = result.fields {
                RecoveryTraceStore.shared.event(result.ticket.traceID, "rangeRequested", at: at, fields: fields)
            }
            return result.ticket
        }
        nonisolated func ticket(for requestID: String?) -> Ticket? {
            requestID.flatMap { id in state.withLock { $0.activeRequests[id]?.ticket } }
        }
        nonisolated func associateConnection(_ connectionID: ObjectIdentifier, requestID: String?) {
            state.withLock { s in
                guard let requestID else {
                    s.connectionRequestIDs[connectionID] = nil
                    s.connectionOrder.removeAll { $0 == connectionID }
                    return
                }
                if s.connectionRequestIDs[connectionID] == nil { s.connectionOrder.append(connectionID) }
                s.connectionRequestIDs[connectionID] = requestID
                while s.connectionOrder.count > Self.maximumActiveRequestCount {
                    s.connectionRequestIDs[s.connectionOrder.removeFirst()] = nil
                }
            }
        }
        nonisolated func connectionClosed(_ connectionID: ObjectIdentifier) {
            let pendingEvent: PendingEvent? = state.withLock { s in
                guard let requestID = s.connectionRequestIDs.removeValue(forKey: connectionID) else { return nil }
                s.connectionOrder.removeAll { $0 == connectionID }
                guard let activeRequest = s.activeRequests[requestID], !activeRequest.ticket.traceID.isEmpty else {
                    return nil
                }
                return PendingEvent(traceID: activeRequest.ticket.traceID, name: "localConnectionClosed",
                    at: CACurrentMediaTime(), fields: fields(for: activeRequest.ticket, source: "local"))
            }
            if let pendingEvent {
                RecoveryTraceStore.shared.event(
                    pendingEvent.traceID, pendingEvent.name, at: pendingEvent.at, fields: pendingEvent.fields)
            }
        }
        nonisolated func event(_ ticket: Ticket?, _ name: String, source: String? = nil, bytes: Int? = nil,
            host: String? = nil, at: Double = CACurrentMediaTime()) {
            guard let ticket else { return }
            let pendingEvents: [PendingEvent] = state.withLock { s in
                let isTerminal = Self.terminalEventNames.contains(name)
                guard !isTerminal || !s.terminalRequestIDs.contains(ticket.requestID) else { return [] }
                var effectiveSource = source
                if var activeRequest = s.activeRequests[ticket.requestID] {
                    if effectiveSource == nil, Self.sourceEventNames.contains(name) || isTerminal {
                        effectiveSource = activeRequest.source
                    }
                    if Self.sourceEventNames.contains(name), let source {
                        activeRequest.source = source
                        effectiveSource = source
                    }
                    s.activeRequests[ticket.requestID] = activeRequest
                } else if Self.sourceEventNames.contains(name) || isTerminal {
                    effectiveSource = effectiveSource ?? "unknown"
                }
                if isTerminal {
                    if s.terminalRequestIDs.insert(ticket.requestID).inserted {
                        s.terminalRequestOrder.append(ticket.requestID)
                        while s.terminalRequestOrder.count > Self.maximumActiveRequestCount {
                            s.terminalRequestIDs.remove(s.terminalRequestOrder.removeFirst())
                        }
                    }
                    s.activeRequests[ticket.requestID] = nil
                    s.activeRequestOrder.removeAll { $0 == ticket.requestID }
                    removeConnections(for: ticket.requestID, from: &s)
                }
                var fields = fields(for: ticket, source: effectiveSource,
                    warmJoinConfirmed: ticket.sameWarmRange == "true" ? "unknown" : nil)
                if let effectiveSource { fields["source"] = effectiveSource }
                if let bytes { fields["bytes"] = String(bytes) }
                if let host { fields["responseHost"] = Self.sanitizedHost(host) }
                var events: [PendingEvent] = []
                if !ticket.traceID.isEmpty {
                    events.append(PendingEvent(traceID: ticket.traceID, name: name, at: at, fields: fields))
                }
                if isTerminal, let currentTraceID = s.attachedTraceID, !currentTraceID.isEmpty,
                    currentTraceID != ticket.traceID, ["rangeComplete", "rangeFailed", "rangeCancelled"].contains(name)
                {
                    let oldName = name == "rangeComplete"
                        ? "oldRangeCompleted" : (name == "rangeCancelled" ? "oldRangeCancelled" : "oldRangeFailed")
                    events.append(PendingEvent(traceID: currentTraceID, name: oldName, at: at, fields: fields))
                }
                return events
            }
            for item in pendingEvents {
                RecoveryTraceStore.shared.event(item.traceID, item.name, at: item.at, fields: item.fields)
            }
        }
        nonisolated var activeRequestCount: Int { state.withLock { $0.activeRequests.count } }
        private func removeConnections(for requestID: String, from s: inout State) {
            for (connectionID, mapped) in s.connectionRequestIDs where mapped == requestID {
                s.connectionRequestIDs[connectionID] = nil
                s.connectionOrder.removeAll { $0 == connectionID }
            }
        }
        private static func matchesTarget(_ identity: Identity, target: Identity) -> Bool {
            guard identity.resource == target.resource, identity.track == target.track, target.start <= identity.start
            else { return false }
            let offset = identity.start - target.start
            return offset >= 0 && target.length >= offset && identity.length >= 0
                && identity.length <= target.length - offset
        }
        private func fields(for ticket: Ticket, source: String? = nil, warmJoinConfirmed: String? = nil) -> [String:
            String] {
            var fields = ["target": String(ticket.target), "resource": ticket.identity.resource,
                "start": String(ticket.identity.start), "length": String(ticket.identity.length),
                "requestedHost": ticket.identity.host, "track": ticket.identity.track, "requestID": ticket.requestID,
                "origin": ticket.origin, "warmAndPlayerSameRange": ticket.sameWarmRange]
            if ticket.sameWarmRange == "true" { fields["warmJoinConfirmed"] = warmJoinConfirmed ?? "unknown" }
            if let source { fields["source"] = source }
            return fields
        }
        private static func sanitizedHost(_ host: String?) -> String {
            let result = (host ?? "").lowercased().unicodeScalars.filter {
                $0.value == 45 || $0.value == 46 || (48...57).contains($0.value) || (65...90).contains($0.value)
                    || (97...122).contains($0.value)
            }
            return result.isEmpty ? "unknown" : String(String.UnicodeScalarView(result))
        }
    #endif
}

#if DEBUG
    nonisolated struct RecoveryRangeTaskOwner: Sendable {
        let taskID, traceID, requestID, origin: String
        init(context: RecoveryRangeTaskContext?) {
            taskID = UUID().uuidString
            traceID = context?.ticket.traceID ?? "-"
            requestID = context?.ticket.requestID ?? "-"
            origin = context?.ticket.origin ?? "other"
        }
    }

    nonisolated struct RecoveryRangeTaskContext: Sendable {
        @TaskLocal static var current: RecoveryRangeTaskContext?
        let ticket: RecoveryRangeScope.Ticket
        func record(_ event: String, owner: RecoveryRangeTaskOwner? = nil, url: URL? = nil,
            range: HTTPByteRange? = nil, fields: [String: String] = [:]) {
            var details = fields
            details["requestID"] = ticket.requestID
            details["origin"] = ticket.origin
            details["track"] = ticket.identity.track
            details["target"] = String(ticket.target)
            details["taskID"] = owner?.taskID ?? "-"
            details["ownerTraceID"] = owner?.traceID ?? "-"
            details["ownerRequestID"] = owner?.requestID ?? "-"
            details["ownerOrigin"] = owner?.origin ?? "unknown"
            if let url { details["candidateHost"] = url.host ?? "-" }
            if let range {
                details["candidateRangeStart"] = String(range.start)
                details["candidateRangeLength"] = String(range.length)
            }
            if event == "rangeTaskJoined" {
                details["warmJoinConfirmed"] =
                    owner.map {
                        $0.origin == "warm" && $0.traceID == ticket.traceID
                            ? "true" : ($0.origin == "other" ? "unknown" : "false")
                    } ?? "unknown"
            }
            RecoveryTraceStore.shared.event(ticket.traceID, event, fields: details)
        }
    }
#endif

private nonisolated func playbackRecoveryTimingMilliseconds(_ value: Double?) -> String {
    guard let value, value.isFinite else { return "-" }
    return String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), value)
}

private nonisolated func playbackRecoveryTimingTimestamp(_ value: Double?) -> String {
    guard let value, value.isFinite else { return "-" }
    return String(value)
}

nonisolated struct RecoveryWorkTiming: Sendable {
    private var count = 0
    private var totalMilliseconds = 0.0
    private var maximumMilliseconds: Double?
    init() {}
    mutating func record(startedAt: Double, completedAt: Double) {
        guard startedAt.isFinite, completedAt.isFinite, completedAt >= startedAt else { return }
        let milliseconds = (completedAt - startedAt) * 1_000
        let newTotal = totalMilliseconds + milliseconds
        guard milliseconds.isFinite, newTotal.isFinite else { return }
        count += 1
        totalMilliseconds = newTotal
        maximumMilliseconds = max(maximumMilliseconds ?? milliseconds, milliseconds)
    }
    func fields(prefix: String) -> [String: String] {
        guard count > 0 else {
            return ["\(prefix)Count": "0", "\(prefix)TotalMs": "-", "\(prefix)MeanMs": "-", "\(prefix)MaxMs": "-"]
        }
        return ["\(prefix)Count": String(count),
            "\(prefix)TotalMs": playbackRecoveryTimingMilliseconds(totalMilliseconds),
            "\(prefix)MeanMs": playbackRecoveryTimingMilliseconds(totalMilliseconds / Double(count)),
            "\(prefix)MaxMs": playbackRecoveryTimingMilliseconds(maximumMilliseconds)]
    }
}

nonisolated struct RecoveryRevealTiming: Sendable {
    private var evaluationTiming = RecoveryWorkTiming()
    private var previousEvaluationStartedAt, maximumEvaluationStartGapMilliseconds, currentReadySince: Double?
    private var currentSettleDeadlineAt, settleFirstCheckAfterDeadlineAt, settleDeadlineOvershootMilliseconds: Double?
    private var settleReadyEvaluationAt: Double?
    init() {}
    mutating func recordEvaluation(startedAt: Double, completedAt: Double, readySince: Double?, settleDelay: Double,
        settled: Bool) {
        guard startedAt.isFinite, completedAt.isFinite, completedAt >= startedAt, settleDelay.isFinite,
            settleDelay >= 0, readySince.map(\.isFinite) ?? true, ((completedAt - startedAt) * 1_000).isFinite
        else { return }
        var startGapMilliseconds: Double?
        if let previousEvaluationStartedAt {
            guard startedAt >= previousEvaluationStartedAt else { return }
            let gap = (startedAt - previousEvaluationStartedAt) * 1_000
            guard gap.isFinite else { return }
            startGapMilliseconds = gap
        }
        let settleDeadlineAt: Double?
        if let readySince {
            let deadline = readySince + settleDelay
            guard deadline.isFinite else { return }
            settleDeadlineAt = deadline
        } else { settleDeadlineAt = nil }
        var overshootMilliseconds: Double?
        if let settleDeadlineAt, startedAt >= settleDeadlineAt {
            let overshoot = (startedAt - settleDeadlineAt) * 1_000
            guard overshoot.isFinite else { return }
            overshootMilliseconds = overshoot
        }
        previousEvaluationStartedAt = startedAt
        evaluationTiming.record(startedAt: startedAt, completedAt: completedAt)
        if let startGapMilliseconds {
            maximumEvaluationStartGapMilliseconds = max(
                maximumEvaluationStartGapMilliseconds ?? startGapMilliseconds, startGapMilliseconds)
        }
        guard let settleDeadlineAt, let readySince else {
            currentReadySince = nil
            currentSettleDeadlineAt = nil
            resetSettleEvidence()
            return
        }
        if currentReadySince != readySince || currentSettleDeadlineAt != settleDeadlineAt {
            currentReadySince = readySince
            currentSettleDeadlineAt = settleDeadlineAt
            resetSettleEvidence()
        }
        if settleFirstCheckAfterDeadlineAt == nil, let overshootMilliseconds {
            settleFirstCheckAfterDeadlineAt = startedAt
            settleDeadlineOvershootMilliseconds = overshootMilliseconds
        }
        if settled, settleReadyEvaluationAt == nil { settleReadyEvaluationAt = startedAt }
    }
    var fields: [String: String] {
        var fields = evaluationTiming.fields(prefix: "uiEvaluation")
        fields["uiEvaluationMaxGapMs"] = playbackRecoveryTimingMilliseconds(maximumEvaluationStartGapMilliseconds)
        fields["settleDeadlineAt"] = playbackRecoveryTimingTimestamp(currentSettleDeadlineAt)
        fields["settleFirstCheckAfterDeadlineAt"] = playbackRecoveryTimingTimestamp(settleFirstCheckAfterDeadlineAt)
        fields["settleDeadlineOvershootMs"] = playbackRecoveryTimingMilliseconds(settleDeadlineOvershootMilliseconds)
        fields["settleReadyEvaluationAt"] = playbackRecoveryTimingTimestamp(settleReadyEvaluationAt)
        return fields
    }
    private mutating func resetSettleEvidence() {
        settleFirstCheckAfterDeadlineAt = nil
        settleDeadlineOvershootMilliseconds = nil
        settleReadyEvaluationAt = nil
    }
}

nonisolated struct RecoveryRevealDiagnosticState: Sendable {
    private var lastDecision, lastReason: String?
    private var lastAt: Double?
    private var checkCount = 0, resetCount = 0
    init() {}
    mutating func transition(decision: String, reason: String, at: Double, fields: [String: String]) -> [String:
        String]? {
        let elapsed = lastAt.map { at - $0 }
        let changed = decision != lastDecision || reason != lastReason
        checkCount += 1
        if decision == "blocked", lastDecision == "settleStarted" || lastDecision == "settling" {
            checkCount = 1
            resetCount += 1
        }
        lastDecision = decision
        lastReason = reason
        guard changed else { return nil }
        lastAt = at
        var output = fields
        output["decision"] = decision
        output["reason"] = reason
        output["checkCount"] = String(checkCount)
        output["resetCount"] = String(resetCount)
        if let elapsed, elapsed.isFinite, elapsed >= 0 {
            output["previousDecisionElapsedMs"] = String((elapsed * 1_000 * 1_000).rounded() / 1_000)
        }
        return output
    }
}

nonisolated struct PlaybackRecoveryBaseline: Equatable, Sendable {
    enum BufferState: String, Sendable { case covered, uncovered, unknown }
    let sampleID, build: String
    let requestedTargetTime: Double?
    let mode, networkClass: String
    let bufferState: BufferState
    let bufferAheadSeconds: Double?
    init(sampleID: String = UUID().uuidString, build: String = "-", mode: String, networkClass: String,
        targetTime: Double?, ranges: [PlayerBufferedRange]?) {
        self.sampleID = sampleID
        self.build = build
        requestedTargetTime = targetTime.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        self.mode = mode
        self.networkClass = networkClass
        guard let targetTime, targetTime.isFinite, targetTime >= 0, let ranges else {
            bufferState = .unknown
            bufferAheadSeconds = nil
            return
        }
        let valid = ranges.filter { $0.start.isFinite && $0.end.isFinite && $0.start >= 0 && $0.end > $0.start }
            .sorted { $0.start < $1.start }
        guard valid.count == ranges.count else {
            bufferState = .unknown
            bufferAheadSeconds = nil
            return
        }
        guard let index = valid.firstIndex(where: { $0.start <= targetTime && targetTime < $0.end }) else {
            bufferState = .uncovered
            bufferAheadSeconds = 0
            return
        }
        var end = valid[index].end
        for range in valid.dropFirst(index + 1) {
            guard range.start <= end else { break }
            end = max(end, range.end)
        }
        bufferState = .covered
        bufferAheadSeconds = end - targetTime
    }
    var diagnosticText: String {
        let ahead =
            bufferAheadSeconds.map { String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), $0) } ?? "-"
        let target =
            requestedTargetTime.map { String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), $0) } ?? "-"
        return "sampleID=\(sampleID) sampleBuild=\(build) mode=\(mode) networkClass=\(networkClass)"
            + " requestedTargetSeconds=\(target) targetLoadedRange=\(bufferState.rawValue) loadedAheadSeconds=\(ahead)"
            + " bufferEvidence=avPlayerLoadedTimeRanges mediaCacheState=unknown"
    }
}

nonisolated struct ManualResumeRecoveryTiming: Sendable {
    struct TransportTiming: Equatable, Sendable {
        let pauseToPlayMilliseconds, playToTransportMilliseconds: Double
    }
    struct FrameTiming: Equatable, Sendable {
        let pauseToFrameMilliseconds, playToFrameMilliseconds: Double
    }
    let sampleID = UUID().uuidString
    var baselineContext: String?
    private let pausedAt: Double
    private let baselineRenderedVideoTime: Double?
    private(set) var playRequestedAt: Double?
    private(set) var transportPlayingAt: Double?
    var canObserveAdvancingFrame: Bool { baselineRenderedVideoTime != nil }
    init?(pausedAt: Double, baselineRenderedVideoTime: Double?) {
        guard pausedAt.isFinite, baselineRenderedVideoTime.map({ $0.isFinite && $0 >= 0 }) ?? true else { return nil }
        self.pausedAt = pausedAt
        self.baselineRenderedVideoTime = baselineRenderedVideoTime
    }
    mutating func beginPlay(at now: Double) -> Double? {
        guard playRequestedAt == nil, now.isFinite, now >= pausedAt else { return nil }
        playRequestedAt = now
        return (now - pausedAt) * 1_000
    }
    mutating func observeTransportPlaying(at now: Double) -> TransportTiming? {
        guard transportPlayingAt == nil, now.isFinite, let playRequestedAt, now >= playRequestedAt else { return nil }
        transportPlayingAt = now
        return TransportTiming(pauseToPlayMilliseconds: (playRequestedAt - pausedAt) * 1_000,
            playToTransportMilliseconds: (now - playRequestedAt) * 1_000)
    }
    func observeFreshFrame(_ frameTime: Double?, at now: Double) -> FrameTiming? {
        guard let baselineRenderedVideoTime, let playRequestedAt, let transportPlayingAt, now.isFinite,
            now >= transportPlayingAt, let frameTime, frameTime.isFinite, frameTime > baselineRenderedVideoTime + 0.008
        else { return nil }
        return FrameTiming(
            pauseToFrameMilliseconds: (now - pausedAt) * 1_000,
                playToFrameMilliseconds: (now - playRequestedAt) * 1_000)
    }
}

nonisolated enum RelatedPrefetchClickState: String, CaseIterable, Sendable {
    case notScheduled, scheduled, running, completed, completedUncached, failed, cancelled, expired, evicted, unknown
}

nonisolated enum RelatedPrefetchConsumeResult: String, CaseIterable, Sendable {
    case completedCacheHit, pendingJoin, missNoPrefetch, missExpired, missEvicted
    case missDifferentIdentity, missDifferentQuality, missDifferentCodec
    case prefetchFailed, completedUncached, unknownMiss
}

nonisolated enum RelatedPrefetchDiagnostics {
    struct StageEvent: Equatable, Sendable {
        let name: String
        let fields: [String: String]
    }
    static func stageEvent(from message: String) -> StageEvent {
        let tokens = message.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let first = tokens.first else { return StageEvent(name: "manifestStage", fields: [:]) }
        let firstSeparator = first.firstIndex(of: "=")
        let name = firstSeparator.map { String(first[..<$0]) } ?? first
        var fields: [String: String] = [:]
        if let firstSeparator { fields["value"] = String(first[first.index(after: firstSeparator)...]) }
        var details: [String] = []
        for token in tokens.dropFirst() {
            guard let separator = token.firstIndex(of: "="), separator != token.startIndex else {
                details.append(token)
                continue
            }
            fields[String(token[..<separator])] = String(token[token.index(after: separator)...])
        }
        if !details.isEmpty { fields["details"] = details.joined(separator: " ") }
        return StageEvent(name: name, fields: fields)
    }
    static func stateAtClick(storedState: String?, scheduledAt: CFTimeInterval?, startedAt: CFTimeInterval?,
        completedAt: CFTimeInterval?, clickAt: CFTimeInterval, cacheExpiresAt: CFTimeInterval? = nil
    ) -> RelatedPrefetchClickState {
        guard let storedState else { return .notScheduled }
        if let scheduledAt, clickAt < scheduledAt { return .notScheduled }
        if let startedAt, clickAt < startedAt { return .scheduled }
        if let completedAt, completedAt <= clickAt {
            switch storedState {
            case "failed": return .failed
            case "cancelled": return .cancelled
            case "evicted": return .evicted
            case "completedUncached": return .completedUncached
            case "expired": return .expired
            default: return (cacheExpiresAt != nil && clickAt >= cacheExpiresAt!) ? .expired : .completed
            }
        }
        return startedAt != nil ? .running : .scheduled
    }
    static func leadMilliseconds(startedAt: CFTimeInterval?, clickAt: CFTimeInterval) -> Double? {
        guard let startedAt, clickAt >= startedAt else { return nil }
        return (clickAt - startedAt) * 1_000
    }
    static func leadBucket(for milliseconds: Double?) -> String {
        guard let milliseconds else { return "unknown" }
        switch milliseconds {
        case ..<200: return "lt200ms"
        case ..<500: return "200-500ms"
        case ..<1_000: return "500-1000ms"
        case ..<2_000: return "1-2s"
        default: return "gt2s"
        }
    }
    static func consumeResult(cacheSource: String?, stateAtClick: RelatedPrefetchClickState, missReason: String?)
        -> RelatedPrefetchConsumeResult {
        switch cacheSource {
        case "pendingCache", "joined": return .pendingJoin
        case "cache", "playableCache", "storedCache", "completedCache": return .completedCacheHit
        default: break
        }
        switch missReason {
        case "prefetchMissDifferentCID", "prefetchMissDifferentIdentity": return .missDifferentIdentity
        case "prefetchMissDifferentQuality": return .missDifferentQuality
        case "prefetchMissDifferentCodec": return .missDifferentCodec
        case "prefetchExpired": return .missExpired
        case "cacheMissingBeforeExpiry": return .missEvicted
        case "prefetchDidNotProduceCache": return .prefetchFailed
        case "playURLNotReusable": return .completedUncached
        case "prefetchNotStarted": return .missNoPrefetch
        default: return stateAtClick == .notScheduled ? .missNoPrefetch : .unknownMiss
        }
    }
    static func qualityCodecMatch(requestedQuality: Int?, prefetchQuality: Int?, requestedCodec: String?,
        prefetchCodec: String?) -> (quality: Bool?, codec: Bool?) {
        (
            requestedQuality.flatMap { req in prefetchQuality.map { req == $0 } },
            requestedCodec.flatMap { req in prefetchCodec.map { req == $0 } }
        )
    }
    static func cdnHostLabel(_ host: String?) -> String {
        guard let host, !host.isEmpty else { return "unknown" }
        let firstLabel = host.lowercased().split(separator: ".").first.map(String.init) ?? "unknown"
        let safeLabel = firstLabel.filter { $0.isLetter || $0.isNumber || $0 == "-" }
        return safeLabel.isEmpty ? "unknown" : String(safeLabel.prefix(32))
    }
}
