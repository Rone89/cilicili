import CoreGraphics
import Foundation
import OSLog
import QuartzCore

let dynamicUploaderWebUserAgent =
    "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/15.2 Safari/605.1.15"
let dynamicWebFeatures =
    "itemOpusStyle,listOnlyfans,opusBigCover,onlyfansVote,decorationCard,onlyfansAssetsV2,forwardListHidden,ugcDelete"
private let liveAPIURL = URL(string: "https://api.live.bilibili.com")!

/// Which recommendation cursor a request reads and advances. The portrait player (Issue #78) pages its own stream,
/// so it never resets or takes over the cursor the home feed is using.
nonisolated enum RecommendFeedCursorScope: String, Sendable {
    case home
    case portraitFeed
}

nonisolated struct AppRecommendHydrationPolicy: Equatable, Sendable {
    let candidateLimit, concurrencyLimit: Int
    static let normal = AppRecommendHydrationPolicy(candidateLimit: 12, concurrencyLimit: 4)
    static let conservative = AppRecommendHydrationPolicy(candidateLimit: 6, concurrencyLimit: 2)
    static func resolve(isConservativeNetwork: Bool) -> AppRecommendHydrationPolicy {
        isConservativeNetwork ? .conservative : .normal
    }
}

nonisolated enum DynamicFeedKind: String, CaseIterable, Hashable, Sendable {
    case all, video, pgc, article, up
    private var meta: (title: String, pageTitle: String, icon: String) {
        switch self {
        case .all: ("全部", "动态", "line.3.horizontal.decrease")
        case .video: ("投稿", "投稿", "play.rectangle")
        case .pgc: ("番剧", "番剧", "tv")
        case .article: ("专栏", "专栏", "doc.richtext")
        case .up: ("UP", "UP", "person.crop.circle")
        }
    }
    var title: String { meta.title }
    var pageTitle: String { meta.pageTitle }
    var systemImage: String { meta.icon }
    static let defaultOrder: [DynamicFeedKind] = allCases
    static func normalizedVisibleKinds(_ stored: [String]?) -> [DynamicFeedKind] {
        guard let stored, !stored.isEmpty else { return defaultOrder }
        var seen = Set<DynamicFeedKind>()
        let kinds = stored.compactMap { raw -> DynamicFeedKind? in
            guard let kind = DynamicFeedKind(rawValue: raw), seen.insert(kind).inserted else { return nil }
            return kind
        }
        return kinds.isEmpty ? defaultOrder : kinds
    }
    func includes(_ item: DynamicFeedItem) -> Bool {
        switch self {
        case .all, .up, .article: true
        case .video: item.type == "DYNAMIC_TYPE_AV" && item.archive != nil && item.original == nil
        case .pgc: item.pgc != nil && item.original == nil
        }
    }
}

nonisolated struct LiveDanmakuPostRequest: Equatable, Sendable {
    let roomID: Int
    let message: String
    let mode: DanmakuSendMode
    let fontSize: DanmakuSendFontSize
    let colorRGB: UInt32
    let bubble: Int

    init(
        roomID: Int,
        message: String,
        mode: DanmakuSendMode = .scroll,
        fontSize: DanmakuSendFontSize = .standard,
        colorRGB: UInt32 = DanmakuSendStylePreference.defaultColorRGB,
        bubble: Int = 0
    ) {
        self.roomID = roomID
        self.message = message
        self.mode = mode
        self.fontSize = fontSize
        self.colorRGB = colorRGB & 0xFF_FF_FF
        self.bubble = bubble
    }

    func formFields(csrf: String, rndSeconds: Int64) -> [String: String] {
        [
            "roomid": String(roomID),
            "msg": message,
            "rnd": String(rndSeconds),
            "fontsize": String(fontSize.rawValue),
            "color": String(colorRGB & 0xFF_FF_FF),
            "mode": String(mode.rawValue),
            "bubble": String(bubble),
            "csrf": csrf,
            "csrf_token": csrf,
        ]
    }
}

nonisolated struct LiveDanmakuPostResponse: Decodable, Sendable {}

nonisolated struct LiveDanmakuClientContext: Sendable {
    let uid: Int
    let buvid, cookieHeader: String
    let headers: [String: String]
}

nonisolated private struct LiveStreamAttemptOutcome {
    let stageName: String
    let candidates: [LiveStreamURLCandidate]
    let qualities: [LiveStreamQuality]
    let elapsedMilliseconds: Double
}

extension BiliAPIClient {
    private static let appRecommendProfiles: [BiliAppSigner.Profile] = [.androidHD, .androidPhone]
    private static let appStoryRecommendProfiles: [BiliAppSigner.Profile] = [.androidPhone, .androidHD]
    private static let primaryAppRecommendProfile: BiliAppSigner.Profile = .androidHD
    private static let recommendLogger = Logger(subsystem: "cc.bili", category: "HomeRecommend")
    private struct RecommendFallbackContext {
        let fromSource: HomeRecommendFeedSourcePreference
        let reason: String
        let errorMessage: String?
    }
    private struct RecommendAuthDiagnostics {
        let mode: String
        let isLoggedIn, hasSESSDATA, hasAccessKey, hasDedeUserID, hasBuvid, hasBuvidFP: Bool
    }
    func homeRecommendTask(for key: String) async -> Task<[VideoItem], Error>? { await state.videoListTask(for: key) }
    func setHomeRecommendTask(_ task: Task<[VideoItem], Error>, for key: String) async {
        await state.setVideoListTask(task, for: key)
    }
    func clearHomeRecommendTask(for key: String) async { await state.clearVideoListTask(for: key) }
    func clearHomeRecommendState() async { await state.clearHomeRecommendState() }
    func homeRecommendAppFeedIndex(defaulting defaultIndex: Int, scope: RecommendFeedCursorScope = .home) async
        -> Int
    {
        await state.appRecommendFeedIndex(defaulting: defaultIndex, scope: scope)
    }
    func setHomeRecommendAppFeedIndex(_ index: Int?, scope: RecommendFeedCursorScope = .home) async {
        await state.setAppRecommendFeedIndex(index, scope: scope)
    }
    func homeRecommendGuestModeCookieHeader() async -> String? {
        let context = await transportRequestContext()
        return context.guestModeEnabled ? context.anonymousCookieHeader : nil
    }
    func resetHomeRecommendState() async { await clearHomeRecommendState() }
    func prewarmInitialRecommendFeed() async {
        let context = await homeRecommendRequestContext()
        guard !(context.feedSource.usesWebWBIRecommendEndpoint && context.guestModeEnabled) else { return }
        guard let videos = try? await fetchRecommendFeed(
            freshIndex: 0, limit: nil, isPrewarm: true, cursorScope: .home, isPullRefresh: true),
            !videos.isEmpty
        else { return }
        let conservative = PlaybackEnvironment.current.shouldPreferConservativePlayback
        let prefetchCount = conservative ? 4 : 8
        let coverSources: [RemoteImageSource] = videos.prefix(prefetchCount).compactMap { video in
            guard let normalized = video.pic?.normalizedBiliURL(),
                let thumbURL = URL(string: normalized.biliCoverThumbnailURL(width: 480, height: 270))
            else { return nil }
            return RemoteImageSource(url: thumbURL, fallbackURL: URL(string: normalized))
        }
        guard !coverSources.isEmpty else { return }
        Task(priority: .userInitiated) {
            await RemoteImageCache.shared.prefetch(
                coverSources, targetPixelSize: 480, maximumConcurrentLoads: conservative ? 2 : 6)
        }
    }
    func fetchRecommendFeed(
        freshIndex: Int = 0, limit: Int? = nil, cursorScope: RecommendFeedCursorScope = .home,
        isPullRefresh: Bool? = nil
    ) async throws -> [VideoItem] {
        try await fetchRecommendFeed(
            freshIndex: freshIndex, limit: limit, isPrewarm: false, cursorScope: cursorScope,
            isPullRefresh: isPullRefresh ?? (freshIndex == 0))
    }
    private func fetchRecommendFeed(
        freshIndex: Int, limit: Int?, isPrewarm: Bool, cursorScope: RecommendFeedCursorScope,
        isPullRefresh: Bool
    ) async throws -> [VideoItem] {
        let context = await homeRecommendRequestContext()
        let feedSource = context.feedSource
        let requestLimit = Self.normalizedRecommendLimit(limit)
        var taskKeyParts = ["recommend", feedSource.rawValue, "idx-\(freshIndex)",
            "pull-\(isPullRefresh ? "1" : "0")", "limit-\(requestLimit.map(String.init) ?? "default")",
            "guest-\(context.guestModeEnabled ? "1" : "0")", "identity-\(context.identityKey)",
            "accessKey-\(context.appAccessKey == nil ? "0" : "1")"]
        // A separate stream never joins a home request in flight or takes the home feed's prewarmed page.
        if cursorScope != .home { taskKeyParts.append("scope-\(cursorScope.rawValue)") }
        let taskKey = taskKeyParts.joined(separator: "|")
        if isPrewarm {
            if await homeRecommendTask(for: taskKey) != nil { return [] }
        } else {
            switch await state.claimPrewarmOrActiveRecommendTask(
                for: taskKey, allowPrewarmHandoff: freshIndex == 0 && requestLimit == nil && cursorScope == .home) {
            case .prewarmedVideos(let videos): return videos
            case .inFlightTask(let task): return try await task.value
            case .none: break
            }
        }
        let task = Task<[VideoItem], Error>(priority: .userInitiated) { [self] in
            switch feedSource {
            case .web, .desktop:
                let isDesktop = feedSource == .desktop
                let videos = try await fetchWebRecommendFeed(
                    freshIndex: freshIndex, limit: requestLimit, desktop: isDesktop, isPullRefresh: isPullRefresh)
                Self.recommendLogger.info(
                    "source=\(feedSource.rawValue, privacy: .public) endpoint=/x/web-interface/wbi/index/top/feed/rcmd freshIndex=\(freshIndex, privacy: .public) limit=\(requestLimit ?? 0, privacy: .public) count=\(videos.count, privacy: .public)"
                )
                return videos
            case .app:
                if context.isLoggedIn && !context.guestModeEnabled && (context.appAccessKey?.isEmpty != false) {
                    Self.recommendLogger.info(
                        "source=app fallback=web reason=missing-access-key freshIndex=\(freshIndex, privacy: .public)"
                    )
                    let fallbackContext = RecommendFallbackContext(
                        fromSource: .app, reason: "missing-access-key", errorMessage: nil)
                    let fallbackFreshIndex = await state.nextAppFallbackWebFreshIndex(
                        for: freshIndex, scope: cursorScope)
                    return try await fetchWebRecommendFeed(
                        freshIndex: fallbackFreshIndex, limit: requestLimit, desktop: false,
                        isPullRefresh: isPullRefresh, fallbackContext: fallbackContext)
                }
                let fallbackContext: RecommendFallbackContext
                do {
                    let videos = try await fetchAppRecommendFeed(
                        freshIndex: freshIndex, limit: requestLimit, cursorScope: cursorScope,
                        isPullRefresh: isPullRefresh)
                    if !videos.isEmpty {
                        Self.recommendLogger.info(
                            "source=app primaryProfile=\(Self.primaryAppRecommendProfile.displayName, privacy: .public) signed=1 endpoint=/x/v2/feed/index host=app.bilibili.com freshIndex=\(freshIndex, privacy: .public) pull=\(isPullRefresh ? "true" : "false", privacy: .public) limit=\(requestLimit ?? 0, privacy: .public) count=\(videos.count, privacy: .public)"
                        )
                        return videos
                    }
                    Self.recommendLogger.error(
                        "source=app fallback=web reason=empty primaryProfile=\(Self.primaryAppRecommendProfile.displayName, privacy: .public) freshIndex=\(freshIndex, privacy: .public)"
                    )
                    fallbackContext = RecommendFallbackContext(fromSource: .app, reason: "app-empty", errorMessage: nil)
                } catch {
                    Self.recommendLogger.error(
                        "source=app fallback=web reason=error primaryProfile=\(Self.primaryAppRecommendProfile.displayName, privacy: .public) freshIndex=\(freshIndex, privacy: .public) error=\(error.localizedDescription, privacy: .public)"
                    )
                    fallbackContext = RecommendFallbackContext(
                        fromSource: .app, reason: "app-error", errorMessage: error.localizedDescription)
                }
                let fallbackFreshIndex = await state.nextAppFallbackWebFreshIndex(for: freshIndex, scope: cursorScope)
                let fallbackVideos = try await fetchWebRecommendFeed(
                    freshIndex: fallbackFreshIndex, limit: requestLimit, desktop: false, isPullRefresh: isPullRefresh,
                    fallbackContext: fallbackContext)
                Self.recommendLogger.info(
                    "source=web fallbackFrom=app endpoint=/x/web-interface/wbi/index/top/feed/rcmd freshIndex=\(freshIndex, privacy: .public) count=\(fallbackVideos.count, privacy: .public)"
                )
                return fallbackVideos
            }
        }
        await setHomeRecommendTask(task, for: taskKey)
        do {
            let videos = try await task.value
            if isPrewarm {
                await state.finishPrewarmRecommendTask(for: taskKey, videos: videos)
            } else { await clearHomeRecommendTask(for: taskKey) }
            return videos
        } catch {
            if isPrewarm {
                await state.failPrewarmRecommendTask(for: taskKey)
            } else { await clearHomeRecommendTask(for: taskKey) }
            throw error
        }
    }
    private func recordRecommendFailure(_ message: String?, requestID: UUID) {
        homeRecommendDiagnosticsStore.recordResponse(status: .failed, nextIndex: nil, nextIndexSource: nil,
            rawCount: nil, videoCardCount: nil, videoCount: nil, liveCardCount: nil, droppedCardCount: nil,
            recommendReasonCount: nil, errorMessage: message, requestID: requestID)
    }
    private func fetchWebRecommendFeed(
        freshIndex: Int, limit: Int?, desktop: Bool = false, isPullRefresh: Bool = false,
        fallbackContext: RecommendFallbackContext? = nil
    ) async throws -> [VideoItem] {
        let context = await homeRecommendRequestContext()
        let cookieHeader = context.guestModeEnabled ? context.anonymousCookieHeader : context.cookieHeader
        let authDiagnostics = Self.recommendAuthDiagnostics(
            cookieHeader: cookieHeader, accessKey: nil, isLoggedIn: context.isLoggedIn,
            guestModeEnabled: context.guestModeEnabled)
        let keys = try await fetchWBIKeys(priority: URLSessionTask.highPriority)
        let pageSize = desktop ? (Self.normalizedRecommendLimit(limit) ?? 30) : Self.recommendRequestPageSize(limit)
        let rawParams: [String: String] =
            desktop
            ? [
                "plat": "1",
                "feed_version": "V1",
                "ps": String(pageSize),
                "fresh_idx": String(freshIndex),
                "fresh_type": freshIndex == 0 ? "0" : (isPullRefresh ? "3" : "4"),
                "x_num": "3",
                "y_num": "4",
                "pc_wx_install": "0",
                "pc_wx_gm_install": "0",
            ]
            : [
                "version": "1", "homepage_ver": "1", "feed_version": "V8", "ps": String(pageSize),
                "fresh_idx": String(freshIndex), "brush": String(freshIndex), "fresh_idx_1h": String(freshIndex),
                "fresh_type": "4",
            ]
        let signed = WBISigner.sign(rawParams, keys: keys)
        let diagnosticsRequestID = UUID()
        let diagnosticsSource: HomeRecommendFeedSourcePreference = desktop ? .desktop : .web
        homeRecommendDiagnosticsStore.recordRequest(
            HomeRecommendDiagnosticsSnapshot(
                status: .requesting, source: diagnosticsSource, fallbackFromSource: fallbackContext?.fromSource,
                fallbackReason: fallbackContext?.reason, fallbackErrorMessage: fallbackContext?.errorMessage,
                fallbackAt: fallbackContext == nil ? nil : Date(), endpoint: "/x/web-interface/wbi/index/top/feed/rcmd",
                profile: desktop ? "desktop-wbi" : "web-wbi", authMode: authDiagnostics.mode,
                isLoggedIn: authDiagnostics.isLoggedIn, guestModeEnabled: context.guestModeEnabled,
                hasAccessKey: false, hasSESSDATA: authDiagnostics.hasSESSDATA,
                hasDedeUserID: authDiagnostics.hasDedeUserID, hasBuvid: authDiagnostics.hasBuvid,
                hasBuvidFP: authDiagnostics.hasBuvidFP, identityKey: context.identityKey, requestedIndex: freshIndex,
                nextIndex: nil, nextIndexSource: nil, fingerprintSource: nil, sessionSource: nil, appKeyHeader: nil,
                signedAppKey: nil, appVersion: nil, build: nil, network: nil, requestProfile: nil,
                requestStartedAt: Date(), responseFinishedAt: nil, rawCount: nil, videoCardCount: nil, videoCount: nil,
                liveCardCount: nil, droppedCardCount: nil, recommendReasonCount: nil, errorMessage: nil,
                requestID: diagnosticsRequestID))
        let response: BiliResponse<RecommendFeedData>
        do {
            response = try await get(base: baseURL, path: "/x/web-interface/wbi/index/top/feed/rcmd", query: signed,
                cookieHeader: cookieHeader, cachePolicy: .reloadIgnoringLocalCacheData,
                responseCachePolicy: nil, priority: URLSessionTask.highPriority)
        } catch {
            recordRecommendFailure(error.localizedDescription, requestID: diagnosticsRequestID)
            throw error
        }
        guard response.code == 0 else {
            recordRecommendFailure(response.displayMessage, requestID: diagnosticsRequestID)
            throw BiliAPIError.api(code: response.code, message: response.displayMessage)
        }
        let allVideos = response.payload?.feedItems.compactMap { $0.asVideoItem() } ?? []
        let videos = Self.limitedRecommendVideos(allVideos, limit: limit)
        let rawCount = response.payload?.feedItems.count ?? 0
        homeRecommendDiagnosticsStore.recordResponse(
            status: .succeeded, nextIndex: nil, nextIndexSource: nil, rawCount: rawCount,
            videoCardCount: response.payload?.feedItems.filter(\.isVideoCard).count ?? videos.count,
            videoCount: videos.count, liveCardCount: nil,
            droppedCardCount: max(0, (response.payload?.feedItems.count ?? allVideos.count) - allVideos.count),
            recommendReasonCount: videos.filter { $0.recommendReason?.isEmpty == false }.count,
            requestID: diagnosticsRequestID)
        return videos
    }
    private func fetchAppRecommendFeed(
        freshIndex: Int, limit: Int?, cursorScope: RecommendFeedCursorScope, isPullRefresh: Bool
    ) async throws -> [VideoItem] {
        let context = await homeRecommendRequestContext()
        let cookieHeader = context.guestModeEnabled ? context.anonymousCookieHeader : context.cookieHeader
        let accessKey = context.guestModeEnabled ? nil : context.appAccessKey
        let appBuvid = Self.appLoginBuvid()
        let authDiagnostics = Self.recommendAuthDiagnostics(
            cookieHeader: cookieHeader, accessKey: accessKey, isLoggedIn: context.isLoggedIn,
            guestModeEnabled: context.guestModeEnabled, appBuvid: appBuvid)
        let requestedIndex: Int
        if freshIndex <= 0 {
            await setHomeRecommendAppFeedIndex(nil, scope: cursorScope)
            requestedIndex = 0
        } else { requestedIndex = await homeRecommendAppFeedIndex(defaulting: freshIndex, scope: cursorScope) }
        var lastError: Error?
        for (attemptIndex, profile) in Self.appRecommendProfiles.enumerated() {
            do {
                let videos = try await fetchAppRecommendFeed(
                    requestedIndex: requestedIndex, cookieHeader: cookieHeader, accessKey: accessKey, limit: limit,
                    authDiagnostics: authDiagnostics, context: context, profile: profile,
                    fallbackProfile: attemptIndex == 0 ? nil : Self.appRecommendProfiles.first,
                    cursorScope: cursorScope, isPullRefresh: isPullRefresh)
                if !videos.isEmpty || attemptIndex == Self.appRecommendProfiles.count - 1 { return videos }
                Self.recommendLogger.error(
                    "source=app profileFallback reason=empty from=\(profile.displayName, privacy: .public) idx=\(requestedIndex, privacy: .public)"
                )
            } catch {
                lastError = error
                Self.recommendLogger.error(
                    "source=app profileFallback reason=error from=\(profile.displayName, privacy: .public) idx=\(requestedIndex, privacy: .public) error=\(error.localizedDescription, privacy: .public)"
                )
            }
        }
        throw lastError ?? BiliAPIError.missingPayload
    }
    private func fetchAppRecommendFeed(requestedIndex: Int, cookieHeader: String, accessKey: String?, limit: Int?,
        authDiagnostics: RecommendAuthDiagnostics, context: HomeRecommendRequestContext,
        profile: BiliAppSigner.Profile, fallbackProfile: BiliAppSigner.Profile?, cursorScope: RecommendFeedCursorScope,
        isPullRefresh: Bool
    ) async throws -> [VideoItem] {
        let query = Self.piliPlusStyleAppRecommendQuery(
            freshIndex: requestedIndex, accessKey: accessKey, profile: profile, isPullRefresh: isPullRefresh)
        let appBuvid = Self.appLoginBuvid()
        let headerContext = Self.piliPodStyleAppRecommendHeaders(
            cookieHeader: cookieHeader, profile: profile, appBuvid: appBuvid)
        let resolvedAppVersion =
            profile == .androidHD ? BiliAppSigner.Profile.androidLogin.appVersion : profile.appVersion
        let resolvedBuild = query["build"] ?? profile.build
        let diagnosticsRequestID = UUID()
        homeRecommendDiagnosticsStore.recordRequest(
            HomeRecommendDiagnosticsSnapshot(
                status: .requesting, source: .app, endpoint: "/x/v2/feed/index", profile: profile.displayName,
                authMode: authDiagnostics.mode, isLoggedIn: authDiagnostics.isLoggedIn,
                guestModeEnabled: context.guestModeEnabled, hasAccessKey: authDiagnostics.hasAccessKey,
                hasSESSDATA: authDiagnostics.hasSESSDATA, hasDedeUserID: authDiagnostics.hasDedeUserID,
                hasBuvid: authDiagnostics.hasBuvid, hasBuvidFP: authDiagnostics.hasBuvidFP,
                identityKey: context.identityKey, requestedIndex: requestedIndex, nextIndex: nil, nextIndexSource: nil,
                fingerprintSource: headerContext.fingerprintSource, sessionSource: headerContext.sessionSource,
                appKeyHeader: headerContext.appKeyHeader, signedAppKey: profile.appKey, appVersion: resolvedAppVersion,
                build: resolvedBuild, network: query["network"],
                requestProfile: Self.appRecommendRequestProfileSummary(
                    query: query, headerContext: headerContext, profile: profile, fallbackProfile: fallbackProfile),
                requestStartedAt: Date(), responseFinishedAt: nil, rawCount: nil, videoCardCount: nil, videoCount: nil,
                liveCardCount: nil, droppedCardCount: nil, recommendReasonCount: nil, errorMessage: nil,
                requestID: diagnosticsRequestID))
        Self.recommendLogger.info(
            "source=app request endpoint=/x/v2/feed/index host=app.bilibili.com profile=\(profile.displayName, privacy: .public) signed=1 auth=\(authDiagnostics.mode, privacy: .public) loggedIn=\(authDiagnostics.isLoggedIn, privacy: .public) hasAccessKey=\(authDiagnostics.hasAccessKey, privacy: .public) hasSESSDATA=\(authDiagnostics.hasSESSDATA, privacy: .public) hasDedeUserID=\(authDiagnostics.hasDedeUserID, privacy: .public) hasBuvid=\(authDiagnostics.hasBuvid, privacy: .public) hasBuvidFP=\(authDiagnostics.hasBuvidFP, privacy: .public) idx=\(requestedIndex, privacy: .public) pull=\(requestedIndex == 0 ? "true" : "false", privacy: .public) fp=\(headerContext.fingerprintSource, privacy: .public) session=\(headerContext.sessionSource, privacy: .public) cacheIdentity=\(context.identityKey, privacy: .public) trace=per-request cache=snapshot-bypassed"
        )
        let response: BiliResponse<RecommendFeedData>
        do {
            response = try await getAppSigned(
                base: appURL, path: "/x/v2/feed/index",
                query: BiliAppSigner.sign(query, profile: profile),
                userAgent: profile.userAgent, additionalHeaders: headerContext.headers,
                cachePolicy: .reloadIgnoringLocalCacheData, priority: URLSessionTask.highPriority)
        } catch {
            recordRecommendFailure(error.localizedDescription, requestID: diagnosticsRequestID)
            throw error
        }
        guard response.code == 0 else {
            recordRecommendFailure(response.displayMessage, requestID: diagnosticsRequestID)
            throw BiliAPIError.api(code: response.code, message: response.displayMessage)
        }
        guard let payload = response.payload else {
            homeRecommendDiagnosticsStore.recordResponse(
                status: .succeeded, nextIndex: nil, nextIndexSource: nil, rawCount: 0, videoCardCount: 0, videoCount: 0,
                liveCardCount: 0, droppedCardCount: 0, recommendReasonCount: 0, requestID: diagnosticsRequestID)
            return []
        }
        let allVideos = payload.feedItems.compactMap { $0.asVideoItem() }
        let videos = Self.limitedRecommendVideos(allVideos, limit: limit)
        let nextIndexResult = payload.appNextIndexResult(after: requestedIndex)
        let nextIndex = nextIndexResult.value
        let videoCardCount = payload.feedItems.filter(\.isVideoCard).count
        let liveCardCount = payload.feedItems.filter {
            ["live", "live_room", "live_room_rcmd"].contains($0.resolvedCardKind)
        }.count
        let droppedCardCount = max(0, payload.feedItems.count - videoCardCount)
        let recommendReasonCount = videos.filter { $0.recommendReason?.isEmpty == false }.count
        await setHomeRecommendAppFeedIndex(nextIndex, scope: cursorScope)
        homeRecommendDiagnosticsStore.recordResponse(status: .succeeded, nextIndex: nextIndex,
            nextIndexSource: nextIndexResult.source, rawCount: payload.feedItems.count, videoCardCount: videoCardCount,
            videoCount: videos.count, liveCardCount: liveCardCount, droppedCardCount: droppedCardCount,
            recommendReasonCount: recommendReasonCount, requestID: diagnosticsRequestID)
        Self.recommendLogger.info(
            "source=app response endpoint=/x/v2/feed/index auth=\(authDiagnostics.mode, privacy: .public) profile=\(profile.displayName, privacy: .public) idx=\(requestedIndex, privacy: .public) nextIdx=\(nextIndex ?? -1, privacy: .public) nextIdxSource=\(nextIndexResult.source ?? "-", privacy: .public) rawCount=\(payload.feedItems.count, privacy: .public) videoCardCount=\(videoCardCount, privacy: .public) videoCount=\(videos.count, privacy: .public) liveCardCount=\(liveCardCount, privacy: .public) droppedCardCount=\(droppedCardCount, privacy: .public) recommendReasonCount=\(recommendReasonCount, privacy: .public)"
        )
        return videos
    }
    static func storyRecommendQuery(
        displayID: Int, seedAID: Int?, accessKey: String?, profile: BiliAppSigner.Profile
    ) -> [String: String] {
        let resolvedDisplayID = max(1, displayID)
        var query: [String: String] = [
            "display_id": String(resolvedDisplayID),
            "mobi_app": profile.mobiApp,
            "platform": profile.platform,
            "build": profile.build,
            "device": profile.device,
            "c_locale": "zh_CN",
            "s_locale": "zh_CN",
            "statistics": profile.statistics,
            "qn": "32",
            "fnval": "976",
            "fnver": "0",
            "fourk": "1",
            "pull": resolvedDisplayID <= 1 ? "1" : "0",
        ]
        if let seedAID, seedAID > 0 { query["aid"] = String(seedAID) }
        if let accessKey, !accessKey.isEmpty { query["access_key"] = accessKey }
        return query
    }
    func fetchStoryRecommendFeed(displayID: Int = 1, seedAID: Int? = nil) async throws -> [VideoItem] {
        let context = await homeRecommendRequestContext()
        let cookieHeader = context.guestModeEnabled ? context.anonymousCookieHeader : context.cookieHeader
        let accessKey = context.guestModeEnabled ? nil : context.appAccessKey
        let authDiagnostics = Self.recommendAuthDiagnostics(
            cookieHeader: cookieHeader, accessKey: accessKey, isLoggedIn: context.isLoggedIn,
            guestModeEnabled: context.guestModeEnabled)
        let resolvedDisplayID = max(1, displayID)
        let diagnosticsRequestID = UUID()
        let initialProfileName = Self.appStoryRecommendProfiles.first?.displayName ?? "android-phone"
        homeRecommendDiagnosticsStore.recordStoryRequest(
            endpoint: "/x/v2/feed/index/story", profile: initialProfileName, authMode: authDiagnostics.mode,
            isLoggedIn: authDiagnostics.isLoggedIn, guestModeEnabled: context.guestModeEnabled,
            hasAccessKey: authDiagnostics.hasAccessKey, hasBuvid: authDiagnostics.hasBuvid,
            displayID: resolvedDisplayID, requestID: diagnosticsRequestID)
        var lastError: Error?
        var lastProfileName = initialProfileName
        var lastRawCount: Int?
        for profile in Self.appStoryRecommendProfiles {
            lastProfileName = profile.displayName
            let query = Self.storyRecommendQuery(
                displayID: resolvedDisplayID, seedAID: seedAID, accessKey: accessKey, profile: profile)
            let headerContext = Self.piliPodStyleAppRecommendHeaders(cookieHeader: cookieHeader, profile: profile)
            do {
                let response: BiliResponse<StoryFeedData> = try await get(
                    base: appURL, path: "/x/v2/feed/index/story",
                    query: BiliAppSigner.sign(query, profile: profile),
                    referer: "https://www.bilibili.com",
                    userAgent: profile.userAgent,
                    cookieHeader: cookieHeader,
                    additionalHeaders: headerContext.headers,
                    cachePolicy: .reloadIgnoringLocalCacheData,
                    priority: URLSessionTask.highPriority)
                guard response.code == 0 else {
                    throw BiliAPIError.api(code: response.code, message: response.displayMessage)
                }
                let rawItems = response.payload?.items ?? []
                lastRawCount = rawItems.count
                let videos = rawItems.compactMap { $0.asVideoItem() }
                Self.recommendLogger.info(
                    "source=story endpoint=/x/v2/feed/index/story profile=\(profile.displayName, privacy: .public) displayID=\(resolvedDisplayID, privacy: .public) rawCount=\(rawItems.count, privacy: .public) organicCount=\(videos.count, privacy: .public)"
                )
                if !videos.isEmpty {
                    homeRecommendDiagnosticsStore.recordStoryResponse(
                        status: .succeeded, profile: profile.displayName, displayID: resolvedDisplayID,
                        rawCount: rawItems.count, organicCount: videos.count, requestID: diagnosticsRequestID)
                    return videos
                }
            } catch {
                lastError = error
                Self.recommendLogger.error(
                    "source=story endpoint=/x/v2/feed/index/story profile=\(profile.displayName, privacy: .public) displayID=\(resolvedDisplayID, privacy: .public) error=\(error.localizedDescription, privacy: .public)"
                )
            }
        }
        homeRecommendDiagnosticsStore.recordStoryResponse(
            status: .failed, profile: lastProfileName, displayID: resolvedDisplayID,
            rawCount: lastRawCount, organicCount: 0,
            errorMessage: lastError?.localizedDescription ?? "Story 接口返回为空",
            requestID: diagnosticsRequestID)
        if let lastError { throw lastError }
        return []
    }
    private static func piliPlusStyleAppRecommendQuery(
        freshIndex: Int, accessKey: String?, profile: BiliAppSigner.Profile, isPullRefresh: Bool
    ) -> [String: String] {
        let appProfile = BiliAppSigner.Profile.androidLogin
        let pullFlag = isPullRefresh ? "true" : "false"
        var query: [String: String] = profile == .androidHD
            ? ["build": appProfile.build, "c_locale": "zh_CN", "channel": appProfile.channel, "column": "2",
                "device": "phone", "device_name": "android", "device_type": "0", "disable_rcmd": "0",
                "flush": "8", "fnval": "976", "fnver": "0", "force_host": "2", "fourk": "1", "guidance": "1",
                "https_url_req": "1", "idx": String(freshIndex), "mobi_app": "android_i", "network": "wifi",
                "platform": appProfile.platform, "player_net": "1", "pull": pullFlag,
                "qn": "32", "recsys_mode": "0", "s_locale": "zh_CN", "splash_id": "",
                "statistics": appProfile.statistics, "voice_balance": "0"]
            : ["idx": String(freshIndex), "flush": "8", "pull": pullFlag,
                "device": profile.device, "network": "wifi", "mobi_app": profile.mobiApp,
                "platform": profile.platform, "build": profile.build]
        if let accessKey, !accessKey.isEmpty { query["access_key"] = accessKey }
        return query
    }
    private static func normalizedRecommendLimit(_ limit: Int?) -> Int? { limit.map { max(1, min($0, 50)) } }
    private static func recommendRequestPageSize(_ limit: Int?) -> Int { normalizedRecommendLimit(limit) ?? 20 }
    private static func limitedRecommendVideos(_ videos: [VideoItem], limit: Int?) -> [VideoItem] {
        guard let limit = normalizedRecommendLimit(limit), videos.count > limit else { return videos }
        return Array(videos.prefix(limit))
    }
    private static func appRecommendRequestProfileSummary(
        query: [String: String], headerContext: AppRecommendHeaderContext, profile: BiliAppSigner.Profile,
        fallbackProfile: BiliAppSigner.Profile?) -> String {
        let resolvedAppVersion =
            profile == .androidHD ? BiliAppSigner.Profile.androidLogin.appVersion : profile.appVersion
        return ["profile=\(profile.displayName)", "fallbackFrom=\(fallbackProfile?.displayName ?? "-")",
            "mobi_app=\(query["mobi_app"] ?? profile.mobiApp)", "platform=\(query["platform"] ?? profile.platform)",
            "appver=\(resolvedAppVersion)", "build=\(query["build"] ?? profile.build)", "channel=\(profile.channel)",
            "device=\(query["device"] ?? "-")", "column=\(query["column"] ?? "-")",
            "disableRcmd=\(query["disable_rcmd"] ?? "-")", "network=\(query["network"] ?? "-")",
            "headerAppKey=\(headerContext.appKeyHeader)", "signedAppKey=\(profile.appKey)",
            "accessKey=\(query["access_key"] == nil ? "0" : "1")",
            "statistics=\(query["statistics"] == nil ? "0" : "1")"].joined(separator: " ")
    }
    private static func recommendAuthDiagnostics(cookieHeader: String, accessKey: String?, isLoggedIn: Bool,
        guestModeEnabled: Bool, appBuvid: String? = nil) -> RecommendAuthDiagnostics {
        let hasAccessKey = accessKey?.isEmpty == false
        let hasSESSDATA = cookieValue(named: "SESSDATA", in: cookieHeader) != nil
        let hasDedeUserID = cookieValue(named: "DedeUserID", in: cookieHeader) != nil
        let hasBuvid = (appBuvid?.isEmpty == false)
            || cookieValue(named: "buvid3", in: cookieHeader) != nil
            || cookieValue(named: "buvid4", in: cookieHeader) != nil
        let hasBuvidFP = cookieValue(named: "buvid_fp", in: cookieHeader) != nil
            || cookieValue(named: "buvid_fp_plain", in: cookieHeader) != nil
        let mode =
            guestModeEnabled ? "guest" : (hasAccessKey ? "app-access-key" : (hasSESSDATA ? "cookie-only" : "anon"))
        return RecommendAuthDiagnostics(mode: mode, isLoggedIn: isLoggedIn, hasSESSDATA: hasSESSDATA,
            hasAccessKey: hasAccessKey, hasDedeUserID: hasDedeUserID, hasBuvid: hasBuvid, hasBuvidFP: hasBuvidFP)
    }
    func hydrateRecommendMetadataIfNeeded(_ videos: [VideoItem], policy: AppRecommendHydrationPolicy? = nil,
        onBatchHydrated: (@Sendable ([VideoItem]) async -> Void)? = nil) async -> [VideoItem] {
        guard !Task.isCancelled else { return videos }
        let effectivePolicy = policy ?? AppRecommendHydrationPolicy.resolve(
                isConservativeNetwork: PlaybackEnvironment.current.shouldPreferConservativePlayback)
        let candidateLimit = max(0, effectivePolicy.candidateLimit)
        let concurrencyLimit = max(1, effectivePolicy.concurrencyLimit)
        guard candidateLimit > 0 else { return videos }
        let hydrationCandidates = Array(
            videos.enumerated().filter { $0.element.aid != nil && $0.element.pubdate == nil }.prefix(candidateLimit))
        guard !hydrationCandidates.isEmpty else { return videos }
        let hydratedPairs = await withTaskGroup(of: (Int, VideoItem)?.self) { group in
            var nextIndex = 0
            func enqueueNext() {
                let (index, video) = hydrationCandidates[nextIndex]
                nextIndex += 1
                group.addTask(priority: .medium) { [self] in
                    guard !Task.isCancelled, let aid = video.aid,
                        let full = try? await fetchVideoDetail(aid: aid, priority: URLSessionTask.defaultPriority)
                    else { return nil }
                    return (index, video.mergingFilledValues(from: full))
                }
            }
            for _ in 0..<min(concurrencyLimit, hydrationCandidates.count) { enqueueNext() }
            var pairs = [(Int, VideoItem)]()
            var pendingBatch = [VideoItem]()
            while let pair = await group.next() {
                if let pair {
                    pairs.append(pair)
                    if let onBatchHydrated {
                        pendingBatch.append(pair.1)
                        if pendingBatch.count >= 2 {
                            let batchToEmit = pendingBatch
                            pendingBatch.removeAll(keepingCapacity: true)
                            await onBatchHydrated(batchToEmit)
                        }
                    }
                }
                if Task.isCancelled {
                    group.cancelAll()
                    break
                }
                if nextIndex < hydrationCandidates.count { enqueueNext() }
            }
            if !Task.isCancelled, !pendingBatch.isEmpty { await onBatchHydrated?(pendingBatch) }
            return pairs
        }
        guard !hydratedPairs.isEmpty else { return videos }
        var mergedVideos = videos
        for (index, video) in hydratedPairs where mergedVideos.indices.contains(index) { mergedVideos[index] = video }
        return mergedVideos
    }
    func submitRecommendationFeedback(metadata: HomeRecommendationFeedbackMetadata, kind: RecommendationFeedbackKind,
        reason: RecommendationFeedbackReason, cancel: Bool = false) async throws {
        guard metadata.targetID > 0, !metadata.goto.isEmpty, let reasonID = reason.id,
            metadata.reasons(for: kind).contains(reason)
        else { throw BiliAPIError.missingPayload }
        let context = await homeRecommendRequestContext()
        guard !context.guestModeEnabled, let accessKey = context.appAccessKey, !accessKey.isEmpty else {
            throw BiliAPIError.api(code: -101, message: "推荐反馈需要 APP 登录凭据，请重新登录或选择仅本机屏蔽")
        }
        let signingProfile = BiliAppSigner.Profile.androidHD
        let appProfile = BiliAppSigner.Profile.androidLogin
        let buvid = Self.appLoginBuvid()
        let userMID = Self.cookieValue(named: "DedeUserID", in: context.cookieHeader)
        var query: [String: String] = [
            "goto": metadata.goto, "id": String(metadata.targetID), kind.requestKey: String(reasonID),
            "access_key": accessKey, "build": appProfile.build, "mobi_app": "android_i",
            "platform": appProfile.platform, "device": "phone",
        ]
        if let upMID = metadata.upMID, upMID > 0 { query["mid"] = String(upMID) }
        if let rid = metadata.rid, rid > 0 { query["rid"] = String(rid) }
        if let tagID = metadata.tagID, tagID > 0 { query["tag_id"] = String(tagID) }
        var headers = Self.appSignedHeaders(buvid: buvid, profile: signingProfile, mid: userMID)
        headers["app-key"] = "android64"
        let response: BiliResponse<EmptyBiliPayload> = try await getAppSigned(
            base: appURL, path: cancel ? "/x/feed/dislike/cancel" : "/x/feed/dislike",
            query: BiliAppSigner.sign(query, profile: signingProfile),
            userAgent: appProfile.userAgent, additionalHeaders: headers,
            cachePolicy: .reloadIgnoringLocalCacheData)
        try response.checkCode()
    }
    func submitVideoDislike(aid: Int, cancel: Bool = false) async throws {
        guard aid > 0 else { throw BiliAPIError.missingPayload }
        let context = await homeRecommendRequestContext()
        guard !context.guestModeEnabled, let accessKey = context.appAccessKey, !accessKey.isEmpty else {
            throw BiliAPIError.api(code: -101, message: "推荐点踩需要 APP 登录凭据，请改用短信/扫码登录或选择仅本机隐藏")
        }
        let signingProfile = BiliAppSigner.Profile.androidHD
        let appProfile = BiliAppSigner.Profile.androidLogin
        let buvid = Self.appLoginBuvid()
        let userMID = Self.cookieValue(named: "DedeUserID", in: context.cookieHeader)
        let fields = BiliAppSigner.sign(
            ["aid": String(aid), "dislike": cancel ? "1" : "0", "access_key": accessKey],
            profile: signingProfile)
        var headers = Self.appSignedHeaders(buvid: buvid, profile: signingProfile, mid: userMID)
        headers["app-key"] = "android64"
        let response: BiliResponse<EmptyBiliPayload> = try await postAppSignedForm(
            base: appURL, path: "/x/v2/view/dislike", formFields: fields,
            userAgent: appProfile.userAgent, additionalHeaders: headers)
        try response.checkCode()
    }
    // MARK: - Search
    func searchVideos(keyword: String, page: Int = 1, order: String? = nil) async throws -> [VideoItem] {
        let results: [SearchVideoItem] = try await searchTypedResults(
            keyword: keyword, searchType: "video", page: page, order: order)
        let blocksChargingVideos = await MainActor.run { libraryStore.blocksChargingVideos }
        return results.filter { !$0.bvid.isEmpty }.map { $0.asVideoItem() }.filter {
            !blocksChargingVideos || !$0.isChargingExclusive
        }
    }
    func searchUsers(keyword: String, page: Int = 1) async throws -> [SearchUserItem] {
        try await searchTypedResults(keyword: keyword, searchType: "bili_user", page: page).filter { $0.mid > 0 }
    }
    func searchBangumi(keyword: String, page: Int = 1) async throws -> [SearchMediaItem] {
        try await searchTypedResults(keyword: keyword, searchType: "media_bangumi", page: page)
    }
    func searchMovies(keyword: String, page: Int = 1) async throws -> [SearchMediaItem] {
        try await searchTypedResults(keyword: keyword, searchType: "media_ft", page: page)
    }
    func searchArticles(keyword: String, page: Int = 1) async throws -> [SearchArticleItem] {
        try await searchTypedResults(keyword: keyword, searchType: "article", page: page).filter { $0.articleID > 0 }
    }
    func searchLiveRooms(keyword: String, page: Int = 1) async throws -> [SearchLiveRoomItem] {
        try await searchTypedResults(keyword: keyword, searchType: "live_room", page: page).filter { $0.roomID > 0 }
    }
    private func searchTypedResults<Result: Decodable & Sendable>(
        keyword: String, searchType: String, page: Int = 1, order: String? = nil) async throws -> [Result] {
        let keys = try await fetchWBIKeys(priority: URLSessionTask.highPriority)
        var params = ["keyword": keyword, "search_type": searchType, "page": String(page), "page_size": "20"]
        if let order, !order.isEmpty { params["order"] = order }
        let response: BiliResponse<SearchTypeData<Result>> = try await get(
            base: baseURL, path: "/x/web-interface/wbi/search/type", query: WBISigner.sign(params, keys: keys),
            responseCachePolicy: .brief)
        try response.checkCode()
        return response.payload?.result ?? []
    }
    func fetchSearchSuggest(term: String) async throws -> [SearchSuggestItem] {
        let response: BiliResponse<SearchSuggestResponse> = try await get(
            base: searchSuggestURL, path: "/main/suggest", query: ["term": term, "main_ver": "v1", "highlight": ""],
            responseCachePolicy: .brief)
        return response.payload?.tag ?? []
    }
    func fetchHotSearch() async throws -> [HotSearchItem] {
        let keys = try await fetchWBIKeys(priority: URLSessionTask.highPriority)
        let response: BiliResponse<HotSearchData> = try await get(
            base: baseURL, path: "/x/web-interface/wbi/search/square",
            query: WBISigner.sign(["limit": "10"], keys: keys), responseCachePolicy: .short)
        try response.checkCode()
        return response.payload?.trending?.list ?? []
    }
    // MARK: - Article
    func fetchArticleDetail(for route: ArticleRoute) async throws -> ArticleDetail {
        switch route.source {
        case .cv(let cvID): return try await fetchCVArticleDetail(cvID: cvID, seedRoute: route)
        case .opus(let opusID): return try await fetchOpusArticleDetail(opusID: opusID, seedRoute: route)
        case .url(let url):
            switch ArticleRoute.parseSource(from: url) {
            case .cv(let cvID): return try await fetchCVArticleDetail(cvID: cvID, seedRoute: route)
            case .opus(let opusID): return try await fetchOpusArticleDetail(opusID: opusID, seedRoute: route)
            case .url: throw BiliAPIError.api(code: -400, message: "暂不支持原生解析该专栏链接")
            }
        }
    }
    private func fetchCVArticleDetail(cvID: Int, seedRoute: ArticleRoute) async throws -> ArticleDetail {
        let context = await dynamicFeedRequestContext()
        let cookieHeader = Self.uploaderDynamicCookieHeader(
            isLoggedIn: context.isLoggedIn, authenticatedCookieHeader: context.cookieHeader,
            anonymousCookieHeader: context.anonymousCookieHeader)
        let baseQuery = ["id": String(cvID)]
        let response: BiliResponse<DynamicJSONValue>
        do {
            response = try await get(
                base: baseURL, path: "/x/article/view", query: try await signedWBIQuery(baseQuery),
                cookieHeader: cookieHeader, cachePolicy: .reloadIgnoringLocalCacheData)
        } catch {
            response = try await get(base: baseURL, path: "/x/article/view", query: baseQuery,
                cookieHeader: cookieHeader, cachePolicy: .reloadIgnoringLocalCacheData)
        }
        return parseCVArticleDetail(data: try response.unwrap(), cvID: cvID, seedRoute: seedRoute)
    }
    private func fetchOpusArticleDetail(opusID: String, seedRoute: ArticleRoute) async throws -> ArticleDetail {
        let context = await dynamicFeedRequestContext()
        let cookieHeader = Self.uploaderDynamicCookieHeader(
            isLoggedIn: context.isLoggedIn, authenticatedCookieHeader: context.cookieHeader,
            anonymousCookieHeader: context.anonymousCookieHeader)
        do {
            let response: BiliResponse<DynamicJSONValue> = try await get(
                base: baseURL, path: "/x/polymer/web-dynamic/v1/opus/detail", query: [
                    "id": opusID, "timezone_offset": "-480", "features": dynamicWebFeatures,
                    "web_location": "333.1330",
                ], cookieHeader: cookieHeader, cachePolicy: .reloadIgnoringLocalCacheData)
            if response.code == 0, let itemValue = response.payload?["item"],
                let detail = parseOpusDetailItem(itemValue, opusID: opusID, seedRoute: seedRoute)
            { return detail }
            if let fallback = try? await fetchDynamicFallbackDetail(id: opusID, seedRoute: seedRoute) {
                return fallback
            }
            throw BiliAPIError.api(code: response.code, message: response.displayMessage)
        } catch {
            if let fallback = try? await fetchDynamicFallbackDetail(id: opusID, seedRoute: seedRoute) {
                return fallback
            }
            throw error
        }
    }
    private func fetchDynamicFallbackDetail(id: String, seedRoute: ArticleRoute) async throws -> ArticleDetail {
        let item = try await fetchDynamicDetail(id: id)
        let opus = item.modules?.moduleDynamic?.major?.opus
        let article = item.modules?.moduleDynamic?.major?.article
        let title = opus?.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? article?.title ?? seedRoute.title
        let summary = article?.summary ?? item.displayText
        let coverURL =
            (article?.cover ?? opus?.pics?.first?.normalizedURL).flatMap(URL.init(string:)) ?? seedRoute.coverURL
        var blocks: [ArticleBlock] = []
        if let text = opus?.displayText ?? item.displayText, !text.isEmpty {
            blocks.append(.paragraph(id: "fallback-text", runs: [ArticleTextRun(text: text)], alignment: .leading))
        }
        for (index, pic) in (opus?.pics ?? []).enumerated() {
            if let urlString = pic.normalizedURL, let url = URL(string: urlString) {
                blocks.append(
                    .image(
                        id: "fallback-pic-\(index)", url: url, caption: nil, width: pic.width.map { CGFloat($0) },
                        height: pic.height.map { CGFloat($0) }))
            }
        }
        let stats = ArticleStats(
            viewCount: nil, likeCount: item.likeCount, favoriteCount: nil, replyCount: item.replyCount, coinCount: nil)
        let webURL = seedRoute.webURL ?? URL(string: "https://www.bilibili.com/opus/\(opus?.opusID ?? item.id)")
        return ArticleDetail(
            title: title.isEmpty ? "专栏" : title, summary: summary, coverURL: coverURL,
            authorName: item.author?.name ?? seedRoute.authorName, authorMID: item.author?.mid ?? seedRoute.authorMID,
            authorAvatarURL: item.author?.face.map { $0.normalizedBiliURL() }.flatMap(URL.init(string:))
                ?? seedRoute.authorAvatarURL, publishTime: (item.author?.pubTS ?? 0) > 0 ? item.author?.pubTS : nil,
            categoryName: nil, wordCount: nil, stats: stats, commentOID: item.commentOID ?? seedRoute.commentOID,
            commentType: item.commentType ?? seedRoute.commentType, webURL: webURL,
            dynamicID: seedRoute.dynamicID ?? item.idStr, cvID: nil, isLiked: item.isLiked || seedRoute.initialIsLiked,
            blocks: blocks)
    }
    private func parseCVArticleDetail(data: DynamicJSONValue, cvID: Int, seedRoute: ArticleRoute) -> ArticleDetail {
        let title = data["title"]?.textValueForDynamicParsing?.trimmingCharacters(in: .whitespacesAndNewlines)
            ?? seedRoute.title
        let summary = data["summary"]?.textValueForDynamicParsing
        let coverString = data["banner_url"]?.textValueForDynamicParsing ?? data["image_urls"]?.arrayValue?.first?
            .textValueForDynamicParsing ?? data["origin_image_urls"]?.arrayValue?.first?.textValueForDynamicParsing
        let coverURL = coverString.map { $0.normalizedBiliURL() }.flatMap(URL.init(string:)) ?? seedRoute.coverURL
        let authorObject = data["author"]
        let authorName = authorObject?["name"]?.textValueForDynamicParsing ?? seedRoute.authorName
        let authorMID = authorObject?["mid"]?.intValueForDynamicParsing ?? seedRoute.authorMID
        let authorAvatarURL =
            authorObject?["face"]?.textValueForDynamicParsing.map { $0.normalizedBiliURL() }.flatMap(URL.init(string:))
            ?? seedRoute.authorAvatarURL
        let categoryName = data["category"]?["name"]?.textValueForDynamicParsing
            ?? data["categories"]?.arrayValue?.first?["name"]?.textValueForDynamicParsing
        let stats = data["stats"].map { s in
            ArticleStats(
                viewCount: s["view"]?.intValueForDynamicParsing, likeCount: s["like"]?.intValueForDynamicParsing,
                favoriteCount: s["favorite"]?.intValueForDynamicParsing,
                replyCount: s["reply"]?.intValueForDynamicParsing, coinCount: s["coin"]?.intValueForDynamicParsing)
        }
        var blocks: [ArticleBlock] = []
        if (data["type"]?.intValueForDynamicParsing ?? 0) == 3,
            let opusParagraphs = data["opus"]?["content"]?["paragraphs"]?.arrayValue, !opusParagraphs.isEmpty {
            blocks = ArticleContentParser.parseOpusParagraphs(opusParagraphs)
        }
        if blocks.isEmpty, let htmlContent = data["content"]?.textValueForDynamicParsing {
            blocks = ArticleContentParser.parseHTML(htmlContent)
        }
        if blocks.isEmpty, let summary, !summary.isEmpty {
            blocks = [.paragraph(id: "cv-summary", runs: [ArticleTextRun(text: summary)], alignment: .leading)]
        }
        return ArticleDetail(title: title.isEmpty ? "专栏" : title, summary: summary, coverURL: coverURL,
            authorName: authorName, authorMID: authorMID, authorAvatarURL: authorAvatarURL,
            publishTime: data["publish_time"]?.intValueForDynamicParsing, categoryName: categoryName,
            wordCount: data["words"]?.intValueForDynamicParsing, stats: stats,
            commentOID: seedRoute.commentOID ?? String(cvID), commentType: seedRoute.commentType ?? 12,
            webURL: seedRoute.webURL ?? URL(string: "https://www.bilibili.com/read/cv\(cvID)"),
            dynamicID: data["dyn_id_str"]?.textValueForDynamicParsing ?? seedRoute.dynamicID, cvID: cvID,
            isLiked: (data["like"]?.intValueForDynamicParsing == 1) || seedRoute.initialIsLiked, blocks: blocks)
    }
    private func parseOpusDetailItem(_ item: DynamicJSONValue, opusID: String, seedRoute: ArticleRoute)
        -> ArticleDetail? {
        var title = seedRoute.title
        var coverURL = seedRoute.coverURL
        var authorName = seedRoute.authorName
        var authorMID = seedRoute.authorMID
        var authorAvatarURL = seedRoute.authorAvatarURL
        var publishTime, likeCount, favoriteCount, replyCount, coinCount: Int?
        var blocks: [ArticleBlock] = []
        for module in item["modules"]?.arrayValue ?? [] {
            switch module["module_type"]?.stringValue ?? "" {
            case "MODULE_TYPE_TITLE":
                if let text = module["module_title"]?["text"]?.textValueForDynamicParsing,
                    !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                { title = text }
            case "MODULE_TYPE_TOP":
                if let picURL = module["module_top"]?["display"]?["album"]?["pics"]?.arrayValue?.first?["url"]?
                    .textValueForDynamicParsing.map({ $0.normalizedBiliURL() }), let url = URL(string: picURL)
                { coverURL = url }
            case "MODULE_TYPE_AUTHOR":
                let author = module["module_author"]
                authorName = author?["name"]?.textValueForDynamicParsing ?? authorName
                authorMID = author?["mid"]?.intValueForDynamicParsing ?? authorMID
                if let face = author?["face"]?.textValueForDynamicParsing.map({ $0.normalizedBiliURL() }),
                    let faceURL = URL(string: face)
                { authorAvatarURL = faceURL }
                publishTime = author?["pub_ts"]?.intValueForDynamicParsing ?? publishTime
            case "MODULE_TYPE_CONTENT":
                if let rawParagraphs = module["module_content"]?["paragraphs"]?.arrayValue {
                    blocks = ArticleContentParser.parseOpusParagraphs(rawParagraphs)
                }
            case "MODULE_TYPE_STAT":
                let stat = module["module_stat"]
                likeCount = stat?["like"]?["count"]?.intValueForDynamicParsing ?? likeCount
                favoriteCount = stat?["favorite"]?["count"]?.intValueForDynamicParsing ?? favoriteCount
                replyCount = stat?["comment"]?["count"]?.intValueForDynamicParsing ?? replyCount
                coinCount = stat?["coin"]?["count"]?.intValueForDynamicParsing ?? coinCount
            default: break
            }
        }
        if blocks.isEmpty, title == "专栏", authorName == nil { return nil }
        let basic = item["basic"]
        let stats = ArticleStats(viewCount: nil, likeCount: likeCount, favoriteCount: favoriteCount,
            replyCount: replyCount, coinCount: coinCount)
        return ArticleDetail(
            title: title.isEmpty ? "专栏" : title, summary: nil, coverURL: coverURL, authorName: authorName,
            authorMID: authorMID, authorAvatarURL: authorAvatarURL, publishTime: publishTime, categoryName: nil,
            wordCount: nil, stats: stats,
            commentOID: basic?["comment_id_str"]?.textValueForDynamicParsing ?? seedRoute.commentOID ?? opusID,
            commentType: basic?["comment_type"]?.intValueForDynamicParsing ?? seedRoute.commentType ?? 11,
            webURL: seedRoute.webURL ?? URL(string: "https://www.bilibili.com/opus/\(opusID)"),
            dynamicID: seedRoute.dynamicID ?? opusID, cvID: nil,
            isLiked: (basic?["like_status"]?.intValueForDynamicParsing == 1) || seedRoute.initialIsLiked, blocks: blocks)
    }
    func setArticleLike(cvID: Int, liked: Bool) async throws {
        guard cvID > 0 else { throw BiliAPIError.missingPayload }
        let (csrf, context) = try await requireInteractionCSRF()
        let response: BiliResponse<DynamicJSONValue> = try await postForm(
            base: baseURL, path: "/x/article/like",
            body: ["id": String(cvID), "type": liked ? "1" : "2", "csrf": csrf],
            referer: "https://www.bilibili.com/read/cv\(cvID)", cookieHeader: context.cookieHeader)
        try response.checkCode()
    }
    // MARK: - Dynamic
    nonisolated static func uploaderDynamicCookieHeader(
        isLoggedIn: Bool, authenticatedCookieHeader: String, anonymousCookieHeader: String
    ) -> String { isLoggedIn ? authenticatedCookieHeader : anonymousCookieHeader }
    func fetchDynamicFeed(offset: String? = nil, kind: DynamicFeedKind = .all, hostMID: Int? = nil,
        bypassCache: Bool = false) async throws -> DynamicFeedData {
        if kind == .up, (hostMID ?? 0) <= 0 { throw BiliAPIError.api(code: -1, message: "请先选择 UP 主") }
        let context = await dynamicFeedRequestContext()
        guard context.isLoggedIn else { throw BiliAPIError.missingSESSDATA }
        var query = ["platform": "web", "features": dynamicWebFeatures, "web_location": "333.1365"]
        if kind == .up, let hostMID { query["host_mid"] = String(hostMID) } else { query["type"] = kind.rawValue }
        if let offset, !offset.isEmpty { query["offset"] = offset }
        let isInitialRequest = offset?.isEmpty != false
        let diskSnapshotIdentity = isInitialRequest && kind == .all
            ? DynamicFeedDiskSnapshotStore.accountIdentity(for: context.currentUserMID) : nil
        if !bypassCache, let diskSnapshotIdentity,
            let cachedData = await DynamicFeedDiskSnapshotStore.shared.freshData(for: diskSnapshotIdentity) {
            if let cachedResponse: BiliResponse<DynamicFeedData> = try? await Self.decode(
                cachedData, priority: URLSessionTask.defaultPriority), cachedResponse.code == 0,
                let cachedPage = cachedResponse.payload {
                Task(priority: .utility) { [weak self] in
                    guard let self else { return }
                    _ = try? await self.fetchDynamicFeedFromNetwork(
                        query: query, cookieHeader: context.cookieHeader, diskSnapshotIdentity: diskSnapshotIdentity,
                        bypassCache: true, priority: URLSessionTask.lowPriority)
                }
                return cachedPage
            }
            await DynamicFeedDiskSnapshotStore.shared.removeData(for: diskSnapshotIdentity)
        }
        return try await fetchDynamicFeedFromNetwork(query: query, cookieHeader: context.cookieHeader,
            diskSnapshotIdentity: diskSnapshotIdentity, bypassCache: bypassCache,
            priority: isInitialRequest ? URLSessionTask.highPriority : URLSessionTask.defaultPriority)
    }
    private func fetchDynamicFeedFromNetwork(query: [String: String], cookieHeader: String,
        diskSnapshotIdentity: String?, bypassCache: Bool, priority: Float = URLSessionTask.highPriority
    ) async throws -> DynamicFeedData {
        let observer: (@Sendable (Data) -> Void)? = diskSnapshotIdentity.map { identity in
            { @Sendable data in
                guard Self.isValidDynamicSnapshotPayload(data) else { return }
                Task(priority: .utility) { await DynamicFeedDiskSnapshotStore.shared.store(data, for: identity) }
            }
        }
        return try await getPayload(
            path: "/x/polymer/web-dynamic/v1/feed/all", query: query, cookieHeader: cookieHeader,
            cachePolicy: bypassCache ? .reloadIgnoringLocalCacheData : .useProtocolCachePolicy,
            responseCachePolicy: bypassCache ? nil : .brief, priority: priority, responseDataObserver: observer)
    }
    func fetchDynamicPortal() async throws -> DynamicPortalData {
        let context = await dynamicFeedRequestContext()
        guard context.isLoggedIn else { throw BiliAPIError.missingSESSDATA }
        return try await getPayload(
            path: "/x/polymer/web-dynamic/v1/portal", query: ["up_list_more": "1", "web_location": "333.1365"],
            cookieHeader: context.cookieHeader, responseCachePolicy: .brief)
    }
    func fetchDynamicFollowings(page: Int = 1, name: String? = nil) async throws -> DynamicFollowingPage {
        let context = await dynamicFeedRequestContext()
        guard context.isLoggedIn, let mid = context.currentUserMID, mid > 0 else { throw BiliAPIError.missingSESSDATA }
        let keyword = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var query = ["vmid": String(mid), "pn": String(max(1, page)), "ps": "50", "order": "desc",
            "order_type": "attention"]
        if !keyword.isEmpty {
            query["name"] = keyword
            query["gaia_source"] = "main_web"
            query["web_location"] = "333.999"
            query = try await signedWBIQuery(query)
        }
        return try await getPayload(
            path: keyword.isEmpty ? "/x/relation/followings" : "/x/relation/followings/search", query: query,
            cookieHeader: context.cookieHeader,
            cachePolicy: keyword.isEmpty ? .useProtocolCachePolicy : .reloadIgnoringLocalCacheData,
            responseCachePolicy: keyword.isEmpty ? .brief : nil)
    }
    func fetchDynamicDetail(id: String) async throws -> DynamicFeedItem {
        let dynamicID = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !dynamicID.isEmpty else { throw BiliAPIError.api(code: -1, message: "动态 ID 无效") }
        let context = await dynamicFeedRequestContext()
        let cookieHeader = Self.uploaderDynamicCookieHeader(
            isLoggedIn: context.isLoggedIn, authenticatedCookieHeader: context.cookieHeader,
            anonymousCookieHeader: context.anonymousCookieHeader)
        let payload: DynamicDetailData = try await getPayload(
            path: "/x/polymer/web-dynamic/v1/detail", query: [
                "timezone_offset": "-480", "id": dynamicID, "features": dynamicWebFeatures, "gaia_source": "Athena",
                "web_location": "333.1330",
                "x-bili-device-req-json": #"{"platform":"web","device":"pc","spmid":"333.1330"}"#,
            ], cookieHeader: cookieHeader, cachePolicy: .reloadIgnoringLocalCacheData)
        guard let item = payload.item else { throw BiliAPIError.missingPayload }
        return item
    }
    func fetchUploaderDynamicFeed(mid: Int, offset: String? = nil) async throws -> DynamicFeedData {
        guard mid > 0 else { throw BiliAPIError.api(code: -1, message: "UP 主 UID 无效") }
        let context = await dynamicFeedRequestContext()
        let cookieHeader = Self.uploaderDynamicCookieHeader(
            isLoggedIn: context.isLoggedIn, authenticatedCookieHeader: context.cookieHeader,
            anonymousCookieHeader: context.anonymousCookieHeader)
        do {
            return try await requestUploaderDynamicFeed(mid: mid, offset: offset, cookieHeader: cookieHeader)
        } catch let error as BiliAPIError {
            guard case .api(let code, _) = error, code == -352 else { throw error }
            await clearWBIKeysForDynamicFeed()
            return try await requestUploaderDynamicFeed(mid: mid, offset: offset, cookieHeader: cookieHeader)
        }
    }
    private func requestUploaderDynamicFeed(mid: Int, offset: String?, cookieHeader: String) async throws
        -> DynamicFeedData {
        let keys = try await fetchWBIKeys(priority: URLSessionTask.defaultPriority)
        let signed = WBISigner.sign(
            [
                "offset": offset ?? "", "host_mid": String(mid), "timezone_offset": "-480",
                "features": dynamicWebFeatures, "platform": "web", "web_location": "333.1387", "dm_img_list": "[]",
                "dm_img_str": Self.randomAlphaNumeric(length: 16),
                "dm_cover_img_str": Self.randomAlphaNumeric(length: 32),
                "dm_img_inter": #"{"ds":[],"wh":[0,0,0],"of":[0,0,0]}"#,
                "x-bili-device-req-json": #"{"platform":"web","device":"pc","spmid":"333.1387"}"#, ], keys: keys)
        return try await getPayload(path: "/x/polymer/web-dynamic/v1/feed/space", query: signed,
            referer: "https://space.bilibili.com/\(mid)/dynamic", userAgent: dynamicUploaderWebUserAgent,
            cookieHeader: cookieHeader, additionalHeaders: ["Origin": "https://space.bilibili.com"],
            cachePolicy: .reloadIgnoringLocalCacheData)
    }
    // MARK: - Live
    func liveDanmakuTransportData(for request: URLRequest, transportSession: URLSession?) async throws -> Data {
        try await (transportSession ?? session).data(for: request).0
    }
    func fetchLiveRooms(page: Int = 1, refreshIndex: Int = 0) async throws -> [LiveRoom] {
        var query = ["platform": "web", "page": String(page), "page_size": "20"]
        if refreshIndex > 0 {
            query["fresh_idx"] = String(refreshIndex)
            query["fresh_type"] = "3"
            query["_"] = String(Int(Date().timeIntervalSince1970 * 1000))
        }
        let request = try await makeRequest(base: liveAPIURL, path: "/xlive/web-interface/v1/webMain/getMoreRecList",
            query: query, referer: "https://live.bilibili.com", cookieHeader: await anonymousCookieHeader(),
            cachePolicy: .reloadIgnoringLocalCacheData)
        let (data, _) = try await data(for: request, priority: URLSessionTask.lowPriority)
        guard !data.isEmpty else { throw BiliAPIError.emptyData }
        do {
            let response: BiliResponse<LiveRecommendData> = try await Self.decode(
                data, priority: URLSessionTask.lowPriority)
            try response.checkCode()
            if let rooms = response.payload?.recommendRoomList, !rooms.isEmpty { return rooms.filter { $0.roomID > 0 } }
        } catch {
            let rooms = try Self.decodeLiveRoomsFallback(from: data)
            if !rooms.isEmpty { return rooms }
            throw error
        }
        return try Self.decodeLiveRoomsFallback(from: data)
    }
    func fetchLiveAreas() async throws -> [LiveAreaGroup] {
        let response: BiliResponse<[LiveAreaGroup]> = try await get(
            base: liveAPIURL, path: "/room/v1/Area/getList", query: ["show_pinyin": "1"],
            referer: "https://live.bilibili.com", cookieHeader: await anonymousCookieHeader(),
            responseCachePolicy: .long)
        try response.checkCode()
        return (response.payload ?? []).filter { $0.id > 0 }
    }
    func fetchLiveRooms(parentAreaID: Int, areaID: Int = 0, page: Int = 1) async throws -> [LiveRoom] {
        let response: BiliResponse<[LiveRoom]> = try await get(
            base: liveAPIURL, path: "/room/v1/area/getRoomList", query: [
                "parent_area_id": String(parentAreaID), "area_id": String(areaID), "page": String(page),
                "page_size": "20", "sort_type": "online", "platform": "web",
            ], referer: "https://live.bilibili.com", cookieHeader: await anonymousCookieHeader(),
            cachePolicy: .reloadIgnoringLocalCacheData)
        try response.checkCode()
        return (response.payload ?? []).filter { $0.roomID > 0 }
    }
    func fetchLiveRoomInfo(roomID: Int) async throws -> LiveRoomInfo {
        try await getPayload(base: liveAPIURL, path: "/room/v1/Room/get_info", query: ["room_id": String(roomID)],
            referer: "https://live.bilibili.com/\(roomID)", responseCachePolicy: .short)
    }
    func fetchLiveAnchorInfo(roomID: Int) async throws -> LiveAnchorInfoData {
        try await getPayload(
            base: liveAPIURL, path: "/live_user/v1/UserInfo/get_anchor_in_room", query: ["roomid": String(roomID)],
            referer: "https://live.bilibili.com/\(roomID)", responseCachePolicy: .short)
    }
    func fetchLiveRoomSummary(uid: Int) async throws -> LiveRoomSummary {
        let info: LiveRoomSummary = try await getPayload(
            base: liveAPIURL, path: "/room/v1/Room/getRoomInfoOld", query: ["mid": String(uid)],
            referer: "https://space.bilibili.com/\(uid)", responseCachePolicy: .short)
        guard info.roomID > 0 else { throw BiliAPIError.missingPayload }
        return info
    }
    func livePlaybackHTTPHeaders(roomID: Int) async -> [String: String] {
        let cookieHeader = await liveAccountRequestIdentity().cookieHeader
        var headers = ["User-Agent": Self.mobileUserAgent, "Referer": "https://live.bilibili.com/\(roomID)",
            "Origin": "https://live.bilibili.com", "Accept": "*/*", "Accept-Language": "zh-CN,zh;q=0.9"]
        if !cookieHeader.isEmpty { headers["Cookie"] = cookieHeader }
        return headers
    }
    private nonisolated static let liveStreamAndroidHedgeDelayNanoseconds: UInt64 = 350_000_000

    private enum LiveStreamHedgeEvent: Sendable {
        case attempt(stageName: String, outcome: Result<LiveStreamAttemptOutcome, Error>)
        case hedgeTimerElapsed
    }

    func fetchLiveStreamInfo(roomID: Int, quality: Int? = nil, onlyAudio: Bool = false) async throws
        -> LiveStreamFetchResult {
        var lastError: Error?
        let requestedQuality = quality ?? 10000
        let audioQuery = onlyAudio ? ["only_audio": "1"] : [:]
        let webQuery = [
            "room_id": String(roomID), "protocol": "0,1", "format": "0,1,2", "codec": "0,1",
            "qn": String(requestedQuality), "platform": "web",
        ].merging(audioQuery) { _, new in new }
        let androidQuery = [
            "room_id": String(roomID), "protocol": "0,1", "format": "0,1,2", "codec": "0",
            "qn": String(requestedQuality), "platform": "android",
        ].merging(audioQuery) { _, new in new }

        let racedAttempt = await withTaskGroup(
            of: LiveStreamHedgeEvent.self,
            returning: (result: LiveStreamFetchResult?, error: Error?, qualities: [LiveStreamQuality]).self
        ) { group in
            group.addTask { [self] in
                do {
                    return .attempt(
                        stageName: "web",
                        outcome: .success(
                            try await fetchLiveStreamInfoAttempt(
                                roomID: roomID, query: webQuery, stageName: "web")))
                } catch {
                    return .attempt(stageName: "web", outcome: .failure(error))
                }
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: Self.liveStreamAndroidHedgeDelayNanoseconds)
                return .hedgeTimerElapsed
            }

            var hasLaunchedAndroid = false
            var pendingAttempts = 1
            var collectedQualities: [LiveStreamQuality] = []
            var lastAttemptError: Error?

            func launchAndroidIfNeeded() {
                guard !hasLaunchedAndroid else { return }
                hasLaunchedAndroid = true
                pendingAttempts += 1
                group.addTask { [self] in
                    do {
                        return .attempt(
                            stageName: "android",
                            outcome: .success(
                                try await fetchLiveStreamInfoAttempt(
                                    roomID: roomID, query: androidQuery, stageName: "android")))
                    } catch {
                        return .attempt(stageName: "android", outcome: .failure(error))
                    }
                }
            }

            while let event = await group.next() {
                switch event {
                case .hedgeTimerElapsed:
                    launchAndroidIfNeeded()
                case .attempt(_, let attemptResult):
                    pendingAttempts -= 1
                    switch attemptResult {
                    case .success(let outcome):
                        collectedQualities.append(contentsOf: outcome.qualities)
                        if !outcome.candidates.isEmpty {
                            group.cancelAll()
                            PlayerMetricsLog.logger.info(
                                "liveStreamInfoReady room=\(roomID, privacy: .public) stage=\(outcome.stageName, privacy: .public) candidates=\(outcome.candidates.count, privacy: .public) qualities=\(outcome.qualities.count, privacy: .public) elapsedMs=\(outcome.elapsedMilliseconds, format: .fixed(precision: 1), privacy: .public)"
                            )
                            var seen = Set<String>()
                            let unique = outcome.candidates.filter { seen.insert($0.url.absoluteString).inserted }
                            return (
                                LiveStreamFetchResult(
                                    candidates: unique, qualities: LiveStreamQuality.merged(collectedQualities)),
                                nil,
                                collectedQualities
                            )
                        }
                        lastAttemptError = BiliAPIError.missingPayload
                        launchAndroidIfNeeded()
                    case .failure(let error):
                        lastAttemptError = error
                        launchAndroidIfNeeded()
                    }
                    if pendingAttempts <= 0 {
                        group.cancelAll()
                        return (nil, lastAttemptError, collectedQualities)
                    }
                }
            }
            return (nil, lastAttemptError, collectedQualities)
        }
        if let result = racedAttempt.result { return result }
        lastError = racedAttempt.error
        do {
            let legacyStart = CACurrentMediaTime()
            let legacyCandidates = try await fetchLegacyLiveStreamCandidates(roomID: roomID)
            if !legacyCandidates.isEmpty {
                PlayerMetricsLog.logger.info(
                    "liveStreamInfoLegacyReady room=\(roomID, privacy: .public) candidates=\(legacyCandidates.count, privacy: .public) elapsedMs=\(PlayerMetricsLog.elapsedMilliseconds(since: legacyStart), format: .fixed(precision: 1), privacy: .public)"
                )
                return LiveStreamFetchResult(
                    candidates: legacyCandidates, qualities: LiveStreamQuality.merged(racedAttempt.qualities))
            }
        } catch { lastError = error }
        throw lastError ?? BiliAPIError.missingPayload
    }
    func fetchLiveDanmakuConnectionInfo(roomID: Int, cookieHeader: String? = nil, transportSession: URLSession? = nil)
        async throws -> LiveDanmakuConnectionInfoData {
        let query = ["id": String(roomID), "type": "0", "web_location": "444.8"]
        let signedQuery =
            (try? WBISigner.sign(query, keys: await fetchWBIKeys(priority: URLSessionTask.defaultPriority))) ?? query
        guard var components = URLComponents(url: liveAPIURL, resolvingAgainstBaseURL: false) else {
            throw BiliAPIError.invalidURL
        }
        components.path = "/xlive/web-room/v1/index/getDanmuInfo"
        components.queryItems = signedQuery.sorted { $0.key < $1.key }.map {
            URLQueryItem(name: $0.key, value: $0.value)
        }
        guard let url = components.url else { throw BiliAPIError.invalidURL }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.timeoutInterval = 15
        if let cookieHeader, !cookieHeader.isEmpty { request.setValue(cookieHeader, forHTTPHeaderField: "Cookie") }
        let data = try await liveDanmakuTransportData(for: request, transportSession: transportSession)
        guard !data.isEmpty else { throw BiliAPIError.emptyData }
        let response: BiliResponse<LiveDanmakuConnectionInfoData> = try await Self.decode(
            data, priority: URLSessionTask.defaultPriority)
        return try response.unwrap()
    }
    func fetchLiveDanmakuHistory(roomID: Int) async throws -> [LiveDanmakuHistoryMessage] {
        guard var components = URLComponents(url: liveAPIURL, resolvingAgainstBaseURL: false) else {
            throw BiliAPIError.invalidURL
        }
        components.path = "/xlive/web-room/v1/dM/gethistory"
        components.queryItems = [URLQueryItem(name: "roomid", value: String(roomID))]
        guard let url = components.url else { throw BiliAPIError.invalidURL }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.timeoutInterval = 8
        request.setValue("bili-universal/103300 (iPhone; iOS 18.2; Scale/3.00)", forHTTPHeaderField: "User-Agent")
        let cookieHeader = await liveAccountRequestIdentity().cookieHeader
        if !cookieHeader.isEmpty { request.setValue(cookieHeader, forHTTPHeaderField: "Cookie") }
        let (data, urlResponse) = try await self.data(
            for: request, priority: URLSessionTask.defaultPriority, retryPolicy: .api)
        guard let response = urlResponse as? HTTPURLResponse else { throw BiliAPIError.emptyData }
        guard (200...299).contains(response.statusCode) else {
            throw BiliAPIError.api(
                code: response.statusCode, message: HTTPURLResponse.localizedString(forStatusCode: response.statusCode))
        }
        guard !data.isEmpty else { throw BiliAPIError.emptyData }
        let decoded: BiliResponse<LiveDanmakuHistoryData> = try await Self.decode(
            data, priority: URLSessionTask.defaultPriority)
        return try decoded.unwrap().chronologicalMessages
    }
    func liveDanmakuClientContext(roomID: Int) async -> LiveDanmakuClientContext {
        let identity = await liveAccountRequestIdentity()
        let cookieHeader = identity.cookieHeader
        let buvid = Self.cookieValue(named: "buvid3", in: cookieHeader) ?? ""
        let uid =
            identity.currentUserMID ?? Self.cookieValue(named: "DedeUserID", in: cookieHeader).flatMap(Int.init) ?? 0
        var headers = ["Referer": "https://live.bilibili.com/\(roomID)", "Origin": "https://live.bilibili.com"]
        if !cookieHeader.isEmpty { headers["Cookie"] = cookieHeader }
        return LiveDanmakuClientContext(uid: uid, buvid: buvid, cookieHeader: cookieHeader, headers: headers)
    }
    private nonisolated static let liveDanmakuErrorMessages: [Int: String] = [
        -101: "请先登录账号后再发送弹幕",
        -102: "账号已被封禁，暂无法发送弹幕",
        -111: "登录校验已失效，请重新登录",
        -400: "弹幕参数无效",
        10_030: "发送弹幕过于频繁，请稍后再试",
        10_031: "发送弹幕过于频繁，请稍后再试",
        1_003_212: "弹幕字数超出当前直播间限制",
        1_990_000: "弹幕包含敏感词，无法发送",
    ]
    nonisolated static func liveDanmakuPostErrorMessage(code: Int, fallback: String) -> String {
        if let mapped = liveDanmakuErrorMessages[code] { return mapped }
        if let soft = liveDanmakuSoftRejectMessage(for: fallback) { return soft }
        return fallback.isEmpty ? "发送弹幕失败（错误码 \(code)）" : fallback
    }
    nonisolated static func liveDanmakuSoftRejectMessage(for rawMessage: String?) -> String? {
        guard let trimmed = rawMessage?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        switch trimmed.lowercased() {
        case "f", "fire": return "弹幕触发风控，暂无法发送"
        case "k": return "弹幕包含房间屏蔽词，无法发送"
        case "msg in 1s": return "发送过于频繁，请稍后再试"
        case "msg repeat": return "请勿重复发送相同弹幕"
        case "max limit exceeded": return "弹幕字数超出当前直播间限制"
        case "room_mute", "you are banned msg": return "当前直播间已开启禁言，暂无法发送弹幕"
        default: return nil
        }
    }
    func sendLiveDanmaku(_ request: LiveDanmakuPostRequest) async throws {
        let trimmed = request.message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw BiliAPIError.api(code: -400, message: "请输入弹幕内容") }
        guard trimmed.count <= DanmakuSendStylePreference.maxMessageLength else {
            throw BiliAPIError.api(code: 1_003_212, message: Self.liveDanmakuPostErrorMessage(code: 1_003_212, fallback: ""))
        }
        guard request.roomID > 0 else { throw BiliAPIError.missingPayload }
        let normalizedRequest = LiveDanmakuPostRequest(
            roomID: request.roomID, message: trimmed, mode: request.mode,
            fontSize: request.fontSize, colorRGB: request.colorRGB, bubble: request.bubble)
        let (csrf, context) = try await requireInteractionCSRF()
        let body = normalizedRequest.formFields(
            csrf: csrf, rndSeconds: Int64(Date().timeIntervalSince1970))
        let response: BiliResponse<LiveDanmakuPostResponse> = try await postForm(
            base: liveAPIURL, path: "/msg/send", body: body,
            referer: "https://live.bilibili.com/\(normalizedRequest.roomID)",
            userAgent: Self.webUserAgent, cookieHeader: context.cookieHeader,
            retryPolicy: BiliNetworkRetryPolicy(
                label: "liveDanmakuPost", attempts: 1, baseDelayNanoseconds: 0, maxDelayNanoseconds: 0,
                jitterNanoseconds: 0, retryMethods: []))
        guard response.code == 0 else {
            throw BiliAPIError.api(
                code: response.code,
                message: Self.liveDanmakuPostErrorMessage(code: response.code, fallback: response.displayMessage ?? ""))
        }
        if let softReject = Self.liveDanmakuSoftRejectMessage(for: response.msg)
            ?? Self.liveDanmakuSoftRejectMessage(for: response.message)
        {
            throw BiliAPIError.api(code: 1_990_000, message: softReject)
        }
    }
    func fetchFollowedLiveRooms(page: Int, pageSize: Int) async throws -> FollowedLiveRoomsData {
        let identity = requestSnapshot(purpose: .main)
        guard identity.isLoggedIn else { throw BiliAPIError.missingSESSDATA }
        return try await getPayload(
            base: liveAPIURL, path: "/xlive/web-ucenter/v1/xfetter/FeedList", query: [
                "page": String(page), "page_size": String(pageSize), "platform": "web", "ignoreRecord": "1",
                "hit_ab": "true", ], referer: "https://live.bilibili.com", cookieHeader: identity.cookieHeader,
            cachePolicy: .reloadIgnoringLocalCacheData)
    }
    private func fetchLiveStreamInfoAttempt(roomID: Int, query: [String: String], stageName: String) async throws
        -> LiveStreamAttemptOutcome {
        let attemptStart = CACurrentMediaTime()
        let response: BiliResponse<LivePlayInfoData> = try await get(
            base: liveAPIURL, path: "/xlive/web-room/v2/index/getRoomPlayInfo", query: query,
            referer: "https://live.bilibili.com/\(roomID)", userAgent: Self.webUserAgent,
            cachePolicy: .reloadIgnoringLocalCacheData, priority: URLSessionTask.highPriority, timeoutInterval: 6)
        try response.checkCode()
        return LiveStreamAttemptOutcome(
            stageName: stageName, candidates: response.payload?.playableURLCandidates ?? [],
            qualities: response.payload?.availableQualities ?? [],
            elapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: attemptStart))
    }
    private func fetchLegacyLiveStreamCandidates(roomID: Int) async throws -> [LiveStreamURLCandidate] {
        let response: BiliResponse<LiveRoomPlayURLData> = try await get(
            base: liveAPIURL, path: "/room/v1/Room/playUrl",
            query: ["cid": String(roomID), "quality": "4", "platform": "h5"],
            referer: "https://live.bilibili.com/\(roomID)", userAgent: Self.mobileUserAgent,
            cachePolicy: .reloadIgnoringLocalCacheData, priority: URLSessionTask.highPriority, timeoutInterval: 6)
        try response.checkCode()
        let candidates = response.payload?.playableURLCandidates ?? []
        guard !candidates.isEmpty else { throw BiliAPIError.missingPayload }
        return candidates
    }
    private nonisolated struct DynamicSnapshotValidationEnvelope: Decodable {
        let code: Int?
        let hasData: Bool
        enum CodingKeys: String, CodingKey { case code, data }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            code = c.lossyInt(.code)
            hasData = c.contains(.data) && ((try? c.decodeNil(forKey: .data)) == false)
        }
    }
    private nonisolated struct LossyDecodableElement<T: Decodable>: Decodable {
        let value: T?
        init(from decoder: Decoder) throws { value = try? T(from: decoder) }
    }
    private nonisolated struct LiveRoomsFallbackData: Decodable {
        let rooms: [LiveRoom]
        enum CodingKeys: String, CodingKey {
            case recommendRoomList = "recommend_room_list", roomList = "room_list", list
        }
        init(from decoder: Decoder) throws {
            guard let c = try? decoder.container(keyedBy: CodingKeys.self) else {
                rooms = []
                return
            }
            for key in [CodingKeys.recommendRoomList, .roomList, .list] {
                if var array = try? c.nestedUnkeyedContainer(forKey: key) {
                    var decoded = [LiveRoom]()
                    if let count = array.count { decoded.reserveCapacity(count) }
                    while !array.isAtEnd {
                        if let room = (try? array.decode(LossyDecodableElement<LiveRoom>.self))?.value,
                            room.roomID > 0 {
                            decoded.append(room)
                        }
                    }
                    if !decoded.isEmpty {
                        rooms = decoded
                        return
                    }
                }
            }
            rooms = []
        }
    }
    private nonisolated struct LiveRoomsFallbackEnvelope: Decodable {
        let data: LiveRoomsFallbackData?
        enum CodingKeys: String, CodingKey { case data }
        init(from decoder: Decoder) throws {
            guard let c = try? decoder.container(keyedBy: CodingKeys.self) else {
                data = nil
                return
            }
            data = try? c.decodeIfPresent(LiveRoomsFallbackData.self, forKey: .data)
        }
    }
    nonisolated static func isValidDynamicSnapshotPayload(_ data: Data) -> Bool {
        guard let envelope = try? JSONDecoder.bili.decode(DynamicSnapshotValidationEnvelope.self, from: data) else {
            return false
        }
        return envelope.code == 0 && envelope.hasData
    }
    nonisolated static func decodeLiveRoomsFallback(from data: Data) throws -> [LiveRoom] {
        try JSONDecoder.bili.decode(LiveRoomsFallbackEnvelope.self, from: data).data?.rooms ?? []
    }
}

extension DynamicJSONValue {
    fileprivate nonisolated subscript(key: String) -> DynamicJSONValue? { objectValueForDynamicParsing?[key] }
    fileprivate nonisolated var arrayValue: [DynamicJSONValue]? {
        if case .array(let array) = self { return array }
        return nil
    }
    fileprivate nonisolated var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }
}
