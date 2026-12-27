import Foundation
import OSLog
import QuartzCore
import os

extension VideoPreloadCenter {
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
    func observePromotedRelatedStartupPackageWarmup(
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
    func recordRelatedStartupPackageMetric(bvid: String,
        disposition: RelatedPlaybackStartupPackageWarmupDisposition, isReady: Bool) async {
        await PlayerMetricsLog.record(
            .manifestStage, metricsID: bvid, message: RelatedPlaybackStartupPackageWarmupPolicy.diagnosticMessage(
                event: isReady ? "ready" : "cancelled", targetBVID: bvid, result: disposition.rawValue,
                packageState: (isReady ? VideoStartupPackageWarmupWaitResult.ready : .missing).rawValue))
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
    nonisolated static func limitedRelatedVideos(_ videos: [VideoItem], limit: Int?) -> [VideoItem] {
        guard let limit else { return videos }
        return limit > 0 ? Array(videos.prefix(limit)) : []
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
        func relatedRowPrefetchClickSummary(attempt: RelatedRowPlayURLPrefetchAttempt, state: String,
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
        func beginRelatedRowPlayURLPrefetchAttempt(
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
        func updateRelatedRowPlayURLPrefetchAttempt(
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
        func recordRelatedRowPrefetchEvent(id: String, bvid: String, cid: Int?, preferredQuality: Int?,
            state: String, reason: String? = nil, preloadSource: String = "relatedRow") {
            PlayerMetricsLog.diagnostic(
                [
                    "event=relatedPlayURLPrefetch", "traceID=\(id)", "metricsID=\(bvid)", "cid=\(cid ?? 0)",
                    "q=\(preferredQuality ?? 0)", "preloadSource=\(preloadSource)",
                    "monoMs=\(String(format: "%.3f", CACurrentMediaTime() * 1_000))", "state=\(state)",
                    reason.map { "detail=\($0)" },
                ].compactMap { $0 }.joined(separator: " "))
        }
        func trimRelatedRowPlayURLPrefetchAttempts() {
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
    func finishRelated(_ bvid: String) { relatedTasks[bvid] = nil }
    func rememberRelatedCandidates(_ videos: [VideoItem], excluding bvid: String) {
        var seen = Set<String>()
        recentRelatedCandidates = Array(
            (videos.filter { !$0.bvid.isEmpty && $0.bvid != bvid } + recentRelatedCandidates)
                .filter { seen.insert($0.bvid).inserted }.prefix(24))
    }
    func trimExpiredRelated() {
        let expiry = Date().addingTimeInterval(-cachedRelatedTTL)
        relatedCache = relatedCache.filter { $0.value.date >= expiry }
        pruneRecentRelatedCandidates()
    }
    func trimRelatedCacheIfNeeded() {
        let expiry = Date().addingTimeInterval(-cachedRelatedTTL)
        Self.trimTimedMap(&relatedCache, maxCount: maxCachedRelatedCount, keep: { $0.date >= expiry }, date: \.date)
        pruneRecentRelatedCandidates()
    }
    func pruneRecentRelatedCandidates() {
        let cachedBVIDs = Set(relatedCache.values.flatMap { $0.videos.map(\.bvid) })
        recentRelatedCandidates = recentRelatedCandidates.filter { cachedBVIDs.contains($0.bvid) }
    }
}
