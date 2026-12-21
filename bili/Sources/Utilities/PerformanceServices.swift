import AVFoundation
import Combine
import CryptoKit
import ImageIO
import OSLog
import SwiftUI
import UIKit
import os

enum VideoPreloadMediaWarmupMode: Sendable {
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
        let variants = data.playVariants(cdnPreference: cdnPreference)
        guard let startupVariant = preferredPlayableVariant(in: variants, preferredQuality: preferredQuality),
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
        let source: PlayableMediaWarmupSource? = await MainActor.run {
            preferredPlayableVariant(in: data.playVariants(cdnPreference: cdnPreference),
                preferredQuality: preferredQuality).flatMap(PlayableMediaWarmupSource.init(variant:))
        }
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

nonisolated enum VideoRangeFetchLeaseError: Error, Equatable, Sendable { case invalidSlice(offset: Int, length: Int?) }

nonisolated private final class VideoRangeFetchWaiter: @unchecked Sendable {
    enum State { case prepared, waiting, cancelled, finished }
    let id = UUID()
    let leaseID: UUID
    let offset: Int
    let length: Int?
    var state: State = .prepared
    var continuation: CheckedContinuation<Data, Error>?
    var resolvedResult: Result<Data, Error>?
    init(leaseID: UUID, offset: Int, length: Int?) {
        self.leaseID = leaseID
        self.offset = offset
        self.length = length
    }
}

nonisolated final class VideoRangeSharedFetch: @unchecked Sendable {
    private typealias Completion = @Sendable (Result<Data, Error>) async -> Void
    private let lock = NSLock()
    private let hasExternalOwner: Bool
    private var registeredLeases = Set<UUID>()
    private var waiters: [UUID: VideoRangeFetchWaiter] = [:]
    private var publishedResult: Result<Data, Error>?
    private var isFinishing = false, startWasCalled = false, cancellationRequested = false
    private var producerTask: Task<Void, Never>?
    private var completionHandler: Completion?
    init(hasExternalOwner: Bool = false) { self.hasExternalOwner = hasExternalOwner }
    var isJoinable: Bool {
        lock.withLock {
            publishedResult == nil && !cancellationRequested && (hasExternalOwner || !registeredLeases.isEmpty)
        }
    }
    func makeLease(offset: Int = 0, length: Int? = nil) -> VideoRangeFetchLease {
        let leaseID = UUID()
        lock.withLock { if publishedResult == nil, !cancellationRequested { registeredLeases.insert(leaseID) } }
        return VideoRangeFetchLease(fetch: self, leaseID: leaseID, offset: offset, length: length)
    }
    func joinLease(offset: Int = 0, length: Int? = nil) -> VideoRangeFetchLease? {
        let leaseID = UUID()
        let joined = lock.withLock { () -> Bool in
            guard publishedResult == nil, !cancellationRequested, hasExternalOwner || !registeredLeases.isEmpty else {
                return false
            }
            registeredLeases.insert(leaseID)
            return true
        }
        return joined ? VideoRangeFetchLease(fetch: self, leaseID: leaseID, offset: offset, length: length) : nil
    }
    func start(loader: @escaping @Sendable () async throws -> Data,
        onComplete: @escaping @Sendable (Result<Data, Error>) async -> Void) {
        enum StartAction {
            case alreadyStarted
            case scheduleCallback(Completion, Result<Data, Error>)
            case cancelImmediately
            case runLoader
        }
        let action: StartAction = lock.withLock {
            guard !startWasCalled else { return .alreadyStarted }
            startWasCalled = true
            completionHandler = onComplete
            if let publishedResult, let callback = completionHandler {
                completionHandler = nil
                return .scheduleCallback(callback, publishedResult)
            }
            if !cancellationRequested {
                if hasExternalOwner || !registeredLeases.isEmpty { return .runLoader }
                cancellationRequested = true
            }
            return .cancelImmediately
        }
        switch action {
        case .alreadyStarted: return
        case .scheduleCallback(let cb, let res):
            scheduleCompletionCallback(cb, result: res)
            return
        case .cancelImmediately:
            beginCompletion(.failure(CancellationError()))
            return
        case .runLoader: break
        }
        let task = Task.detached(priority: .userInitiated) { [weak self, loader] in
            guard let self, self.shouldRunProducer() else { return }
            let result: Result<Data, Error>
            do { result = .success(try await loader()) } catch { result = .failure(error) }
            self.beginCompletion(result)
        }
        let attached = lock.withLock { () -> Bool in
            if publishedResult == nil, !isFinishing, !cancellationRequested,
                hasExternalOwner || !registeredLeases.isEmpty {
                producerTask = task
                return true
            }
            if publishedResult == nil, !isFinishing { cancellationRequested = true }
            return false
        }
        guard !attached else { return }
        task.cancel()
        beginCompletion(.failure(CancellationError()))
    }
    func complete(_ result: Result<Data, Error>) { beginCompletion(result) }
    func cancel() {
        let task: (Bool, Task<Void, Never>?) = lock.withLock {
            guard publishedResult == nil, !isFinishing else { return (false, nil) }
            cancellationRequested = true
            return (true, producerTask)
        }
        guard task.0 else { return }
        task.1?.cancel()
        beginCompletion(.failure(CancellationError()))
    }
    private func shouldRunProducer() -> Bool {
        lock.withLock {
            publishedResult == nil && !isFinishing && !cancellationRequested
                && (hasExternalOwner || !registeredLeases.isEmpty)
        }
    }
    private func beginCompletion(_ proposedResult: Result<Data, Error>) {
        let outcome: (Bool, Result<Data, Error>, Completion?) = lock.withLock {
            guard publishedResult == nil, !isFinishing else { return (false, proposedResult, nil) }
            let finalResult = cancellationRequested ? .failure(CancellationError()) : proposedResult
            isFinishing = true
            producerTask = nil
            let callback = completionHandler
            completionHandler = nil
            return (true, finalResult, callback)
        }
        guard outcome.0 else { return }
        if let callback = outcome.2 {
            scheduleCompletionCallback(callback, result: outcome.1)
        } else { publish(outcome.1) }
    }
    private func scheduleCompletionCallback(_ callback: @escaping Completion, result: Result<Data, Error>) {
        Task.detached(priority: nil) { [weak self] in
            await callback(result)
            self?.publish(result)
        }
    }
    private func publish(_ result: Result<Data, Error>) {
        let continuations: [(CheckedContinuation<Data, Error>, Result<Data, Error>)] = lock.withLock {
            guard publishedResult == nil else { return [] }
            publishedResult = result
            isFinishing = false
            producerTask = nil
            completionHandler = nil
            registeredLeases.removeAll(keepingCapacity: false)
            var list: [(CheckedContinuation<Data, Error>, Result<Data, Error>)] = []
            for waiter in waiters.values {
                let waiterResult = slicedResult(result, offset: waiter.offset, length: waiter.length)
                switch waiter.state {
                case .prepared:
                    waiter.state = .finished
                    waiter.resolvedResult = waiterResult
                case .waiting:
                    waiter.state = .finished
                    if let cont = waiter.continuation { list.append((cont, waiterResult)) }
                    waiter.continuation = nil
                case .cancelled, .finished: break
                }
            }
            waiters.removeAll(keepingCapacity: false)
            return list
        }
        for (continuation, waiterResult) in continuations { continuation.resume(with: waiterResult) }
    }
    fileprivate func prepare(_ waiter: VideoRangeFetchWaiter) -> Bool {
        let taskWasCancelled = Task.isCancelled
        let shouldCancelProducer = lock.withLock { () -> Bool in
            if taskWasCancelled {
                waiter.state = .cancelled
                return removeLeaseIfUnusedLocked(waiter.leaseID)
            }
            if publishedResult == nil, !cancellationRequested { registeredLeases.insert(waiter.leaseID) }
            waiters[waiter.id] = waiter
            return false
        }
        if shouldCancelProducer { cancel() }
        return taskWasCancelled
    }
    fileprivate func awaitValue(_ waiter: VideoRangeFetchWaiter) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            let outcome: (Result<Data, Error>?, Bool) = lock.withLock {
                switch waiter.state {
                case .cancelled: return (.failure(CancellationError()), false)
                case .finished: return (waiter.resolvedResult ?? .failure(CancellationError()), false)
                case .prepared, .waiting:
                    if Task.isCancelled {
                        waiter.state = .cancelled
                        waiter.continuation = nil
                        waiters.removeValue(forKey: waiter.id)
                        return (.failure(CancellationError()), removeLeaseIfUnusedLocked(waiter.leaseID))
                    } else if let publishedResult {
                        waiter.state = .finished
                        waiters.removeValue(forKey: waiter.id)
                        return (slicedResult(publishedResult, offset: waiter.offset, length: waiter.length), false)
                    } else {
                        waiter.state = .waiting
                        waiter.continuation = continuation
                        return (nil, false)
                    }
                }
            }
            guard let immediateResult = outcome.0 else { return }
            if outcome.1 { cancel() }
            continuation.resume(with: immediateResult)
        }
    }
    fileprivate func cancel(_ waiter: VideoRangeFetchWaiter) {
        let (continuation, shouldCancelProducer) = lock.withLock {
            () -> (CheckedContinuation<Data, Error>?, Bool) in
            guard waiter.state == .prepared || waiter.state == .waiting else { return (nil, false) }
            waiter.state = .cancelled
            let cont = waiter.continuation
            waiter.continuation = nil
            waiters.removeValue(forKey: waiter.id)
            return (cont, removeLeaseIfUnusedLocked(waiter.leaseID))
        }
        continuation?.resume(throwing: CancellationError())
        if shouldCancelProducer { cancel() }
    }
    fileprivate func releaseLease(_ leaseID: UUID) {
        let shouldCancel = lock.withLock {
            hasWaitingWaiterLocked(for: leaseID) ? false : removeLeaseIfUnusedLocked(leaseID)
        }
        if shouldCancel { cancel() }
    }
    private func hasWaitingWaiterLocked(for leaseID: UUID) -> Bool {
        waiters.values.contains { $0.leaseID == leaseID && ($0.state == .prepared || $0.state == .waiting) }
    }
    private func removeLeaseIfUnusedLocked(_ leaseID: UUID) -> Bool {
        guard !hasWaitingWaiterLocked(for: leaseID), registeredLeases.remove(leaseID) != nil else { return false }
        let shouldCancel = publishedResult == nil && !isFinishing && !hasExternalOwner && registeredLeases.isEmpty
        if shouldCancel { cancellationRequested = true }
        return shouldCancel
    }
    private func slicedResult(_ result: Result<Data, Error>, offset: Int, length: Int?) -> Result<Data, Error> {
        result.flatMap { data in
            guard offset >= 0, offset <= data.count, length.map({ $0 >= 0 }) ?? true else {
                return .failure(VideoRangeFetchLeaseError.invalidSlice(offset: offset, length: length))
            }
            let available = data.count - offset
            let sliceLength = length ?? available
            guard sliceLength <= available else {
                return .failure(VideoRangeFetchLeaseError.invalidSlice(offset: offset, length: length))
            }
            return (offset == 0 && sliceLength == data.count)
                ? .success(data) : .success(data.subdata(in: offset..<(offset + sliceLength)))
        }
    }
}

nonisolated final class VideoRangeFetchLease: @unchecked Sendable {
    private let fetch: VideoRangeSharedFetch
    private let leaseID: UUID
    private let offset: Int
    private let length: Int?
    fileprivate init(fetch: VideoRangeSharedFetch, leaseID: UUID, offset: Int, length: Int?) {
        self.fetch = fetch
        self.leaseID = leaseID
        self.offset = offset
        self.length = length
    }
    deinit { fetch.releaseLease(leaseID) }
    var value: Data {
        get async throws {
            let waiter = VideoRangeFetchWaiter(leaseID: leaseID, offset: offset, length: length)
            if fetch.prepare(waiter) { throw CancellationError() }
            return try await withTaskCancellationHandler(
                operation: { try await fetch.awaitValue(waiter) }, onCancel: { fetch.cancel(waiter) })
        }
    }
}

nonisolated struct VideoRangeCacheStatistics: Sendable {
    let entryCount, estimatedBytes, byteCapacity: Int
}

actor VideoRangeCache {
    static let shared = VideoRangeCache()
    private struct CachedRangeEntry: Sendable {
        let range: HTTPByteRange
        let fileURL: URL
    }
    private struct HotMemoryEntry: Sendable {
        let range: HTTPByteRange
        let mediaHash: String
        let data: Data
        var lastAccess: TimeInterval
    }
    private struct DiskFileMeta: Sendable {
        let url: URL
        var bytes: Int64
        var lastAccess: TimeInterval
    }
    private struct PendingRangeEntry: Sendable {
        let range: HTTPByteRange
        let fetch: VideoRangeSharedFetch
    }
    private let maxCacheBytes: Int64 = 512 * 1024 * 1024
    private let maxHotMemoryBytes: Int = 48 * 1024 * 1024
    private let maxHotMemoryEntries: Int = 256
    private let maxSingleHotMemoryEntryBytes: Int = 8 * 1024 * 1024
    private let fileManager = FileManager.default
    private let rootURL: URL
    private let diskIOQueue = DispatchQueue(label: "cc.bili.video-range-disk-io", qos: .utility)
    private let diskIndexLock = OSAllocatedUnfairLock(initialState: (isIndexed: false, files: [String: DiskFileMeta](), totalBytes: Int64(0)))
    private var hotMemoryEntries: [String: HotMemoryEntry] = [:]
    private var hotMemoryKeysByMediaHash: [String: Set<String>] = [:]
    private var hotMemoryBytes = 0
    private var hotMemoryHits = 0
    private var pendingFetches: [String: VideoRangeSharedFetch] = [:]
    #if DEBUG
        private var recoveryTaskOwners: [String: RecoveryRangeTaskOwner] = [:]
    #endif
    private var cachedRangesByURLHash: [String: [CachedRangeEntry]] = [:]
    private var pendingRangesByURLHash: [String: [PendingRangeEntry]] = [:]
    private var storeCountSinceTrim = 0
    private var trimTask: Task<Void, Never>?
    init(rootURL: URL? = nil) {
        self.rootURL = rootURL ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("VideoRangeCache", isDirectory: true)
        let targetRoot = self.rootURL
        let lock = self.diskIndexLock
        diskIOQueue.async {
            Self.buildInitialDiskIndex(at: targetRoot, into: lock)
        }
    }
    nonisolated static func canonicalMediaIdentity(for url: URL) -> String {
        guard let host = url.host?.lowercased(),
            host.contains(".bilivideo.") || host.contains(".acgvideo.") || host.contains(".akamaized.")
        else { return url.absoluteString }
        let path = url.path
        let lowerPath = path.lowercased()
        let isStableMediaPath =
            path.count > 16
            && (lowerPath.contains("/upgcxcode/") || lowerPath.contains("/v1/resource/")
                || lowerPath.hasSuffix(".m4s") || lowerPath.hasSuffix(".mp4") || lowerPath.hasSuffix(".flv"))
        return isStableMediaPath ? "bili-media:\(path)" : url.absoluteString
    }
    func data(url: URL, range: HTTPByteRange) -> Data? {
        let storageKey = mediaCacheKey(url: url, range: range)
        let now = CFAbsoluteTimeGetCurrent()
        if var hot = hotMemoryEntries[storageKey] {
            hot.lastAccess = now
            hotMemoryEntries[storageKey] = hot
            hotMemoryHits += 1
            return hot.data
        }
        if let hotSubrange = containingHotMemoryData(url: url, range: range, now: now) {
            hotMemoryHits += 1
            return hotSubrange
        }
        let fileURL = cacheFileURL(forStorageKey: storageKey)
        let fileName = fileURL.lastPathComponent
        let diskCheck: (indexed: Bool, found: Bool) = diskIndexLock.withLock { state in
            if state.files[fileName] != nil {
                state.files[fileName]?.lastAccess = now
                return (state.isIndexed, true)
            }
            return (state.isIndexed, false)
        }
        if diskCheck.found || (!diskCheck.indexed && fileManager.fileExists(atPath: fileURL.path)) {
            if let mapped = try? Data(contentsOf: fileURL, options: .mappedIfSafe), !mapped.isEmpty {
                storeInHotMemory(mapped, storageKey: storageKey, mediaHash: mediaHash(for: url), range: range, now: now)
                return mapped
            }
        }
        return containingCachedData(url: url, range: range, now: now)
    }
    func cachedOrFetch(url: URL, range: HTTPByteRange, loader: @escaping @Sendable () async throws -> Data) async throws
        -> Data { try await cachedOrFetchWithSource(url: url, range: range, loader: loader).data }
    func cachedOrFetchWithSource(url: URL, range: HTTPByteRange, loader: @escaping @Sendable () async throws -> Data)
        async throws -> (data: Data, source: VideoRangeCacheFetchSource) {
        #if DEBUG
            let recoveryContext = RecoveryRangeTaskContext.current
        #endif
        if let cached = data(url: url, range: range) {
            #if DEBUG
                recoveryContext?.record("rangeTaskCacheHit", url: url, range: range)
            #endif
            return (cached, .cache)
        }
        try Task.checkCancellation()
        let key = pendingKey(url: url, range: range)
        if let pendingFetch = pendingFetches[key], let lease = pendingFetch.joinLease() {
            #if DEBUG
                recoveryContext?.record("rangeTaskJoined", owner: recoveryTaskOwners[key], url: url, range: range,
                    fields: ["joinKind": "exact"])
            #endif
            return (try await lease.value, .pending)
        }
        if let pendingLease = containingPendingFetch(url: url, range: range) {
            return (try await pendingLease.value, .pending)
        }
        let pendingFetch = VideoRangeSharedFetch()
        let lease = pendingFetch.makeLease()
        #if DEBUG
            let recoveryOwner = RecoveryRangeTaskOwner(context: recoveryContext)
            recoveryTaskOwners[key] = recoveryOwner
            recoveryContext?.record("rangeTaskCreated", owner: recoveryOwner, url: url, range: range)
        #endif
        pendingFetches[key] = pendingFetch
        indexPendingRange(url: url, range: range, fetch: pendingFetch)
        #if DEBUG
            let completionContext = recoveryContext
        #endif
        pendingFetch.start(loader: loader) { result in
            #if DEBUG
                await RecoveryRangeTaskContext.$current.withValue(completionContext) {
                    await self.finishBufferedFetch(pendingFetch, url: url, range: range, result: result)
                }
            #else
                await self.finishBufferedFetch(pendingFetch, url: url, range: range, result: result)
            #endif
        }
        return (try await lease.value, .remote)
    }
    private func finishBufferedFetch(_ fetch: VideoRangeSharedFetch, url: URL, range: HTTPByteRange,
        result: Result<Data, Error>) {
        let key = pendingKey(url: url, range: range)
        guard pendingFetches[key] === fetch else { return }
        #if DEBUG
            let owner = recoveryTaskOwners.removeValue(forKey: key)
            switch result {
            case .success(let data):
                RecoveryRangeTaskContext.current?.record(
                    "rangeTaskCompleted", owner: owner, url: url, range: range, fields: ["bytes": String(data.count)])
            case .failure(let error):
                RecoveryRangeTaskContext.current?.record(
                    RecoveryTraceDiagnostics.rangeFailureEvent(error) == "rangeCancelled"
                        ? "rangeTaskCancelled" : "rangeTaskFailed", owner: owner, url: url, range: range)
            }
        #endif
        pendingFetches[key] = nil
        removePendingRange(url: url, range: range)
        if case .success(let data) = result { store(data, url: url, range: range) }
    }
    func reserveExternalFetch(url: URL, range: HTTPByteRange, maxCacheBytes: Int64)
        -> VideoRangeExternalFetchReservation {
        #if DEBUG
            let recoveryContext = RecoveryRangeTaskContext.current
        #endif
        if let cached = data(url: url, range: range) {
            #if DEBUG
                recoveryContext?.record("rangeTaskCacheHit", url: url, range: range)
            #endif
            return .cached(cached)
        }
        let key = pendingKey(url: url, range: range)
        if let pendingFetch = pendingFetches[key], let lease = pendingFetch.joinLease() {
            #if DEBUG
                recoveryContext?.record("rangeTaskJoined", owner: recoveryTaskOwners[key], url: url, range: range,
                    fields: ["joinKind": "exact"])
            #endif
            return .pending(lease)
        }
        if let pendingFetch = containingPendingFetch(url: url, range: range) { return .pending(pendingFetch) }
        guard range.length <= maxCacheBytes else {
            #if DEBUG
                recoveryContext?.record(
                    "rangeTaskUnreserved", url: url, range: range, fields: ["reason": "rangeExceedsReservationLimit"])
            #endif
            return .unreserved
        }
        let pendingFetch = VideoRangeSharedFetch(hasExternalOwner: true)
        #if DEBUG
            let recoveryOwner = RecoveryRangeTaskOwner(context: recoveryContext)
            recoveryTaskOwners[key] = recoveryOwner
            recoveryContext?.record("rangeTaskCreated", owner: recoveryOwner, url: url, range: range)
        #endif
        pendingFetches[key] = pendingFetch
        indexPendingRange(url: url, range: range, fetch: pendingFetch)
        return .reserved(VideoRangeExternalFetchToken(key: key, url: url, range: range, completion: pendingFetch))
    }
    func finishExternalFetch(_ token: VideoRangeExternalFetchToken, data: Data) {
        completeExternalFetch(token, result: .success(data), debugEvent: "rangeTaskCompleted")
    }
    func failExternalFetch(_ token: VideoRangeExternalFetchToken, error: Error) {
        completeExternalFetch(token, result: .failure(error), debugEvent: "rangeTaskFailed")
    }
    private func completeExternalFetch(_ token: VideoRangeExternalFetchToken, result: Result<Data, Error>,
        debugEvent: String) {
        guard pendingFetches[token.key] === token.completion else { return }
        #if DEBUG
            RecoveryRangeTaskContext.current?.record(debugEvent,
                owner: recoveryTaskOwners.removeValue(forKey: token.key), url: token.url, range: token.range)
        #endif
        pendingFetches[token.key] = nil
        removePendingRange(url: token.url, range: token.range)
        token.completion.complete(result)
        if case .success(let data) = result { store(data, url: token.url, range: token.range) }
    }
    func store(_ data: Data, url: URL, range: HTTPByteRange) {
        guard !data.isEmpty else { return }
        let now = CFAbsoluteTimeGetCurrent()
        let mHash = mediaHash(for: url)
        let storageKey = "\(mHash)-\(range.start)-\(range.endInclusive)"
        let fileURL = cacheFileURL(forStorageKey: storageKey)
        storeInHotMemory(data, storageKey: storageKey, mediaHash: mHash, range: range, now: now)
        indexCachedRange(mediaHash: mHash, range: range, fileURL: fileURL)
        let rootURL = rootURL
        let lock = diskIndexLock
        let fileName = fileURL.lastPathComponent
        let byteCount = Int64(data.count)
        diskIOQueue.async {
            do {
                try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
                try data.write(to: fileURL, options: .atomic)
                lock.withLock { state in
                    if let prev = state.files[fileName] { state.totalBytes = max(0, state.totalBytes - prev.bytes) }
                    state.files[fileName] = DiskFileMeta(url: fileURL, bytes: byteCount, lastAccess: now)
                    state.totalBytes += byteCount
                }
            } catch {}
        }
        scheduleTrimIfNeeded()
        ResourceCacheAutoTrim.schedule()
    }
    func clearHotMemoryCache() {
        hotMemoryEntries.removeAll(keepingCapacity: false)
        hotMemoryKeysByMediaHash.removeAll(keepingCapacity: false)
        hotMemoryBytes = 0
    }
    func hotMemoryStatistics() -> (entryCount: Int, bytes: Int, hits: Int) {
        (hotMemoryEntries.count, hotMemoryBytes, hotMemoryHits)
    }
    func waitForPendingDiskWrites() async {
        await withCheckedContinuation { continuation in diskIOQueue.async { continuation.resume() } }
    }
    func statistics() -> VideoRangeCacheStatistics {
        let snapshot = diskIndexLock.withLock { ($0.files.count, $0.totalBytes, $0.isIndexed) }
        if snapshot.2 {
            return VideoRangeCacheStatistics(
                entryCount: max(snapshot.0, hotMemoryEntries.count),
                estimatedBytes: Int(min(Int64(Int.max), snapshot.1)),
                byteCapacity: Int(min(Int64(Int.max), maxCacheBytes)))
        }
        let entries = cacheEntries()
        let totalSize = entries.reduce(Int64(0)) { $0 + $1.size }
        return VideoRangeCacheStatistics(entryCount: max(entries.count, hotMemoryEntries.count),
            estimatedBytes: Int(min(Int64(Int.max), totalSize)), byteCapacity: Int(min(Int64(Int.max), maxCacheBytes)))
    }
    func clear() {
        trimTask?.cancel()
        trimTask = nil
        clearHotMemoryCache()
        cachedRangesByURLHash.removeAll(keepingCapacity: true)
        storeCountSinceTrim = 0
        let rootURL = rootURL
        let lock = diskIndexLock
        diskIOQueue.sync {
            try? FileManager.default.removeItem(at: rootURL)
            lock.withLock { state in
                state.files.removeAll()
                state.totalBytes = 0
                state.isIndexed = true
            }
        }
    }
    func invalidate(urls: Set<String>) {
        guard !urls.isEmpty else { return }
        trimTask?.cancel()
        trimTask = nil
        var mediaHashesToPurge = Set<String>()
        for urlString in urls {
            guard let url = URL(string: urlString) else { continue }
            let rawHash = Self.stableCacheHash(url.absoluteString)
            for pendingEntry in pendingRangesByURLHash.removeValue(forKey: rawHash) ?? [] {
                let key = pendingKey(url: url, range: pendingEntry.range)
                #if DEBUG
                    recoveryTaskOwners[key] = nil
                #endif
                pendingFetches[key]?.cancel()
                pendingFetches[key] = nil
            }
            let mHash = mediaHash(for: url)
            mediaHashesToPurge.insert(mHash)
            mediaHashesToPurge.insert(rawHash)
            for hash in [mHash, rawHash] {
                if let hotKeys = hotMemoryKeysByMediaHash.removeValue(forKey: hash) {
                    for hotKey in hotKeys {
                        if let removed = hotMemoryEntries.removeValue(forKey: hotKey) {
                            hotMemoryBytes = max(0, hotMemoryBytes - removed.data.count)
                        }
                    }
                }
                cachedRangesByURLHash.removeValue(forKey: hash)
            }
        }
        let rootURL = rootURL
        let lock = diskIndexLock
        let prefixes = mediaHashesToPurge.map { "\($0)-" }
        diskIOQueue.sync {
            let matchingKeys: [DiskFileMeta] = lock.withLock { state in
                let names = state.files.keys.filter { name in prefixes.contains { name.hasPrefix($0) } }
                var metas: [DiskFileMeta] = []
                for name in names {
                    if let meta = state.files.removeValue(forKey: name) {
                        state.totalBytes = max(0, state.totalBytes - meta.bytes)
                        metas.append(meta)
                    }
                }
                return metas
            }
            for meta in matchingKeys { try? FileManager.default.removeItem(at: meta.url) }
            if matchingKeys.isEmpty,
                let allFiles = try? FileManager.default.contentsOfDirectory(
                    at: rootURL, includingPropertiesForKeys: nil)
            {
                for fileURL in allFiles where prefixes.contains(where: { fileURL.lastPathComponent.hasPrefix($0) }) {
                    try? FileManager.default.removeItem(at: fileURL)
                }
            }
        }
    }
    func trim(to targetBytes: Int64) { trimCache(to: max(0, targetBytes)) }
    private func storeInHotMemory(
        _ data: Data, storageKey: String, mediaHash: String, range: HTTPByteRange, now: TimeInterval
    ) {
        let constrained = PlaybackEnvironment.current.isLowPowerModeEnabled
            || PlaybackEnvironment.current.isThermallyConstrained
        let budgetBytes = constrained ? 16 * 1024 * 1024 : maxHotMemoryBytes
        let budgetEntries = constrained ? 96 : maxHotMemoryEntries
        guard data.count <= maxSingleHotMemoryEntryBytes, data.count <= budgetBytes else { return }
        if let existing = hotMemoryEntries[storageKey] {
            hotMemoryBytes = max(0, hotMemoryBytes - existing.data.count)
        }
        hotMemoryEntries[storageKey] = HotMemoryEntry(range: range, mediaHash: mediaHash, data: data, lastAccess: now)
        hotMemoryKeysByMediaHash[mediaHash, default: []].insert(storageKey)
        hotMemoryBytes += data.count
        if hotMemoryEntries.count > budgetEntries || hotMemoryBytes > budgetBytes {
            for (victimKey, _) in hotMemoryEntries.sorted(by: { $0.value.lastAccess < $1.value.lastAccess }) {
                guard hotMemoryEntries.count > budgetEntries || hotMemoryBytes > budgetBytes else { break }
                guard victimKey != storageKey, let removed = hotMemoryEntries.removeValue(forKey: victimKey) else {
                    continue
                }
                hotMemoryBytes = max(0, hotMemoryBytes - removed.data.count)
                hotMemoryKeysByMediaHash[removed.mediaHash]?.remove(victimKey)
                if hotMemoryKeysByMediaHash[removed.mediaHash]?.isEmpty == true {
                    hotMemoryKeysByMediaHash[removed.mediaHash] = nil
                }
            }
        }
    }
    private func containingHotMemoryData(url: URL, range: HTTPByteRange, now: TimeInterval) -> Data? {
        guard range.length > 0, let keys = hotMemoryKeysByMediaHash[mediaHash(for: url)], !keys.isEmpty else {
            return nil
        }
        let candidateKey = keys.compactMap { key -> (String, HotMemoryEntry)? in
            guard let entry = hotMemoryEntries[key],
                entry.range.start <= range.start && entry.range.endInclusive >= range.endInclusive
            else { return nil }
            return (key, entry)
        }.min(by: { $0.1.range.length < $1.1.range.length })?.0
        guard let candidateKey, var entry = hotMemoryEntries[candidateKey],
            let lowerBound = Int(exactly: range.start - entry.range.start),
            let length = Int(exactly: range.length), length > 0,
            lowerBound >= 0, lowerBound + length <= entry.data.count
        else { return nil }
        entry.lastAccess = now
        hotMemoryEntries[candidateKey] = entry
        return entry.data.subdata(in: lowerBound..<(lowerBound + length))
    }
    private func containingCachedData(url: URL, range: HTTPByteRange, now: TimeInterval) -> Data? {
        guard range.length > 0,
            let entries = cachedRangesByURLHash[mediaHash(for: url)], !entries.isEmpty
        else { return nil }
        let candidates = entries.filter { $0.range.start <= range.start && $0.range.endInclusive >= range.endInclusive }
            .sorted { $0.range.length < $1.range.length }
        for candidate in candidates {
            guard fileManager.fileExists(atPath: candidate.fileURL.path),
                let lowerBound = Int(exactly: range.start - candidate.range.start),
                let length = Int(exactly: range.length), length > 0,
                let cachedData = try? Data(contentsOf: candidate.fileURL, options: .mappedIfSafe),
                lowerBound >= 0, lowerBound + length <= cachedData.count
            else { continue }
            let fileName = candidate.fileURL.lastPathComponent
            diskIndexLock.withLock { $0.files[fileName]?.lastAccess = now }
            PlayerMetricsLog.logger.info(
                "videoRangeCacheSubrangeHit bytes=\(length, privacy: .public) sourceBytes=\(cachedData.count, privacy: .public)"
            )
            return cachedData.subdata(in: lowerBound..<(lowerBound + length))
        }
        return nil
    }
    private func containingPendingFetch(url: URL, range: HTTPByteRange) -> VideoRangeFetchLease? {
        guard range.length > 0,
            let entries = pendingRangesByURLHash[Self.stableCacheHash(url.absoluteString)], !entries.isEmpty,
            let candidate = entries.filter({
                $0.fetch.isJoinable && $0.range.start <= range.start && $0.range.endInclusive >= range.endInclusive
            }).min(by: { $0.range.length < $1.range.length }),
            let offset = Int(exactly: range.start - candidate.range.start), let length = Int(exactly: range.length)
        else { return nil }
        #if DEBUG
            RecoveryRangeTaskContext.current?.record(
                "rangeTaskJoined", owner: recoveryTaskOwners[pendingKey(url: url, range: candidate.range)], url: url,
                range: range, fields: [
                    "joinKind": "containing", "ownerRangeStart": String(candidate.range.start),
                    "ownerRangeLength": String(candidate.range.length), ])
        #endif
        return candidate.fetch.joinLease(offset: offset, length: length)
    }
    private func indexCachedRange(mediaHash: String, range: HTTPByteRange, fileURL: URL) {
        var entries = cachedRangesByURLHash[mediaHash] ?? []
        guard !entries.contains(where: { $0.range == range }) else { return }
        entries.append(CachedRangeEntry(range: range, fileURL: fileURL))
        if entries.count > 128 { entries.removeFirst(entries.count - 128) }
        cachedRangesByURLHash[mediaHash] = entries
    }
    private func indexPendingRange(url: URL, range: HTTPByteRange, fetch: VideoRangeSharedFetch) {
        let urlHash = Self.stableCacheHash(url.absoluteString)
        var entries = pendingRangesByURLHash[urlHash] ?? []
        entries.removeAll { $0.range == range }
        entries.append(PendingRangeEntry(range: range, fetch: fetch))
        pendingRangesByURLHash[urlHash] = entries
    }
    private func removePendingRange(url: URL, range: HTTPByteRange) {
        let urlHash = Self.stableCacheHash(url.absoluteString)
        guard var entries = pendingRangesByURLHash[urlHash] else { return }
        entries.removeAll { $0.range == range }
        pendingRangesByURLHash[urlHash] = entries.isEmpty ? nil : entries
    }
    private func scheduleTrimIfNeeded() {
        storeCountSinceTrim += 1
        let currentDiskBytes = diskIndexLock.withLock(\.totalBytes)
        guard trimTask == nil,
            storeCountSinceTrim >= 32 || currentDiskBytes > maxCacheBytes + 64 * 1024 * 1024
        else { return }
        trimTask = Task(priority: .utility) {
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard !Task.isCancelled else { return }
            await self.trimCacheAsync(to: self.maxCacheBytes)
            self.trimTask = nil
        }
    }
    private func cacheFileURL(forStorageKey key: String) -> URL {
        rootURL.appendingPathComponent("\(key).bin")
    }
    private func mediaHash(for url: URL) -> String {
        Self.stableCacheHash(Self.canonicalMediaIdentity(for: url))
    }
    private func mediaCacheKey(url: URL, range: HTTPByteRange) -> String {
        "\(mediaHash(for: url))-\(range.start)-\(range.endInclusive)"
    }
    private func pendingKey(url: URL, range: HTTPByteRange) -> String {
        "\(Self.stableCacheHash(url.absoluteString))-\(range.start)-\(range.endInclusive)"
    }
    private nonisolated static func stableCacheHash(_ string: String) -> String {
        let value = string.utf8.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
        return String(value, radix: 16)
    }
    private nonisolated static func buildInitialDiskIndex(
        at rootURL: URL,
        into lock: OSAllocatedUnfairLock<(isIndexed: Bool, files: [String: DiskFileMeta], totalBytes: Int64)>
    ) {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: rootURL, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])
        else {
            lock.withLock { $0.isIndexed = true }
            return
        }
        var loaded: [String: DiskFileMeta] = [:]
        loaded.reserveCapacity(urls.count)
        for url in urls {
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            let size = Int64(max(values?.fileSize ?? 0, 0))
            let access = values?.contentModificationDate?.timeIntervalSinceReferenceDate ?? 0
            loaded[url.lastPathComponent] = DiskFileMeta(url: url, bytes: size, lastAccess: access)
        }
        lock.withLock { state in
            for (k, v) in loaded where state.files[k] == nil {
                state.files[k] = v
                state.totalBytes += v.bytes
            }
            state.isIndexed = true
        }
    }
    private func trimCacheAsync(to targetBytes: Int64) async {
        storeCountSinceTrim = 0
        let lock = diskIndexLock
        let target = max(0, targetBytes)
        let queue = diskIOQueue
        let shouldPurgeRangeIndex: Bool = await withCheckedContinuation { continuation in
            queue.async {
                let victims: [DiskFileMeta] = lock.withLock { state in
                    guard state.totalBytes > target else { return [] }
                    var remaining = state.totalBytes
                    var removed: [DiskFileMeta] = []
                    for (name, meta) in state.files.sorted(by: { $0.value.lastAccess < $1.value.lastAccess }) {
                        guard remaining > target else { break }
                        removed.append(meta)
                        remaining -= meta.bytes
                        state.files.removeValue(forKey: name)
                    }
                    state.totalBytes = max(0, remaining)
                    return removed
                }
                for victim in victims { try? FileManager.default.removeItem(at: victim.url) }
                continuation.resume(returning: !victims.isEmpty)
            }
        }
        if shouldPurgeRangeIndex { cachedRangesByURLHash.removeAll(keepingCapacity: true) }
    }
    private func trimCache(to targetBytes: Int64) {
        storeCountSinceTrim = 0
        let lock = diskIndexLock
        let target = max(0, targetBytes)
        let shouldPurgeRangeIndex: Bool = diskIOQueue.sync {
            let victims: [DiskFileMeta] = lock.withLock { state in
                guard state.totalBytes > target else { return [] }
                var remaining = state.totalBytes
                var removed: [DiskFileMeta] = []
                for (name, meta) in state.files.sorted(by: { $0.value.lastAccess < $1.value.lastAccess }) {
                    guard remaining > target else { break }
                    removed.append(meta)
                    remaining -= meta.bytes
                    state.files.removeValue(forKey: name)
                }
                state.totalBytes = max(0, remaining)
                return removed
            }
            for victim in victims { try? FileManager.default.removeItem(at: victim.url) }
            return !victims.isEmpty
        }
        if shouldPurgeRangeIndex { cachedRangesByURLHash.removeAll(keepingCapacity: true) }
    }
    private func cacheEntries() -> [(url: URL, date: Date, size: Int64)] {
        guard let files = try? fileManager.contentsOfDirectory(
            at: rootURL, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])
        else { return [] }
        return files.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]) else {
                return nil
            }
            return (url, values.contentModificationDate ?? .distantPast, Int64(values.fileSize ?? 0))
        }
    }
}

enum VideoRangeExternalFetchReservation: Sendable {
    case cached(Data)
    case pending(VideoRangeFetchLease)
    case reserved(VideoRangeExternalFetchToken)
    case unreserved
}

nonisolated enum VideoRangeCacheFetchSource: Sendable, Equatable {
    case cache, pending, remote
}

struct VideoRangeExternalFetchToken: Sendable {
    let key: String
    let url: URL
    let range: HTTPByteRange
    let completion: VideoRangeSharedFetch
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

nonisolated enum RemoteImageCachePolicy: Hashable, Sendable {
    case standard, reloadIgnoringLocalCacheData
    var requestCachePolicy: URLRequest.CachePolicy {
        self == .standard ? .returnCacheDataElseLoad : .reloadIgnoringLocalCacheData
    }
}

nonisolated enum RemoteImageLoadPriority: Sendable, Equatable {
    case visible, prefetch
    var taskPriority: TaskPriority { self == .visible ? .userInitiated : .utility }
    var networkTaskPriority: Float { self == .visible ? URLSessionTask.highPriority : 0.25 }
}

nonisolated enum RemoteImageDisplayCachePolicy: Hashable, Sendable {
    case retained, transient
    var retainsImage: Bool { self == .retained }
}

nonisolated enum RemoteImageQualityPreference: String, CaseIterable, Identifiable, Codable, Sendable {
    case automatic, dataSaver, balanced, high
    static let storageKey = "cc.bili.display.remoteImageQualityPreference.v1"
    var id: String { rawValue }
    static func effectiveMaximumPixelLength(_ requested: Int) -> Int {
        RemoteImageClarityPreset.stored().sizePreference.effectiveMaximumPixelLength(requested)
    }
    func effectiveMaximumPixelLength(_ requested: Int) -> Int {
        let requested = max(96, requested)
        let cap: Int
        switch self {
        case .automatic:
            let env = PlaybackEnvironment.current
            cap = (env.isLowPowerModeEnabled || env.isThermallyConstrained)
                ? 640 : ((env.networkClass == .wifi || env.networkClass == .unknown) ? 1280 : 760)
        case .dataSaver: cap = 560
        case .balanced: cap = 960
        case .high: cap = 2600
        }
        return min(requested, cap)
    }
    static func effectiveThumbnailSize(width: Int, height: Int) -> (width: Int, height: Int) {
        let width = max(1, width)
        let height = max(1, height)
        let maxSide = max(width, height)
        let effectiveMaxSide = effectiveMaximumPixelLength(maxSide)
        guard effectiveMaxSide < maxSide else { return (width, height) }
        let ratio = Double(effectiveMaxSide) / Double(maxSide)
        return (max(1, Int((Double(width) * ratio).rounded())), max(1, Int((Double(height) * ratio).rounded())))
    }
}

nonisolated enum RemoteImageClarityPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case automatic, dataSaver, high, original
    static let storageKey = "cc.bili.display.imageClarityPreset.v1"
    static let defaultValue: RemoteImageClarityPreset = .automatic
    var id: String { rawValue }
    var title: String {
        switch self {
        case .automatic: "自动"
        case .dataSaver: "省流"
        case .high: "高清"
        case .original: "原图"
        }
    }
    var detail: String {
        switch self {
        case .automatic: "按网络和电量自动调节，兼顾清晰与流量。推荐大多数情况使用。"
        case .dataSaver: "更小的图、更强的压缩，最省流量，适合流量紧张时。"
        case .high: "更大的图、更少的压缩，画面更清晰，适合 Wi-Fi。"
        case .original: "接近原图的画质，最清晰，流量和缓存占用最大。"
        }
    }
    var sizePreference: RemoteImageQualityPreference {
        switch self {
        case .automatic: .automatic
        case .dataSaver: .dataSaver
        case .high, .original: .high
        }
    }
    var quality: Int? {
        switch self {
        case .automatic: nil
        case .dataSaver: 60
        case .high: 90
        case .original: 100
        }
    }
    static func stored(in userDefaults: UserDefaults = .standard) -> RemoteImageClarityPreset {
        if userDefaults === UserDefaults.standard {
            return RemoteImageClarityPresetCache.shared.current()
        }
        return resolveStored(in: userDefaults)
    }
    fileprivate static func resolveStored(in userDefaults: UserDefaults) -> RemoteImageClarityPreset {
        if let rawValue = userDefaults.string(forKey: storageKey),
            let preset = RemoteImageClarityPreset(rawValue: rawValue)
        { return preset }
        if let legacy = userDefaults.string(forKey: RemoteImageQualityPreference.storageKey),
            let legacyPreference = RemoteImageQualityPreference(rawValue: legacy) {
            switch legacyPreference {
            case .automatic, .balanced: return .automatic
            case .dataSaver: return .dataSaver
            case .high: return .high
            }
        }
        return defaultValue
    }
}

nonisolated final class RemoteImageClarityPresetCache: @unchecked Sendable {
    static let shared = RemoteImageClarityPresetCache()
    private let cachedPreset = OSAllocatedUnfairLock<RemoteImageClarityPreset?>(initialState: nil)
    private var observer: NSObjectProtocol?
    private init() {
        observer = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: UserDefaults.standard, queue: nil
        ) { [weak self] _ in
            self?.invalidate()
        }
    }
    func current() -> RemoteImageClarityPreset {
        if let cached = cachedPreset.withLock({ $0 }) { return cached }
        let resolved = RemoteImageClarityPreset.resolveStored(in: .standard)
        cachedPreset.withLock { $0 = resolved }
        return resolved
    }
    func invalidate() { cachedPreset.withLock { $0 = nil } }
}

nonisolated final class RemoteImageDecodedMemoryStore: @unchecked Sendable {
    static let shared = RemoteImageDecodedMemoryStore()
    private struct BucketEntry: Equatable {
        let pixelSize: Int
        let cacheKey: String
    }
    private struct MetadataState {
        var keys = Set<String>()
        var bucketsByIdentity: [String: [BucketEntry]] = [:]
        var sourcePixelSizes: [String: CGSize] = [:]
    }
    private let cache = NSCache<NSString, UIImage>()
    private let metadataLock = OSAllocatedUnfairLock<MetadataState>(initialState: MetadataState())
    init() {
        let initialBudget = RemoteImageAdaptiveBudget.current
        cache.countLimit = initialBudget.memoryEntryLimit
        cache.totalCostLimit = initialBudget.memoryCostLimit
    }
    var totalCostLimit: Int { cache.totalCostLimit }
    var trackedEntryCount: Int { metadataLock.withLock { $0.keys.count } }
    func applyLimits(countLimit: Int, costLimit: Int) {
        cache.countLimit = countLimit
        cache.totalCostLimit = costLimit
    }
    func image(forCacheKey key: String) -> UIImage? { cache.object(forKey: key as NSString) }
    func image(
        for url: URL, scale: CGFloat = 1, targetPixelSize: Int? = nil,
        decodePolicy: RemoteImageDecodePolicy = .standard
    ) -> UIImage? {
        let effectivePixelSize = RemoteImageDecodeSizing.effectiveTargetPixelSize(
            targetPixelSize, scale: scale, policy: decodePolicy, environment: PlaybackEnvironment.current)
        let identity = url.absoluteString.biliImageCacheIdentityURLString()
        let exactKey = "\(identity)#px=\(effectivePixelSize)"
        if let exact = cache.object(forKey: exactKey as NSString) { return exact }
        guard decodePolicy == .standard, effectivePixelSize > 0 else { return nil }
        let buckets = metadataLock.withLock { $0.bucketsByIdentity[identity] }
        guard let buckets, !buckets.isEmpty else { return nil }
        let minimumAcceptable = Int((Double(effectivePixelSize) * 0.90).rounded(.down))
        let maximumAcceptable = max(effectivePixelSize * 2, 192)
        var bestEntry: (pixelSize: Int, image: UIImage)?
        for bucket in buckets {
            guard let candidateImage = cache.object(forKey: bucket.cacheKey as NSString) else { continue }
            let qualifies: Bool
            if bucket.pixelSize == 0 {
                qualifies = effectivePixelSize <= 960
            } else {
                qualifies = bucket.pixelSize >= minimumAcceptable && bucket.pixelSize <= maximumAcceptable
            }
            guard qualifies else { continue }
            if let existing = bestEntry {
                let candidateIsAtLeastTarget = bucket.pixelSize == 0 || bucket.pixelSize >= effectivePixelSize
                let existingIsAtLeastTarget = existing.pixelSize == 0 || existing.pixelSize >= effectivePixelSize
                if candidateIsAtLeastTarget && !existingIsAtLeastTarget {
                    bestEntry = (bucket.pixelSize, candidateImage)
                } else if candidateIsAtLeastTarget == existingIsAtLeastTarget {
                    let candidateDelta = bucket.pixelSize == 0 ? Int.max : abs(bucket.pixelSize - effectivePixelSize)
                    let existingDelta = existing.pixelSize == 0 ? Int.max : abs(existing.pixelSize - effectivePixelSize)
                    if candidateDelta < existingDelta { bestEntry = (bucket.pixelSize, candidateImage) }
                }
            } else {
                bestEntry = (bucket.pixelSize, candidateImage)
            }
        }
        return bestEntry?.image
    }
    func sourcePixelSize(forIdentity identity: String) -> CGSize? {
        metadataLock.withLock { $0.sourcePixelSizes[identity] }
    }
    func store(_ image: UIImage, forCacheKey key: String, identity: String, sourcePixelSize: CGSize?) {
        let parsedPixelSize = Self.parsedPixelSize(fromCacheKey: key)
        cache.setObject(image, forKey: key as NSString, cost: image.memoryCost)
        metadataLock.withLock { state in
            if let sourcePixelSize {
                if state.sourcePixelSizes.count >= 2_048, state.sourcePixelSizes[identity] == nil {
                    state.sourcePixelSizes.removeAll(keepingCapacity: true)
                }
                state.sourcePixelSizes[identity] = sourcePixelSize
            }
            state.keys.insert(key)
            if let parsedPixelSize {
                var list = state.bucketsByIdentity[identity] ?? []
                if !list.contains(where: { $0.cacheKey == key }) {
                    list.append(BucketEntry(pixelSize: parsedPixelSize, cacheKey: key))
                    if list.count > 4 { list.removeFirst(list.count - 4) }
                    state.bucketsByIdentity[identity] = list
                }
            }
            if state.keys.count > 4_096 {
                state.keys = state.keys.filter { cache.object(forKey: $0 as NSString) != nil }
                state.bucketsByIdentity = state.bucketsByIdentity.compactMapValues { list in
                    let live = list.filter { cache.object(forKey: $0.cacheKey as NSString) != nil }
                    return live.isEmpty ? nil : live
                }
            }
        }
    }
    @discardableResult func clear() -> Int {
        cache.removeAllObjects()
        return metadataLock.withLock { state in
            let count = state.keys.count
            state.keys.removeAll()
            state.bucketsByIdentity.removeAll()
            return count
        }
    }
    static func cacheKeyString(
        for url: URL, scale: CGFloat, targetPixelSize: Int?, decodePolicy: RemoteImageDecodePolicy
    ) -> String {
        let effectivePixelSize = RemoteImageDecodeSizing.effectiveTargetPixelSize(
            targetPixelSize, scale: scale, policy: decodePolicy, environment: PlaybackEnvironment.current)
        return "\(url.absoluteString.biliImageCacheIdentityURLString())#px=\(effectivePixelSize)"
    }
    private static func parsedPixelSize(fromCacheKey key: String) -> Int? {
        guard let markerRange = key.range(of: "#px=", options: .backwards) else { return nil }
        return Int(key[markerRange.upperBound...])
    }
}

nonisolated enum RemoteImageDecodePool {
    struct ExecutionProfile: Equatable, Sendable {
        let maxConcurrentOperations: Int
        let visibleQualityOfService: QualityOfService
        let prefetchQualityOfService: QualityOfService
        static func resolved(
            for environment: PlaybackEnvironment,
            processorCount: Int = ProcessInfo.processInfo.activeProcessorCount
        ) -> ExecutionProfile {
            if environment.isLowPowerModeEnabled || environment.isThermallyConstrained {
                return ExecutionProfile(
                    maxConcurrentOperations: 2,
                    visibleQualityOfService: .utility,
                    prefetchQualityOfService: .background)
            }
            let concurrencyCap = (environment.networkClass == .wifi || environment.networkClass == .unknown) ? 6 : 4
            return ExecutionProfile(
                maxConcurrentOperations: max(2, min(processorCount, concurrencyCap)),
                visibleQualityOfService: .userInitiated,
                prefetchQualityOfService: .utility)
        }
    }
    private static let profileLock = OSAllocatedUnfairLock(
        initialState: ExecutionProfile.resolved(for: PlaybackEnvironment.current))
    private static let queue: OperationQueue = {
        let q = OperationQueue()
        q.name = "cc.bili.remote-image-decode"
        let initial = profileLock.withLock { $0 }
        q.qualityOfService = initial.visibleQualityOfService
        q.maxConcurrentOperationCount = initial.maxConcurrentOperations
        return q
    }()
    static var currentProfile: ExecutionProfile { profileLock.withLock { $0 } }
    static var currentMaxConcurrentOperationCount: Int { queue.maxConcurrentOperationCount }
    @discardableResult
    static func applyAdaptiveEnvironment(
        _ environment: PlaybackEnvironment = PlaybackEnvironment.current,
        processorCount: Int = ProcessInfo.processInfo.activeProcessorCount
    ) -> ExecutionProfile {
        let next = ExecutionProfile.resolved(for: environment, processorCount: processorCount)
        let changed = profileLock.withLock { state -> Bool in
            guard state != next else { return false }
            state = next
            return true
        }
        if changed {
            queue.maxConcurrentOperationCount = next.maxConcurrentOperations
            queue.qualityOfService = next.visibleQualityOfService
        }
        return next
    }
    static func decode(
        data: Data, scale: CGFloat, targetPixelSize: Int?, priority: RemoteImageLoadPriority
    ) async -> (image: UIImage, sourcePixelSize: CGSize?)? {
        guard !Task.isCancelled else { return nil }
        let profile = currentProfile
        let cancelled = OSAllocatedUnfairLock(initialState: false)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let operation = BlockOperation {
                    guard !cancelled.withLock({ $0 }),
                        let decodedResult = UIImage.downsampledImageWithSourcePixelSize(
                            data: data, scale: scale, targetPixelSize: targetPixelSize)
                    else {
                        continuation.resume(returning: nil)
                        return
                    }
                    let decoded = decodedResult.image
                    let displayImage = (decodedResult.didDecodeImmediately || decoded.hasAlphaChannel)
                        ? decoded : (decoded.preparingForDisplay() ?? decoded)
                    continuation.resume(returning: (displayImage, decodedResult.sourcePixelSize))
                }
                operation.queuePriority = priority == .visible ? .veryHigh : .normal
                operation.qualityOfService =
                    priority == .visible ? profile.visibleQualityOfService : profile.prefetchQualityOfService
                queue.addOperation(operation)
            }
        } onCancel: {
            cancelled.withLock { $0 = true }
        }
    }
    static func readAndDecodeFromDisk(
        fileURL: URL, scale: CGFloat, targetPixelSize: Int?, priority: RemoteImageLoadPriority
    ) async -> (image: UIImage, sourcePixelSize: CGSize?)? {
        guard !Task.isCancelled else { return nil }
        let profile = currentProfile
        let cancelled = OSAllocatedUnfairLock(initialState: false)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let operation = BlockOperation {
                    guard !cancelled.withLock({ $0 }),
                        let data = try? Data(contentsOf: fileURL, options: .mappedIfSafe), !data.isEmpty,
                        let decodedResult = UIImage.downsampledImageWithSourcePixelSize(
                            data: data, scale: scale, targetPixelSize: targetPixelSize)
                    else {
                        continuation.resume(returning: nil)
                        return
                    }
                    let decoded = decodedResult.image
                    let displayImage = (decodedResult.didDecodeImmediately || decoded.hasAlphaChannel)
                        ? decoded : (decoded.preparingForDisplay() ?? decoded)
                    continuation.resume(returning: (displayImage, decodedResult.sourcePixelSize))
                }
                operation.queuePriority = priority == .visible ? .veryHigh : .normal
                operation.qualityOfService =
                    priority == .visible ? profile.visibleQualityOfService : profile.prefetchQualityOfService
                queue.addOperation(operation)
            }
        } onCancel: {
            cancelled.withLock { $0 = true }
        }
    }
}

nonisolated final class RemoteImageFastDiskCache: @unchecked Sendable {
    static let shared = RemoteImageFastDiskCache()
    private struct Entry {
        var bytes: Int
        var lastAccess: TimeInterval
    }
    private struct IndexState {
        var isIndexed = false
        var entries: [String: Entry] = [:]
        var totalBytes = 0
        var capacityBytes: Int
    }
    let directoryURL: URL
    private let state: OSAllocatedUnfairLock<IndexState>
    private let ioQueue = DispatchQueue(label: "cc.bili.remote-image-fast-disk", qos: .utility)
    private let hasPreparedDirectory = OSAllocatedUnfairLock(initialState: false)
    init(
        directoryURL: URL = URL.cachesDirectory.appending(path: "BiliRemoteImageFastDisk", directoryHint: .isDirectory),
        capacityBytes: Int = 512 * 1024 * 1024
    ) {
        self.directoryURL = directoryURL
        self.state = OSAllocatedUnfairLock(initialState: IndexState(capacityBytes: max(capacityBytes, 16 * 1024 * 1024)))
        ioQueue.async { [weak self] in self?.buildInitialIndex() }
    }
    var currentDiskUsage: Int { state.withLock(\.totalBytes) }
    func updateCapacity(_ capacityBytes: Int) {
        let clamped = max(capacityBytes, 16 * 1024 * 1024)
        let needsTrim = state.withLock { s -> Bool in
            s.capacityBytes = clamped
            return s.isIndexed && s.totalBytes > clamped + 32 * 1024 * 1024
        }
        if needsTrim { ioQueue.async { [weak self] in self?.trimIfNeededOnIOQueue(targetBytes: clamped) } }
    }
    func existingFileURL(forIdentity identity: String) -> URL? {
        let fileKey = Self.fileKey(for: identity)
        let now = CACurrentMediaTime()
        let lookup: (indexed: Bool, found: Bool) = state.withLock { s in
            if s.entries[fileKey] != nil {
                s.entries[fileKey]?.lastAccess = now
                return (s.isIndexed, true)
            }
            return (s.isIndexed, false)
        }
        if lookup.found { return directoryURL.appending(path: fileKey) }
        if lookup.indexed { return nil }
        let candidate = directoryURL.appending(path: fileKey)
        guard FileManager.default.fileExists(atPath: candidate.path) else { return nil }
        let size = (try? candidate.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        state.withLock { s in
            if s.entries[fileKey] == nil {
                s.entries[fileKey] = Entry(bytes: max(size, 0), lastAccess: now)
                s.totalBytes += max(size, 0)
            }
        }
        return candidate
    }
    func store(_ data: Data, forIdentity identity: String) {
        guard !data.isEmpty, data.count <= 24 * 1024 * 1024 else { return }
        let fileKey = Self.fileKey(for: identity)
        let byteCount = data.count
        ioQueue.async { [weak self] in
            guard let self else { return }
            self.ensureDirectoryOnIOQueue()
            let fileURL = self.directoryURL.appending(path: fileKey)
            do {
                try data.write(to: fileURL, options: .atomic)
                let now = CACurrentMediaTime()
                let trimTarget: Int? = self.state.withLock { s in
                    if let previous = s.entries[fileKey] { s.totalBytes = max(0, s.totalBytes - previous.bytes) }
                    s.entries[fileKey] = Entry(bytes: byteCount, lastAccess: now)
                    s.totalBytes += byteCount
                    return s.totalBytes > s.capacityBytes + 32 * 1024 * 1024 ? s.capacityBytes : nil
                }
                if let trimTarget { self.trimIfNeededOnIOQueue(targetBytes: trimTarget) }
            } catch {}
        }
    }
    func trim(to targetBytes: Int) {
        let clamped = max(0, targetBytes)
        ioQueue.async { [weak self] in self?.trimIfNeededOnIOQueue(targetBytes: clamped) }
    }
    func clear() async {
        await withCheckedContinuation { continuation in
            ioQueue.async { [weak self] in
                if let self {
                    try? FileManager.default.removeItem(at: self.directoryURL)
                    self.hasPreparedDirectory.withLock { $0 = false }
                    self.state.withLock { s in
                        s.entries.removeAll()
                        s.totalBytes = 0
                        s.isIndexed = true
                    }
                    Self.fileKeyMemo.withLock { $0.removeAll(keepingCapacity: false) }
                }
                continuation.resume()
            }
        }
    }
    func waitForPendingWrites() async {
        await withCheckedContinuation { continuation in ioQueue.async { continuation.resume() } }
    }
    private static let fileKeyMemo = OSAllocatedUnfairLock<[String: String]>(initialState: [:])
    static func fileKey(for identity: String) -> String {
        if let cached = fileKeyMemo.withLock({ $0[identity] }) { return cached }
        let computed = BiliFastHexEncoder.sha256LowercaseHex(identity, prefixBytes: 16)
        fileKeyMemo.withLock { cache in
            if cache.count >= 2_048 { cache.removeAll(keepingCapacity: true) }
            cache[identity] = computed
        }
        return computed
    }
    private func ensureDirectoryOnIOQueue() {
        guard !hasPreparedDirectory.withLock({ $0 }) else { return }
        let fm = FileManager.default
        if !fm.fileExists(atPath: directoryURL.path) {
            try? fm.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        }
        var url = directoryURL
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        hasPreparedDirectory.withLock { $0 = true }
    }
    private func buildInitialIndex() {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: directoryURL, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles])
        else {
            state.withLock { $0.isIndexed = true }
            return
        }
        var loaded: [String: Entry] = [:]
        loaded.reserveCapacity(urls.count)
        var total = 0
        for fileURL in urls {
            let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let size = max(values?.fileSize ?? 0, 0)
            let mtime = values?.contentModificationDate?.timeIntervalSinceReferenceDate ?? 0
            loaded[fileURL.lastPathComponent] = Entry(bytes: size, lastAccess: mtime)
            total += size
        }
        let trimTarget: Int? = state.withLock { s in
            for (k, v) in loaded where s.entries[k] == nil {
                s.entries[k] = v
                s.totalBytes += v.bytes
            }
            s.isIndexed = true
            return s.totalBytes > s.capacityBytes + 32 * 1024 * 1024 ? s.capacityBytes : nil
        }
        if let trimTarget { trimIfNeededOnIOQueue(targetBytes: trimTarget) }
    }
    private func trimIfNeededOnIOQueue(targetBytes: Int) {
        let evictionKeys: [(key: String, bytes: Int)] = state.withLock { s in
            guard s.totalBytes > targetBytes else { return [] }
            let sorted = s.entries.sorted { $0.value.lastAccess < $1.value.lastAccess }
            var remaining = s.totalBytes
            var victims: [(String, Int)] = []
            for (key, entry) in sorted {
                guard remaining > targetBytes else { break }
                victims.append((key, entry.bytes))
                remaining -= entry.bytes
            }
            for (key, bytes) in victims {
                s.entries.removeValue(forKey: key)
                s.totalBytes = max(0, s.totalBytes - bytes)
            }
            return victims
        }
        guard !evictionKeys.isEmpty else { return }
        let fm = FileManager.default
        for (key, _) in evictionKeys { try? fm.removeItem(at: directoryURL.appending(path: key)) }
    }
}

nonisolated struct RemoteImageSource: Hashable, Sendable {
    let url: URL
    let fallbackURL: URL?
    init(url: URL, fallbackURL: URL? = nil) {
        self.url = url
        self.fallbackURL = fallbackURL
    }
    var urls: [URL] { uniqueRemoteImageURLs([url, fallbackURL]) }
}

enum RemoteImageLoadingPhase: Equatable {
    case idle, loading, loaded, failed
}

@MainActor final class RemoteImageDisplayMemoryCache {
    static let shared = RemoteImageDisplayMemoryCache()
    private let cache = NSCache<NSString, UIImage>()
    private var appliedBudget: (countLimit: Int, costLimit: Int)?
    private var loadHits = 0, loadMisses = 0
    private var environmentObservers: [NSObjectProtocol] = []
    var currentBudgetLimits: (countLimit: Int, costLimit: Int) { (cache.countLimit, cache.totalCostLimit) }
    private init() {
        refreshAdaptiveBudget()
        let center = NotificationCenter.default
        environmentObservers = [
            center.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) {
                [weak self] _ in MainActor.assumeIsolated { self?.refreshAdaptiveBudget() }
            },
            center.addObserver(forName: Notification.Name.NSProcessInfoPowerStateDidChange, object: nil, queue: .main) {
                [weak self] _ in MainActor.assumeIsolated { self?.refreshAdaptiveBudget() }
            },
        ]
    }
    func image(for identity: String) -> UIImage? { cache.object(forKey: identity as NSString) }
    func imageForLoad(for identity: String) -> UIImage? {
        if let image = cache.object(forKey: identity as NSString) {
            if RemoteImageDiagnosticsSettings.isRecordingEnabled { loadHits += 1 }
            return image
        }
        if RemoteImageDiagnosticsSettings.isRecordingEnabled { loadMisses += 1 }
        return nil
    }
    func recordSyncDisplayHitIfRecording() { if RemoteImageDiagnosticsSettings.isRecordingEnabled { loadHits += 1 } }
    func store(_ image: UIImage, for identity: String) {
        cache.setObject(image, forKey: identity as NSString, cost: image.memoryCost)
    }
    func clear() { cache.removeAllObjects() }
    func statistics() -> RemoteImageDisplayCacheStatistics {
        RemoteImageDisplayCacheStatistics(hits: loadHits, misses: loadMisses)
    }
    func resetDiagnostics() {
        loadHits = 0
        loadMisses = 0
    }
    func refreshAdaptiveBudget(isLowPowerModeEnabled: Bool = ProcessInfo.processInfo.isLowPowerModeEnabled,
        thermalState: ProcessInfo.ThermalState = ProcessInfo.processInfo.thermalState) {
        let constrained = isLowPowerModeEnabled || thermalState == .serious || thermalState == .critical
        let budget: (countLimit: Int, costLimit: Int) = constrained ? (80, 12 * 1024 * 1024) : (360, 64 * 1024 * 1024)
        guard appliedBudget?.countLimit != budget.countLimit || appliedBudget?.costLimit != budget.costLimit else {
            return
        }
        appliedBudget = budget
        cache.countLimit = budget.countLimit
        cache.totalCostLimit = budget.costLimit
        if constrained { cache.removeAllObjects() }
    }
}

struct CachedRemoteImage<Content: View, Placeholder: View>: View {
    let url, fallbackURL: URL?
    let scale: CGFloat
    let targetPixelSize: Int?
    let cachePolicy: RemoteImageCachePolicy
    let displayCachePolicy: RemoteImageDisplayCachePolicy
    let animatesAppearance: Bool
    private let resolvedURLs: [URL]
    private let cacheIdentity: String
    @ViewBuilder let content: (Image) -> Content
    @ViewBuilder let placeholder: (RemoteImageLoadingPhase, @escaping () -> Void) -> Placeholder
    init(url: URL?, fallbackURL: URL? = nil, scale: CGFloat = 1, targetPixelSize: Int? = nil,
        cachePolicy: RemoteImageCachePolicy = .standard, displayCachePolicy: RemoteImageDisplayCachePolicy = .retained,
        animatesAppearance: Bool = true, @ViewBuilder content: @escaping (Image) -> Content,
        @ViewBuilder placeholder: @escaping () -> Placeholder) {
        self.init(
            url: url, fallbackURL: fallbackURL, scale: scale, targetPixelSize: targetPixelSize,
            cachePolicy: cachePolicy, displayCachePolicy: displayCachePolicy, animatesAppearance: animatesAppearance,
            content: content, phasePlaceholder: { _, _ in placeholder() })
    }
    init(url: URL?, fallbackURL: URL? = nil, scale: CGFloat = 1, targetPixelSize: Int? = nil,
        cachePolicy: RemoteImageCachePolicy = .standard, displayCachePolicy: RemoteImageDisplayCachePolicy = .retained,
        animatesAppearance: Bool = true, @ViewBuilder content: @escaping (Image) -> Content,
        @ViewBuilder phasePlaceholder: @escaping (RemoteImageLoadingPhase, @escaping () -> Void) -> Placeholder) {
        self.url = url
        self.fallbackURL = fallbackURL
        self.scale = scale
        self.targetPixelSize = targetPixelSize
        self.cachePolicy = cachePolicy
        self.displayCachePolicy = displayCachePolicy
        self.animatesAppearance = animatesAppearance
        let urls = Self.resolveUniquePair(url: url, fallbackURL: fallbackURL)
        self.resolvedURLs = urls
        self.cacheIdentity = Self.makeCacheIdentity(
            urls: urls, targetPixelSize: targetPixelSize, scale: scale, cachePolicy: cachePolicy)
        self.content = content
        self.placeholder = phasePlaceholder
    }
    var body: some View {
        if let cached = Self.syncMemoryCachedImage(
            urls: resolvedURLs, identity: cacheIdentity, scale: scale, targetPixelSize: targetPixelSize,
            cachePolicy: cachePolicy, displayCachePolicy: displayCachePolicy)
        {
            content(Image(uiImage: cached)).onAppear {
                if RemoteImageDiagnosticsSettings.isRecordingEnabled {
                    RemoteImageDisplayMemoryCache.shared.recordSyncDisplayHitIfRecording()
                }
            }
        } else {
            CachedRemoteImageAsyncLoaderView(
                resolvedURLs: resolvedURLs, cacheIdentity: cacheIdentity, scale: scale,
                targetPixelSize: targetPixelSize, cachePolicy: cachePolicy, displayCachePolicy: displayCachePolicy,
                animatesAppearance: animatesAppearance, content: content, placeholder: placeholder)
        }
    }
    nonisolated static func resolveUniquePair(url: URL?, fallbackURL: URL?) -> [URL] {
        switch (url, fallbackURL) {
        case (.none, .none): return []
        case (.some(let primary), .none): return [primary]
        case (.none, .some(let fallback)): return [fallback]
        case (.some(let primary), .some(let fallback)):
            return primary == fallback ? [primary] : [primary, fallback]
        }
    }
    nonisolated static func makeCacheIdentity(urls: [URL], targetPixelSize: Int?, scale: CGFloat,
        cachePolicy: RemoteImageCachePolicy) -> String {
        let pixel = targetPixelSize ?? 0
        switch urls.count {
        case 0:
            return "|\(pixel)|\(scale)|\(cachePolicy)"
        case 1:
            return "\(urls[0].absoluteString)|\(pixel)|\(scale)|\(cachePolicy)"
        case 2:
            return "\(urls[0].absoluteString)|\(urls[1].absoluteString)|\(pixel)|\(scale)|\(cachePolicy)"
        default:
            return "\(urls.map(\.absoluteString).joined(separator: "|"))|\(pixel)|\(scale)|\(cachePolicy)"
        }
    }
    static func syncMemoryCachedImage(
        urls: [URL], identity: String, scale: CGFloat, targetPixelSize: Int?,
        cachePolicy: RemoteImageCachePolicy, displayCachePolicy: RemoteImageDisplayCachePolicy
    ) -> UIImage? {
        guard cachePolicy == .standard else { return nil }
        if displayCachePolicy.retainsImage,
            let image = RemoteImageDisplayMemoryCache.shared.image(for: identity)
        {
            return image
        }
        for candidateURL in urls {
            if let image = RemoteImageDecodedMemoryStore.shared.image(
                for: candidateURL, scale: scale, targetPixelSize: targetPixelSize)
            {
                return image
            }
        }
        return nil
    }
}

private struct CachedRemoteImageAsyncLoaderView<Content: View, Placeholder: View>: View {
    private struct LoadTaskKey: Equatable {
        let identity: String
        let reloadToken: Int
        let needsLoad: Bool
    }
    let resolvedURLs: [URL]
    let cacheIdentity: String
    let scale: CGFloat
    let targetPixelSize: Int?
    let cachePolicy: RemoteImageCachePolicy
    let displayCachePolicy: RemoteImageDisplayCachePolicy
    let animatesAppearance: Bool
    @ViewBuilder let content: (Image) -> Content
    @ViewBuilder let placeholder: (RemoteImageLoadingPhase, @escaping () -> Void) -> Placeholder
    @StateObject private var loader = CachedRemoteImageLoader()
    @State private var reloadToken = 0
    @State private var automaticRetryTask: Task<Void, Never>?
    var body: some View {
        let image = displayedImage
        let needsLoad = image == nil
        let taskKey = LoadTaskKey(identity: cacheIdentity, reloadToken: reloadToken, needsLoad: needsLoad)
        Group {
            if let image {
                content(Image(uiImage: image)).transition(animatesAppearance ? .opacity : .identity)
            } else { placeholder(loader.phase == .failed && reloadToken == 0 ? .loading : loader.phase, retry) }
        }.animation(animatesAppearance ? .easeInOut(duration: 0.10) : nil, value: image != nil).onChange(
            of: loader.phase
        ) { _, phase in scheduleAutomaticRetryIfNeeded(for: phase) }.task(id: taskKey) {
            guard needsLoad else {
                if loader.cachedImage(for: cacheIdentity) == nil {
                    RemoteImageDisplayMemoryCache.shared.recordSyncDisplayHitIfRecording()
                }
                return
            }
            await loader.loadResolved(
                urls: resolvedURLs, identity: cacheIdentity, scale: scale, targetPixelSize: targetPixelSize,
                cachePolicy: cachePolicy, displayCachePolicy: displayCachePolicy, clearsFailedMarkers: reloadToken > 0)
        }.onDisappear {
            automaticRetryTask?.cancel()
            automaticRetryTask = nil
            loader.cancel()
            if loader.image == nil && loader.phase != .idle { loader.reset() }
        }
    }
    private var displayedImage: UIImage? {
        if let image = loader.cachedImage(for: cacheIdentity) { return image }
        guard reloadToken == 0 else { return nil }
        return CachedRemoteImage<Content, Placeholder>.syncMemoryCachedImage(
            urls: resolvedURLs, identity: cacheIdentity, scale: scale, targetPixelSize: targetPixelSize,
            cachePolicy: cachePolicy, displayCachePolicy: displayCachePolicy)
    }
    private func retry() {
        automaticRetryTask?.cancel()
        automaticRetryTask = nil
        loader.reset()
        reloadToken &+= 1
    }
    private func scheduleAutomaticRetryIfNeeded(for phase: RemoteImageLoadingPhase) {
        guard phase == .failed, reloadToken == 0, automaticRetryTask == nil else {
            if phase != .failed {
                automaticRetryTask?.cancel()
                automaticRetryTask = nil
            }
            return
        }
        automaticRetryTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard !Task.isCancelled else { return }
            loader.reset()
            reloadToken &+= 1
            automaticRetryTask = nil
        }
    }
}

nonisolated enum AvatarRemoteImageURLCache {
    private struct CacheKey: Hashable {
        let rawURL: String
        let pixelSize: Int
        let clarityPreset: RemoteImageClarityPreset
    }
    struct ResolvedPair: Equatable, Sendable {
        let thumbnailURL: URL?
        let sourceURL: URL?
    }
    private struct State {
        var entries: [CacheKey: ResolvedPair] = [:]
        var missCount = 0
    }
    private static let maximumEntries = 512
    private static let lock = OSAllocatedUnfairLock(initialState: State())
    static func resolve(
        urlString: String?, pixelSize: Int, clarityPreset: RemoteImageClarityPreset = RemoteImageClarityPreset.stored()
    ) -> ResolvedPair {
        guard let urlString, !urlString.isEmpty else { return ResolvedPair(thumbnailURL: nil, sourceURL: nil) }
        let key = CacheKey(rawURL: urlString, pixelSize: pixelSize, clarityPreset: clarityPreset)
        if let cached = lock.withLock({ $0.entries[key] }) { return cached }
        let normalized = urlString.normalizedBiliURL()
        let pair = ResolvedPair(
            thumbnailURL: URL(string: normalized.biliAvatarThumbnailURL(size: pixelSize)),
            sourceURL: URL(string: normalized))
        lock.withLock { state in
            if state.entries.count >= maximumEntries { state.entries.removeAll(keepingCapacity: true) }
            state.entries[key] = pair
            state.missCount += 1
        }
        return pair
    }
    static var missCountForTesting: Int { lock.withLock(\.missCount) }
    static func clear() {
        lock.withLock { state in
            state.entries.removeAll(keepingCapacity: true)
            state.missCount = 0
        }
    }
}

struct AvatarRemoteImage<Placeholder: View>: View {
    let urlString: String?
    let pixelSize: Int
    let displayCachePolicy: RemoteImageDisplayCachePolicy
    let animatesAppearance: Bool
    private let thumbnailURL, sourceURL: URL?
    @ViewBuilder let placeholder: () -> Placeholder
    init(urlString: String?, pixelSize: Int, displayCachePolicy: RemoteImageDisplayCachePolicy = .retained,
        animatesAppearance: Bool = false, @ViewBuilder placeholder: @escaping () -> Placeholder) {
        self.urlString = urlString
        self.pixelSize = pixelSize
        self.displayCachePolicy = displayCachePolicy
        self.animatesAppearance = animatesAppearance
        let resolved = AvatarRemoteImageURLCache.resolve(urlString: urlString, pixelSize: pixelSize)
        self.sourceURL = resolved.sourceURL
        self.thumbnailURL = resolved.thumbnailURL
        self.placeholder = placeholder
    }
    var body: some View {
        CachedRemoteImage(
            url: thumbnailURL, fallbackURL: sourceURL, targetPixelSize: pixelSize,
            displayCachePolicy: displayCachePolicy, animatesAppearance: animatesAppearance
        ) { $0.renderingMode(.original).resizable().scaledToFill() } placeholder: { placeholder() }
    }
}

@MainActor final class CachedRemoteImageLoader: ObservableObject {
    @Published private(set) var image: UIImage?
    @Published private(set) var phase: RemoteImageLoadingPhase = .idle
    private var task: Task<Void, Never>?
    private var loadIdentity, imageIdentity: String?
    func cachedImage(for identity: String) -> UIImage? { imageIdentity == identity ? image : nil }
    func load(url: URL?, fallbackURL: URL? = nil, scale: CGFloat, targetPixelSize: Int?,
        cachePolicy: RemoteImageCachePolicy = .standard, displayCachePolicy: RemoteImageDisplayCachePolicy = .retained,
        priority: RemoteImageLoadPriority = .visible, clearsFailedMarkers: Bool = false) async {
        let urls = uniqueRemoteImageURLs([url, fallbackURL])
        let identity = CachedRemoteImage<EmptyView, EmptyView>.makeCacheIdentity(
            urls: urls, targetPixelSize: targetPixelSize, scale: scale, cachePolicy: cachePolicy)
        await loadResolved(
            urls: urls, identity: identity, scale: scale, targetPixelSize: targetPixelSize, cachePolicy: cachePolicy,
            displayCachePolicy: displayCachePolicy, priority: priority, clearsFailedMarkers: clearsFailedMarkers)
    }
    func loadResolved(urls: [URL], identity: String, scale: CGFloat, targetPixelSize: Int?,
        cachePolicy: RemoteImageCachePolicy = .standard, displayCachePolicy: RemoteImageDisplayCachePolicy = .retained,
        priority: RemoteImageLoadPriority = .visible, clearsFailedMarkers: Bool = false) async {
        guard !urls.isEmpty else {
            reset()
            return
        }
        if loadIdentity == identity, imageIdentity == identity, image != nil {
            if phase != .loaded { phase = .loaded }
            return
        }
        if loadIdentity == identity, let task {
            await task.value
            return
        }
        task?.cancel()
        loadIdentity = identity
        if imageIdentity != identity {
            if image != nil { image = nil }
            imageIdentity = nil
        }
        if cachePolicy == .standard, displayCachePolicy.retainsImage,
            let cachedImage = RemoteImageDisplayMemoryCache.shared.imageForLoad(for: identity) {
            assignLoaded(cachedImage, identity: identity, storeInDisplayCache: false)
            return
        }
        if cachePolicy == .standard {
            for candidateURL in urls {
                if let cachedImage = RemoteImageDecodedMemoryStore.shared.image(
                    for: candidateURL, scale: scale, targetPixelSize: targetPixelSize)
                {
                    assignLoaded(cachedImage, identity: identity, storeInDisplayCache: displayCachePolicy.retainsImage)
                    return
                }
            }
        }
        if phase != .loading { phase = .loading }
        if clearsFailedMarkers {
            for candidateURL in urls {
                await RemoteImageCache.shared.clearFailure(
                    for: candidateURL, scale: scale, targetPixelSize: targetPixelSize)
            }
        }
        task = Task(priority: .userInitiated) { [weak self, identity, urls, cachePolicy, displayCachePolicy] in
            for candidateURL in urls {
                guard !Task.isCancelled else { return }
                let loadedImage = await RemoteImageCache.shared.load(
                    url: candidateURL, scale: scale, targetPixelSize: targetPixelSize, cachePolicy: cachePolicy,
                    priority: priority)
                guard !Task.isCancelled else { return }
                guard let loadedImage else { continue }
                await MainActor.run {
                    guard let self, self.loadIdentity == identity else { return }
                    self.assignLoaded(
                        loadedImage, identity: identity, storeInDisplayCache: displayCachePolicy.retainsImage)
                }
                return
            }
            await MainActor.run {
                guard self?.loadIdentity == identity else { return }
                self?.phase = .failed
                self?.task = nil
            }
        }
        await task?.value
    }
    private func assignLoaded(_ loadedImage: UIImage, identity: String, storeInDisplayCache: Bool) {
        image = loadedImage
        imageIdentity = identity
        if storeInDisplayCache { RemoteImageDisplayMemoryCache.shared.store(loadedImage, for: identity) }
        phase = .loaded
        task = nil
    }
    func cancel() {
        task?.cancel()
        task = nil
    }
    func reset() {
        cancel()
        loadIdentity = nil
        imageIdentity = nil
        if image != nil { image = nil }
        if phase != .idle { phase = .idle }
    }
}

nonisolated private func uniqueRemoteImageURLs(_ urls: [URL?]) -> [URL] {
    urls.compactMap { $0 }.removingDuplicates()
}

actor RemoteImageCache {
    static let shared = RemoteImageCache()
    private let decodedMemoryStore: RemoteImageDecodedMemoryStore
    private let fastDiskCache: RemoteImageFastDiskCache?
    private enum ImageTaskResult {
        case image(UIImage, sourcePixelSize: CGSize?)
        case failed(formatUnsupported: Bool)
        case cancelled
    }
    private struct ImageLoadWaiter {
        let priority: RemoteImageLoadPriority
        let continuation: CheckedContinuation<ImageTaskResult, Never>
    }
    private struct InFlightImageLoad {
        let id: UUID
        let task: Task<Void, Never>
        let priorityHandle: BiliNetworkTaskPriorityHandle?
        var priority: RemoteImageLoadPriority
        var waiters: [UUID: ImageLoadWaiter]
    }
    private var inFlight: [ImageCacheKey: InFlightImageLoad] = [:]
    private var diskRequests: [ImageCacheKey: DiskRequestEntry] = [:]
    private var hits = 0, misses = 0, stores = 0, evictions = 0, inFlightReuseCount = 0, loadTaskCount = 0
    private var failedLoads: [ImageCacheKey: Date] = [:]
    private var avifUnsupportedBaseIdentities = Set<String>()
    private var appliedBudget: RemoteImageAdaptiveBudget?
    private var diskTrimTask, preconnectTask: Task<Void, Never>?
    private var session: URLSession
    private let makeSession: @Sendable () -> URLSession
    private let failedLoadTTL: TimeInterval = 2
    private let diskTrimDelayNanoseconds: UInt64 = 1_500_000_000
    private init() {
        let sessionFactory: @Sendable () -> URLSession = { BiliURLSessionFactory.makeImageSession() }
        makeSession = sessionFactory
        session = sessionFactory()
        decodedMemoryStore = RemoteImageDecodedMemoryStore.shared
        fastDiskCache = RemoteImageFastDiskCache.shared
        let initialBudget = RemoteImageAdaptiveBudget.current
        appliedBudget = initialBudget
        decodedMemoryStore.applyLimits(
            countLimit: initialBudget.memoryEntryLimit, costLimit: initialBudget.memoryCostLimit)
        fastDiskCache?.updateCapacity(initialBudget.diskCapacity)
        BiliURLSessionFactory.imageURLCache.memoryCapacity = initialBudget.urlCacheMemoryCapacity
        BiliURLSessionFactory.imageURLCache.diskCapacity = initialBudget.diskCapacity
    }
    #if DEBUG
        init(
            sessionFactory: @escaping @Sendable () -> URLSession,
            decodedMemoryStore: RemoteImageDecodedMemoryStore = RemoteImageDecodedMemoryStore(),
            fastDiskCache: RemoteImageFastDiskCache? = nil
        ) {
            makeSession = sessionFactory
            session = sessionFactory()
            self.decodedMemoryStore = decodedMemoryStore
            self.fastDiskCache = fastDiskCache
            let initialBudget = RemoteImageAdaptiveBudget.current
            appliedBudget = initialBudget
            decodedMemoryStore.applyLimits(
                countLimit: initialBudget.memoryEntryLimit, costLimit: initialBudget.memoryCostLimit)
            fastDiskCache?.updateCapacity(initialBudget.diskCapacity)
        }
    #endif
    func applyAdaptiveBudget() { applyAdaptiveBudgetIfNeeded() }
    func clearMemoryCache(cancelInFlight: Bool = false) {
        let evicted = decodedMemoryStore.clear()
        if RemoteImageDiagnosticsSettings.isRecordingEnabled { evictions += evicted }
        if cancelInFlight { cancelAllInFlightLoads() }
    }
    func preconnectImageHost(force: Bool = false) async {
        let activeSession = session
        preconnectTask?.cancel()
        let task = Task(priority: .utility) {
            guard !Task.isCancelled else { return }
            _ = await BiliNetworkPreconnectCoordinator.shared.preconnect(
                urls: [BiliURLSessionFactory.preconnectImageURL], using: activeSession, assumesHTTP3: true, force: force)
        }
        preconnectTask = task
        await task.value
    }
    func refreshNetworkSessionForPathChange() {
        applyAdaptiveBudgetIfNeeded()
        RemoteImageCDNHealthMemory.shared.reset()
        preconnectTask?.cancel()
        preconnectTask = nil
        let oldSession = session
        session = makeSession()
        oldSession.finishTasksAndInvalidate()
        cancelAllInFlightLoads()
    }
    private func cancelAllInFlightLoads() {
        let activeLoads = Array(inFlight.values)
        inFlight.removeAll()
        failedLoads.removeAll()
        for load in activeLoads {
            load.task.cancel()
            load.waiters.values.forEach { $0.continuation.resume(returning: .cancelled) }
        }
    }
    func image(for url: URL, scale: CGFloat = 1, targetPixelSize: Int? = nil,
        decodePolicy: RemoteImageDecodePolicy = .standard) -> UIImage? {
        if let image = cachedImage(
            for: url, scale: scale, targetPixelSize: targetPixelSize, decodePolicy: decodePolicy) {
            if RemoteImageDiagnosticsSettings.isRecordingEnabled { hits += 1 }
            return image
        }
        if RemoteImageDiagnosticsSettings.isRecordingEnabled { misses += 1 }
        return nil
    }
    func sourcePixelSize(for url: URL) -> CGSize? {
        decodedMemoryStore.sourcePixelSize(forIdentity: url.absoluteString.biliImageCacheIdentityURLString())
    }
    func clearDiskCache() async {
        diskTrimTask?.cancel()
        diskTrimTask = nil
        BiliURLSessionFactory.imageURLCache.removeAllCachedResponses()
        diskRequests.removeAll()
        avifUnsupportedBaseIdentities.removeAll()
        await fastDiskCache?.clear()
    }
    func clearFailure(for url: URL, scale: CGFloat = 1, targetPixelSize: Int? = nil,
        decodePolicy: RemoteImageDecodePolicy = .standard) {
        let key = cacheKey(for: url, scale: scale, targetPixelSize: targetPixelSize, decodePolicy: decodePolicy)
        failedLoads[key] = nil
        avifUnsupportedBaseIdentities.remove(url.absoluteString.biliImageOriginalURL())
    }
    func statistics() -> RemoteImageCacheStatistics {
        applyAdaptiveBudgetIfNeeded()
        trimDiskCacheIfNeeded(budget: appliedBudget ?? RemoteImageAdaptiveBudget.current)
        let fastDiskUsage = fastDiskCache?.currentDiskUsage ?? 0
        return RemoteImageCacheStatistics(memoryEntryCount: decodedMemoryStore.trackedEntryCount,
            inFlightCount: inFlight.count, memoryCostLimit: decodedMemoryStore.totalCostLimit,
            diskUsage: fastDiskUsage + BiliURLSessionFactory.imageURLCache.currentDiskUsage,
            diskCapacity: BiliURLSessionFactory.imageURLCache.diskCapacity, hits: hits, misses: misses, stores: stores,
            evictions: evictions, inFlightReuseCount: inFlightReuseCount, loadTaskCount: loadTaskCount)
    }
    func resetDiagnostics() {
        hits = 0
        misses = 0
        stores = 0
        evictions = 0
        inFlightReuseCount = 0
        loadTaskCount = 0
        RemoteImageCDNHealthMemory.shared.resetDiagnostics()
    }
    func prefetch(_ urls: [URL], scale: CGFloat = 1, targetPixelSize: Int? = 760, maximumConcurrentLoads: Int = 3,
        decodePolicy: RemoteImageDecodePolicy = .standard) async {
        await prefetch(
            urls.map { RemoteImageSource(url: $0) }, scale: scale, targetPixelSize: targetPixelSize,
            maximumConcurrentLoads: maximumConcurrentLoads, decodePolicy: decodePolicy)
    }
    func prefetch(_ sources: [RemoteImageSource], scale: CGFloat = 1, targetPixelSize: Int? = 760,
        maximumConcurrentLoads: Int = 3, decodePolicy: RemoteImageDecodePolicy = .standard) async {
        await RemoteImageLoadSuppressionGate.shared.waitUntilAllowed(priority: .prefetch)
        guard !Task.isCancelled else { return }
        applyAdaptiveBudgetIfNeeded()
        let imageBudget = RemoteImagePrefetchBudget.current
        var seen = Set<String>()
        let uniqueSources = sources.filter {
            let id = $0.urls.map(\.absoluteString).joined(separator: "|")
            return !id.isEmpty && seen.insert(id).inserted
        }
        let candidates = uniqueSources.prefix(imageBudget.maximumURLs).filter { source in
            source.urls.contains { url in
                let key = cacheKey(for: url, scale: scale, targetPixelSize: targetPixelSize, decodePolicy: decodePolicy)
                return cachedImage(for: url, scale: scale, targetPixelSize: targetPixelSize, decodePolicy: decodePolicy)
                    == nil && inFlight[key] == nil && !isTemporarilyFailed(key)
            }
        }
        guard !candidates.isEmpty else { return }
        let concurrentLoads = min(max(maximumConcurrentLoads, 1), imageBudget.maximumConcurrentLoads)
        await withTaskGroup(of: Void.self) { group in
            var iterator = candidates.makeIterator()
            for _ in 0..<concurrentLoads {
                guard let source = iterator.next() else { break }
                group.addTask {
                    await self.prefetchOne(
                        source, scale: scale, targetPixelSize: targetPixelSize, decodePolicy: decodePolicy)
                }
            }
            while await group.next() != nil {
                guard !Task.isCancelled else {
                    group.cancelAll()
                    return
                }
                if let source = iterator.next() {
                    group.addTask {
                        await self.prefetchOne(
                            source, scale: scale, targetPixelSize: targetPixelSize, decodePolicy: decodePolicy)
                    }
                }
            }
        }
    }
    func load(url: URL, scale: CGFloat, targetPixelSize: Int? = nil, cachePolicy: RemoteImageCachePolicy = .standard,
        priority: RemoteImageLoadPriority = .visible, decodePolicy: RemoteImageDecodePolicy = .standard
    ) async -> UIImage? {
        applyAdaptiveBudgetIfNeeded()
        if cachePolicy == .standard,
            let cached = cachedImage(
                for: url, scale: scale, targetPixelSize: targetPixelSize, decodePolicy: decodePolicy) {
            if RemoteImageDiagnosticsSettings.isRecordingEnabled { hits += 1 }
            return cached
        }
        if priority != .visible || RemoteImageDiagnosticsSettings.isRecordingEnabled {
            await RemoteImageLoadSuppressionGate.shared.waitUntilAllowed(priority: priority)
        }
        guard !Task.isCancelled else { return nil }
        let webpFallbackURL = url.absoluteString.biliResizeWebPFallbackURLString().flatMap(URL.init(string:))
        let baseIdentity = webpFallbackURL != nil ? url.absoluteString.biliImageOriginalURL() : nil
        let primaryURL: URL
        let secondaryFallbackURL: URL?
        if let webpFallbackURL, let baseIdentity, avifUnsupportedBaseIdentities.contains(baseIdentity) {
            primaryURL = webpFallbackURL
            secondaryFallbackURL = nil
        } else {
            primaryURL = url
            secondaryFallbackURL = webpFallbackURL
        }
        let primaryOutcome = await loadCandidateChain(
            for: primaryURL, scale: scale, targetPixelSize: targetPixelSize, cachePolicy: cachePolicy,
            priority: priority, decodePolicy: decodePolicy, allowsImmediateFormatFallback: secondaryFallbackURL != nil)
        switch primaryOutcome {
        case .image(let image, _): return image
        case .cancelled: return nil
        case .failed(let formatUnsupported):
            if formatUnsupported, let baseIdentity { recordAVIFUnsupported(baseIdentity: baseIdentity) }
            guard let secondaryFallbackURL, !Task.isCancelled else { return nil }
            let fallbackKey = cacheKey(
                for: secondaryFallbackURL, scale: scale, targetPixelSize: targetPixelSize, decodePolicy: decodePolicy)
            failedLoads[fallbackKey] = nil
            let fallbackOutcome = await loadCandidateChain(
                for: secondaryFallbackURL, scale: scale, targetPixelSize: targetPixelSize, cachePolicy: cachePolicy,
                priority: priority, decodePolicy: decodePolicy, allowsImmediateFormatFallback: false)
            if case .image(let image, _) = fallbackOutcome { return image }
            return nil
        }
    }
    private func loadCandidateChain(
        for url: URL, scale: CGFloat, targetPixelSize: Int?, cachePolicy: RemoteImageCachePolicy,
        priority: RemoteImageLoadPriority, decodePolicy: RemoteImageDecodePolicy, allowsImmediateFormatFallback: Bool
    ) async -> ImageTaskResult {
        let candidateURLs = imageCandidateURLs(for: url)
        var lastFormatUnsupported = false
        for candidateURL in candidateURLs {
            guard !Task.isCancelled else { return .cancelled }
            var result = await loadSingle(
                url: candidateURL, originalURL: url, scale: scale, targetPixelSize: targetPixelSize,
                cachePolicy: cachePolicy, priority: priority, decodePolicy: decodePolicy)
            assertIsolated()
            if case .cancelled = result {
                guard !Task.isCancelled else { return .cancelled }
                result = await loadSingle(
                    url: candidateURL, originalURL: url, scale: scale, targetPixelSize: targetPixelSize,
                    cachePolicy: cachePolicy, priority: priority, decodePolicy: decodePolicy)
                assertIsolated()
            }
            if Task.isCancelled { return .cancelled }
            switch result {
            case .image: return result
            case .failed(let formatUnsupported):
                lastFormatUnsupported = formatUnsupported
                if formatUnsupported && allowsImmediateFormatFallback { return .failed(formatUnsupported: true) }
                continue
            case .cancelled: return .cancelled
            }
        }
        return .failed(formatUnsupported: lastFormatUnsupported)
    }
    private func recordAVIFUnsupported(baseIdentity: String) {
        if avifUnsupportedBaseIdentities.count >= 512 { avifUnsupportedBaseIdentities.removeAll(keepingCapacity: true) }
        avifUnsupportedBaseIdentities.insert(baseIdentity)
    }
    private func loadSingle(url: URL, originalURL: URL, scale: CGFloat, targetPixelSize: Int?,
        cachePolicy: RemoteImageCachePolicy, priority: RemoteImageLoadPriority, decodePolicy: RemoteImageDecodePolicy
    ) async -> ImageTaskResult {
        let key = cacheKey(for: url, scale: scale, targetPixelSize: targetPixelSize, decodePolicy: decodePolicy)
        if cachePolicy == .standard, let cached = cachedImage(
                for: url, scale: scale, targetPixelSize: targetPixelSize, decodePolicy: decodePolicy) {
            if RemoteImageDiagnosticsSettings.isRecordingEnabled { hits += 1 }
            return .image(cached, sourcePixelSize: sourcePixelSize(for: url))
        }
        guard !isTemporarilyFailed(key) else {
            if RemoteImageDiagnosticsSettings.isRecordingEnabled { misses += 1 }
            return .failed(formatUnsupported: false)
        }
        guard !Task.isCancelled else { return .cancelled }
        let waiterID = UUID()
        let result = await withTaskCancellationHandler {
            await self.awaitSingleLoadWaiter(waiterID: waiterID, key: key, url: url, originalURL: originalURL,
                scale: scale, targetPixelSize: targetPixelSize, cachePolicy: cachePolicy, priority: priority,
                decodePolicy: decodePolicy)
        } onCancel: {
            Task { await self.cancelWaiter(waiterID, for: key) }
        }
        assertIsolated()
        return result
    }
    @inline(never) private func awaitSingleLoadWaiter(
        waiterID: UUID, key: ImageCacheKey, url: URL, originalURL: URL, scale: CGFloat, targetPixelSize: Int?,
        cachePolicy: RemoteImageCachePolicy, priority: RemoteImageLoadPriority, decodePolicy: RemoteImageDecodePolicy
    ) async -> ImageTaskResult {
        let result: ImageTaskResult = await withCheckedContinuation { continuation in
            assertIsolated()
            if Task.isCancelled {
                continuation.resume(returning: .cancelled)
                return
            }
            if cachePolicy == .standard, var load = inFlight[key] {
                if RemoteImageDiagnosticsSettings.isRecordingEnabled { inFlightReuseCount += 1 }
                load.waiters[waiterID] = ImageLoadWaiter(priority: priority, continuation: continuation)
                if priority == .visible, load.priority == .prefetch {
                    load.priority = .visible
                    load.priorityHandle?.promote(to: priority.networkTaskPriority)
                    ResourceLoadingDiagnostics.shared.record(.visibleImagePromoted)
                }
                inFlight[key] = load
                diskRequests[key]?.lastAccessedAt = Date()
                return
            }
            inFlight[key] = makeLoadTask(key: key, url: url, originalURL: originalURL, scale: scale,
                targetPixelSize: targetPixelSize, cachePolicy: cachePolicy, priority: priority,
                decodePolicy: decodePolicy, initialWaiterID: waiterID, initialContinuation: continuation)
        }
        assertIsolated()
        return result
    }
    private func cancelWaiter(_ waiterID: UUID, for key: ImageCacheKey) {
        guard var load = inFlight[key], let waiter = load.waiters.removeValue(forKey: waiterID) else { return }
        if load.waiters.isEmpty {
            inFlight[key] = nil
            diskRequests[key] = nil
            load.task.cancel()
        } else {
            let remainingPriority: RemoteImageLoadPriority =
                load.waiters.values.contains { $0.priority == .visible } ? .visible : .prefetch
            if load.priority != remainingPriority {
                load.priority = remainingPriority
                load.priorityHandle?.setPriority(remainingPriority.networkTaskPriority)
            }
            inFlight[key] = load
        }
        waiter.continuation.resume(returning: .cancelled)
    }
    private func finish(key: ImageCacheKey, loadID: UUID, result: ImageTaskResult) {
        guard let load = inFlight[key], load.id == loadID else { return }
        inFlight[key] = nil
        switch result {
        case .image(let image, let sourcePixelSize):
            failedLoads[key] = nil
            decodedMemoryStore.store(image, forCacheKey: key.stringKey, identity: key.identity,
                sourcePixelSize: sourcePixelSize)
            if RemoteImageDiagnosticsSettings.isRecordingEnabled { stores += 1 }
            scheduleDiskTrimIfNeeded()
            ResourceCacheAutoTrim.schedule()
        case .cancelled:
            diskRequests[key] = nil
            failedLoads[key] = nil
        case .failed(let formatUnsupported):
            diskRequests[key] = nil
            if !formatUnsupported { failedLoads[key] = Date() }
        }
        for waiter in load.waiters.values { waiter.continuation.resume(returning: result) }
    }
    private func prefetchOne(_ source: RemoteImageSource, scale: CGFloat, targetPixelSize: Int?,
        decodePolicy: RemoteImageDecodePolicy) async {
        guard !Task.isCancelled else { return }
        for url in source.urls {
            if await load(url: url, scale: scale, targetPixelSize: targetPixelSize, cachePolicy: .standard,
                priority: .prefetch, decodePolicy: decodePolicy) != nil
            { return }
        }
    }
    private func makeLoadTask(key: ImageCacheKey, url: URL, originalURL: URL, scale: CGFloat, targetPixelSize: Int?,
        cachePolicy: RemoteImageCachePolicy, priority: RemoteImageLoadPriority, decodePolicy: RemoteImageDecodePolicy,
        initialWaiterID: UUID, initialContinuation: CheckedContinuation<ImageTaskResult, Never>) -> InFlightImageLoad {
        let session = session
        let fastDiskCache = fastDiskCache
        let effectiveTargetPixelSize = effectiveTargetPixelSize(
            targetPixelSize, scale: scale, decodePolicy: decodePolicy)
        let isAVIFThumbnail = url.absoluteString.biliResizeWebPFallbackURLString() != nil
        var request = URLRequest(url: url)
        request.cachePolicy = cachePolicy.requestCachePolicy
        for (headerKey, headerValue) in BiliURLSessionFactory.imageHeaders() {
            request.setValue(headerValue, forHTTPHeaderField: headerKey)
        }
        let retryPolicy: BiliNetworkRetryPolicy =
            RemoteImageCDNFailoverPolicy.isEligible(url) ? .imageFailover : .image
        if cachePolicy == .standard { recordDiskRequest(key: key, request: request) }
        if RemoteImageDiagnosticsSettings.isRecordingEnabled { loadTaskCount += 1 }
        let loadID = UUID()
        let networkPriority = priority.networkTaskPriority
        let priorityHandle = BiliNetworkTaskPriorityHandle(priority: networkPriority)
        let identity = key.identity
        let task = Task.detached(priority: priority.taskPriority) { [weak self] in
            let result: ImageTaskResult = await {
                guard !Task.isCancelled else {
                    RemoteImageCDNHealthMemory.shared.recordCancellation(for: url)
                    return .cancelled
                }
                if cachePolicy == .standard, let diskFileURL = fastDiskCache?.existingFileURL(forIdentity: identity) {
                    if let decoded = await RemoteImageDecodePool.readAndDecodeFromDisk(
                        fileURL: diskFileURL, scale: scale, targetPixelSize: effectiveTargetPixelSize,
                        priority: priority)
                    {
                        return .image(decoded.image, sourcePixelSize: decoded.sourcePixelSize)
                    }
                    guard !Task.isCancelled else { return .cancelled }
                }
                RemoteImageCDNHealthMemory.shared.recordRequest(for: url, originalURL: originalURL)
                do {
                    let (data, response) = try await BiliNetworkRetry.data(
                        session: session, request: request, priority: networkPriority, priorityHandle: priorityHandle,
                        policy: retryPolicy)
                    guard !Task.isCancelled else {
                        RemoteImageCDNHealthMemory.shared.recordCancellation(for: url)
                        return .cancelled
                    }
                    guard let response = response as? HTTPURLResponse else {
                        RemoteImageCDNHealthMemory.shared.recordOtherFailure(for: url)
                        return .failed(formatUnsupported: false)
                    }
                    guard (200..<300).contains(response.statusCode) else {
                        if isAVIFThumbnail && [400, 404, 415, 422].contains(response.statusCode) {
                            return .failed(formatUnsupported: true)
                        }
                        if RemoteImageCDNFailoverPolicy.shouldDemote(statusCode: response.statusCode) {
                            RemoteImageCDNHealthMemory.shared.recordTransientFailure(for: url)
                        } else { RemoteImageCDNHealthMemory.shared.recordHTTPFailure(for: url) }
                        return .failed(formatUnsupported: false)
                    }
                    RemoteImageCDNHealthMemory.shared.recordSuccess(for: url)
                    guard let decoded = await RemoteImageDecodePool.decode(
                        data: data, scale: scale, targetPixelSize: effectiveTargetPixelSize, priority: priority)
                    else {
                        guard !Task.isCancelled else {
                            RemoteImageCDNHealthMemory.shared.recordCancellation(for: url)
                            return .cancelled
                        }
                        if isAVIFThumbnail { return .failed(formatUnsupported: true) }
                        RemoteImageCDNHealthMemory.shared.recordDecodeFailure(for: url)
                        return .failed(formatUnsupported: false)
                    }
                    if cachePolicy == .standard { fastDiskCache?.store(data, forIdentity: identity) }
                    return .image(decoded.image, sourcePixelSize: decoded.sourcePixelSize)
                } catch {
                    if Task.isCancelled || (error as? URLError)?.code == .cancelled {
                        RemoteImageCDNHealthMemory.shared.recordCancellation(for: url)
                        return .cancelled
                    } else if RemoteImageCDNFailoverPolicy.shouldDemote(error: error) {
                        RemoteImageCDNHealthMemory.shared.recordTransientFailure(for: url)
                    } else { RemoteImageCDNHealthMemory.shared.recordOtherFailure(for: url) }
                    return .failed(formatUnsupported: false)
                }
            }()
            await self?.finish(key: key, loadID: loadID, result: result)
        }
        return InFlightImageLoad(id: loadID, task: task, priorityHandle: priorityHandle, priority: priority,
            waiters: [initialWaiterID: ImageLoadWaiter(priority: priority, continuation: initialContinuation)])
    }
    private func cacheKey(for url: URL, scale: CGFloat, targetPixelSize: Int?,
        decodePolicy: RemoteImageDecodePolicy = .standard) -> ImageCacheKey {
        ImageCacheKey(identity: url.absoluteString.biliImageCacheIdentityURLString(),
            targetPixelSize: effectiveTargetPixelSize(targetPixelSize, scale: scale, decodePolicy: decodePolicy))
    }
    private func cachedImage(for url: URL, scale: CGFloat, targetPixelSize: Int?,
        decodePolicy: RemoteImageDecodePolicy = .standard) -> UIImage? {
        decodedMemoryStore.image(
            for: url, scale: scale, targetPixelSize: targetPixelSize, decodePolicy: decodePolicy
        )
    }
    private func imageCandidateURLs(for url: URL) -> [URL] {
        RemoteImageCDNHealthMemory.shared.orderedCandidates(for: [url])
    }
    private func isTemporarilyFailed(_ key: ImageCacheKey) -> Bool {
        guard let failedAt = failedLoads[key] else { return false }
        if Date().timeIntervalSince(failedAt) < failedLoadTTL { return true }
        failedLoads[key] = nil
        return false
    }
    private func applyAdaptiveBudgetIfNeeded() {
        RemoteImageDecodePool.applyAdaptiveEnvironment(PlaybackEnvironment.current)
        let budget = RemoteImageAdaptiveBudget.current
        guard appliedBudget != budget else { return }
        appliedBudget = budget
        decodedMemoryStore.applyLimits(countLimit: budget.memoryEntryLimit, costLimit: budget.memoryCostLimit)
        fastDiskCache?.updateCapacity(budget.diskCapacity)
        BiliURLSessionFactory.imageURLCache.memoryCapacity = budget.urlCacheMemoryCapacity
        BiliURLSessionFactory.imageURLCache.diskCapacity = budget.diskCapacity
        if budget.trimsMemoryImmediately { clearMemoryCache(cancelInFlight: false) }
        trimDiskCacheIfNeeded(budget: budget)
    }
    private func scheduleDiskTrimIfNeeded() {
        guard diskTrimTask == nil else { return }
        diskTrimTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: self.diskTrimDelayNanoseconds)
            guard !Task.isCancelled else { return }
            await self.performScheduledDiskTrim()
        }
    }
    private func performScheduledDiskTrim() {
        diskTrimTask = nil
        applyAdaptiveBudgetIfNeeded()
        trimDiskCacheIfNeeded(budget: appliedBudget ?? RemoteImageAdaptiveBudget.current)
    }
    private func trimDiskCacheIfNeeded(budget: RemoteImageAdaptiveBudget) {
        if budget.trimsDiskWhenOverBudget, let fastDiskCache,
            fastDiskCache.currentDiskUsage > budget.diskCapacity + budget.diskTrimSlackBytes
        {
            fastDiskCache.trim(to: max(0, budget.diskCapacity - budget.diskTrimSlackBytes / 2))
        }
        guard budget.trimsDiskWhenOverBudget,
            BiliURLSessionFactory.imageURLCache.currentDiskUsage > budget.diskCapacity + budget.diskTrimSlackBytes
        else { return }
        let targetUsage = max(0, budget.diskCapacity - budget.diskTrimSlackBytes / 2)
        for key in diskRequests.sorted(by: { $0.value.lastAccessedAt < $1.value.lastAccessedAt }).map(\.key) {
            guard BiliURLSessionFactory.imageURLCache.currentDiskUsage > targetUsage else { return }
            guard let entry = diskRequests.removeValue(forKey: key) else { continue }
            BiliURLSessionFactory.imageURLCache.removeCachedResponse(for: entry.request)
            if RemoteImageDiagnosticsSettings.isRecordingEnabled { evictions += 1 }
        }
        guard BiliURLSessionFactory.imageURLCache.currentDiskUsage > budget.diskCapacity + budget.diskTrimSlackBytes
        else { return }
        BiliURLSessionFactory.imageURLCache.removeAllCachedResponses()
        if RemoteImageDiagnosticsSettings.isRecordingEnabled { evictions += diskRequests.count }
        diskRequests.removeAll()
    }
    private func recordDiskRequest(key: ImageCacheKey, request: URLRequest) {
        diskRequests[key] = DiskRequestEntry(request: request, lastAccessedAt: Date())
        if diskRequests.count > 2_400 {
            for oldKey in diskRequests.sorted(by: { $0.value.lastAccessedAt < $1.value.lastAccessedAt })
                .prefix(diskRequests.count - 1_800).map(\.key) { diskRequests.removeValue(forKey: oldKey) }
        }
    }
    private func effectiveTargetPixelSize(_ targetPixelSize: Int?, scale: CGFloat,
        decodePolicy: RemoteImageDecodePolicy = .standard) -> Int {
        RemoteImageDecodeSizing.effectiveTargetPixelSize(
            targetPixelSize, scale: scale, policy: decodePolicy, environment: PlaybackEnvironment.current)
    }
}

nonisolated private struct RemoteImagePrefetchBudget: Sendable {
    let maximumURLs, maximumConcurrentLoads: Int
    nonisolated static var current: RemoteImagePrefetchBudget {
        let env = PlaybackEnvironment.current
        if env.isLowPowerModeEnabled || env.isThermallyConstrained {
            return RemoteImagePrefetchBudget(maximumURLs: 4, maximumConcurrentLoads: 1)
        }
        return (env.networkClass == .wifi || env.networkClass == .unknown)
            ? RemoteImagePrefetchBudget(maximumURLs: 16, maximumConcurrentLoads: 6)
            : RemoteImagePrefetchBudget(maximumURLs: 8, maximumConcurrentLoads: 3)
    }
}

nonisolated private struct RemoteImageAdaptiveBudget: Equatable, Sendable {
    let memoryEntryLimit, memoryCostLimit, urlCacheMemoryCapacity, diskCapacity, diskTrimSlackBytes: Int
    let trimsMemoryImmediately, trimsDiskWhenOverBudget: Bool
    nonisolated static var current: RemoteImageAdaptiveBudget {
        let env = PlaybackEnvironment.current
        if env.isLowPowerModeEnabled || env.isThermallyConstrained {
            return RemoteImageAdaptiveBudget(memoryEntryLimit: 160, memoryCostLimit: 28 * 1024 * 1024,
                urlCacheMemoryCapacity: 12 * 1024 * 1024, diskCapacity: 192 * 1024 * 1024,
                diskTrimSlackBytes: 24 * 1024 * 1024, trimsMemoryImmediately: true, trimsDiskWhenOverBudget: true)
        }
        return (env.networkClass == .wifi || env.networkClass == .unknown)
            ? RemoteImageAdaptiveBudget(memoryEntryLimit: 420, memoryCostLimit: 72 * 1024 * 1024,
                urlCacheMemoryCapacity: 32 * 1024 * 1024, diskCapacity: 512 * 1024 * 1024,
                diskTrimSlackBytes: 64 * 1024 * 1024, trimsMemoryImmediately: false, trimsDiskWhenOverBudget: true)
            : RemoteImageAdaptiveBudget(memoryEntryLimit: 240, memoryCostLimit: 40 * 1024 * 1024,
                urlCacheMemoryCapacity: 18 * 1024 * 1024, diskCapacity: 256 * 1024 * 1024,
                diskTrimSlackBytes: 32 * 1024 * 1024, trimsMemoryImmediately: false, trimsDiskWhenOverBudget: true)
    }
}

nonisolated private struct ImageCacheKey: Hashable, Sendable {
    let identity: String
    let targetPixelSize: Int?
    nonisolated var stringKey: String { "\(identity)#px=\(targetPixelSize ?? 0)" }
    nonisolated var nsKey: NSURL {
        let cacheString = stringKey
        return NSURL(string: cacheString) ?? NSURL(fileURLWithPath: cacheString)
    }
}

private struct DiskRequestEntry {
    let request: URLRequest
    var lastAccessedAt: Date
}

extension UIImage {
    private nonisolated static func pixelSize(of source: CGImageSource) -> CGSize? {
        guard let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = props[kCGImagePropertyPixelWidth] as? NSNumber,
            let height = props[kCGImagePropertyPixelHeight] as? NSNumber,
            width.doubleValue > 0, height.doubleValue > 0
        else { return nil }
        return CGSize(width: width.doubleValue, height: height.doubleValue)
    }
    nonisolated static func sourcePixelSize(data: Data) -> CGSize? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap(pixelSize(of:))
    }
    nonisolated static func downsampledImageWithSourcePixelSize(data: Data, scale: CGFloat, targetPixelSize: Int?) -> (
        image: UIImage, sourcePixelSize: CGSize?, didDecodeImmediately: Bool)? {
        let options: [CFString: Any] = [kCGImageSourceShouldCache: false, kCGImageSourceShouldCacheImmediately: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, options as CFDictionary) else {
            return UIImage(data: data, scale: scale).map { ($0, nil, false) }
        }
        let sourceSize = pixelSize(of: source)
        let thumbnailOptions: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(96, targetPixelSize ?? Int(1200 * max(scale, 1)))]
        if let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary) {
            return (UIImage(cgImage: cgImage, scale: scale, orientation: .up), sourceSize, true)
        }
        return UIImage(data: data, scale: scale).map { ($0, sourceSize, false) }
    }
    nonisolated static func downsampledImage(data: Data, scale: CGFloat, targetPixelSize: Int?) -> UIImage? {
        downsampledImageWithSourcePixelSize(data: data, scale: scale, targetPixelSize: targetPixelSize)?.image
    }
    nonisolated var memoryCost: Int { cgImage.map { max($0.bytesPerRow * $0.height, 1) } ?? 1 }
    nonisolated var hasAlphaChannel: Bool {
        guard let cgImage else { return false }
        switch cgImage.alphaInfo {
        case .first, .last, .premultipliedFirst, .premultipliedLast, .alphaOnly: return true
        case .none, .noneSkipFirst, .noneSkipLast: return false
        @unknown default: return false
        }
    }
}

nonisolated enum RemoteImageDiagnosticsSettings {
    static let storageKey = "cc.bili.display.remoteImageDiagnosticsEnabled.v1"
    static let defaultIsEnabled = false
    static func isEnabled(in userDefaults: UserDefaults = .standard) -> Bool {
        userDefaults.object(forKey: storageKey) as? Bool ?? defaultIsEnabled
    }
    static var isRecordingEnabled: Bool { RemoteImageDiagnosticsRuntime.shared.isEnabled }
    static func setEnabled(_ isEnabled: Bool, in userDefaults: UserDefaults = .standard) {
        userDefaults.set(isEnabled, forKey: storageKey)
        if userDefaults === UserDefaults.standard { RemoteImageDiagnosticsRuntime.shared.setEnabled(isEnabled) }
    }
}

nonisolated final class RemoteImageDiagnosticsRuntime: @unchecked Sendable {
    static let shared = RemoteImageDiagnosticsRuntime()
    private let lock = NSLock()
    private var enabled = RemoteImageDiagnosticsSettings.isEnabled()
    var isEnabled: Bool { lock.withLock { enabled } }
    func setEnabled(_ isEnabled: Bool) { lock.withLock { enabled = isEnabled } }
}

nonisolated enum RemoteImageCDNFailoverPolicy {
    static let failureTTL: TimeInterval = 30
    static let failureThreshold = 2
    static let interchangeableHosts = ["i0.hdslb.com", "i1.hdslb.com", "i2.hdslb.com"]
    static func isEligible(_ url: URL) -> Bool {
        guard let host = url.host else { return false }
        if host == "i0.hdslb.com" || host == "i1.hdslb.com" || host == "i2.hdslb.com" { return true }
        return interchangeableHosts.contains(host.lowercased())
    }
    static func candidateURLs(for url: URL) -> [URL] {
        let raw = url.absoluteString
        if url.port == nil, url.user == nil, url.password == nil,
            raw.hasPrefix("https://i"), raw.utf8.count >= 20
        {
            let restStart = raw.index(raw.startIndex, offsetBy: 20)
            let hostSlice = raw[raw.index(raw.startIndex, offsetBy: 8)..<restStart]
            if (hostSlice == "i0.hdslb.com" || hostSlice == "i1.hdslb.com" || hostSlice == "i2.hdslb.com"),
                restStart == raw.endIndex || raw[restStart] == "/" || raw[restStart] == "?" || raw[restStart] == "#"
            {
                let rest = raw[restStart...]
                var result: [URL] = []
                result.reserveCapacity(3)
                for host in interchangeableHosts {
                    if host == hostSlice {
                        result.append(url)
                    } else if let candidate = URL(string: "https://\(host)\(rest)") {
                        result.append(candidate)
                    }
                }
                return result
            }
        }
        guard let sourceHost = url.host?.lowercased(), interchangeableHosts.contains(sourceHost) else { return [url] }
        return interchangeableHosts.compactMap { host in
            guard host != sourceHost else { return url }
            var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            components?.host = host
            return components?.url
        }
    }
    static func shouldDemote(statusCode: Int) -> Bool {
        BiliNetworkRetryPolicy.image.shouldRetry(statusCode: statusCode)
    }
    static func shouldDemote(error: Error) -> Bool {
        guard !(error is CancellationError), let urlError = error as? URLError else { return false }
        switch urlError.code {
        case .timedOut, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .networkConnectionLost,
            .cannotLoadFromNetwork, .badServerResponse, .resourceUnavailable:
            return true
        default: return false
        }
    }
}

nonisolated struct RemoteImageCDNHostDiagnostics: Sendable, Equatable, Identifiable {
    let host: String
    let requestCount, successCount, transientFailureCount, httpFailureCount, decodeFailureCount, otherFailureCount: Int
    let cancellationCount: Int
    var id: String { host }
}

nonisolated struct RemoteImageCDNDegradedHost: Sendable, Equatable, Identifiable {
    let host: String
    let remainingTime: TimeInterval
    var id: String { host }
}

nonisolated struct RemoteImageCDNDiagnosticsSnapshot: Sendable, Equatable {
    let requestCount, successCount, transientFailureCount, httpFailureCount, decodeFailureCount, otherFailureCount: Int
    let cancellationCount, automaticSwitchCount: Int
    let hosts: [RemoteImageCDNHostDiagnostics]
    let degradedHosts: [RemoteImageCDNDegradedHost]
}

nonisolated final class RemoteImageCDNHealthMemory: @unchecked Sendable {
    static let shared = RemoteImageCDNHealthMemory()
    private struct HostCounters {
        var requestCount = 0, successCount = 0, transientFailureCount = 0, httpFailureCount = 0
        var decodeFailureCount = 0, otherFailureCount = 0, cancellationCount = 0
    }
    private let lock = NSLock()
    private let failureTTL: TimeInterval
    private let failureThreshold: Int
    private var unhealthyUntilByHost: [String: Date] = [:]
    private var consecutiveFailuresByHost: [String: (count: Int, lastAt: Date)] = [:]
    private var totals = HostCounters()
    private var automaticSwitchCount = 0
    private var countersByHost: [String: HostCounters] = [:]
    init(failureTTL: TimeInterval = RemoteImageCDNFailoverPolicy.failureTTL,
        failureThreshold: Int = RemoteImageCDNFailoverPolicy.failureThreshold) {
        self.failureTTL = max(failureTTL, 1)
        self.failureThreshold = max(failureThreshold, 1)
    }
    func orderedCandidates(for urls: [URL], now: Date = Date()) -> [URL] {
        let candidates = urls.removingDuplicates().flatMap(RemoteImageCDNFailoverPolicy.candidateURLs)
            .removingDuplicates()
        let unhealthyHosts = lock.withLock { () -> Set<String> in
            unhealthyUntilByHost = unhealthyUntilByHost.filter { $0.value > now }
            return Set(unhealthyUntilByHost.keys)
        }
        guard !unhealthyHosts.isEmpty else { return candidates }
        let isUnhealthy: (URL) -> Bool = { $0.host.map { unhealthyHosts.contains($0.lowercased()) } ?? false }
        return candidates.filter { !isUnhealthy($0) } + candidates.filter(isUnhealthy)
    }
    func recordRequest(for url: URL, originalURL: URL) {
        guard RemoteImageCDNFailoverPolicy.isEligible(url), let host = url.host?.lowercased(),
            RemoteImageDiagnosticsSettings.isRecordingEnabled
        else { return }
        let originalHost = originalURL.host?.lowercased()
        lock.withLock {
            totals.requestCount += 1
            countersByHost[host, default: HostCounters()].requestCount += 1
            if RemoteImageCDNFailoverPolicy.isEligible(originalURL), originalHost != host { automaticSwitchCount += 1 }
        }
    }
    func recordTransientFailure(for url: URL, now: Date = Date()) {
        guard RemoteImageCDNFailoverPolicy.isEligible(url), let host = url.host?.lowercased() else { return }
        lock.withLock {
            if RemoteImageDiagnosticsSettings.isRecordingEnabled {
                totals.transientFailureCount += 1
                countersByHost[host, default: HostCounters()].transientFailureCount += 1
            }
            let previous = consecutiveFailuresByHost[host]
            let nextCount =
                (previous.map { now.timeIntervalSince($0.lastAt) <= failureTTL } ?? false) ? (previous?.count
                    ?? 0) + 1 : 1
            if nextCount >= failureThreshold {
                unhealthyUntilByHost[host] = now.addingTimeInterval(failureTTL)
                consecutiveFailuresByHost[host] = nil
            } else { consecutiveFailuresByHost[host] = (count: nextCount, lastAt: now) }
        }
    }
    func recordHTTPFailure(for url: URL) { recordCounter(for: url, \.httpFailureCount) }
    func recordDecodeFailure(for url: URL) { recordCounter(for: url, \.decodeFailureCount) }
    func recordOtherFailure(for url: URL) { recordCounter(for: url, \.otherFailureCount) }
    func recordCancellation(for url: URL) { recordCounter(for: url, \.cancellationCount) }
    func recordSuccess(for url: URL) {
        guard RemoteImageCDNFailoverPolicy.isEligible(url), let host = url.host?.lowercased() else { return }
        lock.withLock {
            if RemoteImageDiagnosticsSettings.isRecordingEnabled {
                totals.successCount += 1
                countersByHost[host, default: HostCounters()].successCount += 1
            }
            unhealthyUntilByHost[host] = nil
            consecutiveFailuresByHost[host] = nil
        }
    }
    func diagnostics(now: Date = Date()) -> RemoteImageCDNDiagnosticsSnapshot {
        lock.withLock {
            unhealthyUntilByHost = unhealthyUntilByHost.filter { $0.value > now }
            let hosts = RemoteImageCDNFailoverPolicy.interchangeableHosts.map { host in
                let c = countersByHost[host, default: HostCounters()]
                return RemoteImageCDNHostDiagnostics(host: host, requestCount: c.requestCount,
                    successCount: c.successCount, transientFailureCount: c.transientFailureCount,
                    httpFailureCount: c.httpFailureCount, decodeFailureCount: c.decodeFailureCount,
                    otherFailureCount: c.otherFailureCount, cancellationCount: c.cancellationCount)
            }
            let degradedHosts = RemoteImageCDNFailoverPolicy.interchangeableHosts.compactMap { host in
                unhealthyUntilByHost[host].map {
                    RemoteImageCDNDegradedHost(host: host, remainingTime: max(0, $0.timeIntervalSince(now)))
                }
            }
            return RemoteImageCDNDiagnosticsSnapshot(requestCount: totals.requestCount,
                successCount: totals.successCount, transientFailureCount: totals.transientFailureCount,
                httpFailureCount: totals.httpFailureCount, decodeFailureCount: totals.decodeFailureCount,
                otherFailureCount: totals.otherFailureCount, cancellationCount: totals.cancellationCount,
                automaticSwitchCount: automaticSwitchCount, hosts: hosts, degradedHosts: degradedHosts)
        }
    }
    func resetDiagnostics() {
        lock.withLock {
            totals = HostCounters()
            automaticSwitchCount = 0
            countersByHost.removeAll()
        }
    }
    func reset() {
        lock.withLock {
            unhealthyUntilByHost.removeAll()
            consecutiveFailuresByHost.removeAll()
        }
    }
    private func recordCounter(for url: URL, _ keyPath: WritableKeyPath<HostCounters, Int>) {
        guard RemoteImageCDNFailoverPolicy.isEligible(url), let host = url.host?.lowercased(),
            RemoteImageDiagnosticsSettings.isRecordingEnabled
        else { return }
        lock.withLock {
            totals[keyPath: keyPath] += 1
            countersByHost[host, default: HostCounters()][keyPath: keyPath] += 1
        }
    }
}

nonisolated enum RemoteImageDecodePolicy: Hashable, Sendable {
    case standard, highQualityViewer
}

nonisolated enum RemoteImageDecodeSizing {
    static let highQualityViewerMaximumPixelSize = 16_000
    static func effectiveTargetPixelSize(_ targetPixelSize: Int?, scale: CGFloat, policy: RemoteImageDecodePolicy,
        environment: PlaybackEnvironment) -> Int {
        let requested = targetPixelSize ?? Int((1_200 * max(scale, 1)).rounded(.up))
        if policy == .highQualityViewer { return max(96, min(requested, highQualityViewerMaximumPixelSize)) }
        let constrained = environment.isLowPowerModeEnabled || environment.isThermallyConstrained
        let wifiOrUnknown = environment.networkClass == .wifi || environment.networkClass == .unknown
        let maximumPixelSize = targetPixelSize == nil ? (constrained ? 640 : (wifiOrUnknown ? 1_280 : 760))
            : (constrained ? 960 : (wifiOrUnknown ? 2_600 : 1_024))
        return max(96, min(requested, maximumPixelSize))
    }
}

enum FastScrollImageLoadSuppression { static let resumeDelayNanoseconds: UInt64 = 40_000_000 }

enum FastScrollImageLoadSuppressionPolicy {
    nonisolated static func suppressesNetworkLoads(phase: ScrollPhase) -> Bool {
        phase == .interacting || phase == .decelerating
    }
    nonisolated static func shouldWaitForNetwork(hasCachedImage: Bool, suppressionActive: Bool) -> Bool {
        !hasCachedImage && suppressionActive
    }
}

nonisolated struct RemoteImageScrollLoadSuppressionStatistics: Sendable, Equatable {
    let visibleBypassCount, deferredPrefetchCount, activeScopeCount: Int
    static let empty = RemoteImageScrollLoadSuppressionStatistics(
        visibleBypassCount: 0, deferredPrefetchCount: 0, activeScopeCount: 0)
}

actor RemoteImageLoadSuppressionGate {
    static let shared = RemoteImageLoadSuppressionGate()
    private var activeScopes = Set<UUID>()
    private var waiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    private var visibleBypassCount = 0
    private var deferredPrefetchCount = 0
    func setSuppressed(_ isSuppressed: Bool, for scopeID: UUID) {
        if isSuppressed {
            activeScopes.insert(scopeID)
        } else {
            activeScopes.remove(scopeID)
            resumeWaitersIfAllowed()
        }
    }
    func waitUntilAllowed(priority: RemoteImageLoadPriority = .prefetch, hasCachedImage: Bool = false) async {
        guard !hasCachedImage else { return }
        if priority == .visible {
            if RemoteImageDiagnosticsSettings.isRecordingEnabled, !activeScopes.isEmpty { visibleBypassCount += 1 }
            return
        }
        guard FastScrollImageLoadSuppressionPolicy.shouldWaitForNetwork(
            hasCachedImage: hasCachedImage, suppressionActive: !activeScopes.isEmpty)
        else { return }
        if RemoteImageDiagnosticsSettings.isRecordingEnabled { deferredPrefetchCount += 1 }
        let waiterID = UUID()
        await withTaskCancellationHandler {
            await self.awaitUnsuppressedWaiter(id: waiterID)
        } onCancel: {
            Task { await self.cancelWaiter(waiterID) }
        }
        assertIsolated()
    }
    @inline(never) private func awaitUnsuppressedWaiter(id waiterID: UUID) async {
        await withCheckedContinuation { continuation in
            assertIsolated()
            guard !activeScopes.isEmpty, !Task.isCancelled else {
                continuation.resume()
                return
            }
            waiters[waiterID] = continuation
        }
        assertIsolated()
    }
    #if DEBUG
        func waiterCountForTesting() -> Int { waiters.count }
    #endif
    func statistics() -> RemoteImageScrollLoadSuppressionStatistics {
        RemoteImageScrollLoadSuppressionStatistics(visibleBypassCount: visibleBypassCount,
            deferredPrefetchCount: deferredPrefetchCount, activeScopeCount: activeScopes.count)
    }
    func resetDiagnostics() {
        visibleBypassCount = 0
        deferredPrefetchCount = 0
    }
    private func cancelWaiter(_ waiterID: UUID) { waiters.removeValue(forKey: waiterID)?.resume() }
    private func resumeWaitersIfAllowed() {
        guard activeScopes.isEmpty else { return }
        let continuations = Array(waiters.values)
        waiters.removeAll()
        continuations.forEach { $0.resume() }
    }
}

private struct FastScrollImageLoadSuppressionModifier: ViewModifier {
    @State private var phase: ScrollPhase = .idle
    @State private var scopeID = UUID()
    func body(content: Content) -> some View {
        content.onScrollPhaseChange { _, newPhase in phase = newPhase }.task(id: suppressesNetworkLoads ? 1 : 2) {
            await updateGate()
        }.onDisappear {
            let scopeID = scopeID
            Task { await RemoteImageLoadSuppressionGate.shared.setSuppressed(false, for: scopeID) }
        }
    }
    private var suppressesNetworkLoads: Bool {
        FastScrollImageLoadSuppressionPolicy.suppressesNetworkLoads(phase: phase)
    }
    private func updateGate() async {
        if suppressesNetworkLoads {
            guard !Task.isCancelled else { return }
            await RemoteImageLoadSuppressionGate.shared.setSuppressed(true, for: scopeID)
            return
        }
        do { try await Task.sleep(nanoseconds: FastScrollImageLoadSuppression.resumeDelayNanoseconds) } catch { return }
        guard !Task.isCancelled else { return }
        await RemoteImageLoadSuppressionGate.shared.setSuppressed(false, for: scopeID)
    }
}

extension View {
    func defersRemoteImageLoadsDuringFastScroll() -> some View { modifier(FastScrollImageLoadSuppressionModifier()) }
}
