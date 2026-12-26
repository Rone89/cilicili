import Foundation
import os

private nonisolated struct SponsorBlockSegmentResponse: Decodable {
    let cid: String?
    let category: String
    let actionType: String?
    let segment: [Double]
    let uuid: String
    let videoDuration: Double?
    let votes: Int?
    enum CodingKeys: String, CodingKey {
        case cid, category, actionType, segment, videoDuration, votes, uuid = "UUID"
    }
}

nonisolated final class SponsorBlockSegmentCache: Sendable {
    static let shared = SponsorBlockSegmentCache()
    private static let maxEntries = 64
    private static let nonEmptyTTLSeconds: TimeInterval = 300
    private static let emptyTTLSeconds: TimeInterval = 30
    private struct Entry: Sendable {
        let segments: [SponsorBlockSegment]
        let expiresAt: Date
    }
    private let entries = OSAllocatedUnfairLock<[String: Entry]>(initialState: [:])
    func get(key: String) -> [SponsorBlockSegment]? {
        entries.withLock { map in
            guard let entry = map[key] else { return nil }
            if entry.expiresAt > Date() { return entry.segments }
            map.removeValue(forKey: key)
            return nil
        }
    }
    func set(key: String, segments: [SponsorBlockSegment]) {
        let ttl = segments.isEmpty ? Self.emptyTTLSeconds : Self.nonEmptyTTLSeconds
        entries.withLock { map in
            if map.count >= Self.maxEntries, map[key] == nil,
                let victim = map.min(by: { $0.value.expiresAt < $1.value.expiresAt }) {
                map.removeValue(forKey: victim.key)
            }
            map[key] = Entry(segments: segments, expiresAt: Date().addingTimeInterval(ttl))
        }
    }
    func clear() {
        entries.withLock { $0.removeAll() }
    }
}

nonisolated final class SponsorBlockService: Sendable {
    static let shared = SponsorBlockService(cache: .shared)
    private let baseURL: URL
    private let backupBaseURLs: [URL]
    private let session: URLSession
    private let retryDelay: Duration
    private let cache: SponsorBlockSegmentCache
    private static let appVersion: String =
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String)?.trimmedNil ?? "2.0.1"
    init(baseURL: URL = SponsorBlockServerPolicy.defaultBaseURL, backupBaseURLs: [URL]? = nil,
        session: URLSession = .shared, retryDelay: Duration = .seconds(1),
        cache: SponsorBlockSegmentCache = SponsorBlockSegmentCache()) {
        self.baseURL = baseURL
        self.backupBaseURLs = backupBaseURLs
            ?? (baseURL == SponsorBlockServerPolicy.defaultBaseURL ? [SponsorBlockServerPolicy.backupBaseURL] : [])
        self.session = session
        self.retryDelay = retryDelay
        self.cache = cache
    }
    func clearCache() { cache.clear() }
    func fetchSkipSegments(bvid: String, cid: Int) async throws -> [SponsorBlockSegment] {
        try await fetchSkipSegments(
            bvid: bvid, cid: cid,
            categories: SponsorBlockCategory.defaultEnabledCategories.map(\.rawValue).sorted(),
            serverURL: nil, useCache: true)
    }
    func fetchSkipSegments(
        bvid: String,
        cid: Int,
        categories: [String] = SponsorBlockCategory.defaultEnabledCategories.map(\.rawValue).sorted(),
        serverURL: URL? = nil,
        useCache: Bool = true
    ) async throws -> [SponsorBlockSegment] {
        let normalizedCategories = Array(Set(categories.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty })).sorted()
        guard !normalizedCategories.isEmpty else { return [] }
        let primaryServer = serverURL ?? baseURL
        let cacheKey = "\(primaryServer.absoluteString)|\(bvid)|\(cid)|\(normalizedCategories.joined(separator: ","))"
        if useCache, let cached = cache.get(key: cacheKey) { return cached }
        let serverChain: [URL]
        if primaryServer == SponsorBlockServerPolicy.defaultBaseURL {
            let backups = backupBaseURLs.isEmpty ? [SponsorBlockServerPolicy.backupBaseURL] : backupBaseURLs
            serverChain = [primaryServer] + backups.filter { $0 != primaryServer }
        } else if serverURL == nil {
            serverChain = [baseURL] + backupBaseURLs.filter { $0 != baseURL }
        } else {
            serverChain = [primaryServer]
        }
        var lastError: Error = URLError(.unknown)
        for (index, server) in serverChain.enumerated() {
            let isLastServer = index == serverChain.count - 1
            let maxAttempts = (serverChain.count == 1) ? 3 : (isLastServer ? 2 : 2)
            for attempt in 0..<maxAttempts {
                try Task.checkCancellation()
                do {
                    let segments = try await fetchSkipSegmentsOnce(
                        serverBaseURL: server, bvid: bvid, cid: cid, categories: normalizedCategories)
                    if useCache { cache.set(key: cacheKey, segments: segments) }
                    return segments
                } catch {
                    try Task.checkCancellation()
                    lastError = error
                    let shouldRetrySameServer: Bool
                    let shouldFailover: Bool
                    if let urlError = error as? URLError {
                        let nonCancel = urlError.code != .cancelled
                        shouldRetrySameServer = nonCancel
                        shouldFailover = nonCancel
                    } else if let apiError = error as? BiliAPIError, case .api(let code, _) = apiError {
                        shouldRetrySameServer = (500...599).contains(code) && !(code == 502 && serverChain.count > 1)
                        shouldFailover = (500...599).contains(code)
                    } else if error is DecodingError {
                        shouldRetrySameServer = false
                        shouldFailover = serverChain.count > 1
                    } else {
                        shouldRetrySameServer = false
                        shouldFailover = false
                    }
                    if shouldRetrySameServer, attempt + 1 < maxAttempts {
                        if retryDelay > .zero { try await Task.sleep(for: retryDelay) }
                        continue
                    }
                    if !isLastServer && shouldFailover { break }
                    throw error
                }
            }
        }
        throw lastError
    }
    private func fetchSkipSegmentsOnce(
        serverBaseURL: URL, bvid: String, cid: Int, categories: [String]
    ) async throws -> [SponsorBlockSegment] {
        guard let endpoint = SponsorBlockServerPolicy.endpointURL(baseURL: serverBaseURL, endpoint: "skipSegments"),
            var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)
        else { throw BiliAPIError.invalidURL }
        var queryItems = [URLQueryItem(name: "videoID", value: bvid)]
        if cid > 0 { queryItems.append(URLQueryItem(name: "cid", value: String(cid))) }
        for category in categories { queryItems.append(URLQueryItem(name: "category", value: category)) }
        components.queryItems = queryItems
        guard let url = components.url else { throw BiliAPIError.invalidURL }
        var request = URLRequest(url: url)
        request.timeoutInterval = 6
        applySponsorBlockHeaders(to: &request)
        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        if httpResponse.statusCode == 404 {
            if Self.isHTML404Response(httpResponse, data: data) {
                throw BiliAPIError.api(code: 502, message: "空降服务器返回异常 404 页面")
            }
            return []
        }
        guard (200...299).contains(httpResponse.statusCode) else {
            throw BiliAPIError.api(code: httpResponse.statusCode,
                message: HTTPURLResponse.localizedString(forStatusCode: httpResponse.statusCode))
        }
        return try JSONDecoder.bili.decode([SponsorBlockSegmentResponse].self, from: data).compactMap { r in
            guard r.segment.count >= 2, r.segment[0].isFinite, r.segment[1].isFinite, r.segment[0] >= 0,
                r.segment[1] > r.segment[0]
            else { return nil }
            return SponsorBlockSegment(uuid: r.uuid, category: r.category, actionType: r.actionType ?? "skip",
                startTime: r.segment[0], endTime: r.segment[1], videoDuration: r.videoDuration, votes: r.votes,
                source: .remote, confidence: 1.0, note: nil, remoteServerBaseURL: serverBaseURL)
        }.filter(\.isSkippable).sorted { $0.startTime < $1.startTime }
    }
    func checkServerStatus(baseURL: URL) async -> SponsorBlockServerStatus {
        let start = CFAbsoluteTimeGetCurrent()
        for endpointName in ["status", "status/uptime"] {
            guard let url = SponsorBlockServerPolicy.endpointURL(baseURL: baseURL, endpoint: endpointName) else {
                return SponsorBlockServerStatus(reachable: false, latencyMilliseconds: nil, message: "服务器地址无效")
            }
            var request = URLRequest(url: url)
            request.timeoutInterval = 5
            applySponsorBlockHeaders(to: &request)
            do {
                let (data, response) = try await session.data(for: request)
                let elapsedMs = max(1, Int(((CFAbsoluteTimeGetCurrent() - start) * 1000).rounded()))
                guard let httpResponse = response as? HTTPURLResponse else {
                    return SponsorBlockServerStatus(reachable: false, latencyMilliseconds: nil, message: "响应无效")
                }
                if httpResponse.statusCode == 404 {
                    if Self.isHTML404Response(httpResponse, data: data) {
                        return SponsorBlockServerStatus(
                            reachable: false, latencyMilliseconds: elapsedMs, message: "服务器返回异常 404")
                    }
                    if endpointName == "status" { continue }
                    return SponsorBlockServerStatus(reachable: false, latencyMilliseconds: elapsedMs, message: "HTTP 404")
                }
                if (200...299).contains(httpResponse.statusCode) && !Self.isHTML404Response(httpResponse, data: data) {
                    return SponsorBlockServerStatus(
                        reachable: true, latencyMilliseconds: elapsedMs, message: "连接正常（\(elapsedMs) ms）")
                }
                return SponsorBlockServerStatus(
                    reachable: false, latencyMilliseconds: elapsedMs, message: "HTTP \(httpResponse.statusCode)")
            } catch {
                return SponsorBlockServerStatus(reachable: false, latencyMilliseconds: nil, message: "无法连接")
            }
        }
        return SponsorBlockServerStatus(reachable: false, latencyMilliseconds: nil, message: "无法连接")
    }
    func reportViewed(uuid: String, serverBaseURL: URL? = nil) async {
        let targetBase = serverBaseURL ?? baseURL
        guard let url = SponsorBlockServerPolicy.endpointURL(baseURL: targetBase, endpoint: "viewedVideoSponsorTime")
        else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 8
        applySponsorBlockHeaders(to: &request)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONEncoder.bili.encode(["UUID": uuid])
        _ = try? await session.data(for: request)
    }
    private func applySponsorBlockHeaders(to request: inout URLRequest) {
        request.setValue("https://github.com/Rone89/cilicili", forHTTPHeaderField: "Origin")
        request.setValue(Self.appVersion, forHTTPHeaderField: "x-ext-version")
        request.setValue("cilicili/\(Self.appVersion)", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
    }
    static func isHTML404Response(_ response: HTTPURLResponse, data: Data) -> Bool {
        let contentType = response.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
        if contentType.contains("text/html") { return true }
        guard !data.isEmpty else { return false }
        let prefix = String(data: data.prefix(256), encoding: .utf8)?.lowercased() ?? ""
        return prefix.contains("<html") || prefix.contains("<!doctype html")
    }
}
