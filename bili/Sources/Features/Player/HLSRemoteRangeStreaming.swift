import AVFoundation
import Foundation
import Network
import QuartzCore
import os

nonisolated enum HLSBridgeRemoteFailureCategory: String, Sendable {
    case authDenied, urlExpired, rangeUnsupported, rateLimited, serverUnavailable, timeout, network
    case invalidResponse, codecUnsupported, hardwareDecodeRejected, decoderFailed, terminalStall, cancelled, unknown
}

nonisolated struct HLSBridgeFailureReason: Sendable, Equatable {
    enum Layer: String, Sendable { case remoteRange, proxy, stream, avPlayerItem, local }
    let layer: Layer
    let category: HLSBridgeRemoteFailureCategory
    let statusCode: Int?
    let urlHost, rangeDescription, underlyingDescription: String?
    var playbackMessage: String { HLSBridgeRemoteFailure.userMessage(for: category) }
    var allowsSameSourceRecovery: Bool {
        switch category {
        case .authDenied, .urlExpired, .rangeUnsupported, .rateLimited, .codecUnsupported, .hardwareDecodeRejected,
            .decoderFailed, .cancelled:
            false
        case .serverUnavailable, .timeout, .network, .invalidResponse, .terminalStall, .unknown: true
        }
    }
    var shouldFailPlaybackImmediately: Bool { category != .cancelled && !allowsSameSourceRecovery }
    var isRecoverableByRebuild: Bool {
        switch category {
        case .cancelled, .authDenied, .urlExpired, .rateLimited: false
        default: true
        }
    }
    var shouldRecordSourceFailure: Bool {
        switch layer {
        case .remoteRange, .proxy, .stream: category != .cancelled
        case .avPlayerItem, .local: false
        }
    }
    var sourceAvoidanceReason: String { "\(category.rawValue)\(statusCode.map { "-\($0)" } ?? "")" }
    var sourceAvoidancePenaltyMultiplier: Int {
        switch category {
        case .authDenied, .urlExpired, .rateLimited: 3
        case .rangeUnsupported, .serverUnavailable: 2
        case .cancelled: 0
        default: 1
        }
    }
    var proxyHTTPStatus: (statusCode: Int, reason: String) {
        switch category {
        case .authDenied: (403, "Forbidden")
        case .urlExpired: (410, "Gone")
        case .rangeUnsupported: (416, "Range Not Satisfiable")
        case .rateLimited: (429, "Too Many Requests")
        case .timeout: (504, "Gateway Timeout")
        case .cancelled: (499, "Client Closed Request")
        default: (502, "Bad Gateway")
        }
    }
}

typealias HLSRemoteFailureHandler = @MainActor @Sendable (HLSBridgeFailureReason) -> Void

nonisolated struct HLSBridgeRemoteFailure: LocalizedError, Sendable {
    let category: HLSBridgeRemoteFailureCategory
    let statusCode: Int?
    let urlHost, rangeDescription, underlyingDescription: String?
    var reason: HLSBridgeFailureReason {
        HLSBridgeFailureReason(layer: .remoteRange, category: category, statusCode: statusCode, urlHost: urlHost,
            rangeDescription: rangeDescription, underlyingDescription: underlyingDescription)
    }
    var errorDescription: String? { reason.playbackMessage }
    static func httpStatus(_ statusCode: Int, url: URL?, range: HTTPByteRange?) -> HLSBridgeRemoteFailure {
        HLSBridgeRemoteFailure(
            category: category(forHTTPStatus: statusCode), statusCode: statusCode, urlHost: normalizedHost(url),
            rangeDescription: range.map(rangeDescription(for:)), underlyingDescription: "HTTP \(statusCode)")
    }
    static func urlSession(_ error: URLError, url: URL?, range: HTTPByteRange?) -> HLSBridgeRemoteFailure {
        HLSBridgeRemoteFailure(
            category: category(forURLErrorCode: error.code), statusCode: nil, urlHost: normalizedHost(url),
            rangeDescription: range.map(rangeDescription(for:)), underlyingDescription: error.localizedDescription)
    }
    static func invalidRangeResponse(statusCode: Int, url: URL?, range: HTTPByteRange) -> HLSBridgeRemoteFailure {
        HLSBridgeRemoteFailure(category: .rangeUnsupported, statusCode: statusCode, urlHost: normalizedHost(url),
            rangeDescription: rangeDescription(for: range), underlyingDescription: "Range ignored by CDN")
    }
    static func emptyResponse(url: URL?, range: HTTPByteRange) -> HLSBridgeRemoteFailure {
        HLSBridgeRemoteFailure(category: .invalidResponse, statusCode: nil, urlHost: normalizedHost(url),
            rangeDescription: rangeDescription(for: range), underlyingDescription: "Empty range response")
    }
    static func midStreamStall(url: URL?, range: HTTPByteRange, stallSeconds: TimeInterval) -> HLSBridgeRemoteFailure {
        HLSBridgeRemoteFailure(
            category: .timeout, statusCode: nil, urlHost: normalizedHost(url),
            rangeDescription: rangeDescription(for: range),
            underlyingDescription: String(format: "Mid-stream stall (%.1fs)", stallSeconds))
    }
    static func midStreamSlowdown(url: URL?, range: HTTPByteRange) -> HLSBridgeRemoteFailure {
        HLSBridgeRemoteFailure(
            category: .timeout, statusCode: nil, urlHost: normalizedHost(url),
            rangeDescription: rangeDescription(for: range),
            underlyingDescription: "Mid-stream slowdown missed playback deadline")
    }
    static func truncatedResponse(url: URL?, range: HTTPByteRange, receivedBytes: Int64) -> HLSBridgeRemoteFailure {
        HLSBridgeRemoteFailure(
            category: .network, statusCode: nil, urlHost: normalizedHost(url),
            rangeDescription: rangeDescription(for: range),
            underlyingDescription: "Truncated range response (\(receivedBytes)/\(range.length)B)")
    }
    static func playbackMessage(forHTTPStatus statusCode: Int) -> String? {
        reason(forHTTPStatus: statusCode)?.playbackMessage
    }
    static func allowsSameSourceRecovery(forHTTPStatus statusCode: Int) -> Bool {
        reason(forHTTPStatus: statusCode)?.allowsSameSourceRecovery ?? true
    }
    static func allowsSameSourceRecovery(forPlaybackMessage message: String) -> Bool {
        ![.urlExpired, .authDenied, .rangeUnsupported, .rateLimited].contains { message.contains(userMessage(for: $0)) }
    }
    static func proxyHTTPStatus(for error: Error) -> (statusCode: Int, reason: String) {
        reason(for: error).proxyHTTPStatus
    }
    static func sourceAvoidanceReason(for error: Error) -> String { reason(for: error).sourceAvoidanceReason }
    static func sourceAvoidancePenaltyMultiplier(for error: Error) -> Int {
        reason(for: error).sourceAvoidancePenaltyMultiplier
    }
    static func shouldRecordSourceFailure(_ error: Error) -> Bool { reason(for: error).shouldRecordSourceFailure }
    static func reason(for error: Error) -> HLSBridgeFailureReason {
        if let failure = error as? HLSBridgeRemoteFailure { return failure.reason }
        if let reason = reasonForAVFoundationError(error) { return reason }
        if let streamError = error as? HLSRangeStreamError {
            switch streamError {
            case .responseAlreadyStarted(let underlying):
                let underlyingReason = reason(for: underlying)
                return HLSBridgeFailureReason(
                    layer: .stream, category: underlyingReason.category, statusCode: underlyingReason.statusCode,
                    urlHost: underlyingReason.urlHost, rangeDescription: underlyingReason.rangeDescription,
                    underlyingDescription: underlyingReason.underlyingDescription)
            case .notCacheable: return HLSBridgeFailureReason(
                    layer: .stream, category: .invalidResponse, statusCode: nil, urlHost: nil, rangeDescription: nil,
                    underlyingDescription: streamError.localizedDescription)
            }
        }
        if error is CancellationError {
            return HLSBridgeFailureReason(
                layer: .local, category: .cancelled, statusCode: nil, urlHost: nil, rangeDescription: nil,
                underlyingDescription: error.localizedDescription)
        }
        if let urlError = error as? URLError {
            return HLSBridgeFailureReason(
                layer: .remoteRange, category: category(forURLErrorCode: urlError.code), statusCode: nil, urlHost: nil,
                rangeDescription: nil, underlyingDescription: urlError.localizedDescription)
        }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            return HLSBridgeFailureReason(
                layer: .remoteRange, category: category(forURLErrorCode: URLError.Code(rawValue: nsError.code)),
                statusCode: nil, urlHost: nil, rangeDescription: nil,
                underlyingDescription: nsError.localizedDescription)
        }
        return HLSBridgeFailureReason(
            layer: .local, category: .unknown, statusCode: nil, urlHost: nil, rangeDescription: nil,
            underlyingDescription: error.localizedDescription)
    }
    static func reason(forHTTPStatus statusCode: Int) -> HLSBridgeFailureReason? {
        switch statusCode {
        case 401, 403, 404, 410, 412, 416, 429, 500...599: HLSBridgeFailureReason(
                layer: .remoteRange, category: category(forHTTPStatus: statusCode), statusCode: statusCode,
                urlHost: nil, rangeDescription: nil, underlyingDescription: "HTTP \(statusCode)")
        default: nil
        }
    }
    private static func reasonForAVFoundationError(_ error: Error) -> HLSBridgeFailureReason? {
        let nsError = error as NSError
        guard nsError.domain == AVFoundationErrorDomain else { return nil }
        let category: HLSBridgeRemoteFailureCategory
        switch nsError.code {
        case AVError.Code.decoderNotFound.rawValue, AVError.Code.decoderTemporarilyUnavailable.rawValue:
            category = .decoderFailed
        case AVError.Code.fileFormatNotRecognized.rawValue, AVError.Code.unsupportedOutputSettings.rawValue:
            category = .codecUnsupported
        case AVError.Code.contentIsNotAuthorized.rawValue: category = .authDenied
        case AVError.Code.contentIsUnavailable.rawValue: category = .invalidResponse
        default: return nil
        }
        return HLSBridgeFailureReason(
            layer: .avPlayerItem, category: category, statusCode: nil, urlHost: nil, rangeDescription: nil,
            underlyingDescription: nsError.localizedDescription)
    }
    private static func category(forHTTPStatus statusCode: Int) -> HLSBridgeRemoteFailureCategory {
        switch statusCode {
        case 401, 403: .authDenied
        case 404, 410, 412: .urlExpired
        case 416: .rangeUnsupported
        case 429: .rateLimited
        case 500...599: .serverUnavailable
        default: .invalidResponse
        }
    }
    private static func category(forURLErrorCode code: URLError.Code) -> HLSBridgeRemoteFailureCategory {
        switch code {
        case .cancelled: .cancelled
        case .timedOut: .timeout
        default: .network
        }
    }
    static func userMessage(for category: HLSBridgeRemoteFailureCategory) -> String {
        switch category {
        case .authDenied: "播放鉴权失败，请刷新登录态或重新获取播放地址"
        case .urlExpired: "播放地址已过期，请重新获取播放地址"
        case .rangeUnsupported: "当前 CDN 不支持分片 Range 请求，正在切换线路"
        case .rateLimited: "当前 CDN 请求过于频繁，正在切换线路"
        case .serverUnavailable: "当前 CDN 临时不可用，正在切换线路"
        case .timeout: "当前 CDN 响应超时，正在切换线路"
        case .network: "网络连接中断，正在切换线路"
        case .invalidResponse: "CDN 返回异常数据，正在切换线路"
        case .codecUnsupported, .hardwareDecodeRejected, .decoderFailed: "当前视频流暂不支持 AVPlayer 解码，正在切换兼容格式"
        case .terminalStall: "播放长时间无进展，正在切换播放器"
        case .cancelled: "播放请求已取消"
        case .unknown: PlayerEngineError.unsupportedMedia.localizedDescription
        }
    }
    private static func normalizedHost(_ url: URL?) -> String? {
        guard let host = url?.host?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !host.isEmpty else {
            return nil
        }
        return host
    }
    private static func rangeDescription(for range: HTTPByteRange) -> String { "\(range.start)-\(range.endInclusive)" }
}

enum HLSRangeStreamError: LocalizedError {
    case responseAlreadyStarted(Error)
    case notCacheable
    nonisolated var isRetryable: Bool {
        if case .notCacheable = self { return true }
        return false
    }
    nonisolated var errorDescription: String? {
        switch self {
        case .responseAlreadyStarted(let error): error.localizedDescription
        case .notCacheable: "range is too large to cache"
        }
    }
}

enum HLSByteRangeFetchStrategy: Sendable {
    case sequential, fastFallback
    nonisolated var isFastFallback: Bool { self == .fastFallback }
    nonisolated var logLabel: String { self == .sequential ? "sequential" : "fastFallback" }
}

struct HLSBootstrapFetchPolicy: Sendable {
    let fetchStrategy: HLSByteRangeFetchStrategy
    let remoteRequestPolicy: HLSRemoteByteRangeRequestPolicy
}

struct HLSRemoteByteRangeRequestPolicy: Sendable {
    let attempts: Int
    let smallRangeTimeout, largeRangeTimeout: TimeInterval
    let retryDelayNanoseconds, firstFallbackDelayNanoseconds, additionalFallbackDelayNanoseconds: UInt64
    nonisolated static func `default`(for range: HTTPByteRange) -> HLSRemoteByteRangeRequestPolicy {
        HLSRemoteByteRangeRequestPolicy(
            attempts: 2, smallRangeTimeout: 2.6, largeRangeTimeout: 4.0, retryDelayNanoseconds: 90_000_000,
            firstFallbackDelayNanoseconds: 55_000_000, additionalFallbackDelayNanoseconds: 45_000_000)
    }
    nonisolated static func startupIndex(urlCount: Int) -> HLSRemoteByteRangeRequestPolicy {
        urlCount > 1 ? HLSRemoteByteRangeRequestPolicy(
                attempts: 1, smallRangeTimeout: 2.0, largeRangeTimeout: 3.0, retryDelayNanoseconds: 0,
                firstFallbackDelayNanoseconds: 18_000_000, additionalFallbackDelayNanoseconds: 22_000_000)
            : HLSRemoteByteRangeRequestPolicy(
                attempts: 2, smallRangeTimeout: 2.2, largeRangeTimeout: 3.2, retryDelayNanoseconds: 45_000_000,
                firstFallbackDelayNanoseconds: 55_000_000, additionalFallbackDelayNanoseconds: 45_000_000)
    }
    nonisolated static func cellularStartupIndex(urlCount: Int) -> HLSRemoteByteRangeRequestPolicy {
        urlCount > 1 ? HLSRemoteByteRangeRequestPolicy(
                attempts: 1, smallRangeTimeout: 2.8, largeRangeTimeout: 4.0, retryDelayNanoseconds: 0,
                firstFallbackDelayNanoseconds: 130_000_000, additionalFallbackDelayNanoseconds: 120_000_000)
            : HLSRemoteByteRangeRequestPolicy(
                attempts: 2, smallRangeTimeout: 2.8, largeRangeTimeout: 4.0, retryDelayNanoseconds: 60_000_000,
                firstFallbackDelayNanoseconds: 130_000_000, additionalFallbackDelayNanoseconds: 120_000_000)
    }
    nonisolated static func bootstrapFetchPolicy(urlCount: Int, environment: PlaybackEnvironment
    ) -> HLSBootstrapFetchPolicy {
        if !environment.shouldPreferConservativePlayback {
            return HLSBootstrapFetchPolicy(
                fetchStrategy: .fastFallback, remoteRequestPolicy: .startupIndex(urlCount: urlCount))
        }
        if environment.networkClass == .cellular, !environment.isLowPowerModeEnabled,
            !environment.isThermallyConstrained {
            return HLSBootstrapFetchPolicy(
                fetchStrategy: .fastFallback, remoteRequestPolicy: .cellularStartupIndex(urlCount: urlCount))
        }
        return HLSBootstrapFetchPolicy(
            fetchStrategy: .sequential, remoteRequestPolicy: .cellularStartupIndex(urlCount: urlCount))
    }
    nonisolated func timeoutInterval(for range: HTTPByteRange) -> TimeInterval {
        range.length > 1_500_000 ? largeRangeTimeout : smallRangeTimeout
    }
    nonisolated func fastFallbackDelayNanoseconds(forSourceIndex index: Int) -> UInt64 {
        index > 0 ? firstFallbackDelayNanoseconds + UInt64(max(index - 1, 0)) * additionalFallbackDelayNanoseconds : 0
    }
}

extension VideoRangeExternalFetchReservation {
    nonisolated var isReserved: Bool {
        if case .reserved = self { return true }
        return false
    }
}

struct HLSRenditionTimelineOffset: Sendable { let baseMediaDecodeTimeTicks: UInt64 }

actor HLSProxyStartupMetrics {
    static let shared = HLSProxyStartupMetrics()
    private let maxSessionCount = 36
    private var sessions: [String: Session] = [:]
    private var order: [String] = []
    func reset(metricsID: String?) {
        guard let metricsID, !metricsID.isEmpty else { return }
        sessions[metricsID] = nil
        order.removeAll { $0 == metricsID }
    }
    func summary(metricsID: String?) -> String? {
        guard let metricsID, !metricsID.isEmpty, let session = sessions[metricsID], session.hasEntries else {
            return nil
        }
        return session.summary
    }
    func record(metricsID: String?, path: String, bytes: Int, elapsedMilliseconds: Double, source: String) async {
        guard let metricsID, !metricsID.isEmpty, let bucket = StartupBucket(path: path) else { return }
        var session = sessions[metricsID] ?? Session()
        guard session.record(bucket, bytes: bytes, elapsedMilliseconds: elapsedMilliseconds, source: source) else {
            return }
        if sessions[metricsID] == nil { order.append(metricsID) }
        sessions[metricsID] = session
        if order.count > maxSessionCount {
            let overflow = order.count - maxSessionCount
            for key in order.prefix(overflow) { sessions[key] = nil }
            order.removeFirst(overflow)
        }
        let message = session.summary
        PlayerMetricsLog.logger.info(
            "hlsProxyStartup id=\(metricsID, privacy: .public) path=\(path, privacy: .public) source=\(source, privacy: .public) elapsedMs=\(elapsedMilliseconds, format: .fixed(precision: 1), privacy: .public) bytes=\(bytes, privacy: .public) summary=\(message, privacy: .public)"
        )
        await PlayerMetricsLog.record(.network, metricsID: metricsID, message: message)
    }
    private struct Session: Sendable {
        private var entries: [StartupBucket: Entry] = [:]
        var hasEntries: Bool { !entries.isEmpty }
        var summary: String {
            ["HLS", "m:\(value(.masterPlaylist))", "v/a:\(value(.videoPlaylist))/\(value(.audioPlaylist))",
                "init:\(value(.videoInit))/\(value(.audioInit))",
                "seg0:\(value(.videoSegment0))/\(value(.audioSegment0))",
                "seg1:\(value(.videoSegment1))/\(value(.audioSegment1))", ].joined(separator: " ")
        }
        mutating func record(_ bucket: StartupBucket, bytes: Int, elapsedMilliseconds: Double, source: String) -> Bool {
            let rounded = max(0, Int(elapsedMilliseconds.rounded()))
            if let existing = entries[bucket], existing.elapsedMilliseconds <= rounded { return false }
            entries[bucket] = Entry(bytes: bytes, elapsedMilliseconds: rounded, source: source)
            return true
        }
        private func value(_ bucket: StartupBucket) -> String { entries[bucket].map { "\($0.elapsedMilliseconds)" } ?? "-" }
    }
    private struct Entry: Sendable {
        let bytes, elapsedMilliseconds: Int
        let source: String
    }
    private enum StartupBucket: Hashable, Sendable {
        case masterPlaylist, videoPlaylist, audioPlaylist, videoInit, audioInit
        case videoSegment0, audioSegment0, videoSegment1, audioSegment1
        init?(path: String) {
            let normalizedPath = path.split(separator: "?", maxSplits: 1).first.map(String.init) ?? path
            switch normalizedPath {
            case "/master.m3u8": self = .masterPlaylist
            case "/audio.m3u8": self = .audioPlaylist
            default:
                let components = normalizedPath.split(separator: "/").map(String.init)
                if components.count == 1, components[0].hasPrefix("video"), components[0].hasSuffix(".m3u8") {
                    self = .videoPlaylist
                    return }
                guard components.count == 3, components[0] == "media" else { return nil }
                let isVideo = components[1].hasPrefix("video")
                let isAudio = components[1] == "audio"
                switch (isVideo, isAudio, components[2]) {
                case (true, false, "init.mp4"): self = .videoInit
                case (false, true, "init.mp4"): self = .audioInit
                case (true, false, "segment-0.m4s"): self = .videoSegment0
                case (false, true, "segment-0.m4s"): self = .audioSegment0
                case (true, false, "segment-1.m4s"): self = .videoSegment1
                case (false, true, "segment-1.m4s"): self = .audioSegment1
                default: return nil
                }
            }
        }
    }
}

actor HLSProxyCacheMetrics {
    static let shared = HLSProxyCacheMetrics()
    private let maxSessionCount = 36
    private var sessions: [String: Session] = [:]
    private var order: [String] = []
    private var updateCounts: [String: Int] = [:]
    func record(metricsID: String?, path: String, source: String, bytes: Int, elapsedMilliseconds: Double) async {
        guard let metricsID, !metricsID.isEmpty else { return }
        var session = sessions[metricsID] ?? Session()
        if sessions[metricsID] == nil { order.append(metricsID) }
        session.record(source: source, bytes: bytes, elapsedMilliseconds: elapsedMilliseconds)
        sessions[metricsID] = session
        if order.count > maxSessionCount {
            let overflow = order.count - maxSessionCount
            for key in order.prefix(overflow) {
                sessions[key] = nil
                updateCounts[key] = nil
            }
            order.removeFirst(overflow)
        }
        let message = session.summary
        PlayerMetricsLog.logger.info(
            "hlsProxyCache id=\(metricsID, privacy: .public) path=\(path, privacy: .public) source=\(source, privacy: .public) elapsedMs=\(elapsedMilliseconds, format: .fixed(precision: 1), privacy: .public) bytes=\(bytes, privacy: .public) summary=\(message, privacy: .public)"
        )
        let count = (updateCounts[metricsID] ?? 0) + 1
        updateCounts[metricsID] = count
        if count <= 2 || count.isMultiple(of: 12) {
            await PlayerMetricsLog.record(.mediaCache, metricsID: metricsID, message: message)
        }
    }
    private struct Session: Sendable {
        private var cacheHits = 0
        private var remoteFetches = 0
        private var streamedRanges = 0
        private var joinedRanges = 0
        private var totalBytes = 0
        private var bestElapsedMilliseconds: Int?
        var summary: String {
            ["Cache", "hit:\(cacheHits)", "fetch:\(remoteFetches)", "stream:\(streamedRanges)",
                "join:\(joinedRanges)", "bytes:\(totalBytes / 1024)KB",
                "best:\(bestElapsedMilliseconds.map { "\($0)ms" } ?? "-")", ].joined(separator: " ")
        }
        mutating func record(source: String, bytes: Int, elapsedMilliseconds: Double) {
            if source.contains("Cache") || source == "cache" {
                cacheHits += 1
            } else if source == "streamJoin" {
                joinedRanges += 1
            } else if source == "stream" {
                streamedRanges += 1
            } else { remoteFetches += 1 }
            totalBytes += max(bytes, 0)
            let roundedElapsed = max(0, Int(elapsedMilliseconds.rounded()))
            if roundedElapsed > 0, bestElapsedMilliseconds.map({ roundedElapsed < $0 }) ?? true {
                bestElapsedMilliseconds = roundedElapsed
            }
        }
    }
}

nonisolated final class HLSProxyFailureStore: Sendable {
    private let state = OSAllocatedUnfairLock<(reason: HLSBridgeFailureReason, date: Date)?>(initialState: nil)
    nonisolated func record(_ error: Error, now: Date = Date()) {
        record(HLSBridgeRemoteFailure.reason(for: error), now: now)
    }
    nonisolated func record(_ reason: HLSBridgeFailureReason, now: Date = Date()) {
        state.withLock { $0 = (reason, now) }
    }
    nonisolated func recentReason(maxAge: TimeInterval = 12, now: Date = Date()) -> HLSBridgeFailureReason? {
        state.withLock { value in
            guard let value, now.timeIntervalSince(value.date) <= maxAge else { return nil }
            return value.reason
        }
    }
}

extension Array where Element == URL {
    nonisolated func removingDuplicates() -> [URL] {
        var seen = Set<String>()
        return filter { seen.insert($0.absoluteString).inserted }
    }
}

extension Array { nonisolated subscript(safe index: Index) -> Element? { indices.contains(index) ? self[index] : nil } }

struct HLSProxyRequest: Sendable {
    let method, path: String
    let range: HTTPByteRange?
    let shouldCloseConnection: Bool
    nonisolated init?(data: Data) {
        guard let rawRequest = String(data: data, encoding: .utf8), !rawRequest.isEmpty else { return nil }
        var lineStart = rawRequest.startIndex
        guard let firstLineRange = Self.nextLine(in: rawRequest, from: &lineStart) else { return nil }
        let requestLine = rawRequest[firstLineRange]
        guard let firstSpace = requestLine.firstIndex(of: " ") else { return nil }
        let parsedMethod = String(requestLine[..<firstSpace])
        guard !parsedMethod.isEmpty else { return nil }
        var afterFirstSpace = requestLine.index(after: firstSpace)
        while afterFirstSpace < requestLine.endIndex && requestLine[afterFirstSpace] == " " {
            afterFirstSpace = requestLine.index(after: afterFirstSpace)
        }
        guard afterFirstSpace < requestLine.endIndex else { return nil }
        let pathEnd: String.Index
        let isHTTP11: Bool
        if let secondSpace = requestLine[afterFirstSpace...].firstIndex(of: " ") {
            pathEnd = secondSpace
            let versionStart = requestLine.index(after: secondSpace)
            isHTTP11 = Self.asciiEqualsIgnoreCase(Self.trimmedASCII(requestLine[versionStart...]), "http/1.1")
        } else {
            pathEnd = requestLine.endIndex
            isHTTP11 = false
        }
        method = parsedMethod
        let rawPath = requestLine[afterFirstSpace..<pathEnd]
        path = Self.normalizedRequestPath(rawPath)
        var parsedRange: HTTPByteRange?
        var hasClose = false
        var hasKeepAlive = false
        while let headerLineRange = Self.nextLine(in: rawRequest, from: &lineStart) {
            let line = rawRequest[headerLineRange]
            if line.isEmpty { break }
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = Self.trimmedASCII(line[..<colon])
            let valueStart = line.index(after: colon)
            if Self.asciiEqualsIgnoreCase(key, "range") {
                let value = Self.trimmedASCII(line[valueStart...])
                parsedRange = HTTPByteRange(httpHeaderValue: String(value))
            } else if Self.asciiEqualsIgnoreCase(key, "connection") {
                let value = Self.trimmedASCII(line[valueStart...]).lowercased()
                if value.contains("close") { hasClose = true }
                if value.contains("keep-alive") { hasKeepAlive = true }
            }
        }
        range = parsedRange
        if hasClose {
            shouldCloseConnection = true
        } else if isHTTP11 {
            shouldCloseConnection = false
        } else {
            shouldCloseConnection = !hasKeepAlive
        }
    }
    private nonisolated static func nextLine(in text: String, from cursor: inout String.Index) -> Range<String.Index>? {
        guard cursor < text.endIndex else { return nil }
        let start = cursor
        var idx = start
        while idx < text.endIndex {
            let ch = text[idx]
            if ch == "\r\n" || ch == "\n" || ch == "\r" {
                let end = idx
                cursor = text.index(after: idx)
                return start..<end
            }
            idx = text.index(after: idx)
        }
        cursor = text.endIndex
        return start..<text.endIndex
    }
    @inline(__always) private nonisolated static func trimmedASCII(_ slice: Substring) -> Substring {
        var s = slice.startIndex
        var e = slice.endIndex
        while s < e && (slice[s] == " " || slice[s] == "\t") { s = slice.index(after: s) }
        while e > s {
            let prev = slice.index(before: e)
            if slice[prev] == " " || slice[prev] == "\t" { e = prev } else { break }
        }
        return slice[s..<e]
    }
    @inline(__always) private nonisolated static func asciiEqualsIgnoreCase(_ lhs: Substring, _ lowercaseTarget: StaticString)
        -> Bool
    {
        let utf8 = lhs.utf8
        guard utf8.count == lowercaseTarget.utf8CodeUnitCount else { return false }
        var idx = utf8.startIndex
        return lowercaseTarget.withUTF8Buffer { target in
            for targetByte in target {
                var b = utf8[idx]
                if b >= 0x41 && b <= 0x5A { b &+= 32 }
                if b != targetByte { return false }
                utf8.formIndex(after: &idx)
            }
            return true
        }
    }
    private nonisolated static func normalizedRequestPath(_ rawPath: Substring) -> String {
        if !rawPath.utf8.contains(where: { $0 == 0x3F || $0 == 0x23 || $0 == 0x25 }) {  // '?', '#', '%'
            return String(rawPath)
        }
        if let path = URLComponents(string: "http://127.0.0.1\(rawPath)")?.path { return path }
        return String(rawPath)
    }
}

struct HLSProxyHTTPResponse: Sendable {
    let statusLine: String
    let headers: [String: String]
    nonisolated var headerData: Data {
        var data = Data()
        data.reserveCapacity(statusLine.utf8.count + headers.count * 36 + 6)
        data.append(contentsOf: statusLine.utf8)
        let crlf: [UInt8] = [0x0D, 0x0A]
        let colonSpace: [UInt8] = [0x3A, 0x20]
        for (key, value) in headers {
            data.append(contentsOf: crlf)
            data.append(contentsOf: key.utf8)
            data.append(contentsOf: colonSpace)
            data.append(contentsOf: value.utf8)
        }
        data.append(contentsOf: crlf)
        data.append(contentsOf: crlf)
        return data
    }
}

enum HLSProxyHTTPResponseBuilder {
    nonisolated static func dataResponse(
        contentType: String, request: HLSProxyRequest, responseLength: Int64, totalLength: Int64? = nil,
        servedRange: HTTPByteRange? = nil, closesConnection: Bool = true) -> HLSProxyHTTPResponse {
        var headers = [
            "Content-Type": contentType, "Content-Length": "\(max(responseLength, 0))", "Accept-Ranges": "bytes",
            "Cache-Control": request.path.hasSuffix(".m3u8") ? "no-cache" : "public, max-age=3600",
            "Connection": closesConnection ? "close" : "keep-alive", ]
        let statusLine: String
        if let servedRange, let totalLength {
            statusLine = "HTTP/1.1 206 Partial Content"
            headers["Content-Range"] = "bytes \(servedRange.start)-\(servedRange.endInclusive)/\(totalLength)"
        } else { statusLine = "HTTP/1.1 200 OK" }
        return HLSProxyHTTPResponse(statusLine: statusLine, headers: headers)
    }
    nonisolated static func errorResponse(statusCode: Int, reason: String
    ) -> (response: HLSProxyHTTPResponse, body: Data) {
        let body = Data(reason.utf8)
        let response = HLSProxyHTTPResponse(statusLine: "HTTP/1.1 \(statusCode) \(reason)", headers: [
                "Content-Type": "text/plain; charset=utf-8", "Content-Length": "\(body.count)", "Connection": "close",])
        return (response, body)
    }
}

enum HLSLoopbackEndpointPolicy {
    nonisolated static func tcpListenerParameters() throws -> NWParameters {
        guard let address = IPv4Address("127.0.0.1") else { throw PlayerEngineError.unsupportedMedia }
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(address), port: .any)
        return parameters
    }
    nonisolated static func allows(_ endpoint: NWEndpoint) -> Bool {
        guard case .hostPort(let host, _) = endpoint else { return false }
        let value = "\(host)".lowercased()
        return value == "127.0.0.1" || value == "::1" || value == "localhost"
    }
}

enum HLSRemoteRangeResponseValidator {
    nonisolated static func validate(_ response: URLResponse, requestedRange: HTTPByteRange, url: URL? = nil) throws {
        guard let httpResponse = response as? HTTPURLResponse else { return }
        guard (200...299).contains(httpResponse.statusCode) else {
            throw HLSBridgeRemoteFailure.httpStatus(httpResponse.statusCode, url: url, range: requestedRange)
        }
        if (httpResponse.statusCode == 200 && requestedRange.start > 0)
            || (httpResponse.statusCode == 206 && contentRange(from: httpResponse) != requestedRange) {
            throw HLSBridgeRemoteFailure.invalidRangeResponse(
                statusCode: httpResponse.statusCode, url: url, range: requestedRange)
        }
    }
    private nonisolated static func contentRange(from response: HTTPURLResponse) -> HTTPByteRange? {
        guard let value = response.value(forHTTPHeaderField: "Content-Range")?
                .trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), value.hasPrefix("bytes ")
        else { return nil }
        return HTTPByteRange(rawValue: value.dropFirst("bytes ".count).split(separator: "/", maxSplits: 1).first.map(String.init))
    }
}

nonisolated protocol HLSRemoteRangeTransportStream: Sendable {
    func response() async throws -> URLResponse
    var chunks: AsyncThrowingStream<Data, Error> { get }
    func cancel()
}

nonisolated protocol HLSRemoteRangeTransport: Sendable {
    func start(request: URLRequest) -> any HLSRemoteRangeTransportStream
}

nonisolated protocol HLSRangeOutputSink: Sendable {
    func write(_ data: Data) async throws
    func close()
}

nonisolated private struct HLSRangeLocalConnectionError: Error {
    let underlying: Error
}

nonisolated private struct NWConnectionRangeSink: HLSRangeOutputSink {
    let connection: NWConnection
    func write(_ data: Data) async throws {
        guard !data.isEmpty else { return }
        try Task.checkCancellation()
        do {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    connection.send(content: data, completion: .contentProcessed { error in
                        if let error { continuation.resume(throwing: error) } else { continuation.resume() }
                    })
                }
            } onCancel: {
                connection.cancel()
            }
        } catch {
            throw HLSRangeLocalConnectionError(underlying: error)
        }
    }
    func close() { connection.cancel() }
}

nonisolated private final class HLSRemoteRangeSessionTransportStream: HLSRemoteRangeTransportStream {
    let task: URLSessionDataTask
    let handler: HLSRemoteRangeStreamHandler
    private let cancelled = OSAllocatedUnfairLock(initialState: false)
    init(task: URLSessionDataTask, handler: HLSRemoteRangeStreamHandler) {
        self.task = task
        self.handler = handler
    }
    var chunks: AsyncThrowingStream<Data, Error> { handler.chunks }
    func response() async throws -> URLResponse {
        try await withTaskCancellationHandler {
            try await handler.response()
        } onCancel: {
            cancel()
        }
    }
    func cancel() {
        let shouldCancel = cancelled.withLock { state -> Bool in
            guard !state else { return false }
            state = true
            return true
        }
        guard shouldCancel else { return }
        HLSRemoteRangeStreamingSession.shared.cancel(task: task, handler: handler)
    }
    deinit { cancel() }
}

nonisolated enum HLSStartupStreamingPrefetchPolicy {
    /// Strictly mutually exclusive with `HLSStartupFirstSegmentPrefetchPolicy` (<= 512 KiB)
    /// and matches `LocalHLSProxyServer.shouldStreamRemoteRange` (> 512 KiB video segments).
    static let minimumBytes: Int64 = 512 * 1024 + 1
    static let wifiMaxBytes: Int64 = 8 * 1024 * 1024
    static let cellularMaxBytes: Int64 = 4 * 1024 * 1024
    static let wifiUnclaimedExpiryNanoseconds: UInt64 = 2_500_000_000
    static let cellularUnclaimedExpiryNanoseconds: UInt64 = 1_800_000_000

    static func maxBytes(environment: PlaybackEnvironment = .current) -> Int64 {
        if !environment.shouldPreferConservativePlayback {
            return wifiMaxBytes
        }
        if environment.networkClass == .cellular, !environment.isLowPowerModeEnabled,
            !environment.isThermallyConstrained
        {
            return cellularMaxBytes
        }
        return 0
    }

    static func unclaimedExpiryNanoseconds(environment: PlaybackEnvironment = .current) -> UInt64 {
        environment.networkClass == .cellular ? cellularUnclaimedExpiryNanoseconds : wifiUnclaimedExpiryNanoseconds
    }

    static func shouldPrefetchStreamingFirstSegment(
        range: HTTPByteRange, isVideo: Bool, environment: PlaybackEnvironment = .current
    ) -> Bool {
        guard isVideo else { return false }
        let limit = maxBytes(environment: environment)
        guard limit > 0 else { return false }
        return range.length >= minimumBytes && range.length <= limit
    }
}

nonisolated final class HLSStartupPrefetchedStream: Sendable {
    private enum State: Sendable {
        case active(expiryTask: Task<Void, Never>?)
        case claimed
        case cancelled
    }
    let sourceURL: URL
    let canonicalMediaIdentity: String
    let range: HTTPByteRange
    let startedAt: CFTimeInterval
    let stream: any HLSRemoteRangeTransportStream
    private let stateLock = OSAllocatedUnfairLock<State>(initialState: .cancelled)

    init(
        sourceURL: URL,
        range: HTTPByteRange,
        headers: [String: String],
        unclaimedExpiryNanoseconds: UInt64 = HLSStartupStreamingPrefetchPolicy.wifiUnclaimedExpiryNanoseconds,
        transport: any HLSRemoteRangeTransport = HLSRemoteRangeSystemTransport.shared
    ) {
        self.sourceURL = sourceURL
        self.canonicalMediaIdentity = VideoRangeCache.canonicalMediaIdentity(for: sourceURL)
        self.range = range
        self.startedAt = CACurrentMediaTime()
        let request = HLSRemoteRangeStreamer.makeRangeRequest(url: sourceURL, range: range, headers: headers)
        self.stream = transport.start(request: request)
        stateLock.withLock { $0 = .active(expiryTask: nil) }
        if unclaimedExpiryNanoseconds > 0 {
            let expiryTask = Task.detached(priority: .utility) { [weak self] in
                try? await Task.sleep(nanoseconds: unclaimedExpiryNanoseconds)
                guard !Task.isCancelled else { return }
                self?.cancelIfUnclaimed()
            }
            let shouldCancelTask = stateLock.withLock { state -> Bool in
                if case .active = state {
                    state = .active(expiryTask: expiryTask)
                    return false
                }
                return true
            }
            if shouldCancelTask { expiryTask.cancel() }
        }
    }

    var isClaimed: Bool {
        stateLock.withLock {
            if case .claimed = $0 { return true }
            return false
        }
    }

    var isCancelled: Bool {
        stateLock.withLock {
            if case .cancelled = $0 { return true }
            return false
        }
    }

    func claim(matching requestedRange: HTTPByteRange, canonicalURLs: [URL]) -> Bool {
        guard requestedRange == range else { return false }
        let matchesURL = canonicalURLs.contains { url in
            url == sourceURL || VideoRangeCache.canonicalMediaIdentity(for: url) == canonicalMediaIdentity
        }
        guard matchesURL else { return false }
        let expiryTask = stateLock.withLock { state -> Task<Void, Never>?? in
            guard case .active(let task) = state else { return nil }
            state = .claimed
            return .some(task)
        }
        guard let expiryTask else { return false }
        expiryTask?.cancel()
        return true
    }

    func cancelIfUnclaimed() {
        let action = stateLock.withLock { state -> (shouldCancel: Bool, expiryTask: Task<Void, Never>?) in
            guard case .active(let task) = state else { return (false, nil) }
            state = .cancelled
            return (true, task)
        }
        guard action.shouldCancel else { return }
        action.expiryTask?.cancel()
        stream.cancel()
    }

    deinit { cancelIfUnclaimed() }
}

nonisolated final class HLSStartupPrefetchedStreamSlot: Sendable {
    private let lock = OSAllocatedUnfairLock<HLSStartupPrefetchedStream?>(initialState: nil)

    func install(_ prefetch: HLSStartupPrefetchedStream) {
        let previous = lock.withLock { current -> HLSStartupPrefetchedStream? in
            let old = current
            current = prefetch
            return old
        }
        previous?.cancelIfUnclaimed()
    }

    func claim(range: HTTPByteRange, canonicalURLs: [URL]) -> HLSStartupPrefetchedStream? {
        lock.withLock { current in
            guard let candidate = current else { return nil }
            if candidate.claim(matching: range, canonicalURLs: canonicalURLs) {
                current = nil
                return candidate
            }
            if candidate.isCancelled || candidate.isClaimed {
                current = nil
            }
            return nil
        }
    }

    func cancelIfUnclaimed() {
        let previous = lock.withLock { current -> HLSStartupPrefetchedStream? in
            let old = current
            current = nil
            return old
        }
        previous?.cancelIfUnclaimed()
    }

    deinit { cancelIfUnclaimed() }
}

nonisolated final class HLSStartupPrefetchedLegTransport: HLSRemoteRangeTransport {
    private let initialStreamLock: OSAllocatedUnfairLock<(any HLSRemoteRangeTransportStream)?>
    private let fallbackTransport: any HLSRemoteRangeTransport

    init(
        initialStream: any HLSRemoteRangeTransportStream,
        fallbackTransport: any HLSRemoteRangeTransport = HLSRemoteRangeSystemTransport.shared
    ) {
        self.initialStreamLock = OSAllocatedUnfairLock(initialState: initialStream)
        self.fallbackTransport = fallbackTransport
    }

    func start(request: URLRequest) -> any HLSRemoteRangeTransportStream {
        if let initialStream = initialStreamLock.withLock({ current -> (any HLSRemoteRangeTransportStream)? in
            let taken = current
            current = nil
            return taken
        }) {
            return initialStream
        }
        return fallbackTransport.start(request: request)
    }
}

nonisolated struct HLSRemoteRangeSystemTransport: HLSRemoteRangeTransport {
    static let shared = HLSRemoteRangeSystemTransport()
    func start(request: URLRequest) -> any HLSRemoteRangeTransportStream {
        let started = HLSRemoteRangeStreamingSession.shared.start(request: request)
        return HLSRemoteRangeSessionTransportStream(task: started.task, handler: started.handler)
    }
}

enum HLSRemoteRangeStreamer {
    struct StreamResult: Sendable {
        let cachePayload: VideoRangeStreamCachePayload?
        let keptConnectionAlive: Bool
        let bytesReceived: Int
        let finalSourceURL: URL
        let resumedCount: Int
        let stalledURLs: [URL]
        let finalLegBytes: Int64
    }
    struct HedgedStreamResult: Sendable {
        let sourceURL: URL
        let sourceIndex: Int
        let cachePayload: VideoRangeStreamCachePayload?
        let keptConnectionAlive: Bool
        let bytesReceived: Int
        let firstChunkElapsedMilliseconds: Double
        let resumedCount: Int
        let stalledURLs: [URL]
        let finalLegBytes: Int64
    }
    private enum WatchdogTrigger: Sendable {
        case stall(TimeInterval)
        case slowdown
    }
    nonisolated private final class LegWatchdogState: Sendable {
        struct Snapshot: Sendable {
            var lastActivityAt: CFTimeInterval
            var legBytesReceived: Int64 = 0
            var trigger: WatchdogTrigger?
        }
        private let lock: OSAllocatedUnfairLock<Snapshot>
        init(startedAt: CFTimeInterval) {
            self.lock = OSAllocatedUnfairLock(initialState: Snapshot(lastActivityAt: startedAt))
        }
        func recordBytes(_ count: Int, at now: CFTimeInterval) {
            lock.withLock {
                $0.lastActivityAt = now
                $0.legBytesReceived += Int64(count)
            }
        }
        func snapshot() -> Snapshot { lock.withLock { $0 } }
        func triggerIfUnset(_ reason: WatchdogTrigger) -> Bool {
            lock.withLock { state in
                guard state.trigger == nil else { return false }
                state.trigger = reason
                return true
            }
        }
        func currentTrigger() -> WatchdogTrigger? { lock.withLock { $0.trigger } }
    }

    private nonisolated static func writeToSink(_ data: Data, sink: any HLSRangeOutputSink) async throws {
        do {
            try await sink.write(data)
        } catch let localError as HLSRangeLocalConnectionError {
            throw localError
        } catch {
            throw HLSRangeLocalConnectionError(underlying: error)
        }
    }

    nonisolated static func makeRangeRequest(url: URL, range: HTTPByteRange, headers: [String: String]
    ) -> URLRequest {
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.timeoutInterval = range.length > 1_500_000 ? 6.0 : 4.0
        headers.forEach { request.setValue($0.value, forHTTPHeaderField: $0.key) }
        request.setValue("bytes=\(range.start)-\(range.endInclusive)", forHTTPHeaderField: "Range")
        return request
    }
    nonisolated static func stream(
        range: HTTPByteRange, from url: URL, fallbackURLs: [URL] = [], headers: [String: String], responseHeader: Data,
        connection: NWConnection, cacheLimit: Int64, startupChunkSize: Int = 32 * 1024,
        transform: HLSMediaSegmentTransform? = nil, closesConnection: Bool = true,
        transferSnapshot: HLSPlaybackTransferSnapshot = .startupDefault,
        environment: PlaybackEnvironment = .current,
        paceMeter: HLSTransferPaceMeter = .shared,
        transport: any HLSRemoteRangeTransport = HLSRemoteRangeSystemTransport.shared,
        initialLegStartedAt: CFTimeInterval? = nil,
        onFirstByteReceived: (@Sendable (URL, Int, Double, CFTimeInterval) -> Void)? = nil,
        onFirstChunkSent: (@Sendable (Int) async -> Void)? = nil) async throws -> StreamResult {
        try await streamResilient(
            range: range, from: url, fallbackURLs: fallbackURLs, headers: headers, responseHeader: responseHeader,
            sink: NWConnectionRangeSink(connection: connection), cacheLimit: cacheLimit,
            startupChunkSize: startupChunkSize, transform: transform, closesConnection: closesConnection,
            transferSnapshot: transferSnapshot, environment: environment, paceMeter: paceMeter,
            transport: transport, initialLegStartedAt: initialLegStartedAt,
            onFirstByteReceived: onFirstByteReceived, onFirstChunkSent: onFirstChunkSent)
    }

    nonisolated static func streamResilient(
        range: HTTPByteRange, from url: URL, fallbackURLs: [URL] = [], headers: [String: String], responseHeader: Data,
        sink: any HLSRangeOutputSink, cacheLimit: Int64, startupChunkSize: Int = 32 * 1024,
        transform: HLSMediaSegmentTransform? = nil, closesConnection: Bool = true,
        transferSnapshot: HLSPlaybackTransferSnapshot = .startupDefault,
        environment: PlaybackEnvironment = .current,
        paceMeter: HLSTransferPaceMeter = .shared,
        transport: any HLSRemoteRangeTransport = HLSRemoteRangeSystemTransport.shared,
        stallCheckIntervalNanoseconds: UInt64 = 200_000_000,
        stallTimeoutOverrideSeconds: TimeInterval? = nil,
        initialLegStartedAt: CFTimeInterval? = nil,
        onFirstByteReceived: (@Sendable (URL, Int, Double, CFTimeInterval) -> Void)? = nil,
        onFirstChunkSent: (@Sendable (Int) async -> Void)? = nil) async throws -> StreamResult {
        let allURLs = ([url] + fallbackURLs).removingDuplicates()
        let cacheCollector = VideoRangeStreamCacheCollector(range: range, cacheLimit: cacheLimit)
        let chunkSize = min(max(startupChunkSize, 24 * 1024), 96 * 1024)
        let overallStart = CACurrentMediaTime()

        var didStartResponse = false
        var didNotifyFirstChunk = false
        var didApplyTransform = false
        var totalBodyBytesSent: Int64 = 0
        var activeURLIndex = 0
        var resumeCount = 0
        var stalledURLs: [URL] = []
        var lastLegBytes: Int64 = 0

        while true {
            try Task.checkCancellation()
            guard let legRange = totalBodyBytesSent == 0
                ? range
                : HLSMidStreamResumePolicy.remainingRange(originalRange: range, sentBytes: totalBodyBytesSent)
            else { break }

            let currentURL = allURLs[activeURLIndex]
            let hasAlternateSource = allURLs.count > 1
            let legStart = CACurrentMediaTime()
            let effectiveLegStart = (resumeCount == 0 && totalBodyBytesSent == 0)
                ? (initialLegStartedAt ?? legStart)
                : legStart
            let request = makeRangeRequest(url: currentURL, range: legRange, headers: headers)
            let legStream = transport.start(request: request)
            let watchdogState = LegWatchdogState(startedAt: effectiveLegStart)
            let stallTimeout = stallTimeoutOverrideSeconds
                ?? paceMeter.midStreamStallTimeoutSeconds(
                    rangeLength: legRange.length, hasAlternateSource: hasAlternateSource,
                    snapshot: transferSnapshot, environment: environment)

            let watchdogTask = Task(priority: .utility) {
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: stallCheckIntervalNanoseconds)
                    if Task.isCancelled { return }
                    let now = CACurrentMediaTime()
                    let state = watchdogState.snapshot()
                    if now - state.lastActivityAt >= stallTimeout {
                        if watchdogState.triggerIfUnset(.stall(stallTimeout)) {
                            legStream.cancel()
                        }
                        return
                    }
                    if hasAlternateSource,
                        paceMeter.shouldSwitchForMidStreamSlowdown(
                            receivedBytes: state.legBytesReceived,
                            totalBytes: legRange.length,
                            elapsedSeconds: max(now - effectiveLegStart, 0.001),
                            snapshot: transferSnapshot,
                            hasAlternateSource: true,
                            environment: environment)
                    {
                        if watchdogState.triggerIfUnset(.slowdown) {
                            legStream.cancel()
                        }
                        return
                    }
                }
            }

            var pendingChunk = Data()
            pendingChunk.reserveCapacity(chunkSize)
            var didNotifyFirstByte = false
            var legBytesReceived: Int64 = 0

            let legError: Error? = await withTaskCancellationHandler {
                defer {
                    watchdogTask.cancel()
                    legStream.cancel()
                }
                do {
                    let response: URLResponse
                    do {
                        response = try await legStream.response()
                    } catch let error as URLError {
                        if let trigger = watchdogState.currentTrigger() {
                            throw watchdogFailure(trigger, url: currentURL, range: legRange)
                        }
                        throw HLSBridgeRemoteFailure.urlSession(error, url: currentURL, range: legRange)
                    } catch {
                        if let trigger = watchdogState.currentTrigger() {
                            throw watchdogFailure(trigger, url: currentURL, range: legRange)
                        }
                        throw error
                    }
                    try HLSRemoteRangeResponseValidator.validate(response, requestedRange: legRange, url: currentURL)
                    watchdogState.recordBytes(0, at: CACurrentMediaTime())

                    for try await rawData in legStream.chunks {
                        try Task.checkCancellation()
                        guard !rawData.isEmpty else { continue }
                        let remainingAllowed = range.length - totalBodyBytesSent - Int64(pendingChunk.count)
                        if remainingAllowed <= 0 { break }
                        let data: Data = rawData.count > Int(remainingAllowed)
                            ? Data(rawData.prefix(Int(remainingAllowed)))
                            : rawData
                        let now = CACurrentMediaTime()
                        legBytesReceived += Int64(data.count)
                        watchdogState.recordBytes(data.count, at: now)
                        if !didNotifyFirstByte, totalBodyBytesSent == 0 {
                            didNotifyFirstByte = true
                            onFirstByteReceived?(
                                currentURL, data.count, max((now - legStart) * 1_000, 0), now)
                        }
                        pendingChunk.append(data)
                        if pendingChunk.count >= chunkSize,
                            let outboundChunk = resolveOutboundChunk(
                                pendingChunk, transform: transform, didApplyTransform: &didApplyTransform,
                                allowIncomplete: false)
                        {
                            if !didStartResponse {
                                try await writeToSink(responseHeader, sink: sink)
                                didStartResponse = true
                            }
                            try await writeToSink(outboundChunk, sink: sink)
                            try cacheCollector?.append(pendingChunk)
                            totalBodyBytesSent += Int64(outboundChunk.count)
                            if !didNotifyFirstChunk {
                                didNotifyFirstChunk = true
                                await onFirstChunkSent?(outboundChunk.count)
                            }
                            pendingChunk.removeAll(keepingCapacity: true)
                        }
                    }

                    if !pendingChunk.isEmpty,
                        let outboundChunk = resolveOutboundChunk(
                            pendingChunk, transform: transform, didApplyTransform: &didApplyTransform,
                            allowIncomplete: true)
                    {
                        if !didStartResponse {
                            try await writeToSink(responseHeader, sink: sink)
                            didStartResponse = true
                        }
                        try await writeToSink(outboundChunk, sink: sink)
                        try cacheCollector?.append(pendingChunk)
                        totalBodyBytesSent += Int64(outboundChunk.count)
                        if !didNotifyFirstChunk {
                            didNotifyFirstChunk = true
                            await onFirstChunkSent?(outboundChunk.count)
                        }
                        pendingChunk.removeAll(keepingCapacity: true)
                    }

                    if let trigger = watchdogState.currentTrigger() {
                        throw watchdogFailure(trigger, url: currentURL, range: legRange)
                    }
                    if !didNotifyFirstChunk {
                        throw HLSBridgeRemoteFailure.emptyResponse(url: currentURL, range: legRange)
                    }
                    if totalBodyBytesSent < range.length {
                        throw HLSBridgeRemoteFailure.truncatedResponse(
                            url: currentURL, range: legRange, receivedBytes: legBytesReceived)
                    }
                    return nil
                } catch {
                    if let trigger = watchdogState.currentTrigger(), !(error is HLSRangeLocalConnectionError) {
                        return watchdogFailure(trigger, url: currentURL, range: legRange)
                    }
                    return error
                }
            } onCancel: {
                legStream.cancel()
            }

            let legElapsedMs = max((CACurrentMediaTime() - effectiveLegStart) * 1_000, 0)
            lastLegBytes = legBytesReceived

            guard let legError else {
                // Leg finished the full advertised Content-Length cleanly!
                paceMeter.recordTransfer(bytes: legBytesReceived, elapsedMilliseconds: legElapsedMs)
                break
            }

            if let localError = legError as? HLSRangeLocalConnectionError {
                cacheCollector?.cancel()
                sink.close()
                throw HLSRangeStreamError.responseAlreadyStarted(localError.underlying)
            }

            // Before interrupting, flush any valid contiguous buffered bytes already received
            // on an already-started stream so the continuation offset is 100% exact.
            if didStartResponse && !pendingChunk.isEmpty && (transform == nil || didApplyTransform) {
                do {
                    try await writeToSink(pendingChunk, sink: sink)
                    try cacheCollector?.append(pendingChunk)
                    totalBodyBytesSent += Int64(pendingChunk.count)
                    pendingChunk.removeAll(keepingCapacity: true)
                } catch let localError as HLSRangeLocalConnectionError {
                    cacheCollector?.cancel()
                    sink.close()
                    throw HLSRangeStreamError.responseAlreadyStarted(localError.underlying)
                } catch {
                    cacheCollector?.cancel()
                    sink.close()
                    throw HLSRangeStreamError.responseAlreadyStarted(error)
                }
            }

            if !didStartResponse {
                cacheCollector?.cancel()
                throw legError
            }

            let canResume = HLSMidStreamResumePolicy.canResumeMidStream(
                didStartResponse: didStartResponse,
                totalBodyBytesSent: totalBodyBytesSent,
                expectedLength: range.length,
                transform: transform,
                didApplyTransform: didApplyTransform,
                resumeCount: resumeCount,
                elapsedSinceStart: CACurrentMediaTime() - overallStart,
                hasAlternateSource: hasAlternateSource,
                isLocalConnectionError: false,
                error: legError)

            guard canResume else {
                cacheCollector?.cancel()
                sink.close()
                throw HLSRangeStreamError.responseAlreadyStarted(legError)
            }

            stalledURLs.append(currentURL)
            resumeCount += 1
            let nextIndex = hasAlternateSource ? (activeURLIndex + 1) % allURLs.count : activeURLIndex
            let switchedSource = nextIndex != activeURLIndex
            activeURLIndex = nextIndex
            PlayerMetricsLog.logger.info(
                "hlsProxyMidStreamResume attempt=\(resumeCount, privacy: .public) switched=\(switchedSource, privacy: .public) sent=\(totalBodyBytesSent, privacy: .public)/\(range.length, privacy: .public) fromHost=\(currentURL.host ?? "-", privacy: .public) toHost=\(allURLs[activeURLIndex].host ?? "-", privacy: .public) reason=\(legError.localizedDescription, privacy: .public)"
            )
            let retryDelay = HLSMidStreamResumePolicy.retryDelayNanoseconds(
                resumeAttempt: resumeCount, switchedSource: switchedSource)
            if retryDelay > 0 {
                try await Task.sleep(nanoseconds: retryDelay)
            }
        }

        let keptConnectionAlive = !closesConnection && totalBodyBytesSent == range.length
        if !keptConnectionAlive { sink.close() }
        return StreamResult(
            cachePayload: try cacheCollector?.finish(),
            keptConnectionAlive: keptConnectionAlive,
            bytesReceived: Int(clamping: totalBodyBytesSent),
            finalSourceURL: allURLs[activeURLIndex],
            resumedCount: resumeCount,
            stalledURLs: stalledURLs,
            finalLegBytes: lastLegBytes)
    }

    private nonisolated static func watchdogFailure(
        _ trigger: WatchdogTrigger, url: URL?, range: HTTPByteRange
    ) -> HLSBridgeRemoteFailure {
        switch trigger {
        case .stall(let seconds):
            return HLSBridgeRemoteFailure.midStreamStall(url: url, range: range, stallSeconds: seconds)
        case .slowdown:
            return HLSBridgeRemoteFailure.midStreamSlowdown(url: url, range: range)
        }
    }

    nonisolated static func streamPrefetchedWithHedge(
        prefetchedStream: any HLSRemoteRangeTransportStream,
        prefetchedURL: URL,
        prefetchedStartedAt: CFTimeInterval,
        alternateURLs: [URL],
        range: HTTPByteRange,
        headers: [String: String],
        responseHeader: Data,
        connection: NWConnection,
        cacheLimit: Int64,
        startupChunkSize: Int = 32 * 1024,
        transform: HLSMediaSegmentTransform? = nil,
        closesConnection: Bool = true,
        hedgeDelayNanoseconds: UInt64,
        transferSnapshot: HLSPlaybackTransferSnapshot = .startupDefault,
        environment: PlaybackEnvironment = .current,
        paceMeter: HLSTransferPaceMeter = .shared,
        transport: any HLSRemoteRangeTransport = HLSRemoteRangeSystemTransport.shared,
        onFirstByteReceived: (@Sendable (URL, Int, Double, CFTimeInterval) -> Void)? = nil,
        onFirstChunkSent: (@Sendable (Int) async -> Void)? = nil
    ) async throws -> StreamResult {
        try await streamPrefetchedWithHedge(
            prefetchedStream: prefetchedStream, prefetchedURL: prefetchedURL,
            prefetchedStartedAt: prefetchedStartedAt, alternateURLs: alternateURLs, range: range, headers: headers,
            responseHeader: responseHeader, sink: NWConnectionRangeSink(connection: connection), cacheLimit: cacheLimit,
            startupChunkSize: startupChunkSize, transform: transform, closesConnection: closesConnection,
            hedgeDelayNanoseconds: hedgeDelayNanoseconds, transferSnapshot: transferSnapshot, environment: environment,
            paceMeter: paceMeter, transport: transport, onFirstByteReceived: onFirstByteReceived,
            onFirstChunkSent: onFirstChunkSent)
    }

    nonisolated static func streamPrefetchedWithHedge(
        prefetchedStream: any HLSRemoteRangeTransportStream,
        prefetchedURL: URL,
        prefetchedStartedAt: CFTimeInterval,
        alternateURLs: [URL],
        range: HTTPByteRange,
        headers: [String: String],
        responseHeader: Data,
        sink: any HLSRangeOutputSink,
        cacheLimit: Int64,
        startupChunkSize: Int = 32 * 1024,
        transform: HLSMediaSegmentTransform? = nil,
        closesConnection: Bool = true,
        hedgeDelayNanoseconds: UInt64,
        transferSnapshot: HLSPlaybackTransferSnapshot = .startupDefault,
        environment: PlaybackEnvironment = .current,
        paceMeter: HLSTransferPaceMeter = .shared,
        transport: any HLSRemoteRangeTransport = HLSRemoteRangeSystemTransport.shared,
        stallCheckIntervalNanoseconds: UInt64 = 200_000_000,
        stallTimeoutOverrideSeconds: TimeInterval? = nil,
        onFirstByteReceived: (@Sendable (URL, Int, Double, CFTimeInterval) -> Void)? = nil,
        onFirstChunkSent: (@Sendable (Int) async -> Void)? = nil
    ) async throws -> StreamResult {
        let dedupAlternates = alternateURLs.removingDuplicates().filter { $0 != prefetchedURL }
        guard !dedupAlternates.isEmpty else {
            let handoffTransport = HLSStartupPrefetchedLegTransport(
                initialStream: prefetchedStream, fallbackTransport: transport)
            return try await streamResilient(
                range: range, from: prefetchedURL, fallbackURLs: [], headers: headers, responseHeader: responseHeader,
                sink: sink, cacheLimit: cacheLimit, startupChunkSize: startupChunkSize, transform: transform,
                closesConnection: closesConnection, transferSnapshot: transferSnapshot, environment: environment,
                paceMeter: paceMeter, transport: handoffTransport,
                stallCheckIntervalNanoseconds: stallCheckIntervalNanoseconds,
                stallTimeoutOverrideSeconds: stallTimeoutOverrideSeconds, initialLegStartedAt: prefetchedStartedAt,
                onFirstByteReceived: onFirstByteReceived, onFirstChunkSent: onFirstChunkSent)
        }

        let alreadyElapsedNs = UInt64(max((CACurrentMediaTime() - prefetchedStartedAt) * 1_000_000_000, 0))
        let remainingHedgeNs = hedgeDelayNanoseconds > alreadyElapsedNs ? (hedgeDelayNanoseconds - alreadyElapsedNs) : 0
        let allURLs = ([prefetchedURL] + dedupAlternates).removingDuplicates()

        let winner: HLSRemoteRangeTransportPreparedCandidate = try await withThrowingTaskGroup(
            of: Result<HLSRemoteRangeTransportPreparedCandidate, Error>.self
        ) { group in
            group.addTask(priority: .userInitiated) {
                do {
                    return .success(
                        try await prepareTransportCandidate(
                            stream: prefetchedStream, url: prefetchedURL, sourceIndex: 0,
                            startedAt: prefetchedStartedAt, range: range, cacheLimit: cacheLimit,
                            startupChunkSize: startupChunkSize, transform: transform))
                } catch {
                    return .failure(error)
                }
            }
            for (offset, altURL) in dedupAlternates.enumerated() {
                let candidateIndex = offset + 1
                let delay = remainingHedgeNs + UInt64(offset) * 40_000_000
                group.addTask(priority: .userInitiated) {
                    do {
                        if delay > 0 { try await Task.sleep(nanoseconds: delay) }
                        try Task.checkCancellation()
                        let startedAt = CACurrentMediaTime()
                        let stream = transport.start(
                            request: makeRangeRequest(url: altURL, range: range, headers: headers))
                        return .success(
                            try await prepareTransportCandidate(
                                stream: stream, url: altURL, sourceIndex: candidateIndex, startedAt: startedAt,
                                range: range, cacheLimit: cacheLimit, startupChunkSize: startupChunkSize,
                                transform: transform))
                    } catch {
                        return .failure(error)
                    }
                }
            }
            var lastError: Error?
            while let outcome = try await group.next() {
                switch outcome {
                case .success(let candidate):
                    group.cancelAll()
                    return candidate
                case .failure(let error):
                    lastError = error
                }
            }
            throw lastError ?? PlayerEngineError.unsupportedMedia
        }

        if winner.firstByteCount > 0 {
            onFirstByteReceived?(
                winner.sourceURL, winner.firstByteCount, winner.firstByteElapsedMilliseconds, winner.firstByteAt)
        }
        let remainingAlternates = allURLs.filter { $0 != winner.sourceURL }
        let preStalledURLs: [URL] = winner.sourceIndex > 0 ? [prefetchedURL] : []
        return try await finishTransportCandidate(
            winner, alternateURLs: remainingAlternates, preStalledURLs: preStalledURLs, headers: headers,
            responseHeader: responseHeader, sink: sink, closesConnection: closesConnection,
            transferSnapshot: transferSnapshot, environment: environment, paceMeter: paceMeter, transport: transport,
            stallCheckIntervalNanoseconds: stallCheckIntervalNanoseconds,
            stallTimeoutOverrideSeconds: stallTimeoutOverrideSeconds, onFirstChunkSent: onFirstChunkSent)
    }

    private nonisolated static func prepareTransportCandidate(
        stream: any HLSRemoteRangeTransportStream, url: URL, sourceIndex: Int, startedAt: CFTimeInterval,
        range: HTTPByteRange, cacheLimit: Int64, startupChunkSize: Int, transform: HLSMediaSegmentTransform?
    ) async throws -> HLSRemoteRangeTransportPreparedCandidate {
        do {
            let response: URLResponse = try await withTaskCancellationHandler {
                do {
                    return try await stream.response()
                } catch let error as URLError {
                    throw HLSBridgeRemoteFailure.urlSession(error, url: url, range: range)
                }
            } onCancel: {
                stream.cancel()
            }
            try HLSRemoteRangeResponseValidator.validate(response, requestedRange: range, url: url)
            let candidate = HLSRemoteRangeTransportPreparedCandidate(
                sourceURL: url, sourceIndex: sourceIndex, startedAt: startedAt, stream: stream,
                cacheCollector: VideoRangeStreamCacheCollector(range: range, cacheLimit: cacheLimit), range: range,
                startupChunkSize: startupChunkSize, transform: transform)
            try await withTaskCancellationHandler {
                try await candidate.prepareFirstChunk()
            } onCancel: {
                stream.cancel()
            }
            return candidate
        } catch {
            stream.cancel()
            throw error
        }
    }

    private nonisolated static func finishTransportCandidate(
        _ candidate: HLSRemoteRangeTransportPreparedCandidate, alternateURLs: [URL], preStalledURLs: [URL],
        headers: [String: String], responseHeader: Data, sink: any HLSRangeOutputSink, closesConnection: Bool,
        transferSnapshot: HLSPlaybackTransferSnapshot, environment: PlaybackEnvironment,
        paceMeter: HLSTransferPaceMeter, transport: any HLSRemoteRangeTransport,
        stallCheckIntervalNanoseconds: UInt64, stallTimeoutOverrideSeconds: TimeInterval?,
        onFirstChunkSent: (@Sendable (Int) async -> Void)?
    ) async throws -> StreamResult {
        var didStartResponse = false
        var totalBodyBytesSent: Int64 = 0
        let overallStart = CACurrentMediaTime()
        let effectiveLegStart = candidate.startedAt
        let watchdogState = LegWatchdogState(startedAt: overallStart)
        watchdogState.recordBytes(candidate.firstOutboundChunk.count, at: overallStart)
        let hasAlternateSource = !alternateURLs.isEmpty
        let stallTimeout = stallTimeoutOverrideSeconds
            ?? paceMeter.midStreamStallTimeoutSeconds(
                rangeLength: candidate.range.length, hasAlternateSource: hasAlternateSource,
                snapshot: transferSnapshot, environment: environment)
        let watchdogTask = Task(priority: .utility) {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: stallCheckIntervalNanoseconds)
                if Task.isCancelled { return }
                let now = CACurrentMediaTime()
                let state = watchdogState.snapshot()
                if now - state.lastActivityAt >= stallTimeout {
                    if watchdogState.triggerIfUnset(.stall(stallTimeout)) { candidate.stream.cancel() }
                    return
                }
                if hasAlternateSource,
                    paceMeter.shouldSwitchForMidStreamSlowdown(
                        receivedBytes: state.legBytesReceived, totalBytes: candidate.range.length,
                        elapsedSeconds: max(now - effectiveLegStart, 0.001), snapshot: transferSnapshot,
                        hasAlternateSource: true, environment: environment)
                {
                    if watchdogState.triggerIfUnset(.slowdown) { candidate.stream.cancel() }
                    return
                }
            }
        }
        defer { watchdogTask.cancel() }

        var pendingChunk = Data()
        pendingChunk.reserveCapacity(candidate.startupChunkSize)
        var initialError: Error?

        do {
            try await withTaskCancellationHandler {
                try await writeToSink(responseHeader, sink: sink)
                didStartResponse = true
                try await writeToSink(candidate.firstOutboundChunk, sink: sink)
                totalBodyBytesSent += Int64(candidate.firstOutboundChunk.count)
                await onFirstChunkSent?(candidate.firstOutboundChunk.count)
                let chunkSize = candidate.startupChunkSize
                if totalBodyBytesSent < candidate.range.length {
                    while let rawData = try await candidate.nextChunk() {
                        try Task.checkCancellation()
                        guard !rawData.isEmpty else { continue }
                        let remainingAllowed = candidate.range.length - totalBodyBytesSent - Int64(pendingChunk.count)
                        if remainingAllowed <= 0 { break }
                        let data: Data = rawData.count > Int(remainingAllowed)
                            ? Data(rawData.prefix(Int(remainingAllowed))) : rawData
                        watchdogState.recordBytes(data.count, at: CACurrentMediaTime())
                        pendingChunk.append(data)
                        if pendingChunk.count >= chunkSize,
                            let outboundChunk = resolveOutboundChunk(
                                pendingChunk, transform: candidate.transform,
                                didApplyTransform: &candidate.didApplyTransform, allowIncomplete: false)
                        {
                            try await writeToSink(outboundChunk, sink: sink)
                            try candidate.cacheCollector?.append(pendingChunk)
                            totalBodyBytesSent += Int64(outboundChunk.count)
                            pendingChunk.removeAll(keepingCapacity: true)
                        }
                    }
                    if !pendingChunk.isEmpty,
                        let outboundChunk = resolveOutboundChunk(
                            pendingChunk, transform: candidate.transform,
                            didApplyTransform: &candidate.didApplyTransform, allowIncomplete: true)
                    {
                        try await writeToSink(outboundChunk, sink: sink)
                        try candidate.cacheCollector?.append(pendingChunk)
                        totalBodyBytesSent += Int64(outboundChunk.count)
                        pendingChunk.removeAll(keepingCapacity: true)
                    }
                }
                if let trigger = watchdogState.currentTrigger() {
                    initialError = watchdogFailure(trigger, url: candidate.sourceURL, range: candidate.range)
                } else if totalBodyBytesSent < candidate.range.length {
                    initialError = HLSBridgeRemoteFailure.truncatedResponse(
                        url: candidate.sourceURL, range: candidate.range, receivedBytes: totalBodyBytesSent)
                }
            } onCancel: {
                candidate.stream.cancel()
            }
        } catch let localError as HLSRangeLocalConnectionError {
            candidate.stream.cancel()
            candidate.cacheCollector?.cancel()
            sink.close()
            throw HLSRangeStreamError.responseAlreadyStarted(localError.underlying)
        } catch {
            if let trigger = watchdogState.currentTrigger() {
                initialError = watchdogFailure(trigger, url: candidate.sourceURL, range: candidate.range)
            } else {
                initialError = error
            }
        }

        watchdogTask.cancel()
        if let initialError {
            candidate.stream.cancel()
            if didStartResponse && !pendingChunk.isEmpty && (candidate.transform == nil || candidate.didApplyTransform) {
                do {
                    try await writeToSink(pendingChunk, sink: sink)
                    try candidate.cacheCollector?.append(pendingChunk)
                    totalBodyBytesSent += Int64(pendingChunk.count)
                    pendingChunk.removeAll(keepingCapacity: true)
                } catch {
                    candidate.cacheCollector?.cancel()
                    sink.close()
                    throw HLSRangeStreamError.responseAlreadyStarted(error)
                }
            }
            let canResume = HLSMidStreamResumePolicy.canResumeMidStream(
                didStartResponse: didStartResponse, totalBodyBytesSent: totalBodyBytesSent,
                expectedLength: candidate.range.length, transform: candidate.transform,
                didApplyTransform: candidate.didApplyTransform, resumeCount: 0,
                elapsedSinceStart: CACurrentMediaTime() - overallStart, hasAlternateSource: hasAlternateSource,
                isLocalConnectionError: false, error: initialError)
            guard canResume,
                let remainingRange = HLSMidStreamResumePolicy.remainingRange(
                    originalRange: candidate.range, sentBytes: totalBodyBytesSent)
            else {
                candidate.cacheCollector?.cancel()
                if didStartResponse {
                    sink.close()
                    throw HLSRangeStreamError.responseAlreadyStarted(initialError)
                }
                throw initialError
            }
            let continuationURLs = alternateURLs.isEmpty ? [candidate.sourceURL] : (alternateURLs + [candidate.sourceURL])
            var resumeCount = 1
            var stalledURLs = preStalledURLs + [candidate.sourceURL]
            var activeIndex = 0
            var lastLegBytes: Int64 = 0
            var activeRemaining = remainingRange
            while true {
                try Task.checkCancellation()
                let currentURL = continuationURLs[activeIndex]
                let legStart = CACurrentMediaTime()
                let legStream = transport.start(
                    request: makeRangeRequest(url: currentURL, range: activeRemaining, headers: headers))
                let legWatchdog = LegWatchdogState(startedAt: legStart)
                let legTimeout = stallTimeoutOverrideSeconds
                    ?? paceMeter.midStreamStallTimeoutSeconds(
                        rangeLength: activeRemaining.length, hasAlternateSource: continuationURLs.count > 1,
                        snapshot: transferSnapshot, environment: environment)
                let legWatchdogTask = Task(priority: .utility) {
                    while !Task.isCancelled {
                        try? await Task.sleep(nanoseconds: stallCheckIntervalNanoseconds)
                        if Task.isCancelled { return }
                        if CACurrentMediaTime() - legWatchdog.snapshot().lastActivityAt >= legTimeout {
                            if legWatchdog.triggerIfUnset(.stall(legTimeout)) { legStream.cancel() }
                            return
                        }
                    }
                }
                var legBytes: Int64 = 0
                var legBuffer = Data()
                legBuffer.reserveCapacity(candidate.startupChunkSize)
                let legErr: Error? = await withTaskCancellationHandler {
                    defer {
                        legWatchdogTask.cancel()
                        legStream.cancel()
                    }
                    do {
                        let response = try await legStream.response()
                        try HLSRemoteRangeResponseValidator.validate(
                            response, requestedRange: activeRemaining, url: currentURL)
                        legWatchdog.recordBytes(0, at: CACurrentMediaTime())
                        for try await rawData in legStream.chunks {
                            try Task.checkCancellation()
                            guard !rawData.isEmpty else { continue }
                            let allowed = candidate.range.length - totalBodyBytesSent - Int64(legBuffer.count)
                            if allowed <= 0 { break }
                            let data: Data = rawData.count > Int(allowed)
                                ? Data(rawData.prefix(Int(allowed))) : rawData
                            legBytes += Int64(data.count)
                            legWatchdog.recordBytes(data.count, at: CACurrentMediaTime())
                            legBuffer.append(data)
                            if legBuffer.count >= candidate.startupChunkSize {
                                try await writeToSink(legBuffer, sink: sink)
                                try candidate.cacheCollector?.append(legBuffer)
                                totalBodyBytesSent += Int64(legBuffer.count)
                                legBuffer.removeAll(keepingCapacity: true)
                            }
                        }
                        if !legBuffer.isEmpty {
                            try await writeToSink(legBuffer, sink: sink)
                            try candidate.cacheCollector?.append(legBuffer)
                            totalBodyBytesSent += Int64(legBuffer.count)
                            legBuffer.removeAll(keepingCapacity: true)
                        }
                        if let trigger = legWatchdog.currentTrigger() {
                            throw watchdogFailure(trigger, url: currentURL, range: activeRemaining)
                        }
                        if totalBodyBytesSent < candidate.range.length {
                            throw HLSBridgeRemoteFailure.truncatedResponse(
                                url: currentURL, range: activeRemaining, receivedBytes: legBytes)
                        }
                        return nil
                    } catch {
                        if let trigger = legWatchdog.currentTrigger(), !(error is HLSRangeLocalConnectionError) {
                            return watchdogFailure(trigger, url: currentURL, range: activeRemaining)
                        }
                        return error
                    }
                } onCancel: {
                    legStream.cancel()
                }
                lastLegBytes = legBytes
                guard let legErr else {
                    paceMeter.recordTransfer(
                        bytes: legBytes, elapsedMilliseconds: max((CACurrentMediaTime() - legStart) * 1_000, 0))
                    break
                }
                if let localError = legErr as? HLSRangeLocalConnectionError {
                    candidate.cacheCollector?.cancel()
                    sink.close()
                    throw HLSRangeStreamError.responseAlreadyStarted(localError.underlying)
                }
                if !legBuffer.isEmpty {
                    do {
                        try await writeToSink(legBuffer, sink: sink)
                        try candidate.cacheCollector?.append(legBuffer)
                        totalBodyBytesSent += Int64(legBuffer.count)
                        legBuffer.removeAll(keepingCapacity: true)
                    } catch {
                        candidate.cacheCollector?.cancel()
                        sink.close()
                        throw HLSRangeStreamError.responseAlreadyStarted(error)
                    }
                }
                guard HLSMidStreamResumePolicy.canResumeMidStream(
                    didStartResponse: true, totalBodyBytesSent: totalBodyBytesSent,
                    expectedLength: candidate.range.length, transform: candidate.transform,
                    didApplyTransform: candidate.didApplyTransform, resumeCount: resumeCount,
                    elapsedSinceStart: CACurrentMediaTime() - overallStart,
                    hasAlternateSource: continuationURLs.count > 1, isLocalConnectionError: false, error: legErr),
                    let nextRange = HLSMidStreamResumePolicy.remainingRange(
                        originalRange: candidate.range, sentBytes: totalBodyBytesSent)
                else {
                    candidate.cacheCollector?.cancel()
                    sink.close()
                    throw HLSRangeStreamError.responseAlreadyStarted(legErr)
                }
                stalledURLs.append(currentURL)
                resumeCount += 1
                activeIndex = (activeIndex + 1) % continuationURLs.count
                activeRemaining = nextRange
            }
            let keptConnectionAlive = !closesConnection && totalBodyBytesSent == candidate.range.length
            if !keptConnectionAlive { sink.close() }
            return StreamResult(
                cachePayload: try candidate.cacheCollector?.finish(), keptConnectionAlive: keptConnectionAlive,
                bytesReceived: Int(clamping: totalBodyBytesSent), finalSourceURL: continuationURLs[activeIndex],
                resumedCount: resumeCount, stalledURLs: stalledURLs, finalLegBytes: lastLegBytes)
        }

        let elapsedMs = max((CACurrentMediaTime() - effectiveLegStart) * 1_000, 0)
        paceMeter.recordTransfer(bytes: totalBodyBytesSent, elapsedMilliseconds: elapsedMs)
        let keptConnectionAlive = !closesConnection && totalBodyBytesSent == candidate.range.length
        if !keptConnectionAlive { sink.close() }
        return StreamResult(
            cachePayload: try candidate.cacheCollector?.finish(), keptConnectionAlive: keptConnectionAlive,
            bytesReceived: Int(clamping: totalBodyBytesSent), finalSourceURL: candidate.sourceURL,
            resumedCount: 0, stalledURLs: preStalledURLs, finalLegBytes: totalBodyBytesSent)
    }

    nonisolated static func streamHedged(
        range: HTTPByteRange, from urls: [URL], headers: [String: String], responseHeader: Data,
        connection: NWConnection, cacheLimit: Int64, startupChunkSize: Int = 32 * 1024,
        transform: HLSMediaSegmentTransform? = nil, closesConnection: Bool = true, hedgeDelayNanoseconds: UInt64,
        transferSnapshot: HLSPlaybackTransferSnapshot = .startupDefault,
        environment: PlaybackEnvironment = .current,
        paceMeter: HLSTransferPaceMeter = .shared,
        onFirstByteReceived: (@Sendable (URL, Int, Double, CFTimeInterval) -> Void)? = nil,
        onFirstChunkSent: (@Sendable (Int) async -> Void)? = nil) async throws -> HedgedStreamResult {
        let sourceURLs = urls.removingDuplicates()
        guard let firstURL = sourceURLs.first else { throw PlayerEngineError.unsupportedMedia }
        guard sourceURLs.count > 1 else {
            let start = CACurrentMediaTime()
            let result = try await stream(
                range: range, from: firstURL, headers: headers, responseHeader: responseHeader, connection: connection,
                cacheLimit: cacheLimit, startupChunkSize: startupChunkSize, transform: transform,
                closesConnection: closesConnection, transferSnapshot: transferSnapshot, environment: environment,
                paceMeter: paceMeter, onFirstByteReceived: onFirstByteReceived, onFirstChunkSent: onFirstChunkSent)
            return HedgedStreamResult(sourceURL: result.finalSourceURL, sourceIndex: 0, cachePayload: result.cachePayload,
                keptConnectionAlive: result.keptConnectionAlive, bytesReceived: result.bytesReceived,
                firstChunkElapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: start),
                resumedCount: result.resumedCount, stalledURLs: result.stalledURLs,
                finalLegBytes: result.finalLegBytes)
        }
        let candidate = try await withThrowingTaskGroup(of: Result<HLSRemoteRangePreparedCandidate, Error>.self
        ) { group -> HLSRemoteRangePreparedCandidate in
            for (index, url) in sourceURLs.enumerated() {
                group.addTask(priority: .userInitiated) {
                    do {
                        if index > 0 {
                            try await Task.sleep(nanoseconds: hedgeDelayNanoseconds + UInt64(index - 1) * 40_000_000)
                        }
                        try Task.checkCancellation()
                        return .success(try await prepareCandidate(
                                range: range, url: url, sourceIndex: index, headers: headers, cacheLimit: cacheLimit,
                                startupChunkSize: startupChunkSize, transform: transform))
                    } catch { return .failure(error) }
                }
            }
            var lastError: Error?
            while let candidateResult = try await group.next() {
                switch candidateResult {
                case .success(let winner):
                    group.cancelAll()
                    return winner
                case .failure(let error):
                    lastError = error
                }
            }
            throw lastError ?? PlayerEngineError.unsupportedMedia
        }
        #if DEBUG
            onFirstByteReceived?(
                candidate.sourceURL, candidate.firstByteCount, candidate.firstByteElapsedMilliseconds,
                candidate.firstByteAt)
        #endif
        let alternateURLs = sourceURLs.filter { $0 != candidate.sourceURL }
        let payload = try await finishCandidate(
            candidate, alternateURLs: alternateURLs, headers: headers, responseHeader: responseHeader,
            sink: NWConnectionRangeSink(connection: connection), closesConnection: closesConnection,
            transferSnapshot: transferSnapshot, environment: environment, paceMeter: paceMeter,
            onFirstChunkSent: onFirstChunkSent)
        return HedgedStreamResult(
            sourceURL: payload.finalSourceURL, sourceIndex: candidate.sourceIndex,
            cachePayload: payload.cachePayload, keptConnectionAlive: payload.keptConnectionAlive,
            bytesReceived: payload.bytesReceived,
            firstChunkElapsedMilliseconds: candidate.firstChunkElapsedMilliseconds,
            resumedCount: payload.resumedCount, stalledURLs: payload.stalledURLs,
            finalLegBytes: payload.finalLegBytes)
    }
    fileprivate nonisolated static func resolveOutboundChunk(
        _ chunk: Data, transform: HLSMediaSegmentTransform?, didApplyTransform: inout Bool, allowIncomplete: Bool
    ) -> Data? {
        guard let transform, !didApplyTransform else { return chunk }
        let transformResult = transform.applyResult(to: chunk)
        guard transformResult.didNormalizeTiming || allowIncomplete else { return nil }
        didApplyTransform = true
        return transformResult.data
    }
    private nonisolated static func prepareCandidate(
        range: HTTPByteRange, url: URL, sourceIndex: Int, headers: [String: String], cacheLimit: Int64,
        startupChunkSize: Int, transform: HLSMediaSegmentTransform?) async throws -> HLSRemoteRangePreparedCandidate {
        let request = makeRangeRequest(url: url, range: range, headers: headers)
        let requestStart = CACurrentMediaTime()
        let stream = HLSRemoteRangeStreamingSession.shared.start(request: request)
        do {
            let response: URLResponse
            do {
                response = try await withTaskCancellationHandler {
                    try await stream.handler.response()
                } onCancel: {
                    HLSRemoteRangeStreamingSession.shared.cancel(task: stream.task, handler: stream.handler)
                }
            } catch let error as URLError { throw HLSBridgeRemoteFailure.urlSession(error, url: url, range: range) }
            try HLSRemoteRangeResponseValidator.validate(response, requestedRange: range, url: url)
            let candidate = HLSRemoteRangePreparedCandidate(
                sourceURL: url, sourceIndex: sourceIndex, task: stream.task, handler: stream.handler,
                cacheCollector: VideoRangeStreamCacheCollector(range: range, cacheLimit: cacheLimit), range: range)
            try await withTaskCancellationHandler {
                try await candidate.prepareFirstChunk(
                    startupChunkSize: startupChunkSize, transform: transform, startedAt: requestStart)
            } onCancel: {
                HLSRemoteRangeStreamingSession.shared.cancel(task: stream.task, handler: stream.handler)
            }
            return candidate
        } catch {
            HLSRemoteRangeStreamingSession.shared.cancel(task: stream.task, handler: stream.handler)
            throw error
        }
    }
    private nonisolated static func finishCandidate(
        _ candidate: HLSRemoteRangePreparedCandidate, alternateURLs: [URL], headers: [String: String],
        responseHeader: Data, sink: any HLSRangeOutputSink, closesConnection: Bool,
        transferSnapshot: HLSPlaybackTransferSnapshot, environment: PlaybackEnvironment,
        paceMeter: HLSTransferPaceMeter,
        onFirstChunkSent: (@Sendable (Int) async -> Void)?) async throws -> StreamResult {
        var didStartResponse = false
        var totalBodyBytesSent: Int64 = 0
        let overallStart = CACurrentMediaTime()
        let watchdogState = LegWatchdogState(startedAt: overallStart)
        watchdogState.recordBytes(candidate.firstOutboundChunk.count, at: overallStart)
        let hasAlternateSource = !alternateURLs.isEmpty
        let stallTimeout = paceMeter.midStreamStallTimeoutSeconds(
            rangeLength: candidate.range.length, hasAlternateSource: hasAlternateSource,
            snapshot: transferSnapshot, environment: environment)
        let watchdogTask = Task(priority: .utility) {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 200_000_000)
                if Task.isCancelled { return }
                let now = CACurrentMediaTime()
                let state = watchdogState.snapshot()
                if now - state.lastActivityAt >= stallTimeout {
                    if watchdogState.triggerIfUnset(.stall(stallTimeout)) {
                        HLSRemoteRangeStreamingSession.shared.cancel(task: candidate.task, handler: candidate.handler)
                    }
                    return
                }
                if hasAlternateSource,
                    paceMeter.shouldSwitchForMidStreamSlowdown(
                        receivedBytes: state.legBytesReceived,
                        totalBytes: candidate.range.length,
                        elapsedSeconds: max(now - overallStart, 0.001),
                        snapshot: transferSnapshot,
                        hasAlternateSource: true,
                        environment: environment)
                {
                    if watchdogState.triggerIfUnset(.slowdown) {
                        HLSRemoteRangeStreamingSession.shared.cancel(task: candidate.task, handler: candidate.handler)
                    }
                    return
                }
            }
        }
        defer { watchdogTask.cancel() }

        var pendingChunk = Data()
        pendingChunk.reserveCapacity(candidate.startupChunkSize)
        var initialError: Error?

        do {
            try await withTaskCancellationHandler {
                try await writeToSink(responseHeader, sink: sink)
                didStartResponse = true
                try await writeToSink(candidate.firstOutboundChunk, sink: sink)
                totalBodyBytesSent += Int64(candidate.firstOutboundChunk.count)
                await onFirstChunkSent?(candidate.firstOutboundChunk.count)
                let chunkSize = candidate.startupChunkSize
                if totalBodyBytesSent < candidate.range.length {
                    while let rawData = try await candidate.nextChunk() {
                        try Task.checkCancellation()
                        guard !rawData.isEmpty else { continue }
                        let remainingAllowed = candidate.range.length - totalBodyBytesSent - Int64(pendingChunk.count)
                        if remainingAllowed <= 0 { break }
                        let data: Data = rawData.count > Int(remainingAllowed)
                            ? Data(rawData.prefix(Int(remainingAllowed)))
                            : rawData
                        watchdogState.recordBytes(data.count, at: CACurrentMediaTime())
                        pendingChunk.append(data)
                        if pendingChunk.count >= chunkSize, let outboundChunk = resolveOutboundChunk(
                                pendingChunk, transform: candidate.transform,
                                didApplyTransform: &candidate.didApplyTransform, allowIncomplete: false) {
                            try await writeToSink(outboundChunk, sink: sink)
                            try candidate.cacheCollector?.append(pendingChunk)
                            totalBodyBytesSent += Int64(outboundChunk.count)
                            pendingChunk.removeAll(keepingCapacity: true)
                        }
                    }
                    if !pendingChunk.isEmpty, let outboundChunk = resolveOutboundChunk(
                            pendingChunk, transform: candidate.transform,
                            didApplyTransform: &candidate.didApplyTransform, allowIncomplete: true) {
                        try await writeToSink(outboundChunk, sink: sink)
                        try candidate.cacheCollector?.append(pendingChunk)
                        totalBodyBytesSent += Int64(outboundChunk.count)
                        pendingChunk.removeAll(keepingCapacity: true)
                    }
                }
                if let trigger = watchdogState.currentTrigger() {
                    initialError = watchdogFailure(trigger, url: candidate.sourceURL, range: candidate.range)
                } else if totalBodyBytesSent < candidate.range.length {
                    initialError = HLSBridgeRemoteFailure.truncatedResponse(
                        url: candidate.sourceURL, range: candidate.range, receivedBytes: totalBodyBytesSent)
                }
            } onCancel: {
                HLSRemoteRangeStreamingSession.shared.cancel(task: candidate.task, handler: candidate.handler)
            }
        } catch let localError as HLSRangeLocalConnectionError {
            HLSRemoteRangeStreamingSession.shared.cancel(task: candidate.task, handler: candidate.handler)
            candidate.cacheCollector?.cancel()
            sink.close()
            throw HLSRangeStreamError.responseAlreadyStarted(localError.underlying)
        } catch {
            if let trigger = watchdogState.currentTrigger() {
                initialError = watchdogFailure(trigger, url: candidate.sourceURL, range: candidate.range)
            } else {
                initialError = error
            }
        }

        watchdogTask.cancel()

        guard let initialError else {
            let elapsedMs = max((CACurrentMediaTime() - overallStart) * 1_000, 0)
            paceMeter.recordTransfer(bytes: totalBodyBytesSent, elapsedMilliseconds: elapsedMs)
            let keptConnectionAlive = !closesConnection && totalBodyBytesSent == candidate.range.length
            if !keptConnectionAlive { sink.close() }
            return StreamResult(
                cachePayload: try candidate.cacheCollector?.finish(),
                keptConnectionAlive: keptConnectionAlive,
                bytesReceived: Int(clamping: totalBodyBytesSent),
                finalSourceURL: candidate.sourceURL,
                resumedCount: 0,
                stalledURLs: [],
                finalLegBytes: totalBodyBytesSent)
        }

        HLSRemoteRangeStreamingSession.shared.cancel(task: candidate.task, handler: candidate.handler)

        // Flush any valid contiguous buffered bytes before transparent Range continuation.
        if didStartResponse && !pendingChunk.isEmpty && (candidate.transform == nil || candidate.didApplyTransform) {
            do {
                try await writeToSink(pendingChunk, sink: sink)
                try candidate.cacheCollector?.append(pendingChunk)
                totalBodyBytesSent += Int64(pendingChunk.count)
                pendingChunk.removeAll(keepingCapacity: true)
            } catch let localError as HLSRangeLocalConnectionError {
                candidate.cacheCollector?.cancel()
                sink.close()
                throw HLSRangeStreamError.responseAlreadyStarted(localError.underlying)
            } catch {
                candidate.cacheCollector?.cancel()
                sink.close()
                throw HLSRangeStreamError.responseAlreadyStarted(error)
            }
        }

        let canResume = HLSMidStreamResumePolicy.canResumeMidStream(
            didStartResponse: didStartResponse,
            totalBodyBytesSent: totalBodyBytesSent,
            expectedLength: candidate.range.length,
            transform: candidate.transform,
            didApplyTransform: candidate.didApplyTransform,
            resumeCount: 0,
            elapsedSinceStart: CACurrentMediaTime() - overallStart,
            hasAlternateSource: hasAlternateSource,
            isLocalConnectionError: false,
            error: initialError)

        guard canResume,
            let remainingRange = HLSMidStreamResumePolicy.remainingRange(
                originalRange: candidate.range, sentBytes: totalBodyBytesSent)
        else {
            candidate.cacheCollector?.cancel()
            if didStartResponse {
                sink.close()
                throw HLSRangeStreamError.responseAlreadyStarted(initialError)
            }
            throw initialError
        }

        // Transparently continue the remaining tail onto the same open NWConnection & cacheCollector.
        let continuationURLs = alternateURLs.isEmpty ? [candidate.sourceURL] : (alternateURLs + [candidate.sourceURL])
        var resumeCount = 1
        var stalledURLs: [URL] = [candidate.sourceURL]
        var activeIndex = 0
        var lastLegBytes: Int64 = 0
        var activeRemaining = remainingRange

        while true {
            try Task.checkCancellation()
            let currentURL = continuationURLs[activeIndex]
            let legStart = CACurrentMediaTime()
            let legStream = HLSRemoteRangeSystemTransport.shared.start(
                request: makeRangeRequest(url: currentURL, range: activeRemaining, headers: headers))
            let legWatchdog = LegWatchdogState(startedAt: legStart)
            let legTimeout = paceMeter.midStreamStallTimeoutSeconds(
                rangeLength: activeRemaining.length, hasAlternateSource: continuationURLs.count > 1,
                snapshot: transferSnapshot, environment: environment)
            let legWatchdogTask = Task(priority: .utility) {
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 200_000_000)
                    if Task.isCancelled { return }
                    if CACurrentMediaTime() - legWatchdog.snapshot().lastActivityAt >= legTimeout {
                        if legWatchdog.triggerIfUnset(.stall(legTimeout)) { legStream.cancel() }
                        return
                    }
                }
            }

            var legBytes: Int64 = 0
            var legBuffer = Data()
            legBuffer.reserveCapacity(candidate.startupChunkSize)
            let legErr: Error? = await withTaskCancellationHandler {
                defer {
                    legWatchdogTask.cancel()
                    legStream.cancel()
                }
                do {
                    let response = try await legStream.response()
                    try HLSRemoteRangeResponseValidator.validate(response, requestedRange: activeRemaining, url: currentURL)
                    legWatchdog.recordBytes(0, at: CACurrentMediaTime())
                    for try await rawData in legStream.chunks {
                        try Task.checkCancellation()
                        guard !rawData.isEmpty else { continue }
                        let allowed = candidate.range.length - totalBodyBytesSent - Int64(legBuffer.count)
                        if allowed <= 0 { break }
                        let data: Data = rawData.count > Int(allowed) ? Data(rawData.prefix(Int(allowed))) : rawData
                        legBytes += Int64(data.count)
                        legWatchdog.recordBytes(data.count, at: CACurrentMediaTime())
                        legBuffer.append(data)
                        if legBuffer.count >= candidate.startupChunkSize {
                            try await writeToSink(legBuffer, sink: sink)
                            try candidate.cacheCollector?.append(legBuffer)
                            totalBodyBytesSent += Int64(legBuffer.count)
                            legBuffer.removeAll(keepingCapacity: true)
                        }
                    }
                    if !legBuffer.isEmpty {
                        try await writeToSink(legBuffer, sink: sink)
                        try candidate.cacheCollector?.append(legBuffer)
                        totalBodyBytesSent += Int64(legBuffer.count)
                        legBuffer.removeAll(keepingCapacity: true)
                    }
                    if let trigger = legWatchdog.currentTrigger() {
                        throw watchdogFailure(trigger, url: currentURL, range: activeRemaining)
                    }
                    if totalBodyBytesSent < candidate.range.length {
                        throw HLSBridgeRemoteFailure.truncatedResponse(
                            url: currentURL, range: activeRemaining, receivedBytes: legBytes)
                    }
                    return nil
                } catch {
                    if let trigger = legWatchdog.currentTrigger(), !(error is HLSRangeLocalConnectionError) {
                        return watchdogFailure(trigger, url: currentURL, range: activeRemaining)
                    }
                    return error
                }
            } onCancel: {
                legStream.cancel()
            }

            lastLegBytes = legBytes
            guard let legErr else {
                let legElapsedMs = max((CACurrentMediaTime() - legStart) * 1_000, 0)
                paceMeter.recordTransfer(bytes: legBytes, elapsedMilliseconds: legElapsedMs)
                break
            }

            if let localError = legErr as? HLSRangeLocalConnectionError {
                candidate.cacheCollector?.cancel()
                sink.close()
                throw HLSRangeStreamError.responseAlreadyStarted(localError.underlying)
            }
            if !legBuffer.isEmpty {
                do {
                    try await writeToSink(legBuffer, sink: sink)
                    try candidate.cacheCollector?.append(legBuffer)
                    totalBodyBytesSent += Int64(legBuffer.count)
                    legBuffer.removeAll(keepingCapacity: true)
                } catch {
                    candidate.cacheCollector?.cancel()
                    sink.close()
                    throw HLSRangeStreamError.responseAlreadyStarted(error)
                }
            }
            guard HLSMidStreamResumePolicy.canResumeMidStream(
                didStartResponse: true, totalBodyBytesSent: totalBodyBytesSent, expectedLength: candidate.range.length,
                transform: candidate.transform, didApplyTransform: candidate.didApplyTransform,
                resumeCount: resumeCount, elapsedSinceStart: CACurrentMediaTime() - overallStart,
                hasAlternateSource: continuationURLs.count > 1, isLocalConnectionError: false, error: legErr),
                let nextRange = HLSMidStreamResumePolicy.remainingRange(
                    originalRange: candidate.range, sentBytes: totalBodyBytesSent)
            else {
                candidate.cacheCollector?.cancel()
                sink.close()
                throw HLSRangeStreamError.responseAlreadyStarted(legErr)
            }
            stalledURLs.append(currentURL)
            resumeCount += 1
            activeIndex = (activeIndex + 1) % continuationURLs.count
            activeRemaining = nextRange
        }

        let keptConnectionAlive = !closesConnection && totalBodyBytesSent == candidate.range.length
        if !keptConnectionAlive { sink.close() }
        return StreamResult(
            cachePayload: try candidate.cacheCollector?.finish(),
            keptConnectionAlive: keptConnectionAlive,
            bytesReceived: Int(clamping: totalBodyBytesSent),
            finalSourceURL: continuationURLs[activeIndex],
            resumedCount: resumeCount,
            stalledURLs: stalledURLs,
            finalLegBytes: lastLegBytes)
    }

    /// Head-first bounded parallel multi-chunk Range downloader with strict ordered progressive
    /// delivery onto the local loopback connection. Spreads sub-ranges across distinct CDN URLs,
    /// retries stalled/failed pieces transparently, applies optional in-place `tfdt` normalization
    /// on piece 0, and assembles the full raw segment in `VideoRangeStreamCacheCollector`.
    nonisolated static func streamParallel(
        range: HTTPByteRange, plan: HLSParallelChunkPlan, from urls: [URL], headers: [String: String],
        responseHeader: Data, connection: NWConnection, cacheLimit: Int64,
        transform: HLSMediaSegmentTransform? = nil, closesConnection: Bool = true,
        transferSnapshot: HLSPlaybackTransferSnapshot = .startupDefault,
        environment: PlaybackEnvironment = .current,
        paceMeter: HLSTransferPaceMeter = .shared,
        onFirstByteReceived: (@Sendable (URL, Int, Double, CFTimeInterval) -> Void)? = nil,
        onFirstChunkSent: (@Sendable (Int) async -> Void)? = nil) async throws -> StreamResult {
        try await streamParallel(
            range: range, plan: plan, from: urls, headers: headers, responseHeader: responseHeader,
            sink: NWConnectionRangeSink(connection: connection), cacheLimit: cacheLimit,
            transform: transform, closesConnection: closesConnection, transferSnapshot: transferSnapshot,
            environment: environment, paceMeter: paceMeter, transport: HLSRemoteRangeSystemTransport.shared,
            onFirstByteReceived: onFirstByteReceived, onFirstChunkSent: onFirstChunkSent)
    }

    nonisolated static func streamParallel(
        range: HTTPByteRange, plan: HLSParallelChunkPlan, from urls: [URL], headers: [String: String],
        responseHeader: Data, sink: any HLSRangeOutputSink, cacheLimit: Int64,
        transform: HLSMediaSegmentTransform? = nil, closesConnection: Bool = true,
        transferSnapshot: HLSPlaybackTransferSnapshot = .startupDefault,
        environment: PlaybackEnvironment = .current,
        paceMeter: HLSTransferPaceMeter = .shared,
        transport: any HLSRemoteRangeTransport = HLSRemoteRangeSystemTransport.shared,
        stallCheckIntervalNanoseconds: UInt64 = 200_000_000,
        stallTimeoutOverrideSeconds: TimeInterval? = nil,
        onFirstByteReceived: (@Sendable (URL, Int, Double, CFTimeInterval) -> Void)? = nil,
        onFirstChunkSent: (@Sendable (Int) async -> Void)? = nil) async throws -> StreamResult {
        let allURLs = urls.removingDuplicates()
        guard let primaryURL = allURLs.first, !plan.pieces.isEmpty else {
            throw PlayerEngineError.unsupportedMedia
        }

        struct CompletedPiece: Sendable {
            let index: Int
            let data: Data
            let sourceURL: URL
            let stalledURLs: [URL]
            let retries: Int
        }

        let pieces = plan.pieces
        let maxConcurrency = max(1, min(plan.maxConcurrency, pieces.count))
        let cacheCollector = VideoRangeStreamCacheCollector(range: range, cacheLimit: cacheLimit)

        var didStartResponse = false
        var didApplyTransform = false
        var totalBodyBytesSent: Int64 = 0
        var nextToEmit = 0
        var completedByIndex: [Int: Data] = [:]
        var allStalledURLs: [URL] = []
        var totalRetries = 0
        var lastWinnerURL = primaryURL
        var lastLegBytes: Int64 = 0

        do {
            try await withThrowingTaskGroup(of: CompletedPiece.self) { group in
                var nextToSchedule = 0
                func scheduleNext() {
                    guard nextToSchedule < pieces.count else { return }
                    let pieceIndex = nextToSchedule
                    let pieceRange = pieces[pieceIndex]
                    nextToSchedule += 1
                    group.addTask(priority: .userInitiated) {
                        let fetched = try await fetchSingleParallelPiece(
                            pieceIndex: pieceIndex, pieceRange: pieceRange, allURLs: allURLs, headers: headers,
                            transferSnapshot: transferSnapshot, environment: environment, paceMeter: paceMeter,
                            transport: transport, stallCheckIntervalNanoseconds: stallCheckIntervalNanoseconds,
                            stallTimeoutOverrideSeconds: stallTimeoutOverrideSeconds,
                            onFirstByteReceived: pieceIndex == 0 ? onFirstByteReceived : nil)
                        return CompletedPiece(
                            index: pieceIndex, data: fetched.data, sourceURL: fetched.sourceURL,
                            stalledURLs: fetched.stalledURLs, retries: fetched.retries)
                    }
                }

                for _ in 0..<maxConcurrency {
                    scheduleNext()
                }

                while let completed = try await group.next() {
                    try Task.checkCancellation()
                    completedByIndex[completed.index] = completed.data
                    allStalledURLs.append(contentsOf: completed.stalledURLs)
                    totalRetries += completed.retries
                    lastWinnerURL = completed.sourceURL
                    lastLegBytes = Int64(completed.data.count)

                    while let readyRawData = completedByIndex.removeValue(forKey: nextToEmit) {
                        let outboundData: Data
                        if nextToEmit == 0, let transform {
                            guard let normalized = resolveOutboundChunk(
                                readyRawData, transform: transform, didApplyTransform: &didApplyTransform,
                                allowIncomplete: true)
                            else {
                                throw HLSBridgeRemoteFailure.emptyResponse(url: completed.sourceURL, range: range)
                            }
                            outboundData = normalized
                        } else {
                            outboundData = readyRawData
                        }
                        if !didStartResponse {
                            try await writeToSink(responseHeader, sink: sink)
                            didStartResponse = true
                        }
                        try await writeToSink(outboundData, sink: sink)
                        try cacheCollector?.append(readyRawData)
                        totalBodyBytesSent += Int64(outboundData.count)
                        if nextToEmit == 0 {
                            await onFirstChunkSent?(outboundData.count)
                        }
                        nextToEmit += 1
                    }

                    // Keep sliding window fed while avoiding unbounded out-of-order RAM buffering.
                    while nextToSchedule < pieces.count && completedByIndex.count < maxConcurrency {
                        let inFlight = nextToSchedule - nextToEmit - completedByIndex.count
                        guard inFlight < maxConcurrency else { break }
                        scheduleNext()
                    }
                }
            }
        } catch let localError as HLSRangeLocalConnectionError {
            cacheCollector?.cancel()
            sink.close()
            throw HLSRangeStreamError.responseAlreadyStarted(localError.underlying)
        } catch {
            cacheCollector?.cancel()
            if didStartResponse {
                sink.close()
                throw HLSRangeStreamError.responseAlreadyStarted(error)
            }
            throw error
        }

        guard totalBodyBytesSent == range.length else {
            cacheCollector?.cancel()
            sink.close()
            throw HLSRangeStreamError.responseAlreadyStarted(
                HLSBridgeRemoteFailure.truncatedResponse(
                    url: lastWinnerURL, range: range, receivedBytes: totalBodyBytesSent))
        }

        let keptConnectionAlive = !closesConnection && totalBodyBytesSent == range.length
        if !keptConnectionAlive { sink.close() }
        return StreamResult(
            cachePayload: try cacheCollector?.finish(),
            keptConnectionAlive: keptConnectionAlive,
            bytesReceived: Int(clamping: totalBodyBytesSent),
            finalSourceURL: lastWinnerURL,
            resumedCount: totalRetries,
            stalledURLs: allStalledURLs,
            finalLegBytes: lastLegBytes)
    }

    private nonisolated static func fetchSingleParallelPiece(
        pieceIndex: Int, pieceRange: HTTPByteRange, allURLs: [URL], headers: [String: String],
        transferSnapshot: HLSPlaybackTransferSnapshot, environment: PlaybackEnvironment,
        paceMeter: HLSTransferPaceMeter, transport: any HLSRemoteRangeTransport,
        stallCheckIntervalNanoseconds: UInt64, stallTimeoutOverrideSeconds: TimeInterval?,
        onFirstByteReceived: (@Sendable (URL, Int, Double, CFTimeInterval) -> Void)?
    ) async throws -> (data: Data, sourceURL: URL, stalledURLs: [URL], retries: Int) {
        let maxAttempts = 3
        var stalledURLs: [URL] = []
        var lastError: Error?

        for attempt in 0..<maxAttempts {
            try Task.checkCancellation()
            let urlIndex = (pieceIndex + attempt) % allURLs.count
            let currentURL = allURLs[urlIndex]
            let legStart = CACurrentMediaTime()
            let request = makeRangeRequest(url: currentURL, range: pieceRange, headers: headers)
            let legStream = transport.start(request: request)
            let watchdogState = LegWatchdogState(startedAt: legStart)
            let stallTimeout = stallTimeoutOverrideSeconds
                ?? paceMeter.midStreamStallTimeoutSeconds(
                    rangeLength: pieceRange.length, hasAlternateSource: allURLs.count > 1,
                    snapshot: transferSnapshot, environment: environment)

            let watchdogTask = Task(priority: .utility) {
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: stallCheckIntervalNanoseconds)
                    if Task.isCancelled { return }
                    if CACurrentMediaTime() - watchdogState.snapshot().lastActivityAt >= stallTimeout {
                        if watchdogState.triggerIfUnset(.stall(stallTimeout)) {
                            legStream.cancel()
                        }
                        return
                    }
                }
            }

            let attemptResult: Result<Data, Error> = await withTaskCancellationHandler {
                defer {
                    watchdogTask.cancel()
                    legStream.cancel()
                }
                do {
                    let response: URLResponse
                    do {
                        response = try await legStream.response()
                    } catch let error as URLError {
                        if let trigger = watchdogState.currentTrigger() {
                            throw watchdogFailure(trigger, url: currentURL, range: pieceRange)
                        }
                        throw HLSBridgeRemoteFailure.urlSession(error, url: currentURL, range: pieceRange)
                    }
                    try HLSRemoteRangeResponseValidator.validate(response, requestedRange: pieceRange, url: currentURL)
                    watchdogState.recordBytes(0, at: CACurrentMediaTime())

                    var buffer = Data()
                    buffer.reserveCapacity(Int(pieceRange.length))
                    var didNotifyFirstByte = false

                    for try await rawData in legStream.chunks {
                        try Task.checkCancellation()
                        guard !rawData.isEmpty else { continue }
                        let remaining = Int(pieceRange.length) - buffer.count
                        if remaining <= 0 { break }
                        let slice = rawData.count > remaining ? Data(rawData.prefix(remaining)) : rawData
                        let now = CACurrentMediaTime()
                        watchdogState.recordBytes(slice.count, at: now)
                        if !didNotifyFirstByte {
                            didNotifyFirstByte = true
                            onFirstByteReceived?(currentURL, slice.count, max((now - legStart) * 1_000, 0), now)
                        }
                        buffer.append(slice)
                    }

                    if let trigger = watchdogState.currentTrigger() {
                        throw watchdogFailure(trigger, url: currentURL, range: pieceRange)
                    }
                    guard Int64(buffer.count) == pieceRange.length else {
                        throw HLSBridgeRemoteFailure.truncatedResponse(
                            url: currentURL, range: pieceRange, receivedBytes: Int64(buffer.count))
                    }
                    return .success(buffer)
                } catch {
                    if let trigger = watchdogState.currentTrigger() {
                        return .failure(watchdogFailure(trigger, url: currentURL, range: pieceRange))
                    }
                    return .failure(error)
                }
            } onCancel: {
                legStream.cancel()
            }

            switch attemptResult {
            case .success(let data):
                let elapsedMs = max((CACurrentMediaTime() - legStart) * 1_000, 0)
                paceMeter.recordTransfer(bytes: Int64(data.count), elapsedMilliseconds: elapsedMs)
                return (data, currentURL, stalledURLs, attempt)
            case .failure(let error):
                if error is CancellationError { throw error }
                if let urlError = error as? URLError, urlError.code == .cancelled { throw error }
                stalledURLs.append(currentURL)
                lastError = error
                if attempt + 1 < maxAttempts {
                    let switched = allURLs.count > 1
                    let delay = HLSMidStreamResumePolicy.retryDelayNanoseconds(
                        resumeAttempt: attempt + 1, switchedSource: switched)
                    if delay > 0 {
                        try await Task.sleep(nanoseconds: delay)
                    }
                }
            }
        }
        throw lastError ?? PlayerEngineError.unsupportedMedia
    }
}

nonisolated private final class HLSRemoteRangePreparedCandidate: @unchecked Sendable {
    let sourceURL: URL
    let sourceIndex: Int
    let task: URLSessionDataTask
    let handler: HLSRemoteRangeStreamHandler
    let cacheCollector: VideoRangeStreamCacheCollector?
    let range: HTTPByteRange
    private(set) var startupChunkSize: Int
    private(set) var transform: HLSMediaSegmentTransform?
    private(set) var firstChunkElapsedMilliseconds: Double = 0
    private(set) var firstOutboundChunk = Data()
    private(set) var receivedByteCount = 0
    private(set) var firstByteCount = 0
    private(set) var firstByteElapsedMilliseconds: Double = 0
    private(set) var firstByteAt: CFTimeInterval = 0
    var finishedByteCount = 0
    private var iterator: AsyncThrowingStream<Data, Error>.Iterator
    var didApplyTransform = false
    var finishedPayload: VideoRangeStreamCachePayload?
    var keptConnectionAlive = false
    var finalSourceURL: URL?
    var resumedCount = 0
    var stalledURLs: [URL] = []
    var finalLegBytes: Int64 = 0
    init(sourceURL: URL, sourceIndex: Int, task: URLSessionDataTask, handler: HLSRemoteRangeStreamHandler,
        cacheCollector: VideoRangeStreamCacheCollector?, range: HTTPByteRange, startupChunkSize: Int = 32 * 1024,
        transform: HLSMediaSegmentTransform? = nil) {
        self.sourceURL = sourceURL
        self.sourceIndex = sourceIndex
        self.task = task
        self.handler = handler
        self.cacheCollector = cacheCollector
        self.range = range
        self.startupChunkSize = min(max(startupChunkSize, 24 * 1024), 96 * 1024)
        self.transform = transform
        self.iterator = handler.chunks.makeAsyncIterator()
    }
    func prepareFirstChunk(startupChunkSize: Int, transform: HLSMediaSegmentTransform?, startedAt: CFTimeInterval)
        async throws {
        self.startupChunkSize = min(max(startupChunkSize, 24 * 1024), 96 * 1024)
        self.transform = transform
        var chunk = Data()
        chunk.reserveCapacity(self.startupChunkSize)
        var didNotifyFirstByte = false
        while let data = try await iterator.next() {
            try Task.checkCancellation()
            if !data.isEmpty {
                receivedByteCount += data.count
                if !didNotifyFirstByte {
                    didNotifyFirstByte = true
                    firstByteCount = data.count
                    firstByteAt = CACurrentMediaTime()
                    firstByteElapsedMilliseconds = max((firstByteAt - startedAt) * 1_000, 0)
                }
            }
            try cacheCollector?.append(data)
            chunk.append(data)
            guard chunk.count >= self.startupChunkSize, let outbound = HLSRemoteRangeStreamer.resolveOutboundChunk(
                    chunk, transform: transform, didApplyTransform: &didApplyTransform, allowIncomplete: false)
            else { continue }
            firstOutboundChunk = outbound
            firstChunkElapsedMilliseconds = PlayerMetricsLog.elapsedMilliseconds(since: startedAt)
            return }
        guard !chunk.isEmpty, let outbound = HLSRemoteRangeStreamer.resolveOutboundChunk(
                chunk, transform: transform, didApplyTransform: &didApplyTransform, allowIncomplete: true)
        else { throw HLSBridgeRemoteFailure.emptyResponse(url: sourceURL, range: range) }
        firstOutboundChunk = outbound
        firstChunkElapsedMilliseconds = PlayerMetricsLog.elapsedMilliseconds(since: startedAt)
    }
    func nextChunk() async throws -> Data? {
        let data = try await iterator.next()
        receivedByteCount += data?.count ?? 0
        return data
    }
    deinit {
        HLSRemoteRangeStreamingSession.shared.cancel(task: task, handler: handler)
        cacheCollector?.cancel()
    }
}

nonisolated private final class HLSRemoteRangeTransportPreparedCandidate: @unchecked Sendable {
    let sourceURL: URL
    let sourceIndex: Int
    let startedAt: CFTimeInterval
    let stream: any HLSRemoteRangeTransportStream
    let cacheCollector: VideoRangeStreamCacheCollector?
    let range: HTTPByteRange
    let startupChunkSize: Int
    let transform: HLSMediaSegmentTransform?
    private(set) var firstOutboundChunk = Data()
    private(set) var firstByteCount = 0
    private(set) var firstByteElapsedMilliseconds: Double = 0
    private(set) var firstByteAt: CFTimeInterval = 0
    private var iterator: AsyncThrowingStream<Data, Error>.Iterator
    var didApplyTransform = false

    init(
        sourceURL: URL, sourceIndex: Int, startedAt: CFTimeInterval, stream: any HLSRemoteRangeTransportStream,
        cacheCollector: VideoRangeStreamCacheCollector?, range: HTTPByteRange, startupChunkSize: Int,
        transform: HLSMediaSegmentTransform?
    ) {
        self.sourceURL = sourceURL
        self.sourceIndex = sourceIndex
        self.startedAt = startedAt
        self.stream = stream
        self.cacheCollector = cacheCollector
        self.range = range
        self.startupChunkSize = min(max(startupChunkSize, 24 * 1024), 96 * 1024)
        self.transform = transform
        self.iterator = stream.chunks.makeAsyncIterator()
    }

    func prepareFirstChunk() async throws {
        var chunk = Data()
        chunk.reserveCapacity(startupChunkSize)
        var didNotifyFirstByte = false
        while let rawData = try await iterator.next() {
            try Task.checkCancellation()
            guard !rawData.isEmpty else { continue }
            let remaining = Int(range.length) - chunk.count
            if remaining <= 0 { break }
            let data = rawData.count > remaining ? Data(rawData.prefix(remaining)) : rawData
            if !didNotifyFirstByte {
                didNotifyFirstByte = true
                firstByteCount = data.count
                firstByteAt = CACurrentMediaTime()
                firstByteElapsedMilliseconds = max((firstByteAt - startedAt) * 1_000, 0)
            }
            try cacheCollector?.append(data)
            chunk.append(data)
            guard chunk.count >= startupChunkSize,
                let outbound = HLSRemoteRangeStreamer.resolveOutboundChunk(
                    chunk, transform: transform, didApplyTransform: &didApplyTransform, allowIncomplete: false)
            else { continue }
            firstOutboundChunk = outbound
            return
        }
        guard !chunk.isEmpty,
            let outbound = HLSRemoteRangeStreamer.resolveOutboundChunk(
                chunk, transform: transform, didApplyTransform: &didApplyTransform, allowIncomplete: true)
        else { throw HLSBridgeRemoteFailure.emptyResponse(url: sourceURL, range: range) }
        firstOutboundChunk = outbound
    }

    func nextChunk() async throws -> Data? {
        try await iterator.next()
    }

    deinit {
        stream.cancel()
        cacheCollector?.cancel()
    }
}

nonisolated enum PlaybackRangeStreamingSessionCoordinator {
    static func refreshForNetworkPathChange() {
        HLSRemoteRangeStreamingSession.shared.refreshForNetworkPathChange()
        HLSTransferPaceMeter.shared.reset()
        HLSRequestPriorityScheduler.shared.updateConfiguration(.forEnvironment(.current))
    }
}

nonisolated private final class HLSRemoteRangeStreamingSession: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private struct State: @unchecked Sendable {
        var session: URLSession?
        var handlers: [ObjectIdentifier: HLSRemoteRangeStreamHandler] = [:]
    }
    static let shared = HLSRemoteRangeStreamingSession()
    private let delegateQueue: OperationQueue
    private let state = OSAllocatedUnfairLock(initialState: State())
    private override init() {
        delegateQueue = OperationQueue()
        // URLSessionDataDelegate requires a serial delegateQueue so didReceive(data:)
        // chunks and didCompleteWithError are strictly ordered per task.
        delegateQueue.maxConcurrentOperationCount = 1
        delegateQueue.qualityOfService = .userInitiated
        super.init()
        let initialSession = URLSession(
            configuration: BiliURLSessionFactory.makePlaybackStreamingConfiguration(), delegate: self,
            delegateQueue: delegateQueue)
        state.withLock { $0.session = initialSession }
    }
    func start(request: URLRequest) -> (task: URLSessionDataTask, handler: HLSRemoteRangeStreamHandler) {
        let handler = HLSRemoteRangeStreamHandler()
        let task = state.withLock { s -> URLSessionDataTask in
            let activeSession: URLSession
            if let existing = s.session {
                activeSession = existing
            } else {
                let created = URLSession(
                    configuration: BiliURLSessionFactory.makePlaybackStreamingConfiguration(), delegate: self,
                    delegateQueue: delegateQueue)
                s.session = created
                activeSession = created
            }
            let task = activeSession.dataTask(with: request)
            s.handlers[ObjectIdentifier(task)] = handler
            return task
        }
        task.resume()
        return (task, handler)
    }
    /// Atomically detaches the handler, cancels the URLSessionTask, and immediately finishes
    /// both `response()` and `chunks` with `CancellationError` so awaiting coroutines never
    /// deadlock when `didCompleteWithError` arrives after detachment.
    func cancel(task: URLSessionTask, handler fallbackHandler: HLSRemoteRangeStreamHandler? = nil) {
        let removedHandler = state.withLock { $0.handlers.removeValue(forKey: ObjectIdentifier(task)) }
        task.cancel()
        (removedHandler ?? fallbackHandler)?.complete(error: CancellationError())
    }
    func finish(task: URLSessionTask) {
        state.withLock { $0.handlers[ObjectIdentifier(task)] = nil }
    }
    func refreshForNetworkPathChange() {
        let newSession = URLSession(
            configuration: BiliURLSessionFactory.makePlaybackStreamingConfiguration(), delegate: self,
            delegateQueue: delegateQueue)
        let oldSession = state.withLock { s -> URLSession? in
            let previous = s.session
            s.session = newSession
            return previous
        }
        oldSession?.finishTasksAndInvalidate()
    }
    func urlSession(_: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let handler = handler(for: dataTask) else {
            completionHandler(.cancel)
            return }
        handler.receive(response: response)
        completionHandler(.allow)
    }
    func urlSession(_: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        handler(for: dataTask)?.receive(data: data)
    }
    func urlSession(_: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        popHandler(for: task)?.complete(error: error)
    }
    private func handler(for task: URLSessionTask) -> HLSRemoteRangeStreamHandler? {
        state.withLock { $0.handlers[ObjectIdentifier(task)] }
    }
    private func popHandler(for task: URLSessionTask) -> HLSRemoteRangeStreamHandler? {
        state.withLock { $0.handlers.removeValue(forKey: ObjectIdentifier(task)) }
    }
}

nonisolated private final class HLSRemoteRangeStreamHandler: Sendable {
    private struct State: Sendable {
        var responseContinuation: CheckedContinuation<URLResponse, Error>?
        var responseResult: Result<URLResponse, Error>?
        var didFinishChunks = false
    }
    let chunks: AsyncThrowingStream<Data, Error>
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let chunkContinuation: AsyncThrowingStream<Data, Error>.Continuation
    init() {
        var continuation: AsyncThrowingStream<Data, Error>.Continuation?
        self.chunks = AsyncThrowingStream(Data.self, bufferingPolicy: .unbounded) { continuation = $0 }
        self.chunkContinuation = continuation!
    }
    func response() async throws -> URLResponse {
        try await withCheckedThrowingContinuation { continuation in
            let resolved = state.withLock { s -> Result<URLResponse, Error>? in
                if let responseResult = s.responseResult { return responseResult }
                s.responseContinuation = continuation
                return nil
            }
            if let resolved {
                continuation.resume(with: resolved)
            }
        }
    }
    func receive(response: URLResponse) { completeResponse(.success(response)) }
    func receive(data: Data) { chunkContinuation.yield(data) }
    func complete(error: Error?) {
        let (pendingResponse, shouldFinishChunks) = state.withLock {
            s -> ((CheckedContinuation<URLResponse, Error>, Result<URLResponse, Error>)?, Bool) in
            var pending: (CheckedContinuation<URLResponse, Error>, Result<URLResponse, Error>)?
            if s.responseResult == nil {
                let result: Result<URLResponse, Error> =
                    error.map { .failure($0) } ?? .failure(PlayerEngineError.unsupportedMedia)
                s.responseResult = result
                if let continuation = s.responseContinuation {
                    s.responseContinuation = nil
                    pending = (continuation, result)
                }
            }
            let finishChunks: Bool
            if !s.didFinishChunks {
                s.didFinishChunks = true
                finishChunks = true
            } else {
                finishChunks = false
            }
            return (pending, finishChunks)
        }
        if let pendingResponse {
            pendingResponse.0.resume(with: pendingResponse.1)
        }
        if shouldFinishChunks {
            if let error {
                chunkContinuation.finish(throwing: error)
            } else {
                chunkContinuation.finish()
            }
        }
    }
    private func completeResponse(_ result: Result<URLResponse, Error>) {
        let continuation = state.withLock { s -> CheckedContinuation<URLResponse, Error>? in
            guard s.responseResult == nil else { return nil }
            s.responseResult = result
            let pending = s.responseContinuation
            s.responseContinuation = nil
            return pending
        }
        continuation?.resume(with: result)
    }
}

enum VideoRangeStreamCachePayload: Sendable {
    case data(Data)
    case file(URL)
    nonisolated var byteCount: Int {
        switch self {
        case .data(let data): data.count
        case .file(let url): (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        }
    }
    nonisolated func loadData() throws -> Data {
        switch self {
        case .data(let data): data
        case .file(let url): try Data(contentsOf: url, options: .mappedIfSafe)
        }
    }
    nonisolated func cleanup() {
        if case .file(let url) = self { try? FileManager.default.removeItem(at: url) }
    }
}

nonisolated final class VideoRangeStreamCacheCollector: Sendable {
    private struct State: @unchecked Sendable {
        var data: Data?
        var handle: FileHandle?
        var isFinished = false
    }
    private let fileURL: URL?
    private let state: OSAllocatedUnfairLock<State>
    init?(range: HTTPByteRange, cacheLimit: Int64) {
        guard range.length <= cacheLimit else { return nil }
        if range.length > 1_500_000 {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
                "cc.bili.hls-stream-cache", isDirectory: true)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let candidateURL = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension("tmp")
            FileManager.default.createFile(atPath: candidateURL.path, contents: nil)
            if let handle = try? FileHandle(forWritingTo: candidateURL) {
                self.fileURL = candidateURL
                self.state = OSAllocatedUnfairLock(initialState: State(data: nil, handle: handle))
            } else {
                self.fileURL = nil
                self.state = OSAllocatedUnfairLock(initialState: State(data: Data(), handle: nil))
            }
        } else {
            self.fileURL = nil
            var buffer = Data()
            buffer.reserveCapacity(Int(range.length))
            self.state = OSAllocatedUnfairLock(initialState: State(data: buffer, handle: nil))
        }
    }
    func append(_ chunk: Data) throws {
        try state.withLock { s in
            guard !s.isFinished else { return }
            if let handle = s.handle {
                try handle.write(contentsOf: chunk)
            } else {
                s.data?.append(chunk)
            }
        }
    }
    func finish() throws -> VideoRangeStreamCachePayload? {
        let outcome = state.withLock { s -> (handle: FileHandle?, data: Data?)? in
            guard !s.isFinished else { return nil }
            s.isFinished = true
            let handle = s.handle
            s.handle = nil
            let data = s.data
            s.data = nil
            return (handle, data)
        }
        guard let outcome else { return nil }
        if let handle = outcome.handle {
            try handle.close()
        }
        return fileURL.map { .file($0) } ?? outcome.data.map { .data($0) }
    }
    func cancel() {
        let cleanup = state.withLock { s -> (shouldCleanup: Bool, handle: FileHandle?) in
            guard !s.isFinished else { return (false, nil) }
            s.isFinished = true
            let handle = s.handle
            s.handle = nil
            s.data = nil
            return (true, handle)
        }
        guard cleanup.shouldCleanup else { return }
        try? cleanup.handle?.close()
        if let fileURL { try? FileManager.default.removeItem(at: fileURL) }
    }
    deinit { cancel() }
}
