import CryptoKit
import Foundation
import Network
import OSLog
import QuartzCore
import UIKit
import os

nonisolated struct PlayURLCacheKey: Hashable, Sendable {
    let bvid: String
    let cid, requestedQuality: Int
    let audioLanguage, fnval, fnver, platform: String
}

nonisolated struct PlayURLCacheLoginScope: Hashable, Sendable {
    let isLoggedIn: Bool
    let userMID: Int?
    let guestModeEnabled: Bool
    let credentialVersion: Int
    init(isLoggedIn: Bool, userMID: Int?, guestModeEnabled: Bool, credentialVersion: Int = 0) {
        self.isLoggedIn = isLoggedIn
        self.userMID = userMID
        self.guestModeEnabled = guestModeEnabled
        self.credentialVersion = credentialVersion
    }
}

nonisolated struct PlayURLCacheStatistics: Sendable {
    let count, capacity, hits, misses, stores, evictions, invalidations: Int
}

extension PlayURLData {
    nonisolated var playbackMediaURLStrings: Set<String> {
        var urls = Set<String>()
        func append(_ value: String?) {
            if let value, URL(string: value) != nil { urls.insert(value) }
        }
        durl?.forEach {
            append($0.url)
            $0.backupURL?.forEach(append)
        }
        dash?.video?.forEach {
            append($0.baseURL)
            $0.backupURL?.forEach(append)
        }
        dash?.audio?.forEach {
            append($0.baseURL)
            $0.backupURL?.forEach(append)
        }
        return urls
    }
}

nonisolated enum PlayURLMediaExpiration {
    static let safetyMargin: TimeInterval = 90
    static let minimumReusableLifetime: TimeInterval = 15
    static func expirationDate(for data: PlayURLData, storedAt: Date, fallbackTTL: TimeInterval) -> Date {
        let fallbackExpiration = storedAt.addingTimeInterval(fallbackTTL)
        guard let mediaExpiration = earliestMediaURLExpirationDate(in: data) else { return fallbackExpiration }
        return min(fallbackExpiration, mediaExpiration.addingTimeInterval(-safetyMargin))
    }
    static func usesMediaURLExpiration(for data: PlayURLData) -> Bool {
        earliestMediaURLExpirationDate(in: data) != nil
    }
    static func isReusable(expirationDate: Date, now: Date = Date()) -> Bool {
        expirationDate.timeIntervalSince(now) > minimumReusableLifetime
    }
    private static func earliestMediaURLExpirationDate(in data: PlayURLData) -> Date? {
        var earliest: TimeInterval?
        for urlString in data.playbackMediaURLStrings {
            guard let ts = expirationTimestamp(in: urlString) else { continue }
            if let current = earliest {
                if ts < current { earliest = ts }
            } else {
                earliest = ts
            }
        }
        return earliest.map(Date.init(timeIntervalSince1970:))
    }
    private static func expirationTimestamp(in urlString: String) -> TimeInterval? {
        guard let qIndex = urlString.firstIndex(of: "?") else { return nil }
        let queryStart = urlString.index(after: qIndex)
        let queryEnd = urlString[queryStart...].firstIndex(of: "#") ?? urlString.endIndex
        let query = urlString[queryStart..<queryEnd]
        var cursor = query.startIndex
        while cursor < query.endIndex {
            let nextAmp = query[cursor...].firstIndex(of: "&") ?? query.endIndex
            let pair = query[cursor..<nextAmp]
            if let eq = pair.firstIndex(of: "=") {
                let rawKey = pair[..<eq]
                let allowsHex: Bool
                let isMatch: Bool
                if asciiEqualsLowercase(rawKey, "deadline") || asciiEqualsLowercase(rawKey, "expires")
                    || asciiEqualsLowercase(rawKey, "expire") || asciiEqualsLowercase(rawKey, "expiration")
                {
                    isMatch = true
                    allowsHex = false
                } else if asciiEqualsLowercase(rawKey, "wstime") {
                    isMatch = true
                    allowsHex = true
                } else {
                    isMatch = false
                    allowsHex = false
                }
                if isMatch {
                    let value = pair[pair.index(after: eq)...]
                    if let ts = timestamp(from: value, allowsHex: allowsHex) { return ts }
                }
            }
            cursor = nextAmp < query.endIndex ? query.index(after: nextAmp) : query.endIndex
        }
        return nil
    }
    @inline(__always) private static func asciiEqualsLowercase(_ lhs: Substring, _ target: StaticString) -> Bool {
        let utf8 = lhs.utf8
        guard utf8.count == target.utf8CodeUnitCount else { return false }
        var idx = utf8.startIndex
        return target.withUTF8Buffer { targetBytes in
            for t in targetBytes {
                var b = utf8[idx]
                if b >= 0x41 && b <= 0x5A { b &+= 32 }
                if b != t { return false }
                utf8.formIndex(after: &idx)
            }
            return true
        }
    }
    private static func timestamp(from rawValue: Substring, allowsHex: Bool) -> TimeInterval? {
        var s = rawValue.startIndex
        var e = rawValue.endIndex
        while s < e && (rawValue[s] == " " || rawValue[s] == "\t") { s = rawValue.index(after: s) }
        while e > s {
            let p = rawValue.index(before: e)
            if rawValue[p] == " " || rawValue[p] == "\t" { e = p } else { break }
        }
        guard s < e else { return nil }
        let trimmed = rawValue[s..<e]
        guard let intVal = (allowsHex ? Int64(trimmed, radix: 16) : nil) ?? Int64(trimmed) else { return nil }
        let seconds = intVal > 10_000_000_000 ? TimeInterval(intVal) / 1000 : TimeInterval(intVal)
        return (seconds > 1_500_000_000 && seconds < 4_102_444_800) ? seconds : nil
    }
}

actor PlayURLCache {
    static let shared = PlayURLCache()
    private struct Entry {
        let data: PlayURLData
        let scope: PlayURLCacheLoginScope
        let storedAt, expiresAt: Date
        let usesMediaURLExpiration: Bool
        var lastAccessedAt: Date
    }
    private let capacity: Int
    private let ttl: TimeInterval
    private var entries: [PlayURLCacheKey: Entry] = [:]
    private var hits = 0, misses = 0, stores = 0, evictions = 0, invalidations = 0
    init(capacity: Int = 80, ttl: TimeInterval = 10 * 60) {
        self.capacity = capacity
        self.ttl = ttl
    }
    func value(for key: PlayURLCacheKey, scope: PlayURLCacheLoginScope, requiredQuality: Int? = nil,
        allowsVerifiedLowerQualityFallback: Bool = false) -> PlayURLData? {
        trimExpired()
        let now = Date()
        guard var entry = entries[key] else {
            misses += 1
            return nil
        }
        guard entry.scope == scope, now < entry.expiresAt,
            !entry.usesMediaURLExpiration || PlayURLMediaExpiration.isReusable(expirationDate: entry.expiresAt,
                now: now)
        else {
            entries[key] = nil
            misses += 1
            return nil
        }
        if let requiredQuality, !entry.data.hasPlayableMediaQuality(requiredQuality) {
            guard allowsVerifiedLowerQualityFallback, entry.data.hasPlayableStreamPayload,
                !entry.data.shouldRefetchForPreferredQuality(requiredQuality)
            else {
                misses += 1
                return nil
            }
        }
        entry.lastAccessedAt = now
        entries[key] = entry
        hits += 1
        return entry.data
    }
    func contains(_ key: PlayURLCacheKey, scope: PlayURLCacheLoginScope, requiredQuality: Int? = nil,
        allowsVerifiedLowerQualityFallback: Bool = false) -> Bool {
        value(for: key, scope: scope, requiredQuality: requiredQuality,
            allowsVerifiedLowerQualityFallback: allowsVerifiedLowerQualityFallback) != nil
    }
    func store(_ data: PlayURLData, for key: PlayURLCacheKey, scope: PlayURLCacheLoginScope) {
        guard scope.isLoggedIn, !scope.guestModeEnabled, data.hasPlayableStreamPayload,
            data.code == nil || data.code == 0,
            !(data.quality.map { $0 <= 0 } == true && data.highestPlayableQuality <= 0)
        else { return }
        let now = Date()
        let expiresAt = PlayURLMediaExpiration.expirationDate(for: data, storedAt: now, fallbackTTL: ttl)
        let usesMediaExpiration = PlayURLMediaExpiration.usesMediaURLExpiration(for: data)
        guard !usesMediaExpiration || PlayURLMediaExpiration.isReusable(expirationDate: expiresAt, now: now) else {
            return
        }
        entries[key] = Entry(data: data, scope: scope, storedAt: now, expiresAt: expiresAt,
            usesMediaURLExpiration: usesMediaExpiration, lastAccessedAt: now)
        stores += 1
        trimIfNeeded()
    }
    func playableFallback(bvid: String, cid: Int, platform: String? = nil, scope: PlayURLCacheLoginScope)
        -> PlayURLData? {
        trimExpired()
        let candidates = entries.filter { key, entry in
            key.bvid == bvid && key.cid == cid && (platform == nil || key.platform == platform) && entry.scope == scope
                && entry.data.hasPlayableStreamPayload
        }.sorted { lhs, rhs in
            lhs.value.data.highestPlayableQuality == rhs.value.data.highestPlayableQuality
                ? lhs.value.lastAccessedAt > rhs.value.lastAccessedAt
                : lhs.value.data.highestPlayableQuality > rhs.value.data.highestPlayableQuality
        }
        guard let candidate = candidates.first else {
            misses += 1
            return nil
        }
        var entry = candidate.value
        entry.lastAccessedAt = Date()
        entries[candidate.key] = entry
        hits += 1
        return entry.data
    }
    func invalidate(bvid: String) {
        let oldCount = entries.count
        entries = entries.filter { $0.key.bvid != bvid }
        invalidations += max(0, oldCount - entries.count)
    }
    func mediaURLs(for bvid: String) -> Set<String> {
        entries.reduce(into: Set<String>()) { result, pair in
            if pair.key.bvid == bvid { result.formUnion(pair.value.data.playbackMediaURLStrings) }
        }
    }
    func invalidateForLoginStateChange() {
        invalidations += entries.count
        entries.removeAll()
    }
    func clearMemoryCache() {
        evictions += entries.count
        entries.removeAll()
    }
    func statistics() -> PlayURLCacheStatistics {
        trimExpired()
        return PlayURLCacheStatistics(count: entries.count, capacity: capacity, hits: hits, misses: misses,
            stores: stores, evictions: evictions, invalidations: invalidations)
    }
    private func trimExpired(now: Date = Date()) {
        let oldCount = entries.count
        entries = entries.filter {
            now < $0.value.expiresAt && (!$0.value.usesMediaURLExpiration
                    || PlayURLMediaExpiration.isReusable(expirationDate: $0.value.expiresAt, now: now))
        }
        evictions += max(0, oldCount - entries.count)
    }
    private func trimIfNeeded() {
        trimExpired()
        guard entries.count > capacity else { return }
        let keptKeys = Set(entries.sorted { $0.value.lastAccessedAt > $1.value.lastAccessedAt }.prefix(capacity).map(
            \.key))
        let oldCount = entries.count
        entries = entries.filter { keptKeys.contains($0.key) }
        evictions += max(0, oldCount - entries.count)
    }
}

nonisolated enum BiliURLSessionFactory {
    static let mobileUserAgent =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 26_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Mobile/15E148 Safari/604.1"
    static let webUserAgent =
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
    static let imageUserAgent = mobileUserAgent
    static let responseCompressionHeader = "zstd, br, gzip, deflate"
    static let preconnectImageURL = URL(string: "https://i0.hdslb.com/bfs/static/jinkela/long/images/favicon.ico")!
    static let preconnectAPIURL = URL(string: "https://api.bilibili.com/")!
    static let preconnectAppAPIURL = URL(string: "https://app.bilibili.com/")!
    static let sharedMediaDownloadSession: URLSession = makeImageSession()
    private static let apiURLCache = URLCache(memoryCapacity: 32 * 1024 * 1024, diskCapacity: 96 * 1024 * 1024,
        directory: URL.cachesDirectory.appending(path: "BiliAPICache", directoryHint: .isDirectory))
    static let imageURLCache = URLCache(memoryCapacity: 32 * 1024 * 1024, diskCapacity: 512 * 1024 * 1024,
        directory: URL.cachesDirectory.appending(path: "BiliRemoteImageCache", directoryHint: .isDirectory))
    static func makeAPISession(delegate: URLSessionDelegate? = nil) -> URLSession {
        URLSession(configuration: makeAPIConfiguration(), delegate: delegate, delegateQueue: nil)
    }
    static func makeAPIConfiguration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.default
        config.requestCachePolicy = .useProtocolCachePolicy
        config.urlCache = apiURLCache
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.httpMaximumConnectionsPerHost = 10
        config.waitsForConnectivity = true
        config.networkServiceType = .responsiveData
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 40
        config.httpAdditionalHeaders = ["User-Agent": mobileUserAgent, "Accept": "application/json, text/plain, */*",
            "Accept-Encoding": responseCompressionHeader, "Accept-Language": "zh-CN,zh;q=0.9"]
        return config
    }
    static func makeImageSession() -> URLSession { URLSession(configuration: makeImageConfiguration()) }
    static func makeImageConfiguration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.default
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.urlCache = imageURLCache
        config.httpMaximumConnectionsPerHost = 12
        config.waitsForConnectivity = true
        config.networkServiceType = .responsiveData
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 24
        config.httpAdditionalHeaders = imageHeaders()
        return config
    }
    static func makePlaybackResourceSession(delegateQueue: OperationQueue? = nil) -> URLSession {
        URLSession(
            configuration: makeEphemeralConfig(
                maxConnections: 8, waits: true, serviceType: .video, requestTimeout: 12, resourceTimeout: 60,
                headers: playbackHeaders(referer: "https://www.bilibili.com/", cookieHeader: nil)),
            delegate: nil, delegateQueue: delegateQueue)
    }
    static func makePlaybackDataSession() -> URLSession {
        URLSession(configuration: makePlaybackDataConfiguration(), delegate: nil, delegateQueue: nil)
    }
    static func makePlaybackDataConfiguration() -> URLSessionConfiguration {
        makeEphemeralConfig(maxConnections: 10, serviceType: .video, requestTimeout: 8, resourceTimeout: 20,
            headers: playbackHeaders(referer: "https://www.bilibili.com/", cookieHeader: nil))
    }
    static func makePlaybackStreamingConfiguration() -> URLSessionConfiguration {
        makeEphemeralConfig(maxConnections: 8, serviceType: .video, requestTimeout: 6, resourceTimeout: 28,
            headers: playbackHeaders(referer: "https://www.bilibili.com/", cookieHeader: nil))
    }
    static func makeWebPageStreamingConfiguration() -> URLSessionConfiguration {
        let config = makeAPIConfiguration()
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.waitsForConnectivity = false
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 20
        return config
    }
    static let sharedRedirectResolutionSession: URLSession = URLSession(
        configuration: makeEphemeralConfig(
            maxConnections: 2, serviceType: .responsiveData, requestTimeout: 4, resourceTimeout: 8),
        delegate: nil, delegateQueue: nil)
    static func makePlaybackProbeSession() -> URLSession {
        URLSession(
            configuration: makeEphemeralConfig(
                maxConnections: 8, serviceType: .responsiveData, requestTimeout: 0.8, resourceTimeout: 2, headers: [
                    "User-Agent": mobileUserAgent, "Accept": "*/*", "Accept-Encoding": responseCompressionHeader,
                    "Accept-Language": "zh-CN,zh;q=0.9", "Referer": "https://www.bilibili.com/", ]),
            delegate: nil, delegateQueue: nil)
    }
    private static func makeEphemeralConfig(maxConnections: Int, waits: Bool = false,
        serviceType: NSURLRequest.NetworkServiceType, requestTimeout: TimeInterval, resourceTimeout: TimeInterval,
        headers: [String: String]? = nil) -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.httpMaximumConnectionsPerHost = maxConnections
        config.waitsForConnectivity = waits
        config.networkServiceType = serviceType
        config.timeoutIntervalForRequest = requestTimeout
        config.timeoutIntervalForResource = resourceTimeout
        if let headers { config.httpAdditionalHeaders = headers }
        return config
    }
    static func apiCacheStatistics() -> URLCacheStatistics {
        URLCacheStatistics(memoryUsage: apiURLCache.currentMemoryUsage, memoryCapacity: apiURLCache.memoryCapacity,
            diskUsage: apiURLCache.currentDiskUsage + BiliAPIResponseDiskCache.shared.currentDiskUsage,
            diskCapacity: apiURLCache.diskCapacity + BiliAPIResponseDiskCache.shared.capacityBytes)
    }
    static func clearAPIURLCache(_ cache: URLCache = apiURLCache) {
        cache.removeAllCachedResponses()
    }
    static func apiHeaders(referer: String, userAgent: String?, cookieHeader: String) -> [String: String] {
        ["User-Agent": userAgent ?? mobileUserAgent, "Referer": referer, "Origin": "https://www.bilibili.com",
            "Accept": "application/json, text/plain, */*", "Accept-Language": "zh-CN,zh;q=0.9",
            "Accept-Encoding": responseCompressionHeader, "Cookie": cookieHeader]
    }
    static func imageHeaders() -> [String: String] {
        ["Referer": "https://www.bilibili.com/", "User-Agent": imageUserAgent,
            "Accept": "image/avif,image/webp,image/apng,image/*,*/*;q=0.8", "Accept-Language": "zh-CN,zh;q=0.9"]
    }
    static func playbackHeaders(referer: String, cookieHeader: String?) -> [String: String] {
        var headers = ["User-Agent": mobileUserAgent, "Referer": referer, "Accept": "*/*",
            "Accept-Language": "zh-CN,zh;q=0.9"]
        if let cookieHeader, !cookieHeader.isEmpty { headers["Cookie"] = cookieHeader }
        return headers
    }
}

nonisolated struct BiliWebPagePlayInfoStreamResult: Sendable {
    let json: String?
    let fullPageData: Data?
    let receivedByteCount: Int
    let expectedByteCount: Int64?
    let elapsedMilliseconds: Int
}

/// The opening brace has already been consumed. JSON structural bytes cannot
/// occur inside a multibyte UTF-8 code point.
nonisolated struct JSONObjectBoundaryScanner: Sendable {
    private var depth = 1
    private var isInsideString = false
    private var isEscaped = false

    mutating func closesObject(_ byte: UInt8) -> Bool {
        if isInsideString {
            if isEscaped { isEscaped = false }
            else if byte == UInt8(ascii: "\\") { isEscaped = true }
            else if byte == UInt8(ascii: "\"") { isInsideString = false }
        } else if byte == UInt8(ascii: "\"") {
            isInsideString = true
        } else if byte == UInt8(ascii: "{") {
            depth += 1
        } else if byte == UInt8(ascii: "}") {
            depth -= 1
            return depth == 0
        }
        return false
    }
}

nonisolated struct BiliWebPagePlayInfoStreamParser: Sendable {
    static let markerStrings = ["window.__playinfo__=", "window.__playinfo__ =", "__playinfo__="]
    private static let markers = markerStrings.map { Data($0.utf8) }
    private static let maximumMarkerLength = markers.map(\.count).max() ?? 0
    private(set) var buffer = Data()
    private var markerSearchStart = 0
    private var scanIndex, objectStartIndex: Int?
    private var scanner = JSONObjectBoundaryScanner()
    private(set) var extractedJSON: String?
    mutating func append(_ chunk: Data) -> String? {
        if !chunk.isEmpty { buffer.append(chunk) }
        if let extractedJSON { return extractedJSON }
        if scanIndex == nil { locateMarker() }
        guard var index = scanIndex else { return nil }
        if objectStartIndex == nil {
            while index < buffer.count {
                if buffer[index] == UInt8(ascii: "{") {
                    objectStartIndex = index
                    index += 1
                    break
                }
                index += 1
            }
            scanIndex = index
            guard objectStartIndex != nil else { return nil }
        }
        while index < buffer.count {
            if scanner.closesObject(buffer[index]), let objectStartIndex {
                guard let json = String(data: buffer[objectStartIndex...index], encoding: .utf8) else { return nil }
                extractedJSON = json
                scanIndex = index + 1
                return json
            }
            index += 1
        }
        scanIndex = index
        return nil
    }
    private mutating func locateMarker() {
        for marker in Self.markers where buffer.count - markerSearchStart >= marker.count {
            if let range = buffer.range(of: marker, in: markerSearchStart..<buffer.endIndex) {
                scanIndex = range.upperBound
                return
            }
        }
        markerSearchStart = max(0, buffer.count - Self.maximumMarkerLength + 1)
    }
}

nonisolated final class BiliWebPagePlayInfoStreamingSession: Sendable {
    static let shared = BiliWebPagePlayInfoStreamingSession()
    private let delegate: BiliWebPagePlayInfoStreamingDelegate
    private let session: URLSession
    private init() {
        let delegate = BiliWebPagePlayInfoStreamingDelegate()
        self.delegate = delegate
        session = URLSession(configuration: BiliURLSessionFactory.makeWebPageStreamingConfiguration(),
            delegate: delegate, delegateQueue: delegate.delegateQueue)
    }
    func fetch(request: URLRequest, priority: Float = URLSessionTask.highPriority) async throws
        -> BiliWebPagePlayInfoStreamResult
    { try await delegate.fetch(session: session, request: request, priority: priority) }
}

private nonisolated final class BiliWebPagePlayInfoStreamingDelegate: NSObject, URLSessionDataDelegate,
    @unchecked Sendable {
    let delegateQueue: OperationQueue
    private let handlers = OSAllocatedUnfairLock<[Int: BiliWebPagePlayInfoStreamHandler]>(initialState: [:])
    override init() {
        delegateQueue = OperationQueue()
        delegateQueue.maxConcurrentOperationCount = 1
        delegateQueue.qualityOfService = .userInitiated
        super.init()
    }
    func fetch(session: URLSession, request: URLRequest, priority: Float) async throws
        -> BiliWebPagePlayInfoStreamResult {
        let taskBox = CancellableSessionTaskBox()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let handler = BiliWebPagePlayInfoStreamHandler(continuation: continuation)
                let task = session.dataTask(with: request)
                task.priority = priority
                handlers.withLock { $0[task.taskIdentifier] = handler }
                taskBox.bind(task)
                task.resume()
            }
        } onCancel: { taskBox.cancel() }
    }
    func urlSession(_: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let handler = handlers.withLock({ $0[dataTask.taskIdentifier] }) else {
            completionHandler(.cancel)
            return
        }
        handler.receive(response: response)
        completionHandler(.allow)
    }
    func urlSession(_: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let handler = handlers.withLock({ $0[dataTask.taskIdentifier] }) else { return }
        if handler.receive(data: data) {
            _ = handlers.withLock { $0.removeValue(forKey: dataTask.taskIdentifier) }
            dataTask.cancel()
        }
    }
    func urlSession(_: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        handlers.withLock { $0.removeValue(forKey: task.taskIdentifier) }?.complete(error: error)
    }
}

private nonisolated final class BiliWebPagePlayInfoStreamHandler: Sendable {
    private struct State: Sendable {
        var continuation: CheckedContinuation<BiliWebPagePlayInfoStreamResult, Error>?
        var parser = BiliWebPagePlayInfoStreamParser()
        var response: URLResponse?
    }
    private let startedAt = Date()
    private let state: OSAllocatedUnfairLock<State>
    init(continuation: CheckedContinuation<BiliWebPagePlayInfoStreamResult, Error>) {
        self.state = OSAllocatedUnfairLock(initialState: State(continuation: continuation))
    }
    func receive(response: URLResponse) { state.withLock { $0.response = response } }
    func receive(data: Data) -> Bool {
        let resolved: (CheckedContinuation<BiliWebPagePlayInfoStreamResult, Error>, BiliWebPagePlayInfoStreamResult)? =
            state.withLock { s in
                guard let continuation = s.continuation, let json = s.parser.append(data) else { return nil }
                s.continuation = nil
                return (continuation, makeResult(json: json, fullPageData: nil, state: s))
            }
        guard let (continuation, result) = resolved else { return false }
        continuation.resume(returning: result)
        return true
    }
    func complete(error: Error?) {
        let outcome: (CheckedContinuation<BiliWebPagePlayInfoStreamResult, Error>,
            Result<BiliWebPagePlayInfoStreamResult, Error>)? =
            state.withLock { s in
                guard let continuation = s.continuation else { return nil }
                s.continuation = nil
                if let error { return (continuation, .failure(error)) }
                guard s.response != nil else { return (continuation, .failure(URLError(.badServerResponse))) }
                let json = s.parser.append(Data())
                return (continuation, .success(makeResult(json: json, fullPageData: s.parser.buffer, state: s)))
            }
        if let (continuation, result) = outcome {
            continuation.resume(with: result)
        }
    }
    private func makeResult(json: String?, fullPageData: Data?, state s: State) -> BiliWebPagePlayInfoStreamResult {
        let expected = s.response?.expectedContentLength ?? NSURLSessionTransferSizeUnknown
        return BiliWebPagePlayInfoStreamResult(json: json, fullPageData: fullPageData,
            receivedByteCount: s.parser.buffer.count, expectedByteCount: expected > 0 ? expected : nil,
            elapsedMilliseconds: max(0, Int((Date().timeIntervalSince(startedAt) * 1_000).rounded())))
    }
}

private nonisolated final class CancellableSessionTaskBox: Sendable {
    private struct State: Sendable {
        var storedTask: URLSessionTask?
        var isCancelled = false
    }
    private let state = OSAllocatedUnfairLock(initialState: State())
    func bind(_ task: URLSessionTask) {
        let shouldCancel = state.withLock { s in
            s.storedTask = task
            return s.isCancelled
        }
        if shouldCancel { task.cancel() }
    }
    func cancel() {
        let task = state.withLock { s -> URLSessionTask? in
            s.isCancelled = true
            return s.storedTask
        }
        task?.cancel()
    }
}

nonisolated struct URLCacheStatistics: Sendable {
    let memoryUsage, memoryCapacity, diskUsage, diskCapacity: Int
}

nonisolated struct BiliNetworkRetryPolicy: Sendable {
    let label: String
    let attempts: Int
    let baseDelayNanoseconds, maxDelayNanoseconds, jitterNanoseconds: UInt64
    let retryStatusCodes: Set<Int>
    let retryMethods: Set<String>
    let retriesEmptyData: Bool
    init(label: String = "custom", attempts: Int, baseDelayNanoseconds: UInt64, maxDelayNanoseconds: UInt64,
        jitterNanoseconds: UInt64, retryStatusCodes: Set<Int> = Self.defaultRetryStatusCodes,
        retryMethods: Set<String> = Self.defaultRetryMethods, retriesEmptyData: Bool = false) {
        self.label = label
        self.attempts = max(1, attempts)
        self.baseDelayNanoseconds = baseDelayNanoseconds
        self.maxDelayNanoseconds = max(baseDelayNanoseconds, maxDelayNanoseconds)
        self.jitterNanoseconds = jitterNanoseconds
        self.retryStatusCodes = retryStatusCodes
        self.retryMethods = retryMethods
        self.retriesEmptyData = retriesEmptyData
    }
    static let api = BiliNetworkRetryPolicy(label: "api", attempts: 2, baseDelayNanoseconds: 120_000_000,
        maxDelayNanoseconds: 260_000_000, jitterNanoseconds: 60_000_000, retriesEmptyData: true)
    static let idempotentMutation = BiliNetworkRetryPolicy(
        label: "idempotentMutation", attempts: 2, baseDelayNanoseconds: 160_000_000, maxDelayNanoseconds: 320_000_000,
        jitterNanoseconds: 60_000_000, retryMethods: ["POST"], retriesEmptyData: true)
    static let image = BiliNetworkRetryPolicy(label: "image", attempts: 2, baseDelayNanoseconds: 70_000_000,
        maxDelayNanoseconds: 180_000_000, jitterNanoseconds: 50_000_000)
    static let imageFailover = BiliNetworkRetryPolicy(
        label: "imageFailover", attempts: 1, baseDelayNanoseconds: 0, maxDelayNanoseconds: 0, jitterNanoseconds: 0)
    static let playbackProbe = BiliNetworkRetryPolicy(
        label: "playbackProbe", attempts: 2, baseDelayNanoseconds: 45_000_000, maxDelayNanoseconds: 120_000_000,
        jitterNanoseconds: 35_000_000)
    static let playbackShortResource = BiliNetworkRetryPolicy(
        label: "playbackShortResource", attempts: 2, baseDelayNanoseconds: 90_000_000, maxDelayNanoseconds: 220_000_000,
        jitterNanoseconds: 60_000_000, retriesEmptyData: true)
    private static let defaultRetryMethods: Set<String> = ["GET", "HEAD", "OPTIONS"]
    private static let defaultRetryStatusCodes: Set<Int> = [408, 425, 429, 500, 502, 503, 504, 522, 523, 524]
    func delayNanoseconds(afterFailureAt attemptIndex: Int) -> UInt64 {
        let scaled = min(maxDelayNanoseconds, baseDelayNanoseconds * UInt64(max(attemptIndex + 1, 1)))
        let jitter = jitterNanoseconds > 0 ? UInt64.random(in: 0...jitterNanoseconds) : 0
        return min(maxDelayNanoseconds, scaled + jitter)
    }
    func canRetry(_ request: URLRequest) -> Bool { retryMethods.contains((request.httpMethod ?? "GET").uppercased()) }
    func shouldRetry(statusCode: Int) -> Bool { retryStatusCodes.contains(statusCode) }
}

nonisolated enum RetryAfterHTTPDateParser {
    private static let formatterLock: OSAllocatedUnfairLock<DateFormatter> = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE',' dd MMM yyyy HH':'mm':'ss 'GMT'"
        return OSAllocatedUnfairLock(initialState: formatter)
    }()
    static func parse(_ header: String) -> Date? { formatterLock.withLock { $0.date(from: header) } }
}

nonisolated enum BiliNetworkRetry {
    static func data(session: URLSession, request: URLRequest, priority: Float = URLSessionTask.defaultPriority,
        priorityHandle: BiliNetworkTaskPriorityHandle? = nil, policy: BiliNetworkRetryPolicy
    ) async throws -> (Data, URLResponse) {
        try await data(request: request, policy: policy) {
            try await dataOnce(session: session, request: request, priority: priority, priorityHandle: priorityHandle)
        }
    }
    static func data(sessionProvider: @escaping @Sendable () -> BiliPlaybackNetworkSessionLease, request: URLRequest,
        priority: Float = URLSessionTask.defaultPriority, priorityHandle: BiliNetworkTaskPriorityHandle? = nil,
        policy: BiliNetworkRetryPolicy) async throws -> (Data, URLResponse) {
        try await data(request: request, policy: policy) {
            let lease = sessionProvider()
            defer { withExtendedLifetime(lease) {} }
            return try await dataOnce(
                session: lease.session, request: request, priority: priority, priorityHandle: priorityHandle)
        }
    }
    private static func data(request: URLRequest, policy: BiliNetworkRetryPolicy,
        operation: @escaping @Sendable () async throws -> (Data, URLResponse)) async throws -> (Data, URLResponse) {
        let canRetryRequest = policy.canRetry(request)
        var lastError: Error?
        let startedAt = Date()
        for attempt in 0..<policy.attempts {
            try Task.checkCancellation()
            do {
                let (data, response) = try await operation()
                if canRetryRequest, attempt < policy.attempts - 1,
                    let reason = retryReason(data: data, response: response, policy: policy) {
                    guard let delay = retryDelayNanoseconds(response: response, policy: policy, attempt: attempt) else {
                        return (data, response)
                    }
                    logRetry(policy: policy, request: request, attempt: attempt, reason: reason, startedAt: startedAt,
                        delayNanoseconds: delay)
                    if delay > 0 { try await Task.sleep(nanoseconds: delay) }
                    continue
                }
                return (data, response)
            } catch {
                guard canRetryRequest, attempt < policy.attempts - 1, let reason = retryReason(error: error) else {
                    if !(error is CancellationError), (error as? URLError)?.code != .cancelled {
                        PlayerMetricsLog.logger.error(
                            "networkRetryFinalFailure policy=\(policy.label, privacy: .public) attempt=\(attempt + 1, privacy: .public)/\(policy.attempts, privacy: .public) method=\(request.httpMethod ?? "GET", privacy: .public) host=\(request.url?.host ?? "-", privacy: .public) path=\(diagnosticPath(for: request.url), privacy: .public) elapsedMs=\(elapsedMilliseconds(since: startedAt), privacy: .public) error=\(String(describing: error), privacy: .public)"
                        )
                    }
                    throw error
                }
                lastError = error
                let delay = policy.delayNanoseconds(afterFailureAt: attempt)
                logRetry(policy: policy, request: request, attempt: attempt, reason: reason, startedAt: startedAt,
                    delayNanoseconds: delay)
                if delay > 0 { try await Task.sleep(nanoseconds: delay) }
            }
        }
        throw lastError ?? URLError(.unknown)
    }
    static func retryDelayNanoseconds(response: URLResponse, policy: BiliNetworkRetryPolicy, attempt: Int,
        now: Date = Date()) -> UInt64? {
        let fallback = policy.delayNanoseconds(afterFailureAt: attempt)
        guard let http = response as? HTTPURLResponse, http.statusCode == 429 || http.statusCode == 503,
            let header = http.value(forHTTPHeaderField: "Retry-After")?.trimmedNil
        else { return fallback }
        let seconds: TimeInterval
        if let integer = UInt64(header) {
            guard integer <= 2 else { return nil }
            seconds = TimeInterval(integer)
        } else {
            guard let date = RetryAfterHTTPDateParser.parse(header) else { return fallback }
            seconds = max(0, date.timeIntervalSince(now))
            guard seconds <= 2 else { return nil }
        }
        return max(fallback, UInt64((seconds * 1_000_000_000).rounded(.up)))
    }
    private static func dataOnce(session: URLSession, request: URLRequest, priority: Float,
        priorityHandle: BiliNetworkTaskPriorityHandle?) async throws -> (Data, URLResponse) {
        let taskBox = CancellableSessionTaskBox()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let task = session.dataTask(with: request) { data, response, error in
                    priorityHandle?.unbind()
                    if let error {
                        continuation.resume(throwing: error)
                    } else if let data, let response {
                        continuation.resume(returning: (data, response))
                    } else { continuation.resume(throwing: URLError(.badServerResponse)) }
                }
                priorityHandle?.bind(task: task, fallbackPriority: priority)
                if priorityHandle == nil { task.priority = priority }
                taskBox.bind(task)
                task.resume()
            }
        } onCancel: { taskBox.cancel() }
    }
    private static func retryReason(data: Data, response: URLResponse, policy: BiliNetworkRetryPolicy) -> String? {
        if policy.retriesEmptyData, data.isEmpty { return "emptyData" }
        guard let http = response as? HTTPURLResponse, policy.shouldRetry(statusCode: http.statusCode) else {
            return nil
        }
        return "status=\(http.statusCode)"
    }
    private static func retryReason(error: Error) -> String? {
        guard !(error is CancellationError), let urlError = error as? URLError else { return nil }
        switch urlError.code {
        case .timedOut, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .networkConnectionLost,
            .notConnectedToInternet, .cannotLoadFromNetwork, .badServerResponse, .resourceUnavailable:
            return "urlError=\(urlError.code.rawValue)"
        default: return nil
        }
    }
    private static func logRetry(policy: BiliNetworkRetryPolicy, request: URLRequest, attempt: Int, reason: String,
        startedAt: Date, delayNanoseconds: UInt64) {
        let delayMs = Int((Double(delayNanoseconds) / 1_000_000).rounded())
        PlayerMetricsLog.logger.info(
            "networkRetry policy=\(policy.label, privacy: .public) attempt=\(attempt + 1, privacy: .public)/\(policy.attempts, privacy: .public) reason=\(reason, privacy: .public) method=\(request.httpMethod ?? "GET", privacy: .public) host=\(request.url?.host ?? "-", privacy: .public) path=\(diagnosticPath(for: request.url), privacy: .public) elapsedMs=\(elapsedMilliseconds(since: startedAt), privacy: .public) delayMs=\(delayMs, privacy: .public)"
        )
    }
    private static func elapsedMilliseconds(since start: Date) -> Int {
        max(0, Int((Date().timeIntervalSince(start) * 1000).rounded()))
    }
    private static func diagnosticPath(for url: URL?) -> String {
        guard let url else { return "-" }
        if url.host?.contains("bilibili.com") == true {
            switch url.path {
            case "/x/player/playurl", "/x/player/wbi/playurl": return "playurl"
            case "/x/web-interface/view": return "detail"
            case "/x/web-interface/archive/related": return "related"
            default: break
            }
        }
        return url.path.isEmpty ? "/" : url.path
    }
}

nonisolated final class BiliNetworkTaskPriorityHandle: Sendable {
    private struct State: Sendable {
        var task: URLSessionTask?
        var requestedPriority: Float
    }
    private let state: OSAllocatedUnfairLock<State>
    init(priority: Float) {
        state = OSAllocatedUnfairLock(initialState: State(requestedPriority: Self.normalized(priority)))
    }
    var currentPriority: Float { state.withLock { $0.requestedPriority } }
    func promote(to priority: Float) { updatePriority(priority, onlyIfHigher: true) }
    func setPriority(_ priority: Float) { updatePriority(priority, onlyIfHigher: false) }
    private func updatePriority(_ priority: Float, onlyIfHigher: Bool) {
        let normalized = Self.normalized(priority)
        let boundTask: URLSessionTask? = state.withLock { s in
            guard onlyIfHigher ? normalized > s.requestedPriority : normalized != s.requestedPriority else {
                return nil
            }
            s.requestedPriority = normalized
            return s.task
        }
        boundTask?.priority = normalized
    }
    func bind(task: URLSessionTask, fallbackPriority: Float) {
        let priority = state.withLock { s -> Float in
            s.requestedPriority = max(s.requestedPriority, Self.normalized(fallbackPriority))
            s.task = task
            return s.requestedPriority
        }
        task.priority = priority
    }
    func unbind() { state.withLock { $0.task = nil } }
    private static func normalized(_ priority: Float) -> Float {
        min(max(priority, URLSessionTask.lowPriority), URLSessionTask.highPriority)
    }
}

actor BiliReadRequestCoalescer {
    static let shared = BiliReadRequestCoalescer()
    private struct Waiter {
        let priority: Float
        let continuation: CheckedContinuation<Data, Error>
    }
    private struct Entry {
        let id: UUID
        let task: Task<Void, Never>
        let priorityHandle: BiliNetworkTaskPriorityHandle
        var waiters: [UUID: Waiter]
    }
    private var entries: [String: Entry] = [:]
    func data(for key: String, operation: @escaping @Sendable () async throws -> Data) async throws -> Data {
        try await data(for: key, priority: URLSessionTask.defaultPriority) { _ in try await operation() }
    }
    func data(for key: String, priority: Float = URLSessionTask.defaultPriority,
        operation: @escaping @Sendable (BiliNetworkTaskPriorityHandle) async throws -> Data) async throws -> Data {
        try Task.checkCancellation()
        let startedAt = Date()
        let waiterID = UUID()
        let isShared = entries[key] != nil
        do {
            let data: Data = try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
                    if Task.isCancelled {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    if let handle = entries[key]?.priorityHandle {
                        entries[key]?.waiters[waiterID] = Waiter(priority: priority, continuation: continuation)
                        // promote only raises the current priority. Joining never requires a full scan.
                        handle.promote(to: priority)
                    } else {
                        let priorityHandle = BiliNetworkTaskPriorityHandle(priority: priority)
                        let entryID = UUID()
                        let createdTask = Task { [weak self, priorityHandle] in
                            let result: Result<Data, Error>
                            do { result = .success(try await operation(priorityHandle)) } catch {
                                result = .failure(error)
                            }
                            await self?.completeEntry(for: key, entryID: entryID, result: result)
                        }
                        entries[key] = Entry(id: entryID, task: createdTask, priorityHandle: priorityHandle,
                            waiters: [waiterID: Waiter(priority: priority, continuation: continuation)])
                    }
                }
            } onCancel: {
                Task { await self.cancelWaiter(waiterID, for: key) }
            }
            ResourceLoadingDiagnostics.shared.record(isShared ? .readRequestShared : .readRequestOwner,
                durationMilliseconds: elapsedMilliseconds(since: startedAt))
            return data
        } catch {
            ResourceLoadingDiagnostics.shared.record(
                .readRequestFailure, durationMilliseconds: elapsedMilliseconds(since: startedAt),
                details: ["role": isShared ? "shared" : "owner"])
            throw error
        }
    }
    private func completeEntry(for key: String, entryID: UUID, result: Result<Data, Error>) {
        guard let entry = entries[key], entry.id == entryID else { return }
        entries[key] = nil
        for waiter in entry.waiters.values { waiter.continuation.resume(with: result) }
    }
    private func cancelWaiter(_ waiterID: UUID, for key: String) {
        guard let waiter = entries[key]?.waiters.removeValue(forKey: waiterID), let entry = entries[key] else { return }
        if entry.waiters.isEmpty {
            entries[key] = nil
            entry.task.cancel()
        } else if let maxPriority = entry.waiters.values.lazy.map(\.priority).max() {
            entry.priorityHandle.setPriority(maxPriority)
        }
        waiter.continuation.resume(throwing: CancellationError())
    }
    private func elapsedMilliseconds(since startedAt: Date) -> Int {
        max(0, Int((Date().timeIntervalSince(startedAt) * 1_000).rounded()))
    }
}

nonisolated final class BiliPlaybackNetworkSessionLease: Sendable {
    let session: URLSession
    init(session: URLSession) { self.session = session }
    deinit { session.finishTasksAndInvalidate() }
}

nonisolated final class BiliPlaybackNetworkSessionPool: Sendable {
    private struct State: Sendable {
        var dataSession: BiliPlaybackNetworkSessionLease
        var probeSession: BiliPlaybackNetworkSessionLease
    }
    static let shared = BiliPlaybackNetworkSessionPool()
    private let dataSessionFactory: @Sendable () -> URLSession
    private let probeSessionFactory: @Sendable () -> URLSession
    private let state: OSAllocatedUnfairLock<State>
    init(
        dataSessionFactory: @escaping @Sendable () -> URLSession = { BiliURLSessionFactory.makePlaybackDataSession() },
        probeSessionFactory: @escaping @Sendable () -> URLSession = { BiliURLSessionFactory.makePlaybackProbeSession() }
    ) {
        self.dataSessionFactory = dataSessionFactory
        self.probeSessionFactory = probeSessionFactory
        self.state = OSAllocatedUnfairLock(
            initialState: State(
                dataSession: BiliPlaybackNetworkSessionLease(session: dataSessionFactory()),
                probeSession: BiliPlaybackNetworkSessionLease(session: probeSessionFactory())))
    }
    func playbackDataSessionLease() -> BiliPlaybackNetworkSessionLease { state.withLock { $0.dataSession } }
    func playbackProbeSessionLease() -> BiliPlaybackNetworkSessionLease { state.withLock { $0.probeSession } }
    func refreshForNetworkPathChange() {
        let nextData = BiliPlaybackNetworkSessionLease(session: dataSessionFactory())
        let nextProbe = BiliPlaybackNetworkSessionLease(session: probeSessionFactory())
        let retired = state.withLock { s in
            let old = (s.dataSession, s.probeSession)
            s.dataSession = nextData
            s.probeSession = nextProbe
            return old
        }
        withExtendedLifetime(retired) {}
    }
}

nonisolated struct BiliAPIResponseCachePolicy: Sendable {
    let freshTTL, staleTTL: TimeInterval
    init(freshTTL: TimeInterval, staleTTL: TimeInterval) {
        self.freshTTL = max(0, freshTTL)
        self.staleTTL = max(self.freshTTL, staleTTL)
    }
    static let brief = BiliAPIResponseCachePolicy(freshTTL: 30, staleTTL: 5 * 60)
    static let short = BiliAPIResponseCachePolicy(freshTTL: 90, staleTTL: 10 * 60)
    static let detail = BiliAPIResponseCachePolicy(freshTTL: 5 * 60, staleTTL: 60 * 60)
    static let long = BiliAPIResponseCachePolicy(freshTTL: 30 * 60, staleTTL: 6 * 60 * 60)
}

nonisolated struct BiliAPIResponseCacheHit: Sendable {
    let data: Data
    let freshUntil, staleUntil: Date
    let isFresh: Bool

    // Promotion between cache tiers must not restart either deadline.
    func remainingPolicy(cappedBy policy: BiliAPIResponseCachePolicy, at now: Date) -> BiliAPIResponseCachePolicy {
        BiliAPIResponseCachePolicy(
            freshTTL: min(policy.freshTTL, freshUntil.timeIntervalSince(now)),
            staleTTL: min(policy.staleTTL, staleUntil.timeIntervalSince(now)))
    }
}

nonisolated struct BiliAPIResponseMemoryCacheStatistics: Sendable {
    let count, estimatedBytes, byteCapacity, freshCount, staleCount, hits, staleHits, misses, stores, evictions: Int
}

fileprivate nonisolated func trimBudgetedEntries<K: Hashable, V>(
    _ entries: inout [K: V], bytes: inout Int, evictions: inout Int, maxEntries: Int, maxBytes: Int,
    isExpired: (V) -> Bool, lastAccessedAt: (V) -> Date, size: (V) -> Int) {
    for (key, entry) in entries where isExpired(entry) {
        bytes -= size(entry)
        entries[key] = nil
        evictions += 1
    }
    if entries.count > maxEntries || bytes > maxBytes {
        for (key, _) in entries.sorted(by: { lastAccessedAt($0.value) < lastAccessedAt($1.value) }) {
            guard entries.count > maxEntries || bytes > maxBytes else { break }
            if let removed = entries.removeValue(forKey: key) {
                bytes -= size(removed)
                evictions += 1
            }
        }
    }
    bytes = max(0, bytes)
}

nonisolated enum BiliAPIResponseCacheEpoch {
    private static let lock = OSAllocatedUnfairLock(initialState: UInt64(0))
    static var current: UInt64 { lock.withLock { $0 } }
    @discardableResult static func advance() -> UInt64 {
        lock.withLock { epoch in
            epoch &+= 1
            return epoch
        }
    }
}

nonisolated final class BiliAPIDecodedObjectCache: Sendable {
    static let shared = BiliAPIDecodedObjectCache()
    private struct Entry: Sendable {
        let baseKey: String
        let value: any Sendable
        let freshUntil, staleUntil: Date
        var lastAccessedAt: Date
    }
    private struct State: Sendable {
        var entries: [String: Entry] = [:]
        var hits = 0
        var staleHits = 0
        var stores = 0
    }
    private let maxEntries: Int
    private let state = OSAllocatedUnfairLock(initialState: State())
    init(maxEntries: Int = 160) { self.maxEntries = max(maxEntries, 16) }
    func freshValue<T: Sendable>(for key: String, as type: T.Type = T.self, now: Date = Date()) -> T? {
        lookup(for: key, as: type, allowingStale: false, now: now)
    }
    func staleValue<T: Sendable>(for key: String, as type: T.Type = T.self, now: Date = Date()) -> T? {
        lookup(for: key, as: type, allowingStale: true, now: now)
    }
    func store<T: Sendable>(
        _ value: T, for key: String, policy: BiliAPIResponseCachePolicy, now: Date = Date(),
        expectedEpoch: UInt64? = nil
    ) {
        guard policy.freshTTL > 0 else { return }
        if let expectedEpoch, self === Self.shared, expectedEpoch != BiliAPIResponseCacheEpoch.current { return }
        let compoundKey = Self.compoundKey(baseKey: key, type: T.self)
        state.withLock { s in
            s.entries[compoundKey] = Entry(
                baseKey: key, value: value, freshUntil: now.addingTimeInterval(policy.freshTTL),
                staleUntil: now.addingTimeInterval(policy.staleTTL), lastAccessedAt: now)
            s.stores += 1
            if s.entries.count > maxEntries {
                for (expiredKey, entry) in s.entries where entry.staleUntil < now { s.entries[expiredKey] = nil }
                if s.entries.count > maxEntries {
                    let overflow = s.entries.count - maxEntries
                    for victimKey in s.entries.sorted(by: { $0.value.lastAccessedAt < $1.value.lastAccessedAt })
                        .prefix(overflow).map(\.key) { s.entries[victimKey] = nil }
                }
            }
        }
    }
    func invalidate(baseKey: String) {
        state.withLock { s in
            for (k, entry) in s.entries where entry.baseKey == baseKey { s.entries[k] = nil }
        }
    }
    func invalidate(bvid: String) {
        guard !bvid.isEmpty else { return }
        state.withLock { s in
            for (k, entry) in s.entries where Self.matchesBVID(entry.baseKey, bvid: bvid) { s.entries[k] = nil }
        }
    }
    func clear() {
        state.withLock { s in
            s.entries.removeAll()
            s.hits = 0
            s.staleHits = 0
            s.stores = 0
        }
    }
    func statistics() -> (count: Int, hits: Int, staleHits: Int, stores: Int) {
        state.withLock { ($0.entries.count, $0.hits, $0.staleHits, $0.stores) }
    }
    private func lookup<T: Sendable>(for key: String, as type: T.Type, allowingStale: Bool, now: Date) -> T? {
        let compoundKey = Self.compoundKey(baseKey: key, type: type)
        return state.withLock { s -> T? in
            guard var entry = s.entries[compoundKey] else { return nil }
            guard entry.staleUntil >= now else {
                s.entries[compoundKey] = nil
                return nil
            }
            guard allowingStale || entry.freshUntil >= now else { return nil }
            guard let typed = entry.value as? T else { return nil }
            entry.lastAccessedAt = now
            s.entries[compoundKey] = entry
            if allowingStale, entry.freshUntil < now { s.staleHits += 1 } else { s.hits += 1 }
            return typed
        }
    }
    private static func compoundKey<T>(baseKey: String, type: T.Type) -> String {
        "\(baseKey)\n#T:\(ObjectIdentifier(type).hashValue)"
    }
    fileprivate static func matchesBVID(_ key: String, bvid: String) -> Bool {
        guard key.contains(bvid) else { return false }
        let requestURLString = key.firstIndex(of: "\n").map { key[..<$0] } ?? key[...]
        guard let qIndex = requestURLString.firstIndex(of: "?") else { return false }
        let queryStart = requestURLString.index(after: qIndex)
        let queryEnd = requestURLString[queryStart...].firstIndex(of: "#") ?? requestURLString.endIndex
        let query = requestURLString[queryStart..<queryEnd]
        var cursor = query.startIndex
        while cursor < query.endIndex {
            let nextAmp = query[cursor...].firstIndex(of: "&") ?? query.endIndex
            let pair = query[cursor..<nextAmp]
            if let eq = pair.firstIndex(of: "=") {
                let name = pair[..<eq]
                if name.utf8.count == 4 {
                    var i = name.utf8.startIndex
                    let b0 = name.utf8[i]; name.utf8.formIndex(after: &i)
                    let b1 = name.utf8[i]; name.utf8.formIndex(after: &i)
                    let b2 = name.utf8[i]; name.utf8.formIndex(after: &i)
                    let b3 = name.utf8[i]
                    if (b0 == 0x62 || b0 == 0x42) && (b1 == 0x76 || b1 == 0x56)
                        && (b2 == 0x69 || b2 == 0x49) && (b3 == 0x64 || b3 == 0x44)
                    {
                        let rawValue = pair[pair.index(after: eq)...]
                        if rawValue == bvid { return true }
                        if rawValue.utf8.contains(0x25),
                            let decoded = String(rawValue).removingPercentEncoding, decoded == bvid
                        {
                            return true
                        }
                    }
                }
            }
            cursor = nextAmp < query.endIndex ? query.index(after: nextAmp) : query.endIndex
        }
        return false
    }
}

nonisolated final class BiliAPIResponseDiskCache: Sendable {
    static let shared = BiliAPIResponseDiskCache()
    static let minimumPersistableFreshTTL: TimeInterval = 90
    private static let headerSize = 16
    let directoryURL: URL
    let capacityBytes: Int
    private let state: OSAllocatedUnfairLock<DiskCacheFileIndex>
    private let ioQueue: DispatchQueue
    private let directory = DiskCacheDirectory()
    init(
        directoryURL: URL = URL.cachesDirectory.appending(path: "BiliAPIResponseDiskSWR", directoryHint: .isDirectory),
        capacityBytes: Int = 32 * 1024 * 1024,
        targetQueue: DispatchQueue? = nil
    ) {
        ioQueue = DispatchQueue(label: "cc.bili.api-response-disk-swr", qos: .utility, target: targetQueue)
        self.directoryURL = directoryURL
        self.capacityBytes = max(capacityBytes, 2 * 1024 * 1024)
        state = OSAllocatedUnfairLock(initialState: DiskCacheFileIndex(capacityBytes: self.capacityBytes))
        ioQueue.async { [weak self] in self?.buildInitialIndex() }
    }
    var currentDiskUsage: Int { state.withLock(\.totalBytes) }
    static func shouldPersist(policy: BiliAPIResponseCachePolicy) -> Bool {
        policy.freshTTL >= minimumPersistableFreshTTL && policy.staleTTL >= 300
    }
    func load(for key: String, allowingStale: Bool, now: Date = Date()) -> BiliAPIResponseCacheHit? {
        let fileKey = Self.fileKey(for: key)
        let lookup = state.withLock { $0.touch(fileKey) }
        if lookup.indexed && !lookup.found { return nil }
        let fileURL = directoryURL.appending(path: fileKey)
        guard let raw = try? Data(contentsOf: fileURL, options: .mappedIfSafe), raw.count > Self.headerSize else {
            if lookup.found { removeInvalidFileAsync(fileKey: fileKey, now: now) }
            return nil
        }
        if !lookup.found {
            state.withLock { index in
                if !index.isIndexed, !index.touch(fileKey).found { index.record(fileKey, bytes: raw.count) }
            }
        }
        let freshUntil = Date(timeIntervalSinceReferenceDate: Self.readDouble(from: raw, offset: 0))
        let staleUntil = Date(timeIntervalSinceReferenceDate: Self.readDouble(from: raw, offset: 8))
        guard staleUntil >= now else {
            removeInvalidFileAsync(fileKey: fileKey, now: now)
            return nil
        }
        let isFresh = freshUntil >= now
        guard isFresh || allowingStale else { return nil }
        return BiliAPIResponseCacheHit(data: raw.subdata(in: Self.headerSize..<raw.count),
            freshUntil: freshUntil, staleUntil: staleUntil, isFresh: isFresh)
    }
    func store(
        _ data: Data, for key: String, policy: BiliAPIResponseCachePolicy, now: Date = Date(),
        expectedEpoch: UInt64? = nil
    ) {
        guard Self.shouldPersist(policy: policy), !data.isEmpty, data.count <= 2 * 1024 * 1024 else { return }
        if let expectedEpoch, self === Self.shared, expectedEpoch != BiliAPIResponseCacheEpoch.current { return }
        let fileKey = Self.fileKey(for: key)
        var payload = Data(capacity: Self.headerSize + data.count)
        Self.appendDouble(now.addingTimeInterval(policy.freshTTL).timeIntervalSinceReferenceDate, to: &payload)
        Self.appendDouble(now.addingTimeInterval(policy.staleTTL).timeIntervalSinceReferenceDate, to: &payload)
        payload.append(data)
        let byteCount = payload.count
        ioQueue.async { [weak self, payload] in
            guard let self else { return }
            if let expectedEpoch, self === Self.shared, expectedEpoch != BiliAPIResponseCacheEpoch.current { return }
            do {
                try self.directory.write(payload, to: self.directoryURL.appending(path: fileKey)) {
                    self.state.withLock { $0.clear() }
                }
                let needsTrim = self.state.withLock { s -> Bool in
                    s.record(fileKey, bytes: byteCount)
                    return s.totalBytes > self.capacityBytes + 4 * 1024 * 1024
                }
                if needsTrim { self.trimOnIOQueue(targetBytes: self.capacityBytes) }
            } catch {}
        }
    }
    func clearSync() {
        ioQueue.sync {
            try? FileManager.default.removeItem(at: directoryURL)
            directory.reset()
            state.withLock { $0.clear() }
        }
    }
    func waitForPendingWrites() async {
        await withCheckedContinuation { continuation in ioQueue.async { continuation.resume() } }
    }
    private func removeInvalidFileAsync(fileKey: String, now: Date) {
        ioQueue.async { [weak self] in
            guard let self else { return }
            // A queued store may have replaced the file since the synchronous read.
            let url = self.directoryURL.appending(path: fileKey)
            do {
                let current = try Data(contentsOf: url, options: .mappedIfSafe)
                if current.count > Self.headerSize,
                   Self.readDouble(from: current, offset: 8) >= now.timeIntervalSinceReferenceDate {
                    return
                }
                try FileManager.default.removeItem(at: url)
            } catch CocoaError.fileReadNoSuchFile {
                // The system may purge files from the caches directory.
            } catch {
                return
            }
            self.state.withLock { $0.remove(fileKey) }
        }
    }
    private func buildInitialIndex() {
        let files = DiskCacheFileIndex.scan(directoryURL)
        let needsTrim = state.withLock { s in
            s.mergeScannedFiles(files)
            return s.totalBytes > capacityBytes + 4 * 1024 * 1024
        }
        if needsTrim { trimOnIOQueue(targetBytes: capacityBytes) }
    }
    private func trimOnIOQueue(targetBytes: Int) {
        let victims = state.withLock { $0.evict(to: targetBytes) }
        for key in victims { try? FileManager.default.removeItem(at: directoryURL.appending(path: key)) }
    }
    private static func fileKey(for key: String) -> String {
        BiliFastHexEncoder.sha256LowercaseHex(key, prefixBytes: 16)
    }
    private static func appendDouble(_ value: Double, to data: inout Data) {
        var bits = value.bitPattern.littleEndian
        withUnsafeBytes(of: &bits) { data.append(contentsOf: $0) }
    }
    private static func readDouble(from data: Data, offset: Int) -> Double {
        var bits: UInt64 = 0
        _ = withUnsafeMutableBytes(of: &bits) { data.copyBytes(to: $0, from: offset..<(offset + 8)) }
        return Double(bitPattern: UInt64(littleEndian: bits))
    }
}

actor BiliAPIResponseMemoryCache {
    static let shared = BiliAPIResponseMemoryCache()
    private struct Entry {
        let data: Data
        let freshUntil, staleUntil: Date
        var lastAccessedAt: Date
    }
    private let maxEntries = 128
    private let maxBytes = 8 * 1024 * 1024
    private var entries: [String: Entry] = [:]
    private var estimatedBytes = 0, hits = 0, staleHits = 0, misses = 0, stores = 0, evictions = 0
    func freshEntry(for key: String, now: Date = Date()) -> BiliAPIResponseCacheHit? {
        lookup(for: key, allowingStale: false, now: now)
    }
    func freshData(for key: String, now: Date = Date()) -> Data? { freshEntry(for: key, now: now)?.data }
    func staleData(for key: String, now: Date = Date()) -> Data? { lookup(for: key, allowingStale: true, now: now)?.data }
    func store(
        _ data: Data, for key: String, policy: BiliAPIResponseCachePolicy, now: Date = Date(),
        expectedEpoch: UInt64? = nil
    ) {
        guard policy.freshTTL > 0, !data.isEmpty, data.count <= maxBytes / 2 else { return }
        if let expectedEpoch, self === Self.shared, expectedEpoch != BiliAPIResponseCacheEpoch.current { return }
        if self === Self.shared { BiliAPIDecodedObjectCache.shared.invalidate(baseKey: key) }
        if let existing = entries[key] { estimatedBytes -= existing.data.count }
        stores += 1
        entries[key] = Entry(data: data, freshUntil: now.addingTimeInterval(policy.freshTTL),
            staleUntil: now.addingTimeInterval(policy.staleTTL), lastAccessedAt: now)
        estimatedBytes += data.count
        trimIfNeeded(now: now)
        ResourceCacheAutoTrim.schedule()
    }
    func clearMemoryOnly() {
        evictions += entries.count
        entries.removeAll()
        estimatedBytes = 0
        if self === Self.shared {
            BiliAPIDecodedObjectCache.shared.clear()
            BiliCommentFirstPageCache.shared.clear()
        }
    }
    func clear() {
        if self === Self.shared { BiliAPIResponseCacheEpoch.advance() }
        entries.removeAll()
        estimatedBytes = 0
        hits = 0
        staleHits = 0
        misses = 0
        stores = 0
        evictions = 0
        if self === Self.shared {
            BiliAPIDecodedObjectCache.shared.clear()
            BiliAPIResponseDiskCache.shared.clearSync()
            BiliCommentFirstPageCache.shared.clear()
        }
    }
    func invalidate(bvid: String) {
        guard !bvid.isEmpty else { return }
        if self === Self.shared { BiliAPIDecodedObjectCache.shared.invalidate(bvid: bvid) }
        let removedKeys = entries.keys.filter { BiliAPIDecodedObjectCache.matchesBVID($0, bvid: bvid) }
        for key in removedKeys {
            guard let entry = entries.removeValue(forKey: key) else { continue }
            estimatedBytes -= entry.data.count
            evictions += 1
        }
        estimatedBytes = max(0, estimatedBytes)
    }
    func statistics(now: Date = Date()) -> BiliAPIResponseMemoryCacheStatistics {
        trimIfNeeded(now: now)
        var freshCount = 0, staleCount = 0
        for entry in entries.values {
            if entry.freshUntil >= now { freshCount += 1 } else if entry.staleUntil >= now { staleCount += 1 }
        }
        return BiliAPIResponseMemoryCacheStatistics(count: entries.count, estimatedBytes: estimatedBytes,
            byteCapacity: maxBytes, freshCount: freshCount, staleCount: staleCount, hits: hits, staleHits: staleHits,
            misses: misses, stores: stores, evictions: evictions)
    }
    private func lookup(for key: String, allowingStale: Bool, now: Date) -> BiliAPIResponseCacheHit? {
        guard var entry = entries[key] else {
            misses += 1
            return nil
        }
        guard entry.staleUntil >= now else {
            estimatedBytes = max(0, estimatedBytes - entry.data.count)
            entries[key] = nil
            misses += 1
            evictions += 1
            return nil
        }
        guard allowingStale || entry.freshUntil >= now else {
            misses += 1
            return nil
        }
        entry.lastAccessedAt = now
        entries[key] = entry
        if allowingStale, entry.freshUntil < now { staleHits += 1 } else { hits += 1 }
        return BiliAPIResponseCacheHit(data: entry.data, freshUntil: entry.freshUntil,
            staleUntil: entry.staleUntil, isFresh: entry.freshUntil >= now)
    }
    private func trimIfNeeded(now: Date) {
        trimBudgetedEntries(
            &entries, bytes: &estimatedBytes, evictions: &evictions, maxEntries: maxEntries, maxBytes: maxBytes,
            isExpired: { $0.staleUntil < now }, lastAccessedAt: \.lastAccessedAt, size: { $0.data.count })
    }
}

nonisolated struct ProgressiveMediaCacheKey: Hashable, Sendable {
    let url, rangeHeader: String
}

nonisolated struct ProgressiveMediaCacheResponse: Sendable {
    let data: Data
    let contentLength: Int64
    let mimeType: String?
    let isByteRangeAccessSupported: Bool
}

nonisolated struct ProgressiveMediaCacheStatistics: Sendable {
    let entryCount, estimatedBytes, byteCapacity, hits, misses, stores, evictions: Int
}

actor ProgressiveMediaSegmentCache {
    static let shared = ProgressiveMediaSegmentCache()
    private struct Entry {
        let response: ProgressiveMediaCacheResponse
        let bytes: Int
        let storedAt: Date
        var lastAccessedAt: Date
    }
    private let byteCapacity, itemLimit, maxEntryBytes: Int
    private let ttl: TimeInterval
    private var entries: [ProgressiveMediaCacheKey: Entry] = [:]
    private var estimatedBytes = 0, hits = 0, misses = 0, stores = 0, evictions = 0
    init(byteCapacity: Int = 24 * 1024 * 1024, itemLimit: Int = 96, maxEntryBytes: Int = 2 * 1024 * 1024,
        ttl: TimeInterval = 15 * 60) {
        self.byteCapacity = byteCapacity
        self.itemLimit = itemLimit
        self.maxEntryBytes = maxEntryBytes
        self.ttl = ttl
    }
    func response(for key: ProgressiveMediaCacheKey) -> ProgressiveMediaCacheResponse? {
        trimExpired()
        guard var entry = entries[key] else {
            misses += 1
            return nil
        }
        entry.lastAccessedAt = Date()
        entries[key] = entry
        hits += 1
        return entry.response
    }
    func store(_ response: ProgressiveMediaCacheResponse, for key: ProgressiveMediaCacheKey) {
        let bytes = response.data.count
        guard bytes > 0, bytes <= maxEntryBytes else { return }
        if let existing = entries[key] { estimatedBytes -= existing.bytes }
        let now = Date()
        entries[key] = Entry(response: response, bytes: bytes, storedAt: now, lastAccessedAt: now)
        estimatedBytes += bytes
        stores += 1
        trimIfNeeded()
        ResourceCacheAutoTrim.schedule()
    }
    func clear() {
        evictions += entries.count
        entries.removeAll()
        estimatedBytes = 0
    }
    func invalidate(urls: Set<String>) {
        guard !urls.isEmpty else { return }
        for key in entries.keys.filter({ urls.contains($0.url) }) {
            if let entry = entries.removeValue(forKey: key) {
                estimatedBytes -= entry.bytes
                evictions += 1
            }
        }
        estimatedBytes = max(0, estimatedBytes)
    }
    func statistics() -> ProgressiveMediaCacheStatistics {
        trimExpired()
        return ProgressiveMediaCacheStatistics(entryCount: entries.count, estimatedBytes: estimatedBytes,
            byteCapacity: byteCapacity, hits: hits, misses: misses, stores: stores, evictions: evictions)
    }
    private func trimExpired(now: Date = Date()) {
        trimBudgetedEntries(
            &entries, bytes: &estimatedBytes, evictions: &evictions, maxEntries: .max, maxBytes: .max,
            isExpired: { now.timeIntervalSince($0.storedAt) >= ttl }, lastAccessedAt: \.lastAccessedAt, size: \.bytes)
    }
    private func trimIfNeeded() {
        let now = Date()
        trimBudgetedEntries(
            &entries, bytes: &estimatedBytes, evictions: &evictions, maxEntries: itemLimit, maxBytes: byteCapacity,
            isExpired: { now.timeIntervalSince($0.storedAt) >= ttl }, lastAccessedAt: \.lastAccessedAt, size: \.bytes)
    }
}

nonisolated struct RemoteImageCacheStatistics: Sendable {
    let memoryEntryCount, inFlightCount, memoryCostLimit, diskUsage, diskCapacity, hits, misses, stores, evictions: Int
    let inFlightReuseCount, loadTaskCount: Int
}

nonisolated struct RemoteImageDisplayCacheStatistics: Sendable {
    let hits, misses: Int
}

nonisolated struct DanmakuSegmentCacheKey: Hashable, Sendable {
    let cid, segmentIndex: Int
}

nonisolated struct TimedResourceCacheStatistics: Sendable {
    let danmakuSegmentCount, estimatedBytes, byteCapacity, hits, misses, evictions: Int
}

actor DanmakuResourceCache {
    static let shared = DanmakuResourceCache()
    private struct DanmakuEntry {
        let items: [DanmakuItem]
        let bytes: Int
        let storedAt: Date
        var lastAccessedAt: Date
    }
    private let ttl: TimeInterval
    private let danmakuLimit, byteCapacity: Int
    private var danmakuSegments: [DanmakuSegmentCacheKey: DanmakuEntry] = [:]
    private var inFlightSegments: [DanmakuSegmentCacheKey: Task<DanmakuSegmentFetchResult, Error>] = [:]
    private var closedByOwnerCIDs: Set<Int> = []
    private var estimatedBytes = 0, hits = 0, misses = 0, evictions = 0, inFlightCoalesceCount = 0
    init(ttl: TimeInterval = 30 * 60, danmakuLimit: Int = 24, byteCapacity: Int = 3 * 1024 * 1024) {
        self.ttl = ttl
        self.danmakuLimit = danmakuLimit
        self.byteCapacity = byteCapacity
    }
    func hasCachedDanmaku(for cid: Int, segmentIndex: Int = 1) -> Bool {
        trimExpired()
        return danmakuSegments[DanmakuSegmentCacheKey(cid: cid, segmentIndex: segmentIndex)] != nil
    }
    func coalescedFetchSegment(
        cid: Int, segmentIndex: Int, loader: @escaping @Sendable () async throws -> DanmakuSegmentFetchResult
    ) async throws -> DanmakuSegmentFetchResult {
        if let cached = danmaku(for: cid, segmentIndex: segmentIndex) {
            return DanmakuSegmentFetchResult(items: cached, isClosedByOwner: isDanmakuClosedByOwner(for: cid))
        }
        let key = DanmakuSegmentCacheKey(cid: cid, segmentIndex: segmentIndex)
        if let existing = inFlightSegments[key] {
            inFlightCoalesceCount += 1
            return try await existing.value
        }
        let task = Task<DanmakuSegmentFetchResult, Error>(priority: .utility) {
            try await loader()
        }
        inFlightSegments[key] = task
        defer {
            if inFlightSegments[key] == task { inFlightSegments[key] = nil }
        }
        return try await task.value
    }
    func inFlightCoalescedCount() -> Int { inFlightCoalesceCount }
    func danmaku(for cid: Int, segmentIndex: Int = 1) -> [DanmakuItem]? {
        trimExpired()
        let key = DanmakuSegmentCacheKey(cid: cid, segmentIndex: segmentIndex)
        guard var entry = danmakuSegments[key] else {
            misses += 1
            return nil
        }
        entry.lastAccessedAt = Date()
        danmakuSegments[key] = entry
        hits += 1
        return entry.items
    }
    func storeDanmaku(_ items: [DanmakuItem], for cid: Int, segmentIndex: Int = 1) {
        let key = DanmakuSegmentCacheKey(cid: cid, segmentIndex: segmentIndex)
        let bytes = items.reduce(0) { $0 + $1.text.utf8.count + 48 }
        if let existing = danmakuSegments[key] { estimatedBytes -= existing.bytes }
        let now = Date()
        danmakuSegments[key] = DanmakuEntry(items: items, bytes: bytes, storedAt: now, lastAccessedAt: now)
        estimatedBytes += bytes
        trimIfNeeded()
        ResourceCacheAutoTrim.schedule()
    }
    func isDanmakuClosedByOwner(for cid: Int) -> Bool { closedByOwnerCIDs.contains(cid) }
    func storeDanmakuClosedByOwner(_ isClosed: Bool, for cid: Int) {
        if isClosed { closedByOwnerCIDs.insert(cid) } else { closedByOwnerCIDs.remove(cid) }
    }
    func appendDanmaku(_ item: DanmakuItem, for cid: Int, segmentIndex: Int = 1) {
        let key = DanmakuSegmentCacheKey(cid: cid, segmentIndex: segmentIndex)
        guard let existing = danmakuSegments[key], !existing.items.contains(where: { $0.id == item.id }) else { return }
        storeDanmaku(existing.items + [item], for: cid, segmentIndex: segmentIndex)
    }
    func clear() {
        evictions += danmakuSegments.count
        danmakuSegments.removeAll()
        for task in inFlightSegments.values { task.cancel() }
        inFlightSegments.removeAll()
        closedByOwnerCIDs.removeAll()
        estimatedBytes = 0
        inFlightCoalesceCount = 0
    }
    func statistics() -> TimedResourceCacheStatistics {
        trimExpired()
        return TimedResourceCacheStatistics(danmakuSegmentCount: danmakuSegments.count, estimatedBytes: estimatedBytes,
            byteCapacity: byteCapacity, hits: hits, misses: misses, evictions: evictions)
    }
    private func trimExpired(now: Date = Date()) {
        trimBudgetedEntries(
            &danmakuSegments, bytes: &estimatedBytes, evictions: &evictions, maxEntries: .max, maxBytes: .max,
            isExpired: { now.timeIntervalSince($0.storedAt) >= ttl }, lastAccessedAt: \.lastAccessedAt, size: \.bytes)
    }
    private func trimIfNeeded() {
        let now = Date()
        trimBudgetedEntries(
            &danmakuSegments, bytes: &estimatedBytes, evictions: &evictions, maxEntries: danmakuLimit,
            maxBytes: byteCapacity, isExpired: { now.timeIntervalSince($0.storedAt) >= ttl },
            lastAccessedAt: \.lastAccessedAt, size: \.bytes)
    }
}

nonisolated final class BiliCommentFirstPageCache: Sendable {
    static let shared = BiliCommentFirstPageCache()
    struct Viewer: Hashable, Sendable {
        let playbackMID, interactionMID: Int?
        let playbackVersion, interactionVersion: Int
        let guest: Bool

        @MainActor static func current(for api: BiliAPIClient) -> Self {
            let session = api.sessionStore
            let multiple = api.libraryStore.multiAccountEnabled
            let main = session.mainAccountMID
            return Self(
                playbackMID: multiple ? session.playbackAccountMID ?? main : main,
                interactionMID: multiple ? session.interactionAccountMID ?? main : main,
                playbackVersion: multiple ? session.playbackAccountCredentialVersion : session.playbackCredentialVersion,
                interactionVersion: multiple ? session.interactionAccountCredentialVersion : session.playbackCredentialVersion,
                guest: api.libraryStore.guestModeEnabled)
        }
    }
    private struct Key: Hashable, Sendable {
        let oid: String
        let type: Int
        let sort: CommentSort
        let viewer: Viewer
    }
    private struct Entry: Sendable {
        let page: CommentPage
        let storedAt: TimeInterval
        var lastAccessedAt: TimeInterval
    }
    private let ttl: TimeInterval
    private let maxEntries: Int
    private let lock = OSAllocatedUnfairLock<[Key: Entry]>(initialState: [:])
    init(ttl: TimeInterval = 90, maxEntries: Int = 64) {
        self.ttl = ttl
        self.maxEntries = maxEntries
    }
    func page(oid: String, type: Int, sort: CommentSort, viewer: Viewer,
        now: TimeInterval = CFAbsoluteTimeGetCurrent()) -> CommentPage? {
        let cacheKey = Key(oid: oid, type: type, sort: sort, viewer: viewer)
        return lock.withLock { entries in
            guard var entry = entries[cacheKey] else { return nil }
            guard now - entry.storedAt <= ttl else {
                entries.removeValue(forKey: cacheKey)
                return nil
            }
            entry.lastAccessedAt = now
            entries[cacheKey] = entry
            return entry.page
        }
    }
    func store(_ page: CommentPage, oid: String, type: Int, sort: CommentSort, viewer: Viewer,
        now: TimeInterval = CFAbsoluteTimeGetCurrent()) {
        let cacheKey = Key(oid: oid, type: type, sort: sort, viewer: viewer)
        lock.withLock { entries in
            entries[cacheKey] = Entry(page: page, storedAt: now, lastAccessedAt: now)
            if entries.count > maxEntries {
                for (expiredKey, entry) in entries where now - entry.storedAt > ttl {
                    entries.removeValue(forKey: expiredKey)
                }
                if entries.count > maxEntries {
                    let overflow = entries.count - maxEntries
                    for victim in entries.sorted(by: { $0.value.lastAccessedAt < $1.value.lastAccessedAt }).prefix(overflow) {
                        entries.removeValue(forKey: victim.key)
                    }
                }
            }
        }
    }
    func invalidate(oid: String, type: Int) {
        lock.withLock { entries in
            for key in entries.keys where key.oid == oid && key.type == type { entries.removeValue(forKey: key) }
        }
    }
    func clear() { lock.withLock { $0.removeAll() } }
    var count: Int { lock.withLock(\.count) }
}

actor BiliNetworkPreconnectCoordinator {
    static let shared = BiliNetworkPreconnectCoordinator()
    private let cooldown: TimeInterval
    private var lastPreconnectAtByOrigin: [String: TimeInterval] = [:]
    init(cooldown: TimeInterval = 45) { self.cooldown = cooldown }
    @discardableResult func preconnect(
        urls: [URL], using session: URLSession, assumesHTTP3: Bool = true, force: Bool = false
    ) async -> Int {
        let now = CFAbsoluteTimeGetCurrent()
        var targets: [URL] = []
        var seenOrigins = Set<String>()
        for url in urls {
            guard let host = url.host?.lowercased(), !host.isEmpty else { continue }
            let scheme = (url.scheme ?? "https").lowercased()
            let origin = "\(scheme)://\(host)"
            guard seenOrigins.insert(origin).inserted else { continue }
            if !force, let lastAt = lastPreconnectAtByOrigin[origin], now - lastAt < cooldown { continue }
            lastPreconnectAtByOrigin[origin] = now
            targets.append(url)
        }
        guard !targets.isEmpty else { return 0 }
        await withTaskGroup(of: Void.self) { group in
            for url in targets {
                group.addTask(priority: .utility) {
                    var request = URLRequest(url: url)
                    request.httpMethod = "HEAD"
                    request.cachePolicy = .reloadIgnoringLocalCacheData
                    request.timeoutInterval = 3.0
                    request.networkServiceType = .responsiveData
                    request.assumesHTTP3Capable = assumesHTTP3
                    _ = try? await session.data(for: request)
                }
            }
        }
        return targets.count
    }
    func reset() { lastPreconnectAtByOrigin.removeAll() }
}

actor ResourceRequestLimiter {
    static let shared = ResourceRequestLimiter()
    private let maxConcurrentDanmakuLoads = 3
    private var activeDanmakuLoads = 0
    private struct DanmakuWaiter {
        let id: UUID
        let continuation: CheckedContinuation<Void, any Error>
    }
    private var danmakuWaiters: [DanmakuWaiter] = []
    var danmakuLoadCounts: (active: Int, waiting: Int) { (activeDanmakuLoads, danmakuWaiters.count) }

    func runDanmaku<T: Sendable>(_ operation: @Sendable () async throws -> T) async throws -> T {
        let id = UUID()
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            if activeDanmakuLoads < maxConcurrentDanmakuLoads {
                activeDanmakuLoads += 1
            } else {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                    danmakuWaiters.append(DanmakuWaiter(id: id, continuation: continuation))
                }
            }
        } onCancel: {
            Task { await self.cancelDanmakuWaiter(id: id) }
        }
        defer { releaseDanmakuLoad() }
        try Task.checkCancellation()
        return try await operation()
    }

    private func cancelDanmakuWaiter(id: UUID) {
        guard let index = danmakuWaiters.firstIndex(where: { $0.id == id }) else { return }
        danmakuWaiters.remove(at: index).continuation.resume(throwing: CancellationError())
    }

    private func releaseDanmakuLoad() {
        if !danmakuWaiters.isEmpty {
            // Transfer the occupied slot before resuming the oldest waiter.
            danmakuWaiters.removeFirst().continuation.resume()
        } else {
            activeDanmakuLoads -= 1
        }
    }
}

nonisolated struct ResourceCacheSummary: Sendable {
    let playURL: PlayURLCacheStatistics
    let image: RemoteImageCacheStatistics
    let api: URLCacheStatistics
    let apiMemory: BiliAPIResponseMemoryCacheStatistics
    let videoRangeMedia: VideoRangeCacheStatistics
    let progressiveMedia: ProgressiveMediaCacheStatistics
    let danmakuSegments: TimedResourceCacheStatistics
    var diskBytes: Int {
        [image.diskUsage, api.diskUsage, videoRangeMedia.estimatedBytes].reduce(0) { $0 + max(0, $1) }
    }
    var estimatedMemoryBytes: Int {
        [apiMemory.estimatedBytes, progressiveMedia.estimatedBytes, danmakuSegments.estimatedBytes].reduce(0) {
            $0 + max(0, $1)
        }
    }
    var managedBytes: Int { diskBytes + estimatedMemoryBytes }
}

nonisolated enum ResourceCacheLimitSettings {
    static let isEnabledKey = "ResourceCacheLimitSettings.isEnabled"
    static let megabytesKey = "ResourceCacheLimitSettings.limitMegabytes"
    static let defaultIsEnabled = true
    static let defaultLimitMegabytes = 1024
    static let minimumLimitMegabytes = 256
    static let maximumLimitMegabytes = 4096
    static let limitMegabytePresets = [256, 512, 1024, 2048, 4096]
    static var isEnabled: Bool { UserDefaults.standard.object(forKey: isEnabledKey) as? Bool ?? defaultIsEnabled }
    static var limitMegabytes: Int {
        let stored = UserDefaults.standard.integer(forKey: megabytesKey)
        return normalizedLimitMegabytes(stored > 0 ? stored : defaultLimitMegabytes)
    }
    static var limitBytes: Int? { isEnabled ? limitMegabytes * 1024 * 1024 : nil }
    static func clampedMegabytes(_ value: Int) -> Int { normalizedLimitMegabytes(value) }
    static func normalizedLimitMegabytes(_ value: Int) -> Int {
        let clampedValue = min(max(value, minimumLimitMegabytes), maximumLimitMegabytes)
        return limitMegabytePresets.min { abs($0 - clampedValue) < abs($1 - clampedValue) } ?? defaultLimitMegabytes
    }
}

actor ResourceCacheAutoTrimCoordinator {
    static let shared = ResourceCacheAutoTrimCoordinator()
    private var scheduledTask: Task<Void, Never>?
    func scheduleIfNeeded() {
        guard ResourceCacheLimitSettings.isEnabled, scheduledTask == nil else { return }
        scheduledTask = Task(priority: .utility) {
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled else { return }
            await ResourceCacheCenter.enforceConfiguredLimit()
            await ResourceCacheAutoTrimCoordinator.shared.finishScheduledTask()
        }
    }
    func finishScheduledTask() { scheduledTask = nil }
}

nonisolated enum ResourceCacheAutoTrim {
    static func schedule() {
        guard ResourceCacheLimitSettings.isEnabled else { return }
        Task(priority: .utility) { await ResourceCacheAutoTrimCoordinator.shared.scheduleIfNeeded() }
    }
}

nonisolated enum RelatedPlaybackPrefetchPolicy {
    static func candidateLimit(environment: PlaybackEnvironment, backgroundPreloadLimit: Int, isPlaying: Bool,
        isBuffering: Bool) -> Int {
        guard backgroundPreloadLimit >= 3, environment.networkClass == .wifi, !environment.isLowPowerModeEnabled,
            !environment.isThermallyConstrained, isPlaying, !isBuffering
        else { return 0 }
        return min(2, max(1, backgroundPreloadLimit - 1))
    }
}

nonisolated enum ResourceCacheCenter {
    static func summary() async -> ResourceCacheSummary {
        await RemoteImageCache.shared.applyAdaptiveBudget()
        async let playURL = PlayURLCache.shared.statistics()
        async let image = RemoteImageCache.shared.statistics()
        async let apiMemory = BiliAPIResponseMemoryCache.shared.statistics()
        async let videoRangeMedia = VideoRangeCache.shared.statistics()
        async let progressiveMedia = ProgressiveMediaSegmentCache.shared.statistics()
        async let danmakuSegments = DanmakuResourceCache.shared.statistics()
        return await ResourceCacheSummary(
            playURL: playURL, image: image, api: BiliURLSessionFactory.apiCacheStatistics(), apiMemory: apiMemory,
            videoRangeMedia: videoRangeMedia, progressiveMedia: progressiveMedia, danmakuSegments: danmakuSegments)
    }
    @discardableResult static func enforceConfiguredLimit() async -> ResourceCacheSummary {
        guard let limitBytes = ResourceCacheLimitSettings.limitBytes else { return await summary() }
        var current = await summary()
        guard current.managedBytes > limitBytes else { return current }
        let videoRangeTarget = max(0, current.videoRangeMedia.estimatedBytes - (current.managedBytes - limitBytes))
        if videoRangeTarget < current.videoRangeMedia.estimatedBytes {
            await VideoRangeCache.shared.trim(to: Int64(videoRangeTarget))
            current = await summary()
            guard current.managedBytes > limitBytes else { return current }
        }
        let evictionSteps: [@Sendable () async -> Void] = [
            clearProgressiveMedia, { await clearImages(includeDisk: true) }, clearAPI, clearDanmakuSegments,
                clearPlayURL,
        ]
        for step in evictionSteps {
            await step()
            current = await summary()
            if current.managedBytes <= limitBytes { return current }
        }
        return current
    }
    static func clearPlayURL() async {
        await PlayURLCache.shared.clearMemoryCache()
        await VideoPreloadCenter.shared.clearPlayURLCache()
    }
    static func clearPlaybackPerformanceTestCache(bvid: String, mediaURLs: Set<String>, api: BiliAPIClient? = nil) async
    {
        var resolvedMediaURLs = mediaURLs
        resolvedMediaURLs.formUnion(await PlayURLCache.shared.mediaURLs(for: bvid))
        resolvedMediaURLs.formUnion(await VideoPreloadCenter.shared.performanceTestMediaURLs(for: bvid))
        await api?.clearPlaybackPerformanceTestState(bvid: bvid)
        await PlayURLCache.shared.invalidate(bvid: bvid)
        await VideoPreloadCenter.shared.invalidatePerformanceTestCaches(for: bvid)
        await BiliAPIResponseMemoryCache.shared.invalidate(bvid: bvid)
        await ProgressiveMediaSegmentCache.shared.invalidate(urls: resolvedMediaURLs)
        await VideoRangeCache.shared.invalidate(urls: resolvedMediaURLs)
        await LocalHLSBridge.clearWarmupCache(for: resolvedMediaURLs)
    }
    static func clearImages(includeDisk: Bool) async {
        await RemoteImageCache.shared.clearMemoryCache(cancelInFlight: true)
        await MainActor.run { RemoteImageDisplayMemoryCache.shared.clear() }
        if includeDisk { await RemoteImageCache.shared.clearDiskCache() }
    }
    static func clearAPI() async {
        BiliURLSessionFactory.clearAPIURLCache()
        // The shared response cache also clears decoded objects, disk responses and comment pages.
        await BiliAPIResponseMemoryCache.shared.clear()
    }
    static func clearDanmakuSegments() async { await DanmakuResourceCache.shared.clear() }
    static func clearProgressiveMedia() async {
        await ProgressiveMediaSegmentCache.shared.clear()
        await VideoRangeCache.shared.clear()
    }
    static func clearAll() async {
        await clearPlayURL()
        await clearImages(includeDisk: true)
        await clearAPI()
        await clearProgressiveMedia()
        await clearDanmakuSegments()
    }
}

nonisolated enum ResourceLoadingExperiment {
    enum Feature: CaseIterable {
        case resumePacketWarmup
        var storageKey: String { "cc.bili.resourceLoading.resumePacketWarmupExperimentEnabled.v1" }
    }
    static let firstScreenPriorityWindow: TimeInterval = 0.95
    static let resumePacketWarmupAdditionalWait: TimeInterval = 0.10
    static func isFeatureEnabled(_ feature: Feature, in userDefaults: UserDefaults = .standard) -> Bool {
        userDefaults.object(forKey: feature.storageKey) as? Bool ?? true
    }
    static func resumeWarmupWait(normalBudget: TimeInterval, userDefaults: UserDefaults = .standard) -> TimeInterval {
        isFeatureEnabled(.resumePacketWarmup, in: userDefaults)
            ? normalBudget + resumePacketWarmupAdditionalWait : normalBudget
    }
}

nonisolated struct ResourceLoadingDiagnosticEvent: Identifiable, Equatable, Sendable {
    enum Kind: String, Equatable, Sendable {
        case firstScreenWindow, backgroundPreloadDeferred, visibleImagePromoted
        case readRequestOwner, readRequestShared, readRequestFailure
        case dynamicSnapshotHit, dynamicSnapshotMiss, dynamicSnapshotExpired, dynamicSnapshotSaved
        case resumeWarmupHit, resumeWarmupTimeout
        var title: String {
            switch self {
            case .firstScreenWindow: "首屏优先窗口"
            case .backgroundPreloadDeferred: "后台预热延后"
            case .visibleImagePromoted: "屏幕图片提权"
            case .readRequestOwner: "接口新请求"
            case .readRequestShared: "接口复用结果"
            case .readRequestFailure: "合并接口失败"
            case .dynamicSnapshotHit: "动态快照命中"
            case .dynamicSnapshotMiss: "动态快照未命中"
            case .dynamicSnapshotExpired: "动态快照过期"
            case .dynamicSnapshotSaved: "动态快照已保存"
            case .resumeWarmupHit: "续播预热完成"
            case .resumeWarmupTimeout: "续播预热超时"
            }
        }
    }
    let id: UUID
    let timestamp: Date
    let kind: Kind
    let durationMilliseconds: Int
    let details: [String: String]
    var detailText: String { details.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ") }
}

nonisolated struct ResourceLoadingDiagnosticsSnapshot: Equatable, Sendable {
    var firstScreenWindowCount = 0, backgroundPreloadDeferredCount = 0, totalBackgroundPreloadDeferredMilliseconds = 0
    var visibleImagePromotionCount = 0
    var readRequestOwnerCount = 0, readRequestSharedCount = 0, readRequestFailureCount = 0
    var totalReadRequestMilliseconds = 0
    var dynamicSnapshotHitCount = 0, dynamicSnapshotMissCount = 0, dynamicSnapshotExpiredCount = 0
    var dynamicSnapshotSavedCount = 0, dynamicSnapshotSavedBytes = 0, totalDynamicSnapshotAgeMilliseconds = 0
    var resumeWarmupHitCount = 0, resumeWarmupTimeoutCount = 0, totalResumeWarmupMilliseconds = 0
    var events: [ResourceLoadingDiagnosticEvent] = []
    static let empty = Self()
    var averageBackgroundPreloadDeferredMilliseconds: Int {
        average(totalBackgroundPreloadDeferredMilliseconds, count: backgroundPreloadDeferredCount)
    }
    var averageReadRequestMilliseconds: Int {
        average(totalReadRequestMilliseconds, count: readRequestOwnerCount + readRequestSharedCount)
    }
    var averageDynamicSnapshotAgeMilliseconds: Int {
        average(totalDynamicSnapshotAgeMilliseconds, count: dynamicSnapshotHitCount)
    }
    var averageResumeWarmupMilliseconds: Int {
        average(totalResumeWarmupMilliseconds, count: resumeWarmupHitCount + resumeWarmupTimeoutCount)
    }
    private func average(_ total: Int, count: Int) -> Int { count > 0 ? total / count : 0 }
}

nonisolated final class ResourceLoadingDiagnostics: Sendable {
    static let shared = ResourceLoadingDiagnostics()
    private let maximumEventCount: Int
    private let shouldRecord: @Sendable () -> Bool
    private let storedSnapshot = OSAllocatedUnfairLock(initialState: ResourceLoadingDiagnosticsSnapshot.empty)
    init(maximumEventCount: Int = 60, shouldRecord: @escaping @Sendable () -> Bool = { true }) {
        self.maximumEventCount = max(maximumEventCount, 1)
        self.shouldRecord = shouldRecord
    }
    func record(_ kind: ResourceLoadingDiagnosticEvent.Kind, durationMilliseconds: Int = 0, value: Int = 0,
        details: [String: String] = [:]) {
        guard shouldRecord() else { return }
        let durationMs = max(durationMilliseconds, 0)
        let event = ResourceLoadingDiagnosticEvent(
            id: UUID(), timestamp: Date(), kind: kind, durationMilliseconds: durationMs, details: details)
        storedSnapshot.withLock { snapshot in
            switch kind {
            case .firstScreenWindow: snapshot.firstScreenWindowCount += 1
            case .backgroundPreloadDeferred:
                snapshot.backgroundPreloadDeferredCount += 1
                snapshot.totalBackgroundPreloadDeferredMilliseconds += durationMs
            case .visibleImagePromoted: snapshot.visibleImagePromotionCount += 1
            case .readRequestOwner:
                snapshot.readRequestOwnerCount += 1
                snapshot.totalReadRequestMilliseconds += durationMs
            case .readRequestShared:
                snapshot.readRequestSharedCount += 1
                snapshot.totalReadRequestMilliseconds += durationMs
            case .readRequestFailure: snapshot.readRequestFailureCount += 1
            case .dynamicSnapshotHit:
                snapshot.dynamicSnapshotHitCount += 1
                snapshot.totalDynamicSnapshotAgeMilliseconds += durationMs
            case .dynamicSnapshotMiss: snapshot.dynamicSnapshotMissCount += 1
            case .dynamicSnapshotExpired: snapshot.dynamicSnapshotExpiredCount += 1
            case .dynamicSnapshotSaved:
                snapshot.dynamicSnapshotSavedCount += 1
                snapshot.dynamicSnapshotSavedBytes += max(value, 0)
            case .resumeWarmupHit:
                snapshot.resumeWarmupHitCount += 1
                snapshot.totalResumeWarmupMilliseconds += durationMs
            case .resumeWarmupTimeout:
                snapshot.resumeWarmupTimeoutCount += 1
                snapshot.totalResumeWarmupMilliseconds += durationMs
            }
            snapshot.events.append(event)
            if snapshot.events.count > maximumEventCount {
                snapshot.events.removeFirst(snapshot.events.count - maximumEventCount)
            }
        }
    }
    func snapshot() -> ResourceLoadingDiagnosticsSnapshot { storedSnapshot.withLock { $0 } }
    func reset() { storedSnapshot.withLock { $0 = .empty } }
}

nonisolated enum ResourceLoadingDiagnosticsTextFormatter {
    private static let dateFormatterLock: OSAllocatedUnfairLock<DateFormatter> = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return OSAllocatedUnfairLock(initialState: formatter)
    }()
    private static func formatTimestamp(_ date: Date) -> String {
        dateFormatterLock.withLock { $0.string(from: date) }
    }
    static func makeText(snapshot: ResourceLoadingDiagnosticsSnapshot, featureStates: [(String, Bool)]) -> String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "-"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "-"
        let featureText = featureStates.map { "\($0.0)=\($0.1 ? "on" : "off")" }.joined(separator: " ")
        let savedSize = ByteCountFormatter.string(
            fromByteCount: Int64(snapshot.dynamicSnapshotSavedBytes), countStyle: .file)
        var lines = ["CiliCili 资源加载诊断", "generated: \(formatTimestamp(Date()))",
            "version: \(version) (\(build))", "资源加载调度: 已启用", "小功能: \(featureText)", "", "首屏资源优先",
            "  首屏优先窗口: \(snapshot.firstScreenWindowCount)",
            "  后台预热延后: \(snapshot.backgroundPreloadDeferredCount) · 平均 \(snapshot.averageBackgroundPreloadDeferredMilliseconds)ms",
            "", "屏幕图片提权", "  进行中预取提权: \(snapshot.visibleImagePromotionCount)", "", "重复接口合并",
            "  新请求: \(snapshot.readRequestOwnerCount)", "  复用结果: \(snapshot.readRequestSharedCount)",
            "  失败: \(snapshot.readRequestFailureCount)", "  平均等待: \(snapshot.averageReadRequestMilliseconds)ms", "",
            "动态页快速恢复",
            "  快照命中: \(snapshot.dynamicSnapshotHitCount) · 平均缓存年龄 \(snapshot.averageDynamicSnapshotAgeMilliseconds)ms",
            "  未命中: \(snapshot.dynamicSnapshotMissCount) · 过期: \(snapshot.dynamicSnapshotExpiredCount)",
            "  已保存: \(snapshot.dynamicSnapshotSavedCount) · 数据量: \(savedSize)", "", "断点续播预热",
            "  完成: \(snapshot.resumeWarmupHitCount) · 超时: \(snapshot.resumeWarmupTimeoutCount) · 平均 \(snapshot.averageResumeWarmupMilliseconds)ms",
            "", "最近事件"]
        if snapshot.events.isEmpty {
            lines.append("  暂无记录")
        } else {
            for event in snapshot.events.suffix(40).reversed() {
                let detail = event.detailText.isEmpty ? "" : " · \(event.detailText)"
                let dur = event.durationMilliseconds > 0 ? " · \(event.durationMilliseconds)ms" : ""
                lines.append("  \(formatTimestamp(event.timestamp)) · \(event.kind.title)\(dur)\(detail)")
            }
        }
        lines.append(contentsOf: ["", "隐私: 仅包含次数、耗时、缓存大小和功能状态，不包含链接、图片内容、账号、Cookie 或视频标题。"])
        return lines.joined(separator: "\n")
    }
}

nonisolated enum ResourceLoadingForegroundScope: String, Sendable {
    case home, dynamic
}

actor ResourceLoadingForegroundPriorityGate {
    static let shared = ResourceLoadingForegroundPriorityGate()
    private var foregroundUntilByScope: [ResourceLoadingForegroundScope: Date] = [:]
    func beginFirstScreenPriorityWindow(for scope: ResourceLoadingForegroundScope,
        duration: TimeInterval = ResourceLoadingExperiment.firstScreenPriorityWindow) {
        let deadline = Date().addingTimeInterval(max(duration, 0))
        if let existing = foregroundUntilByScope[scope], existing > deadline { return }
        foregroundUntilByScope[scope] = deadline
        ResourceLoadingDiagnostics.shared.record(.firstScreenWindow,
            durationMilliseconds: Int((max(duration, 0) * 1_000).rounded()), details: ["scope": scope.rawValue])
    }
    func backgroundDelayNanoseconds(for scope: ResourceLoadingForegroundScope) -> UInt64 {
        let now = Date()
        guard let deadline = foregroundUntilByScope[scope], deadline > now else {
            foregroundUntilByScope[scope] = nil
            return 0
        }
        let delay = deadline.timeIntervalSince(now)
        ResourceLoadingDiagnostics.shared.record(.backgroundPreloadDeferred,
            durationMilliseconds: Int((delay * 1_000).rounded()), details: ["scope": scope.rawValue])
        return UInt64((delay * 1_000_000_000).rounded(.up))
    }
}
