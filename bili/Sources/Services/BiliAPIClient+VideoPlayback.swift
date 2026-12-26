import Foundation
import OSLog
import QuartzCore

nonisolated struct VideoContentRequestContext: Sendable {
    let cookieHeader: String
    let guestModeCookieHeader: String?
    let credentialVersion: Int
}

nonisolated struct PlaybackAPIRequestContext: Sendable {
    let cookieHeader, anonymousCookieHeader: String
    let appAccessKey: String?
    let effectivePreferredVideoQuality: Int?
    let playbackStreamSourcePreference: PlaybackStreamSourcePreference
    let isLoggedIn: Bool
    let currentUserMID: Int?
    let guestModeEnabled: Bool
    let playbackCredentialVersion: Int
    let isAccountPurposeEnabled: Bool
}

nonisolated struct VideoSubtitleTrack: Decodable, Sendable, Equatable, Identifiable {
    let lan, lanDoc: String
    let isAI: Bool
    let subtitleURL, subtitleURLV2: String?
    var id: String { lan }
    enum CodingKeys: String, CodingKey {
        case lan, type, lanDoc = "lan_doc", subtitleURL = "subtitle_url", subtitleURLV2 = "subtitle_url_v2"
    }
    init(lan: String, lanDoc: String? = nil, isAI: Bool = false, subtitleURL: String? = nil,
        subtitleURLV2: String? = nil) {
        self.lan = lan
        self.lanDoc = lanDoc ?? lan
        self.isAI = isAI
        self.subtitleURL = subtitleURL
        self.subtitleURLV2 = subtitleURLV2
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let lanVal: String = try c.req(.lan)
        lan = lanVal
        lanDoc = try c.opt(.lanDoc) ?? lanVal
        isAI = (c.soft(.type) as Int?) == 1
        subtitleURL = try c.opt(.subtitleURL)
        subtitleURLV2 = try c.opt(.subtitleURLV2)
    }
}

nonisolated struct VideoSubtitleCue: Decodable, Sendable, Equatable {
    let from, to: Double
    let content: String
}

nonisolated struct VideoSubtitleCueList: Decodable, Sendable, Equatable { let body: [VideoSubtitleCue]? }
nonisolated struct VideoPlayerSubtitleInfo: Decodable, Sendable, Equatable { let subtitles: [VideoSubtitleTrack]? }
nonisolated struct VideoPlayerDanmakuMaskInfo: Decodable, Sendable, Equatable {
    let cid, plat, fps, time: Int?
    let maskURL: String?
    enum CodingKeys: String, CodingKey {
        case cid, plat, fps, time
        case maskURL = "mask_url"
    }
    var normalizedURL: URL? {
        guard let raw = maskURL?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        let absolute: String
        if raw.hasPrefix("//") { absolute = "https:" + raw }
        else if raw.hasPrefix("http://") { absolute = "https://" + raw.dropFirst("http://".count) }
        else if raw.hasPrefix("https://") { absolute = raw }
        else { absolute = "https://" + raw }
        return URL(string: absolute)
    }
}
nonisolated struct VideoViewPoint: Decodable, Sendable, Equatable {
    let from, to: Double
    let content: String
    enum CodingKeys: String, CodingKey { case from, to, content }
    init(from: Double, to: Double, content: String) {
        self.from = from
        self.to = to
        self.content = content
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func decodeSeconds(_ key: CodingKeys) -> Double {
            if let v = try? c.decodeIfPresent(Double.self, forKey: key) { return v }
            if let v = try? c.decodeIfPresent(Int.self, forKey: key) { return Double(v) }
            if let s = try? c.decodeIfPresent(String.self, forKey: key), let v = Double(s) { return v }
            return 0
        }
        from = decodeSeconds(.from)
        to = decodeSeconds(.to)
        content = (try? c.decodeIfPresent(String.self, forKey: .content)) ?? ""
    }
}
nonisolated struct VideoPlayerSupplementalInfo: Sendable, Equatable {
    let subtitles: [VideoSubtitleTrack]
    let dmMask: VideoPlayerDanmakuMaskInfo?
    let viewPoints: [VideoViewPoint]
    init(subtitles: [VideoSubtitleTrack], dmMask: VideoPlayerDanmakuMaskInfo?, viewPoints: [VideoViewPoint] = []) {
        self.subtitles = subtitles
        self.dmMask = dmMask
        self.viewPoints = viewPoints
    }
}
nonisolated struct VideoPlayerSubtitlePayload: Decodable, Sendable, Equatable {
    let subtitle: VideoPlayerSubtitleInfo?
    let dmMask: VideoPlayerDanmakuMaskInfo?
    let viewPoints: [VideoViewPoint]?
    enum CodingKeys: String, CodingKey {
        case subtitle
        case dmMask = "dm_mask"
        case viewPoints = "view_points"
    }
}

nonisolated enum PlayURLCodecPreference: String, CaseIterable {
    case av1, hevc, automatic, avc
    static func primaryPlaybackOrder(requestedQuality: Int?) -> [PlayURLCodecPreference] {
        playbackOrder(for: VideoCodecPreference.stored(), requestedQuality: requestedQuality)
    }
    static func extendedPlaybackOrder(requestedQuality: Int?) -> [PlayURLCodecPreference] {
        playbackOrder(for: VideoCodecPreference.stored(), requestedQuality: requestedQuality)
    }
    private static func playbackOrder(for preference: VideoCodecPreference, requestedQuality: Int?)
        -> [PlayURLCodecPreference] {
        if requestedQuality.map({ BiliAPIClient.requiresAutomaticCodecNegotiation(requestedQuality: $0) }) == true {
            return [.automatic]
        }
        let configuredOrder = preference.codecOrder.compactMap { codec -> PlayURLCodecPreference? in
            switch codec {
            case .av1: .av1
            case .hevc: .hevc
            case .h264: .avc
            case .unknown: nil
            }
        }
        guard configuredOrder.count > 1 else { return configuredOrder.isEmpty ? [.automatic] : configuredOrder }
        return configuredOrder.first == .av1 ? [.automatic] + configuredOrder : configuredOrder + [.automatic]
    }
    func videoCodecid(requestedQuality: Int) -> String? {
        guard !BiliAPIClient.requiresAutomaticCodecNegotiation(requestedQuality: requestedQuality) else { return nil }
        switch self {
        case .av1: return "13"
        case .hevc: return "12"
        case .automatic: return nil
        case .avc: return "7"
        }
    }
    var stageSuffix: String {
        switch self {
        case .av1: "AV1"
        case .hevc: ""
        case .automatic: "AutoCodec"
        case .avc: "AVC"
        }
    }
    func accepts(_ data: PlayURLData) -> Bool {
        switch self {
        case .av1: data.dash?.video?.contains(where: \.isAV1VideoCodec) == true
        case .hevc: data.dash?.video?.contains(where: \.isHEVCVideoCodec) == true
        case .avc: data.dash?.video?.contains(where: \.isAVCVideoCodec) == true
        case .automatic: true
        }
    }
    var selectionCodecFamily: VideoCodecFamily? {
        switch self {
        case .av1: .av1
        case .hevc: .hevc
        case .avc: .h264
        case .automatic: VideoCodecPreference.stored().codecOrder.first
        }
    }
    var allowsUnavailableQualityFallback: Bool { self != .automatic }
}

private actor PendingPlayURLRequestStartGate {
    private var isOpen = false
    private var waiters = [CheckedContinuation<Void, Never>]()
    func wait() async {
        guard !isOpen else { return }
        await withCheckedContinuation { continuation in
            if isOpen { continuation.resume() } else { waiters.append(continuation) }
        }
    }
    func open() {
        guard !isOpen else { return }
        isOpen = true
        let pending = waiters
        waiters.removeAll()
        for waiter in pending { waiter.resume() }
    }
}

nonisolated private struct PiliPlusWBIQualityAttempt: Sendable {
    let queryQuality: Int
    let selectedQuality: Int?
    let data: PlayURLData?
    let elapsedMilliseconds: Double
    let selectionElapsedMilliseconds: Double?
    let responseDiagnostic: String?
    let error: Error?
    var isSuccessful: Bool { error == nil && data != nil && selectedQuality != nil }
}

private struct StartupPlayURLAttempt: Sendable {
    let stage: String
    let route: StartupPlayURLRoute?
    let elapsedMilliseconds: Int?
    let data: PlayURLData?
    let error: Error?
    let isAuthoritativePlayURLSource: Bool
}

struct StartupPlayURLRaceResult: Sendable {
    let data: PlayURLData
    let isVerifiedUnavailablePreferredFallback: Bool
}

actor PiliPlusWebpageHedgeDelayGate {
    private var triggered = false
    private var cancelled = false
    private var continuation: CheckedContinuation<Void, Error>?
    private var timerTask: Task<Void, Never>?
    func wait(nanoseconds: UInt64) async throws {
        guard nanoseconds > 0 else { return }
        try Task.checkCancellation()
        if triggered { return }
        if cancelled { throw CancellationError() }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                if triggered {
                    cont.resume()
                    return
                }
                if cancelled || Task.isCancelled {
                    cont.resume(throwing: CancellationError())
                    return
                }
                continuation = cont
                timerTask = Task.detached(priority: .userInitiated) { [weak self] in
                    try? await Task.sleep(nanoseconds: nanoseconds)
                    await self?.trigger()
                }
            }
        } onCancel: {
            Task { await self.cancel() }
        }
    }
    func trigger() {
        guard !triggered else { return }
        triggered = true
        timerTask?.cancel()
        timerTask = nil
        let pending = continuation
        continuation = nil
        pending?.resume()
    }
    private func cancel() {
        guard !cancelled else { return }
        cancelled = true
        timerTask?.cancel()
        timerTask = nil
        let pending = continuation
        continuation = nil
        pending?.resume(throwing: CancellationError())
    }
}

nonisolated struct PiliPlusWebpageHedge: Sendable {
    let scheduledAt: CFTimeInterval
    let delayNanoseconds: UInt64
    let delayGate: PiliPlusWebpageHedgeDelayGate
    let task: Task<PlayURLData, Error>
    func triggerImmediately() async { await delayGate.trigger() }
}

extension BiliAPIClient {
    private static let historyLogger = Logger(subsystem: "cc.bili", category: "History")
    struct TargetQualityUnavailableError: LocalizedError, Sendable {
        let requestedQuality: Int
        let fallbackQuality: Int?
        let fallbackData: PlayURLData?
        init(requestedQuality: Int, fallbackQuality: Int?, fallbackData: PlayURLData? = nil) {
            self.requestedQuality = requestedQuality
            self.fallbackQuality = fallbackQuality
            self.fallbackData = fallbackData
        }
        var errorDescription: String? { "目标清晰度 \(requestedQuality) 明确不可用" }
    }
    // MARK: - Video Content, Subtitles & Listen Playlist
    func videoContentListTask(for key: String) async -> Task<[VideoItem], Error>? {
        await state.videoListTask(for: key)
    }
    func setVideoContentListTask(_ task: Task<[VideoItem], Error>, for key: String) async {
        await state.setVideoListTask(task, for: key)
    }
    func clearVideoContentListTask(for key: String) async { await state.clearVideoListTask(for: key) }
    func videoContentDetailTask(for key: String) async -> Task<VideoItem, Error>? {
        await state.videoDetailTask(for: key)
    }
    func setVideoContentDetailTask(_ task: Task<VideoItem, Error>, for key: String) async {
        await state.setVideoDetailTask(task, for: key)
    }
    func clearVideoContentDetailTask(for key: String) async { await state.clearVideoDetailTask(for: key) }
    func fetchPopularVideos(page: Int = 1, bypassCache: Bool = false) async throws -> [VideoItem] {
        let taskKey = bypassCache ? "popular|\(page)|fresh" : "popular|\(page)"
        if let task = await videoContentListTask(for: taskKey) { return try await task.value }
        let task = Task<[VideoItem], Error>(priority: .userInitiated) { [self] in
            let response: BiliResponse<BiliPage<VideoItem>> = try await get(
                base: baseURL, path: "/x/web-interface/popular", query: ["pn": String(page), "ps": "20"],
                cachePolicy: bypassCache ? .reloadIgnoringLocalCacheData : .useProtocolCachePolicy,
                responseCachePolicy: bypassCache ? nil : .brief)
            try response.checkCode()
            return response.payload?.list ?? []
        }
        await setVideoContentListTask(task, for: taskKey)
        do {
            let videos = try await task.value
            await clearVideoContentListTask(for: taskKey)
            return videos
        } catch {
            await clearVideoContentListTask(for: taskKey)
            throw error
        }
    }
    private func coalescedVideoDetail(taskKey: String, priority: TaskPriority, query: [String: String],
        cookieHeader: String, urlPriority: Float = URLSessionTask.defaultPriority) async throws -> VideoItem {
        if let existingTask = await videoContentDetailTask(for: taskKey) {
            return try await Self.awaitSharedTask(existingTask)
        }
        let task = Task<VideoItem, Error>(priority: priority) { [self] in
            defer { Task(priority: .utility) { [self] in await self.clearVideoContentDetailTask(for: taskKey) } }
            return try await getPayload(path: "/x/web-interface/view", query: query, cookieHeader: cookieHeader,
                responseCachePolicy: .detail, priority: urlPriority)
        }
        await setVideoContentDetailTask(task, for: taskKey)
        return try await Self.awaitSharedTask(task)
    }
    func fetchVideoDetail(
        bvid: String, bypassesCache: Bool = false, urlPriority: Float = URLSessionTask.highPriority
    ) async throws -> VideoItem {
        let context = await videoContentRequestContext()
        let idParam = BiliVideoID.webViewIdentifierQueryItem(for: bvid)
        if bypassesCache {
            return try await getPayload(
                path: "/x/web-interface/view", query: [idParam.key: idParam.value], cookieHeader: context.cookieHeader,
                cachePolicy: .reloadIgnoringLocalCacheData, priority: urlPriority)
        }
        return try await coalescedVideoDetail(
            taskKey: "\(idParam.key):\(idParam.value)|credential:\(context.credentialVersion)",
            priority: urlPriority >= URLSessionTask.highPriority ? .userInitiated : .utility,
            query: [idParam.key: idParam.value], cookieHeader: context.cookieHeader, urlPriority: urlPriority)
    }
    func fetchVideoDetail(aid: Int, priority: Float = URLSessionTask.defaultPriority) async throws -> VideoItem {
        let context = await videoContentRequestContext()
        return try await coalescedVideoDetail(taskKey: "aid:\(aid)|credential:\(context.credentialVersion)",
            priority: priority <= URLSessionTask.lowPriority ? .utility : .userInitiated, query: ["aid": String(aid)],
            cookieHeader: context.cookieHeader, urlPriority: priority)
    }
    func fetchVideoRelated(bvid: String) async throws -> [VideoItem] {
        let context = await videoContentRequestContext()
        let idParam = BiliVideoID.webViewIdentifierQueryItem(for: bvid)
        let response: BiliResponse<[VideoItem]> = try await get(
            base: baseURL, path: "/x/web-interface/archive/related",
            query: [idParam.key: idParam.value, "pn": "1", "ps": "40"], userAgent: Self.webUserAgent,
            cookieHeader: context.guestModeCookieHeader ?? context.cookieHeader,
            cachePolicy: .reloadIgnoringLocalCacheData,
            responseCachePolicy: .short)
        try response.checkCode()
        return response.payload ?? []
    }
    func fetchVideoShot(bvid: String, cid: Int) async throws -> VideoShotMetadata {
        let normalizedBVID = BiliVideoID.canonicalPlayableID(bvid)
        guard !normalizedBVID.isEmpty, cid > 0 else { throw BiliAPIError.missingPayload }
        let idParam = BiliVideoID.webViewIdentifierQueryItem(for: normalizedBVID)
        let context = await playbackAPIRequestContext()
        let metadata: VideoShotMetadata = try await getPayload(
            path: "/x/player/videoshot", query: [idParam.key: idParam.value, "cid": String(cid), "index": "1"],
            referer: "https://www.bilibili.com/video/\(normalizedBVID)", userAgent: Self.webUserAgent,
            cookieHeader: context.cookieHeader, responseCachePolicy: .long, priority: URLSessionTask.defaultPriority)
        guard metadata.isUsable else { throw BiliAPIError.missingPayload }
        return metadata
    }
    func fetchOfficialVideoListenPlaylist(aid: Int, cid: Int?, cursor: String? = nil,
        sortOrder: VideoListenPlaylistSortOrder = .normal) async throws -> BiliListenerPlaylistPage {
        guard aid > 0 else { throw BiliListenerPlaylistError.invalidAnchor }
        let normalizedCursor = cursor?.trimmingCharacters(in: .whitespacesAndNewlines)
        if normalizedCursor?.isEmpty != false, (cid ?? 0) <= 0 { throw BiliListenerPlaylistError.invalidAnchor }
        let context = await videoListenPlaylistRequestContext()
        guard !context.guestModeEnabled, let accessKey = context.appAccessKey?.trimmedNil else {
            throw BiliListenerPlaylistError.missingAccessKey
        }
        let profile = BiliAppSigner.Profile.androidHD
        let buvid = Self.cookieValue(named: "buvid3", in: context.cookieHeader)
            ?? Self.cookieValue(named: "buvid4", in: context.cookieHeader)
            ?? Self.cookieValue(named: "buvid3", in: context.anonymousCookieHeader)
            ?? Self.cookieValue(named: "buvid4", in: context.anonymousCookieHeader) ?? ""
        let headers = BiliListenerPlaylistCodec.grpcHeaders(
            accessKey: accessKey, buvid: buvid, networkClass: PlaybackEnvironment.current.networkClass,
            traceID: Self.piliPlusTraceID())
        let message = try BiliListenerPlaylistCodec.encodeRequest(
            aid: aid, cid: cid, cursor: normalizedCursor, sortOrder: sortOrder)
        var request = try await makeRequest(base: appURL, path: BiliListenerPlaylistCodec.endpointPath, query: [:],
            referer: "https://www.bilibili.com/video/av\(aid)", userAgent: profile.userAgent,
            cookieHeader: context.cookieHeader, additionalHeaders: headers, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = "POST"
        request.httpBody = BiliListenerPlaylistCodec.frame(message)
        let (data, response) = try await self.data(
            for: request, priority: URLSessionTask.highPriority, retryPolicy: .api)
        guard let httpResponse = response as? HTTPURLResponse else { throw BiliListenerPlaylistError.invalidResponse }
        guard (200..<300).contains(httpResponse.statusCode) else {
            throw BiliListenerPlaylistError.invalidHTTPStatus(httpResponse.statusCode)
        }
        if let biliStatus = httpResponse.value(forHTTPHeaderField: "bili-status-code")?.trimmedNil.flatMap(Int.init),
            biliStatus != 0 {
            let msg = httpResponse.value(forHTTPHeaderField: "bili-status-message")
                ?? httpResponse.value(forHTTPHeaderField: "grpc-message")
            throw BiliListenerPlaylistError.grpcStatus(biliStatus, msg?.removingPercentEncoding ?? msg)
        }
        if let grpcStatus = httpResponse.value(forHTTPHeaderField: "grpc-status")?.trimmedNil.flatMap(Int.init),
            grpcStatus != 0 {
            let msg = httpResponse.value(forHTTPHeaderField: "grpc-message")
            throw BiliListenerPlaylistError.grpcStatus(grpcStatus, msg?.removingPercentEncoding ?? msg)
        }
        guard !data.isEmpty else { throw BiliListenerPlaylistError.invalidResponse }
        return try BiliListenerPlaylistCodec.decodeResponse(try BiliListenerPlaylistCodec.unframe(data))
    }
    func fetchVideoPlayerSupplementalInfo(aid: Int?, cid: Int, bvid: String?) async throws -> VideoPlayerSupplementalInfo {
        var query = ["cid": String(cid)]
        if let aid, aid > 0 { query["aid"] = String(aid) }
        if let bvid, !bvid.isEmpty { query["bvid"] = bvid }
        guard query["aid"] != nil || query["bvid"] != nil else { throw BiliAPIError.missingPayload }
        let signed = try await signedWBIQuery(query)
        let context = await interactionRequestContext()
        let response: BiliResponse<VideoPlayerSubtitlePayload> = try await get(
            base: baseURL, path: "/x/player/wbi/v2", query: signed, cookieHeader: context.cookieHeader)
        return VideoPlayerSupplementalInfo(
            subtitles: response.payload?.subtitle?.subtitles ?? [], dmMask: response.payload?.dmMask,
            viewPoints: response.payload?.viewPoints ?? [])
    }
    func fetchVideoSubtitleTracks(aid: Int, cid: Int, bvid: String?) async throws -> [VideoSubtitleTrack] {
        try await fetchVideoPlayerSupplementalInfo(aid: aid, cid: cid, bvid: bvid).subtitles
    }
    func fetchVideoSubtitleCues(subtitleURL: String) async throws -> [VideoSubtitleCue] {
        guard let requestURL = URL(string: Self.normalizedSubtitleURL(subtitleURL)) else {
            throw BiliAPIError.missingPayload
        }
        var request = URLRequest(url: requestURL)
        let context = await interactionRequestContext()
        for (field, value) in BiliURLSessionFactory.apiHeaders(
            referer: "https://www.bilibili.com/", userAgent: nil, cookieHeader: context.cookieHeader) {
            request.setValue(value, forHTTPHeaderField: field)
        }
        let (data, _) = try await data(
            for: request, priority: URLSessionTask.lowPriority, retryPolicy: .idempotentMutation)
        guard !data.isEmpty else { throw BiliAPIError.emptyData }
        return try JSONDecoder.bili.decode(VideoSubtitleCueList.self, from: data).body ?? []
    }
    static func normalizedSubtitleURL(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("//") { return "https:" + trimmed }
        if trimmed.hasPrefix("http://") { return "https://" + trimmed.dropFirst("http://".count) }
        return trimmed.hasPrefix("https://") ? trimmed : "https://" + trimmed
    }
    // MARK: - PGC Playback
    nonisolated func fetchPgcSeasonInfo(seasonID: Int?, epID: Int? = nil,
        priority: Float = URLSessionTask.defaultPriority) async throws -> PgcSeasonInfo {
        var candidates = [(query: [String: String], referer: String)]()
        if let epID, epID > 0 {
            candidates.append((["ep_id": String(epID)], "https://www.bilibili.com/bangumi/play/ep\(epID)"))
        }
        if let seasonID, seasonID > 0 {
            candidates.append((["season_id": String(seasonID)], "https://www.bilibili.com/bangumi/play/ss\(seasonID)"))
        }
        guard !candidates.isEmpty else { throw BiliAPIError.missingPayload }
        var lastError: Error?
        for candidate in candidates {
            do {
                return try await getPayload(path: "/pgc/view/web/season", query: candidate.query,
                    referer: candidate.referer, responseCachePolicy: .detail, priority: priority)
            } catch is CancellationError { throw CancellationError() } catch { lastError = error }
        }
        throw lastError ?? BiliAPIError.missingPayload
    }
    nonisolated func fetchPgcPlayURL(bvid: String, cid: Int, seasonID: Int?, epID: Int?, qn: Int = 112,
        preferredQuality: Int? = nil) async throws -> PlayURLData {
        let context = await playbackAPIRequestContext()
        let requestedQuality = preferredQuality ?? context.effectivePreferredVideoQuality ?? qn
        let streamSource = context.playbackStreamSourcePreference
        var keys = try await fetchWBIKeys(priority: URLSessionTask.highPriority)
        let referer =
            epID.map { "https://www.bilibili.com/bangumi/play/ep\($0)" }
            ?? seasonID.map { "https://www.bilibili.com/bangumi/play/ss\($0)" }
            ?? "https://www.bilibili.com/bangumi/play/"
        var lastError: Error?
        var bestFallbackData: PlayURLData?
        for signingAttempt in 0..<2 {
            if signingAttempt > 0 {
                guard bestFallbackData == nil, let priorError = lastError, Self.isRiskControlSigningError(priorError)
                else { break }
                keys = try await refreshPlaybackSigningKeys()
                lastError = nil
            }
            for codecPreference in PlayURLCodecPreference.extendedPlaybackOrder(requestedQuality: requestedQuality) {
                do {
                    var query = ["cid": String(cid), "qn": String(requestedQuality), "fnval": "4048", "fnver": "0",
                        "fourk": "1", "platform": streamSource.playURLPlatform, "high_quality": "1", "otype": "json",
                        "try_look": "1", "gaia_source": "pre-load", "isGaiaAvoided": "true", "web_location": "1315873"]
                    if bvid.hasPrefix("BV") { query["bvid"] = bvid }
                    if let seasonID { query["season_id"] = String(seasonID) }
                    if let epID { query["ep_id"] = String(epID) }
                    if let videoCodecid = codecPreference.videoCodecid(requestedQuality: requestedQuality) {
                        query["video_codecid"] = videoCodecid
                    }
                    let signedQuery = WBISigner.sign(query, keys: keys)
                    let requestUserAgent = userAgent(for: streamSource)
                    let response: BiliResponse<PgcPlayURLResult>
                    if let bestFallbackData,
                        PlayableFallbackDeadlineExperiment.allowsEarlyReturn(
                            isEnabled: PlayableFallbackDeadlineExperiment.stored(), hasPlayableFallback: true)
                    {
                        if let boundedResponse = try await PendingTaskDeadline.value(
                            within: PlayableFallbackDeadlineExperiment.fullFallbackGraceNanoseconds,
                            operation: { () async throws -> BiliResponse<PgcPlayURLResult> in
                                try await self.get(
                                    base: self.baseURL, path: "/pgc/player/web/v2/playurl", query: signedQuery,
                                    referer: referer, userAgent: requestUserAgent, cookieHeader: context.cookieHeader,
                                    cachePolicy: .reloadIgnoringLocalCacheData, priority: URLSessionTask.highPriority)
                            })
                        {
                            response = boundedResponse
                        } else {
                            return await applyingConfiguredHistoryAccount(
                                to: bestFallbackData, playbackUserMID: context.currentUserMID)
                        }
                    } else {
                        response = try await get(
                            base: baseURL, path: "/pgc/player/web/v2/playurl", query: signedQuery,
                            referer: referer, userAgent: requestUserAgent, cookieHeader: context.cookieHeader,
                            cachePolicy: .reloadIgnoringLocalCacheData, priority: URLSessionTask.highPriority)
                    }
                    try response.checkCode()
                    guard let data = response.payload?.videoInfo else { throw BiliAPIError.missingPayload }
                    if let code = data.code, code != 0 { throw BiliAPIError.api(code: code, message: data.message) }
                    if data.playVariants.isEmpty {
                        if data.hasAnyPlayURLPayload {
                            throw BiliAPIError.unsupportedHardwarePlayback(
                                "番剧播放接口已返回地址，但没有可用的 HEVC/AAC 硬解组合（\(data.rawPlayURLSummary)）")
                        }
                        throw BiliAPIError.emptyPlayURL
                    }
                    let requestedData = try requireRequestedQualityIfNeeded(data, requestedQuality: requestedQuality)
                    guard codecPreference.accepts(requestedData) else { throw BiliAPIError.emptyPlayURL }
                    if Self.shouldContinueCodecFallback(for: requestedData, requestedQuality: requestedQuality,
                        requestedCodecFamily: codecPreference.selectionCodecFamily,
                        allowsUnavailableQualityFallback: codecPreference.allowsUnavailableQualityFallback) {
                        bestFallbackData = preferredStartupCandidate(
                            bestFallbackData, requestedData, requestedQuality: requestedQuality)
                        continue
                    }
                    return await applyingConfiguredHistoryAccount(
                        to: requestedData, playbackUserMID: context.currentUserMID)
                } catch {
                    guard !Task.isCancelled else { throw error }
                    lastError = error
                    guard shouldTryAlternatePlayURLCodec(after: error) else { break }
                }
            }
            if bestFallbackData != nil { break }
        }
        if let bestFallbackData {
            return await applyingConfiguredHistoryAccount(to: bestFallbackData, playbackUserMID: context.currentUserMID)
        }
        throw lastError ?? BiliAPIError.emptyPlayURL
    }
    // MARK: - Playback History
    func applyingConfiguredHistoryAccount(to data: PlayURLData, playbackUserMID: Int?) async -> PlayURLData {
        let historySnapshot = await requestSnapshot(purpose: .historyRead)
        return historySnapshot.currentUserMID == playbackUserMID ? data : data.removingHistoryMetadata()
    }
    func reportVideoHistory(
        aid: Int?, cid: Int?, progress: TimeInterval, duration: TimeInterval?, bvid: String? = nil,
        pgcSeasonID: Int? = nil, pgcEpisodeID: Int? = nil
    ) async throws {
        let context = await playbackHistoryRequestContext()
        guard context.isAccountPurposeEnabled else { return }
        let resolvedPGCEpisodeID = (pgcEpisodeID ?? 0) > 0 ? pgcEpisodeID : nil
        let resolvedPGCSeasonID = (pgcSeasonID ?? 0) > 0 ? pgcSeasonID : nil
        let isPGC = resolvedPGCEpisodeID != nil || resolvedPGCSeasonID != nil
        var webError: Error?
        if let csrf = context.csrfToken, !csrf.isEmpty, context.isLoggedIn {
            do {
                try await reportVideoHeartbeatWithWeb(
                    aid: aid, bvid: bvid, cid: cid, progress: progress, csrf: csrf,
                    cookieHeader: context.cookieHeader, pgcSeasonID: resolvedPGCSeasonID,
                    pgcEpisodeID: resolvedPGCEpisodeID)
                return
            } catch is CancellationError { throw CancellationError() } catch {
                webError = error
                Self.historyLogger.error(
                    "historyReport webFailed fallback=history aid=\(aid ?? 0, privacy: .public) error=\(error.localizedDescription, privacy: .public)"
                )
                if let aid, aid > 0 {
                    do {
                        var body = ["aid": String(aid), "progress": String(max(0, Int(progress))),
                            "type": isPGC ? "4" : "3", "csrf": csrf, "gaia_source": "web_normal", "ga": "1"]
                        if let cid, cid > 0 { body["cid"] = String(cid) }
                        if let duration, duration > 0 { body["duration"] = String(Int(duration)) }
                        if let epID = resolvedPGCEpisodeID { body["epid"] = String(epID) }
                        if let sid = resolvedPGCSeasonID { body["sid"] = String(sid) }
                        try await postFormOK(path: "/x/v2/history/report", body: body, userAgent: Self.webUserAgent,
                            cookieHeader: context.cookieHeader)
                        return
                    } catch is CancellationError { throw CancellationError() } catch { webError = error }
                }
            }
        }
        if let aid, aid > 0, let accessKey = context.appAccessKey, !accessKey.isEmpty {
            do {
                let profile = BiliAppSigner.Profile.androidLogin
                let headerContext = Self.piliPodStyleAppRecommendHeaders(
                    cookieHeader: context.cookieHeader, profile: profile)
                var fields = ["access_key": accessKey, "aid": String(aid), "progress": String(max(0, Int(progress))),
                    "type": isPGC ? "4" : "3", "gaia_source": "app_normal"]
                if let cid, cid > 0 { fields["cid"] = String(cid) }
                if let duration, duration > 0 { fields["duration"] = String(Int(duration)) }
                if let epID = resolvedPGCEpisodeID { fields["epid"] = String(epID) }
                if let sid = resolvedPGCSeasonID { fields["sid"] = String(sid) }
                let response: BiliResponse<EmptyBiliPayload> = try await postSignedAPIForm(
                    path: "/x/v2/history/report", fields: fields, profile: profile, cookieHeader: context.cookieHeader,
                    additionalHeaders: headerContext.headers)
                try response.checkCode()
                return
            } catch is CancellationError { throw CancellationError() } catch {
                Self.historyLogger.error(
                    "historyReport appFailed aid=\(aid, privacy: .public) error=\(error.localizedDescription, privacy: .public)"
                )
                throw error
            }
        }
        throw webError ?? BiliAPIError.missingSESSDATA
    }
    private func reportVideoHeartbeatWithWeb(aid: Int?, bvid: String?, cid: Int?, progress: TimeInterval, csrf: String,
        cookieHeader: String, pgcSeasonID: Int? = nil, pgcEpisodeID: Int? = nil) async throws {
        let normalizedBVID = bvid?.trimmedNil
        let isSyntheticPGCID = normalizedBVID.map { $0.hasPrefix("ep") || $0.hasPrefix("ss") } ?? false
        let isPGC = pgcEpisodeID != nil || pgcSeasonID != nil
        var body = ["played_time": String(max(0, Int(progress))), "type": isPGC ? "4" : "3", "csrf": csrf]
        if let epID = pgcEpisodeID { body["epid"] = String(epID) }
        if let sid = pgcSeasonID { body["sid"] = String(sid) }
        let referer: String
        if isPGC {
            if let aid, aid > 0 { body["aid"] = String(aid) }
            if let normalizedBVID, !isSyntheticPGCID { body["bvid"] = normalizedBVID }
            referer = pgcEpisodeID.map { "https://www.bilibili.com/bangumi/play/ep\($0)" }
                ?? pgcSeasonID.map { "https://www.bilibili.com/bangumi/play/ss\($0)" }
                ?? "https://www.bilibili.com/bangumi/play/"
        } else if let normalizedBVID {
            body["bvid"] = normalizedBVID
            referer = "https://www.bilibili.com/video/\(normalizedBVID)"
        } else if let aid, aid > 0 {
            body["aid"] = String(aid)
            referer = "https://www.bilibili.com/video/av\(aid)"
        } else { throw BiliAPIError.missingPayload }
        if let cid, cid > 0 { body["cid"] = String(cid) }
        try await postFormOK(path: "/x/click-interface/web/heartbeat", body: body, referer: referer,
            userAgent: Self.webUserAgent, cookieHeader: cookieHeader)
    }
    // MARK: - Quality Selection & Codec Support
    nonisolated static func canUseUnavailablePreferredStartupFallback(
        _ data: PlayURLData, requestedQuality: Int, isAuthoritativeSource: Bool) -> Bool {
        guard isAuthoritativeSource, data.hasPlayableStreamPayload,
            !data.shouldRefetchForPreferredQuality(requestedQuality)
        else { return false }
        if data.hasExplicitlyUnavailableQuality(requestedQuality) {
            guard
                let fallbackQuality = BiliVideoQuality.supportedQualities.first(where: {
                    $0 < requestedQuality && data.advertisedQualities.contains($0)
                })
            else { return false }
            return data.hasPlayableMediaQuality(fallbackQuality)
        }
        guard let fallbackQuality = nextLowerVideoQuality(after: requestedQuality) else { return true }
        return data.hasPlayableMediaQuality(fallbackQuality)
    }
    nonisolated static func canUsePiliPlusCompatibilityResponse(_ data: PlayURLData, requestedQuality: Int) -> Bool {
        data.hasPlayableMediaQuality(requestedQuality) || canUseUnavailablePreferredStartupFallback(
                data, requestedQuality: requestedQuality, isAuthoritativeSource: true)
    }
    nonisolated func userAgent(for streamSource: PlaybackStreamSourcePreference) -> String {
        streamSource == .web ? Self.webUserAgent : Self.mobileUserAgent
    }
    nonisolated func preferredStartupCandidate(_ lhs: PlayURLData?, _ rhs: PlayURLData, requestedQuality: Int)
        -> PlayURLData? {
        guard let rhsQuality = Self.startupCandidateQuality(in: rhs, requestedQuality: requestedQuality) else {
            return lhs
        }
        guard let lhs, let lhsQuality = Self.startupCandidateQuality(in: lhs, requestedQuality: requestedQuality) else {
            return rhs
        }
        return rhsQuality > lhsQuality ? rhs : lhs
    }
    nonisolated func requireRequestedQualityIfNeeded(_ data: PlayURLData, requestedQuality: Int) throws -> PlayURLData {
        guard Self.requiresAutomaticCodecNegotiation(requestedQuality: requestedQuality),
            !data.hasMediaPayloadQuality(requestedQuality)
        else { return data }
        throw BiliAPIError.emptyPlayURL
    }
    nonisolated func shouldTryAlternatePlayURLCodec(after error: Error) -> Bool {
        guard let biliError = error as? BiliAPIError else { return false }
        switch biliError {
        case .emptyPlayURL, .unsupportedHardwarePlayback: return true
        default: return false
        }
    }
    nonisolated static func hasPlayableDASHMedia(in data: PlayURLData, quality: Int, codecFamily: VideoCodecFamily)
        -> Bool {
        guard data.dash?.bestAudioStream?.playURL(cdnPreference: .automatic) != nil else { return false }
        return (data.dash?.video ?? []).contains { stream in
            guard stream.id == quality, stream.videoCodecFamily == codecFamily,
                stream.isHardwareDecodingCompatibleVideo, stream.playURL(cdnPreference: .automatic) != nil
            else { return false }
            guard [116, 74].contains(quality) else { return true }
            return DASHStream.numericFrameRate(from: stream.frameRate).map { $0 >= 50 } ?? false
        }
    }
    nonisolated func shouldAcceptPlayURLData(_ data: PlayURLData, requestedQuality: Int) -> Bool {
        data.hasPlayableMediaQuality(requestedQuality)
    }
    nonisolated func preferredPlayURLCandidate(_ lhs: PlayURLData?, _ rhs: PlayURLData, requestedQuality: Int)
        -> PlayURLData {
        guard let lhs else { return rhs }
        let lhsMatches = shouldAcceptPlayURLData(lhs, requestedQuality: requestedQuality)
        let rhsMatches = shouldAcceptPlayURLData(rhs, requestedQuality: requestedQuality)
        if lhsMatches != rhsMatches { return rhsMatches ? rhs : lhs }
        guard let rhsQuality = Self.startupCandidateQuality(in: rhs, requestedQuality: requestedQuality) else {
            return lhs
        }
        guard let lhsQuality = Self.startupCandidateQuality(in: lhs, requestedQuality: requestedQuality) else {
            return rhs
        }
        return rhsQuality > lhsQuality ? rhs : lhs
    }
    func logPreferredQualityMiss(stage: String, bvid: String, cid: Int, requestedQuality: Int, data: PlayURLData) {
        let qualities = data.playVariants.filter(\.isPlayable).map {
            "\($0.quality)\($0.audioURL == nil ? "p" : "d")"
        }.joined(separator: ",")
        PlayerMetricsLog.logger.info(
            "preferredQualityMiss stage=\(stage, privacy: .public) bvid=\(bvid, privacy: .public) cid=\(cid, privacy: .public) requested=\(requestedQuality, privacy: .public) available=\(qualities.isEmpty ? "-" : qualities, privacy: .public)"
        )
    }
    nonisolated static func requiresAutomaticCodecNegotiation(requestedQuality: Int) -> Bool {
        [125, 126, 129].contains(requestedQuality)
    }
    nonisolated static func shouldContinueCodecFallback(
        for data: PlayURLData, requestedQuality: Int, requestedCodecFamily: VideoCodecFamily? = nil,
        allowsUnavailableQualityFallback: Bool = false) -> Bool {
        if data.hasPlayableMediaQuality(requestedQuality) {
            guard let requestedCodecFamily else { return false }
            return !hasPlayableDASHMedia(in: data, quality: requestedQuality, codecFamily: requestedCodecFamily)
        }
        guard allowsUnavailableQualityFallback, let requestedCodecFamily,
            data.hasExplicitlyUnavailableQuality(requestedQuality),
            let fallbackQuality = BiliVideoQuality.supportedQualities.first(where: {
                $0 < requestedQuality && data.advertisedQualities.contains($0)
            })
        else { return true }
        return !hasPlayableDASHMedia(in: data, quality: fallbackQuality, codecFamily: requestedCodecFamily)
    }
    nonisolated static func startupCandidateQuality(in data: PlayURLData, requestedQuality: Int) -> Int? {
        data.playVariants.filter { variant in
            variant.isPlayable && variant.quality <= requestedQuality
                && (variant.quality < requestedQuality || variant.satisfiesPreferredQuality(requestedQuality))
        }.map(\.quality).max()
    }
    nonisolated static func nextLowerVideoQuality(after quality: Int) -> Int? {
        BiliVideoQuality.supportedQualities.first { $0 < quality }
    }
    // MARK: - PlayURL Cache & Codec Fallbacks
    nonisolated func logPlayURLStage(_ stage: String, bvid: String, cid: Int, start: CFTimeInterval,
        data: PlayURLData? = nil, error: Error? = nil) {
        let elapsed = PlayerMetricsLog.elapsedMilliseconds(since: start)
        if let error {
            PlayerMetricsLog.logger.error(
                "playURLStage stage=\(stage, privacy: .public) bvid=\(bvid, privacy: .public) cid=\(cid, privacy: .public) elapsedMs=\(elapsed, format: .fixed(precision: 1), privacy: .public) error=\(error.localizedDescription, privacy: .public)"
            )
            return
        }
        let variants = data?.playVariants ?? []
        let playableVariants = variants.filter(\.isPlayable)
        let qualities = playableVariants.map { "\($0.quality)\($0.audioURL == nil ? "p" : "d")" }.joined(separator: ",")
        PlayerMetricsLog.logger.info(
            "playURLStage stage=\(stage, privacy: .public) bvid=\(bvid, privacy: .public) cid=\(cid, privacy: .public) elapsedMs=\(elapsed, format: .fixed(precision: 1), privacy: .public) variants=\(variants.count, privacy: .public) playable=\(playableVariants.count, privacy: .public) highest=\(data?.highestPlayableQuality ?? 0, privacy: .public) durl=\((data?.durl?.isEmpty == false), privacy: .public) dash=\((data?.dash?.video?.isEmpty == false), privacy: .public) qualities=\(qualities.isEmpty ? "-" : qualities, privacy: .public) raw=\(data?.rawPlayURLSummary ?? "-", privacy: .public)"
        )
    }
    func clearCachedPlayURLFailures(bvid: String) async { await state.clearPlayURLFailuresAndTasks(containing: bvid) }
    func clearPlaybackPerformanceTestState(bvid: String) async {
        await state.clearPlayURLFailuresAndTasks(containing: bvid)
        await state.clearVideoDetailTasks(containing: bvid)
    }
    func cachedPlayablePlayURLFallback(bvid: String, cid: Int) async -> PlayURLData? {
        let context = await playbackAPIRequestContext()
        let scope = PlayURLCacheLoginScope(isLoggedIn: context.isLoggedIn, userMID: context.currentUserMID,
            guestModeEnabled: context.guestModeEnabled, credentialVersion: context.playbackCredentialVersion)
        guard let data = await playURLCache.playableFallback(bvid: bvid, cid: cid, platform: nil, scope: scope) else {
            return nil
        }
        return await applyingConfiguredHistoryAccount(to: data, playbackUserMID: context.currentUserMID)
    }
    func cachedPlayURL(for key: PlayURLCacheKey, scope: PlayURLCacheLoginScope, requiredQuality: Int) async
        -> PlayURLData?
    { await playURLCache.value(for: key, scope: scope, requiredQuality: requiredQuality) }
    func fetchPlayURLWithPendingRequest(cacheKey: PlayURLCacheKey, scope: PlayURLCacheLoginScope, bvid: String,
        cid: Int, requestedQuality: Int, source: String, cachePlatform: String, isStartup: Bool,
        operation: @escaping () async throws -> PlayURLData) async throws -> PlayURLData {
        let coordinatorStart = CACurrentMediaTime()
        let pendingKey = PendingPlayURLRequestKey(cacheKey: cacheKey, scope: scope)
        if let existingRequest = await state.pendingPlayURLRequest(for: pendingKey) {
            PlayerMetricsLog.logger.info(
                "playURLRequestJoined source=\(source, privacy: .public) bvid=\(bvid, privacy: .public) cid=\(cid, privacy: .public) qn=\(requestedQuality, privacy: .public)"
            )
            return try await awaitPendingPlayURLRequest(existingRequest.task, role: "joined", source: source,
                bvid: bvid, cid: cid, requestID: existingRequest.id, requestedQuality: requestedQuality,
                isStartup: isStartup, coordinatorStart: coordinatorStart)
        }
        let requestID = UUID()
        let startGate = PendingPlayURLRequestStartGate()
        let task = Task<PlayURLData, Error>(priority: .userInitiated) {
            await startGate.wait()
            do {
                try Task.checkCancellation()
                let data = try await operation()
                let storageKey: PlayURLCacheKey
                if data.hasPlayableMediaQuality(requestedQuality) {
                    storageKey = cacheKey
                } else if let actualQuality = Self.startupCandidateQuality(
                    in: data, requestedQuality: requestedQuality), actualQuality < requestedQuality {
                    if isStartup, PiliPlusStylePlayURLSelectionExperiment.stored(),
                        (data.verifiedUnavailableAboveQuality.map { requestedQuality > $0 } == true
                            || Self.canUseUnavailablePreferredStartupFallback(
                                data, requestedQuality: requestedQuality, isAuthoritativeSource: true)) {
                        storageKey = cacheKey
                    } else {
                        storageKey = PlayURLCacheKey(
                            bvid: bvid, cid: cid, requestedQuality: actualQuality,
                            audioLanguage: cacheKey.audioLanguage, fnval: cacheKey.fnval, fnver: cacheKey.fnver,
                            platform: Self.playURLCachePlatform(
                                cachePlatform, requestedQuality: actualQuality, isStartup: isStartup))
                    }
                } else { storageKey = cacheKey }
                await self.playURLCache.store(data, for: storageKey, scope: scope)
                await self.state.clearPendingPlayURLRequest(for: pendingKey, id: requestID)
                return data
            } catch {
                await self.state.clearPendingPlayURLRequest(for: pendingKey, id: requestID)
                throw error
            }
        }
        let request = PendingPlayURLRequest(id: requestID, task: task)
        if let existingRequest = await state.insertPendingPlayURLRequestIfAbsent(request, for: pendingKey) {
            task.cancel()
            await startGate.open()
            PlayerMetricsLog.logger.info(
                "playURLRequestJoinedAfterRace source=\(source, privacy: .public) bvid=\(bvid, privacy: .public) cid=\(cid, privacy: .public) qn=\(requestedQuality, privacy: .public)"
            )
            return try await awaitPendingPlayURLRequest(existingRequest.task, role: "raceJoined", source: source,
                bvid: bvid, cid: cid, requestID: existingRequest.id, requestedQuality: requestedQuality,
                isStartup: isStartup, coordinatorStart: coordinatorStart)
        }
        await startGate.open()
        return try await awaitPendingPlayURLRequest(
            task, role: "owner", source: source, bvid: bvid, cid: cid, requestID: requestID,
            requestedQuality: requestedQuality, isStartup: isStartup, coordinatorStart: coordinatorStart)
    }
    private func awaitPendingPlayURLRequest(_ task: Task<PlayURLData, Error>, role: String, source: String,
        bvid: String, cid: Int, requestID: UUID, requestedQuality: Int, isStartup: Bool,
        coordinatorStart: CFTimeInterval) async throws -> PlayURLData {
        let lookupMilliseconds = Int(PlayerMetricsLog.elapsedMilliseconds(since: coordinatorStart).rounded())
        let waitStart = CACurrentMediaTime()
        func recordResult(_ result: String) {
            guard isStartup else { return }
            let waitMs = Int(PlayerMetricsLog.elapsedMilliseconds(since: waitStart).rounded())
            let totalMs = Int(PlayerMetricsLog.elapsedMilliseconds(since: coordinatorStart).rounded())
            let message =
                "playURLPending source=\(source) role=\(role) request=\(requestID.uuidString.prefix(8)) cid=\(cid) result=\(result) q=\(requestedQuality) lookup=\(lookupMilliseconds)ms wait=\(waitMs)ms total=\(totalMs)ms"
            Task(priority: .utility) { [self] in await recordStartupSchedulerMessage(message, bvid: bvid) }
        }
        do {
            let data = try await Self.awaitSharedTask(task)
            recordResult("success")
            return data
        } catch {
            recordResult(
                error is CancellationError || (error as? URLError)?.code == .cancelled ? "cancelled" : "failure")
            throw error
        }
    }
    nonisolated static func playURLCachePlatform(_ basePlatform: String, requestedQuality: Int?,
        isStartup: Bool = false) -> String {
        let base = isStartup ? "startup-\(basePlatform)" : basePlatform
        let strategy = isStartup && PiliPlusStylePlayURLSelectionExperiment.stored()
            ? PiliPlusStylePlayURLSelectionExperiment.currentStrategyKey : "strictTargetQualityV1"
        return "\(base)-\(strategy)-\(playURLCodecCachePolicyToken(requestedQuality: requestedQuality))"
    }
    nonisolated static func playURLCodecCachePolicyToken(requestedQuality: Int?) -> String {
        let preference = VideoCodecPreference.stored()
        let policy =
            requestedQuality.map({ Self.requiresAutomaticCodecNegotiation(requestedQuality: $0) }) == true
            ? "hdrAutoStrictV2" : (preference.codecOrder.first == .av1 && PlaybackCodecPolicy.canDecodeAV1
                ? "av1FirstHardwareV1" : "hevcFirstV2")
        return "codec-\(preference.rawValue)-\(policy)"
    }
    func runCachedPlayURLStage(_ stage: String, bvid: String, cid: Int, qn: Int, cookieMode: String,
        credentialVersion: Int, start: CFTimeInterval, operation: @escaping () async throws -> PlayURLData
    ) async throws -> PlayURLData {
        let cacheKey = Self.playURLFailureCacheKey(
            stage: stage, bvid: bvid, cid: cid, qn: qn, cookieMode: cookieMode, credentialVersion: credentialVersion)
        if let cachedFailure = await state.cachedPlayURLFailure(for: cacheKey) {
            logPlayURLStage("\(stage)CachedFailure", bvid: bvid, cid: cid, start: start, error: cachedFailure)
            throw cachedFailure
        }
        if let existingTask = await state.playURLStageTask(for: cacheKey) {
            logPlayURLStage("\(stage)Joined", bvid: bvid, cid: cid, start: start)
            return try await Self.awaitSharedTask(existingTask.task)
        }
        let requestID = UUID()
        let startGate = PendingPlayURLRequestStartGate()
        let task = Task<PlayURLData, Error>(priority: .userInitiated) {
            await startGate.wait()
            try Task.checkCancellation()
            return try await operation()
        }
        let request = PendingPlayURLStageRequest(id: requestID, task: task)
        if let existingTask = await state.insertPlayURLStageTaskIfAbsent(request, for: cacheKey) {
            task.cancel()
            await startGate.open()
            logPlayURLStage("\(stage)JoinedAfterRace", bvid: bvid, cid: cid, start: start)
            return try await Self.awaitSharedTask(existingTask.task)
        }
        await startGate.open()
        Task(priority: .utility) { [self] in
            do {
                _ = try await task.value
                await state.clearPlayURLStageTask(for: cacheKey, id: requestID)
            } catch {
                await state.clearPlayURLStageTask(for: cacheKey, id: requestID)
                logPlayURLStage(stage, bvid: bvid, cid: cid, start: start, error: error)
                await state.storePlayURLFailure(error, for: cacheKey)
            }
        }
        return try await Self.awaitSharedTask(task)
    }
    nonisolated static func playURLFailureCacheKey(
        stage: String, bvid: String, cid: Int, qn: Int, cookieMode: String, credentialVersion: Int
    ) -> String { "\(stage)|\(bvid)|\(cid)|\(qn)|\(cookieMode)|credential=\(credentialVersion)" }
    nonisolated static func cacheablePlayURLFailure(_ error: Error) -> BiliAPIError? {
        guard !(error is CancellationError), let biliError = error as? BiliAPIError,
            case .api(let code, _) = biliError, code == -351
        else { return nil }
        return biliError
    }
    nonisolated static func playURLFailureTTL(for error: BiliAPIError) -> CFTimeInterval {
        switch error {
        case .api(let code, _) where code == -351: 45
        case .emptyPlayURL: 10
        default: 6
        }
    }
    nonisolated func requirePlayURLData(_ response: BiliResponse<PlayURLData>, requirePlayablePayload: Bool = false)
        throws -> PlayURLData {
        let data = try response.unwrap()
        if let code = data.code, code != 0 { throw BiliAPIError.api(code: code, message: data.message) }
        if requirePlayablePayload, data.playVariants.isEmpty {
            if data.hasAnyPlayURLPayload {
                throw BiliAPIError.unsupportedHardwarePlayback(
                    "播放接口已返回地址，但没有可用的 HEVC/AAC 硬解组合（\(data.rawPlayURLSummary)）")
            }
            throw BiliAPIError.emptyPlayURL
        }
        return data
    }
    nonisolated static func playURLQuery(bvid: String, cid: Int, qn: Int, streamSource: PlaybackStreamSourcePreference,
        codecPreference: PlayURLCodecPreference = .hevc, tryLook: Bool = true) -> [String: String] {
        let idParam = BiliVideoID.playURLIdentifierQueryItem(for: bvid)
        var query = [idParam.key: idParam.value, "cid": String(cid), "qn": String(qn), "fnval": "4048", "fnver": "0",
            "fourk": "1", "platform": streamSource.playURLPlatform, "high_quality": "1", "otype": "json",
            "gaia_source": "pre-load", "isGaiaAvoided": "true", "web_location": "1315873", "dm_img_list": "[]",
            "dm_img_str": Self.randomAlphaNumeric(length: 16), "dm_cover_img_str": Self.randomAlphaNumeric(length: 32),
            "dm_img_inter": #"{"ds":[],"wh":[0,0,0],"of":[0,0,0]}"#]
        if tryLook { query["try_look"] = "1" }
        if let videoCodecid = codecPreference.videoCodecid(requestedQuality: qn) {
            query["video_codecid"] = videoCodecid
        }
        return query
    }
    nonisolated static func piliPlusCompatibilityPlayURLQuery(
        bvid: String, cid: Int, qn: Int, streamSource: PlaybackStreamSourcePreference, tryLook: Bool
    ) -> [String: String] {
        playURLQuery(
            bvid: bvid, cid: cid, qn: qn, streamSource: streamSource, codecPreference: .automatic, tryLook: tryLook)
    }
    nonisolated static func piliPlusStylePlayURLQuery(bvid: String, cid: Int, qn: Int, tryLook: Bool) -> [String:
        String] {
        func dmParam(_ range: ClosedRange<Int>) -> String {
            let bytes = (0..<Int.random(in: range)).map { _ in UInt8.random(in: 0x26...0x7e) }
            return String(Data(bytes).base64EncodedString().dropLast(2))
        }
        let idParam = BiliVideoID.playURLIdentifierQueryItem(for: bvid)
        var query = [idParam.key: idParam.value, "cid": String(cid), "qn": String(qn), "fnval": "4048", "fourk": "1",
            "fnver": "0", "voice_balance": "0", "gaia_source": "pre-load", "isGaiaAvoided": "true",
            "web_location": "1315873", "dm_img_list": "[]", "dm_img_str": dmParam(16...64),
            "dm_cover_img_str": dmParam(32...128), "dm_img_inter": #"{"ds":[],"wh":[0,0,0],"of":[0,0,0]}"#]
        if tryLook { query["try_look"] = "1" }
        return query
    }
    nonisolated func fetchLegacyPlayURLWithCodecFallbacks(
        bvid: String, cid: Int, requestedQuality: Int, referer: String, cookieHeader: String,
        streamSource: PlaybackStreamSourcePreference, priority: Float,
        codecPreferences: [PlayURLCodecPreference]? = nil, allowsCodecFallbackAfterAnyError: Bool = false
    ) async throws -> PlayURLData {
        let ordered = codecPreferences?.isEmpty == false
            ? codecPreferences! : PlayURLCodecPreference.extendedPlaybackOrder(requestedQuality: requestedQuality)
        var lastError: Error?
        var bestFallbackData: PlayURLData?
        for codecPreference in ordered {
            do {
                let query = Self.playURLQuery(bvid: bvid, cid: cid, qn: requestedQuality, streamSource: streamSource,
                    codecPreference: codecPreference)
                let response: BiliResponse<PlayURLData> = try await get(
                    base: baseURL, path: "/x/player/playurl", query: query, referer: referer,
                    userAgent: userAgent(for: streamSource), cookieHeader: cookieHeader,
                    cachePolicy: .reloadIgnoringLocalCacheData, priority: priority)
                let requestedData = try requireRequestedQualityIfNeeded(
                    try requirePlayURLData(response, requirePlayablePayload: true), requestedQuality: requestedQuality)
                guard codecPreference.accepts(requestedData) else { throw BiliAPIError.emptyPlayURL }
                if Self.shouldContinueCodecFallback(for: requestedData, requestedQuality: requestedQuality,
                    requestedCodecFamily: codecPreference.selectionCodecFamily,
                    allowsUnavailableQualityFallback: codecPreference.allowsUnavailableQualityFallback) {
                    bestFallbackData = preferredStartupCandidate(
                        bestFallbackData, requestedData, requestedQuality: requestedQuality)
                    continue
                }
                return requestedData
            } catch {
                guard !Task.isCancelled else { throw error }
                lastError = error
                guard shouldTryAlternatePlayURLCodec(after: error) else { break }
            }
        }
        if let bestFallbackData { return bestFallbackData }
        throw lastError ?? BiliAPIError.emptyPlayURL
    }
    nonisolated func fetchWBIPlayURLWithCodecFallbacks(
        bvid: String, cid: Int, requestedQuality: Int, keys: WBIKeys, referer: String, cookieHeader: String,
        stagePrefix: String, cookieModePrefix: String, credentialVersion: Int,
        streamSource: PlaybackStreamSourcePreference, priority: Float,
        codecPreferences: [PlayURLCodecPreference]? = nil, requiresRequestedQuality: Bool = true, tryLook: Bool = true,
        allowsCodecFallbackAfterAnyError: Bool = false) async throws -> PlayURLData {
        let ordered = codecPreferences?.isEmpty == false
            ? codecPreferences! : PlayURLCodecPreference.extendedPlaybackOrder(requestedQuality: requestedQuality)
        var lastError: Error?
        var bestFallbackData: PlayURLData?
        for codecPreference in ordered {
            let stage = "\(stagePrefix)\(codecPreference.stageSuffix)"
            do {
                let data = try await runCachedPlayURLStage(
                    stage, bvid: bvid, cid: cid, qn: requestedQuality,
                    cookieMode: "\(cookieModePrefix)-\(codecPreference.rawValue)", credentialVersion: credentialVersion,
                    start: CACurrentMediaTime()
                ) { [self] in
                    let query = Self.playURLQuery(bvid: bvid, cid: cid, qn: requestedQuality,
                        streamSource: streamSource, codecPreference: codecPreference, tryLook: tryLook)
                    let response: BiliResponse<PlayURLData> = try await get(
                        base: baseURL, path: "/x/player/wbi/playurl", query: WBISigner.sign(query, keys: keys),
                        referer: referer, userAgent: userAgent(for: streamSource), cookieHeader: cookieHeader,
                        cachePolicy: .reloadIgnoringLocalCacheData, priority: priority)
                    let base = try requirePlayURLData(response, requirePlayablePayload: true)
                    let requested = requiresRequestedQuality
                        ? try requireRequestedQualityIfNeeded(base, requestedQuality: requestedQuality) : base
                    guard codecPreference.accepts(requested) else { throw BiliAPIError.emptyPlayURL }
                    return requested
                }
                if codecPreference != .hevc {
                    logPlayURLStage(stage, bvid: bvid, cid: cid, start: CACurrentMediaTime(), data: data)
                }
                if Self.shouldContinueCodecFallback(for: data, requestedQuality: requestedQuality,
                    requestedCodecFamily: codecPreference.selectionCodecFamily,
                    allowsUnavailableQualityFallback: codecPreference.allowsUnavailableQualityFallback) {
                    bestFallbackData = preferredStartupCandidate(
                        bestFallbackData, data, requestedQuality: requestedQuality)
                    continue
                }
                return data
            } catch {
                guard !Task.isCancelled else { throw error }
                lastError = error
                guard allowsCodecFallbackAfterAnyError || shouldTryAlternatePlayURLCodec(after: error) else { break }
            }
        }
        if let bestFallbackData { return bestFallbackData }
        throw lastError ?? BiliAPIError.emptyPlayURL
    }
    nonisolated static func isRiskControlSigningError(_ error: Error) -> Bool {
        guard case .api(let code, _) = error as? BiliAPIError else { return false }
        return code == -352
    }
    nonisolated func shouldRefreshWBIKeys(after error: Error) -> Bool {
        shouldTryAlternatePlayURLCodec(after: error) || Self.isRiskControlSigningError(error)
    }
    nonisolated func shouldRetryWBIAnonymously(after error: Error) -> Bool {
        guard let biliError = error as? BiliAPIError else { return false }
        switch biliError {
        case .emptyPlayURL, .unsupportedHardwarePlayback: return true
        case .api(let code, _) where code == -351: return true
        default: return false
        }
    }
    nonisolated func shouldTryExtendedPlayURLCodecFallback(after error: Error) -> Bool {
        if case .unsupportedHardwarePlayback = error as? BiliAPIError { return true }
        return false
    }
    // MARK: - Video Playback Core & App Endpoint Rescue
    func fetchPlayURL(bvid: String, cid: Int, qn: Int = 112, page: Int? = nil, preferredQuality: Int? = nil)
        async throws -> PlayURLData {
        let context = await playbackAPIRequestContext()
        let requestedQuality = preferredQuality ?? context.effectivePreferredVideoQuality ?? qn
        let key = PlayURLCacheKey(
            bvid: bvid, cid: cid, requestedQuality: requestedQuality, audioLanguage: "default", fnval: "4048",
            fnver: "0", platform: Self.playURLCachePlatform(
                context.playbackStreamSourcePreference.cachePlatform, requestedQuality: requestedQuality))
        let scope = PlayURLCacheLoginScope(isLoggedIn: context.isLoggedIn, userMID: context.currentUserMID,
            guestModeEnabled: context.guestModeEnabled, credentialVersion: context.playbackCredentialVersion)
        if let cached = await cachedPlayURL(for: key, scope: scope, requiredQuality: requestedQuality) {
            PlayerMetricsLog.logger.info(
                "playURLMemoryCacheHit bvid=\(bvid, privacy: .public) cid=\(cid, privacy: .public) qn=\(requestedQuality, privacy: .public)"
            )
            return await applyingConfiguredHistoryAccount(to: cached, playbackUserMID: context.currentUserMID)
        }
        let data = try await fetchPlayURLWithPendingRequest(
            cacheKey: key, scope: scope, bvid: bvid, cid: cid, requestedQuality: requestedQuality, source: "playURL",
            cachePlatform: context.playbackStreamSourcePreference.cachePlatform, isStartup: false
        ) { [self] in
            try await fetchPlayURLUncached(bvid: bvid, cid: cid, qn: qn, page: page, preferredQuality: preferredQuality)
        }
        return await applyingConfiguredHistoryAccount(to: data, playbackUserMID: context.currentUserMID)
    }
    func fetchPlayURLUncached(bvid: String, cid: Int, qn: Int = 112, page: Int? = nil, preferredQuality: Int? = nil)
        async throws -> PlayURLData {
        let requestStart = CACurrentMediaTime()
        let referer = "https://www.bilibili.com/video/\(bvid)"
        let snapshot = await requestSnapshot(purpose: .playback)
        let anonymousCookieHeader = snapshot.anonymousCookieHeader
        let playCookieHeader = snapshot.cookieHeader
        let requestedQuality = preferredQuality ?? snapshot.effectivePreferredVideoQuality ?? qn
        let streamSource = snapshot.playbackStreamSourcePreference
        let initialCodecPreference =
            PlayURLCodecPreference.primaryPlaybackOrder(requestedQuality: requestedQuality).first ?? .hevc
        let query = Self.playURLQuery(bvid: bvid, cid: cid, qn: requestedQuality, streamSource: streamSource,
            codecPreference: initialCodecPreference)
        var lastError: Error?
        var bestPlayableData: PlayURLData?
        logPlayURLStage("start", bvid: bvid, cid: cid, start: requestStart)
        let wbiStageStart = CACurrentMediaTime()
        do {
            let playable = try await runCachedPlayURLStage(
                "wbiPrimary", bvid: bvid, cid: cid, qn: requestedQuality,
                cookieMode: "auth-wbi-\(streamSource.cachePlatform)",
                credentialVersion: snapshot.playbackCredentialVersion, start: wbiStageStart
            ) { [self] in
                let keys = try await fetchWBIKeys(priority: URLSessionTask.highPriority)
                return try await fetchWBIPlayURLWithCodecFallbacks(
                    bvid: bvid, cid: cid, requestedQuality: requestedQuality, keys: keys, referer: referer,
                    cookieHeader: playCookieHeader, stagePrefix: "wbiPrimary",
                    cookieModePrefix: "auth-wbi-\(streamSource.cachePlatform)",
                    credentialVersion: snapshot.playbackCredentialVersion, streamSource: streamSource,
                    priority: URLSessionTask.highPriority)
            }
            logPlayURLStage("wbiPrimary", bvid: bvid, cid: cid, start: wbiStageStart, data: playable)
            if shouldAcceptPlayURLData(playable, requestedQuality: requestedQuality) {
                logPlayURLStage("completeWBIPrimary", bvid: bvid, cid: cid, start: requestStart, data: playable)
                return playable
            }
            logPreferredQualityMiss(
                stage: "wbiPrimary", bvid: bvid, cid: cid, requestedQuality: requestedQuality, data: playable)
            bestPlayableData = playable
        } catch {
            if Self.isRiskControlSigningError(error), let refreshedKeys = try? await refreshPlaybackSigningKeys() {
                let refreshStageStart = CACurrentMediaTime()
                do {
                    let playable = try await runCachedPlayURLStage(
                        "wbiPrimaryRefreshed", bvid: bvid, cid: cid, qn: requestedQuality,
                        cookieMode: "auth-wbi-refreshed-\(streamSource.cachePlatform)",
                        credentialVersion: snapshot.playbackCredentialVersion, start: refreshStageStart
                    ) { [self] in
                        try await fetchWBIPlayURLWithCodecFallbacks(
                            bvid: bvid, cid: cid, requestedQuality: requestedQuality, keys: refreshedKeys,
                            referer: referer, cookieHeader: playCookieHeader, stagePrefix: "wbiPrimaryRefreshed",
                            cookieModePrefix: "auth-wbi-refreshed-\(streamSource.cachePlatform)",
                            credentialVersion: snapshot.playbackCredentialVersion, streamSource: streamSource,
                            priority: URLSessionTask.highPriority)
                    }
                    logPlayURLStage("wbiPrimaryRefreshed", bvid: bvid, cid: cid, start: refreshStageStart, data: playable)
                    if shouldAcceptPlayURLData(playable, requestedQuality: requestedQuality) {
                        logPlayURLStage(
                            "completeWBIPrimaryRefreshed", bvid: bvid, cid: cid, start: requestStart, data: playable)
                        return playable
                    }
                    logPreferredQualityMiss(
                        stage: "wbiPrimaryRefreshed", bvid: bvid, cid: cid, requestedQuality: requestedQuality,
                        data: playable)
                    bestPlayableData = preferredPlayURLCandidate(
                        bestPlayableData, playable, requestedQuality: requestedQuality)
                } catch { lastError = error }
            } else {
                lastError = error
            }
        }
        if streamSource != .web {
            let webQualityProbeStart = CACurrentMediaTime()
            let webMode = "auth-wbi-webQualityProbe-\(PlaybackStreamSourcePreference.web.cachePlatform)"
            do {
                let playable = try await runCachedPlayURLStage(
                    "wbiWebQualityProbe", bvid: bvid, cid: cid, qn: requestedQuality, cookieMode: webMode,
                    credentialVersion: snapshot.playbackCredentialVersion, start: webQualityProbeStart
                ) { [self] in
                    let keys = try await fetchWBIKeys(priority: URLSessionTask.highPriority)
                    return try await fetchWBIPlayURLWithCodecFallbacks(
                        bvid: bvid, cid: cid, requestedQuality: requestedQuality, keys: keys, referer: referer,
                        cookieHeader: playCookieHeader, stagePrefix: "wbiWebQualityProbe", cookieModePrefix: webMode,
                        credentialVersion: snapshot.playbackCredentialVersion, streamSource: .web,
                        priority: URLSessionTask.highPriority)
                }
                logPlayURLStage("wbiWebQualityProbe", bvid: bvid, cid: cid, start: webQualityProbeStart, data: playable)
                if shouldAcceptPlayURLData(playable, requestedQuality: requestedQuality) {
                    logPlayURLStage(
                        "completeWBIWebQualityProbe", bvid: bvid, cid: cid, start: requestStart, data: playable)
                    return playable
                }
                logPreferredQualityMiss(stage: "wbiWebQualityProbe", bvid: bvid, cid: cid,
                    requestedQuality: requestedQuality, data: playable)
                bestPlayableData = preferredPlayURLCandidate(
                    bestPlayableData, playable, requestedQuality: requestedQuality)
            } catch { lastError = error }
        }
        let legacyStageStart = CACurrentMediaTime()
        do {
            let playable = try await runCachedPlayURLStage(
                "legacyPrimary", bvid: bvid, cid: cid, qn: requestedQuality,
                cookieMode: "auth-legacy-\(streamSource.cachePlatform)",
                credentialVersion: snapshot.playbackCredentialVersion, start: legacyStageStart
            ) { [self] in
                try await fetchLegacyPlayURLWithCodecFallbacks(
                    bvid: bvid, cid: cid, requestedQuality: requestedQuality, referer: referer,
                    cookieHeader: playCookieHeader, streamSource: streamSource, priority: URLSessionTask.highPriority)
            }
            logPlayURLStage("legacyPrimary", bvid: bvid, cid: cid, start: legacyStageStart, data: playable)
            if shouldAcceptPlayURLData(playable, requestedQuality: requestedQuality) {
                logPlayURLStage("completeLegacyPrimary", bvid: bvid, cid: cid, start: requestStart, data: playable)
                return playable
            }
            logPreferredQualityMiss(
                stage: "legacyPrimary", bvid: bvid, cid: cid, requestedQuality: requestedQuality, data: playable)
            bestPlayableData = preferredPlayURLCandidate(bestPlayableData, playable, requestedQuality: requestedQuality)
        } catch { lastError = error }
        let metadataStageStart = CACurrentMediaTime()
        do {
            let metadata = try await runCachedPlayURLStage(
                "anonymousMetadata", bvid: bvid, cid: cid, qn: requestedQuality,
                cookieMode: "anon-metadata-\(streamSource.cachePlatform)",
                credentialVersion: snapshot.playbackCredentialVersion, start: metadataStageStart
            ) { [self] in
                try await fetchAnonymousPlayURLMetadata(
                    bvid: bvid, cid: cid, referer: referer, query: query, streamSource: streamSource)
            }
            logPlayURLStage("anonymousMetadata", bvid: bvid, cid: cid, start: metadataStageStart, data: metadata)
            if !metadata.playVariants.isEmpty {
                let merged = bestPlayableData?.mergingPlayableStreams(from: metadata) ?? metadata
                if merged.highestPlayableQuality >= (bestPlayableData?.highestPlayableQuality ?? 0) {
                    bestPlayableData = merged
                }
            }
        } catch { lastError = error }
        let legacyAnonymousStageStart = CACurrentMediaTime()
        do {
            let playableFallback = try await runCachedPlayURLStage(
                "legacyAnonymousFallback", bvid: bvid, cid: cid, qn: requestedQuality,
                cookieMode: "anon-legacy-\(streamSource.cachePlatform)",
                credentialVersion: snapshot.playbackCredentialVersion, start: legacyAnonymousStageStart
            ) { [self] in
                try await fetchLegacyPlayURLWithCodecFallbacks(bvid: bvid, cid: cid,
                    requestedQuality: requestedQuality, referer: referer, cookieHeader: anonymousCookieHeader,
                    streamSource: streamSource, priority: URLSessionTask.highPriority)
            }
            logPlayURLStage("legacyAnonymousFallback", bvid: bvid, cid: cid, start: legacyAnonymousStageStart,
                data: playableFallback)
            if let existing = bestPlayableData {
                let merged = existing.mergingPlayableStreams(from: playableFallback)
                if merged.highestPlayableQuality > existing.highestPlayableQuality
                    || playableFallback.durl?.isEmpty == false { bestPlayableData = merged }
            } else if playableFallback.highestPlayableQuality > 0 { bestPlayableData = playableFallback }
        } catch { lastError = error }
        let webpageStageStart = CACurrentMediaTime()
        do {
            let webpagePlayable = try await runCachedPlayURLStage(
                "webpagePlayInfo", bvid: bvid, cid: cid, qn: requestedQuality,
                cookieMode: "auth-webpage-\(streamSource.cachePlatform)",
                credentialVersion: snapshot.playbackCredentialVersion, start: webpageStageStart
            ) { [self] in
                try await fetchWebPagePlayInfo(bvid: bvid, page: page, referer: referer, cookieHeader: playCookieHeader)
            }
            logPlayURLStage("webpagePlayInfo", bvid: bvid, cid: cid, start: webpageStageStart, data: webpagePlayable)
            if let bestPlayableData {
                let merged = bestPlayableData.mergingPlayableStreams(from: webpagePlayable)
                logPlayURLStage("completeWebpageMerged", bvid: bvid, cid: cid, start: requestStart, data: merged)
                return merged
            }
            logPlayURLStage("completeWebpage", bvid: bvid, cid: cid, start: requestStart, data: webpagePlayable)
            return webpagePlayable
        } catch {
            if let bestPlayableData {
                logPlayURLStage("webpagePlayInfo", bvid: bvid, cid: cid, start: webpageStageStart, error: error)
                logPlayURLStage(
                    "completeBestFallback", bvid: bvid, cid: cid, start: requestStart, data: bestPlayableData)
                return bestPlayableData
            }
            logPlayURLStage("completeFailed", bvid: bvid, cid: cid, start: requestStart, error: lastError ?? error)
            throw lastError ?? error
        }
    }
    func appEndpointPlayURLRescue(bvid: String, cid: Int, requestedQuality: Int, raceStart: CFTimeInterval,
        lastError: Error?) async -> StartupPlayURLRaceResult? {
        let start = CACurrentMediaTime()
        let context = await playbackAPIRequestContext()
        guard !Task.isCancelled else { return nil }
        guard let accessKey = context.appAccessKey, !accessKey.isEmpty else {
            await recordStartupSchedulerMessage(
                "startupAppEndpointRescue skipped reason=noAccessKey bvid=\(bvid)", bvid: bvid)
            return nil
        }
        do {
            let data = try await fetchAppEndpointPlayURL(bvid: bvid, cid: cid, requestedQuality: requestedQuality,
                accessKey: accessKey, cookieHeader: context.cookieHeader)
            let hasPlayable =
                data.dash?.video?.contains(where: { $0.playURL(cdnPreference: .automatic) != nil }) == true
                ? data.dash?.bestAudioStream?.playURL(cdnPreference: .automatic) != nil : !(data.durl ?? []).isEmpty
            guard hasPlayable else { throw BiliAPIError.emptyPlayURL }
            await recordStartupSchedulerMessage(
                Self.appEndpointRescueMessage(
                    result: "success", requestedQuality: requestedQuality,
                    elapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: start), lastError: lastError,
                    data: data), bvid: bvid)
            logPlayURLStage("startupAppEndpointRescue", bvid: bvid, cid: cid, start: raceStart, data: data)
            return StartupPlayURLRaceResult(data: data, isVerifiedUnavailablePreferredFallback: false)
        } catch {
            await recordStartupSchedulerMessage(
                Self.appEndpointRescueMessage(
                    result: "failure", requestedQuality: requestedQuality,
                    elapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: start), lastError: error,
                    data: nil), bvid: bvid)
            return nil
        }
    }
    func fetchAppEndpointPlayURL(bvid: String, cid: Int, requestedQuality: Int, accessKey: String,
        cookieHeader: String?) async throws -> PlayURLData {
        let profile = BiliAppSigner.Profile.androidLogin
        let idParam = BiliVideoID.playURLIdentifierQueryItem(for: bvid)
        let query = BiliAppSigner.sign(
            [
                "access_key": accessKey, idParam.key: idParam.value, "cid": String(cid), "fnval": "4048", "fnver": "0",
                "fourk": "1", "mobi_app": profile.mobiApp, "platform": profile.platform, "build": profile.build,
                "qn": String(requestedQuality), ], profile: profile)
        let response: BiliResponse<PlayURLData> = try await get(
            base: baseURL, path: "/x/player/playurl", query: query, userAgent: profile.userAgent,
            cookieHeader: cookieHeader)
        try response.checkCode()
        guard let data = response.payload else { throw BiliAPIError.emptyPlayURL }
        return data
    }
    struct CastResolvedMedia: Equatable, Sendable {
        let url: URL
        let backupURLs: [URL]
        let title: String
        let mimeType: String
        let headers: [String: String]
        let requiresHeaderProxyByDefault: Bool
        let isLive: Bool
        let qualityTitle: String?
        let actualQuality: Int?
        let availableQualities: [CastQualityOption]

        var actualQualityDescription: String? { qualityTitle }

        init(
            url: URL,
            backupURLs: [URL],
            title: String,
            mimeType: String,
            headers: [String: String],
            requiresHeaderProxyByDefault: Bool,
            isLive: Bool,
            qualityTitle: String?,
            actualQuality: Int? = nil,
            availableQualities: [CastQualityOption] = []
        ) {
            self.url = url
            self.backupURLs = backupURLs
            self.title = title
            self.mimeType = mimeType
            self.headers = headers
            self.requiresHeaderProxyByDefault = requiresHeaderProxyByDefault
            self.isLive = isLive
            self.qualityTitle = qualityTitle
            self.actualQuality = actualQuality
            self.availableQualities = availableQualities
        }
    }
    func fetchCastPlayURL(
        bvid: String,
        aid: Int?,
        cid: Int,
        pgcEpisodeID: Int?,
        title: String,
        preferredQuality: Int?,
        cdnPreference: PlaybackCDNPreference
    ) async throws -> CastResolvedMedia {
        let snapshot = requestSnapshot(purpose: .playback)
        let requestedQuality = preferredQuality ?? snapshot.effectivePreferredVideoQuality ?? 80
        let referer: String = if !bvid.isEmpty {
            "https://www.bilibili.com/video/\(bvid)"
        } else if let aid, aid > 0 {
            "https://www.bilibili.com/video/av\(aid)"
        } else {
            "https://www.bilibili.com"
        }
        let webHeaders = [
            "Referer": referer,
            "User-Agent": userAgent(for: .web),
        ]
        // 1. Primary: Bilibili TV projection playurl (/x/tv/playurl, is_proj=1), matching PiliPlus.
        if let objectID = pgcEpisodeID ?? aid ?? BiliVideoID.bvToAV(bvid), objectID > 0 {
            let profile = BiliAppSigner.Profile.androidLogin
            var rawParams: [String: String] = [
                "actionKey": "appkey",
                "cid": String(cid),
                "fourk": "1",
                "is_proj": "1",
                "object_id": String(objectID),
                "mobi_app": "android",
                "platform": "android",
                "playurl_type": pgcEpisodeID != nil ? "2" : "1",
                "protocol": "0",
                "qn": String(requestedQuality),
            ]
            if let accessKey = snapshot.appAccessKey, !accessKey.isEmpty {
                rawParams["access_key"] = accessKey
                rawParams["mobile_access_key"] = accessKey
            }
            let signedQuery = BiliAppSigner.sign(rawParams, profile: profile)
            if let response: BiliResponse<PlayURLData> = try? await get(
                base: baseURL,
                path: "/x/tv/playurl",
                query: signedQuery,
                userAgent: profile.userAgent,
                cookieHeader: snapshot.cookieHeader,
                cachePolicy: .reloadIgnoringLocalCacheData
            ),
               response.code == 0,
               let data = response.payload,
               let firstSegment = data.durl?.first,
               let resolvedURLs = Self.resolvedCastURLs(from: firstSegment, cdnPreference: cdnPreference)
            {
                let actualQuality = data.quality ?? requestedQuality
                let qualityTitle = Self.castQualityTitle(for: actualQuality, data: data)
                let availableQualities = CastQualityOption.vodOptions(
                    from: data,
                    fallbackQuality: actualQuality,
                    fallbackTitle: qualityTitle
                )
                return CastResolvedMedia(
                    url: resolvedURLs.primary,
                    backupURLs: resolvedURLs.backups,
                    title: title,
                    mimeType: "video/mp4",
                    headers: webHeaders,
                    requiresHeaderProxyByDefault: false,
                    isLive: false,
                    qualityTitle: qualityTitle,
                    actualQuality: actualQuality,
                    availableQualities: availableQualities
                )
            }
        }
        // 2. Fallback: Web WBI single-stream MP4 (fnval=1) with optional LAN proxy for Referer header.
        let idParam = BiliVideoID.playURLIdentifierQueryItem(for: bvid)
        let rawQuery: [String: String] = [
            idParam.key: idParam.value,
            "cid": String(cid),
            "qn": String(requestedQuality),
            "fnval": "1",
            "fnver": "0",
            "fourk": "1",
            "platform": "html5",
            "high_quality": "1",
        ]
        let signedQuery: [String: String]
        let path: String
        if let keys = try? await fetchWBIKeys() {
            signedQuery = WBISigner.sign(rawQuery, keys: keys)
            path = "/x/player/wbi/playurl"
        } else {
            signedQuery = rawQuery
            path = "/x/player/playurl"
        }
        let response: BiliResponse<PlayURLData> = try await get(
            base: baseURL,
            path: path,
            query: signedQuery,
            referer: referer,
            userAgent: userAgent(for: .web),
            cookieHeader: snapshot.cookieHeader,
            cachePolicy: .reloadIgnoringLocalCacheData
        )
        try response.checkCode()
        guard let data = response.payload,
              let firstSegment = data.durl?.first,
              let resolvedURLs = Self.resolvedCastURLs(from: firstSegment, cdnPreference: cdnPreference)
        else {
            throw BiliAPIError.emptyPlayURL
        }
        let actualQuality = data.quality ?? requestedQuality
        let qualityTitle = Self.castQualityTitle(for: actualQuality, data: data)
        let availableQualities = CastQualityOption.vodOptions(
            from: data,
            fallbackQuality: actualQuality,
            fallbackTitle: qualityTitle
        )
        return CastResolvedMedia(
            url: resolvedURLs.primary,
            backupURLs: resolvedURLs.backups,
            title: title,
            mimeType: "video/mp4",
            headers: webHeaders,
            requiresHeaderProxyByDefault: true,
            isLive: false,
            qualityTitle: qualityTitle,
            actualQuality: actualQuality,
            availableQualities: availableQualities
        )
    }
    private nonisolated static func resolvedCastURLs(
        from segment: PlayDURL,
        cdnPreference: PlaybackCDNPreference
    ) -> (primary: URL, backups: [URL])? {
        let primaryCandidate = URL(string: segment.url)
        let backupCandidates = segment.backupURL?.compactMap(URL.init(string:)) ?? []
        let resolved = cdnPreference.preferredURLs(primary: primaryCandidate, backups: backupCandidates)
        guard let primary = resolved.primary ?? primaryCandidate ?? backupCandidates.first else { return nil }
        return (primary, resolved.backups.filter { $0 != primary })
    }
    nonisolated static func castQualityTitle(for quality: Int, data: PlayURLData) -> String? {
        if let qualities = data.acceptQuality, let descriptions = data.acceptDescription,
           let index = qualities.firstIndex(of: quality), descriptions.indices.contains(index)
        {
            let cleaned = descriptions[index].trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty { return cleaned }
        }
        if let matched = data.supportFormats?.first(where: { $0.quality == quality })?.title {
            return matched
        }
        return quality > 0 ? CastQualityOption.defaultVODTitle(for: quality) : nil
    }
    private nonisolated static func appEndpointRescueMessage(
        result: String, requestedQuality: Int, elapsedMilliseconds: Double?, lastError: Error?, data: PlayURLData?
    ) -> String {
        var parts = ["startupAppEndpointRescue", "result=\(result)", "target=\(requestedQuality)"]
        if let elapsedMilliseconds { parts.append("elapsed=\(Int(elapsedMilliseconds.rounded()))ms") }
        if let data {
            parts.append("qualities=\(data.advertisedQualities.sorted().map(String.init).joined(separator: ","))")
        }
        if let lastError { parts.append("priorError=\(String(describing: lastError).prefix(160))") }
        return parts.joined(separator: " ")
    }
    // MARK: - Startup, PiliPlus Selection, Race & Webpage Hedge
    func fetchStartupPlayURL(bvid: String, cid: Int, page: Int? = nil, preferredQuality: Int? = nil,
        requestLease: StartupPlayURLRequestLease? = nil, requestSource: StartupPlayURLRequestSource = .preload
    ) async throws -> PlayURLData {
        let snapshot = await requestSnapshot(purpose: .playback)
        let requestedQuality =
            (preferredQuality ?? snapshot.effectivePreferredVideoQuality) ?? LibraryStore.defaultPreferredVideoQuality
        let key = PlayURLCacheKey(
            bvid: bvid, cid: cid, requestedQuality: requestedQuality, audioLanguage: "default", fnval: "4048",
            fnver: "0", platform: Self.playURLCachePlatform(
                snapshot.playbackStreamSourcePreference.cachePlatform, requestedQuality: requestedQuality,
                isStartup: true))
        let scope = PlayURLCacheLoginScope(isLoggedIn: snapshot.isLoggedIn, userMID: snapshot.currentUserMID,
            guestModeEnabled: snapshot.guestModeEnabled, credentialVersion: snapshot.playbackCredentialVersion)
        if let cached = await playURLCache.value(for: key, scope: scope, requiredQuality: requestedQuality,
            allowsVerifiedLowerQualityFallback: PiliPlusStylePlayURLSelectionExperiment.stored()) {
            PlayerMetricsLog.logger.info(
                "playURLStartupMemoryCacheHit bvid=\(bvid, privacy: .public) cid=\(cid, privacy: .public) qn=\(requestedQuality, privacy: .public)"
            )
            return await applyingConfiguredHistoryAccount(to: cached, playbackUserMID: snapshot.currentUserMID)
        }
        let data = try await fetchPlayURLWithPendingRequest(
            cacheKey: key, scope: scope, bvid: bvid, cid: cid, requestedQuality: requestedQuality, source: "startup",
            cachePlatform: snapshot.playbackStreamSourcePreference.cachePlatform, isStartup: true
        ) { [self] in
            try await fetchStartupPlayURLUncached(bvid: bvid, cid: cid, page: page, preferredQuality: preferredQuality,
                requestLease: requestLease, requestSource: requestSource,
                fallbackDeadlineExperimentEnabled: snapshot.playbackPlayableFallbackDeadlineExperimentEnabled)
        }
        return await applyingConfiguredHistoryAccount(to: data, playbackUserMID: snapshot.currentUserMID)
    }
    private func fetchStartupPlayURLUncached(bvid: String, cid: Int, page: Int? = nil, preferredQuality: Int? = nil,
        requestLease: StartupPlayURLRequestLease?, requestSource: StartupPlayURLRequestSource,
        fallbackDeadlineExperimentEnabled: Bool) async throws -> PlayURLData {
        let storedPreferredQuality = await requestSnapshot().effectivePreferredVideoQuality
        let requestedQuality =
            (preferredQuality ?? storedPreferredQuality) ?? LibraryStore.defaultPreferredVideoQuality
        let requestStart = CACurrentMediaTime()
        var bestStartupData: PlayURLData?
        let raceStart = CACurrentMediaTime()
        let racedStartupResult: StartupPlayURLRaceResult?
        func recordPipeline(fullFallbackStart: CFTimeInterval?, fullFallbackStatus: String, selectedData: PlayURLData?,
            outcome: String, racedData: PlayURLData?) {
            let now = CACurrentMediaTime()
            let ms = { (s: CFTimeInterval, e: CFTimeInterval) in Int(((e - s) * 1_000).rounded()) }
            let raceMs = ms(raceStart, fullFallbackStart ?? now)
            let fallbackMs = fullFallbackStart.map { "\(ms($0, now))ms" } ?? "-"
            let raceQ =
                racedData.flatMap { Self.startupCandidateQuality(in: $0, requestedQuality: requestedQuality) }
                .map(String.init) ?? "-"
            let selectedQ =
                selectedData.flatMap { Self.startupCandidateQuality(in: $0, requestedQuality: requestedQuality) }
                .map(String.init) ?? "-"
            let budget = PlayableFallbackDeadlineExperiment.fullFallbackGraceNanoseconds / 1_000_000
            let msg =
                "playURLPipeline cid=\(cid) source=\(requestSource.rawValue) target=\(requestedQuality) race=\(raceMs)ms raceQ=\(raceQ) fullFallback=\(fallbackMs) fullFallbackResult=\(fullFallbackStatus) selected=\(selectedQ) outcome=\(outcome) fallbackDeadline=\(fallbackDeadlineExperimentEnabled ? "on" : "off") fallbackDeadlineBudget=\(budget)ms total=\(ms(requestStart, now))ms"
            Task(priority: .utility) { [self] in await recordStartupSchedulerMessage(msg, bvid: bvid) }
        }
        do {
            racedStartupResult = try await fetchRacedStartupPlayURL(
                bvid: bvid, cid: cid, page: page, requestedQuality: requestedQuality, requestLease: requestLease,
                requestSource: requestSource)
        } catch {
            let wasCancelled =
                Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled
            recordPipeline(fullFallbackStart: nil, fullFallbackStatus: "notStarted", selectedData: nil,
                outcome: wasCancelled ? "raceCancelled" : "raceFailure", racedData: nil)
            throw error
        }
        if let racedStartupResult {
            let racedStartupData = racedStartupResult.data
            if racedStartupData.hasPlayableMediaQuality(requestedQuality) {
                recordPipeline(fullFallbackStart: nil, fullFallbackStatus: "notStarted",
                    selectedData: racedStartupData, outcome: "raceTarget", racedData: racedStartupData)
                return racedStartupData
            }
            if racedStartupResult.isVerifiedUnavailablePreferredFallback {
                recordPipeline(fullFallbackStart: nil, fullFallbackStatus: "notStarted",
                    selectedData: racedStartupData, outcome: "raceVerifiedFallback", racedData: racedStartupData)
                return racedStartupData
            }
            bestStartupData = preferredStartupCandidate(
                bestStartupData, racedStartupData, requestedQuality: requestedQuality)
        }
        let fullFallbackStart = CACurrentMediaTime()
        var fullFallbackStatus = "empty"
        do {
            let fullFallbackOperation: @Sendable () async throws -> PlayURLData = { [self] in
                try await fetchPlayURLUncached(
                    bvid: bvid, cid: cid, qn: requestedQuality, page: page, preferredQuality: requestedQuality)
            }
            let data: PlayURLData
            if PlayableFallbackDeadlineExperiment.allowsEarlyReturn(
                isEnabled: fallbackDeadlineExperimentEnabled, hasPlayableFallback: bestStartupData != nil) {
                guard
                    let completedData = try await PendingTaskDeadline.value(
                        within: PlayableFallbackDeadlineExperiment.fullFallbackGraceNanoseconds,
                        operation: fullFallbackOperation)
                else {
                    guard var bestStartupData else { throw BiliAPIError.emptyPlayURL }
                    if let ceiling = Self.startupCandidateQuality(in: bestStartupData, requestedQuality: requestedQuality),
                        ceiling < requestedQuality,
                        !bestStartupData.playVariants.filter(\.isPlayable).allSatisfy(\.isProgressiveFastStart)
                    {
                        bestStartupData = bestStartupData.withVerifiedUnavailableAboveQuality(ceiling)
                    }
                    recordPipeline(
                        fullFallbackStart: fullFallbackStart, fullFallbackStatus: "deadline",
                        selectedData: bestStartupData, outcome: "deadlineFallback", racedData: racedStartupResult?.data)
                    return bestStartupData
                }
                data = completedData
            } else { data = try await fullFallbackOperation() }
            fullFallbackStatus = "success"
            if data.hasPlayableMediaQuality(requestedQuality) {
                recordPipeline(fullFallbackStart: fullFallbackStart, fullFallbackStatus: fullFallbackStatus,
                    selectedData: data, outcome: "fullFallbackTarget", racedData: racedStartupResult?.data)
                return data
            }
            bestStartupData = preferredStartupCandidate(bestStartupData, data, requestedQuality: requestedQuality)
            logPreferredQualityMiss(
                stage: "startupFullFallback", bvid: bvid, cid: cid, requestedQuality: requestedQuality, data: data)
        } catch {
            guard !Task.isCancelled else {
                recordPipeline(fullFallbackStart: fullFallbackStart, fullFallbackStatus: "cancelled",
                    selectedData: bestStartupData, outcome: "fullFallbackCancelled",
                    racedData: racedStartupResult?.data)
                throw error
            }
            fullFallbackStatus = "failure"
            logPlayURLStage("startupFullFallback", bvid: bvid, cid: cid, start: requestStart, error: error)
        }
        guard var bestStartupData else {
            recordPipeline(fullFallbackStart: fullFallbackStart, fullFallbackStatus: fullFallbackStatus,
                selectedData: nil, outcome: "empty", racedData: racedStartupResult?.data)
            throw BiliAPIError.emptyPlayURL
        }
        if let ceiling = Self.startupCandidateQuality(in: bestStartupData, requestedQuality: requestedQuality),
            ceiling < requestedQuality,
            !bestStartupData.playVariants.filter(\.isPlayable).allSatisfy(\.isProgressiveFastStart)
        {
            bestStartupData = bestStartupData.withVerifiedUnavailableAboveQuality(ceiling)
        }
        recordPipeline(fullFallbackStart: fullFallbackStart, fullFallbackStatus: fullFallbackStatus,
            selectedData: bestStartupData, outcome: "bestFallback", racedData: racedStartupResult?.data)
        return bestStartupData
    }
    nonisolated static func startupWBIHealthFailureReason(for error: Error) -> String? {
        guard !(error is CancellationError), (error as? URLError)?.code != .cancelled,
            !(error is TargetQualityUnavailableError)
        else { return nil }
        if let urlError = error as? URLError { return "network.\(urlError.code.rawValue)" }
        guard let apiError = error as? BiliAPIError else { return "unknown" }
        switch apiError {
        case .unsupportedHardwarePlayback, .emptyPlayURL: return nil
        case .invalidURL: return "invalidURL"
        case .emptyData: return "emptyData"
        case .api(let code, _): return "api.\(code)"
        case .missingPayload: return "missingPayload"
        case .missingSESSDATA: return "missingSESSDATA"
        case .missingCSRF: return "missingCSRF"
        }
    }
    func fetchWBIStartupPlayURL(bvid: String, cid: Int, keys: WBIKeys, preferredQuality: Int?) async throws
        -> PlayURLData {
        let stageStart = CACurrentMediaTime()
        let referer = "https://www.bilibili.com/video/\(bvid)"
        let snapshot = await requestSnapshot(purpose: .playback)
        let requestedQuality = preferredQuality ?? snapshot.effectivePreferredVideoQuality ?? 112
        let streamSource = snapshot.playbackStreamSourcePreference
        let authCookie = snapshot.cookieHeader
        let anonCookie = snapshot.anonymousCookieHeader
        let primaryOrder = PlayURLCodecPreference.primaryPlaybackOrder(requestedQuality: requestedQuality)
        func runStage(_ stage: String, keys: WBIKeys, cookie: String, modePrefix: String,
            codecs: [PlayURLCodecPreference]) async throws -> PlayURLData {
            let data = try await fetchWBIPlayURLWithCodecFallbacks(
                bvid: bvid, cid: cid, requestedQuality: requestedQuality, keys: keys, referer: referer,
                cookieHeader: cookie, stagePrefix: stage, cookieModePrefix: "\(modePrefix)-\(streamSource.cachePlatform)",
                credentialVersion: snapshot.playbackCredentialVersion, streamSource: streamSource,
                priority: URLSessionTask.highPriority, codecPreferences: codecs)
            logPlayURLStage(stage, bvid: bvid, cid: cid, start: stageStart, data: data)
            return data
        }
        var lastError: Error?
        do {
            return try await runStage(
                "startupWBI", keys: keys, cookie: authCookie, modePrefix: "auth-wbi-cached", codecs: primaryOrder)
        } catch { lastError = error }
        if let error = lastError, shouldRetryWBIAnonymously(after: error) {
            do {
                return try await runStage("startupWBIAnonymous", keys: keys, cookie: anonCookie,
                    modePrefix: "anon-wbi-cached", codecs: primaryOrder)
            } catch { lastError = error }
        }
        guard let error = lastError, shouldRefreshWBIKeys(after: error) else {
            throw lastError ?? BiliAPIError.emptyPlayURL
        }
        let refreshedKeys = try await refreshPlaybackSigningKeys()
        do {
            return try await runStage("startupWBIRefreshed", keys: refreshedKeys, cookie: authCookie,
                modePrefix: "auth-wbi-refreshed", codecs: primaryOrder)
        } catch { lastError = error }
        if let error = lastError, shouldRetryWBIAnonymously(after: error) || Self.isRiskControlSigningError(error) {
            do {
                return try await runStage("startupWBIRefreshedAnonymous", keys: refreshedKeys, cookie: anonCookie,
                    modePrefix: "anon-wbi-refreshed", codecs: primaryOrder)
            } catch { lastError = error }
        }
        if let error = lastError, shouldTryExtendedPlayURLCodecFallback(after: error) {
            return try await runStage("startupWBIExtended", keys: refreshedKeys,
                cookie: anonCookie.isEmpty ? authCookie : anonCookie,
                modePrefix: anonCookie.isEmpty ? "auth-wbi-extended" : "anon-wbi-extended",
                codecs: PlayURLCodecPreference.extendedPlaybackOrder(requestedQuality: requestedQuality))
        }
        throw lastError ?? BiliAPIError.emptyPlayURL
    }
    func startupWBISuppressionStatus() async -> StartupWBISuppressionStatus? {
        await state.startupWBISuppressionStatus()
    }
    nonisolated static func startupWBIRouteHintKey(bvid: String, cid: Int, requestedQuality: Int, accountMID: Int?,
        credentialVersion: Int) -> StartupWBIRouteHintKey {
        StartupWBIRouteHintKey(bvid: bvid, cid: cid, requestedQuality: requestedQuality, accountMID: accountMID,
            credentialVersion: credentialVersion)
    }
    func fetchRacedStartupPlayURL(bvid: String, cid: Int, page: Int?, requestedQuality: Int,
        requestLease: StartupPlayURLRequestLease?, requestSource: StartupPlayURLRequestSource
    ) async throws -> StartupPlayURLRaceResult? {
        try Task.checkCancellation()
        let raceStart = CACurrentMediaTime()
        let suppressionStatus = await startupWBISuppressionStatus()
        let piliPlusStyleEnabled = PiliPlusStylePlayURLSelectionExperiment.stored()
        let routeHint: StartupWBIRouteHint?
        if piliPlusStyleEnabled {
            let context = await playbackAPIRequestContext()
            routeHint = await state.startupWBIRouteHint(
                for: Self.startupWBIRouteHintKey(
                    bvid: bvid, cid: cid, requestedQuality: requestedQuality, accountMID: context.currentUserMID,
                    credentialVersion: context.playbackCredentialVersion))
        } else { routeHint = nil }
        let shouldRaceWBI = suppressionStatus == nil && routeHint != .webpageOnly
        let playbackEnvironment = PlaybackEnvironment.current
        let startupGrace = playbackEnvironment.preferredPlayURLStartupGrace
        let schedulingDecision = await StartupPlayURLRoutePerformanceStore.shared.decision(
            networkClass: playbackEnvironment.networkClass, wbiAvailable: shouldRaceWBI
        ).preferringWBIForPiliPlus(piliPlusStyleEnabled: piliPlusStyleEnabled, wbiAvailable: shouldRaceWBI)
        let routingPlan = StartupPlayURLRoutingPlan(schedulingDecision: schedulingDecision,
            shouldRaceWBI: shouldRaceWBI, piliPlusStyleEnabled: piliPlusStyleEnabled)
        let schedulerBaseMessage = shouldRaceWBI
            ? schedulingDecision.diagnosticMessage(piliPlusStyleEnabled: piliPlusStyleEnabled)
            : startupWBISuppressionMessage(mode: "adaptive", suppressionStatus: suppressionStatus, routeHint: routeHint)
        let schedulerMessage = piliPlusStyleEnabled
            ? "\(schedulerBaseMessage) strategy=\(PiliPlusStylePlayURLSelectionExperiment.currentStrategyKey) routeHint=\(routeHint?.rawValue ?? "none")"
            : schedulerBaseMessage
        let recordsFeedback =
            requestSource.recordsSchedulerFeedback && StartupPlayURLFeedbackEligibility.allows(requestLease)
        if recordsFeedback { await recordStartupSchedulerMessage(schedulerMessage, bvid: bvid) }
        var bestStartupResult: StartupPlayURLRaceResult?
        var observedRouteMaxQualities: [StartupPlayURLRoute: Int] = [:]
        var lastError: Error?
        let fallbackTracker = routingPlan.usesStaggeredFallback ? StartupPlayURLFallbackTracker(
                initialStatus: routingPlan.defersWebpageFallbackUntilWBIFailure ? .deferred : .waiting) : nil
        try Task.checkCancellation()
        let webpageHedge = routingPlan.startsWebpageHedge ? makePiliPlusWebpageHedge(bvid: bvid, page: page,
                delayNanoseconds: PiliPlusStylePlayURLSelectionExperiment.webpageHedgeDelayNanoseconds) : nil
        defer { webpageHedge?.task.cancel() }
        let result = await withTaskGroup(of: StartupPlayURLAttempt.self, returning: StartupPlayURLRaceResult?.self) { group in
            let parallelRoutes = routingPlan.parallelRoutes
            var remaining = parallelRoutes.count
            if routingPlan.usesStaggeredFallback, let primaryRoute = schedulingDecision.primaryRoute,
                let fallbackRoute = schedulingDecision.fallbackRoute {
                group.addTask(priority: .userInitiated) {
                    await self.startupPlayURLAttempt(
                        route: primaryRoute, bvid: bvid, cid: cid, page: page, requestedQuality: requestedQuality)
                }
                if !routingPlan.defersWebpageFallbackUntilWBIFailure {
                    group.addTask(priority: .utility) {
                        do {
                            try await Task.sleep(
                                nanoseconds: PlaybackStartupRequestSchedulingPolicy.staggeredFallbackDelayNanoseconds)
                        } catch {
                            await fallbackTracker?.markCancelledBeforeStart()
                            return StartupPlayURLAttempt(stage: "startupFallbackCancelled", route: nil,
                                elapsedMilliseconds: nil, data: nil, error: nil, isAuthoritativePlayURLSource: false)
                        }
                        guard !Task.isCancelled else {
                            await fallbackTracker?.markCancelledBeforeStart()
                            return StartupPlayURLAttempt(stage: "startupFallbackCancelled", route: nil,
                                elapsedMilliseconds: nil, data: nil, error: nil, isAuthoritativePlayURLSource: false)
                        }
                        await fallbackTracker?.markStarted()
                        return await self.startupPlayURLAttempt(
                            route: fallbackRoute, bvid: bvid, cid: cid, page: page, requestedQuality: requestedQuality)
                    }
                }
            } else {
                if startupGrace > 0 {
                    group.addTask(priority: .userInitiated) {
                        try? await Task.sleep(nanoseconds: startupGrace)
                        return StartupPlayURLAttempt(stage: "startupRaceTimeout", route: nil, elapsedMilliseconds: nil,
                            data: nil, error: nil, isAuthoritativePlayURLSource: false)
                    }
                }
                for route in parallelRoutes {
                    group.addTask(priority: .userInitiated) {
                        await self.startupPlayURLAttempt(
                            route: route, bvid: bvid, cid: cid, page: page, requestedQuality: requestedQuality)
                    }
                }
            }
            while let attempt = await group.next() {
                guard !Task.isCancelled else {
                    group.cancelAll()
                    return nil
                }
                if attempt.stage == "startupRaceTimeout" {
                    logPlayURLStage("startupRaceGraceExpired", bvid: bvid, cid: cid, start: raceStart)
                    continue
                }
                if attempt.stage == "startupFallbackCancelled" { continue }
                var shouldStartDeferredWebpageFallback = false
                if let data = attempt.data {
                    if let route = attempt.route,
                        let candidateQ = Self.startupCandidateQuality(in: data, requestedQuality: requestedQuality)
                    {
                        observedRouteMaxQualities[route] = max(observedRouteMaxQualities[route] ?? 0, candidateQ)
                    }
                    let result = StartupPlayURLRaceResult(
                        data: data,
                        isVerifiedUnavailablePreferredFallback: Self.canUseUnavailablePreferredStartupFallback(
                            data, requestedQuality: requestedQuality,
                            isAuthoritativeSource: attempt.isAuthoritativePlayURLSource))
                    let hasRequestedMedia = data.hasPlayableMediaQuality(requestedQuality)
                    let acceptsRequestedQuality = hasRequestedMedia || result.isVerifiedUnavailablePreferredFallback
                    if recordsFeedback {
                        await recordStartupRouteAttempt(attempt, accepted: acceptsRequestedQuality,
                            networkClass: playbackEnvironment.networkClass, requestLease: requestLease)
                        if attempt.route == .wbi { await recordStartupWBISuccess(bvid: bvid) }
                    }
                    bestStartupResult = Self.preferredStartupRaceCandidate(
                        bestStartupResult, result, requestedQuality: requestedQuality)
                    if acceptsRequestedQuality {
                        if routingPlan.defersWebpageFallbackUntilWBIFailure, attempt.route == .wbi {
                            await fallbackTracker?.markNotNeeded()
                            webpageHedge?.task.cancel()
                        }
                        group.cancelAll()
                        await group.waitForAll()
                        if recordsFeedback {
                            let fallbackStatus = await startupFallbackStatus(
                                tracker: fallbackTracker, route: schedulingDecision.fallbackRoute)
                            await recordStartupSchedulerResult(
                                attempt, result: hasRequestedMedia ? "winner" : "unavailablePreferred",
                                requestedQuality: requestedQuality, bvid: bvid, fallbackStatus: fallbackStatus)
                        } else if requestSource.recordsSchedulerFeedback {
                            await recordStartupSchedulerResult(
                                attempt, result: "ignoredLate", requestedQuality: requestedQuality, bvid: bvid)
                        }
                        let stagePrefix =
                            hasRequestedMedia ? "startupRaceWinner" : "startupRaceUnavailablePreferredFallback"
                        logPlayURLStage(
                            "\(stagePrefix).\(attempt.stage)", bvid: bvid, cid: cid, start: raceStart, data: data)
                        return result
                    }
                    if let wbiQ = observedRouteMaxQualities[.wbi],
                        let webQ = observedRouteMaxQualities[.webpage],
                        let best = bestStartupResult
                    {
                        let crossVerifiedCeiling = max(wbiQ, webQ)
                        let hasNonProgressivePlayable = !best.data.playVariants
                            .filter(\.isPlayable)
                            .allSatisfy(\.isProgressiveFastStart)
                        if crossVerifiedCeiling > 0, crossVerifiedCeiling < requestedQuality, hasNonProgressivePlayable {
                            let stamped = StartupPlayURLRaceResult(
                                data: best.data.withVerifiedUnavailableAboveQuality(crossVerifiedCeiling),
                                isVerifiedUnavailablePreferredFallback: true)
                            bestStartupResult = stamped
                            group.cancelAll()
                            await group.waitForAll()
                            logPlayURLStage(
                                "startupRaceCrossVerifiedFallback.\(attempt.stage)",
                                bvid: bvid, cid: cid, start: raceStart, data: stamped.data)
                            return stamped
                        }
                    }
                    logPreferredQualityMiss(
                        stage: attempt.stage, bvid: bvid, cid: cid, requestedQuality: requestedQuality, data: data)
                    shouldStartDeferredWebpageFallback = attempt.route == .wbi
                }
                if let error = attempt.error {
                    if recordsFeedback {
                        let fallbackStatus = await startupFallbackStatus(
                            tracker: fallbackTracker, route: schedulingDecision.fallbackRoute)
                        await recordStartupSchedulerResult(attempt, result: "failed",
                            requestedQuality: requestedQuality, bvid: bvid, fallbackStatus: fallbackStatus)
                        if !(error is CancellationError), (error as? URLError)?.code != .cancelled {
                            await recordStartupRouteAttempt(attempt, accepted: false,
                                networkClass: playbackEnvironment.networkClass, requestLease: requestLease)
                        }
                        if attempt.stage == "startupWBI" { await recordStartupWBIFailureIfNeeded(error, bvid: bvid) }
                    } else if requestSource.recordsSchedulerFeedback {
                        await recordStartupSchedulerResult(
                            attempt, result: "ignoredLate", requestedQuality: requestedQuality, bvid: bvid)
                    }
                    lastError = error
                    logPlayURLStage("\(attempt.stage)Fallback", bvid: bvid, cid: cid, start: raceStart, error: error)
                    shouldStartDeferredWebpageFallback = attempt.route == .wbi
                }
                // A diagnostic timer must not delay fallback once all real routes have completed.
                if remaining > 0 {
                    remaining -= 1
                    if remaining == 0 {
                        group.cancelAll()
                        break
                    }
                }
                guard !Task.isCancelled else { return nil }
                if shouldStartDeferredWebpageFallback,
                    let fallbackRoute = routingPlan.deferredFallbackRoute(forUnacceptableResultFrom: attempt.route) {
                    await fallbackTracker?.markStartedAfterWBIFailure()
                    group.addTask(priority: .userInitiated) {
                        await self.startupPlayURLAttempt(route: fallbackRoute, bvid: bvid, cid: cid, page: page,
                            requestedQuality: requestedQuality, webpageHedge: webpageHedge)
                    }
                }
            }
            guard !Task.isCancelled else { return nil }
            if let bestStartupResult {
                logPlayURLStage(
                    "startupRaceBestFallback", bvid: bvid, cid: cid, start: raceStart, data: bestStartupResult.data)
            } else if let lastError {
                logPlayURLStage("startupRaceFailed", bvid: bvid, cid: cid, start: raceStart, error: lastError)
            }
            if bestStartupResult == nil, let rescueResult = await appEndpointPlayURLRescue(
                bvid: bvid, cid: cid, requestedQuality: requestedQuality, raceStart: raceStart, lastError: lastError) {
                logPlayURLStage("startupAppEndpointRescueAccepted", bvid: bvid, cid: cid, start: raceStart,
                    data: rescueResult.data)
                bestStartupResult = rescueResult
            }
            return bestStartupResult
        }
        try Task.checkCancellation()
        return result
    }
    private func startupPlayURLAttempt(route: StartupPlayURLRoute, bvid: String, cid: Int, page: Int?,
        requestedQuality: Int, webpageHedge: PiliPlusWebpageHedge? = nil) async -> StartupPlayURLAttempt {
        let start = CACurrentMediaTime()
        let stage = route == .wbi ? "startupWBI" : "startupWebpage"
        do {
            let data: PlayURLData
            switch route {
            case .webpage:
                data = PiliPlusStylePlayURLSelectionExperiment.stored()
                    ? try await fetchPiliPlusStyleStartupFallbackPlayURL(
                        bvid: bvid, cid: cid, page: page, requestedQuality: requestedQuality, webpageHedge: webpageHedge
                    ) : try await fetchWebPagePlayURL(
                        bvid: bvid, cid: cid, page: page, preferredQuality: requestedQuality)
            case .wbi:
                if PiliPlusStylePlayURLSelectionExperiment.stored() {
                    data = try await fetchPiliPlusStyleStartupPlayURL(
                        bvid: bvid, cid: cid, requestedQuality: requestedQuality)
                } else {
                    let keys = try await fetchWBIKeys(priority: URLSessionTask.highPriority)
                    data = try await fetchWBIStartupPlayURL(
                        bvid: bvid, cid: cid, keys: keys, preferredQuality: requestedQuality)
                }
            }
            return StartupPlayURLAttempt(stage: stage, route: route,
                elapsedMilliseconds: max(Int(PlayerMetricsLog.elapsedMilliseconds(since: start).rounded()), 1),
                data: data, error: nil, isAuthoritativePlayURLSource: true)
        } catch {
            if let unavailable = error as? TargetQualityUnavailableError,
                let fallbackData = unavailable.fallbackData,
                fallbackData.hasPlayableStreamPayload
            {
                return StartupPlayURLAttempt(stage: stage, route: route,
                    elapsedMilliseconds: max(Int(PlayerMetricsLog.elapsedMilliseconds(since: start).rounded()), 1),
                    data: fallbackData, error: nil, isAuthoritativePlayURLSource: true)
            }
            return StartupPlayURLAttempt(stage: stage, route: route,
                elapsedMilliseconds: max(Int(PlayerMetricsLog.elapsedMilliseconds(since: start).rounded()), 1),
                data: nil, error: error, isAuthoritativePlayURLSource: true)
        }
    }
    private func recordStartupRouteAttempt(_ attempt: StartupPlayURLAttempt, accepted: Bool,
        networkClass: PlaybackEnvironment.NetworkClass, requestLease: StartupPlayURLRequestLease?) async {
        guard let route = attempt.route, let elapsedMilliseconds = attempt.elapsedMilliseconds else { return }
        _ = await StartupPlayURLRoutePerformanceStore.shared.record(
            route: route, networkClass: networkClass, elapsedMilliseconds: elapsedMilliseconds, accepted: accepted,
            requestLease: requestLease)
    }
    private nonisolated func startupWBISuppressionMessage(
        mode: String, suppressionStatus: StartupWBISuppressionStatus?, routeHint: StartupWBIRouteHint? = nil
    ) -> String {
        if routeHint == .webpageOnly {
            return
                "startupScheduler=\(mode) mode=webpageOnly wbi=suppressed source=routeHint reason=emptyPlayURL remaining=short"
        }
        guard let suppressionStatus else {
            return
                "startupScheduler=\(mode) mode=webpageOnly wbi=suppressed source=foreground reason=unknown remaining=-"
        }
        return
            "startupScheduler=\(mode) mode=webpageOnly wbi=suppressed source=foreground reason=\(suppressionStatus.reason) remaining=\(suppressionStatus.remainingMilliseconds)ms"
    }
    private func recordStartupWBISuccess(bvid: String) async {
        guard await state.recordStartupWBISuccess() else { return }
        await recordStartupSchedulerMessage(
            "startupWBIHealth source=foreground result=success action=reset", bvid: bvid)
    }
    private func recordStartupWBIFailureIfNeeded(_ error: Error, bvid: String) async {
        guard let reason = Self.startupWBIHealthFailureReason(for: error) else { return }
        let threshold = PlaybackStartupRequestSchedulingPolicy.wbiFailureThreshold
        switch await state.recordStartupWBIFailure(reason: reason) {
        case .observed(let consecutiveFailures):
            await recordStartupSchedulerMessage(
                "startupWBIHealth source=foreground result=failure reason=\(reason) failures=\(consecutiveFailures)/\(threshold) action=observe",
                bvid: bvid)
        case .suppressed(let status):
            await recordStartupSchedulerMessage(
                "startupWBIHealth source=foreground result=failure reason=\(status.reason) failures=\(threshold)/\(threshold) action=suppress remaining=\(status.remainingMilliseconds)ms",
                bvid: bvid)
        }
    }
    func recordStartupSchedulerMessage(_ message: String, bvid: String) async {
        await MainActor.run { PlayerMetricsLog.record(.startupScheduler, metricsID: bvid, message: message) }
    }
    private func recordStartupSchedulerResult(_ attempt: StartupPlayURLAttempt, result: String, requestedQuality: Int,
        bvid: String, fallbackStatus: String? = nil) async {
        guard let route = attempt.route else { return }
        let elapsed = attempt.elapsedMilliseconds.map { "\($0)ms" } ?? "-"
        let fallback = fallbackStatus.map { " fallback=\($0)" } ?? ""
        await recordStartupSchedulerMessage(
            "startupSchedulerResult result=\(result) route=\(route.rawValue) elapsed=\(elapsed) requestedQ=\(requestedQuality)\(fallback)",
            bvid: bvid)
    }
    private func startupFallbackStatus(tracker: StartupPlayURLFallbackTracker?, route: StartupPlayURLRoute?) async
        -> String {
        guard let route else { return "notScheduled" }
        guard let tracker else { return "\(route.rawValue):unknown" }
        return "\(route.rawValue):\(await tracker.currentStatus().rawValue)"
    }
    nonisolated static func preferredStartupRaceCandidate(_ lhs: StartupPlayURLRaceResult?, _ rhs: StartupPlayURLRaceResult,
        requestedQuality: Int) -> StartupPlayURLRaceResult? {
        guard let rhsQuality = Self.startupCandidateQuality(in: rhs.data, requestedQuality: requestedQuality) else {
            return lhs
        }
        guard let lhs, let lhsQuality = Self.startupCandidateQuality(in: lhs.data, requestedQuality: requestedQuality)
        else { return rhs }
        if rhsQuality != lhsQuality { return rhsQuality > lhsQuality ? rhs : lhs }
        return rhs.isVerifiedUnavailablePreferredFallback ? rhs : lhs
    }
    // MARK: - PiliPlus Selection
    func fetchPiliPlusStyleStartupPlayURL(bvid: String, cid: Int, requestedQuality: Int) async throws -> PlayURLData {
        let context = await playbackAPIRequestContext()
        let routeHintKey = Self.startupWBIRouteHintKey(bvid: bvid, cid: cid, requestedQuality: requestedQuality,
            accountMID: context.currentUserMID, credentialVersion: context.playbackCredentialVersion)
        let routeHint = await state.startupWBIRouteHint(for: routeHintKey)
        let queryQuality = Self.piliPlusPrimaryProbeQuality(requestedQuality: requestedQuality)
        let stageStart = CACurrentMediaTime()
        var keysElapsed: Double?
        var baseAttempt, rescueAttempt: PiliPlusWBIQualityAttempt?
        var requestCount = 0
        func recordDiagnostic(result: String, selectedQuality: Int?, availabilityData: PlayURLData?,
            error: Error? = nil)
        {
            let message = Self.piliPlusStylePlayURLDiagnosticMessage(
                result: result, requestedQuality: requestedQuality, queryQuality: queryQuality,
                selectedQuality: selectedQuality, requests: max(requestCount, 1),
                keysElapsedMilliseconds: keysElapsed, requestElapsedMilliseconds: baseAttempt?.elapsedMilliseconds,
                selectionElapsedMilliseconds: (rescueAttempt ?? baseAttempt)?.selectionElapsedMilliseconds,
                totalElapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: stageStart), routeHint: routeHint,
                availabilityData: availabilityData, targetResponseDiagnostic: baseAttempt?.responseDiagnostic,
                rescueQueryQuality: rescueAttempt?.queryQuality,
                rescueRequestElapsedMilliseconds: rescueAttempt?.elapsedMilliseconds,
                rescueResponseDiagnostic: rescueAttempt?.responseDiagnostic, error: error)
            Task { @MainActor in PlayerMetricsLog.record(.startupScheduler, metricsID: bvid, message: message) }
        }
        do {
            let keysStart = CACurrentMediaTime()
            var activeKeys = try await fetchWBIKeys(priority: URLSessionTask.highPriority)
            keysElapsed = PlayerMetricsLog.elapsedMilliseconds(since: keysStart)
            let initialAttempt = await fetchPiliPlusWBIQualityAttempt(
                bvid: bvid, cid: cid, queryQuality: queryQuality, requestedQuality: requestedQuality, keys: activeKeys,
                context: context)
            requestCount += 1
            baseAttempt = initialAttempt
            var selectedAttempt = initialAttempt
            if !selectedAttempt.isSuccessful, let error = selectedAttempt.error, Self.isRiskControlSigningError(error),
                let refreshedKeys = try? await refreshPlaybackSigningKeys()
            {
                activeKeys = refreshedKeys
                let refreshedAttempt = await fetchPiliPlusWBIQualityAttempt(
                    bvid: bvid, cid: cid, queryQuality: queryQuality, requestedQuality: requestedQuality,
                    keys: activeKeys, context: context)
                requestCount += 1
                baseAttempt = refreshedAttempt
                selectedAttempt = refreshedAttempt
            }
            if !selectedAttempt.isSuccessful, let error = selectedAttempt.error,
                let rescueQuality = Self.piliPlusCompatibilityRescueProbeQuality(
                    requestedQuality: requestedQuality, baseQuality: queryQuality),
                Self.shouldRunPiliPlusCompatibilityRescueQuery(after: error, rescueQuality: rescueQuality) {
                let attemptedRescue = await fetchPiliPlusWBIQualityAttempt(
                    bvid: bvid, cid: cid, queryQuality: rescueQuality, requestedQuality: requestedQuality,
                    keys: activeKeys, context: context)
                requestCount += 1
                rescueAttempt = attemptedRescue
                if attemptedRescue.isSuccessful { selectedAttempt = attemptedRescue }
            }
            guard selectedAttempt.isSuccessful, let data = selectedAttempt.data,
                let selectedQuality = selectedAttempt.selectedQuality
            else {
                let finalError = rescueAttempt?.error ?? selectedAttempt.error ?? BiliAPIError.emptyPlayURL
                let hasPlayableFallbackPayload = (rescueAttempt?.data ?? selectedAttempt.data)?
                    .hasPlayableStreamPayload == true
                if Self.shouldRescuePiliPlusWBI(after: finalError), !hasPlayableFallbackPayload {
                    await state.storeStartupWBIRouteHint(.webpageOnly, for: routeHintKey)
                }
                throw finalError
            }
            try Task.checkCancellation()
            recordDiagnostic(result: "success", selectedQuality: selectedQuality, availabilityData: data)
            PlayerMetricsLog.logger.info(
                "piliPlusStyleStartupSelection bvid=\(bvid, privacy: .public) cid=\(cid, privacy: .public) requested=\(requestedQuality, privacy: .public) query=\(queryQuality, privacy: .public) selected=\(selectedQuality, privacy: .public) requests=\(requestCount, privacy: .public) codec=automatic"
            )
            return data
        } catch {
            guard !Task.isCancelled else { throw error }
            recordDiagnostic(
                result: "failure",
                selectedQuality: (rescueAttempt ?? baseAttempt)?.data.flatMap {
                    Self.startupCandidateQuality(in: $0, requestedQuality: requestedQuality)
                }, availabilityData: (rescueAttempt ?? baseAttempt)?.data, error: error)
            throw error
        }
    }
    private func fetchPiliPlusWBIQualityAttempt(bvid: String, cid: Int, queryQuality: Int, requestedQuality: Int,
        keys: WBIKeys, context: PlaybackAPIRequestContext) async -> PiliPlusWBIQualityAttempt {
        let requestStart = CACurrentMediaTime()
        var diagnosticData: PlayURLData?
        var selectionElapsed: Double?
        var responseDiagnostic: String?
        do {
            let requestTask = Task<BiliResponse<PlayURLData>, Error>(priority: .userInitiated) { [self] in
                let query = Self.piliPlusStylePlayURLQuery(
                    bvid: bvid, cid: cid, qn: queryQuality, tryLook: !context.isLoggedIn)
                return try await get(
                    base: baseURL, path: "/x/player/wbi/playurl", query: WBISigner.sign(query, keys: keys),
                    referer: "https://www.bilibili.com/video/\(BiliVideoID.canonicalPlayableID(bvid))",
                    userAgent: userAgent(for: .web), cookieHeader: context.cookieHeader,
                    cachePolicy: .reloadIgnoringLocalCacheData, priority: URLSessionTask.highPriority)
            }
            defer { requestTask.cancel() }
            let response = try await Self.awaitSharedTask(requestTask)
            responseDiagnostic = Self.piliPlusWBIResponseDiagnosticMessage(
                queryQuality: queryQuality, response: response, isLoggedIn: context.isLoggedIn,
                hasSESSDATA: Self.cookieValue(named: "SESSDATA", in: context.cookieHeader) != nil,
                hasDedeUserID: Self.cookieValue(named: "DedeUserID", in: context.cookieHeader) != nil,
                hasAccessKey: context.appAccessKey?.isEmpty == false,
                accountPurposeEnabled: context.isAccountPurposeEnabled)
            diagnosticData = response.payload
            let data = try requirePlayURLData(response, requirePlayablePayload: true)
            diagnosticData = data
            let selectionStart = CACurrentMediaTime()
            let selectedQuality = Self.startupCandidateQuality(in: data, requestedQuality: requestedQuality)
            selectionElapsed = PlayerMetricsLog.elapsedMilliseconds(since: selectionStart)
            guard let selectedQuality else {
                throw TargetQualityUnavailableError(
                    requestedQuality: requestedQuality, fallbackQuality: nil, fallbackData: data)
            }
            guard Self.canUsePiliPlusCompatibilityResponse(data, requestedQuality: requestedQuality) else {
                throw TargetQualityUnavailableError(
                    requestedQuality: requestedQuality, fallbackQuality: selectedQuality, fallbackData: data)
            }
            return PiliPlusWBIQualityAttempt(queryQuality: queryQuality, selectedQuality: selectedQuality, data: data,
                elapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: requestStart),
                selectionElapsedMilliseconds: selectionElapsed, responseDiagnostic: responseDiagnostic, error: nil)
        } catch {
            return PiliPlusWBIQualityAttempt(queryQuality: queryQuality, selectedQuality: nil, data: diagnosticData,
                elapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: requestStart),
                selectionElapsedMilliseconds: selectionElapsed, responseDiagnostic: responseDiagnostic, error: error)
        }
    }
    nonisolated static func piliPlusWBIResponseDiagnosticMessage(
        queryQuality: Int, response: BiliResponse<PlayURLData>, isLoggedIn: Bool, hasSESSDATA: Bool,
        hasDedeUserID: Bool, hasAccessKey: Bool, accountPurposeEnabled: Bool) -> String {
        func bit(_ value: Bool) -> Int { value ? 1 : 0 }
        let payload = response.payload
        return ["q\(queryQuality)", "outer\(response.code)", "inner\(payload?.code.map(String.init) ?? "-")",
            "payload\(bit(payload != nil))", "dashV\(payload?.dash?.video?.count ?? 0)",
            "dashA\(payload?.dash?.audio?.count ?? 0)", "durl\(payload?.durl?.count ?? 0)",
            "accept\(payload?.acceptQuality?.count ?? 0)", "support\(payload?.supportFormats?.count ?? 0)",
            "loggedIn\(bit(isLoggedIn))", "sess\(bit(hasSESSDATA))", "dede\(bit(hasDedeUserID))",
            "access\(bit(hasAccessKey))", "purpose\(bit(accountPurposeEnabled))"].joined(separator: ":")
    }
    nonisolated static func piliPlusStylePlayURLDiagnosticMessage(
        result: String, requestedQuality: Int, queryQuality: Int? = nil, selectedQuality: Int?, requests: Int,
        keysElapsedMilliseconds: Double?, requestElapsedMilliseconds: Double?, selectionElapsedMilliseconds: Double?,
        totalElapsedMilliseconds: Double, routeHint: StartupWBIRouteHint? = nil, availabilityData: PlayURLData? = nil,
        targetResponseDiagnostic: String? = nil, rescueQueryQuality: Int? = nil,
        rescueRequestElapsedMilliseconds: Double? = nil, rescueResponseDiagnostic: String? = nil, error: Error? = nil
    ) -> String {
        let duration = { (ms: Double?) in ms.map { "\(Int($0.rounded()))ms" } ?? "-" }
        var parts = ["piliPlusStylePlayURL", "result=\(result)",
            "route=\(rescueQueryQuality == nil ? "baseQualityWBI" : "baseThenRescueWBI")",
            "strategy=\(PiliPlusStylePlayURLSelectionExperiment.currentStrategyKey)", "target=\(requestedQuality)",
            "queryQ=\(queryQuality ?? requestedQuality)", "routeHint=\(routeHint?.rawValue ?? "none")",
            "selected=\(selectedQuality.map(String.init) ?? "-")", "requests=\(requests)",
            "keys=\(duration(keysElapsedMilliseconds))", "request=\(duration(requestElapsedMilliseconds))",
            "selection=\(duration(selectionElapsedMilliseconds))", "total=\(duration(totalElapsedMilliseconds))"]
        if let availabilityData { parts.append(availabilityData.targetQualityAvailabilitySummary(requestedQuality)) }
        if let targetResponseDiagnostic { parts.append("baseResponse=\(targetResponseDiagnostic)") }
        if let rescueQueryQuality {
            parts.append("rescueQ=\(rescueQueryQuality)")
            parts.append("rescue=\(duration(rescueRequestElapsedMilliseconds))")
        }
        if let rescueResponseDiagnostic { parts.append("rescueResponse=\(rescueResponseDiagnostic)") }
        if let error { parts.append("reason=\(sanitizedPiliPlusStylePlayURLError(error))") }
        return parts.joined(separator: " ")
    }
    nonisolated static func piliPlusStartupFallbackDiagnosticMessage(
        result: String, route: String, requestedQuality: Int, selectedQuality: Int?, legacyResult: String,
        legacyElapsedMilliseconds: Double?, standardWBIResult: String = "notStarted", standardWBIQuality: Int? = nil,
        standardWBIElapsedMilliseconds: Double? = nil, webpageElapsedMilliseconds: Double?,
        totalElapsedMilliseconds: Double, legacyError: Error? = nil, standardWBIError: Error? = nil,
        webpageError: Error? = nil) -> String {
        let duration = { (ms: Double?) in ms.map { "\(Int($0.rounded()))ms" } ?? "-" }
        var parts = ["piliPlusFallback", "result=\(result)", "route=\(route)",
            "strategy=\(PiliPlusStylePlayURLSelectionExperiment.currentStrategyKey)", "target=\(requestedQuality)",
            "selected=\(selectedQuality.map(String.init) ?? "-")", "legacyResult=\(legacyResult)",
            "legacy=\(duration(legacyElapsedMilliseconds))", "wbiResult=\(standardWBIResult)",
            "wbiQ=\(standardWBIQuality.map(String.init) ?? "-")", "wbi=\(duration(standardWBIElapsedMilliseconds))",
            "webpage=\(duration(webpageElapsedMilliseconds))", "total=\(duration(totalElapsedMilliseconds))"]
        if let legacyError { parts.append("legacyReason=\(sanitizedPiliPlusStylePlayURLError(legacyError))") }
        if let standardWBIError { parts.append("wbiReason=\(sanitizedPiliPlusStylePlayURLError(standardWBIError))") }
        if let webpageError { parts.append("webpageReason=\(sanitizedPiliPlusStylePlayURLError(webpageError))") }
        return parts.joined(separator: " ")
    }
    nonisolated static func piliPlusPrimaryProbeQuality(requestedQuality: Int) -> Int {
        requestedQuality == 116 ? 112 : requestedQuality
    }
    nonisolated static func piliPlusCompatibilityRescueProbeQuality(requestedQuality: Int, baseQuality: Int) -> Int? {
        (requestedQuality > 80 && baseQuality > 80) ? 80 : nil
    }
    nonisolated static func shouldRescuePiliPlusWBI(after error: Error) -> Bool {
        if error is TargetQualityUnavailableError { return true }
        if case .emptyPlayURL = error as? BiliAPIError { return true }
        return false
    }
    nonisolated static func shouldRunPiliPlusCompatibilityRescueQuery(
        after error: Error, rescueQuality: Int
    ) -> Bool {
        guard shouldRescuePiliPlusWBI(after: error) else { return false }
        if let unavailable = error as? TargetQualityUnavailableError,
            let fallbackQuality = unavailable.fallbackQuality,
            unavailable.fallbackData?.hasPlayableStreamPayload == true,
            fallbackQuality >= rescueQuality
        {
            return false
        }
        return true
    }
    private nonisolated static func sanitizedPiliPlusStylePlayURLError(_ error: Error) -> String {
        if error is TargetQualityUnavailableError { return "targetQualityUnavailable" }
        if let error = error as? BiliAPIError {
            switch error {
            case .invalidURL: return "invalidURL"
            case .emptyData: return "emptyData"
            case .api(let code, _): return "api\(code)"
            case .missingPayload: return "missingPayload"
            case .missingSESSDATA: return "missingSESSDATA"
            case .missingCSRF: return "missingCSRF"
            case .emptyPlayURL: return "emptyPlayURL"
            case .unsupportedHardwarePlayback: return "unsupportedHardwarePlayback"
            }
        }
        if let error = error as? URLError { return "url\(error.errorCode)" }
        return String(describing: type(of: error)).replacingOccurrences(of: " ", with: "_")
    }
    // MARK: - Webpage PlayInfo & Hedge
    func fetchWebPagePlayURL(bvid: String, cid: Int, page: Int? = nil, preferredQuality: Int? = nil) async throws
        -> PlayURLData {
        let stageStart = CACurrentMediaTime()
        let referer = "https://www.bilibili.com/video/\(bvid)"
        let snapshot = await requestSnapshot(purpose: .playback)
        let requestedQuality = preferredQuality ?? snapshot.effectivePreferredVideoQuality ?? 112
        let data = try await runCachedPlayURLStage(
            "webpagePlayInfo", bvid: bvid, cid: cid, qn: requestedQuality,
            cookieMode: "auth-webpage-\(snapshot.playbackStreamSourcePreference.cachePlatform)",
            credentialVersion: snapshot.playbackCredentialVersion, start: stageStart
        ) { [self] in
            try await fetchWebPagePlayInfo(
                bvid: bvid, page: page, referer: referer, cookieHeader: snapshot.cookieHeader)
        }
        logPlayURLStage("webpagePlayInfo", bvid: bvid, cid: cid, start: stageStart, data: data)
        return await applyingConfiguredHistoryAccount(to: data, playbackUserMID: snapshot.currentUserMID)
    }
    func fetchWebPagePlayInfo(bvid: String, page: Int?, referer: String, cookieHeader: String?) async throws
        -> PlayURLData {
        let canonicalID = BiliVideoID.canonicalPlayableID(bvid)
        guard var components = URLComponents(string: "https://www.bilibili.com/video/\(canonicalID)/") else {
            throw BiliAPIError.invalidURL
        }
        if let page, page > 1 { components.queryItems = [URLQueryItem(name: "p", value: String(page))] }
        guard let url = components.url else { throw BiliAPIError.invalidURL }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        let resolvedCookieHeader: String
        if let cookieHeader {
            resolvedCookieHeader = cookieHeader
        } else { resolvedCookieHeader = await transportRequestContext().cookieHeader }
        for header in BiliURLSessionFactory.apiHeaders(
            referer: referer, userAgent: Self.webUserAgent, cookieHeader: resolvedCookieHeader) {
            request.setValue(header.value, forHTTPHeaderField: header.key)
        }
        func extractPlayInfo(from data: Data) throws -> String {
            guard !data.isEmpty else { throw BiliAPIError.emptyData }
            guard let html = String(data: data, encoding: .utf8),
                let extractedJSON = Self.extractWebPagePlayInfoJSON(from: html)
            else { throw BiliAPIError.missingPayload }
            return extractedJSON
        }
        let json: String
        if PiliPlusStylePlayURLSelectionExperiment.stored() {
            let streamStart = CACurrentMediaTime()
            do {
                let result = try await webPagePlayInfoStreamFetch(request, URLSessionTask.highPriority)
                if let extractedJSON = result.json {
                    json = extractedJSON
                    await recordStartupSchedulerMessage(
                        Self.piliPlusWebpageStreamDiagnosticMessage(
                            mode: "incremental", receivedBytes: result.receivedByteCount,
                            expectedBytes: result.expectedByteCount,
                            elapsedMilliseconds: Double(result.elapsedMilliseconds)), bvid: bvid)
                } else if let data = result.fullPageData, !data.isEmpty,
                    let extractedJSON = try? extractPlayInfo(from: data) {
                    json = extractedJSON
                    await recordStartupSchedulerMessage(
                        Self.piliPlusWebpageStreamDiagnosticMessage(
                            mode: "completedPage", receivedBytes: result.receivedByteCount,
                            expectedBytes: result.expectedByteCount,
                            elapsedMilliseconds: Double(result.elapsedMilliseconds)), bvid: bvid)
                } else { throw result.receivedByteCount == 0 ? BiliAPIError.emptyData : BiliAPIError.missingPayload }
            } catch {
                if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
                    throw error
                }
                let fallbackReason =
                    (error as? URLError).map { "network.\($0.code.rawValue)" }
                    ?? Self.startupWBIHealthFailureReason(for: error) ?? String(describing: type(of: error))
                let (data, response) = try await data(for: request, priority: URLSessionTask.highPriority)
                json = try extractPlayInfo(from: data)
                await recordStartupSchedulerMessage(
                    Self.piliPlusWebpageStreamDiagnosticMessage(
                        mode: "fullPageFallback", receivedBytes: data.count,
                        expectedBytes: response.expectedContentLength > 0 ? response.expectedContentLength : nil,
                        elapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: streamStart),
                        fallbackReason: fallbackReason), bvid: bvid)
            }
        } else {
            json = try extractPlayInfo(from: try await data(for: request, priority: URLSessionTask.highPriority).0)
        }
        let response: BiliResponse<PlayURLData> = try await Self.decode(
            Data(json.utf8), priority: URLSessionTask.highPriority)
        return try requirePlayURLData(response, requirePlayablePayload: true)
    }
    func fetchAnonymousPlayURLMetadata(bvid: String, cid: Int, referer: String, query: [String: String],
        streamSource: PlaybackStreamSourcePreference) async throws -> PlayURLData {
        let response: BiliResponse<PlayURLData> = try await get(
            base: baseURL, path: "/x/player/playurl", query: query, referer: referer,
            userAgent: userAgent(for: streamSource), cookieHeader: await anonymousCookieHeader(purpose: .playback),
            cachePolicy: .reloadIgnoringLocalCacheData)
        return try requirePlayURLData(response)
    }
    private static func extractWebPagePlayInfoJSON(from html: String) -> String? {
        for marker in ["window.__playinfo__=", "window.__playinfo__ =", "__playinfo__="] {
            if let range = html.range(of: marker), let json = extractBalancedJSONObject(from: html[range.upperBound...])
            { return json }
        }
        return nil
    }
    static func extractBalancedJSONObject(from source: Substring) -> String? {
        guard let start = source.firstIndex(of: "{") else { return nil }
        var depth = 0
        var inString = false
        var isEscaped = false
        for index in source[start...].indices {
            let ch = source[index]
            if inString {
                if isEscaped { isEscaped = false } else if ch == "\\" { isEscaped = true }
                else if ch == "\"" { inString = false }
                continue
            }
            if ch == "\"" {
                inString = true
            } else if ch == "{" {
                depth += 1
            } else if ch == "}" {
                depth -= 1
                if depth == 0 { return String(source[start...index]) }
            }
        }
        return nil
    }
    func makePiliPlusWebpageHedge(bvid: String, page: Int?, delayNanoseconds: UInt64) -> PiliPlusWebpageHedge {
        let scheduledAt = CACurrentMediaTime()
        let delayMilliseconds = Double(delayNanoseconds) / 1_000_000
        let delayGate = PiliPlusWebpageHedgeDelayGate()
        let task = Task<PlayURLData, Error>(priority: .userInitiated) { [self] in
            if delayNanoseconds > 0 {
                do { try await delayGate.wait(nanoseconds: delayNanoseconds) } catch {
                    await recordStartupSchedulerMessage(
                        Self.piliPlusWebpageHedgeDiagnosticMessage(
                            event: "webpageHedgeCancelled", delayMilliseconds: delayMilliseconds,
                            elapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: scheduledAt),
                            phase: "beforeStart"), bvid: bvid)
                    throw error
                }
            }
            let requestStart = CACurrentMediaTime()
            await recordStartupSchedulerMessage(
                Self.piliPlusWebpageHedgeDiagnosticMessage(
                    event: "webpageHedgeStart", delayMilliseconds: delayMilliseconds,
                    elapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: scheduledAt)), bvid: bvid)
            do {
                try Task.checkCancellation()
                let snapshot = await requestSnapshot(purpose: .playback)
                let canonicalID = BiliVideoID.canonicalPlayableID(bvid)
                let raw = try await fetchWebPagePlayInfo(bvid: canonicalID, page: page,
                    referer: "https://www.bilibili.com/video/\(canonicalID)", cookieHeader: snapshot.cookieHeader)
                let data = await applyingConfiguredHistoryAccount(to: raw, playbackUserMID: snapshot.currentUserMID)
                await recordStartupSchedulerMessage(
                    Self.piliPlusWebpageHedgeDiagnosticMessage(
                        event: "webpageHedgeReady", delayMilliseconds: delayMilliseconds,
                        elapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: scheduledAt)), bvid: bvid)
                return data
            } catch {
                let isCancellation =
                    Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled
                await recordStartupSchedulerMessage(
                    Self.piliPlusWebpageHedgeDiagnosticMessage(
                        event: isCancellation ? "webpageHedgeCancelled" : "webpageHedgeFailed",
                        delayMilliseconds: delayMilliseconds,
                        elapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: scheduledAt),
                        phase: isCancellation ? "inFlight" : "request",
                        requestElapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: requestStart)),
                    bvid: bvid)
                throw error
            }
        }
        return PiliPlusWebpageHedge(
            scheduledAt: scheduledAt, delayNanoseconds: delayNanoseconds, delayGate: delayGate, task: task)
    }
    func fetchPiliPlusStyleStartupFallbackPlayURL(bvid: String, cid: Int, page: Int?, requestedQuality: Int,
        webpageHedge: PiliPlusWebpageHedge? = nil) async throws -> PlayURLData {
        _ = cid
        let hedge = webpageHedge ?? makePiliPlusWebpageHedge(bvid: bvid, page: page, delayNanoseconds: 0)
        await hedge.triggerImmediately()
        let webpageStart = hedge.scheduledAt
        let webpageTask = hedge.task
        defer { webpageTask.cancel() }
        do {
            let webpageData = try await Self.awaitSharedTask(webpageTask)
            await recordStartupSchedulerMessage(
                Self.piliPlusWebpageHedgeDiagnosticMessage(
                    event: "webpageHedgeWon", delayMilliseconds: Double(hedge.delayNanoseconds) / 1_000_000,
                    elapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: webpageStart)), bvid: bvid)
            let elapsed = PlayerMetricsLog.elapsedMilliseconds(since: webpageStart)
            await recordStartupSchedulerMessage(
                Self.piliPlusStartupFallbackDiagnosticMessage(
                    result: "success", route: "webpage", requestedQuality: requestedQuality,
                    selectedQuality: Self.startupCandidateQuality(in: webpageData, requestedQuality: requestedQuality),
                    legacyResult: "skipped", legacyElapsedMilliseconds: nil, webpageElapsedMilliseconds: elapsed,
                    totalElapsedMilliseconds: elapsed), bvid: bvid)
            return webpageData
        } catch {
            guard !Task.isCancelled else { throw error }
            let elapsed = PlayerMetricsLog.elapsedMilliseconds(since: webpageStart)
            await recordStartupSchedulerMessage(
                Self.piliPlusStartupFallbackDiagnosticMessage(
                    result: "failure", route: "webpage", requestedQuality: requestedQuality, selectedQuality: nil,
                    legacyResult: "skipped", legacyElapsedMilliseconds: nil, webpageElapsedMilliseconds: elapsed,
                    totalElapsedMilliseconds: elapsed, webpageError: error), bvid: bvid)
            throw error
        }
    }
    nonisolated static func piliPlusWebpageHedgeDiagnosticMessage(
        event: String, delayMilliseconds: Double, elapsedMilliseconds: Double, phase: String? = nil,
        requestElapsedMilliseconds: Double? = nil) -> String {
        var parts = ["piliPlusWebpageHedge", "event=\(event)",
            "strategy=\(PiliPlusStylePlayURLSelectionExperiment.currentStrategyKey)",
            "delay=\(Int(delayMilliseconds.rounded()))ms", "elapsed=\(Int(elapsedMilliseconds.rounded()))ms"]
        if let phase { parts.append("phase=\(phase)") }
        if let requestElapsedMilliseconds { parts.append("request=\(Int(requestElapsedMilliseconds.rounded()))ms") }
        return parts.joined(separator: " ")
    }
    nonisolated static func piliPlusWebpageStreamDiagnosticMessage(
        mode: String, receivedBytes: Int, expectedBytes: Int64?, elapsedMilliseconds: Double,
        fallbackReason: String? = nil) -> String {
        var parts = ["piliPlusWebpageStream", "mode=\(mode)",
            "strategy=\(PiliPlusStylePlayURLSelectionExperiment.currentStrategyKey)", "received=\(receivedBytes)",
            "expected=\(expectedBytes.map(String.init) ?? "-")", "elapsed=\(Int(elapsedMilliseconds.rounded()))ms"]
        if let expectedBytes, expectedBytes > Int64(receivedBytes) {
            parts.append("saved=\(expectedBytes - Int64(receivedBytes))")
        }
        if let fallbackReason { parts.append("fallbackReason=\(fallbackReason)") }
        return parts.joined(separator: " ")
    }
}
