import AVFoundation
import Combine
import CryptoKit
import ImageIO
import OSLog
import SwiftUI
import UIKit
import os

nonisolated enum VideoPreloadMediaWarmupMode: Sendable {
    case full, routePlanOnly
    nonisolated var isRoutePlanOnly: Bool { self == .routePlanOnly }
}

enum VideoStartupPackageWarmupWaitResult: String, Sendable {
    case ready, timeout, missing, deferred
}

nonisolated enum VideoStartupPlayURLCacheKind: Sendable {
    case pendingCache, playableCache, cache
}

nonisolated struct VideoStartupPlayURLCacheLookup: Sendable {
    let primary: (data: PlayURLData, kind: VideoStartupPlayURLCacheKind)?
    let playableFallback: PlayURLData?
}

actor VideoPreloadCenter {
    static let shared = VideoPreloadCenter()
    let maxConcurrentPreloads = 5
    nonisolated let cachedPlayURLTTL: TimeInterval = 12 * 60
    nonisolated let stalePlayablePlayURLTTL: TimeInterval = 20 * 60
    let maxCachedPlayURLCount = 64
    nonisolated let cachedDetailTTL: TimeInterval = 240
    let maxCachedDetailCount = 64
    let cachedRelatedTTL: TimeInterval = 10 * 60
    let maxCachedRelatedCount = 64
    let relatedTraceTTL: TimeInterval = 20 * 60
    let maxRelatedTraceCount = 32
    let mediaWarmupTTL: TimeInterval = 180
    let maxMediaWarmupCount = 64
    let cloudHistoryResultTTL: TimeInterval = 120
    let maxCloudHistoryResultCount = 32
    let pgcSeasonCacheTTL: TimeInterval = 120
    let maxPgcSeasonCacheCount = 16
    struct CachedPgcSeason {
        let season: PgcSeasonInfo
        let expiresAt: CFTimeInterval
    }
    var defaultPreferredQuality, defaultTargetPreferredQuality: Int?
    var tasks: [String: Task<PlayURLData?, Never>] = [:]
    var taskUserInitiatedFlags: [String: Bool] = [:]
    var taskPreferredQualities: [String: Int?] = [:]
    var pendingMediaWarmupRequests: [String: PendingMediaWarmupRequest] = [:]
    var detailTasks: [String: Task<VideoItem, Error>] = [:]
    var detailTaskUserInitiatedFlags: [String: Bool] = [:]
    var relatedTasks: [String: Task<[VideoItem], Error>] = [:]
    var bvidPlayInfoTasks: [String: Task<PlayURLData?, Never>] = [:]
    var bvidPlayInfoTaskPreferredQualities: [String: Int?] = [:]
    var bvidPlayInfoCache: [String: CachedPlayURL] = [:]
    var mediaWarmupTasks: [String: Task<Void, Never>] = [:]
    var cloudHistoryTasks: [Int: Task<VideoHistoryProgress?, Never>] = [:]
    var cloudHistoryResults: [Int: CachedCloudHistoryProgress] = [:]
    var pgcSeasonCache: [String: CachedPgcSeason] = [:]
    var pgcSeasonTasks: [String: Task<PgcSeasonInfo, Error>] = [:]
    struct SyncCacheMirror: Sendable {
        var playURLCache: [String: CachedPlayURL] = [:]
        var detailCache: [String: CachedVideoDetail] = [:]
    }
    nonisolated let syncCacheMirror = OSAllocatedUnfairLock<SyncCacheMirror>(initialState: SyncCacheMirror())
    var activeOrder: [String] = []
    var playURLCache: [String: CachedPlayURL] = [:] {
        didSet {
            let snapshot = playURLCache
            syncCacheMirror.withLock { $0.playURLCache = snapshot }
        }
    }
    var detailCache: [String: CachedVideoDetail] = [:] {
        didSet {
            let snapshot = detailCache
            syncCacheMirror.withLock { $0.detailCache = snapshot }
        }
    }
    var relatedCache: [String: CachedRelatedVideos] = [:]
    var recentRelatedCandidates: [VideoItem] = []
    var relatedEarlyPlayURLPrefetchTraces: [String: RelatedPlaybackEarlyPlayURLPrefetchTrace] = [:]
    var relatedStartupPackageWarmupTraces: [String: RelatedPlaybackStartupPackageWarmupTrace] = [:]
    #if DEBUG
        var relatedRowPlayURLPrefetchAttempts: [String: RelatedRowPlayURLPrefetchAttempt] = [:]
        var relatedRowPlayURLPrefetchAttemptOrder: [String] = []
    #endif
    var mediaWarmupCache: [String: Date] = [:]
    var mediaWarmupRecords: [String: MediaWarmupRecord] = [:]
    var focusedPlaybackBVID: String?
    var focusedPlaybackUntil: Date?
    var defaultCDNPreference: PlaybackCDNPreference = .automatic
    func updatePlaybackPreferences(preferredQuality: Int?, targetPreferredQuality: Int? = nil,
        cdnPreference: PlaybackCDNPreference = .automatic) {
        defaultPreferredQuality = Self.effectiveStartupQuality(preferredQuality)
        defaultTargetPreferredQuality = targetPreferredQuality ?? preferredQuality
        defaultCDNPreference = cdnPreference
    }
    func cachedPlayURLMissingPreferredQuality(for bvid: String, cid: Int, page: Int?, preferredQuality: Int?) -> Bool {
        guard let preferredQuality,
            let cached = cachedPlayURL(for: bvid, cid: cid, page: page, preferredQuality: preferredQuality)
        else { return false }
        return !Self.canAcceptImmediatePlayableCache(cached, preferredQuality: preferredQuality)
    }
    nonisolated static func canAcceptImmediatePlayableCache(_ data: PlayURLData, preferredQuality: Int?) -> Bool {
        let playableVariants = data.playVariants.filter(\.isPlayable)
        guard !playableVariants.isEmpty else { return false }
        guard let preferredQuality else { return true }
        if playableVariants.contains(where: { $0.satisfiesPreferredQuality(preferredQuality) }) {
            return true
        }
        if data.shouldRefetchForPreferredQuality(preferredQuality) {
            return false
        }
        let highestPlayable = playableVariants.map(\.quality).max() ?? 0
        return !(preferredQuality > highestPlayable && playableVariants.allSatisfy(\.isProgressiveFastStart))
    }
    nonisolated static func allowsMetadataOnlyPreload(environment: PlaybackEnvironment = .current) -> Bool {
        !environment.shouldPreferConservativePlayback
            || LocalHLSBridge.allowsCellularStartupTailRescue(environment: environment)
    }
    func cancelAll() {
        clearPlayURLTasksAndState()
        detailTasks.values.forEach { $0.cancel() }
        detailTasks.removeAll()
        detailTaskUserInitiatedFlags.removeAll()
        bvidPlayInfoCache.removeAll()
        cancelMediaWarmups(clearCache: true)
    }
    func clearPlayURLCache() {
        playURLCache.removeAll()
        bvidPlayInfoCache.removeAll()
        clearPlayURLTasksAndState()
    }
    func evictMemoryCachesForPressure() {
        let activeBVID: String? = {
            guard let focused = focusedPlaybackBVID, let until = focusedPlaybackUntil, Date() < until else {
                return nil
            }
            return focused
        }()
        if let activeBVID {
            let prefix = "\(activeBVID)|"
            playURLCache = playURLCache.filter { $0.key.hasPrefix(prefix) }
            detailCache = detailCache.filter { $0.key == activeBVID }
            relatedCache = relatedCache.filter { $0.key == activeBVID }
            bvidPlayInfoCache = bvidPlayInfoCache.filter { $0.key.hasPrefix(prefix) }
        } else {
            playURLCache.removeAll()
            detailCache.removeAll()
            relatedCache.removeAll()
            bvidPlayInfoCache.removeAll()
        }
        recentRelatedCandidates.removeAll(keepingCapacity: false)
        relatedEarlyPlayURLPrefetchTraces.removeAll(keepingCapacity: false)
        relatedStartupPackageWarmupTraces.removeAll(keepingCapacity: false)
        mediaWarmupCache.removeAll(keepingCapacity: false)
        cloudHistoryResults.removeAll(keepingCapacity: false)
        pgcSeasonCache.removeAll(keepingCapacity: false)
    }
    func clearPlayURLTasksAndState() {
        tasks.values.forEach { $0.cancel() }
        tasks.removeAll()
        bvidPlayInfoTasks.values.forEach { $0.cancel() }
        bvidPlayInfoTasks.removeAll()
        taskUserInitiatedFlags.removeAll()
        taskPreferredQualities.removeAll()
        pendingMediaWarmupRequests.removeAll()
        bvidPlayInfoTaskPreferredQualities.removeAll()
        activeOrder.removeAll()
    }
    func cancelPlayURLTask(_ key: String) {
        tasks[key]?.cancel()
        tasks[key] = nil
        taskUserInitiatedFlags[key] = nil
        taskPreferredQualities[key] = nil
        pendingMediaWarmupRequests[key] = nil
        activeOrder.removeAll { $0 == key }
    }
    func invalidatePlayURLCache(for bvid: String) {
        guard !bvid.isEmpty else { return }
        relatedEarlyPlayURLPrefetchTraces[bvid] = nil
        relatedStartupPackageWarmupTraces[bvid] = nil
        let prefix = "\(bvid)|"
        playURLCache = playURLCache.filter { !$0.key.hasPrefix(prefix) }
        bvidPlayInfoCache = bvidPlayInfoCache.filter { !$0.key.hasPrefix(prefix) }
        tasks.keys.filter { $0.hasPrefix(prefix) }.forEach { cancelPlayURLTask($0) }
        for key in bvidPlayInfoTasks.keys.filter({ $0.hasPrefix(prefix) }) {
            bvidPlayInfoTasks[key]?.cancel()
            finishBVIDPlayInfo(key)
        }
    }
    func invalidatePerformanceTestCaches(for bvid: String) {
        guard !bvid.isEmpty else { return }
        invalidatePlayURLCache(for: bvid)
        detailTasks[bvid]?.cancel()
        finishDetail(bvid)
        relatedTasks[bvid]?.cancel()
        relatedTasks[bvid] = nil
        detailCache[bvid] = nil
        relatedCache[bvid] = nil
        for key in mediaWarmupRecords.filter({ $0.value.bvid == bvid }).map(\.key) {
            mediaWarmupTasks[key]?.cancel()
            mediaWarmupTasks[key] = nil
            mediaWarmupRecords[key] = nil
            mediaWarmupCache[key] = nil
        }
        if focusedPlaybackBVID == bvid {
            focusedPlaybackBVID = nil
            focusedPlaybackUntil = nil
        }
    }
    func performanceTestMediaURLs(for bvid: String) -> Set<String> {
        let prefix = "\(bvid)|"
        var urls = Set<String>()
        for (key, entry) in playURLCache where key.hasPrefix(prefix) {
            urls.formUnion(entry.data.playbackMediaURLStrings)
        }
        for (key, entry) in bvidPlayInfoCache where key.hasPrefix(prefix) {
            urls.formUnion(entry.data.playbackMediaURLStrings)
        }
        return urls
    }
    func shouldAllowPreload(bvid: String, priority: TaskPriority) -> Bool {
        guard priority != .userInitiated, let focusedPlaybackBVID, let focusedPlaybackUntil else { return true }
        if Date() >= focusedPlaybackUntil {
            self.focusedPlaybackBVID = nil
            self.focusedPlaybackUntil = nil
            return true
        }
        return bvid == focusedPlaybackBVID
    }
    nonisolated static func trimTimedMap<K: Hashable, V>(
        _ map: inout [K: V], maxCount: Int, keep: (V) -> Bool, date: (V) -> Date) {
        map = map.filter { keep($0.value) }
        guard map.count > maxCount else { return }
        let keptKeys = Set(map.sorted { date($0.value) > date($1.value) }.prefix(maxCount).map(\.key))
        map = map.filter { keptKeys.contains($0.key) }
    }
    func trimRelatedEarlyPlayURLPrefetchTraces() {
        let cutoff = Date().addingTimeInterval(-relatedTraceTTL)
        Self.trimTimedMap(
            &relatedEarlyPlayURLPrefetchTraces, maxCount: maxRelatedTraceCount, keep: { $0.startedAt >= cutoff },
            date: \.startedAt)
    }
    func trimRelatedStartupPackageWarmupTraces() {
        let cutoff = Date().addingTimeInterval(-relatedTraceTTL)
        Self.trimTimedMap(
            &relatedStartupPackageWarmupTraces, maxCount: maxRelatedTraceCount, keep: { $0.startedAt >= cutoff },
            date: \.startedAt)
    }
    func finish(_ key: String) {
        tasks[key] = nil
        taskUserInitiatedFlags[key] = nil
        taskPreferredQualities[key] = nil
        pendingMediaWarmupRequests[key] = nil
        activeOrder.removeAll { $0 == key }
    }
    func finishDetail(_ bvid: String) {
        detailTasks[bvid] = nil
        detailTaskUserInitiatedFlags[bvid] = nil
    }
    func finishBVIDPlayInfo(_ key: String) {
        bvidPlayInfoTasks[key] = nil
        bvidPlayInfoTaskPreferredQualities[key] = nil
    }
    func finishMediaWarmup(_ key: String, didWarm: Bool) {
        mediaWarmupTasks[key] = nil
        mediaWarmupRecords[key] = nil
        if didWarm { markMediaWarmupReady(key) } else { trimMediaWarmupCacheIfNeeded() }
    }
    func markMediaWarmupReady(_ key: String) {
        mediaWarmupCache[key] = Date()
        trimMediaWarmupCacheIfNeeded()
    }
    func isFocusedPlayback(_ bvid: String) -> Bool {
        guard focusedPlaybackBVID == bvid, let focusedPlaybackUntil else { return false }
        if Date() < focusedPlaybackUntil { return true }
        self.focusedPlaybackBVID = nil
        self.focusedPlaybackUntil = nil
        return false
    }
    func logMediaWarmupBudgetDecision(_ action: String, key: String?, bvid: String?, reason: String) {
        PlayerMetricsLog.logger.info(
            "mediaWarmupBudget action=\(action, privacy: .public) reason=\(reason, privacy: .public) bvid=\(bvid ?? "-", privacy: .public) key=\(key ?? "-", privacy: .public)"
        )
    }
    func trimIfNeeded() {
        while activeOrder.count >= maxConcurrentPreloads {
            let candidate = activeOrder.first { taskUserInitiatedFlags[$0] != true } ?? activeOrder.first
            guard let candidate else { break }
            cancelPlayURLTask(candidate)
        }
    }
    nonisolated func peekCachedDetail(for bvid: String, now: Date = Date()) -> VideoItem? {
        guard !bvid.isEmpty else { return nil }
        let expiry = now.addingTimeInterval(-cachedDetailTTL)
        guard let entry = syncCacheMirror.withLock({ $0.detailCache[bvid] }), entry.date >= expiry else {
            return nil
        }
        return entry.detail
    }
    nonisolated func peekStartupPlayURL(
        for bvid: String, cid: Int, page: Int?, preferredQuality: Int?, now: Date = Date()
    ) -> (data: PlayURLData, kind: VideoStartupPlayURLCacheKind)? {
        guard !bvid.isEmpty, cid > 0 else { return nil }
        let map = syncCacheMirror.withLock { $0.playURLCache }
        guard !map.isEmpty else { return nil }
        let keys = pendingCacheKeys(
            bvid: bvid, cid: cid, page: normalizedPage(page), preferredQuality: preferredQuality)
        let freshExpiry = now.addingTimeInterval(-cachedPlayURLTTL)
        for key in keys {
            guard let entry = map[key], entry.date >= freshExpiry,
                PlayURLMediaExpiration.isReusable(expirationDate: entry.expiresAt, now: now)
            else { continue }
            if let preferredQuality, entry.data.shouldRefetchForPreferredQuality(preferredQuality) { continue }
            return (entry.data, .cache)
        }
        let staleExpiry = now.addingTimeInterval(-stalePlayablePlayURLTTL)
        for key in keys {
            guard let entry = map[key], entry.date >= staleExpiry,
                PlayURLMediaExpiration.isReusable(expirationDate: entry.expiresAt, now: now),
                entry.data.hasPlayableStreamPayload,
                Self.canAcceptImmediatePlayableCache(entry.data, preferredQuality: preferredQuality)
            else { continue }
            return (entry.data, .playableCache)
        }
        return nil
    }
    nonisolated func cacheKey(bvid: String, cid: Int, page: Int?, preferredQuality: Int? = nil) -> String {
        "\(bvid)|\(cid)|\(normalizedPage(page) ?? 0)|q\(preferredQuality ?? 0)|\(Self.playURLCodecCachePolicyToken(preferredQuality: preferredQuality))"
    }
    nonisolated func normalizedPage(_ page: Int?) -> Int? { (page ?? 0) > 1 ? page : nil }
    func bvidPlayInfoKey(bvid: String, preferredQuality: Int?) -> String {
        "\(bvid)|webpage|q\(preferredQuality ?? 0)|\(Self.playURLCodecCachePolicyToken(preferredQuality: preferredQuality))"
    }
    nonisolated static func playURLCodecCachePolicyToken(preferredQuality: Int?) -> String {
        let preference = VideoCodecPreference.stored()
        let policy = preferredQuality == 126
            ? "dolbyAutoStrictV4" : (preference.codecOrder.first == .av1 && PlaybackCodecPolicy.canDecodeAV1
                ? "av1FirstHardwareV1" : "hevcFirstV2")
        return "codec-\(preference.rawValue)-\(policy)"
    }
    func bvidPlayInfoKeys(bvid: String, preferredQuality: Int?) -> [String] {
        var seen = Set<String>()
        return [
            bvidPlayInfoKey(bvid: bvid, preferredQuality: preferredQuality),
            bvidPlayInfoKey(bvid: bvid, preferredQuality: nil),
        ].filter { seen.insert($0).inserted }
    }
    nonisolated func pendingCacheKeys(bvid: String, cid: Int, page: Int?, preferredQuality: Int?) -> [String] {
        var keys = [cacheKey(bvid: bvid, cid: cid, page: page, preferredQuality: preferredQuality),
            cacheKey(bvid: bvid, cid: cid, page: page)]
        if page != nil {
            keys.append(cacheKey(bvid: bvid, cid: cid, page: nil, preferredQuality: preferredQuality))
            keys.append(cacheKey(bvid: bvid, cid: cid, page: nil))
        }
        var seen = Set<String>()
        return keys.filter { seen.insert($0).inserted }
    }
    func trimExpiredPlayURLs(allowStalePlayable: Bool = false) {
        let now = Date()
        let expiry = now.addingTimeInterval(-(allowStalePlayable ? stalePlayablePlayURLTTL : cachedPlayURLTTL))
        playURLCache = playURLCache.filter {
            $0.value.date >= expiry && PlayURLMediaExpiration.isReusable(expirationDate: $0.value.expiresAt, now: now)
        }
    }
    func trimPlayURLCacheIfNeeded() {
        let now = Date()
        let expiry = now.addingTimeInterval(-cachedPlayURLTTL)
        Self.trimTimedMap(
            &playURLCache, maxCount: maxCachedPlayURLCount,
            keep: { $0.date >= expiry && PlayURLMediaExpiration.isReusable(expirationDate: $0.expiresAt, now: now) },
            date: \.date)
    }
    func trimExpiredBVIDPlayInfo() {
        let now = Date()
        let expiry = now.addingTimeInterval(-cachedPlayURLTTL)
        bvidPlayInfoCache = bvidPlayInfoCache.filter {
            $0.value.date >= expiry && PlayURLMediaExpiration.isReusable(expirationDate: $0.value.expiresAt, now: now)
        }
    }
    func trimBVIDPlayInfoCacheIfNeeded() {
        let now = Date()
        let expiry = now.addingTimeInterval(-cachedPlayURLTTL)
        Self.trimTimedMap(
            &bvidPlayInfoCache, maxCount: maxCachedPlayURLCount,
            keep: { $0.date >= expiry && PlayURLMediaExpiration.isReusable(expirationDate: $0.expiresAt, now: now) },
            date: \.date)
    }
    struct CachedPlayURL: Sendable {
        let data: PlayURLData
        let date, expiresAt: Date
    }
    #if DEBUG
        struct RelatedRowPlayURLPrefetchAttempt: Sendable {
            let id, bvid: String
            let cid: Int
            let preferredQuality: Int?
            let codecPolicy, cacheKey: String
            var startedAt: CFTimeInterval?
            let scheduledAt: CFTimeInterval
            var completedAt: CFTimeInterval?
            let preloadSource: String
            var state: String
            var cacheExpiresAt: CFTimeInterval?
        }
    #endif
    func storeBVIDPlayInfo(_ data: PlayURLData, for key: String) {
        let now = Date()
        let expiresAt = PlayURLMediaExpiration.expirationDate(for: data, storedAt: now, fallbackTTL: cachedPlayURLTTL)
        guard PlayURLMediaExpiration.isReusable(expirationDate: expiresAt, now: now) else { return }
        bvidPlayInfoCache[key] = CachedPlayURL(data: data, date: now, expiresAt: expiresAt)
    }
    func trimExpiredDetails() {
        let expiry = Date().addingTimeInterval(-cachedDetailTTL)
        detailCache = detailCache.filter { $0.value.date >= expiry }
    }
    func trimDetailCacheIfNeeded() {
        let expiry = Date().addingTimeInterval(-cachedDetailTTL)
        Self.trimTimedMap(&detailCache, maxCount: maxCachedDetailCount, keep: { $0.date >= expiry }, date: \.date)
    }
    func trimExpiredMediaWarmups() {
        let expiry = Date().addingTimeInterval(-mediaWarmupTTL)
        mediaWarmupCache = mediaWarmupCache.filter { $0.value >= expiry }
    }
    func trimMediaWarmupCacheIfNeeded() {
        let expiry = Date().addingTimeInterval(-mediaWarmupTTL)
        Self.trimTimedMap(&mediaWarmupCache, maxCount: maxMediaWarmupCount, keep: { $0 >= expiry }, date: { $0 })
    }
    nonisolated static func mediaWarmupBudget(environment: PlaybackEnvironment = .current) -> MediaWarmupBudget
    {
        if environment.isLowPowerModeEnabled { return MediaWarmupBudget(maximumFullWarmups: 1, allowsBackgroundFullWarmup: false, reason: "lowPower") }
        if environment.isThermallyElevated { return MediaWarmupBudget(maximumFullWarmups: 1, allowsBackgroundFullWarmup: false, reason: "thermal") }
        switch environment.networkClass {
        case .wifi: return MediaWarmupBudget(maximumFullWarmups: 3, allowsBackgroundFullWarmup: true, reason: "wifi")
        case .unknown: return MediaWarmupBudget(maximumFullWarmups: 1, allowsBackgroundFullWarmup: false, reason: "unknownNetwork")
        case .cellular, .constrained: return MediaWarmupBudget(maximumFullWarmups: 1, allowsBackgroundFullWarmup: false, reason: "constrainedNetwork")
        }
    }
    struct MediaWarmupBudget: Sendable {
        let maximumFullWarmups: Int
        let allowsBackgroundFullWarmup: Bool
        let reason: String
    }
    struct MediaWarmupRecord: Sendable {
        let bvid: String
        let countsAgainstFullBudget: Bool
        let startedAt: Date
    }
    struct CachedVideoDetail: Sendable {
        let detail: VideoItem
        let date: Date
    }
    struct CachedRelatedVideos {
        let videos: [VideoItem]
        let date: Date
    }
    struct CachedCloudHistoryProgress {
        let data: VideoHistoryProgress
        let at: CFTimeInterval
    }
}

@MainActor enum Haptics {
    private static let lightImpactGenerator = UIImpactFeedbackGenerator(style: .light)
    private static let mediumImpactGenerator = UIImpactFeedbackGenerator(style: .medium)
    private static let notificationGenerator = UINotificationFeedbackGenerator()
    static func light() {
        lightImpactGenerator.impactOccurred(intensity: 0.65)
        lightImpactGenerator.prepare()
    }
    static func medium() {
        mediumImpactGenerator.impactOccurred(intensity: 0.75)
        mediumImpactGenerator.prepare()
    }
    static func success() {
        notificationGenerator.notificationOccurred(.success)
        notificationGenerator.prepare()
    }
}
