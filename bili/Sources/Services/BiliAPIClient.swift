import CryptoKit
import Foundation
import OSLog
import QuartzCore
import Security
import os

nonisolated enum BiliAPIError: LocalizedError, Sendable {
    case invalidURL, emptyData, missingPayload, missingSESSDATA, missingCSRF, emptyPlayURL
    case api(code: Int, message: String?)
    case unsupportedHardwarePlayback(String)
    var errorDescription: String? {
        switch self {
        case .invalidURL: return "Invalid URL"
        case .emptyData: return "Empty response"
        case .api(let code, let message): return "API \(code): \(message ?? "Unknown error")"
        case .missingPayload: return "Missing response data"
        case .missingSESSDATA: return "Login cookie not found"
        case .missingCSRF: return "登录 Cookie 中缺少 bili_jct，无法提交互动操作"
        case .emptyPlayURL: return "播放接口没有返回清晰度或播放地址"
        case .unsupportedHardwarePlayback(let detail): return detail.isEmpty ? "播放接口没有返回可硬解的 HEVC/AAC 播放地址" : detail
        }
    }
}

nonisolated protocol BiliCacheableAPIResponse { var shouldCacheResponseData: Bool { get } }

nonisolated extension BiliResponse: BiliCacheableAPIResponse {
    var shouldCacheResponseData: Bool { code == 0 }
    func checkCode() throws {
        guard code == 0 else { throw BiliAPIError.api(code: code, message: displayMessage) }
    }
    func unwrap() throws -> T {
        try checkCode()
        guard let payload else { throw BiliAPIError.missingPayload }
        return payload
    }
}

extension JSONDecoder {
    nonisolated static let bili = JSONDecoder()
}

extension JSONEncoder {
    nonisolated static let bili = JSONEncoder()
}

nonisolated struct WBIKeys: Codable, Sendable {
    let imgKey, subKey: String
}

nonisolated enum WBISigner {
    private static let mixinKeyEncTab: [Int] = [46, 47, 18, 2, 53, 8, 23, 32, 15, 50, 10, 31, 58, 3, 45, 35, 27, 43, 5,
        49, 33, 9, 42, 19, 29, 28, 14, 39, 12, 38, 41, 13, 37, 48, 7, 16, 24, 55, 40, 61, 26, 17, 0, 1, 60, 51, 30, 4,
        22, 25, 54, 21, 56, 59, 6, 63, 57, 62, 11, 36, 20, 34, 44, 52]
    private static let allowed = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~")
    static func sign(_ params: [String: String], keys: WBIKeys, timestamp: Int = Int(Date().timeIntervalSince1970))
        -> [String: String] {
        let mixinKey = makeMixinKey(imgKey: keys.imgKey, subKey: keys.subKey)
        var all = params
        all["wts"] = String(timestamp)
        let query = all.keys.sorted().map { key in
            let rawValue = all[key] ?? ""
            let sanitized = sanitizeWBIValue(rawValue)
            let encoded = sanitized.addingPercentEncoding(withAllowedCharacters: allowed) ?? sanitized
            return "\(key)=\(encoded)"
        }.joined(separator: "&")
        all["w_rid"] = BiliAPIClient.md5Hex(query + mixinKey)
        return all
    }
    static func sanitizeWBIValue(_ value: String) -> String {
        let utf8 = value.utf8
        guard utf8.contains(where: { $0 == 0x21 || $0 == 0x27 || $0 == 0x28 || $0 == 0x29 || $0 == 0x2A }) else {
            return value
        }
        var filtered = String.UnicodeScalarView()
        filtered.reserveCapacity(value.unicodeScalars.count)
        for scalar in value.unicodeScalars {
            switch scalar.value {
            case 0x21, 0x27, 0x28, 0x29, 0x2A: continue
            default: filtered.append(scalar)
            }
        }
        return String(filtered)
    }
    private static func makeMixinKey(imgKey: String, subKey: String) -> String {
        let combined = Array((imgKey + subKey).utf8)
        var bytes: [UInt8] = []
        bytes.reserveCapacity(32)
        for index in mixinKeyEncTab.prefix(32) where combined.indices.contains(index) {
            bytes.append(combined[index])
        }
        return String(decoding: bytes, as: UTF8.self)
    }
}

nonisolated enum BiliAppSigner {
    enum Profile: Sendable, Equatable {
        case androidPhone, androidHD, androidLogin, androidTV
        private var spec:
            (key: String, secret: String, build: String, ver: String, mobi: String, model: String, dev: String,
                appId: Int, name: String) {
            switch self {
            case .androidPhone:
                return ("1d8b6e7d45233436", "560c52ccd288fed045859ed18bffd973", "7610300", "7.61.0", "android",
                    "phone", "phone", 1, "android-phone")
            case .androidHD:
                return ("dfca71928277209b", "b5475a8825547a4fc26c7d518eaaa02e", "2001100", "2.0.1", "android_hd",
                    "android_hd", "pad", 5, "android-hd")
            case .androidLogin:
                return ("783bbb7264451d82", "2653583c8873dea268ab9386918b1d65", "8430300", "8.43.0", "android",
                    "android", "phone", 1, "android-login")
            case .androidTV:
                return ("4409e2ce8ffd12b8", "59b43e04ad6965f34319062b478f83dd", "144000", "1.44.0", "android_tv_yst",
                    "android_tv_yst", "tv", 9, "android-tv")
            }
        }
        var appKey: String { spec.key }
        var appSecret: String { spec.secret }
        var build: String { spec.build }
        var appVersion: String { spec.ver }
        var mobiApp: String { spec.mobi }
        var platform: String { "android" }
        var channel: String { "master" }
        var statistics: String { #"{"appId":\#(spec.appId),"platform":3,"version":"\#(spec.ver)","abtest":""}"# }
        var device: String { spec.dev }
        var appKeyHeader: String { spec.mobi }
        var displayName: String { spec.name }
        var userAgent: String {
            let s = spec
            return
                "Mozilla/5.0 BiliDroid/\(s.ver) (bbcallen@gmail.com) os/android model/\(s.model) mobi_app/\(s.mobi) build/\(s.build) channel/master innerVer/\(s.build) osVer/15 network/2"
        }
    }
    private static let allowed = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()")
    static func sign(_ params: [String: String], profile: Profile = .androidHD,
        timestamp: Int = Int(Date().timeIntervalSince1970)) -> [String: String] {
        var all = params
        all["appkey"] = profile.appKey
        all["ts"] = String(timestamp)
        let query = all.keys.sorted().map { key in
            let k = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
            let v = (all[key] ?? "").addingPercentEncoding(withAllowedCharacters: allowed) ?? (all[key] ?? "")
            return "\(k)=\(v)"
        }.joined(separator: "&")
        all["sign"] = BiliAPIClient.md5Hex(query + profile.appSecret)
        return all
    }
}

struct CachedPlayURLFailure {
    let error: BiliAPIError
    let expiresAt: CFTimeInterval
}

nonisolated struct PendingPlayURLRequestKey: Hashable, Sendable {
    let cacheKey: PlayURLCacheKey
    let scope: PlayURLCacheLoginScope
}

nonisolated struct PendingPlayURLRequest: Sendable {
    let id: UUID
    let task: Task<PlayURLData, Error>
}

nonisolated struct PendingPlayURLStageRequest: Sendable {
    let id: UUID
    let task: Task<PlayURLData, Error>
}

nonisolated enum HomeRecommendClaimResult: Sendable {
    case prewarmedVideos([VideoItem])
    case inFlightTask(Task<[VideoItem], Error>)
    case none
}

actor BiliAPIClientState {
    private struct PersistedWBIKeys: Codable {
        let keys: WBIKeys
        let storedAt: Date
    }
    private struct PrewarmedHomeRecommendResult {
        let key: String
        let videos: [VideoItem]
        let storedAt: Date
    }
    private static let persistedWBIKeysKey = "cc.bili.persisted-wbi-keys.v1"
    private let playURLFailureCacheLimit = 96
    private var cachedWBIKeys: WBIKeys?
    private var cachedWBIKeysDate: Date?
    private var wbiKeysTask: Task<WBIKeys, Error>?
    private var navTask: Task<NavUserInfo, Error>?
    private var riskControlTask: Task<Void, Never>?
    private var riskControlTaskID: UUID?
    private var activatedRiskControlKeys: Set<String> = []
    private var appTokenRefreshTask: Task<Void, Never>?
    private var appTokenRefreshTaskID: UUID?
    private var videoListTasks: [String: Task<[VideoItem], Error>] = [:]
    private var prewarmedHomeRecommend: PrewarmedHomeRecommendResult?
    private var foregroundClaimedPrewarmKeys: Set<String> = []
    private var videoDetailTasks: [String: Task<VideoItem, Error>] = [:]
    private var uploaderProfileTasks: [Int: Task<UploaderProfile, Error>] = [:]
    private var appRecommendFeedIndex: Int?
    private var appFallbackWebFreshIndex = 0
    /// The portrait player's own recommendation cursor (Issue #78), kept apart from the home feed's.
    private var portraitAppRecommendFeedIndex: Int?
    private var portraitAppFallbackWebFreshIndex = 0
    private let startupWBIHealth = StartupWBIHealthStore()
    private let startupWBIRouteHints = StartupWBIRouteHintStore()
    private var playURLFailureCache: [String: CachedPlayURLFailure] = [:]
    private var playURLRequestTasks: [PendingPlayURLRequestKey: PendingPlayURLRequest] = [:]
    private var playURLStageTasks: [String: PendingPlayURLStageRequest] = [:]
    nonisolated static func isCachedWBIKeyFresh(storedAt: Date, now: Date = Date()) -> Bool {
        let age = now.timeIntervalSince(storedAt)
        guard age >= 0, age < 12 * 60 * 60 else { return false }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? TimeZone(secondsFromGMT: 8 * 3600)!
        return calendar.isDate(storedAt, inSameDayAs: now)
    }
    func freshCachedWBIKeys(now: Date = Date()) -> WBIKeys? {
        if let keys = cachedWBIKeys, let date = cachedWBIKeysDate {
            if Self.isCachedWBIKeyFresh(storedAt: date, now: now) {
                return keys
            }
            cachedWBIKeys = nil
            cachedWBIKeysDate = nil
        }
        guard let data = UserDefaults.standard.data(forKey: Self.persistedWBIKeysKey),
            let persisted = try? JSONDecoder.bili.decode(PersistedWBIKeys.self, from: data)
        else { return nil }
        guard Self.isCachedWBIKeyFresh(storedAt: persisted.storedAt, now: now) else {
            UserDefaults.standard.removeObject(forKey: Self.persistedWBIKeysKey)
            return nil
        }
        cachedWBIKeys = persisted.keys
        cachedWBIKeysDate = persisted.storedAt
        return persisted.keys
    }
    func storeWBIKeys(_ keys: WBIKeys) {
        cachedWBIKeys = keys
        cachedWBIKeysDate = Date()
        wbiKeysTask = nil
        if let data = try? JSONEncoder.bili.encode(PersistedWBIKeys(keys: keys, storedAt: Date())) {
            UserDefaults.standard.set(data, forKey: Self.persistedWBIKeysKey)
        }
    }
    func clearWBIKeys() {
        cachedWBIKeys = nil
        cachedWBIKeysDate = nil
        wbiKeysTask = nil
        UserDefaults.standard.removeObject(forKey: Self.persistedWBIKeysKey)
    }
    func wbiKeysFetchTask() -> Task<WBIKeys, Error>? { wbiKeysTask }
    func setWBIKeysFetchTask(_ task: Task<WBIKeys, Error>) { wbiKeysTask = task }
    func clearWBIKeysFetchTask() { wbiKeysTask = nil }
    func navUserTask() -> Task<NavUserInfo, Error>? { navTask }
    func setNavUserTask(_ task: Task<NavUserInfo, Error>) { navTask = task }
    func clearNavUserTask() { navTask = nil }
    func joinOrStartRiskControlTask(id: UUID, factory: @Sendable () -> Task<Void, Never>) -> (task: Task<Void, Never>, isOwner: Bool) {
        if let existing = riskControlTask { return (existing, false) }
        let task = factory()
        riskControlTask = task
        riskControlTaskID = id
        return (task, true)
    }
    func clearInFlightRiskControlTask(id: UUID) {
        guard riskControlTaskID == id else { return }
        riskControlTask = nil
        riskControlTaskID = nil
    }
    func joinOrStartAppTokenRefreshTask(
        id: UUID, factory: @Sendable () -> Task<Void, Never>
    ) -> (task: Task<Void, Never>, isOwner: Bool) {
        if let existing = appTokenRefreshTask { return (existing, false) }
        let task = factory()
        appTokenRefreshTask = task
        appTokenRefreshTaskID = id
        return (task, true)
    }
    func finishAppTokenRefreshTask(id: UUID) {
        guard appTokenRefreshTaskID == id else { return }
        appTokenRefreshTask = nil
        appTokenRefreshTaskID = nil
    }
    func isRiskControlActivated(for key: String) -> Bool { activatedRiskControlKeys.contains(key) }
    func markRiskControlActivated(for key: String) { activatedRiskControlKeys.insert(key) }
    func videoListTask(for key: String) -> Task<[VideoItem], Error>? { videoListTasks[key] }
    func setVideoListTask(_ task: Task<[VideoItem], Error>, for key: String) { videoListTasks[key] = task }
    func clearVideoListTask(for key: String) { videoListTasks[key] = nil }
    func clearHomeRecommendState() {
        appRecommendFeedIndex = nil
        appFallbackWebFreshIndex = 0
        portraitAppRecommendFeedIndex = nil
        portraitAppFallbackWebFreshIndex = 0
        prewarmedHomeRecommend = nil
        foregroundClaimedPrewarmKeys.removeAll()
        videoListTasks = videoListTasks.filter { !$0.key.hasPrefix("recommend|") }
    }
    func claimPrewarmOrActiveRecommendTask(for key: String, allowPrewarmHandoff: Bool, maxAge: TimeInterval = 8)
        -> HomeRecommendClaimResult {
        if allowPrewarmHandoff, let entry = prewarmedHomeRecommend {
            prewarmedHomeRecommend = nil
            if entry.key == key, Date().timeIntervalSince(entry.storedAt) <= maxAge {
                return .prewarmedVideos(entry.videos)
            }
        }
        if let task = videoListTasks[key] {
            foregroundClaimedPrewarmKeys.insert(key)
            return .inFlightTask(task)
        }
        return .none
    }
    func finishPrewarmRecommendTask(for key: String, videos: [VideoItem]) {
        videoListTasks[key] = nil
        if foregroundClaimedPrewarmKeys.remove(key) == nil, !videos.isEmpty {
            prewarmedHomeRecommend = PrewarmedHomeRecommendResult(key: key, videos: videos, storedAt: Date())
        }
    }
    func failPrewarmRecommendTask(for key: String) {
        videoListTasks[key] = nil
        foregroundClaimedPrewarmKeys.remove(key)
    }
    func appRecommendFeedIndex(defaulting defaultIndex: Int, scope: RecommendFeedCursorScope = .home) -> Int {
        switch scope {
        case .home: appRecommendFeedIndex ?? defaultIndex
        case .portraitFeed: portraitAppRecommendFeedIndex ?? defaultIndex
        }
    }
    func setAppRecommendFeedIndex(_ index: Int?, scope: RecommendFeedCursorScope = .home) {
        let stored = (index ?? 0) > 0 ? index : nil
        switch scope {
        case .home: appRecommendFeedIndex = stored
        case .portraitFeed: portraitAppRecommendFeedIndex = stored
        }
    }
    func nextAppFallbackWebFreshIndex(for requestedFreshIndex: Int, scope: RecommendFeedCursorScope = .home) -> Int {
        guard requestedFreshIndex == 0 else { return requestedFreshIndex }
        switch scope {
        case .home:
            let current = appFallbackWebFreshIndex
            appFallbackWebFreshIndex += 1
            return current
        case .portraitFeed:
            let current = portraitAppFallbackWebFreshIndex
            portraitAppFallbackWebFreshIndex += 1
            return current
        }
    }
    func videoDetailTask(for bvid: String) -> Task<VideoItem, Error>? { videoDetailTasks[bvid] }
    func setVideoDetailTask(_ task: Task<VideoItem, Error>, for bvid: String) { videoDetailTasks[bvid] = task }
    func clearVideoDetailTask(for bvid: String) { videoDetailTasks[bvid] = nil }
    func clearVideoDetailTasks(containing bvid: String) {
        for key in videoDetailTasks.keys.filter({ $0.hasPrefix("bvid:\(bvid)|") }) {
            videoDetailTasks[key]?.cancel()
            videoDetailTasks[key] = nil
        }
    }
    func uploaderProfileTask(for mid: Int) -> Task<UploaderProfile, Error>? { uploaderProfileTasks[mid] }
    func setUploaderProfileTask(_ task: Task<UploaderProfile, Error>, for mid: Int) { uploaderProfileTasks[mid] = task }
    func clearUploaderProfileTask(for mid: Int) { uploaderProfileTasks[mid] = nil }
    func startupWBISuppressionStatus() async -> StartupWBISuppressionStatus? {
        await startupWBIHealth.suppressionStatus()
    }
    func recordStartupWBISuccess() async -> Bool { await startupWBIHealth.recordSuccess() }
    func recordStartupWBIFailure(reason: String) async -> StartupWBIHealthUpdate {
        await startupWBIHealth.recordFailure(reason: reason)
    }
    func startupWBIRouteHint(for key: StartupWBIRouteHintKey) async -> StartupWBIRouteHint? {
        await startupWBIRouteHints.hint(for: key)
    }
    func storeStartupWBIRouteHint(_ hint: StartupWBIRouteHint, for key: StartupWBIRouteHintKey) async {
        await startupWBIRouteHints.store(hint, for: key)
    }
    func pendingPlayURLRequest(for key: PendingPlayURLRequestKey) -> PendingPlayURLRequest? { playURLRequestTasks[key] }
    func insertPendingPlayURLRequestIfAbsent(_ request: PendingPlayURLRequest, for key: PendingPlayURLRequestKey)
        -> PendingPlayURLRequest? {
        if let existing = playURLRequestTasks[key] { return existing }
        playURLRequestTasks[key] = request
        return nil
    }
    func clearPendingPlayURLRequest(for key: PendingPlayURLRequestKey, id: UUID) {
        if playURLRequestTasks[key]?.id == id { playURLRequestTasks[key] = nil }
    }
    func playURLStageTask(for key: String) -> PendingPlayURLStageRequest? { playURLStageTasks[key] }
    func insertPlayURLStageTaskIfAbsent(_ request: PendingPlayURLStageRequest, for key: String)
        -> PendingPlayURLStageRequest? {
        if let existing = playURLStageTasks[key] { return existing }
        playURLStageTasks[key] = request
        return nil
    }
    func clearPlayURLStageTask(for key: String, id: UUID) {
        if playURLStageTasks[key]?.id == id { playURLStageTasks[key] = nil }
    }
    func clearPlayURLFailuresAndTasks(containing bvid: String) async {
        guard !bvid.isEmpty else { return }
        await startupWBIRouteHints.clear(containing: bvid)
        for key in playURLFailureCache.keys.filter({ $0.contains("|\(bvid)|") }) { playURLFailureCache[key] = nil }
        for key in playURLStageTasks.keys.filter({ $0.contains("|\(bvid)|") }) {
            playURLStageTasks[key]?.task.cancel()
            playURLStageTasks[key] = nil
        }
        for key in playURLRequestTasks.keys.filter({ $0.cacheKey.bvid == bvid }) {
            playURLRequestTasks[key]?.task.cancel()
            playURLRequestTasks[key] = nil
        }
    }
    func clearAllPlayURLFailuresAndTasks() async {
        await startupWBIRouteHints.clear()
        playURLFailureCache.removeAll()
        playURLStageTasks.values.forEach { $0.task.cancel() }
        playURLStageTasks.removeAll()
        playURLRequestTasks.values.forEach { $0.task.cancel() }
        playURLRequestTasks.removeAll()
    }
    func cachedPlayURLFailure(for key: String) -> BiliAPIError? {
        let now = CACurrentMediaTime()
        if let cached = playURLFailureCache[key] {
            if cached.expiresAt > now { return cached.error }
            playURLFailureCache[key] = nil
        }
        playURLFailureCache = playURLFailureCache.filter { $0.value.expiresAt > now }
        return nil
    }
    func storePlayURLFailure(_ error: Error, for key: String) {
        guard let cacheableError = BiliAPIClient.cacheablePlayURLFailure(error) else { return }
        let now = CACurrentMediaTime()
        playURLFailureCache[key] = CachedPlayURLFailure(
            error: cacheableError, expiresAt: now + BiliAPIClient.playURLFailureTTL(for: cacheableError))
        playURLFailureCache = playURLFailureCache.filter { $0.value.expiresAt > now }
        guard playURLFailureCache.count > playURLFailureCacheLimit else { return }
        let overflow = playURLFailureCache.count - playURLFailureCacheLimit
        for key in playURLFailureCache.sorted(by: { $0.value.expiresAt < $1.value.expiresAt }).prefix(overflow).map(
            \.key) { playURLFailureCache[key] = nil }
    }
}

nonisolated final class PendingTaskWaiter<Value: Sendable>: Sendable {
    private struct State: Sendable {
        var continuation: CheckedContinuation<Value, Error>?
        var result: Result<Value, Error>?
    }
    private let state = OSAllocatedUnfairLock(initialState: State())
    func value() async throws -> Value {
        try await withCheckedThrowingContinuation { continuation in
            let existing: Result<Value, Error>? = state.withLock { s in
                if let result = s.result { return result }
                s.continuation = continuation
                return nil
            }
            if let existing { continuation.resume(with: existing) }
        }
    }
    func succeed(_ value: Value) { complete(.success(value)) }
    func fail(_ error: Error) { complete(.failure(error)) }
    private func complete(_ result: Result<Value, Error>) {
        let continuation: CheckedContinuation<Value, Error>? = state.withLock { s in
            guard s.result == nil else { return nil }
            s.result = result
            defer { s.continuation = nil }
            return s.continuation
        }
        continuation?.resume(with: result)
    }
}

nonisolated struct InteractionRequestContext: Sendable {
    let cookieHeader: String
    let appAccessKey: String?
    let isLoggedIn: Bool
    let csrfToken: String?
    let currentUserMID: Int?
}

nonisolated struct AccountLibraryRequestContext: Sendable {
    let cookieHeader: String
    let isLoggedIn: Bool
    let currentUserMID: Int?
}

nonisolated struct HomeRecommendRequestContext: Sendable {
    let cookieHeader, anonymousCookieHeader: String
    let appAccessKey: String?
    let identityKey: String
    let isLoggedIn, guestModeEnabled: Bool
    let feedSource: HomeRecommendFeedSourcePreference
}

nonisolated struct PlaybackHistoryRequestContext: Sendable {
    let cookieHeader: String
    let appAccessKey: String?
    let isLoggedIn: Bool
    let csrfToken: String?
    let isAccountPurposeEnabled: Bool
}

nonisolated struct VideoListenPlaylistRequestContext: Sendable {
    let cookieHeader, anonymousCookieHeader: String
    let appAccessKey: String?
    let guestModeEnabled: Bool
}

nonisolated struct BiliAPITransportRequestContext: Sendable {
    let cookieHeader, anonymousCookieHeader: String
    let isLoggedIn: Bool
    let csrfToken: String?
    let guestModeEnabled: Bool
}

nonisolated final class BiliAPIClient: @unchecked Sendable {
    let baseURL = URL(string: "https://api.bilibili.com")!
    let appURL = URL(string: "https://app.bilibili.com")!
    let commentURL = URL(string: "https://comment.bilibili.com")!
    let searchSuggestURL = URL(string: "https://s.search.bilibili.com")!
    static let mobileUserAgent =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
    static let webUserAgent =
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
    let session: URLSession
    let sessionStore: SessionStore
    let libraryStore: LibraryStore
    let homeRecommendDiagnosticsStore: HomeRecommendDiagnosticsStore
    let playURLCache: PlayURLCache
    let autoEnsureRiskControlBeforeWrite: Bool
    let webPagePlayInfoStreamFetch: @Sendable (URLRequest, Float) async throws -> BiliWebPagePlayInfoStreamResult
    let state = BiliAPIClientState()
    static let uploaderLogger = Logger(subsystem: "cc.bili", category: "Uploader")
    init(
        session: URLSession = .shared, sessionStore: SessionStore, libraryStore: LibraryStore,
        homeRecommendDiagnosticsStore: HomeRecommendDiagnosticsStore, playURLCache: PlayURLCache = .shared,
        autoEnsureRiskControlBeforeWrite: Bool =
            ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil,
        webPagePlayInfoStreamFetch:
            @escaping @Sendable (URLRequest, Float) async throws -> BiliWebPagePlayInfoStreamResult = {
                request, priority in
                try await BiliWebPagePlayInfoStreamingSession.shared.fetch(request: request, priority: priority)
            }
    ) {
        self.session = session
        self.sessionStore = sessionStore
        self.libraryStore = libraryStore
        self.homeRecommendDiagnosticsStore = homeRecommendDiagnosticsStore
        self.playURLCache = playURLCache
        self.autoEnsureRiskControlBeforeWrite = autoEnsureRiskControlBeforeWrite
        self.webPagePlayInfoStreamFetch = webPagePlayInfoStreamFetch
    }
    struct RequestSnapshot: Sendable {
        var allowsUploaderCredentials: Bool { isAccountPurposeEnabled && !guestModeEnabled }

        let cookieHeader, anonymousCookieHeader: String
        let appAccessKey: String?
        let homeRecommendIdentityKey: String
        let isLoggedIn: Bool
        let csrfToken: String?
        let currentUserMID, preferredVideoQuality, cellularPreferredVideoQuality: Int?
        let playbackStreamSourcePreference: PlaybackStreamSourcePreference
        let homeRecommendFeedSourcePreference: HomeRecommendFeedSourcePreference
        let guestModeEnabled: Bool
        let anonymous1080PEnabled: Bool
        let playbackCredentialVersion: Int
        let isAccountPurposeEnabled: Bool
        let effectivePreferredVideoQuality: Int?
    }
    nonisolated func requestSnapshot(purpose: BiliAccountPurpose = .main) -> RequestSnapshot {
        let settings = libraryStore.threadSafeRequestSettings()
        let preferred = settings.preferredVideoQuality
        let cellular = settings.cellularPreferredVideoQuality
        let (account, recommendIdentityKey) = sessionStore.threadSafeRequestCredentials(
            for: purpose, multiAccountEnabled: settings.multiAccountEnabled,
            guestModeEnabled: settings.guestModeEnabled)
        return RequestSnapshot(
            cookieHeader: account.cookieHeader, anonymousCookieHeader: account.anonymousCookieHeader,
            appAccessKey: account.accessKey, homeRecommendIdentityKey: recommendIdentityKey,
            isLoggedIn: account.isLoggedIn, csrfToken: account.csrfToken, currentUserMID: account.accountMID,
            preferredVideoQuality: preferred, cellularPreferredVideoQuality: cellular,
            playbackStreamSourcePreference: settings.playbackStreamSourcePreference,
            homeRecommendFeedSourcePreference: settings.homeRecommendFeedSourcePreference,
            guestModeEnabled: settings.guestModeEnabled, anonymous1080PEnabled: settings.anonymous1080PEnabled,
            playbackCredentialVersion: account.version,
            isAccountPurposeEnabled: account.isPurposeEnabled,
            effectivePreferredVideoQuality: LibraryStore.effectivePreferredVideoQuality(
                preferred: preferred, cellular: cellular, networkClass: PlaybackEnvironment.current.networkClass))
    }
}

nonisolated extension BiliAPIClient {
    struct AppRecommendHeaderContext {
        let headers: [String: String]
        let fingerprintSource, sessionSource, appKeyHeader: String
    }
    static func awaitSharedTask<Value: Sendable>(_ task: Task<Value, Error>) async throws -> Value {
        let waiter = PendingTaskWaiter<Value>()
        Task(priority: .utility) { do { waiter.succeed(try await task.value) } catch { waiter.fail(error) } }
        return try await withTaskCancellationHandler {
            try await waiter.value()
        } onCancel: { waiter.fail(CancellationError()) }
    }
    static func md5Hex(_ value: String) -> String {
        BiliFastHexEncoder.lowercaseHex(Insecure.MD5.hash(data: Data(value.utf8)))
    }
    static func buildMultipartBody(boundary: String, fields: [String: String], fileField: String, fileName: String,
        mimeType: String, fileData: Data) -> Data {
        var body = Data()
        for (name, value) in fields.sorted(by: { $0.key < $1.key }) {
            body.append(contentsOf: "--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8)
        }
        body.append(
            contentsOf:
                "--\(boundary)\r\nContent-Disposition: form-data; name=\"\(fileField)\"; filename=\"\(fileName)\"\r\nContent-Type: \(mimeType)\r\n\r\n"
                .utf8)
        body.append(fileData)
        body.append(contentsOf: "\r\n--\(boundary)--\r\n".utf8)
        return body
    }
    nonisolated static func extractBalancedJSONObject(from source: Substring) -> String? {
        let bytes = source.utf8
        guard let start = bytes.firstIndex(of: UInt8(ascii: "{")) else { return nil }
        var scanner = JSONObjectBoundaryScanner()
        var index = bytes.index(after: start)
        while index != bytes.endIndex {
            if scanner.closesObject(bytes[index]) {
                return String(decoding: bytes[start...index], as: UTF8.self)
            }
            bytes.formIndex(after: &index)
        }
        return nil
    }
    static func extractMarkedJSONObject(from html: String, markers: [String]) -> Data? {
        markers.lazy.compactMap { marker in
            html.range(of: marker).flatMap { extractBalancedJSONObject(from: html[$0.upperBound...]) }?.data(using: .utf8)
        }.first
    }
    static func piliPodStyleAppRecommendHeaders(
        cookieHeader: String, profile: BiliAppSigner.Profile, appBuvid: String? = nil
    ) -> AppRecommendHeaderContext {
        let buvid = appBuvid.flatMap { BiliRiskControlIdentity.isValidAppBuvid($0) ? $0 : nil } ?? Self.appLoginBuvid()
        let cookieFingerprint =
            cookieValue(named: "buvid_fp", in: cookieHeader) ?? cookieValue(named: "buvid_fp_plain", in: cookieHeader)
        let fingerprint = cookieFingerprint ?? stableHexToken(seed: buvid, length: 64)
        let cookieSession = cookieValue(named: "b_lsid", in: cookieHeader).map { stableHexToken(seed: $0, length: 8) }
        let sessionID = cookieSession ?? stableHexToken(seed: buvid, length: 8)
        let mid = cookieValue(named: "DedeUserID", in: cookieHeader) ?? ""
        var headers = ["buvid": buvid, "fp_local": fingerprint, "fp_remote": fingerprint, "session_id": sessionID,
            "env": "prod", "app-key": profile.appKeyHeader, "x-bili-trace-id": piliPlusTraceID(),
            "x-bili-aurora-eid": BiliRiskControlIdentity.auroraEid(for: mid), "x-bili-aurora-zone": "sh001",
            "bili-http-engine": "cronet"]
        if !mid.isEmpty { headers["x-bili-mid"] = mid }
        return AppRecommendHeaderContext(
            headers: headers, fingerprintSource: cookieFingerprint == nil ? "generated" : "cookie",
            sessionSource: cookieSession == nil ? "generated" : "cookie", appKeyHeader: profile.appKeyHeader)
    }
    static func uploaderAppHeaders(cookieHeader: String, profile: BiliAppSigner.Profile) -> [String: String] {
        piliPodStyleAppRecommendHeaders(cookieHeader: cookieHeader, profile: profile).headers
    }
    static func interactionAppHeaders(cookieHeader: String, profile: BiliAppSigner.Profile) -> [String: String] {
        piliPodStyleAppRecommendHeaders(cookieHeader: cookieHeader, profile: profile).headers
    }
    static func piliPlusTraceID() -> String {
        "\(stableHexToken(seed: UUID().uuidString, length: 32)):\(stableHexToken(seed: UUID().uuidString, length: 16)):0:0"
    }
    static func stableHexToken(seed: String, length: Int) -> String {
        BiliRiskControlIdentity.stableFingerprintHex(seed: seed, length: length)
    }
    func prewarmStartupResources() async {
        let shouldWarmRiskControl: Bool
        if autoEnsureRiskControlBeforeWrite {
            shouldWarmRiskControl = await transportRequestContext().isLoggedIn
        } else {
            shouldWarmRiskControl = false
        }
        let riskControlTask: Task<Void, Never>? =
            shouldWarmRiskControl
            ? Task { [self] in
                await self.ensureRiskControlSessionReady(force: false)
                await self.ensureAppAccessKeyFreshIfNeeded()
            }
            : nil
        _ = try? await fetchNavUser()
        if await state.freshCachedWBIKeys() == nil { await prewarmPlaybackSigningKeys() }
        await riskControlTask?.value
    }
    func preconnectCoreHosts(feedSource: HomeRecommendFeedSourcePreference, force: Bool = false) async {
        let targets: [URL] =
            if force {
                [BiliURLSessionFactory.preconnectAPIURL, BiliURLSessionFactory.preconnectAppAPIURL]
            } else {
                feedSource == .app ? [BiliURLSessionFactory.preconnectAPIURL] : [BiliURLSessionFactory.preconnectAppAPIURL]
            }
        _ = await BiliNetworkPreconnectCoordinator.shared.preconnect(
            urls: targets, using: session, assumesHTTP3: true, force: force)
    }
    func resetPlaybackAuthorizationState() async {
        await state.clearAllPlayURLFailuresAndTasks()
        await ResourceCacheCenter.clearAPI()
    }
    func activeNavUserTask() async -> Task<NavUserInfo, Error>? { await state.navUserTask() }
    func storeNavUserTask(_ task: Task<NavUserInfo, Error>) async { await state.setNavUserTask(task) }
    func clearStoredNavUserTask() async { await state.clearNavUserTask() }
    func clearWBIKeysForDynamicFeed() async { await state.clearWBIKeys() }
    func prewarmPlaybackSigningKeys(priority: Float = URLSessionTask.defaultPriority) async {
        _ = try? await fetchWBIKeys(priority: priority)
    }
    func refreshPlaybackSigningKeys() async throws -> WBIKeys {
        await state.clearWBIKeys()
        return try await fetchWBIKeys(priority: URLSessionTask.highPriority, forcesNetworkRefresh: true)
    }
    func signedWBIQuery(_ query: [String: String]) async throws -> [String: String] {
        WBISigner.sign(query, keys: try await fetchWBIKeys(priority: URLSessionTask.highPriority))
    }
    func storeWBIKeysIfPresent(from info: NavUserInfo) async {
        guard let image = info.wbiImg else { return }
        let keys = WBIKeys(imgKey: Self.fileStem(from: image.imgURL), subKey: Self.fileStem(from: image.subURL))
        guard !keys.imgKey.isEmpty, !keys.subKey.isEmpty else { return }
        await state.storeWBIKeys(keys)
    }
    func fetchWBIKeys(priority: Float = URLSessionTask.defaultPriority, forcesNetworkRefresh: Bool = false) async throws
        -> WBIKeys {
        if !forcesNetworkRefresh, let keys = await state.freshCachedWBIKeys() { return keys }
        if !forcesNetworkRefresh, let task = await state.wbiKeysFetchTask() { return try await task.value }
        if !forcesNetworkRefresh, let navTask = await activeNavUserTask() {
            if let info = try? await navTask.value, let image = info.wbiImg {
                let keys = WBIKeys(imgKey: Self.fileStem(from: image.imgURL), subKey: Self.fileStem(from: image.subURL))
                if !keys.imgKey.isEmpty, !keys.subKey.isEmpty {
                    await state.storeWBIKeys(keys)
                    return keys
                }
            }
            if let keys = await state.freshCachedWBIKeys() { return keys }
        }
        let task = Task<WBIKeys, Error>(priority: priority >= URLSessionTask.highPriority ? .userInitiated : .utility) {
            [self] in
            let response: BiliResponse<NavUserInfo> = try await get(
                base: baseURL, path: "/x/web-interface/nav", query: [:],
                cachePolicy: forcesNetworkRefresh ? .reloadIgnoringLocalCacheData : .useProtocolCachePolicy,
                priority: priority)
            guard let image = response.payload?.wbiImg else {
                try response.checkCode()
                throw BiliAPIError.missingPayload
            }
            return WBIKeys(imgKey: Self.fileStem(from: image.imgURL), subKey: Self.fileStem(from: image.subURL))
        }
        await state.setWBIKeysFetchTask(task)
        do {
            let keys = try await task.value
            await state.storeWBIKeys(keys)
            return keys
        } catch {
            await state.clearWBIKeysFetchTask()
            throw error
        }
    }
    private static func fileStem(from url: String) -> String {
        URL(string: url)?.deletingPathExtension().lastPathComponent ?? ""
    }
    func transportRequestContext(purpose: BiliAccountPurpose = .main) async -> BiliAPITransportRequestContext {
        let s = requestSnapshot(purpose: purpose)
        return BiliAPITransportRequestContext(
            cookieHeader: s.cookieHeader, anonymousCookieHeader: s.anonymousCookieHeader, isLoggedIn: s.isLoggedIn,
            csrfToken: s.csrfToken, guestModeEnabled: s.guestModeEnabled)
    }
    func playbackHistoryRequestContext() async -> PlaybackHistoryRequestContext {
        let s = requestSnapshot(purpose: .historyWrite)
        return PlaybackHistoryRequestContext(cookieHeader: s.cookieHeader, appAccessKey: s.appAccessKey,
            isLoggedIn: s.isLoggedIn, csrfToken: s.csrfToken, isAccountPurposeEnabled: s.isAccountPurposeEnabled)
    }
    func videoListenPlaylistRequestContext() async -> VideoListenPlaylistRequestContext {
        let s = requestSnapshot(purpose: .playback)
        return VideoListenPlaylistRequestContext(
            cookieHeader: s.cookieHeader, anonymousCookieHeader: s.anonymousCookieHeader, appAccessKey: s.appAccessKey,
            guestModeEnabled: s.guestModeEnabled)
    }
    func interactionRequestContext(purpose: BiliAccountPurpose = .interaction) async -> InteractionRequestContext {
        let s = requestSnapshot(purpose: purpose)
        return InteractionRequestContext(cookieHeader: s.cookieHeader, appAccessKey: s.appAccessKey,
            isLoggedIn: s.isLoggedIn, csrfToken: s.csrfToken, currentUserMID: s.currentUserMID)
    }
    func requireInteractionCSRF(purpose: BiliAccountPurpose = .interaction) async throws -> (
        csrf: String, context: InteractionRequestContext) {
        let context = await interactionRequestContext(purpose: purpose)
        guard context.isLoggedIn else { throw BiliAPIError.missingSESSDATA }
        guard let csrf = context.csrfToken, !csrf.isEmpty else { throw BiliAPIError.missingCSRF }
        return (csrf, context)
    }
    func playbackAPIRequestContext() async -> PlaybackAPIRequestContext {
        let s = requestSnapshot(purpose: .playback)
        return PlaybackAPIRequestContext(cookieHeader: s.cookieHeader, anonymousCookieHeader: s.anonymousCookieHeader,
            appAccessKey: s.appAccessKey, effectivePreferredVideoQuality: s.effectivePreferredVideoQuality,
            playbackStreamSourcePreference: s.playbackStreamSourcePreference, isLoggedIn: s.isLoggedIn,
            currentUserMID: s.currentUserMID, guestModeEnabled: s.guestModeEnabled,
            anonymous1080PEnabled: s.anonymous1080PEnabled,
            playbackCredentialVersion: s.playbackCredentialVersion, isAccountPurposeEnabled: s.isAccountPurposeEnabled)
    }
    func videoContentRequestContext() async -> VideoContentRequestContext {
        let s = requestSnapshot()
        return VideoContentRequestContext(
            cookieHeader: s.cookieHeader, guestModeCookieHeader: s.guestModeEnabled ? s.anonymousCookieHeader : nil,
            credentialVersion: s.playbackCredentialVersion)
    }
    func homeRecommendRequestContext() async -> HomeRecommendRequestContext {
        let s = requestSnapshot(purpose: .recommend)
        return HomeRecommendRequestContext(
            cookieHeader: s.cookieHeader, anonymousCookieHeader: s.anonymousCookieHeader, appAccessKey: s.appAccessKey,
            identityKey: s.homeRecommendIdentityKey, isLoggedIn: s.isLoggedIn, guestModeEnabled: s.guestModeEnabled,
            feedSource: s.homeRecommendFeedSourcePreference)
    }
    func accountLibraryRequestContext(purpose: BiliAccountPurpose) async -> AccountLibraryRequestContext {
        let s = requestSnapshot(purpose: purpose)
        return AccountLibraryRequestContext(
            cookieHeader: s.cookieHeader, isLoggedIn: s.isLoggedIn, currentUserMID: s.currentUserMID)
    }
    func liveAccountRequestIdentity() async -> (cookieHeader: String, currentUserMID: Int?) {
        let s = requestSnapshot()
        return (s.cookieHeader, s.currentUserMID)
    }
    func dynamicFeedRequestContext() async -> (cookieHeader: String, anonymousCookieHeader: String, isLoggedIn: Bool,
        currentUserMID: Int?) {
        let s = requestSnapshot(purpose: .dynamicFeed)
        return (s.cookieHeader, s.anonymousCookieHeader, s.isLoggedIn, s.currentUserMID)
    }
    func anonymousCookieHeader(purpose: BiliAccountPurpose = .main) async -> String {
        requestSnapshot(purpose: purpose).anonymousCookieHeader
    }
    func uploaderProfileRequestContext() async -> (cookieHeader: String, anonymousCookieHeader: String,
        appAccessKey: String?, isLoggedIn: Bool) {
        let s = requestSnapshot()
        guard s.allowsUploaderCredentials else {
            return (s.anonymousCookieHeader, s.anonymousCookieHeader, nil, false)
        }
        return (s.cookieHeader, s.anonymousCookieHeader, s.appAccessKey, s.isLoggedIn)
    }
    func transportSession() -> URLSession { session }
    private var usesPersistentDiskCache: Bool { session.configuration.urlCache != nil }
    func getPayload<T: Decodable & Sendable>(base: URL? = nil, path: String, query: [String: String],
        referer: String = "https://www.bilibili.com", userAgent: String? = nil, cookieHeader: String? = nil,
        additionalHeaders: [String: String] = [:], cachePolicy: URLRequest.CachePolicy = .useProtocolCachePolicy,
        responseCachePolicy: BiliAPIResponseCachePolicy? = nil, priority: Float = URLSessionTask.defaultPriority,
        timeoutInterval: TimeInterval? = nil, responseDataObserver: (@Sendable (Data) -> Void)? = nil
    ) async throws -> T {
        let response: BiliResponse<T> = try await get(base: base ?? baseURL, path: path, query: query,
            referer: referer, userAgent: userAgent, cookieHeader: cookieHeader, additionalHeaders: additionalHeaders,
            cachePolicy: cachePolicy, responseCachePolicy: responseCachePolicy, priority: priority,
            timeoutInterval: timeoutInterval, responseDataObserver: responseDataObserver)
        return try response.unwrap()
    }
    func postFormOK(base: URL? = nil, path: String, body: [String: String],
        referer: String = "https://www.bilibili.com", userAgent: String? = nil, cookieHeader: String? = nil,
        additionalHeaders: [String: String] = [:], retryPolicy: BiliNetworkRetryPolicy = .api) async throws {
        let response: BiliResponse<EmptyPayload> = try await postForm(
            base: base ?? baseURL, path: path, body: body, referer: referer, userAgent: userAgent,
            cookieHeader: cookieHeader, additionalHeaders: additionalHeaders, retryPolicy: retryPolicy)
        try response.checkCode()
    }
    func getAppSigned<T: Decodable & Sendable>(
        base: URL, path: String, query: [String: String], userAgent: String,
        additionalHeaders: [String: String] = [:], cachePolicy: URLRequest.CachePolicy = .reloadIgnoringLocalCacheData,
        priority: Float = URLSessionTask.defaultPriority, timeoutInterval: TimeInterval? = nil
    ) async throws -> T {
        let url: URL
        if let fastURL = Self.fastResolvedRequestURL(base: base, path: path, query: query) {
            url = fastURL
        } else {
            guard var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
                throw BiliAPIError.invalidURL
            }
            components.path = path
            if !query.isEmpty {
                components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
            }
            guard let resolved = components.url else { throw BiliAPIError.invalidURL }
            url = resolved
        }
        var request = URLRequest(url: url, cachePolicy: cachePolicy)
        request.networkServiceType = priority >= URLSessionTask.highPriority ? .responsiveData : .default
        if let timeoutInterval { request.timeoutInterval = timeoutInterval }
        request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        request.setValue(BiliURLSessionFactory.responseCompressionHeader, forHTTPHeaderField: "Accept-Encoding")
        request.setValue("zh-CN,zh;q=0.9", forHTTPHeaderField: "Accept-Language")
        if cachePolicy != .useProtocolCachePolicy {
            request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
            request.setValue("no-cache", forHTTPHeaderField: "Pragma")
        }
        for (key, value) in additionalHeaders { request.setValue(value, forHTTPHeaderField: key) }
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let data = try await readData(for: request, priority: priority)
        guard !data.isEmpty else { throw BiliAPIError.emptyData }
        return try await Self.decode(data, priority: priority)
    }
    func postAppSignedForm<T: Decodable & Sendable>(
        base: URL, path: String, query: [String: String] = [:], formFields: [String: String]? = nil,
        userAgent: String, additionalHeaders: [String: String] = [:],
        priority: Float = URLSessionTask.highPriority, retryPolicy: BiliNetworkRetryPolicy = .api
    ) async throws -> T {
        let url: URL
        if let fastURL = Self.fastResolvedRequestURL(base: base, path: path, query: query) {
            url = fastURL
        } else {
            guard var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
                throw BiliAPIError.invalidURL
            }
            components.path = path
            if !query.isEmpty {
                components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
            }
            guard let resolved = components.url else { throw BiliAPIError.invalidURL }
            url = resolved
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = "POST"
        request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        request.setValue(BiliURLSessionFactory.responseCompressionHeader, forHTTPHeaderField: "Accept-Encoding")
        request.setValue("zh-CN,zh;q=0.9", forHTTPHeaderField: "Accept-Language")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        request.setValue("no-cache", forHTTPHeaderField: "Pragma")
        for (key, value) in additionalHeaders { request.setValue(value, forHTTPHeaderField: key) }
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        if let formFields {
            request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
            request.httpBody = Self.formBody(from: formFields)
        }
        let (data, _) = try await data(for: request, priority: priority, retryPolicy: retryPolicy)
        guard !data.isEmpty else { throw BiliAPIError.emptyData }
        return try await Self.decode(data, priority: priority)
    }
    func get<T: Decodable & Sendable>(base: URL, path: String, query: [String: String],
        referer: String = "https://www.bilibili.com", userAgent: String? = nil, cookieHeader: String? = nil,
        additionalHeaders: [String: String] = [:], cachePolicy: URLRequest.CachePolicy = .useProtocolCachePolicy,
        responseCachePolicy: BiliAPIResponseCachePolicy? = nil, priority: Float = URLSessionTask.defaultPriority,
        timeoutInterval: TimeInterval? = nil, responseDataObserver: (@Sendable (Data) -> Void)? = nil
    ) async throws -> T {
        var request = try await makeRequest(
            base: base, path: path, query: query, referer: referer, userAgent: userAgent, cookieHeader: cookieHeader,
            additionalHeaders: additionalHeaders, cachePolicy: cachePolicy)
        request.networkServiceType = priority >= URLSessionTask.highPriority ? .responsiveData : .default
        if let timeoutInterval { request.timeoutInterval = timeoutInterval }
        let bypassesLocalCache = cachePolicy == .reloadIgnoringLocalCacheData
        let responseCacheKey = (!bypassesLocalCache ? responseCachePolicy : nil).flatMap { _ in
            Self.responseCacheKey(for: request)
        }
        let cacheEpoch = BiliAPIResponseCacheEpoch.current
        if let responseCachePolicy, !bypassesLocalCache, let responseCacheKey {
            if let freshObject = BiliAPIDecodedObjectCache.shared.freshValue(for: responseCacheKey, as: T.self) {
                return freshObject
            }
            if let hit = await BiliAPIResponseMemoryCache.shared.freshEntry(for: responseCacheKey) {
                guard !hit.data.isEmpty else { throw BiliAPIError.emptyData }
                let decoded: T = try await Self.decode(hit.data, priority: priority)
                let now = Date()
                let remaining = hit.remainingPolicy(cappedBy: responseCachePolicy, at: now)
                BiliAPIDecodedObjectCache.shared.store(
                    decoded, for: responseCacheKey, policy: remaining, now: now, expectedEpoch: cacheEpoch)
                return decoded
            }
        }
        if let responseCachePolicy, responseCachePolicy.staleTTL > responseCachePolicy.freshTTL,
            !bypassesLocalCache, let responseCacheKey {
            if let staleObject = BiliAPIDecodedObjectCache.shared.staleValue(for: responseCacheKey, as: T.self) {
                refreshResponseCacheInBackground(request, responseType: T.self, cacheKey: responseCacheKey,
                    policy: responseCachePolicy, cacheEpoch: cacheEpoch, priority: priority,
                    responseDataObserver: responseDataObserver)
                return staleObject
            }
            if let staleData = await BiliAPIResponseMemoryCache.shared.staleData(for: responseCacheKey),
                let decoded: T = try? await Self.decode(staleData, priority: priority) {
                refreshResponseCacheInBackground(request, responseType: T.self, cacheKey: responseCacheKey,
                    policy: responseCachePolicy, cacheEpoch: cacheEpoch, priority: priority,
                    responseDataObserver: responseDataObserver)
                return decoded
            }
            if usesPersistentDiskCache, BiliAPIResponseDiskCache.shouldPersist(policy: responseCachePolicy),
                let diskEntry = await BiliAPIResponseDiskCache.shared.loadAsync(for: responseCacheKey, allowingStale: true),
                let decoded: T = try? await Self.decode(diskEntry.data, priority: priority) {
                let now = Date()
                let remaining = diskEntry.remainingPolicy(cappedBy: responseCachePolicy, at: now)
                if remaining.freshTTL > 0 {
                    await BiliAPIResponseMemoryCache.shared.store(
                        diskEntry.data, for: responseCacheKey, policy: remaining, now: now, expectedEpoch: cacheEpoch)
                    BiliAPIDecodedObjectCache.shared.store(
                        decoded, for: responseCacheKey, policy: remaining, now: now, expectedEpoch: cacheEpoch)
                } else {
                    refreshResponseCacheInBackground(request, responseType: T.self, cacheKey: responseCacheKey,
                        policy: responseCachePolicy, cacheEpoch: cacheEpoch, priority: priority,
                        responseDataObserver: responseDataObserver)
                }
                return decoded
            }
        }
        do {
            let data = try await readData(for: request, priority: priority)
            guard !data.isEmpty else { throw BiliAPIError.emptyData }
            let decoded: T = try await Self.decode(data, priority: priority)
            let shouldCache = (decoded as? any BiliCacheableAPIResponse)?.shouldCacheResponseData ?? true
            if shouldCache, let responseCachePolicy, let responseCacheKey {
                await BiliAPIResponseMemoryCache.shared.store(
                    data, for: responseCacheKey, policy: responseCachePolicy, expectedEpoch: cacheEpoch)
                BiliAPIDecodedObjectCache.shared.store(
                    decoded, for: responseCacheKey, policy: responseCachePolicy, expectedEpoch: cacheEpoch)
                if usesPersistentDiskCache, BiliAPIResponseDiskCache.shouldPersist(policy: responseCachePolicy) {
                    BiliAPIResponseDiskCache.shared.store(
                        data, for: responseCacheKey, policy: responseCachePolicy, expectedEpoch: cacheEpoch)
                }
            }
            responseDataObserver?(data)
            return decoded
        } catch {
            if let responseCachePolicy, responseCachePolicy.staleTTL > responseCachePolicy.freshTTL,
                let responseCacheKey {
                if let staleObject = BiliAPIDecodedObjectCache.shared.staleValue(for: responseCacheKey, as: T.self) {
                    return staleObject
                }
                if let staleData = await BiliAPIResponseMemoryCache.shared.staleData(for: responseCacheKey),
                    let decoded: T = try? await Self.decode(staleData, priority: priority)
                { return decoded }
                if usesPersistentDiskCache, BiliAPIResponseDiskCache.shouldPersist(policy: responseCachePolicy),
                    let diskEntry = await BiliAPIResponseDiskCache.shared.loadAsync(for: responseCacheKey, allowingStale: true),
                    let decoded: T = try? await Self.decode(diskEntry.data, priority: priority)
                { return decoded }
            }
            throw error
        }
    }
    func postForm<T: Decodable & Sendable>(base: URL, path: String, body: [String: String],
        referer: String = "https://www.bilibili.com", userAgent: String? = nil, cookieHeader: String? = nil,
        additionalHeaders: [String: String] = [:], retryPolicy: BiliNetworkRetryPolicy = .api) async throws -> T {
        var request = try await makeRequest(
            base: base, path: path, query: [:], referer: referer, userAgent: userAgent, cookieHeader: cookieHeader,
            additionalHeaders: additionalHeaders)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.formBody(from: body)
        let (data, _) = try await data(for: request, priority: URLSessionTask.highPriority, retryPolicy: retryPolicy)
        guard !data.isEmpty else { throw BiliAPIError.emptyData }
        return try await Self.decode(data, priority: URLSessionTask.highPriority)
    }
    func postMultipart<T: Decodable & Sendable>(base: URL, path: String, fields: [String: String], fileField: String,
        fileName: String, mimeType: String, fileData: Data, referer: String = "https://www.bilibili.com"
    ) async throws -> T {
        let boundary = "CiliCiliBoundary\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))"
        let body = Self.buildMultipartBody(boundary: boundary, fields: fields, fileField: fileField,
            fileName: fileName, mimeType: mimeType, fileData: fileData)
        var request = try await makeRequest(base: base, path: path, query: [:], referer: referer,
            cookieHeader: await interactionRequestContext().cookieHeader)
        request.httpMethod = "POST"
        request.timeoutInterval = 45
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.setValue(String(body.count), forHTTPHeaderField: "Content-Length")
        request.httpBody = body
        let (data, _) = try await data(for: request, priority: URLSessionTask.highPriority, retryPolicy: .api)
        guard !data.isEmpty else { throw BiliAPIError.emptyData }
        return try await Self.decode(data, priority: URLSessionTask.highPriority)
    }
    func postSignedAPIForm<T: Decodable & Sendable>(path: String, fields: [String: String],
        profile: BiliAppSigner.Profile, cookieHeader: String, additionalHeaders: [String: String]) async throws -> T {
        var request = try await makeRequest(base: baseURL, path: path, query: [:],
            referer: "https://space.bilibili.com", userAgent: profile.userAgent, cookieHeader: cookieHeader,
            additionalHeaders: additionalHeaders, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.formBody(from: BiliAppSigner.sign(fields, profile: profile))
        let (data, _) = try await data(for: request, priority: URLSessionTask.highPriority)
        guard !data.isEmpty else { throw BiliAPIError.emptyData }
        return try await Self.decode(data, priority: URLSessionTask.highPriority)
    }
    @inline(__always) private static func isUnreservedASCIIQueryToken(_ value: String) -> Bool {
        for byte in value.utf8 {
            let safe = (byte >= 0x30 && byte <= 0x39)
                || (byte >= 0x41 && byte <= 0x5A)
                || (byte >= 0x61 && byte <= 0x7A)
                || byte == 0x2D || byte == 0x2E || byte == 0x5F || byte == 0x7E
            if !safe { return false }
        }
        return true
    }
    @inline(__always) private static func isSafeASCIIPath(_ path: String) -> Bool {
        guard path.utf8.first == 0x2F else { return false }
        for byte in path.utf8 {
            let safe = (byte >= 0x30 && byte <= 0x39)
                || (byte >= 0x41 && byte <= 0x5A)
                || (byte >= 0x61 && byte <= 0x7A)
                || byte == 0x2F || byte == 0x2D || byte == 0x2E || byte == 0x5F || byte == 0x7E
            if !safe { return false }
        }
        return true
    }
    static func fastResolvedRequestURL(base: URL, path: String, query: [String: String]) -> URL? {
        let basePath = base.path
        guard basePath.isEmpty || basePath == "/", isSafeASCIIPath(path) else { return nil }
        let rawBase = base.absoluteString
        guard !rawBase.utf8.contains(where: { $0 == 0x3F || $0 == 0x23 }) else { return nil }
        for (key, value) in query {
            guard isUnreservedASCIIQueryToken(key), isUnreservedASCIIQueryToken(value) else { return nil }
        }
        let trimmedBase = rawBase.utf8.last == 0x2F ? rawBase.dropLast() : Substring(rawBase)
        var built = String()
        built.reserveCapacity(trimmedBase.utf8.count + path.utf8.count + query.count * 20 + 2)
        built.append(contentsOf: trimmedBase)
        built.append(path)
        if !query.isEmpty {
            let sorted = query.sorted { $0.key < $1.key }
            built.append("?")
            for (index, item) in sorted.enumerated() {
                if index > 0 { built.append("&") }
                built.append(item.key)
                built.append("=")
                built.append(item.value)
            }
        }
        return URL(string: built)
    }
    func makeRequest(base: URL, path: String, query: [String: String], referer: String = "https://www.bilibili.com",
        userAgent: String? = nil, cookieHeader: String? = nil, additionalHeaders: [String: String] = [:],
        cachePolicy: URLRequest.CachePolicy = .useProtocolCachePolicy) async throws -> URLRequest {
        let url: URL
        if let fastURL = Self.fastResolvedRequestURL(base: base, path: path, query: query) {
            url = fastURL
        } else {
            guard var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
                throw BiliAPIError.invalidURL
            }
            components.path = path
            if !query.isEmpty {
                components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
            }
            guard let resolved = components.url else { throw BiliAPIError.invalidURL }
            url = resolved
        }
        var request = URLRequest(url: url, cachePolicy: cachePolicy)
        let resolvedCookieHeader: String
        if let cookieHeader {
            resolvedCookieHeader = cookieHeader
        } else { resolvedCookieHeader = await transportRequestContext().cookieHeader }
        for header in BiliURLSessionFactory.apiHeaders(
            referer: referer, userAgent: userAgent ?? Self.mobileUserAgent, cookieHeader: resolvedCookieHeader) {
            request.setValue(header.value, forHTTPHeaderField: header.key)
        }
        for (key, value) in additionalHeaders { request.setValue(value, forHTTPHeaderField: key) }
        if cachePolicy != .useProtocolCachePolicy {
            request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
            request.setValue("no-cache", forHTTPHeaderField: "Pragma")
        }
        return request
    }
    func data(for request: URLRequest, priority: Float = URLSessionTask.defaultPriority,
        retryPolicy: BiliNetworkRetryPolicy = .api) async throws -> (Data, URLResponse) {
        var request = request
        request.networkServiceType = priority >= URLSessionTask.highPriority ? .responsiveData : .default
        let (data, response) = try await BiliNetworkRetry.data(
            session: transportSession(), request: request, priority: priority, policy: retryPolicy)
        await captureResponseCookies(from: response, for: request)
        ResourceCacheAutoTrim.schedule()
        return (data, response)
    }
    func requireCSRF() async throws -> String {
        let context = await transportRequestContext(purpose: .main)
        guard context.isLoggedIn else { throw BiliAPIError.missingSESSDATA }
        guard let csrf = context.csrfToken, !csrf.isEmpty else { throw BiliAPIError.missingCSRF }
        return csrf
    }
    static func formBody(from fields: [String: String]) -> Data {
        guard !fields.isEmpty else { return Data() }
        var allSafe = true
        for (key, value) in fields {
            if !isUnreservedASCIIQueryToken(key) || !isUnreservedASCIIQueryToken(value) {
                allSafe = false
                break
            }
        }
        if allSafe {
            var encoded = String()
            encoded.reserveCapacity(fields.count * 20)
            var isFirst = true
            for (key, value) in fields {
                if !isFirst { encoded.append("&") }
                isFirst = false
                encoded.append(key)
                encoded.append("=")
                encoded.append(value)
            }
            return Data(encoded.utf8)
        }
        var components = URLComponents()
        components.queryItems = fields.map { URLQueryItem(name: $0.key, value: $0.value) }
        return Data((components.percentEncodedQuery ?? "").utf8)
    }
    static func randomAlphaNumeric(length: Int) -> String {
        let characters = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        var bytes = [UInt8](repeating: 0, count: length)
        if SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) != errSecSuccess {
            return String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(length))
        }
        return String(bytes.map { characters[Int($0) % characters.count] })
    }
    static func cookieValue(named name: String, in header: String) -> String? {
        guard !header.isEmpty, !name.isEmpty else { return nil }
        var cursor = header.startIndex
        while cursor < header.endIndex {
            let nextSemi = header[cursor...].firstIndex(of: ";") ?? header.endIndex
            let pair = header[cursor..<nextSemi]
            if let eq = pair.firstIndex(of: "=") {
                let key = trimmedASCIISubstring(pair[..<eq])
                if key == name {
                    let value = trimmedASCIISubstring(pair[pair.index(after: eq)...])
                    if !value.isEmpty { return String(value) }
                }
            }
            cursor = nextSemi < header.endIndex ? header.index(after: nextSemi) : header.endIndex
        }
        return nil
    }
    @inline(__always) private static func trimmedASCIISubstring(_ slice: Substring) -> Substring {
        var s = slice.startIndex
        var e = slice.endIndex
        while s < e && (slice[s] == " " || slice[s] == "\t" || slice[s] == "\r" || slice[s] == "\n") {
            s = slice.index(after: s)
        }
        while e > s {
            let prev = slice.index(before: e)
            let ch = slice[prev]
            if ch == " " || ch == "\t" || ch == "\r" || ch == "\n" { e = prev } else { break }
        }
        return slice[s..<e]
    }
    private static func extractCacheKeyCookies(from header: String) -> (mid: String, hasSession: Bool, buvid: String) {
        guard !header.isEmpty else { return ("0", false, "-") }
        var mid: String?
        var hasSession = false
        var buvid: String?
        var cursor = header.startIndex
        while cursor < header.endIndex {
            let nextSemi = header[cursor...].firstIndex(of: ";") ?? header.endIndex
            let pair = header[cursor..<nextSemi]
            if let eq = pair.firstIndex(of: "=") {
                let key = trimmedASCIISubstring(pair[..<eq])
                if key == "DedeUserID", mid == nil {
                    let value = trimmedASCIISubstring(pair[pair.index(after: eq)...])
                    if !value.isEmpty { mid = String(value) }
                } else if key == "SESSDATA", !hasSession {
                    let value = trimmedASCIISubstring(pair[pair.index(after: eq)...])
                    if !value.isEmpty { hasSession = true }
                } else if key == "buvid3", buvid == nil {
                    let value = trimmedASCIISubstring(pair[pair.index(after: eq)...])
                    if !value.isEmpty { buvid = String(value) }
                }
                if mid != nil && hasSession && buvid != nil { break }
            }
            cursor = nextSemi < header.endIndex ? header.index(after: nextSemi) : header.endIndex
        }
        return (mid ?? "0", hasSession, buvid ?? "-")
    }
    static func decode<T: Decodable & Sendable>(_ type: T.Type = T.self, from data: Data, priority: Float)
        async throws -> T {
        let taskPriority: TaskPriority = priority >= URLSessionTask.highPriority
            ? .userInitiated : (priority <= URLSessionTask.lowPriority ? .background : .utility)
        return try await Task.detached(priority: taskPriority) { try JSONDecoder.bili.decode(T.self, from: data) }.value
    }
    static func decode<T: Decodable & Sendable>(_ data: Data, priority: Float) async throws -> T {
        try await decode(T.self, from: data, priority: priority)
    }
    @discardableResult func refreshResponseCacheInBackground<T: Decodable & Sendable>(
        _ request: URLRequest, responseType _: T.Type, cacheKey: String, policy: BiliAPIResponseCachePolicy,
        cacheEpoch: UInt64, priority: Float, responseDataObserver: (@Sendable (Data) -> Void)?) -> Task<Void, Never>? {
        guard BiliAPIResponseCacheEpoch.current == cacheEpoch else { return nil }
        return Task(priority: priority >= URLSessionTask.highPriority ? .userInitiated : .utility) { [self] in
            guard BiliAPIResponseCacheEpoch.current == cacheEpoch else { return }
            guard let data = try? await readData(for: request, priority: priority), !data.isEmpty,
                let decoded: T = try? await Self.decode(data, priority: priority),
                (decoded as? any BiliCacheableAPIResponse)?.shouldCacheResponseData ?? true,
                BiliAPIResponseCacheEpoch.current == cacheEpoch
            else { return }
            await BiliAPIResponseMemoryCache.shared.store(
                data, for: cacheKey, policy: policy, expectedEpoch: cacheEpoch)
            BiliAPIDecodedObjectCache.shared.store(
                decoded, for: cacheKey, policy: policy, expectedEpoch: cacheEpoch)
            if usesPersistentDiskCache, BiliAPIResponseDiskCache.shouldPersist(policy: policy) {
                BiliAPIResponseDiskCache.shared.store(
                    data, for: cacheKey, policy: policy, expectedEpoch: cacheEpoch)
            }
            responseDataObserver?(data)
        }
    }
    private func readData(for request: URLRequest, priority: Float) async throws -> Data {
        guard let key = Self.readRequestCoalescingKey(for: request) else {
            return try await data(for: request, priority: priority).0
        }
        let session = transportSession()
        return try await BiliReadRequestCoalescer.shared.data(for: key, priority: priority) { priorityHandle in
            var req = request
            req.networkServiceType = priority >= URLSessionTask.highPriority ? .responsiveData : .default
            let (data, response) = try await BiliNetworkRetry.data(
                session: session, request: req, priority: priority, priorityHandle: priorityHandle, policy: .api)
            await self.captureResponseCookies(from: response, for: req)
            ResourceCacheAutoTrim.schedule()
            return data
        }
    }
    @inline(__always) private static func isVolatileCacheQueryName(_ name: Substring) -> Bool {
        switch name {
        case "wts", "w_rid", "dm_img_str", "dm_cover_img_str", "ts", "sign": true
        default: false
        }
    }
    private static let volatileCacheQueryNames: Set<String> = [
        "wts", "w_rid", "dm_img_str", "dm_cover_img_str", "ts", "sign",
    ]
    static func canonicalCacheURLString(for url: URL) -> String {
        let absolute = url.absoluteString
        guard let qIndex = absolute.firstIndex(of: "?") else { return absolute }
        let queryStart = absolute.index(after: qIndex)
        let hashIndex = absolute[queryStart...].firstIndex(of: "#")
        let queryEnd = hashIndex ?? absolute.endIndex
        let rawQuery = absolute[queryStart..<queryEnd]
        guard rawQuery.contains("wts=") || rawQuery.contains("w_rid=")
            || rawQuery.contains("dm_img_str=") || rawQuery.contains("dm_cover_img_str=")
            || rawQuery.contains("ts=") || rawQuery.contains("sign=")
        else { return absolute }
        // Pure-Swift fast path when query contains no percent-encoding ('%') or '+'
        if !rawQuery.utf8.contains(where: { $0 == 0x25 || $0 == 0x2B }) {
            var pairs: [(name: Substring, value: Substring, raw: Substring)] = []
            pairs.reserveCapacity(12)
            var cursor = rawQuery.startIndex
            while cursor < rawQuery.endIndex {
                let nextAmp = rawQuery[cursor...].firstIndex(of: "&") ?? rawQuery.endIndex
                let item = rawQuery[cursor..<nextAmp]
                if !item.isEmpty {
                    let name: Substring
                    let value: Substring
                    if let eq = item.firstIndex(of: "=") {
                        name = item[..<eq]
                        value = item[item.index(after: eq)...]
                    } else {
                        name = item
                        value = ""
                    }
                    if !isVolatileCacheQueryName(name) {
                        pairs.append((name, value, item))
                    }
                }
                cursor = nextAmp < rawQuery.endIndex ? rawQuery.index(after: nextAmp) : rawQuery.endIndex
            }
            let prefix = absolute[..<qIndex]
            let fragment = hashIndex.map { absolute[$0...] } ?? ""
            guard !pairs.isEmpty else { return String(prefix) + String(fragment) }
            pairs.sort { $0.name != $1.name ? $0.name < $1.name : $0.value < $1.value }
            var output = String()
            output.reserveCapacity(absolute.utf8.count)
            output.append(contentsOf: prefix)
            output.append("?")
            for (idx, pair) in pairs.enumerated() {
                if idx > 0 { output.append("&") }
                output.append(contentsOf: pair.raw)
            }
            output.append(contentsOf: fragment)
            return output
        }
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
            let items = components.queryItems
        else { return absolute }
        let filtered = items.filter { !Self.volatileCacheQueryNames.contains($0.name) }.sorted {
            $0.name != $1.name ? $0.name < $1.name : ($0.value ?? "") < ($1.value ?? "")
        }
        components.queryItems = filtered.isEmpty ? nil : filtered
        return components.url?.absoluteString ?? absolute
    }
    private static func updateSHA256(_ hasher: inout SHA256, with string: String) {
        if string.utf8.withContiguousStorageIfAvailable({ buf in
            hasher.update(bufferPointer: UnsafeRawBufferPointer(buf))
        }) == nil {
            var copy = string
            copy.makeContiguousUTF8()
            if copy.utf8.withContiguousStorageIfAvailable({ buf in
                hasher.update(bufferPointer: UnsafeRawBufferPointer(buf))
            }) == nil {
                hasher.update(data: Data(string.utf8))
            }
        }
    }
    private static let volatileCoalescingHeaderNames: Set<String> = [
        "x-bili-trace-id",
    ]
    static func readRequestCoalescingKey(for request: URLRequest) -> String? {
        guard let url = request.url else { return nil }
        if let method = request.httpMethod, method != "GET", method.caseInsensitiveCompare("GET") != .orderedSame {
            return nil
        }
        var hasher = SHA256()
        updateSHA256(&hasher, with: canonicalCacheURLString(for: url))
        updateSHA256(&hasher, with: "\ncache=\(request.cachePolicy.rawValue)\n")
        if let rawHeaders = request.allHTTPHeaderFields, !rawHeaders.isEmpty {
            var sortedHeaders = [(String, String)]()
            sortedHeaders.reserveCapacity(rawHeaders.count)
            for (k, v) in rawHeaders {
                let lower = k.lowercased()
                if volatileCoalescingHeaderNames.contains(lower) { continue }
                sortedHeaders.append((lower, v))
            }
            if sortedHeaders.count > 1 { sortedHeaders.sort { $0.0 < $1.0 } }
            var newline: UInt8 = 0x0A
            var equals: UInt8 = 0x3D
            for index in sortedHeaders.indices {
                if index > 0 {
                    withUnsafeBytes(of: &newline) { hasher.update(bufferPointer: $0) }
                }
                updateSHA256(&hasher, with: sortedHeaders[index].0)
                withUnsafeBytes(of: &equals) { hasher.update(bufferPointer: $0) }
                updateSHA256(&hasher, with: sortedHeaders[index].1)
            }
        }
        return BiliFastHexEncoder.lowercaseHex(hasher.finalize())
    }
    static func responseCacheKey(for request: URLRequest) -> String? {
        guard let url = request.url else { return nil }
        let canonical = canonicalCacheURLString(for: url)
        let ua = request.value(forHTTPHeaderField: "User-Agent") ?? ""
        let ref = request.value(forHTTPHeaderField: "Referer") ?? ""
        let cookie = request.value(forHTTPHeaderField: "Cookie") ?? ""
        let (mid, hasSession, buvid) = extractCacheKeyCookies(from: cookie)
        var result = String()
        result.reserveCapacity(canonical.utf8.count + ua.utf8.count + ref.utf8.count + mid.utf8.count + buvid.utf8.count + 40)
        result.append(canonical)
        result.append("\nua:")
        result.append(ua)
        result.append("\nref:")
        result.append(ref)
        result.append("\ncookie:")
        result.append(hasSession ? "auth" : "anon")
        result.append("|mid:")
        result.append(mid)
        result.append("|buvid:")
        result.append(buvid)
        return result
    }
}

nonisolated final class BiliNetworkMetricsRecorder: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let logger = Logger(subsystem: "cc.bili", category: "NetworkMetrics")
    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        guard let tx = metrics.transactionMetrics.last, let url = tx.request.url else { return }
        let resolvedMetricsID = Self.metricsID(for: url)
        #if !DEBUG
            guard let metricsID = resolvedMetricsID else { return }
        #endif
        let ms = { (s: Date?, e: Date?) -> Int in
            guard let s, let e else { return 0 }
            return max(0, Int((e.timeIntervalSince(s) * 1000).rounded()))
        }
        let message =
            "host=\(url.host ?? "-") path=\(Self.metricsPath(for: url)) proto=\(tx.networkProtocolName ?? "-") \(tx.isReusedConnection ? "reuse" : "new") total=\(Int((max(0, metrics.taskInterval.duration) * 1000).rounded()))ms dns=\(ms(tx.domainLookupStartDate, tx.domainLookupEndDate))ms conn=\(ms(tx.connectStartDate, tx.connectEndDate))ms tls=\(ms(tx.secureConnectionStartDate, tx.secureConnectionEndDate))ms ttfb=\(ms(tx.requestStartDate, tx.responseStartDate))ms"
        logger.info("\(message, privacy: .public)")
        #if DEBUG
            guard let metricsID = resolvedMetricsID else { return }
        #endif
        Task { @MainActor in
            PlayerPerformanceStore.shared.record(.network, metricsID: metricsID, title: nil, message: message)
        }
    }
    private static func metricsPath(for url: URL) -> String {
        guard url.host?.contains("bilibili.com") == true else { return url.path.isEmpty ? "/" : url.path }
        switch url.path {
        case "/x/player/playurl", "/x/player/wbi/playurl": return "playurl"
        case "/x/web-interface/view": return "detail"
        case "/x/web-interface/archive/related": return "related"
        case "/x/v2/reply/main": return "comments"
        default: return url.path.contains("/video/") ? "webpage" : (url.path.isEmpty ? "/" : url.path)
        }
    }
    static func metricsID(for url: URL) -> String? {
        if let query = url.query, let bvid = extractQueryBVID(from: query) {
            return bvid
        }
        let path = url.path
        var searchStart = path.startIndex
        while let bvRange = path.range(of: "BV", range: searchStart..<path.endIndex) {
            var end = bvRange.upperBound
            while end < path.endIndex {
                let scalar = path[end]
                guard scalar.isASCII, scalar.isLetter || scalar.isNumber else { break }
                end = path.index(after: end)
            }
            if end > bvRange.upperBound {
                return String(path[bvRange.lowerBound..<end])
            }
            searchStart = bvRange.upperBound
        }
        return nil
    }
    private static func extractQueryBVID(from query: String) -> String? {
        guard query.contains("bvid=") else { return nil }
        for pair in query.split(separator: "&", omittingEmptySubsequences: true) {
            if pair.hasPrefix("bvid=") {
                let raw = pair.dropFirst(5)
                guard !raw.isEmpty else { return nil }
                return raw.removingPercentEncoding ?? String(raw)
            }
        }
        return nil
    }
}

nonisolated struct EmptyPayload: Decodable, Sendable {}
