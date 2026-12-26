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
    private let maxConcurrentPreloads = 5
    private nonisolated let cachedPlayURLTTL: TimeInterval = 12 * 60
    private nonisolated let stalePlayablePlayURLTTL: TimeInterval = 20 * 60
    private let maxCachedPlayURLCount = 64
    private nonisolated let cachedDetailTTL: TimeInterval = 240
    private let maxCachedDetailCount = 64
    private let cachedRelatedTTL: TimeInterval = 10 * 60
    private let maxCachedRelatedCount = 64
    private let relatedTraceTTL: TimeInterval = 20 * 60
    private let maxRelatedTraceCount = 32
    private let mediaWarmupTTL: TimeInterval = 180
    private let maxMediaWarmupCount = 64
    private let cloudHistoryResultTTL: TimeInterval = 120
    private let maxCloudHistoryResultCount = 32
    private let pgcSeasonCacheTTL: TimeInterval = 120
    private let maxPgcSeasonCacheCount = 16
    private struct CachedPgcSeason {
        let season: PgcSeasonInfo
        let expiresAt: CFTimeInterval
    }
    private var defaultPreferredQuality, defaultTargetPreferredQuality: Int?
    private var tasks: [String: Task<PlayURLData?, Never>] = [:]
    private var taskUserInitiatedFlags: [String: Bool] = [:]
    private var taskPreferredQualities: [String: Int?] = [:]
    private var pendingMediaWarmupRequests: [String: PendingMediaWarmupRequest] = [:]
    private var detailTasks: [String: Task<VideoItem, Error>] = [:]
    private var detailTaskUserInitiatedFlags: [String: Bool] = [:]
    private var relatedTasks: [String: Task<[VideoItem], Error>] = [:]
    private var bvidPlayInfoTasks: [String: Task<PlayURLData?, Never>] = [:]
    private var bvidPlayInfoTaskPreferredQualities: [String: Int?] = [:]
    private var bvidPlayInfoCache: [String: CachedPlayURL] = [:]
    private var mediaWarmupTasks: [String: Task<Void, Never>] = [:]
    private var cloudHistoryTasks: [Int: Task<VideoHistoryProgress?, Never>] = [:]
    private var cloudHistoryResults: [Int: CachedCloudHistoryProgress] = [:]
    private var pgcSeasonCache: [String: CachedPgcSeason] = [:]
    private var pgcSeasonTasks: [String: Task<PgcSeasonInfo, Error>] = [:]
    private struct SyncCacheMirror: Sendable {
        var playURLCache: [String: CachedPlayURL] = [:]
        var detailCache: [String: CachedVideoDetail] = [:]
    }
    private nonisolated let syncCacheMirror = OSAllocatedUnfairLock<SyncCacheMirror>(initialState: SyncCacheMirror())
    private var activeOrder: [String] = []
    private var playURLCache: [String: CachedPlayURL] = [:] {
        didSet {
            let snapshot = playURLCache
            syncCacheMirror.withLock { $0.playURLCache = snapshot }
        }
    }
    private var detailCache: [String: CachedVideoDetail] = [:] {
        didSet {
            let snapshot = detailCache
            syncCacheMirror.withLock { $0.detailCache = snapshot }
        }
    }
    private var relatedCache: [String: CachedRelatedVideos] = [:]
    private var recentRelatedCandidates: [VideoItem] = []
    private var relatedEarlyPlayURLPrefetchTraces: [String: RelatedPlaybackEarlyPlayURLPrefetchTrace] = [:]
    private var relatedStartupPackageWarmupTraces: [String: RelatedPlaybackStartupPackageWarmupTrace] = [:]
    #if DEBUG
        private var relatedRowPlayURLPrefetchAttempts: [String: RelatedRowPlayURLPrefetchAttempt] = [:]
        private var relatedRowPlayURLPrefetchAttemptOrder: [String] = []
    #endif
    private var mediaWarmupCache: [String: Date] = [:]
    private var mediaWarmupRecords: [String: MediaWarmupRecord] = [:]
    private var focusedPlaybackBVID: String?
    private var focusedPlaybackUntil: Date?
    private var defaultCDNPreference: PlaybackCDNPreference = .automatic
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
    private nonisolated static func canAcceptImmediatePlayableCache(_ data: PlayURLData, preferredQuality: Int?) -> Bool {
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
    @discardableResult func preloadPlayInfo(_ video: VideoItem, api: BiliAPIClient, preferredQuality: Int?,
        targetPreferredQuality: Int? = nil, cdnPreference: PlaybackCDNPreference = .automatic,
        priority: TaskPriority = .utility, warmsMedia: Bool = false,
        mediaWarmupMode: VideoPreloadMediaWarmupMode = .full, mediaWarmupDelay: TimeInterval = 0,
        relatedPrefetchID: String? = nil, preloadSource: String = "other") -> Bool {
        let environment = PlaybackEnvironment.current
        guard warmsMedia || Self.allowsMetadataOnlyPreload(environment: environment) || priority == .userInitiated
        else {
            #if DEBUG
                if let relatedPrefetchID {
                    recordRelatedRowPrefetchEvent(id: relatedPrefetchID, bvid: video.bvid, cid: video.cid,
                        preferredQuality: preferredQuality, state: "skipped", reason: "conservativeNetwork")
                    let timestamp = CACurrentMediaTime()
                    Task { @MainActor in
                        PlayerMetricsLog.updateRelatedCandidateTrace(
                            traceID: relatedPrefetchID, event: "prefetchNotScheduled", state: "notScheduled",
                            fields: ["preloadSource": preloadSource, "reason": "conservativeNetwork"], at: timestamp)
                    }
                }
            #endif
            PlayerMetricsLog.logger.info(
                "playInfoPreloadSkipped reason=conservative bvid=\(video.bvid, privacy: .public) preferred=\(preferredQuality ?? 0, privacy: .public)"
            )
            return false
        }
        let effectivePreferredQuality = Self.effectiveStartupQuality(preferredQuality)
        let effectiveTargetPreferredQuality =
            targetPreferredQuality ?? preferredQuality ?? defaultTargetPreferredQuality ?? defaultPreferredQuality
        defaultPreferredQuality = effectivePreferredQuality
        defaultTargetPreferredQuality = effectiveTargetPreferredQuality
        defaultCDNPreference = cdnPreference
        guard let cid = video.cid ?? video.pages?.first?.cid else {
            guard shouldAllowPreload(bvid: video.bvid, priority: priority) else { return false }
            #if DEBUG
                if let relatedPrefetchID {
                    recordRelatedRowPrefetchEvent(id: relatedPrefetchID, bvid: video.bvid, cid: nil,
                        preferredQuality: effectivePreferredQuality, state: "webpageOnly")
                }
            #endif
            PlayerMetricsLog.logger.info(
                "playInfoPreloadDetailStart bvid=\(video.bvid, privacy: .public) preferred=\(effectivePreferredQuality ?? 0, privacy: .public) priority=\(String(describing: priority), privacy: .public)"
            )
            preloadWebPagePlayInfo(bvid: video.bvid, api: api, preferredQuality: effectivePreferredQuality,
                targetPreferredQuality: effectiveTargetPreferredQuality, priority: priority)
            preloadDetailAndPlayback(video, api: api, preferredQuality: effectivePreferredQuality,
                targetPreferredQuality: effectiveTargetPreferredQuality, cdnPreference: cdnPreference,
                warmsMedia: warmsMedia, mediaWarmupMode: mediaWarmupMode, mediaWarmupDelay: mediaWarmupDelay,
                priority: priority, preloadSource: preloadSource)
            return true
        }
        return preloadPlayURL(bvid: video.bvid, cid: cid, page: nil, preferredQuality: effectivePreferredQuality,
            targetPreferredQuality: effectiveTargetPreferredQuality, cdnPreference: cdnPreference, api: api,
            warmsMedia: warmsMedia, mediaWarmupMode: mediaWarmupMode, mediaWarmupDelay: mediaWarmupDelay,
            priority: priority, relatedPrefetchID: relatedPrefetchID, preloadSource: preloadSource)
    }
    func preloadPlayInfo(bvid: String, cid: Int, page: Int?, api: BiliAPIClient, preferredQuality: Int?,
        targetPreferredQuality: Int? = nil, cdnPreference: PlaybackCDNPreference = .automatic,
        priority: TaskPriority = .utility, preloadSource: String = "other") {
        preloadPlayURL(bvid: bvid, cid: cid, page: page, preferredQuality: preferredQuality,
            targetPreferredQuality: targetPreferredQuality, cdnPreference: cdnPreference, api: api, warmsMedia: false,
            mediaWarmupMode: .routePlanOnly, mediaWarmupDelay: 0, priority: priority, preloadSource: preloadSource)
    }
    func preloadRelatedPlayURLAfterFirstFrame(_ video: VideoItem, api: BiliAPIClient, preferredQuality: Int?,
        targetPreferredQuality: Int? = nil, cdnPreference: PlaybackCDNPreference = .automatic,
        relatedPrefetchID: String? = nil) -> RelatedPlaybackEarlyPlayURLPrefetchDisposition? {
        guard !video.bvid.isEmpty, let cid = video.cid else { return nil }
        let effectivePreferredQuality = Self.effectiveStartupQuality(preferredQuality ?? defaultPreferredQuality)
        let effectiveTargetPreferredQuality =
            targetPreferredQuality ?? defaultTargetPreferredQuality ?? preferredQuality ?? defaultPreferredQuality
        let key = cacheKey(bvid: video.bvid, cid: cid, page: nil, preferredQuality: effectivePreferredQuality)
        let missesPreferred = cachedPlayURLMissingPreferredQuality(
            for: video.bvid, cid: cid, page: nil, preferredQuality: effectivePreferredQuality)
        let disposition: RelatedPlaybackEarlyPlayURLPrefetchDisposition =
            (cachedPlayURL(for: video.bvid, cid: cid, page: nil, preferredQuality: effectivePreferredQuality) != nil
                && !missesPreferred) ? .cacheHit : (tasks[key] != nil ? .joined : .started)
        trimRelatedEarlyPlayURLPrefetchTraces()
        relatedEarlyPlayURLPrefetchTraces[video.bvid] = RelatedPlaybackEarlyPlayURLPrefetchTrace(
            disposition: disposition, startedAt: Date())
        preloadPlayURL(bvid: video.bvid, cid: cid, page: nil, preferredQuality: effectivePreferredQuality,
            targetPreferredQuality: effectiveTargetPreferredQuality, cdnPreference: cdnPreference, api: api,
            warmsMedia: false, mediaWarmupMode: .routePlanOnly, mediaWarmupDelay: 0, priority: .userInitiated,
            relatedPrefetchID: relatedPrefetchID, preloadSource: "relatedStartup")
        return disposition
    }
    func takeRelatedEarlyPlayURLPrefetchTrace(for bvid: String) -> RelatedPlaybackEarlyPlayURLPrefetchTrace? {
        trimRelatedEarlyPlayURLPrefetchTraces()
        return relatedEarlyPlayURLPrefetchTraces.removeValue(forKey: bvid)
    }
    func preloadRelatedStartupPackageAfterFirstFrame(
        _ video: VideoItem, preferredQuality: Int?, targetPreferredQuality: Int? = nil,
        cdnPreference: PlaybackCDNPreference = .automatic) async -> RelatedPlaybackStartupPackageWarmupDisposition {
        guard !video.bvid.isEmpty, let cid = video.cid else { return .missingPlayURL }
        let effectivePreferredQuality = Self.effectiveStartupQuality(preferredQuality ?? defaultPreferredQuality)
        let effectiveTargetPreferredQuality =
            targetPreferredQuality ?? defaultTargetPreferredQuality ?? preferredQuality ?? defaultPreferredQuality
        let missesPreferred = cachedPlayURLMissingPreferredQuality(
            for: video.bvid, cid: cid, page: nil, preferredQuality: effectivePreferredQuality)
        let playURLKey = cacheKey(bvid: video.bvid, cid: cid, page: nil, preferredQuality: effectivePreferredQuality)
        let data = cachedPlayURL(for: video.bvid, cid: cid, page: nil, preferredQuality: effectivePreferredQuality)
        if data == nil || missesPreferred {
            guard let pendingTask = tasks[playURLKey] else { return .missingPlayURL }
            pendingMediaWarmupRequests[playURLKey] = PendingMediaWarmupRequest(
                targetPreferredQuality: effectiveTargetPreferredQuality, cdnPreference: cdnPreference,
                mediaWarmupMode: .full, mediaWarmupDelay: 0)
            let disposition = RelatedPlaybackStartupPackageWarmupDisposition.joined
            trimRelatedStartupPackageWarmupTraces()
            relatedStartupPackageWarmupTraces[video.bvid] = RelatedPlaybackStartupPackageWarmupTrace(
                disposition: disposition, startedAt: Date())
            observePromotedRelatedStartupPackageWarmup(pendingTask, targetBVID: video.bvid, cid: cid,
                preferredQuality: effectivePreferredQuality, targetPreferredQuality: effectiveTargetPreferredQuality,
                cdnPreference: cdnPreference, disposition: disposition)
            return disposition
        }
        guard let data else { return .missingPlayURL }
        let candidateKeys = startupPackageWarmupCandidateKeys(
            bvid: video.bvid, cid: cid, page: nil, preferredQuality: effectivePreferredQuality,
            targetPreferredQuality: effectiveTargetPreferredQuality, cdnPreference: cdnPreference)
        trimExpiredMediaWarmups()
        let disposition: RelatedPlaybackStartupPackageWarmupDisposition
        let warmupMatch: StartupPackageWarmupTaskMatch?
        if isAnyMediaWarmupCached(candidateKeys) {
            disposition = .cacheHit
            warmupMatch = nil
        } else if let existingMatch = startupPackageWarmupTask(candidateKeys: candidateKeys, bvid: video.bvid) {
            disposition = .joined
            warmupMatch = existingMatch
        } else {
            scheduleStartupPackageWarmup(data, bvid: video.bvid, cid: cid, preferredQuality: effectivePreferredQuality,
                targetPreferredQuality: effectiveTargetPreferredQuality, page: nil, cdnPreference: cdnPreference,
                mediaWarmupMode: .full)
            if isAnyMediaWarmupCached(candidateKeys) {
                disposition = .cacheHit
                warmupMatch = nil
            } else if let scheduledMatch = startupPackageWarmupTask(candidateKeys: candidateKeys, bvid: video.bvid) {
                disposition = .started
                warmupMatch = scheduledMatch
            } else { return .budgetSkipped }
        }
        trimRelatedStartupPackageWarmupTraces()
        relatedStartupPackageWarmupTraces[video.bvid] = RelatedPlaybackStartupPackageWarmupTrace(
            disposition: disposition, startedAt: Date())
        if disposition == .cacheHit {
            await recordRelatedStartupPackageMetric(bvid: video.bvid, disposition: disposition, isReady: true)
        } else if let warmupMatch {
            let targetBVID = video.bvid
            Task { [warmupMatch] in
                await warmupMatch.task.value
                self.trimExpiredMediaWarmups()
                let isReady = self.mediaWarmupCache[warmupMatch.key] != nil
                if !isReady { self.relatedStartupPackageWarmupTraces[targetBVID] = nil }
                await self.recordRelatedStartupPackageMetric(
                    bvid: targetBVID, disposition: disposition, isReady: isReady)
            }
        }
        return disposition
    }
    func takeRelatedStartupPackageWarmupTrace(for bvid: String) -> RelatedPlaybackStartupPackageWarmupTrace? {
        trimRelatedStartupPackageWarmupTraces()
        return relatedStartupPackageWarmupTraces.removeValue(forKey: bvid)
    }
    private func observePromotedRelatedStartupPackageWarmup(
        _ pendingTask: Task<PlayURLData?, Never>, targetBVID: String, cid: Int, preferredQuality: Int?,
        targetPreferredQuality: Int?, cdnPreference: PlaybackCDNPreference,
        disposition: RelatedPlaybackStartupPackageWarmupDisposition) {
        Task { [pendingTask] in
            let didLoadPlayURL = await pendingTask.value != nil
            let candidateKeys = self.startupPackageWarmupCandidateKeys(
                bvid: targetBVID, cid: cid, page: nil, preferredQuality: preferredQuality,
                targetPreferredQuality: targetPreferredQuality, cdnPreference: cdnPreference)
            self.trimExpiredMediaWarmups()
            let isReady: Bool
            if didLoadPlayURL, self.isAnyMediaWarmupCached(candidateKeys) {
                isReady = true
            } else if didLoadPlayURL,
                let warmupMatch = self.startupPackageWarmupTask(candidateKeys: candidateKeys, bvid: targetBVID) {
                await warmupMatch.task.value
                self.trimExpiredMediaWarmups()
                isReady = self.mediaWarmupCache[warmupMatch.key] != nil
            } else { isReady = false }
            if !isReady { self.relatedStartupPackageWarmupTraces[targetBVID] = nil }
            await self.recordRelatedStartupPackageMetric(bvid: targetBVID, disposition: disposition, isReady: isReady)
        }
    }
    private func recordRelatedStartupPackageMetric(bvid: String,
        disposition: RelatedPlaybackStartupPackageWarmupDisposition, isReady: Bool) async {
        await PlayerMetricsLog.record(
            .manifestStage, metricsID: bvid, message: RelatedPlaybackStartupPackageWarmupPolicy.diagnosticMessage(
                event: isReady ? "ready" : "cancelled", targetBVID: bvid, result: disposition.rawValue,
                packageState: (isReady ? VideoStartupPackageWarmupWaitResult.ready : .missing).rawValue))
    }
    @discardableResult private func preloadPlayURL(bvid: String, cid: Int, page: Int?, preferredQuality: Int? = nil,
        targetPreferredQuality: Int? = nil, cdnPreference: PlaybackCDNPreference? = nil, api: BiliAPIClient,
        warmsMedia: Bool, mediaWarmupMode: VideoPreloadMediaWarmupMode, mediaWarmupDelay: TimeInterval,
        priority: TaskPriority, relatedPrefetchID: String? = nil, preloadSource: String = "other") -> Bool {
        let effectivePreferredQuality = Self.effectiveStartupQuality(preferredQuality ?? defaultPreferredQuality)
        let effectiveTargetPreferredQuality =
            targetPreferredQuality ?? defaultTargetPreferredQuality ?? preferredQuality ?? defaultPreferredQuality
        let effectiveCDNPreference = cdnPreference ?? defaultCDNPreference
        let key = cacheKey(bvid: bvid, cid: cid, page: page, preferredQuality: effectivePreferredQuality)
        #if DEBUG
            let relatedAttempt = relatedPrefetchID.map {
                beginRelatedRowPlayURLPrefetchAttempt(id: $0, bvid: bvid, cid: cid, page: page,
                    preferredQuality: effectivePreferredQuality, preloadSource: preloadSource)
            }
        #endif
        guard shouldAllowPreload(bvid: bvid, priority: priority) else {
            #if DEBUG
                if let relatedAttempt {
                    updateRelatedRowPlayURLPrefetchAttempt(
                        id: relatedAttempt.id, state: "cancelled", cacheExpiresAt: nil, details: "focusedPlayback")
                }
            #endif
            PlayerMetricsLog.logger.info(
                "playInfoPreloadSkipped reason=focusedPlayback bvid=\(bvid, privacy: .public) preferred=\(effectivePreferredQuality ?? 0, privacy: .public)"
            )
            return false
        }
        let cachedDataMissesPreferredQuality = cachedPlayURLMissingPreferredQuality(
            for: bvid, cid: cid, page: page, preferredQuality: effectivePreferredQuality)
        let start = CACurrentMediaTime()
        if tasks[key] != nil {
            #if DEBUG
                if let relatedAttempt {
                    updateRelatedRowPlayURLPrefetchAttempt(
                        id: relatedAttempt.id, state: "joinedPending", cacheExpiresAt: nil)
                }
            #endif
            guard priority == .userInitiated, taskUserInitiatedFlags[key] != true else { return true }
            taskUserInitiatedFlags[key] = true
            PlayerMetricsLog.logger.info(
                "playInfoPreloadPromotePending bvid=\(bvid, privacy: .public) cid=\(cid, privacy: .public) preferred=\(effectivePreferredQuality ?? 0, privacy: .public)"
            )
            return true
        }
        if let cachedData = cachedPlayURL(for: bvid, cid: cid, page: page, preferredQuality: effectivePreferredQuality),
            !cachedDataMissesPreferredQuality {
            #if DEBUG
                if let relatedAttempt {
                    updateRelatedRowPlayURLPrefetchAttempt(id: relatedAttempt.id, state: "cacheAlreadyPresent",
                        cacheExpiresAt: playURLCache[key]?.expiresAt)
                }
            #endif
            let playableCount = cachedData.playVariants.filter(\.isPlayable).count
            PlayerMetricsLog.logger.info(
                "playInfoPreloadCacheHit bvid=\(bvid, privacy: .public) cid=\(cid, privacy: .public) preferred=\(effectivePreferredQuality ?? 0, privacy: .public) playable=\(playableCount, privacy: .public) warmsMedia=\(warmsMedia, privacy: .public)"
            )
            if warmsMedia {
                store(cachedData, bvid: bvid, cid: cid, page: page, preferredQuality: effectivePreferredQuality,
                    targetPreferredQuality: effectiveTargetPreferredQuality, cdnPreference: effectiveCDNPreference,
                    warmsMedia: true, mediaWarmupMode: mediaWarmupMode, mediaWarmupDelay: mediaWarmupDelay)
            }
            return true
        }
        trimIfNeeded()
        activeOrder.append(key)
        taskUserInitiatedFlags[key] = priority == .userInitiated
        taskPreferredQualities[key] = effectivePreferredQuality
        #if DEBUG
            if let relatedAttempt {
                updateRelatedRowPlayURLPrefetchAttempt(id: relatedAttempt.id, state: "running", cacheExpiresAt: nil)
            }
        #endif
        PlayerMetricsLog.logger.info(
            "playInfoPreloadStart source=\(preloadSource, privacy: .public) bvid=\(bvid, privacy: .public) cid=\(cid, privacy: .public) preferred=\(effectivePreferredQuality ?? 0, privacy: .public) warmsMedia=\(warmsMedia, privacy: .public) priority=\(String(describing: priority), privacy: .public)"
        )
        tasks[key] = Task(priority: priority) {
            do {
                let data = try await api.fetchStartupPlayURL(bvid: bvid, cid: cid, page: page,
                    preferredQuality: effectivePreferredQuality, requestSource: .preload)
                guard !Task.isCancelled else {
                    #if DEBUG
                        if let relatedAttempt {
                            self.updateRelatedRowPlayURLPrefetchAttempt(
                                id: relatedAttempt.id, state: "cancelled", cacheExpiresAt: nil)
                        }
                    #endif
                    self.finish(key)
                    return nil
                }
                let pendingReq = self.pendingMediaWarmupRequests.removeValue(forKey: key)
                self.store(data, bvid: bvid, cid: cid, page: page, preferredQuality: effectivePreferredQuality,
                    targetPreferredQuality: pendingReq?.targetPreferredQuality ?? effectiveTargetPreferredQuality,
                    cdnPreference: pendingReq?.cdnPreference ?? effectiveCDNPreference,
                    warmsMedia: warmsMedia || pendingReq != nil,
                    mediaWarmupMode: pendingReq?.mediaWarmupMode ?? mediaWarmupMode,
                    mediaWarmupDelay: pendingReq?.mediaWarmupDelay ?? mediaWarmupDelay)
                #if DEBUG
                    if let relatedAttempt {
                        let variants = data.playVariants.filter(\.isPlayable)
                        let qualities = Array(Set(variants.map(\.quality))).sorted().map(String.init)
                            .joined(separator: ",")
                        let codecs = Array(Set(variants.compactMap(\.codec))).sorted().joined(separator: ",")
                        self.updateRelatedRowPlayURLPrefetchAttempt(
                            id: relatedAttempt.id,
                            state: self.playURLCache[key] == nil ? "completedUncached" : "completed",
                            cacheExpiresAt: self.playURLCache[key]?.expiresAt, details:
                                "available=\(variants.map { "q\($0.quality):\($0.codec ?? "-")" }.joined(separator: ","))",
                            traceFields: ["prefetchResolvedQualities": qualities, "prefetchResolvedCodecs": codecs])
                    }
                #endif
                let playableCount = data.playVariants.filter(\.isPlayable).count
                PlayerMetricsLog.logger.info(
                    "playInfoPreloadComplete source=\(preloadSource, privacy: .public) bvid=\(bvid, privacy: .public) cid=\(cid, privacy: .public) preferred=\(effectivePreferredQuality ?? 0, privacy: .public) elapsedMs=\(PlayerMetricsLog.elapsedMilliseconds(since: start), format: .fixed(precision: 1), privacy: .public) playable=\(playableCount, privacy: .public) qualities=\(Self.qualitySummary(data.playVariants), privacy: .public)"
                )
                self.finish(key)
                return data
            } catch {
                #if DEBUG
                    if let relatedAttempt {
                        self.updateRelatedRowPlayURLPrefetchAttempt(
                            id: relatedAttempt.id, state: "failed", cacheExpiresAt: nil)
                    }
                #endif
                PlayerMetricsLog.logger.info(
                    "playInfoPreloadFailed source=\(preloadSource, privacy: .public) bvid=\(bvid, privacy: .public) cid=\(cid, privacy: .public) preferred=\(effectivePreferredQuality ?? 0, privacy: .public) elapsedMs=\(PlayerMetricsLog.elapsedMilliseconds(since: start), format: .fixed(precision: 1), privacy: .public) error=\(error.localizedDescription, privacy: .public)"
                )
                self.finish(key)
                return nil
            }
        }
        return true
    }
    func preloadDetailAndPlayback(_ video: VideoItem, api: BiliAPIClient, preferredQuality: Int? = nil,
        targetPreferredQuality: Int? = nil, cdnPreference: PlaybackCDNPreference? = nil, warmsMedia: Bool = true,
        mediaWarmupMode: VideoPreloadMediaWarmupMode = .full, mediaWarmupDelay: TimeInterval = 1.25,
        priority: TaskPriority = .utility, preloadSource: String = "other") {
        guard shouldAllowPreload(bvid: video.bvid, priority: priority) else { return }
        let effectivePreferredQuality = Self.effectiveStartupQuality(preferredQuality ?? defaultPreferredQuality)
        let effectiveTargetPreferredQuality =
            targetPreferredQuality ?? defaultTargetPreferredQuality ?? preferredQuality ?? defaultPreferredQuality
        if let cid = video.cid {
            preloadPlayURL(bvid: video.bvid, cid: cid, page: nil, preferredQuality: effectivePreferredQuality,
                targetPreferredQuality: effectiveTargetPreferredQuality, cdnPreference: cdnPreference, api: api,
                warmsMedia: warmsMedia, mediaWarmupMode: mediaWarmupMode, mediaWarmupDelay: mediaWarmupDelay,
                priority: priority, preloadSource: preloadSource)
            return
        }
        guard !video.bvid.isEmpty else { return }
        if let cached = cachedDetail(for: video.bvid) {
            guard let cid = cached.cid ?? cached.pages?.first?.cid else { return }
            preloadPlayURL(bvid: cached.bvid, cid: cid, page: nil, preferredQuality: effectivePreferredQuality,
                targetPreferredQuality: effectiveTargetPreferredQuality, cdnPreference: cdnPreference, api: api,
                warmsMedia: warmsMedia, mediaWarmupMode: mediaWarmupMode, mediaWarmupDelay: mediaWarmupDelay,
                priority: priority, preloadSource: preloadSource)
            return
        }
        preloadWebPagePlayInfo(bvid: video.bvid, api: api, preferredQuality: effectivePreferredQuality,
            targetPreferredQuality: effectiveTargetPreferredQuality, priority: priority)
        if let detailTask = detailTasks[video.bvid] {
            if priority == .userInitiated { detailTaskUserInitiatedFlags[video.bvid] = true }
            PlayerMetricsLog.logger.info(
                "playInfoPreloadJoinDetail bvid=\(video.bvid, privacy: .public) preferred=\(preferredQuality ?? self.defaultPreferredQuality ?? 0, privacy: .public) priority=\(String(describing: priority), privacy: .public)"
            )
            preloadPlayURLAfterDetail(detailTask, api: api, preferredQuality: effectivePreferredQuality,
                targetPreferredQuality: effectiveTargetPreferredQuality, cdnPreference: cdnPreference,
                warmsMedia: warmsMedia, mediaWarmupMode: mediaWarmupMode, mediaWarmupDelay: mediaWarmupDelay,
                priority: priority, preloadSource: preloadSource)
            return
        }
        detailTaskUserInitiatedFlags[video.bvid] = priority == .userInitiated
        let detailURLPriority = priority == .userInitiated ? URLSessionTask.highPriority : URLSessionTask.lowPriority
        detailTasks[video.bvid] = Task(priority: priority) { [bvid = video.bvid] in
            do {
                let detail = try await api.fetchVideoDetail(bvid: bvid, urlPriority: detailURLPriority)
                guard !Task.isCancelled else {
                    self.finishDetail(bvid)
                    throw CancellationError()
                }
                self.storeDetail(detail)
                if let cid = detail.cid ?? detail.pages?.first?.cid {
                    let storedSynchronously = self.storeCachedBVIDPlayInfoSynchronouslyIfAvailable(
                        bvid: detail.bvid, cid: cid, page: nil, preferredQuality: effectivePreferredQuality,
                        targetPreferredQuality: effectiveTargetPreferredQuality, cdnPreference: cdnPreference,
                        warmsMedia: warmsMedia, mediaWarmupMode: mediaWarmupMode, mediaWarmupDelay: mediaWarmupDelay)
                    if !storedSynchronously {
                        if priority == .userInitiated {
                            self.preloadPlayURL(
                                bvid: detail.bvid, cid: cid, page: nil, preferredQuality: effectivePreferredQuality,
                                targetPreferredQuality: effectiveTargetPreferredQuality, cdnPreference: cdnPreference,
                                api: api, warmsMedia: warmsMedia, mediaWarmupMode: mediaWarmupMode,
                                mediaWarmupDelay: mediaWarmupDelay, priority: priority, preloadSource: preloadSource)
                        } else {
                            Task(priority: priority) {
                                let stored = await self.storeBVIDPlayInfoIfAvailable(
                                    bvid: detail.bvid, cid: cid, page: nil, preferredQuality: effectivePreferredQuality,
                                    targetPreferredQuality: effectiveTargetPreferredQuality,
                                    cdnPreference: cdnPreference, warmsMedia: warmsMedia,
                                    mediaWarmupMode: mediaWarmupMode, mediaWarmupDelay: mediaWarmupDelay)
                                guard !Task.isCancelled, !stored else { return }
                                self.preloadPlayURL(
                                    bvid: detail.bvid, cid: cid, page: nil, preferredQuality: effectivePreferredQuality,
                                    targetPreferredQuality: effectiveTargetPreferredQuality,
                                    cdnPreference: cdnPreference, api: api, warmsMedia: warmsMedia,
                                    mediaWarmupMode: mediaWarmupMode, mediaWarmupDelay: mediaWarmupDelay,
                                    priority: priority, preloadSource: preloadSource)
                            }
                        }
                    }
                }
                self.finishDetail(bvid)
                return detail
            } catch {
                self.finishDetail(bvid)
                throw error
            }
        }
    }
    private func preloadPlayURLAfterDetail(_ detailTask: Task<VideoItem, Error>, api: BiliAPIClient,
        preferredQuality: Int?, targetPreferredQuality: Int?, cdnPreference: PlaybackCDNPreference?, warmsMedia: Bool,
        mediaWarmupMode: VideoPreloadMediaWarmupMode, mediaWarmupDelay: TimeInterval, priority: TaskPriority,
        preloadSource: String = "other") {
        Task(priority: priority) {
            do {
                let detail = try await detailTask.value
                guard !Task.isCancelled, let cid = detail.cid ?? detail.pages?.first?.cid else { return }
                if self.storeCachedBVIDPlayInfoSynchronouslyIfAvailable(
                    bvid: detail.bvid, cid: cid, page: nil, preferredQuality: preferredQuality,
                    targetPreferredQuality: targetPreferredQuality, cdnPreference: cdnPreference,
                    warmsMedia: warmsMedia, mediaWarmupMode: mediaWarmupMode, mediaWarmupDelay: mediaWarmupDelay)
                { return }
                if priority != .userInitiated,
                    await self.storeBVIDPlayInfoIfAvailable(
                        bvid: detail.bvid, cid: cid, page: nil, preferredQuality: preferredQuality,
                        targetPreferredQuality: targetPreferredQuality, cdnPreference: cdnPreference,
                        warmsMedia: warmsMedia, mediaWarmupMode: mediaWarmupMode, mediaWarmupDelay: mediaWarmupDelay)
                { return }
                self.preloadPlayURL(bvid: detail.bvid, cid: cid, page: nil, preferredQuality: preferredQuality,
                    targetPreferredQuality: targetPreferredQuality, cdnPreference: cdnPreference, api: api,
                    warmsMedia: warmsMedia, mediaWarmupMode: mediaWarmupMode, mediaWarmupDelay: mediaWarmupDelay,
                    priority: priority, preloadSource: preloadSource)
            } catch {
                guard !Task.isCancelled else { return }
                PlayerMetricsLog.logger.info(
                    "playInfoPreloadJoinDetailFailed preferred=\(preferredQuality ?? self.defaultPreferredQuality ?? 0, privacy: .public) error=\(error.localizedDescription, privacy: .public)"
                )
            }
        }
    }
    private func preloadWebPagePlayInfo(bvid: String, api: BiliAPIClient, preferredQuality: Int?,
        targetPreferredQuality _: Int? = nil, priority: TaskPriority) {
        guard !bvid.isEmpty else { return }
        trimExpiredBVIDPlayInfo()
        let effectivePreferredQuality = preferredQuality ?? defaultPreferredQuality
        let key = bvidPlayInfoKey(bvid: bvid, preferredQuality: effectivePreferredQuality)
        if let cached = bvidPlayInfoCache[key],
            !cached.data.shouldRefetchForPreferredQuality(effectivePreferredQuality ?? 0) {
            PlayerMetricsLog.logger.info(
                "playInfoPreloadWebpageCacheHit bvid=\(bvid, privacy: .public) preferred=\(effectivePreferredQuality ?? 0, privacy: .public)"
            )
            return
        }
        guard bvidPlayInfoTasks[key] == nil else { return }
        let start = CACurrentMediaTime()
        bvidPlayInfoTaskPreferredQualities[key] = effectivePreferredQuality
        PlayerMetricsLog.logger.info(
            "playInfoPreloadWebpageStart bvid=\(bvid, privacy: .public) preferred=\(effectivePreferredQuality ?? 0, privacy: .public) priority=\(String(describing: priority), privacy: .public)"
        )
        bvidPlayInfoTasks[key] = Task(priority: priority) {
            defer { self.finishBVIDPlayInfo(key) }
            do {
                let data = try await api.fetchWebPagePlayURL(
                    bvid: bvid, cid: 0, page: nil, preferredQuality: effectivePreferredQuality)
                guard !Task.isCancelled else { return nil }
                self.storeBVIDPlayInfo(data, for: key)
                self.trimBVIDPlayInfoCacheIfNeeded()
                PlayerMetricsLog.logger.info(
                    "playInfoPreloadWebpageComplete bvid=\(bvid, privacy: .public) preferred=\(effectivePreferredQuality ?? 0, privacy: .public) elapsedMs=\(PlayerMetricsLog.elapsedMilliseconds(since: start), format: .fixed(precision: 1), privacy: .public) qualities=\(Self.qualitySummary(data.playVariants), privacy: .public)"
                )
                return data
            } catch {
                guard !Task.isCancelled else { return nil }
                PlayerMetricsLog.logger.info(
                    "playInfoPreloadWebpageFailed bvid=\(bvid, privacy: .public) preferred=\(effectivePreferredQuality ?? 0, privacy: .public) elapsedMs=\(PlayerMetricsLog.elapsedMilliseconds(since: start), format: .fixed(precision: 1), privacy: .public) error=\(error.localizedDescription, privacy: .public)"
                )
                return nil
            }
        }
    }
    private func storeCachedBVIDPlayInfoSynchronouslyIfAvailable(
        bvid: String, cid: Int, page: Int?, preferredQuality: Int?,
        targetPreferredQuality: Int?, cdnPreference: PlaybackCDNPreference?, warmsMedia: Bool,
        mediaWarmupMode: VideoPreloadMediaWarmupMode, mediaWarmupDelay: TimeInterval
    ) -> Bool {
        let effectivePreferredQuality = preferredQuality ?? defaultPreferredQuality
        let effectiveTargetPreferredQuality =
            targetPreferredQuality ?? defaultTargetPreferredQuality ?? preferredQuality ?? defaultPreferredQuality
        let effectiveCDNPreference = cdnPreference ?? defaultCDNPreference
        if let cached = cachedPlayURL(for: bvid, cid: cid, page: page, preferredQuality: effectivePreferredQuality),
            !cached.shouldRefetchForPreferredQuality(effectivePreferredQuality ?? 0)
        { return true }
        for key in bvidPlayInfoKeys(bvid: bvid, preferredQuality: effectivePreferredQuality) {
            if let cached = bvidPlayInfoCache[key] {
                return storeBVIDPlayInfoDataIfNeeded(
                    cached.data, bvid: bvid, cid: cid, page: page, preferredQuality: effectivePreferredQuality,
                    targetPreferredQuality: effectiveTargetPreferredQuality, cdnPreference: effectiveCDNPreference,
                    warmsMedia: warmsMedia, mediaWarmupMode: mediaWarmupMode, mediaWarmupDelay: mediaWarmupDelay,
                    source: "cache")
            }
        }
        return false
    }
    private func storeBVIDPlayInfoIfAvailable(bvid: String, cid: Int, page: Int?, preferredQuality: Int?,
        targetPreferredQuality: Int?, cdnPreference: PlaybackCDNPreference?, warmsMedia: Bool,
        mediaWarmupMode: VideoPreloadMediaWarmupMode, mediaWarmupDelay: TimeInterval) async -> Bool {
        let effectivePreferredQuality = preferredQuality ?? defaultPreferredQuality
        let effectiveTargetPreferredQuality =
            targetPreferredQuality ?? defaultTargetPreferredQuality ?? preferredQuality ?? defaultPreferredQuality
        let effectiveCDNPreference = cdnPreference ?? defaultCDNPreference
        if let cached = cachedPlayURL(for: bvid, cid: cid, page: page, preferredQuality: effectivePreferredQuality),
            !cached.shouldRefetchForPreferredQuality(effectivePreferredQuality ?? 0)
        { return true }
        for key in bvidPlayInfoKeys(bvid: bvid, preferredQuality: effectivePreferredQuality) {
            if let cached = bvidPlayInfoCache[key] {
                return storeBVIDPlayInfoDataIfNeeded(
                    cached.data, bvid: bvid, cid: cid, page: page, preferredQuality: effectivePreferredQuality,
                    targetPreferredQuality: effectiveTargetPreferredQuality, cdnPreference: effectiveCDNPreference,
                    warmsMedia: warmsMedia, mediaWarmupMode: mediaWarmupMode, mediaWarmupDelay: mediaWarmupDelay,
                    source: "cache")
            }
            if let task = bvidPlayInfoTasks[key], let data = await task.value {
                return storeBVIDPlayInfoDataIfNeeded(
                    data, bvid: bvid, cid: cid, page: page, preferredQuality: effectivePreferredQuality,
                    targetPreferredQuality: effectiveTargetPreferredQuality, cdnPreference: effectiveCDNPreference,
                    warmsMedia: warmsMedia, mediaWarmupMode: mediaWarmupMode, mediaWarmupDelay: mediaWarmupDelay,
                    source: "pending")
            }
        }
        return false
    }
    private nonisolated static func effectiveStartupQuality(_ preferredQuality: Int?) -> Int? {
        preferredQuality ?? LibraryStore.defaultPreferredVideoQuality
    }
    private func storeBVIDPlayInfoDataIfNeeded(_ data: PlayURLData, bvid: String, cid: Int, page: Int?,
        preferredQuality: Int?, targetPreferredQuality: Int?, cdnPreference: PlaybackCDNPreference?, warmsMedia: Bool,
        mediaWarmupMode: VideoPreloadMediaWarmupMode, mediaWarmupDelay: TimeInterval, source: String) -> Bool {
        let effectivePage = normalizedPage(page)
        if let preferredQuality, data.shouldRefetchForPreferredQuality(preferredQuality) {
            PlayerMetricsLog.logger.info(
                "playInfoPreloadWebpageBypass bvid=\(bvid, privacy: .public) cid=\(cid, privacy: .public) preferred=\(preferredQuality, privacy: .public) source=\(source, privacy: .public) available=\(Self.qualitySummary(data.playVariants), privacy: .public)"
            )
            return false
        }
        if let cached = cachedPlayURL(for: bvid, cid: cid, page: effectivePage, preferredQuality: preferredQuality) {
            guard preferredQuality.map({ !cached.shouldRefetchForPreferredQuality($0) }) ?? true else { return false }
            if warmsMedia {
                store(cached, bvid: bvid, cid: cid, page: effectivePage, preferredQuality: preferredQuality,
                    targetPreferredQuality: targetPreferredQuality, cdnPreference: cdnPreference, warmsMedia: true,
                    mediaWarmupMode: mediaWarmupMode, mediaWarmupDelay: mediaWarmupDelay)
            }
            return true
        }
        store(data, bvid: bvid, cid: cid, page: effectivePage, preferredQuality: preferredQuality,
            targetPreferredQuality: targetPreferredQuality, cdnPreference: cdnPreference, warmsMedia: warmsMedia,
            mediaWarmupMode: mediaWarmupMode, mediaWarmupDelay: mediaWarmupDelay)
        PlayerMetricsLog.logger.info(
            "playInfoPreloadWebpageApplied bvid=\(bvid, privacy: .public) cid=\(cid, privacy: .public) preferred=\(preferredQuality ?? 0, privacy: .public) source=\(source, privacy: .public)"
        )
        return true
    }
    func cachedOrPendingWebPagePlayInfo(
        for bvid: String, preferredQuality: Int? = nil, maximumPendingWait: UInt64? = nil
    ) async -> PlayURLData? {
        await cachedOrPendingBVIDPlayInfo(
            for: bvid, preferredQuality: preferredQuality, maximumPendingWait: maximumPendingWait)
    }
    func webpagePlayInfo(
        for bvid: String, api: BiliAPIClient, preferredQuality: Int? = nil, priority: TaskPriority = .userInitiated
    ) async -> PlayURLData? {
        guard !bvid.isEmpty else { return nil }
        let effectivePreferredQuality = Self.effectiveStartupQuality(preferredQuality ?? defaultPreferredQuality)
        preloadWebPagePlayInfo(
            bvid: bvid, api: api, preferredQuality: effectivePreferredQuality,
            targetPreferredQuality: defaultTargetPreferredQuality ?? effectivePreferredQuality, priority: priority)
        return await cachedOrPendingBVIDPlayInfo(
            for: bvid, preferredQuality: effectivePreferredQuality, maximumPendingWait: nil)
    }
    func cachedOrPendingDetail(for bvid: String, maximumPendingWait: UInt64? = nil) async -> VideoItem? {
        if let cached = cachedDetail(for: bvid) { return cached }
        guard let task = detailTasks[bvid] else { return nil }
        if let maximumPendingWait {
            guard maximumPendingWait > 0, await PendingTaskDeadline.finishes(task, within: maximumPendingWait) else {
                return nil
            }
        }
        return try? await PendingTaskDeadline.awaitCancellable(task)
    }
    private func cachedOrPendingBVIDPlayInfo(for bvid: String, preferredQuality: Int?,
        maximumPendingWait: UInt64? = nil) async -> PlayURLData? {
        trimExpiredBVIDPlayInfo()
        let effectivePreferredQuality = preferredQuality ?? defaultPreferredQuality
        for key in bvidPlayInfoKeys(bvid: bvid, preferredQuality: effectivePreferredQuality) {
            if let cached = bvidPlayInfoCache[key] { return cached.data }
            if let task = bvidPlayInfoTasks[key] {
                if let maximumPendingWait {
                    guard maximumPendingWait > 0, await PendingTaskDeadline.finishes(task, within: maximumPendingWait)
                    else { return nil }
                }
                return await PendingTaskDeadline.awaitCancellable(task) ?? nil
            }
        }
        return nil
    }
    func prefetchCloudHistoryProgress(aid: Int, api: BiliAPIClient) {
        prefetchCloudHistoryProgress(aid: aid) { try? await api.fetchVideoHistoryProgress(aid: aid) }
    }
    func prefetchCloudHistoryProgress(aid: Int, fetch: @escaping @Sendable () async -> VideoHistoryProgress?) {
        guard aid > 0, cloudHistoryTasks[aid] == nil else { return }
        if let cached = cloudHistoryResults[aid], CACurrentMediaTime() - cached.at < cloudHistoryResultTTL { return }
        cloudHistoryTasks[aid] = Task(priority: .userInitiated) { [weak self] in
            let progress = await fetch()
            await self?.finishCloudHistoryPrefetch(aid: aid, progress: progress)
            return progress
        }
    }
    func cachedCloudHistoryProgress(for aid: Int) -> VideoHistoryProgress? {
        guard aid > 0, let cached = cloudHistoryResults[aid],
            CACurrentMediaTime() - cached.at < cloudHistoryResultTTL
        else { return nil }
        return cached.data
    }
    func cloudHistoryProgress(for aid: Int, api: BiliAPIClient) async -> VideoHistoryProgress? {
        await cloudHistoryProgress(for: aid) { try? await api.fetchVideoHistoryProgress(aid: aid) }
    }
    func cloudHistoryProgress(for aid: Int, fetch: @escaping @Sendable () async -> VideoHistoryProgress?) async
        -> VideoHistoryProgress? {
        guard aid > 0 else { return nil }
        if let cached = cloudHistoryResults[aid], CACurrentMediaTime() - cached.at < cloudHistoryResultTTL {
            return cached.data
        }
        if let task = cloudHistoryTasks[aid] { return await task.value }
        prefetchCloudHistoryProgress(aid: aid, fetch: fetch)
        return await cloudHistoryTasks[aid]?.value
    }
    private func finishCloudHistoryPrefetch(aid: Int, progress: VideoHistoryProgress?) {
        cloudHistoryTasks[aid] = nil
        guard let progress else { return }
        cloudHistoryResults[aid] = CachedCloudHistoryProgress(data: progress, at: CACurrentMediaTime())
        if cloudHistoryResults.count > maxCloudHistoryResultCount,
            let oldest = cloudHistoryResults.min(by: { $0.value.at < $1.value.at }) {
            cloudHistoryResults[oldest.key] = nil
        }
    }
    func cachedDetail(for bvid: String) -> VideoItem? {
        trimExpiredDetails()
        return detailCache[bvid]?.detail
    }
    func pgcSeasonInfo(
        seasonID: Int?, epID: Int?, api: BiliAPIClient, priority: TaskPriority = .userInitiated
    ) async throws -> PgcSeasonInfo {
        trimExpiredPgcSeasons()
        let key = pgcSeasonCacheKey(seasonID: seasonID, epID: epID)
        if let cached = pgcSeasonCache[key], cached.expiresAt > CACurrentMediaTime() {
            return cached.season
        }
        if let existing = pgcSeasonTasks[key] {
            return try await existing.value
        }
        let urlPriority = priority == .userInitiated ? URLSessionTask.highPriority : URLSessionTask.defaultPriority
        let task = Task<PgcSeasonInfo, Error>(priority: priority) {
            var season = try await api.fetchPgcSeasonInfo(seasonID: seasonID, epID: epID, priority: urlPriority)
            if let seasonID { season = season.withFallbackSeasonID(seasonID) }
            return season
        }
        pgcSeasonTasks[key] = task
        do {
            let season = try await task.value
            pgcSeasonTasks[key] = nil
            storePgcSeason(season, key: key)
            return season
        } catch {
            pgcSeasonTasks[key] = nil
            throw error
        }
    }
    func cachedPgcResolvedVideo(
        episodeID: Int, seasonID: Int?, title: String, cover: String?
    ) -> VideoItem? {
        trimExpiredPgcSeasons()
        let exactKey = pgcSeasonCacheKey(seasonID: seasonID, epID: episodeID)
        let route = PgcSeasonRoute(episodeID: episodeID, seasonID: seasonID, title: title, cover: cover)
        if let exact = pgcSeasonCache[exactKey],
            let resolved = route.playbackEpisode(in: exact.season)?.videoItem(in: exact.season)
        {
            return resolved
        }
        for entry in pgcSeasonCache.values {
            if let resolved = route.playbackEpisode(in: entry.season)?.videoItem(in: entry.season) {
                return resolved
            }
        }
        return nil
    }
    func preloadPGCEpisode(
        _ video: VideoItem, api: BiliAPIClient, preferredQuality: Int?,
        targetPreferredQuality: Int? = nil, cdnPreference: PlaybackCDNPreference = .automatic,
        priority: TaskPriority = .userInitiated
    ) async {
        let effectivePreferredQuality = Self.effectiveStartupQuality(preferredQuality ?? defaultPreferredQuality)
        let effectiveTargetPreferredQuality =
            targetPreferredQuality ?? defaultTargetPreferredQuality ?? preferredQuality ?? defaultPreferredQuality
        defaultPreferredQuality = effectivePreferredQuality
        defaultTargetPreferredQuality = effectiveTargetPreferredQuality
        defaultCDNPreference = cdnPreference

        var resolvedVideo = video
        if resolvedVideo.cid == nil, let epID = resolvedVideo.pgcEpisodeID, epID > 0 {
            guard let season = try? await pgcSeasonInfo(
                seasonID: resolvedVideo.pgcSeasonID, epID: epID, api: api, priority: priority),
                !Task.isCancelled
            else { return }
            let route = PgcSeasonRoute(
                episodeID: epID, seasonID: resolvedVideo.pgcSeasonID,
                title: resolvedVideo.title, cover: resolvedVideo.pic)
            if let episodeVideo = route.playbackEpisode(in: season)?.videoItem(in: season) {
                resolvedVideo = resolvedVideo.mergingFilledValues(from: episodeVideo)
            }
        }
        guard !Task.isCancelled, !resolvedVideo.bvid.isEmpty, let cid = resolvedVideo.cid else { return }
        let bvid = resolvedVideo.bvid
        guard shouldAllowPreload(bvid: bvid, priority: priority) else { return }
        let key = cacheKey(bvid: bvid, cid: cid, page: nil, preferredQuality: effectivePreferredQuality)
        let missesPreferred = cachedPlayURLMissingPreferredQuality(
            for: bvid, cid: cid, page: nil, preferredQuality: effectivePreferredQuality)
        if tasks[key] != nil { return }
        if let cached = cachedPlayURL(for: bvid, cid: cid, page: nil, preferredQuality: effectivePreferredQuality),
            !missesPreferred
        {
            store(cached, bvid: bvid, cid: cid, page: nil, preferredQuality: effectivePreferredQuality,
                targetPreferredQuality: effectiveTargetPreferredQuality, cdnPreference: cdnPreference,
                warmsMedia: true, mediaWarmupMode: .full, mediaWarmupDelay: 0)
            return
        }
        trimIfNeeded()
        activeOrder.append(key)
        taskUserInitiatedFlags[key] = priority == .userInitiated
        taskPreferredQualities[key] = effectivePreferredQuality
        let seasonID = resolvedVideo.pgcSeasonID
        let epID = resolvedVideo.pgcEpisodeID
        tasks[key] = Task(priority: priority) {
            do {
                let data = try await api.fetchPgcPlayURL(
                    bvid: bvid, cid: cid, seasonID: seasonID, epID: epID,
                    preferredQuality: effectivePreferredQuality)
                guard !Task.isCancelled else {
                    self.finish(key)
                    return nil
                }
                self.store(data, bvid: bvid, cid: cid, page: nil, preferredQuality: effectivePreferredQuality,
                    targetPreferredQuality: effectiveTargetPreferredQuality, cdnPreference: cdnPreference,
                    warmsMedia: true, mediaWarmupMode: .full, mediaWarmupDelay: 0)
                self.finish(key)
                return data
            } catch {
                self.finish(key)
                return nil
            }
        }
    }
    private func pgcSeasonCacheKey(seasonID: Int?, epID: Int?) -> String {
        "s:\(seasonID ?? 0)|e:\(epID ?? 0)"
    }
    private func trimExpiredPgcSeasons() {
        let now = CACurrentMediaTime()
        pgcSeasonCache = pgcSeasonCache.filter { $0.value.expiresAt > now }
    }
    private func storePgcSeason(_ season: PgcSeasonInfo, key: String) {
        let expiresAt = CACurrentMediaTime() + pgcSeasonCacheTTL
        pgcSeasonCache[key] = CachedPgcSeason(season: season, expiresAt: expiresAt)
        if pgcSeasonCache.count > maxPgcSeasonCacheCount,
            let oldest = pgcSeasonCache.min(by: { $0.value.expiresAt < $1.value.expiresAt })
        {
            pgcSeasonCache[oldest.key] = nil
        }
    }
    func detail(for bvid: String, api: BiliAPIClient, priority: TaskPriority = .userInitiated) async throws -> VideoItem
    {
        if let cached = cachedDetail(for: bvid) { return cached }
        if let task = detailTasks[bvid] {
            if priority == .userInitiated { detailTaskUserInitiatedFlags[bvid] = true }
            return try await PendingTaskDeadline.awaitCancellable(task)
        }
        detailTaskUserInitiatedFlags[bvid] = priority == .userInitiated
        let task = Task(priority: priority) { [bvid] in
            defer { self.finishDetail(bvid) }
            let detail = try await api.fetchVideoDetail(
                bvid: bvid,
                urlPriority: priority == .userInitiated ? URLSessionTask.highPriority : URLSessionTask.lowPriority)
            try Task.checkCancellation()
            self.storeDetail(detail)
            return detail
        }
        detailTasks[bvid] = task
        return try await PendingTaskDeadline.awaitCancellable(task)
    }
    func storeDetail(_ detail: VideoItem) {
        guard !detail.bvid.isEmpty else { return }
        detailCache[detail.bvid] = CachedVideoDetail(detail: detail, date: Date())
        trimDetailCacheIfNeeded()
    }
    func cachedRelatedVideos(for bvid: String, limit: Int? = nil) -> [VideoItem]? {
        trimExpiredRelated()
        guard let cached = relatedCache[bvid]?.videos, !cached.isEmpty else { return nil }
        return Self.limitedRelatedVideos(cached, limit: limit)
    }
    func fallbackRelatedVideos(excluding bvid: String, limit: Int? = nil) -> [VideoItem] {
        trimExpiredRelated()
        return Self.limitedRelatedVideos(
            recentRelatedCandidates.filter { !$0.bvid.isEmpty && $0.bvid != bvid }, limit: limit)
    }
    func relatedVideos(for bvid: String, api: BiliAPIClient, priority: TaskPriority = .utility, limit: Int? = nil)
        async throws -> [VideoItem] {
        if let cached = cachedRelatedVideos(for: bvid, limit: limit) { return cached }
        return try await refreshRelatedVideos(for: bvid, api: api, priority: priority, limit: limit)
    }
    func refreshRelatedVideos(for bvid: String, api: BiliAPIClient, priority: TaskPriority = .utility,
        limit: Int? = nil) async throws -> [VideoItem] {
        if let task = relatedTasks[bvid] { return Self.limitedRelatedVideos(try await task.value, limit: limit) }
        let task = Task(priority: priority) { [bvid] in
            defer { self.finishRelated(bvid) }
            let rawVideos = try await api.fetchVideoRelated(bvid: bvid)
            var seen = Set<String>()
            let deduplicated = rawVideos.filter {
                guard let id = $0.bvid.trimmedNil else { return false }
                return seen.insert(id).inserted
            }
            try Task.checkCancellation()
            self.storeRelatedVideos(deduplicated, for: bvid)
            return deduplicated
        }
        relatedTasks[bvid] = task
        return Self.limitedRelatedVideos(try await task.value, limit: limit)
    }
    func storeRelatedVideos(_ videos: [VideoItem], for bvid: String) {
        guard !bvid.isEmpty, !videos.isEmpty else { return }
        relatedCache[bvid] = CachedRelatedVideos(videos: videos, date: Date())
        rememberRelatedCandidates(videos, excluding: bvid)
        trimRelatedCacheIfNeeded()
    }
    private nonisolated static func limitedRelatedVideos(_ videos: [VideoItem], limit: Int?) -> [VideoItem] {
        guard let limit else { return videos }
        return limit > 0 ? Array(videos.prefix(limit)) : []
    }
    func cachedPlayURL(for bvid: String, cid: Int, page: Int?, preferredQuality: Int? = nil) -> PlayURLData? {
        trimExpiredPlayURLs()
        let effectivePage = normalizedPage(page)
        for key in pendingCacheKeys(bvid: bvid, cid: cid, page: effectivePage, preferredQuality: preferredQuality) {
            guard let data = playURLCache[key]?.data else { continue }
            if let preferredQuality, data.shouldRefetchForPreferredQuality(preferredQuality) { continue }
            return data
        }
        return nil
    }
    func cachedPlayablePlayURL(for bvid: String, cid: Int, page: Int?, preferredQuality: Int? = nil) -> PlayURLData? {
        trimExpiredPlayURLs(allowStalePlayable: true)
        for key in pendingCacheKeys(bvid: bvid, cid: cid, page: normalizedPage(page),
            preferredQuality: preferredQuality) {
            if let entry = playURLCache[key], entry.data.hasPlayableStreamPayload { return entry.data }
        }
        return nil
    }
    func beginFocusedPlaybackPreload(
        _ video: VideoItem, api: BiliAPIClient, preferredQuality: Int?,
        targetPreferredQuality: Int? = nil, cdnPreference: PlaybackCDNPreference = .automatic,
        warmsMedia: Bool = true, mediaWarmupMode: VideoPreloadMediaWarmupMode = .full,
        mediaWarmupDelay: TimeInterval = 0, preloadSource: String = "manual"
    ) {
        updatePlaybackPreferences(
            preferredQuality: preferredQuality, targetPreferredQuality: targetPreferredQuality,
            cdnPreference: cdnPreference)
        prioritizePlayback(for: video)
        preloadPlayInfo(
            video, api: api, preferredQuality: preferredQuality,
            targetPreferredQuality: targetPreferredQuality, cdnPreference: cdnPreference,
            priority: .userInitiated, warmsMedia: warmsMedia, mediaWarmupMode: mediaWarmupMode,
            mediaWarmupDelay: mediaWarmupDelay, preloadSource: preloadSource)
    }
    func resolveStartupPlayURL(
        for video: VideoItem, cid: Int, page: Int?, preferredQuality: Int?,
        targetPreferredQuality: Int?, cdnPreference: PlaybackCDNPreference,
        waitsForPending: Bool, maximumPendingWait: UInt64?
    ) async -> VideoStartupPlayURLCacheLookup {
        updatePlaybackPreferences(
            preferredQuality: preferredQuality, targetPreferredQuality: targetPreferredQuality,
            cdnPreference: cdnPreference)
        prioritizePlayback(for: video)
        let bvid = video.bvid
        if let cached = cachedPlayURL(for: bvid, cid: cid, page: page, preferredQuality: preferredQuality),
            preferredQuality.map({ !cached.shouldRefetchForPreferredQuality($0) }) ?? true
        {
            return VideoStartupPlayURLCacheLookup(primary: (cached, .cache), playableFallback: nil)
        }
        let immediatePlayable = cachedPlayablePlayURL(
            for: bvid, cid: cid, page: page, preferredQuality: preferredQuality)
        if let immediatePlayable,
            Self.canAcceptImmediatePlayableCache(immediatePlayable, preferredQuality: preferredQuality)
        {
            return VideoStartupPlayURLCacheLookup(primary: (immediatePlayable, .playableCache), playableFallback: nil)
        }
        let effectivePendingWait: UInt64? =
            if immediatePlayable != nil {
                maximumPendingWait
            } else {
                maximumPendingWait.map { max($0, 1_500_000_000) }
            }
        if waitsForPending,
            let pending = await cachedOrPendingPlayURL(
                for: bvid, cid: cid, page: page, waitsForPending: true,
                preferredQuality: preferredQuality, maximumPendingWait: effectivePendingWait)
        {
            let playable = cachedPlayablePlayURL(for: bvid, cid: cid, page: page, preferredQuality: preferredQuality)
            return VideoStartupPlayURLCacheLookup(primary: (pending, .pendingCache), playableFallback: playable)
        }
        if let playable = immediatePlayable
            ?? cachedPlayablePlayURL(for: bvid, cid: cid, page: page, preferredQuality: preferredQuality)
        {
            return VideoStartupPlayURLCacheLookup(primary: (playable, .playableCache), playableFallback: nil)
        }
        return VideoStartupPlayURLCacheLookup(primary: nil, playableFallback: nil)
    }
    func cachedOrPendingPlayURL(for bvid: String, cid: Int, page: Int?) async -> PlayURLData? {
        await cachedOrPendingPlayURL(for: bvid, cid: cid, page: page, waitsForPending: true)
    }
    func cachedOrPendingPlayURL(for bvid: String, cid: Int, page: Int?, waitsForPending: Bool,
        preferredQuality: Int? = nil, maximumPendingWait: UInt64? = nil) async -> PlayURLData? {
        if let cached = cachedPlayURL(for: bvid, cid: cid, page: page, preferredQuality: preferredQuality) {
            return preferredQuality.map { cached.shouldRefetchForPreferredQuality($0) } == true ? nil : cached
        }
        guard waitsForPending else { return nil }
        guard let task = matchingPendingPlayURLTask(bvid: bvid, cid: cid, page: page,
            preferredQuality: preferredQuality)
        else {
            let webpagePendingWait = maximumPendingWait.map { min($0, 180_000_000) }
            guard let data = await cachedOrPendingBVIDPlayInfo(
                for: bvid, preferredQuality: preferredQuality, maximumPendingWait: webpagePendingWait),
                storeBVIDPlayInfoDataIfNeeded(
                    data, bvid: bvid, cid: cid, page: page, preferredQuality: preferredQuality,
                    targetPreferredQuality: defaultTargetPreferredQuality, cdnPreference: defaultCDNPreference,
                    warmsMedia: false, mediaWarmupMode: .full, mediaWarmupDelay: 0, source: "detailWait")
            else { return nil }
            return cachedPlayURL(for: bvid, cid: cid, page: page, preferredQuality: preferredQuality)
        }
        if let maximumPendingWait {
            guard maximumPendingWait > 0, await PendingTaskDeadline.finishes(task, within: maximumPendingWait) else {
                return nil
            }
        }
        _ = await task.value
        return cachedPlayURL(for: bvid, cid: cid, page: page, preferredQuality: preferredQuality)
    }
    func pendingPlayURL(for bvid: String, cid: Int, page: Int?, preferredQuality: Int? = nil,
        maximumPendingWait: UInt64) async -> PlayURLData? {
        guard maximumPendingWait > 0,
            let task = matchingPendingPlayURLTask(bvid: bvid, cid: cid, page: page, preferredQuality: preferredQuality),
            await PendingTaskDeadline.finishes(task, within: maximumPendingWait)
        else { return nil }
        return cachedPlayURL(for: bvid, cid: cid, page: page, preferredQuality: preferredQuality)
    }
    private func matchingPendingPlayURLTask(bvid: String, cid: Int, page: Int?, preferredQuality: Int?) -> Task<
        PlayURLData?, Never
    >? {
        for key in pendingCacheKeys(bvid: bvid, cid: cid, page: page, preferredQuality: preferredQuality) {
            guard let task = tasks[key], preferredQuality == nil || taskPreferredQualities[key] == preferredQuality
            else { continue }
            return task
        }
        return nil
    }
    func store(_ data: PlayURLData, bvid: String, cid: Int, page: Int?, preferredQuality: Int? = nil,
        targetPreferredQuality: Int? = nil, cdnPreference: PlaybackCDNPreference? = nil, warmsMedia: Bool = true,
        mediaWarmupMode: VideoPreloadMediaWarmupMode = .full, mediaWarmupDelay: TimeInterval = 0) {
        guard data.hasPlayableStreamPayload else { return }
        let effectivePage = normalizedPage(page)
        let effectiveCDNPreference = cdnPreference ?? defaultCDNPreference
        let effectiveTargetPreferredQuality =
            targetPreferredQuality ?? defaultTargetPreferredQuality ?? preferredQuality ?? defaultPreferredQuality
        let now = Date()
        let expiresAt = PlayURLMediaExpiration.expirationDate(for: data, storedAt: now, fallbackTTL: cachedPlayURLTTL)
        guard PlayURLMediaExpiration.isReusable(expirationDate: expiresAt, now: now) else { return }
        let entry = CachedPlayURL(data: data, date: now, expiresAt: expiresAt)
        playURLCache[cacheKey(bvid: bvid, cid: cid, page: effectivePage)] = entry
        if let preferredQuality {
            playURLCache[cacheKey(bvid: bvid, cid: cid, page: effectivePage, preferredQuality: preferredQuality)] =
                entry
        }
        if warmsMedia {
            scheduleStartupPackageWarmup(data, bvid: bvid, cid: cid, preferredQuality: preferredQuality,
                targetPreferredQuality: effectiveTargetPreferredQuality, page: effectivePage,
                cdnPreference: effectiveCDNPreference, mediaWarmupMode: mediaWarmupMode, delay: mediaWarmupDelay)
        }
        trimPlayURLCacheIfNeeded()
    }
    @discardableResult func warmVariantAndWait(_ variant: PlayVariant, bvid: String, timeout: TimeInterval = 1.2) async
        -> Bool {
        guard let source = PlayableMediaWarmupSource(variant: variant) else { return false }
        return await runTimedMediaWarmup(
            key: "manual|\(bvid)|\(variant.quality)|\(source.identity)", timeout: timeout,
            operation: { await Self.warmPlayableMedia(source, bvid: bvid) })
    }
    @discardableResult func warmVariantAndWaitCached(
        _ variant: PlayVariant, bvid: String, cid: Int, page: Int?, delay: TimeInterval = 0, timeout: TimeInterval = 1.2
    ) async -> Bool {
        guard let source = PlayableMediaWarmupSource(variant: variant) else { return false }
        let key = "\(cacheKey(bvid: bvid, cid: cid, page: page))|variant|\(variant.quality)|\(source.identity)"
        trimExpiredMediaWarmups()
        if mediaWarmupCache[key] != nil { return true }
        if mediaWarmupTasks[key] == nil { scheduleMediaWarmup(source, bvid: bvid, key: key, delay: delay) }
        guard let task = mediaWarmupTasks[key],
            await PendingTaskDeadline.finishes(task, within: UInt64(max(timeout, 0) * 1_000_000_000))
        else { return false }
        return mediaWarmupCache[key] != nil
    }
    func warmVariant(_ variant: PlayVariant, bvid: String, cid: Int, page: Int?, delay: TimeInterval = 0) {
        guard let source = PlayableMediaWarmupSource(variant: variant) else { return }
        let key = "\(cacheKey(bvid: bvid, cid: cid, page: page))|variant|\(variant.quality)|\(source.identity)"
        scheduleMediaWarmup(source, bvid: bvid, key: key, delay: delay)
    }
    func waitForStartupPackageWarmup(bvid: String, cid: Int, page: Int?, preferredQuality: Int?,
        targetPreferredQuality: Int?, cdnPreference: PlaybackCDNPreference, timeout: TimeInterval
    ) async -> VideoStartupPackageWarmupWaitResult {
        trimExpiredMediaWarmups()
        let candidateKeys = startupPackageWarmupCandidateKeys(
            bvid: bvid, cid: cid, page: page, preferredQuality: preferredQuality,
            targetPreferredQuality: targetPreferredQuality, cdnPreference: cdnPreference)
        if isAnyMediaWarmupCached(candidateKeys) { return .ready }
        guard let warmupMatch = startupPackageWarmupTask(candidateKeys: candidateKeys, bvid: bvid) else {
            return .missing
        }
        #if DEBUG
            if !candidateKeys.contains(warmupMatch.key), let requestedKey = candidateKeys.first {
                let requested = requestedKey.split(separator: "|")
                let matched = warmupMatch.key.split(separator: "|")
                func part(_ items: [Substring], _ idx: Int) -> String {
                    items.indices.contains(idx) ? String(items[idx]) : "-"
                }
                await PlayerMetricsLog.record(
                    .manifestStage, metricsID: bvid, message: [
                        "startupWarmupLooseJoin", "requestedCID=\(part(requested, 1))",
                        "matchedCID=\(part(matched, 1))", "requestedQ=\(part(requested, 3))",
                        "matchedQ=\(part(matched, 3))", "requestedCodec=\(part(requested, 4))",
                        "matchedCodec=\(part(matched, 4))",
                        "requestedTarget=\(requested.first { $0.hasPrefix("targetq") }.map(String.init) ?? "-")",
                        "matchedTarget=\(matched.first { $0.hasPrefix("targetq") }.map(String.init) ?? "-")",
                    ].joined(separator: " "))
            }
        #endif
        let timeoutSeconds = max(timeout, 0)
        guard timeoutSeconds > 0 else { return .deferred }
        guard await PendingTaskDeadline.finishes(
            warmupMatch.task, within: UInt64((timeoutSeconds * 1_000_000_000).rounded()))
        else { return .timeout }
        trimExpiredMediaWarmups()
        return isAnyMediaWarmupCached(Array(Set(candidateKeys + [warmupMatch.key]))) ? .ready : .missing
    }
    func prebuildStartupPackageAndWait(variant: PlayVariant, targetVariant: PlayVariant?, bvid: String, cid: Int,
        page: Int?, durationHint: TimeInterval?, cdnPreference: PlaybackCDNPreference, timeout: TimeInterval
    ) async -> VideoStartupPackageWarmupWaitResult {
        guard variant.isPlayable, let source = PlayableMediaWarmupSource(variant: variant) else { return .missing }
        let preferredQuality = variant.quality
        let targetPreferredQuality = targetVariant?.quality ?? variant.quality
        let key = startupWarmupKey(bvid: bvid, cid: cid, page: page, preferredQuality: preferredQuality,
            targetPreferredQuality: targetPreferredQuality, cdnPreference: cdnPreference, routePlanOnly: false)
        trimExpiredMediaWarmups()
        if mediaWarmupCache[key] != nil {
            await PlayerMetricsLog.record(
                .manifestStage, metricsID: bvid, message:
                    "startupPrebuild=hit variant=q\(variant.quality) targetQ=q\(targetPreferredQuality) cdnPreference=\(cdnPreference.cacheKey) key=exact"
            )
            return .ready
        }
        let didCreateWarmup: Bool
        if mediaWarmupTasks[key] == nil {
            guard reserveMediaWarmupSlot(key: key, bvid: bvid, countsAgainstFullBudget: true) else { return .missing }
            didCreateWarmup = true
            mediaWarmupTasks[key] = Task(priority: .userInitiated) {
                async let prebuild = Self.prebuildPlayableManifest(
                    source, bvid: bvid, durationHint: durationHint, cdnPreference: cdnPreference, buildsBridge: true,
                    waitsForDemuxWarmup: false)
                async let packets = Self.warmStartupPackets(source, bvid: bvid, cdnPreference: cdnPreference)
                let (didPrebuild, packetWarmup) = await (prebuild, packets)
                let didWarmPackets = packetWarmup.isReady
                let didComplete = didPrebuild && didWarmPackets
                if didComplete { self.markMediaWarmupReady(key) }
                await PlayerMetricsLog.record(.manifestStage, metricsID: bvid,
                    message: "startupPrebuild=\(didPrebuild ? "ready" : "skip") variant=q\(variant.quality)")
                await PlayerMetricsLog.record(
                    .manifestStage, metricsID: bvid, message:
                        "startupRanges=\(didWarmPackets ? "ready" : "skip") packets=\(packetWarmup.diagnosticState) variant=q\(variant.quality)"
                )
                self.finishMediaWarmup(key, didWarm: didComplete)
            }
        } else { didCreateWarmup = false }
        let effectiveTimeout =
            didCreateWarmup ? timeout : Self.joinedStartupPackageWarmupWait(for: variant, requestedTimeout: timeout)
        await PlayerMetricsLog.record(
            .manifestStage, metricsID: bvid, message: [
                "startupPrebuild=\(didCreateWarmup ? "queued" : "join")", "variant=q\(variant.quality)",
                "targetQ=q\(targetPreferredQuality)", "cdnPreference=\(cdnPreference.cacheKey)", "key=exact",
                "wait=\(Int((effectiveTimeout * 1000).rounded()))ms", ].joined(separator: " "))
        return await waitForStartupPackageWarmup(bvid: bvid, cid: cid, page: page, preferredQuality: preferredQuality,
            targetPreferredQuality: targetPreferredQuality, cdnPreference: cdnPreference, timeout: effectiveTimeout)
    }
    @discardableResult func warmVariantAroundSeek(_ variant: PlayVariant, bvid: String, cid: Int, page: Int?,
        playbackTime: TimeInterval, timeout: TimeInterval = 0.9) async -> Bool {
        guard let source = PlayableMediaWarmupSource(variant: variant), playbackTime.isFinite, playbackTime > 0 else {
            return false
        }
        let seekBucket = Int(max(0, playbackTime) / 30)
        let key =
            "\(cacheKey(bvid: bvid, cid: cid, page: page))|seek|\(seekBucket)|\(variant.quality)|\(source.identity)"
        trimExpiredMediaWarmups()
        if mediaWarmupCache[key] != nil { return true }
        return await runTimedMediaWarmup(
            key: key, timeout: timeout,
            operation: { await Self.warmPlayableMedia(source, bvid: bvid, around: playbackTime) })
    }
    private func runTimedMediaWarmup(key: String, timeout: TimeInterval,
        operation: @escaping @Sendable () async -> Bool) async -> Bool {
        let warmupTask = Task(priority: .userInitiated) { await operation() }
        guard await PendingTaskDeadline.finishes(warmupTask, within: UInt64(max(timeout, 0) * 1_000_000_000)) else {
            warmupTask.cancel()
            return false
        }
        let didWarm = await warmupTask.value
        if didWarm { markMediaWarmupReady(key) }
        return didWarm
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
    private func clearPlayURLTasksAndState() {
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
    private func cancelPlayURLTask(_ key: String) {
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
    func cancelMediaWarmups(clearCache: Bool = false) {
        mediaWarmupTasks.values.forEach { $0.cancel() }
        mediaWarmupTasks.removeAll()
        mediaWarmupRecords.removeAll()
        if clearCache {
            mediaWarmupCache.removeAll()
            Task { await LocalHLSBridge.clearWarmupCache() }
        }
    }
    func cancelMediaWarmups(except video: VideoItem) {
        guard !video.bvid.isEmpty else {
            cancelMediaWarmups(clearCache: false)
            return
        }
        let keepPrefix = "\(video.bvid)|"
        let keepKey = video.cid.map { cacheKey(bvid: video.bvid, cid: $0, page: nil) }
        for (key, task) in mediaWarmupTasks where key != keepKey && !key.hasPrefix(keepPrefix) { task.cancel() }
        mediaWarmupTasks = mediaWarmupTasks.filter { $0.key == keepKey || $0.key.hasPrefix(keepPrefix) }
        mediaWarmupRecords = mediaWarmupRecords.filter { $0.key == keepKey || $0.key.hasPrefix(keepPrefix) }
    }
    func prioritizePlayback(for video: VideoItem) {
        guard !video.bvid.isEmpty else { return }
        focusedPlaybackBVID = video.bvid
        focusedPlaybackUntil = Date().addingTimeInterval(5)
        let keepPrefix = "\(video.bvid)|"
        let keepKey = video.cid.map { cacheKey(bvid: video.bvid, cid: $0, page: nil) }
        for key in Array(tasks.keys) where key != keepKey && !key.hasPrefix(keepPrefix) { cancelPlayURLTask(key) }
        for (key, task) in detailTasks where key != video.bvid {
            task.cancel()
            finishDetail(key)
        }
        for (key, task) in bvidPlayInfoTasks where !key.hasPrefix(keepPrefix) {
            task.cancel()
            finishBVIDPlayInfo(key)
        }
        cancelMediaWarmups(except: video)
        promoteStartupWarmupIfPossible(for: video)
    }
    func releasePlaybackPriority(for bvid: String) {
        guard !bvid.isEmpty, focusedPlaybackBVID == bvid else { return }
        focusedPlaybackBVID = nil
        focusedPlaybackUntil = nil
    }
    private func promoteStartupWarmupIfPossible(for video: VideoItem) {
        guard let cid = video.cid else { return }
        let preferredQuality = defaultPreferredQuality
        let targetQuality = defaultTargetPreferredQuality ?? preferredQuality
        let cdn = defaultCDNPreference
        promoteCachedStartupWarmupIfPossible(bvid: video.bvid, cid: cid, page: nil, preferredQuality: preferredQuality,
            targetPreferredQuality: targetQuality, cdnPreference: cdn, source: "focusCache")
        guard let task = matchingPendingPlayURLTask(
            bvid: video.bvid, cid: cid, page: nil, preferredQuality: preferredQuality)
        else { return }
        Task(priority: .userInitiated) { [task, bvid = video.bvid] in
            guard await task.value != nil else { return }
            self.promoteCachedStartupWarmupIfPossible(
                bvid: bvid, cid: cid, page: nil, preferredQuality: preferredQuality,
                targetPreferredQuality: targetQuality, cdnPreference: cdn, source: "focusPending")
        }
    }
    private func promoteCachedStartupWarmupIfPossible(
        bvid: String, cid: Int, page: Int?, preferredQuality: Int?, targetPreferredQuality: Int?,
        cdnPreference: PlaybackCDNPreference, source: String) {
        guard isFocusedPlayback(bvid),
            let data = cachedPlayablePlayURL(for: bvid, cid: cid, page: page, preferredQuality: preferredQuality)
        else { return }
        scheduleStartupPackageWarmup(data, bvid: bvid, cid: cid, preferredQuality: preferredQuality,
            targetPreferredQuality: targetPreferredQuality, page: page, cdnPreference: cdnPreference,
            mediaWarmupMode: .full, delay: 0)
        PlayerMetricsLog.logger.info(
            "playInfoStartupWarmupPromote bvid=\(bvid, privacy: .public) cid=\(cid, privacy: .public) preferred=\(preferredQuality ?? 0, privacy: .public) source=\(source, privacy: .public)"
        )
        Task { @MainActor in
            PlayerMetricsLog.record(
                .manifestStage, metricsID: bvid, message: "startupPromote=\(source) q\(preferredQuality ?? 0)")
        }
    }
    private func shouldAllowPreload(bvid: String, priority: TaskPriority) -> Bool {
        guard priority != .userInitiated, let focusedPlaybackBVID, let focusedPlaybackUntil else { return true }
        if Date() >= focusedPlaybackUntil {
            self.focusedPlaybackBVID = nil
            self.focusedPlaybackUntil = nil
            return true
        }
        return bvid == focusedPlaybackBVID
    }
    private nonisolated static func trimTimedMap<K: Hashable, V>(
        _ map: inout [K: V], maxCount: Int, keep: (V) -> Bool, date: (V) -> Date) {
        map = map.filter { keep($0.value) }
        guard map.count > maxCount else { return }
        let keptKeys = Set(map.sorted { date($0.value) > date($1.value) }.prefix(maxCount).map(\.key))
        map = map.filter { keptKeys.contains($0.key) }
    }
    private func trimRelatedEarlyPlayURLPrefetchTraces() {
        let cutoff = Date().addingTimeInterval(-relatedTraceTTL)
        Self.trimTimedMap(
            &relatedEarlyPlayURLPrefetchTraces, maxCount: maxRelatedTraceCount, keep: { $0.startedAt >= cutoff },
            date: \.startedAt)
    }
    private func trimRelatedStartupPackageWarmupTraces() {
        let cutoff = Date().addingTimeInterval(-relatedTraceTTL)
        Self.trimTimedMap(
            &relatedStartupPackageWarmupTraces, maxCount: maxRelatedTraceCount, keep: { $0.startedAt >= cutoff },
            date: \.startedAt)
    }
    private func finish(_ key: String) {
        tasks[key] = nil
        taskUserInitiatedFlags[key] = nil
        taskPreferredQualities[key] = nil
        pendingMediaWarmupRequests[key] = nil
        activeOrder.removeAll { $0 == key }
    }
    private func finishDetail(_ bvid: String) {
        detailTasks[bvid] = nil
        detailTaskUserInitiatedFlags[bvid] = nil
    }
    private func finishBVIDPlayInfo(_ key: String) {
        bvidPlayInfoTasks[key] = nil
        bvidPlayInfoTaskPreferredQualities[key] = nil
    }
    private func finishMediaWarmup(_ key: String, didWarm: Bool) {
        mediaWarmupTasks[key] = nil
        mediaWarmupRecords[key] = nil
        if didWarm { markMediaWarmupReady(key) } else { trimMediaWarmupCacheIfNeeded() }
    }
    private func markMediaWarmupReady(_ key: String) {
        mediaWarmupCache[key] = Date()
        trimMediaWarmupCacheIfNeeded()
    }
    private var activeFullMediaWarmupCount: Int { mediaWarmupRecords.values.filter(\.countsAgainstFullBudget).count }
    private func reserveMediaWarmupSlot(key: String, bvid: String, countsAgainstFullBudget: Bool) -> Bool {
        removeFinishedMediaWarmupRecords()
        guard countsAgainstFullBudget else {
            mediaWarmupRecords[key] = MediaWarmupRecord(bvid: bvid, countsAgainstFullBudget: false, startedAt: Date())
            return true
        }
        let budget = Self.mediaWarmupBudget()
        let isProtected = isFocusedPlayback(bvid)
        enforceMediaWarmupBudget(budget)
        if !isProtected && !budget.allowsBackgroundFullWarmup {
            logMediaWarmupBudgetDecision("skip", key: key, bvid: bvid, reason: budget.reason)
            return false
        }
        if activeFullMediaWarmupCount >= budget.maximumFullWarmups, isProtected {
            cancelOldestBackgroundFullWarmup(reason: "focusedPlayback")
        }
        guard activeFullMediaWarmupCount < budget.maximumFullWarmups else {
            logMediaWarmupBudgetDecision("skip", key: key, bvid: bvid, reason: "fullWarmupBudget")
            return false
        }
        mediaWarmupRecords[key] = MediaWarmupRecord(bvid: bvid, countsAgainstFullBudget: true, startedAt: Date())
        return true
    }
    private func enforceMediaWarmupBudget(_ budget: MediaWarmupBudget) {
        removeFinishedMediaWarmupRecords()
        if !budget.allowsBackgroundFullWarmup {
            for (key, record) in mediaWarmupRecords
            where record.countsAgainstFullBudget && !isFocusedPlayback(record.bvid) {
                cancelMediaWarmup(key: key, reason: budget.reason)
            }
        }
        while activeFullMediaWarmupCount > budget.maximumFullWarmups {
            guard cancelOldestBackgroundFullWarmup(reason: "fullWarmupBudget") else { break }
        }
    }
    private func removeFinishedMediaWarmupRecords() {
        if !mediaWarmupRecords.isEmpty {
            mediaWarmupRecords = mediaWarmupRecords.filter { mediaWarmupTasks[$0.key] != nil }
        }
    }
    @discardableResult private func cancelOldestBackgroundFullWarmup(reason: String) -> Bool {
        guard let candidate = mediaWarmupRecords.filter({
            $0.value.countsAgainstFullBudget && !isFocusedPlayback($0.value.bvid)
        }).min(by: { $0.value.startedAt < $1.value.startedAt }) else { return false }
        cancelMediaWarmup(key: candidate.key, reason: reason)
        return true
    }
    private func cancelMediaWarmup(key: String, reason: String) {
        mediaWarmupTasks[key]?.cancel()
        mediaWarmupTasks[key] = nil
        mediaWarmupRecords[key] = nil
        logMediaWarmupBudgetDecision("cancel", key: key, bvid: nil, reason: reason)
    }
    private func isFocusedPlayback(_ bvid: String) -> Bool {
        guard focusedPlaybackBVID == bvid, let focusedPlaybackUntil else { return false }
        if Date() < focusedPlaybackUntil { return true }
        self.focusedPlaybackBVID = nil
        self.focusedPlaybackUntil = nil
        return false
    }
    private func logMediaWarmupBudgetDecision(_ action: String, key: String?, bvid: String?, reason: String) {
        PlayerMetricsLog.logger.info(
            "mediaWarmupBudget action=\(action, privacy: .public) reason=\(reason, privacy: .public) bvid=\(bvid ?? "-", privacy: .public) key=\(key ?? "-", privacy: .public)"
        )
    }
    private func trimIfNeeded() {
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
    nonisolated private func cacheKey(bvid: String, cid: Int, page: Int?, preferredQuality: Int? = nil) -> String {
        "\(bvid)|\(cid)|\(normalizedPage(page) ?? 0)|q\(preferredQuality ?? 0)|\(Self.playURLCodecCachePolicyToken(preferredQuality: preferredQuality))"
    }
    nonisolated private func normalizedPage(_ page: Int?) -> Int? { (page ?? 0) > 1 ? page : nil }
    private func bvidPlayInfoKey(bvid: String, preferredQuality: Int?) -> String {
        "\(bvid)|webpage|q\(preferredQuality ?? 0)|\(Self.playURLCodecCachePolicyToken(preferredQuality: preferredQuality))"
    }
    private nonisolated static func playURLCodecCachePolicyToken(preferredQuality: Int?) -> String {
        let preference = VideoCodecPreference.stored()
        let policy = preferredQuality == 126
            ? "dolbyAutoStrictV4" : (preference.codecOrder.first == .av1 && PlaybackCodecPolicy.canDecodeAV1
                ? "av1FirstHardwareV1" : "hevcFirstV2")
        return "codec-\(preference.rawValue)-\(policy)"
    }
    private func bvidPlayInfoKeys(bvid: String, preferredQuality: Int?) -> [String] {
        var seen = Set<String>()
        return [
            bvidPlayInfoKey(bvid: bvid, preferredQuality: preferredQuality),
            bvidPlayInfoKey(bvid: bvid, preferredQuality: nil),
        ].filter { seen.insert($0).inserted }
    }
    nonisolated private func pendingCacheKeys(bvid: String, cid: Int, page: Int?, preferredQuality: Int?) -> [String] {
        var keys = [cacheKey(bvid: bvid, cid: cid, page: page, preferredQuality: preferredQuality),
            cacheKey(bvid: bvid, cid: cid, page: page)]
        if page != nil {
            keys.append(cacheKey(bvid: bvid, cid: cid, page: nil, preferredQuality: preferredQuality))
            keys.append(cacheKey(bvid: bvid, cid: cid, page: nil))
        }
        var seen = Set<String>()
        return keys.filter { seen.insert($0).inserted }
    }
    private func scheduleStartupPackageWarmup(_ data: PlayURLData, bvid: String, cid: Int, preferredQuality: Int?,
        targetPreferredQuality: Int?, page: Int?, cdnPreference: PlaybackCDNPreference,
        mediaWarmupMode: VideoPreloadMediaWarmupMode, delay: TimeInterval = 0) {
        let routePlanOnly =
            mediaWarmupMode.isRoutePlanOnly || shouldUseRoutePlanOnlyStartupWarmup(for: bvid, delay: delay)
            || shouldDowngradeStartupWarmupToRoutePlan(bvid: bvid)
        let key = startupWarmupKey(bvid: bvid, cid: cid, page: page, preferredQuality: preferredQuality,
            targetPreferredQuality: targetPreferredQuality, cdnPreference: cdnPreference, routePlanOnly: routePlanOnly)
        trimExpiredMediaWarmups()
        guard mediaWarmupTasks[key] == nil, mediaWarmupCache[key] == nil,
            reserveMediaWarmupSlot(key: key, bvid: bvid, countsAgainstFullBudget: !routePlanOnly)
        else { return }
        let priority: TaskPriority = delay <= 0 ? .userInitiated : .utility
        PlayerMetricsLog.logger.info(
            "playInfoStartupWarmupScheduled bvid=\(bvid, privacy: .public) mode=\(routePlanOnly ? "routePlanOnly" : "full", privacy: .public) preferred=\(preferredQuality ?? 0, privacy: .public) target=\(targetPreferredQuality ?? 0, privacy: .public) delayMs=\(Int((delay * 1000).rounded()), privacy: .public)"
        )
        mediaWarmupTasks[key] = Task(priority: priority) {
            if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
            guard !Task.isCancelled else {
                self.finishMediaWarmup(key, didWarm: false)
                return
            }
            let prebuildTask = Task(priority: priority) {
                await Self.prebuildPlayableManifest(data, bvid: bvid, preferredQuality: preferredQuality,
                    targetPreferredQuality: targetPreferredQuality, cdnPreference: cdnPreference,
                    buildsBridge: !routePlanOnly, waitsForDemuxWarmup: false)
            }
            let packetsTask: Task<HLSStartupPacketWarmupResult, Never>? = routePlanOnly ? nil
                : Task(priority: priority) {
                    await Self.warmStartupPackets(
                        data, bvid: bvid, preferredQuality: preferredQuality, cdnPreference: cdnPreference)
                }
            let didPrebuild = await prebuildTask.value
            let packetWarmup = await packetsTask?.value
            let didWarmPackets = packetWarmup?.isReady == true
            let didComplete = didPrebuild && didWarmPackets
            if didComplete { self.markMediaWarmupReady(key) }
            let packetState = routePlanOnly ? "deferred" : (packetWarmup?.diagnosticState ?? "video=skip audio=skip")
            let rangeState = didWarmPackets ? "ready" : (routePlanOnly ? "deferred" : "skip")
            await PlayerMetricsLog.record(.manifestStage, metricsID: bvid,
                message: "startupPackage routePlan=\(didPrebuild ? "ready" : "skip") ranges=\(rangeState) packets=\(packetState)"
            )
            PlayerMetricsLog.logger.info(
                "playInfoStartupWarmupComplete bvid=\(bvid, privacy: .public) mode=\(routePlanOnly ? "routePlanOnly" : "full", privacy: .public) routePlan=\(didPrebuild ? "ready" : "skip", privacy: .public) ranges=\(rangeState, privacy: .public) packets=\(packetState, privacy: .public)"
            )
            self.finishMediaWarmup(key, didWarm: didComplete)
        }
    }
    private func startupWarmupKey(bvid: String, cid: Int, page: Int?, preferredQuality: Int?,
        targetPreferredQuality: Int?, cdnPreference: PlaybackCDNPreference, routePlanOnly: Bool) -> String {
        "\(cacheKey(bvid: bvid, cid: cid, page: page, preferredQuality: preferredQuality))|\(routePlanOnly ? "startupRoutePlan" : "startupPackage")|targetq\(targetPreferredQuality ?? 0)|\(cdnPreference.cacheKey)"
    }
    private func startupPackageWarmupCandidateKeys(bvid: String, cid: Int, page: Int?, preferredQuality: Int?,
        targetPreferredQuality: Int?, cdnPreference: PlaybackCDNPreference) -> [String] {
        var seen = Set<String>()
        return pendingCacheKeys(bvid: bvid, cid: cid, page: page, preferredQuality: preferredQuality).map {
            "\($0)|startupPackage|targetq\(targetPreferredQuality ?? 0)|\(cdnPreference.cacheKey)"
        }.filter { seen.insert($0).inserted }
    }
    private func startupPackageWarmupTask(candidateKeys: [String], bvid: String) -> StartupPackageWarmupTaskMatch? {
        for key in candidateKeys {
            if let task = mediaWarmupTasks[key] { return StartupPackageWarmupTaskMatch(key: key, task: task) }
        }
        return mediaWarmupTasks.first { $0.key.hasPrefix("\(bvid)|") && $0.key.contains("|startupPackage|") }.map {
            StartupPackageWarmupTaskMatch(key: $0.key, task: $0.value)
        }
    }
    private func isAnyMediaWarmupCached(_ keys: [String]) -> Bool { keys.contains { mediaWarmupCache[$0] != nil } }
    private struct StartupPackageWarmupTaskMatch {
        let key: String
        let task: Task<Void, Never>
    }
    private struct PendingMediaWarmupRequest: Sendable {
        let targetPreferredQuality: Int?
        let cdnPreference: PlaybackCDNPreference
        let mediaWarmupMode: VideoPreloadMediaWarmupMode
        let mediaWarmupDelay: TimeInterval
    }
    private func shouldUseRoutePlanOnlyStartupWarmup(for bvid: String, delay: TimeInterval) -> Bool {
        delay > 0.2 && isFocusedPlayback(bvid)
    }
    private func shouldDowngradeStartupWarmupToRoutePlan(bvid: String) -> Bool {
        let budget = Self.mediaWarmupBudget()
        let isProtected = isFocusedPlayback(bvid)
        enforceMediaWarmupBudget(budget)
        if !isProtected && !budget.allowsBackgroundFullWarmup {
            logMediaWarmupBudgetDecision("downgrade", key: nil, bvid: bvid, reason: budget.reason)
            return true
        }
        if !isProtected && activeFullMediaWarmupCount >= budget.maximumFullWarmups {
            logMediaWarmupBudgetDecision("downgrade", key: nil, bvid: bvid, reason: "fullWarmupBudget")
            return true
        }
        return false
    }
    private nonisolated static func joinedStartupPackageWarmupWait(
        for variant: PlayVariant, requestedTimeout: TimeInterval) -> TimeInterval {
        guard requestedTimeout > 0 else { return 0 }
        let maxWait: TimeInterval = videoCodecFamily(variant) == "av1"
            ? (PlaybackEnvironment.current.shouldPreferConservativePlayback ? 0.34 : 0.84)
            : (requestedTimeout > 0.14 ? 0.32 : 0.14)
        return min(requestedTimeout, maxWait)
    }
    private func scheduleMediaWarmup(_ source: PlayableMediaWarmupSource, bvid: String, key: String,
        delay: TimeInterval = 0) {
        trimExpiredMediaWarmups()
        guard mediaWarmupTasks[key] == nil, mediaWarmupCache[key] == nil,
            reserveMediaWarmupSlot(key: key, bvid: bvid, countsAgainstFullBudget: true)
        else { return }
        let priority: TaskPriority = delay <= 0 ? .userInitiated : .utility
        mediaWarmupTasks[key] = Task(priority: priority) {
            if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
            guard !Task.isCancelled else {
                self.finishMediaWarmup(key, didWarm: false)
                return
            }
            let didWarm = await Self.warmPlayableMedia(source, bvid: bvid)
            self.finishMediaWarmup(key, didWarm: didWarm)
        }
    }
    private func trimExpiredPlayURLs(allowStalePlayable: Bool = false) {
        let now = Date()
        let expiry = now.addingTimeInterval(-(allowStalePlayable ? stalePlayablePlayURLTTL : cachedPlayURLTTL))
        playURLCache = playURLCache.filter {
            $0.value.date >= expiry && PlayURLMediaExpiration.isReusable(expirationDate: $0.value.expiresAt, now: now)
        }
    }
    private func trimPlayURLCacheIfNeeded() {
        let now = Date()
        let expiry = now.addingTimeInterval(-cachedPlayURLTTL)
        Self.trimTimedMap(
            &playURLCache, maxCount: maxCachedPlayURLCount,
            keep: { $0.date >= expiry && PlayURLMediaExpiration.isReusable(expirationDate: $0.expiresAt, now: now) },
            date: \.date)
    }
    private func trimExpiredBVIDPlayInfo() {
        let now = Date()
        let expiry = now.addingTimeInterval(-cachedPlayURLTTL)
        bvidPlayInfoCache = bvidPlayInfoCache.filter {
            $0.value.date >= expiry && PlayURLMediaExpiration.isReusable(expirationDate: $0.value.expiresAt, now: now)
        }
    }
    #if DEBUG
        func relatedRowPlayURLPrefetchStateAtClick(bvid: String, cid: Int, page: Int?, preferredQuality: Int?,
            relatedTraceID: String? = nil, clickAt: CFTimeInterval? = nil, stateBeforePreload: String? = nil,
            relatedPreloadSource: String? = nil) async -> String {
            trimRelatedRowPlayURLPrefetchAttempts()
            let timestamp = clickAt ?? CACurrentMediaTime()
            let normalizedPage = normalizedPage(page)
            let codecPolicy = Self.playURLCodecCachePolicyToken(preferredQuality: preferredQuality)
            let candidateKeys = pendingCacheKeys(
                bvid: bvid, cid: cid, page: normalizedPage, preferredQuality: preferredQuality)
            let exactAttempts = relatedRowPlayURLPrefetchAttempts.values.filter { attempt in
                if let relatedTraceID { return attempt.id == relatedTraceID }
                return attempt.bvid == bvid && attempt.cid == cid && attempt.preferredQuality == preferredQuality
                    && attempt.codecPolicy == codecPolicy && candidateKeys.contains(attempt.cacheKey)
            }.sorted { $0.scheduledAt > $1.scheduledAt }
            if let attempt = exactAttempts.first {
                let identityMatches = attempt.bvid == bvid && attempt.cid == cid
                let qualityMatches = attempt.preferredQuality == preferredQuality
                let codecMatches = attempt.codecPolicy == codecPolicy
                let pendingKey = candidateKeys.first { tasks[$0] != nil }
                let cachedData = cachedPlayURL(
                    for: bvid, cid: cid, page: normalizedPage, preferredQuality: preferredQuality)
                let reason: String
                if !identityMatches {
                    reason = "prefetchMissDifferentIdentity"
                } else if !qualityMatches {
                    reason = "prefetchMissDifferentQuality"
                } else if !codecMatches {
                    reason = "prefetchMissDifferentCodec"
                } else if pendingKey != nil {
                    reason = "prefetchStillRunningAtClick"
                } else if cachedData != nil {
                    reason = attempt.state == "cacheAlreadyPresent" ? "cachePredatesRelatedPrefetch"
                        : (attempt.state == "joinedPending" ? "relatedPrefetchJoinedExistingRequest" : "none")
                } else if attempt.state == "failed" || attempt.state == "cancelled" {
                    reason = "prefetchDidNotProduceCache"
                } else if attempt.state == "completedUncached" {
                    reason = "playURLNotReusable"
                } else if let cacheExpiresAt = attempt.cacheExpiresAt, timestamp >= cacheExpiresAt {
                    reason = "prefetchExpired"
                } else if attempt.state == "completed" || attempt.state == "cacheAlreadyPresent" {
                    reason = "cacheMissingBeforeExpiry"
                } else { reason = "prefetchNotReady" }
                let eventState = reason == "cacheMissingBeforeExpiry" ? "evicted" : attempt.state
                let state = RelatedPrefetchDiagnostics.stateAtClick(
                    storedState: eventState, scheduledAt: attempt.scheduledAt, startedAt: attempt.startedAt,
                    completedAt: attempt.completedAt, clickAt: timestamp, cacheExpiresAt: attempt.cacheExpiresAt
                ).rawValue
                let lead = RelatedPrefetchDiagnostics.leadMilliseconds(startedAt: attempt.startedAt, clickAt: timestamp)
                let consume = RelatedPrefetchDiagnostics.consumeResult(
                    cacheSource: identityMatches && qualityMatches && codecMatches
                        ? (pendingKey != nil ? "pendingCache" : (cachedData != nil ? "completedCache" : nil)) : nil,
                    stateAtClick: RelatedPrefetchClickState(rawValue: state) ?? .unknown, missReason: reason
                ).rawValue
                await PlayerMetricsLog.recordRelatedCandidateClickResolution(
                    traceID: attempt.id, stateAtClick: state, consumeResult: consume,
                    leadBucket: RelatedPrefetchDiagnostics.leadBucket(for: lead), qualityMatch: qualityMatches,
                    codecPolicyMatch: codecMatches, preloadSource: attempt.preloadSource, at: timestamp)
                return relatedRowPrefetchClickSummary(
                    attempt: attempt, state: state, reason: reason, requestedQuality: preferredQuality,
                    requestedCodecPolicy: codecPolicy, leadMilliseconds: lead, consumeResult: consume)
            }
            if let relatedTraceID {
                let clickState: RelatedPrefetchClickState =
                    switch stateBeforePreload {
                    case "notScheduled", "visible", "selected": .notScheduled
                    default: stateBeforePreload.flatMap(RelatedPrefetchClickState.init(rawValue:)) ?? .unknown
                    }
                let missReason: String =
                    switch clickState {
                    case .notScheduled: "prefetchNotScheduled"
                    case .failed, .cancelled: "prefetchDidNotProduceCache"
                    case .completedUncached: "playURLNotReusable"
                    case .expired: "prefetchExpired"
                    case .evicted: "cacheMissingBeforeExpiry"
                    default: "prefetchNotReady"
                    }
                let consumeResult = RelatedPrefetchDiagnostics.consumeResult(
                    cacheSource: nil, stateAtClick: clickState, missReason: missReason).rawValue
                await PlayerMetricsLog.recordRelatedCandidateClickResolution(
                    traceID: relatedTraceID, stateAtClick: clickState.rawValue, consumeResult: consumeResult,
                    leadBucket: "unknown", qualityMatch: nil, codecPolicyMatch: nil,
                    preloadSource: relatedPreloadSource ?? "relatedRow", at: timestamp)
                return ["prefetchID=\(relatedTraceID)", "stateAtClick=\(clickState.rawValue)",
                    "missReason=\(missReason)", "prefetchSource=\(relatedPreloadSource ?? "relatedRow")",
                    "prefetchQ=0", "clickQ=\(preferredQuality ?? 0)", "prefetchCodec=unknown",
                    "clickCodec=\(codecPolicy)", "prefetchLeadTimeAtClickMs=-", "prefetchLeadTimeBucket=unknown",
                    "consumeResult=\(consumeResult)"].joined(separator: " ")
            }
            let candidates = relatedRowPlayURLPrefetchAttempts.values.filter { $0.bvid == bvid }.sorted {
                $0.scheduledAt > $1.scheduledAt
            }
            let sameCIDAndQuality = candidates.first { $0.cid == cid && $0.preferredQuality == preferredQuality }
            let sameCID = candidates.first { $0.cid == cid }
            let sameQuality = candidates.first { $0.preferredQuality == preferredQuality }
            let (mismatch, reason): (RelatedRowPlayURLPrefetchAttempt?, String) =
                if let sameCIDAndQuality, sameCIDAndQuality.codecPolicy != codecPolicy {
                    (sameCIDAndQuality, "prefetchMissDifferentCodec")
                } else if let sameCID, sameCID.preferredQuality != preferredQuality {
                    (sameCID, "prefetchMissDifferentQuality")
                } else if let sameQuality, sameQuality.cid != cid {
                    (sameQuality, "prefetchMissDifferentCID")
                } else { (nil, "prefetchNotStarted") }
            guard let mismatch else {
                return
                    "stateAtClick=notScheduled missReason=\(reason) clickQ=\(preferredQuality ?? 0) clickCodec=\(codecPolicy) consumeResult=missNoPrefetch"
            }
            return relatedRowPrefetchClickSummary(
                attempt: mismatch, state: "mismatch", reason: reason, requestedQuality: preferredQuality,
                requestedCodecPolicy: codecPolicy, leadMilliseconds: nil,
                consumeResult: RelatedPrefetchDiagnostics.consumeResult(
                    cacheSource: nil, stateAtClick: .notScheduled, missReason: reason
                ).rawValue)
        }
        private func relatedRowPrefetchClickSummary(attempt: RelatedRowPlayURLPrefetchAttempt, state: String,
            reason: String, requestedQuality: Int?, requestedCodecPolicy: String, leadMilliseconds: Double?,
            consumeResult: String) -> String {
            ["prefetchID=\(attempt.id)", "stateAtClick=\(state)", "missReason=\(reason)",
                "prefetchSource=\(attempt.preloadSource)", "prefetchQ=\(attempt.preferredQuality ?? 0)",
                "clickQ=\(requestedQuality ?? 0)", "prefetchCodec=\(attempt.codecPolicy)",
                "clickCodec=\(requestedCodecPolicy)",
                "prefetchLeadTimeAtClickMs=\(leadMilliseconds.map { String(Int($0.rounded())) } ?? "-")",
                "prefetchLeadTimeBucket=\(RelatedPrefetchDiagnostics.leadBucket(for: leadMilliseconds))",
                "qualityMatch=\(attempt.preferredQuality.map { $0 == requestedQuality ? "true" : "false" } ?? "unknown")",
                "codecMatch=\(attempt.codecPolicy == requestedCodecPolicy ? "true" : "false")",
                "consumeResult=\(consumeResult)"].joined(separator: " ")
        }
        private func beginRelatedRowPlayURLPrefetchAttempt(
            id: String, bvid: String, cid: Int, page: Int?, preferredQuality: Int?, preloadSource: String = "relatedRow"
        ) -> RelatedRowPlayURLPrefetchAttempt {
            trimRelatedRowPlayURLPrefetchAttempts()
            let codecPolicy = Self.playURLCodecCachePolicyToken(preferredQuality: preferredQuality)
            let expectedCacheKey = cacheKey(bvid: bvid, cid: cid, page: page, preferredQuality: preferredQuality)
            if let existing = relatedRowPlayURLPrefetchAttempts[id], existing.cacheKey == expectedCacheKey,
                existing.codecPolicy == codecPolicy {
                let cacheIsReusable =
                    cachedPlayURL(for: bvid, cid: cid, page: page, preferredQuality: preferredQuality) != nil
                    && !cachedPlayURLMissingPreferredQuality(
                        for: bvid, cid: cid, page: page, preferredQuality: preferredQuality)
                if tasks[expectedCacheKey] != nil || cacheIsReusable {
                    recordRelatedRowPrefetchEvent(
                        id: id, bvid: bvid, cid: cid, preferredQuality: preferredQuality, state: "observedExisting",
                        reason: "state=\(existing.state) originalSource=\(existing.preloadSource)",
                        preloadSource: preloadSource)
                    return existing
                }
            }
            let attempt = RelatedRowPlayURLPrefetchAttempt(
                id: id, bvid: bvid, cid: cid, preferredQuality: preferredQuality, codecPolicy: codecPolicy,
                cacheKey: expectedCacheKey, startedAt: nil, scheduledAt: CACurrentMediaTime(), completedAt: nil,
                preloadSource: preloadSource, state: "scheduled", cacheExpiresAt: nil)
            relatedRowPlayURLPrefetchAttempts[id] = attempt
            relatedRowPlayURLPrefetchAttemptOrder.removeAll { $0 == id }
            relatedRowPlayURLPrefetchAttemptOrder.append(id)
            recordRelatedRowPrefetchEvent(id: id, bvid: bvid, cid: cid, preferredQuality: preferredQuality,
                state: "scheduled", reason: "codecPolicy=\(attempt.codecPolicy)", preloadSource: attempt.preloadSource)
            return attempt
        }
        private func updateRelatedRowPlayURLPrefetchAttempt(
            id: String, state: String, cacheExpiresAt: Date?, details: String? = nil,
            traceFields: [String: String] = [:]) {
            guard var attempt = relatedRowPlayURLPrefetchAttempts[id] else { return }
            let stateTimestamp = CACurrentMediaTime()
            attempt.state = state
            if state == "running" || state == "joinedPending" {
                attempt.startedAt = attempt.startedAt ?? stateTimestamp
            }
            if ["cacheAlreadyPresent", "completed", "completedUncached", "failed", "cancelled"].contains(state) {
                attempt.completedAt = stateTimestamp
            }
            attempt.cacheExpiresAt = cacheExpiresAt.map { stateTimestamp + max($0.timeIntervalSinceNow, 0) }
            relatedRowPlayURLPrefetchAttempts[id] = attempt
            let elapsedMs = Int(max((CACurrentMediaTime() - attempt.scheduledAt) * 1000, 0).rounded())
            let eventDetails = [
                "elapsedMs=\(elapsedMs)",
                cacheExpiresAt.map { "cacheExpiresInMs=\(Int($0.timeIntervalSinceNow * 1000))" }, details,
            ].compactMap { $0 }.joined(separator: " ")
            recordRelatedRowPrefetchEvent(
                id: id, bvid: attempt.bvid, cid: attempt.cid, preferredQuality: attempt.preferredQuality, state: state,
                reason: eventDetails, preloadSource: attempt.preloadSource)
            let (traceEvent, traceState): (String?, String) =
                switch state {
                case "running", "joinedPending": ("prefetchStarted", "running")
                case "cacheAlreadyPresent", "completed", "completedUncached":
                    ("prefetchCompleted", state == "completedUncached" ? "completedUncached" : "completed")
                case "failed": ("prefetchFailed", "failed")
                case "cancelled": ("prefetchCancelled", "cancelled")
                default: (nil, state)
                }
            if let traceEvent {
                let fields = traceFields.merging(["preloadSource": attempt.preloadSource, "result": state]) { _, new in
                    new
                }
                Task { @MainActor in
                    PlayerMetricsLog.updateRelatedCandidateTrace(
                        traceID: id, event: traceEvent, state: traceState, fields: fields, at: stateTimestamp)
                }
            }
        }
        private func recordRelatedRowPrefetchEvent(id: String, bvid: String, cid: Int?, preferredQuality: Int?,
            state: String, reason: String? = nil, preloadSource: String = "relatedRow") {
            PlayerMetricsLog.diagnostic(
                [
                    "event=relatedPlayURLPrefetch", "traceID=\(id)", "metricsID=\(bvid)", "cid=\(cid ?? 0)",
                    "q=\(preferredQuality ?? 0)", "preloadSource=\(preloadSource)",
                    "monoMs=\(String(format: "%.3f", CACurrentMediaTime() * 1_000))", "state=\(state)",
                    reason.map { "detail=\($0)" },
                ].compactMap { $0 }.joined(separator: " "))
        }
        private func trimRelatedRowPlayURLPrefetchAttempts() {
            let expiry = CACurrentMediaTime() - 20 * 60
            relatedRowPlayURLPrefetchAttempts = relatedRowPlayURLPrefetchAttempts.filter {
                $0.value.scheduledAt >= expiry
            }
            relatedRowPlayURLPrefetchAttemptOrder.removeAll { relatedRowPlayURLPrefetchAttempts[$0] == nil }
            while relatedRowPlayURLPrefetchAttemptOrder.count > 64 {
                relatedRowPlayURLPrefetchAttempts[relatedRowPlayURLPrefetchAttemptOrder.removeFirst()] = nil
            }
        }
    #endif
    private func trimBVIDPlayInfoCacheIfNeeded() {
        let now = Date()
        let expiry = now.addingTimeInterval(-cachedPlayURLTTL)
        Self.trimTimedMap(
            &bvidPlayInfoCache, maxCount: maxCachedPlayURLCount,
            keep: { $0.date >= expiry && PlayURLMediaExpiration.isReusable(expirationDate: $0.expiresAt, now: now) },
            date: \.date)
    }
    private struct CachedPlayURL: Sendable {
        let data: PlayURLData
        let date, expiresAt: Date
    }
    #if DEBUG
        private struct RelatedRowPlayURLPrefetchAttempt: Sendable {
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
    private func storeBVIDPlayInfo(_ data: PlayURLData, for key: String) {
        let now = Date()
        let expiresAt = PlayURLMediaExpiration.expirationDate(for: data, storedAt: now, fallbackTTL: cachedPlayURLTTL)
        guard PlayURLMediaExpiration.isReusable(expirationDate: expiresAt, now: now) else { return }
        bvidPlayInfoCache[key] = CachedPlayURL(data: data, date: now, expiresAt: expiresAt)
    }
    private func trimExpiredDetails() {
        let expiry = Date().addingTimeInterval(-cachedDetailTTL)
        detailCache = detailCache.filter { $0.value.date >= expiry }
    }
    private func trimDetailCacheIfNeeded() {
        let expiry = Date().addingTimeInterval(-cachedDetailTTL)
        Self.trimTimedMap(&detailCache, maxCount: maxCachedDetailCount, keep: { $0.date >= expiry }, date: \.date)
    }
    private func finishRelated(_ bvid: String) { relatedTasks[bvid] = nil }
    private func rememberRelatedCandidates(_ videos: [VideoItem], excluding bvid: String) {
        var seen = Set<String>()
        recentRelatedCandidates = Array(
            (videos.filter { !$0.bvid.isEmpty && $0.bvid != bvid } + recentRelatedCandidates)
                .filter { seen.insert($0.bvid).inserted }.prefix(24))
    }
    private func trimExpiredRelated() {
        let expiry = Date().addingTimeInterval(-cachedRelatedTTL)
        relatedCache = relatedCache.filter { $0.value.date >= expiry }
        pruneRecentRelatedCandidates()
    }
    private func trimRelatedCacheIfNeeded() {
        let expiry = Date().addingTimeInterval(-cachedRelatedTTL)
        Self.trimTimedMap(&relatedCache, maxCount: maxCachedRelatedCount, keep: { $0.date >= expiry }, date: \.date)
        pruneRecentRelatedCandidates()
    }
    private func pruneRecentRelatedCandidates() {
        let cachedBVIDs = Set(relatedCache.values.flatMap { $0.videos.map(\.bvid) })
        recentRelatedCandidates = recentRelatedCandidates.filter { cachedBVIDs.contains($0.bvid) }
    }
    private func trimExpiredMediaWarmups() {
        let expiry = Date().addingTimeInterval(-mediaWarmupTTL)
        mediaWarmupCache = mediaWarmupCache.filter { $0.value >= expiry }
    }
    private func trimMediaWarmupCacheIfNeeded() {
        let expiry = Date().addingTimeInterval(-mediaWarmupTTL)
        Self.trimTimedMap(&mediaWarmupCache, maxCount: maxMediaWarmupCount, keep: { $0 >= expiry }, date: { $0 })
    }
    private nonisolated static func mediaWarmupBudget(environment: PlaybackEnvironment = .current) -> MediaWarmupBudget
    {
        if environment.isLowPowerModeEnabled { return MediaWarmupBudget(maximumFullWarmups: 1, allowsBackgroundFullWarmup: false, reason: "lowPower") }
        if environment.isThermallyElevated { return MediaWarmupBudget(maximumFullWarmups: 1, allowsBackgroundFullWarmup: false, reason: "thermal") }
        switch environment.networkClass {
        case .wifi: return MediaWarmupBudget(maximumFullWarmups: 3, allowsBackgroundFullWarmup: true, reason: "wifi")
        case .unknown: return MediaWarmupBudget(maximumFullWarmups: 1, allowsBackgroundFullWarmup: false, reason: "unknownNetwork")
        case .cellular, .constrained: return MediaWarmupBudget(maximumFullWarmups: 1, allowsBackgroundFullWarmup: false, reason: "constrainedNetwork")
        }
    }
    private struct MediaWarmupBudget: Sendable {
        let maximumFullWarmups: Int
        let allowsBackgroundFullWarmup: Bool
        let reason: String
    }
    private struct MediaWarmupRecord: Sendable {
        let bvid: String
        let countsAgainstFullBudget: Bool
        let startedAt: Date
    }
    private struct CachedVideoDetail: Sendable {
        let detail: VideoItem
        let date: Date
    }
    private struct CachedRelatedVideos {
        let videos: [VideoItem]
        let date: Date
    }
    private struct CachedCloudHistoryProgress {
        let data: VideoHistoryProgress
        let at: CFTimeInterval
    }
    private nonisolated static func warmAsset(url: URL) async -> Bool {
        let asset = AVURLAsset(url: url)
        let playable = (try? await asset.load(.isPlayable)) ?? false
        _ = try? await asset.load(.duration)
        return playable
    }
    private nonisolated static func prebuildPlayableManifest(
        _ data: PlayURLData, bvid: String, preferredQuality: Int?, targetPreferredQuality _: Int?,
        cdnPreference: PlaybackCDNPreference, buildsBridge: Bool, waitsForDemuxWarmup: Bool = true) async -> Bool {
        guard let startupVariant = VideoPlaybackStandbyPool.selectDefaultVariant(
                from: data, preferredQuality: preferredQuality, cdnPreference: cdnPreference),
            let source = PlayableMediaWarmupSource(variant: startupVariant)
        else { return false }
        return await prebuildPlayableManifest(
            source, bvid: bvid, durationHint: data.dash?.duration.map(TimeInterval.init), cdnPreference: cdnPreference,
            buildsBridge: buildsBridge, waitsForDemuxWarmup: waitsForDemuxWarmup)
    }
    private nonisolated static func bridgedTracks(_ source: PlayableMediaWarmupSource,
        cdnPreference: PlaybackCDNPreference) -> (video: HLSBridgeTrack, audio: HLSBridgeTrack)? {
        guard let vt = source.videoTrack, let at = source.audioTrack, let audioURL = source.audioURL else { return nil }
        return (
            HLSBridgeTrack(
                url: source.videoURL, fallbackURLs: vt.backupPlayURLs(cdnPreference: cdnPreference), stream: vt,
                mediaType: .video, dynamicRange: source.dynamicRange),
            HLSBridgeTrack(
                url: audioURL, fallbackURLs: at.fallbackPlayURLs(cdnPreference: cdnPreference, selectedURL: audioURL),
                stream: at, mediaType: .audio)
        )
    }
    private nonisolated static func prebuildPlayableManifest(
        _ source: PlayableMediaWarmupSource, bvid: String, durationHint: TimeInterval?,
        cdnPreference: PlaybackCDNPreference, buildsBridge: Bool, waitsForDemuxWarmup: Bool = true) async -> Bool {
        guard let pair = bridgedTracks(source, cdnPreference: cdnPreference) else { return false }
        let headers = Self.httpHeaders(referer: "https://www.bilibili.com/video/\(bvid)")
        return buildsBridge ? await LocalHLSBridge.prebuildBridge(
                videoTracks: [pair.video], audioTrack: pair.audio, durationHint: durationHint, headers: headers,
                metricsID: bvid, waitsForDemuxWarmup: waitsForDemuxWarmup)
            : await LocalHLSBridge.prebuildRoutePlan(videoTracks: [pair.video], audioTrack: pair.audio,
                durationHint: durationHint, headers: headers, metricsID: bvid)
    }
    private nonisolated static func warmStartupPackets(
        _ source: PlayableMediaWarmupSource, bvid: String, cdnPreference: PlaybackCDNPreference
    ) async -> HLSStartupPacketWarmupResult {
        guard let pair = bridgedTracks(source, cdnPreference: cdnPreference) else {
            return HLSStartupPacketWarmupResult(videoReady: false, audioReady: false)
        }
        return await LocalHLSBridge.warmStartupPackets(videoTrack: pair.video, audioTrack: pair.audio,
            headers: Self.httpHeaders(referer: "https://www.bilibili.com/video/\(bvid)"))
    }
    private nonisolated static func warmStartupPackets(
        _ data: PlayURLData, bvid: String, preferredQuality: Int?, cdnPreference: PlaybackCDNPreference
    ) async -> HLSStartupPacketWarmupResult {
        let source = VideoPlaybackStandbyPool.selectDefaultVariant(
            from: data, preferredQuality: preferredQuality, cdnPreference: cdnPreference)
            .flatMap(PlayableMediaWarmupSource.init(variant:))
        guard let source else { return HLSStartupPacketWarmupResult(videoReady: false, audioReady: false) }
        return await warmStartupPackets(source, bvid: bvid, cdnPreference: cdnPreference)
    }
    private nonisolated static func warmPlayableMedia(
        _ source: PlayableMediaWarmupSource, bvid: String, around playbackTime: TimeInterval? = nil,
        cdnPreference: PlaybackCDNPreference = .automatic) async -> Bool {
        if let videoTrack = source.videoTrack {
            let audioTrack = source.audioTrack.flatMap { track in
                source.audioURL.map {
                    HLSBridgeTrack(url: $0, fallbackURLs: track.backupPlayURLs(cdnPreference: cdnPreference),
                        stream: track, mediaType: .audio)
                }
            }
            return await LocalHLSBridge.warmup(
                videoTrack: HLSBridgeTrack(
                    url: source.videoURL, fallbackURLs: videoTrack.backupPlayURLs(cdnPreference: cdnPreference),
                    stream: videoTrack, mediaType: .video, dynamicRange: source.dynamicRange),
                audioTrack: audioTrack, headers: Self.httpHeaders(referer: "https://www.bilibili.com/video/\(bvid)"),
                around: playbackTime)
        }
        async let videoAssetWarmup = warmAsset(url: source.videoURL)
        if let audioURL = source.audioURL {
            async let audioAssetWarmup = warmAsset(url: audioURL)
            let results = await (videoAssetWarmup, audioAssetWarmup)
            return results.0 || results.1
        }
        return await videoAssetWarmup
    }
    private nonisolated static func preferredPlayableVariant(in variants: [PlayVariant], preferredQuality: Int?)
        -> PlayVariant? {
        let playable = sortedPlayableVariants(variants)
        guard let preferredQuality else { return playable.first }
        if let exact = playable.first(where: { $0.satisfiesPreferredQuality(preferredQuality) }) { return exact }
        guard let idx = LibraryStore.supportedVideoQualities.firstIndex(of: preferredQuality) else { return nil }
        for quality in LibraryStore.supportedVideoQualities.dropFirst(idx + 1) {
            if let variant = playable.first(where: { $0.quality == quality }) { return variant }
        }
        return nil
    }
    private nonisolated static func sortedPlayableVariants(_ variants: [PlayVariant]) -> [PlayVariant] {
        variants.filter(\.isPlayable).sorted { lhs, rhs in
            if lhs.isProgressiveFastStart != rhs.isProgressiveFastStart {
                return !lhs.isProgressiveFastStart && rhs.isProgressiveFastStart
            }
            if lhs.quality != rhs.quality { return lhs.quality > rhs.quality }
            let (lhsFPS, rhsFPS) = (playbackFrameRate(lhs), playbackFrameRate(rhs))
            return lhsFPS != rhsFPS ? lhsFPS > rhsFPS : (lhs.bandwidth ?? 0) > (rhs.bandwidth ?? 0)
        }
    }
    private nonisolated static func videoCodecFamily(_ variant: PlayVariant) -> String? {
        switch variant.videoStream?.codecid {
        case 7: return "avc"
        case 12: return "hevc"
        case 13: return "av1"
        default: break
        }
        let codec = (variant.videoStream?.codecs ?? variant.codec ?? "").lowercased()
        if codec.contains("avc1") || codec.contains("avc3") { return "avc" }
        if codec.contains("hvc1") || codec.contains("hev1") || codec.contains("dvh1") || codec.contains("dvhe") {
            return "hevc"
        }
        return codec.contains("av01") ? "av1" : nil
    }
    private nonisolated static func playbackFrameRate(_ variant: PlayVariant) -> Double {
        if let fps = DASHStream.numericFrameRate(from: variant.frameRate) { return fps }
        if [116, 74].contains(variant.quality) || variant.title.contains("高帧") || variant.title.contains("60")
            || variant.badge?.contains("高帧") == true || variant.badge?.contains("60") == true
        { return 60 }
        return 0
    }
    private nonisolated static func qualitySummary(_ variants: [PlayVariant]) -> String {
        let summary = variants.filter(\.isPlayable).map { "\($0.quality)\($0.isProgressiveFastStart ? "p" : "d")" }
            .joined(separator: ",")
        return summary.isEmpty ? "-" : summary
    }
    private nonisolated static func httpHeaders(referer: String) -> [String: String] {
        ["User-Agent": BiliURLSessionFactory.mobileUserAgent, "Referer": referer, "Origin": "https://www.bilibili.com",
            "Accept": "*/*", "Accept-Language": "zh-CN,zh;q=0.9"]
    }
}

private struct PlayableMediaWarmupSource: Sendable {
    let videoURL: URL
    let audioURL: URL?
    let videoTrack, audioTrack: DASHStream?
    let dynamicRange: BiliVideoDynamicRange
    nonisolated var identity: String {
        [videoURL.absoluteString, audioURL?.absoluteString ?? "", "\(videoTrack?.id ?? 0)",
            "\(videoTrack?.bandwidth ?? 0)", videoTrack?.codecs ?? "", "\(audioTrack?.bandwidth ?? 0)",
            dynamicRange.rawValue].joined(separator: "|")
    }
    nonisolated init?(variant: PlayVariant) {
        guard let videoURL = variant.videoURL else { return nil }
        self.videoURL = videoURL
        self.audioURL = variant.audioURL
        self.videoTrack = variant.videoStream
        self.audioTrack = variant.audioStream
        self.dynamicRange = variant.dynamicRange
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
