import Foundation
import OSLog
import QuartzCore
import os

extension VideoPreloadCenter {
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
    @discardableResult func preloadPlayURL(bvid: String, cid: Int, page: Int?, preferredQuality: Int? = nil,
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
    func preloadPlayURLAfterDetail(_ detailTask: Task<VideoItem, Error>, api: BiliAPIClient,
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
    func cachedDetail(for bvid: String) -> VideoItem? {
        trimExpiredDetails()
        return detailCache[bvid]?.detail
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
    func matchingPendingPlayURLTask(bvid: String, cid: Int, page: Int?, preferredQuality: Int?) -> Task<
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
}
