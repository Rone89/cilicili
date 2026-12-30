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
    let anonymous1080PEnabled: Bool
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

extension BiliAPIClient {
    private static let historyLogger = Logger(subsystem: "cc.bili", category: "History")
    private static let videoTagsLogger = Logger(subsystem: "cc.bili", category: "VideoTags")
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
            cachePolicy: .useProtocolCachePolicy,
            responseCachePolicy: .short)
        try response.checkCode()
        return response.payload ?? []
    }
    func fetchVideoTags(videoID: String, cid: Int64? = nil) async -> [VideoTag]? {
        guard let normalizedID = videoID.trimmedNil, !Task.isCancelled else { return nil }
        let idParam: (key: String, value: String)
        if normalizedID.allSatisfy({ $0.isASCII && $0.isNumber }) {
            guard let aid = Int(normalizedID), aid > 0 else { return nil }
            idParam = BiliVideoID.webViewIdentifierQueryItem(for: "av\(aid)")
        } else {
            idParam = BiliVideoID.webViewIdentifierQueryItem(for: normalizedID)
        }
        guard let paramValue = idParam.value.trimmedNil else { return nil }
        if idParam.key == "bvid" {
            let lower = paramValue.lowercased()
            guard !lower.hasPrefix("av"), !lower.hasPrefix("ep"), !lower.hasPrefix("ss") else { return nil }
        }
        var query = [idParam.key: paramValue]
        if let cid, cid > 0 { query["cid"] = String(cid) }
        let refererID = idParam.key == "aid" ? "av\(paramValue)" : paramValue
        do {
            let context = await videoContentRequestContext()
            let response: BiliResponse<[VideoTag]> = try await get(
                base: baseURL, path: "/x/web-interface/view/detail/tag", query: query,
                referer: "https://www.bilibili.com/video/\(refererID)", userAgent: Self.webUserAgent,
                cookieHeader: context.cookieHeader, cachePolicy: .useProtocolCachePolicy,
                responseCachePolicy: .detail)
            guard !Task.isCancelled, response.code == 0 else { return nil }
            let rawTags = response.data ?? []
            var seenKeys = Set<String>()
            var result: [VideoTag] = []
            result.reserveCapacity(rawTags.count)
            for tag in rawTags {
                guard let trimmedName = tag.tagName.trimmedNil else { continue }
                let dedupKey: String
                if let tagID = tag.tagID, tagID > 0 {
                    dedupKey = "id:\(tagID)"
                } else {
                    dedupKey = "name:\(trimmedName.lowercased())"
                }
                guard seenKeys.insert(dedupKey).inserted else { continue }
                result.append(tag)
            }
            return result
        } catch {
            if !Task.isCancelled {
                Self.videoTagsLogger.debug(
                    "fetchVideoTags failed id=\(normalizedID, privacy: .public) error=\(error.localizedDescription, privacy: .public)"
                )
            }
            return nil
        }
    }
    func fetchVideoTags(bvid: String, cid: Int64? = nil) async -> [VideoTag]? {
        await fetchVideoTags(videoID: bvid, cid: cid)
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
        let rawRequestedQuality = preferredQuality ?? context.effectivePreferredVideoQuality ?? qn
        let requestedQuality = Self.effectivePlaybackRequestedQuality(
            requestedQuality: rawRequestedQuality, isLoggedIn: context.isLoggedIn,
            anonymous1080PEnabled: context.anonymous1080PEnabled)
        let tryLook = Self.shouldUseTryLook(
            isLoggedIn: context.isLoggedIn, anonymous1080PEnabled: context.anonymous1080PEnabled)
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
                        "gaia_source": "pre-load", "isGaiaAvoided": "true", "web_location": "1315873"]
                    if tryLook { query["try_look"] = "1" }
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
                        PlayableFallbackDeadlineExperiment.allowsEarlyReturn(hasPlayableFallback: true)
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
        let historySnapshot = requestSnapshot(purpose: .historyRead)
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
}
