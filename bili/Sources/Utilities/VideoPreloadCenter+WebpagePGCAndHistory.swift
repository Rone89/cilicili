import Foundation
import OSLog
import QuartzCore
import os

extension VideoPreloadCenter {
    func preloadWebPagePlayInfo(bvid: String, api: BiliAPIClient, preferredQuality: Int?,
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
    func storeCachedBVIDPlayInfoSynchronouslyIfAvailable(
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
    func storeBVIDPlayInfoIfAvailable(bvid: String, cid: Int, page: Int?, preferredQuality: Int?,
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
    nonisolated static func effectiveStartupQuality(_ preferredQuality: Int?) -> Int? {
        preferredQuality ?? LibraryStore.defaultPreferredVideoQuality
    }
    func storeBVIDPlayInfoDataIfNeeded(_ data: PlayURLData, bvid: String, cid: Int, page: Int?,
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
    func cachedOrPendingBVIDPlayInfo(for bvid: String, preferredQuality: Int?,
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
    func finishCloudHistoryPrefetch(aid: Int, progress: VideoHistoryProgress?) {
        cloudHistoryTasks[aid] = nil
        guard let progress else { return }
        cloudHistoryResults[aid] = CachedCloudHistoryProgress(data: progress, at: CACurrentMediaTime())
        if cloudHistoryResults.count > maxCloudHistoryResultCount,
            let oldest = cloudHistoryResults.min(by: { $0.value.at < $1.value.at }) {
            cloudHistoryResults[oldest.key] = nil
        }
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
    func pgcSeasonCacheKey(seasonID: Int?, epID: Int?) -> String {
        "s:\(seasonID ?? 0)|e:\(epID ?? 0)"
    }
    func trimExpiredPgcSeasons() {
        let now = CACurrentMediaTime()
        pgcSeasonCache = pgcSeasonCache.filter { $0.value.expiresAt > now }
    }
    func storePgcSeason(_ season: PgcSeasonInfo, key: String) {
        let expiresAt = CACurrentMediaTime() + pgcSeasonCacheTTL
        pgcSeasonCache[key] = CachedPgcSeason(season: season, expiresAt: expiresAt)
        if pgcSeasonCache.count > maxPgcSeasonCacheCount,
            let oldest = pgcSeasonCache.min(by: { $0.value.expiresAt < $1.value.expiresAt })
        {
            pgcSeasonCache[oldest.key] = nil
        }
    }
}
