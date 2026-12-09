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
            attempts: 2, smallRangeTimeout: 1.6, largeRangeTimeout: 2.4, retryDelayNanoseconds: 90_000_000,
            firstFallbackDelayNanoseconds: 55_000_000, additionalFallbackDelayNanoseconds: 45_000_000)
    }
    nonisolated static func startupIndex(urlCount: Int) -> HLSRemoteByteRangeRequestPolicy {
        urlCount > 1 ? HLSRemoteByteRangeRequestPolicy(
                attempts: 1, smallRangeTimeout: 0.78, largeRangeTimeout: 1.05, retryDelayNanoseconds: 0,
                firstFallbackDelayNanoseconds: 18_000_000, additionalFallbackDelayNanoseconds: 22_000_000)
            : HLSRemoteByteRangeRequestPolicy(
                attempts: 2, smallRangeTimeout: 0.85, largeRangeTimeout: 1.1, retryDelayNanoseconds: 45_000_000,
                firstFallbackDelayNanoseconds: 55_000_000, additionalFallbackDelayNanoseconds: 45_000_000)
    }
    nonisolated static func cellularStartupIndex(urlCount: Int) -> HLSRemoteByteRangeRequestPolicy {
        guard urlCount > 1 else { return startupIndex(urlCount: urlCount) }
        return HLSRemoteByteRangeRequestPolicy(
            attempts: 1, smallRangeTimeout: 0.78, largeRangeTimeout: 1.05, retryDelayNanoseconds: 0,
            firstFallbackDelayNanoseconds: 220_000_000, additionalFallbackDelayNanoseconds: 180_000_000)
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
            fetchStrategy: .sequential, remoteRequestPolicy: .startupIndex(urlCount: urlCount))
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

nonisolated final class HLSProxyFailureStore: @unchecked Sendable {
    private let lock = NSLock()
    nonisolated(unsafe) private var value: (reason: HLSBridgeFailureReason, date: Date)?
    nonisolated func record(_ error: Error, now: Date = Date()) {
        record(HLSBridgeRemoteFailure.reason(for: error), now: now)
    }
    nonisolated func record(_ reason: HLSBridgeFailureReason, now: Date = Date()) {
        lock.lock()
        value = (reason, now)
        lock.unlock()
    }
    nonisolated func recentReason(maxAge: TimeInterval = 12, now: Date = Date()) -> HLSBridgeFailureReason? {
        lock.lock()
        defer { lock.unlock() }
        guard let value, now.timeIntervalSince(value.date) <= maxAge else { return nil }
        return value.reason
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

enum HLSRemoteRangeStreamer {
    struct StreamResult: Sendable {
        let cachePayload: VideoRangeStreamCachePayload?
        let keptConnectionAlive: Bool
        let bytesReceived: Int
    }
    struct HedgedStreamResult: Sendable {
        let sourceURL: URL
        let sourceIndex: Int
        let cachePayload: VideoRangeStreamCachePayload?
        let keptConnectionAlive: Bool
        let bytesReceived: Int
        let firstChunkElapsedMilliseconds: Double
    }
    private nonisolated static func makeRangeRequest(url: URL, range: HTTPByteRange, headers: [String: String]
    ) -> URLRequest {
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.timeoutInterval = range.length > 1_500_000 ? 3.2 : 2.0
        headers.forEach { request.setValue($0.value, forHTTPHeaderField: $0.key) }
        request.setValue("bytes=\(range.start)-\(range.endInclusive)", forHTTPHeaderField: "Range")
        return request
    }
    nonisolated static func stream(
        range: HTTPByteRange, from url: URL, headers: [String: String], responseHeader: Data, connection: NWConnection,
        cacheLimit: Int64, startupChunkSize: Int = 32 * 1024, transform: HLSMediaSegmentTransform? = nil,
        closesConnection: Bool = true,
        onFirstByteReceived: (@Sendable (URL, Int, Double, CFTimeInterval) -> Void)? = nil,
        onFirstChunkSent: (@Sendable (Int) async -> Void)? = nil) async throws -> StreamResult {
        let request = makeRangeRequest(url: url, range: range, headers: headers)
        let requestStart = CACurrentMediaTime()
        let stream = HLSRemoteRangeStreamingSession.shared.start(request: request)
        defer { HLSRemoteRangeStreamingSession.shared.finish(task: stream.task) }
        let response: URLResponse
        do { response = try await stream.handler.response() } catch let error as URLError {
            throw HLSBridgeRemoteFailure.urlSession(error, url: url, range: range)
        }
        try HLSRemoteRangeResponseValidator.validate(response, requestedRange: range, url: url)
        let cacheCollector = VideoRangeStreamCacheCollector(range: range, cacheLimit: cacheLimit)
        var didStartResponse = false
        var totalBodyBytesSent: Int64 = 0
        var didNotifyFirstByte = false
        var receivedBytes = 0
        do {
            let chunkSize = min(max(startupChunkSize, 24 * 1024), 96 * 1024)
            var chunk = Data()
            var didNotifyFirstChunk = false
            var didApplyTransform = false
            chunk.reserveCapacity(chunkSize)
            for try await data in stream.handler.chunks {
                try Task.checkCancellation()
                if !data.isEmpty {
                    receivedBytes += data.count
                    #if DEBUG
                        if !didNotifyFirstByte {
                            didNotifyFirstByte = true
                            let firstByteAt = CACurrentMediaTime()
                            onFirstByteReceived?(
                                url, data.count, max((firstByteAt - requestStart) * 1_000, 0), firstByteAt)
                        }
                    #endif
                }
                try cacheCollector?.append(data)
                chunk.append(data)
                if chunk.count >= chunkSize, let outboundChunk = resolveOutboundChunk(
                        chunk, transform: transform, didApplyTransform: &didApplyTransform, allowIncomplete: false) {
                    if !didStartResponse {
                        try await send(responseHeader, to: connection)
                        didStartResponse = true
                    }
                    try await send(outboundChunk, to: connection)
                    totalBodyBytesSent += Int64(outboundChunk.count)
                    if !didNotifyFirstChunk {
                        didNotifyFirstChunk = true
                        await onFirstChunkSent?(outboundChunk.count)
                    }
                    chunk.removeAll(keepingCapacity: true)
                }
            }
            if !chunk.isEmpty, let outboundChunk = resolveOutboundChunk(
                    chunk, transform: transform, didApplyTransform: &didApplyTransform, allowIncomplete: true) {
                if !didStartResponse {
                    try await send(responseHeader, to: connection)
                    didStartResponse = true
                }
                try await send(outboundChunk, to: connection)
                totalBodyBytesSent += Int64(outboundChunk.count)
                if !didNotifyFirstChunk {
                    didNotifyFirstChunk = true
                    await onFirstChunkSent?(outboundChunk.count)
                }
            }
            guard didNotifyFirstChunk else { throw HLSBridgeRemoteFailure.emptyResponse(url: url, range: range) }
        } catch {
            stream.task.cancel()
            cacheCollector?.cancel()
            guard didStartResponse else { throw error }
            connection.cancel()
            throw HLSRangeStreamError.responseAlreadyStarted(error)
        }
        _ = (requestStart, didNotifyFirstByte)
        let keptConnectionAlive = !closesConnection && totalBodyBytesSent == range.length
        if !keptConnectionAlive { connection.cancel() }
        return StreamResult(cachePayload: try cacheCollector?.finish(), keptConnectionAlive: keptConnectionAlive,
            bytesReceived: receivedBytes)
    }
    nonisolated static func streamHedged(
        range: HTTPByteRange, from urls: [URL], headers: [String: String], responseHeader: Data,
        connection: NWConnection, cacheLimit: Int64, startupChunkSize: Int = 32 * 1024,
        transform: HLSMediaSegmentTransform? = nil, closesConnection: Bool = true, hedgeDelayNanoseconds: UInt64,
        onFirstByteReceived: (@Sendable (URL, Int, Double, CFTimeInterval) -> Void)? = nil,
        onFirstChunkSent: (@Sendable (Int) async -> Void)? = nil) async throws -> HedgedStreamResult {
        let sourceURLs = urls.removingDuplicates()
        guard let firstURL = sourceURLs.first else { throw PlayerEngineError.unsupportedMedia }
        guard sourceURLs.count > 1 else {
            let start = CACurrentMediaTime()
            let result = try await stream(
                range: range, from: firstURL, headers: headers, responseHeader: responseHeader, connection: connection,
                cacheLimit: cacheLimit, startupChunkSize: startupChunkSize, transform: transform,
                closesConnection: closesConnection, onFirstByteReceived: onFirstByteReceived,
                onFirstChunkSent: onFirstChunkSent)
            return HedgedStreamResult(sourceURL: firstURL, sourceIndex: 0, cachePayload: result.cachePayload,
                keptConnectionAlive: result.keptConnectionAlive, bytesReceived: result.bytesReceived,
                firstChunkElapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: start))
        }
        let candidate = try await withThrowingTaskGroup(of: Result<HLSRemoteRangePreparedCandidate, Error>.self
        ) { group -> HLSRemoteRangePreparedCandidate in
            for (index, url) in sourceURLs.enumerated() {
                group.addTask(priority: .userInitiated) {
                    do {
                        if index > 0 {
                            try await Task.sleep(nanoseconds: hedgeDelayNanoseconds + UInt64(index - 1) * 40_000_000)
                        }
                        return .success(try await prepareCandidate(
                                range: range, url: url, sourceIndex: index, headers: headers, cacheLimit: cacheLimit,
                                startupChunkSize: startupChunkSize, transform: transform))
                    } catch { return .failure(error) }
                }
            }
            var lastError: Error?
            while let candidateResult = try await group.next() {
                switch candidateResult {
                case .success(let candidate): group.cancelAll()
                    #if DEBUG
                        onFirstByteReceived?(
                            candidate.sourceURL, candidate.firstByteCount, candidate.firstByteElapsedMilliseconds,
                            candidate.firstByteAt)
                    #endif
                    do {
                        let payload = try await finishCandidate(
                            candidate, responseHeader: responseHeader, connection: connection,
                            closesConnection: closesConnection, onFirstChunkSent: onFirstChunkSent)
                        candidate.finishedPayload = payload.cachePayload
                        candidate.keptConnectionAlive = payload.keptConnectionAlive
                        candidate.finishedByteCount = payload.bytesReceived
                        return candidate
                    } catch { lastError = error }
                case .failure(let error): lastError = error
                }
            }
            throw lastError ?? PlayerEngineError.unsupportedMedia
        }
        return HedgedStreamResult(sourceURL: candidate.sourceURL, sourceIndex: candidate.sourceIndex,
            cachePayload: candidate.finishedPayload, keptConnectionAlive: candidate.keptConnectionAlive,
            bytesReceived: candidate.finishedByteCount,
            firstChunkElapsedMilliseconds: candidate.firstChunkElapsedMilliseconds)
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
                } onCancel: { stream.task.cancel() }
            } catch let error as URLError { throw HLSBridgeRemoteFailure.urlSession(error, url: url, range: range) }
            try HLSRemoteRangeResponseValidator.validate(response, requestedRange: range, url: url)
            let candidate = HLSRemoteRangePreparedCandidate(
                sourceURL: url, sourceIndex: sourceIndex, task: stream.task, handler: stream.handler,
                cacheCollector: VideoRangeStreamCacheCollector(range: range, cacheLimit: cacheLimit), range: range)
            try await candidate.prepareFirstChunk(
                startupChunkSize: startupChunkSize, transform: transform, startedAt: requestStart)
            return candidate
        } catch {
            stream.task.cancel()
            HLSRemoteRangeStreamingSession.shared.finish(task: stream.task)
            throw error
        }
    }
    private nonisolated static func finishCandidate(
        _ candidate: HLSRemoteRangePreparedCandidate, responseHeader: Data, connection: NWConnection,
        closesConnection: Bool, onFirstChunkSent: (@Sendable (Int) async -> Void)?) async throws -> StreamResult {
        var didStartResponse = false
        var totalBodyBytesSent: Int64 = 0
        do {
            try await send(responseHeader, to: connection)
            didStartResponse = true
            try await send(candidate.firstOutboundChunk, to: connection)
            totalBodyBytesSent += Int64(candidate.firstOutboundChunk.count)
            await onFirstChunkSent?(candidate.firstOutboundChunk.count)
            var chunk = Data()
            let chunkSize = candidate.startupChunkSize
            chunk.reserveCapacity(chunkSize)
            while let data = try await candidate.nextChunk() {
                try Task.checkCancellation()
                try candidate.cacheCollector?.append(data)
                chunk.append(data)
                if chunk.count >= chunkSize, let outboundChunk = resolveOutboundChunk(
                        chunk, transform: candidate.transform, didApplyTransform: &candidate.didApplyTransform,
                        allowIncomplete: false) {
                    try await send(outboundChunk, to: connection)
                    totalBodyBytesSent += Int64(outboundChunk.count)
                    chunk.removeAll(keepingCapacity: true)
                }
            }
            if !chunk.isEmpty, let outboundChunk = resolveOutboundChunk(
                    chunk, transform: candidate.transform, didApplyTransform: &candidate.didApplyTransform,
                    allowIncomplete: true) {
                try await send(outboundChunk, to: connection)
                totalBodyBytesSent += Int64(outboundChunk.count)
            }
            let keptConnectionAlive = !closesConnection && totalBodyBytesSent == candidate.range.length
            if !keptConnectionAlive { connection.cancel() }
            return StreamResult(
                cachePayload: try candidate.cacheCollector?.finish(), keptConnectionAlive: keptConnectionAlive,
                bytesReceived: candidate.receivedByteCount)
        } catch {
            candidate.task.cancel()
            candidate.cacheCollector?.cancel()
            if didStartResponse {
                connection.cancel()
                throw HLSRangeStreamError.responseAlreadyStarted(error)
            }
            throw error
        }
    }
    private nonisolated static func send(_ data: Data, to connection: NWConnection) async throws {
        guard !data.isEmpty else { return }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                    if let error { continuation.resume(throwing: error) } else { continuation.resume() }
                })
        }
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
        task.cancel()
        HLSRemoteRangeStreamingSession.shared.finish(task: task)
        cacheCollector?.cancel()
    }
}

nonisolated enum PlaybackRangeStreamingSessionCoordinator {
    static func refreshForNetworkPathChange() { HLSRemoteRangeStreamingSession.shared.refreshForNetworkPathChange() }
}

nonisolated private final class HLSRemoteRangeStreamingSession: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    static let shared = HLSRemoteRangeStreamingSession()
    private let lock = NSLock()
    private let delegateQueue: OperationQueue
    private var session: URLSession!
    private var handlers: [ObjectIdentifier: HLSRemoteRangeStreamHandler] = [:]
    private override init() {
        delegateQueue = OperationQueue()
        delegateQueue.maxConcurrentOperationCount = 2
        delegateQueue.qualityOfService = .userInitiated
        super.init()
        session = URLSession(configuration: BiliURLSessionFactory.makePlaybackStreamingConfiguration(), delegate: self,
            delegateQueue: delegateQueue)
    }
    func start(request: URLRequest) -> (task: URLSessionDataTask, handler: HLSRemoteRangeStreamHandler) {
        let handler = HLSRemoteRangeStreamHandler()
        lock.lock()
        let task = session!.dataTask(with: request)
        handlers[ObjectIdentifier(task)] = handler
        lock.unlock()
        task.resume()
        return (task, handler)
    }
    func finish(task: URLSessionTask) {
        lock.lock()
        handlers[ObjectIdentifier(task)] = nil
        lock.unlock()
    }
    func refreshForNetworkPathChange() {
        lock.lock()
        let oldSession = session!
        session = URLSession(configuration: BiliURLSessionFactory.makePlaybackStreamingConfiguration(), delegate: self,
            delegateQueue: delegateQueue)
        lock.unlock()
        oldSession.finishTasksAndInvalidate()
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
        handler(for: task)?.complete(error: error)
        finish(task: task)
    }
    private func handler(for task: URLSessionTask) -> HLSRemoteRangeStreamHandler? {
        lock.lock()
        defer { lock.unlock() }
        return handlers[ObjectIdentifier(task)]
    }
}

nonisolated private final class HLSRemoteRangeStreamHandler: @unchecked Sendable {
    let chunks: AsyncThrowingStream<Data, Error>
    private let lock = NSLock()
    private let chunkContinuation: AsyncThrowingStream<Data, Error>.Continuation
    private var responseContinuation: CheckedContinuation<URLResponse, Error>?
    private var responseResult: Result<URLResponse, Error>?
    init() {
        var continuation: AsyncThrowingStream<Data, Error>.Continuation?
        self.chunks = AsyncThrowingStream(Data.self, bufferingPolicy: .unbounded) { continuation = $0 }
        self.chunkContinuation = continuation!
    }
    func response() async throws -> URLResponse {
        try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            if let responseResult {
                lock.unlock()
                continuation.resume(with: responseResult)
                return }
            responseContinuation = continuation
            lock.unlock()
        }
    }
    func receive(response: URLResponse) { completeResponse(.success(response)) }
    func receive(data: Data) { chunkContinuation.yield(data) }
    func complete(error: Error?) {
        if let error {
            completeResponse(.failure(error))
            chunkContinuation.finish(throwing: error)
        } else {
            completeResponse(.failure(PlayerEngineError.unsupportedMedia))
            chunkContinuation.finish()
        }
    }
    private func completeResponse(_ result: Result<URLResponse, Error>) {
        lock.lock()
        guard responseResult == nil else {
            lock.unlock()
            return }
        responseResult = result
        let continuation = responseContinuation
        responseContinuation = nil
        lock.unlock()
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

nonisolated final class VideoRangeStreamCacheCollector: @unchecked Sendable {
    private let fileURL: URL?
    private var data: Data?
    private var handle: FileHandle?
    private var isFinished = false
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
                self.handle = handle
                self.data = nil
            } else {
                self.fileURL = nil
                self.handle = nil
                self.data = Data()
            }
        } else {
            self.fileURL = nil
            self.handle = nil
            var buffer = Data()
            buffer.reserveCapacity(Int(range.length))
            self.data = buffer
        }
    }
    func append(_ chunk: Data) throws {
        if let handle { try handle.write(contentsOf: chunk) } else { data?.append(chunk) }
    }
    func finish() throws -> VideoRangeStreamCachePayload? {
        guard !isFinished else { return nil }
        isFinished = true
        if let handle {
            try handle.close()
            self.handle = nil
        }
        return fileURL.map { .file($0) } ?? data.map { .data($0) }
    }
    func cancel() {
        guard !isFinished else { return }
        isFinished = true
        try? handle?.close()
        handle = nil
        if let fileURL { try? FileManager.default.removeItem(at: fileURL) }
        data = nil
    }
    deinit { cancel() }
}
