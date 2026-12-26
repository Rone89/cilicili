import Foundation
import os

nonisolated struct DailyPicksPipelineResult: Sendable {
    let snapshot: DailyPicksSnapshot
    let poolCache: DailyPicksDailyPoolCache
    let signalCache: DailyPicksSignalCache?
    let newlyFetchedTags: [String: [String]]
}

nonisolated struct DailyPicksPipelineTimeouts: Equatable, Sendable {
    static let standard = DailyPicksPipelineTimeouts(
        signalSourceSeconds: 4.0, candidateSourceSeconds: 5.0, tagSampleSeconds: 2.5)
    let signalSourceSeconds: TimeInterval
    let candidateSourceSeconds: TimeInterval
    let tagSampleSeconds: TimeInterval

    init(
        signalSourceSeconds: TimeInterval = 4.0,
        candidateSourceSeconds: TimeInterval = 5.0,
        tagSampleSeconds: TimeInterval = 2.5
    ) {
        self.signalSourceSeconds = signalSourceSeconds
        self.candidateSourceSeconds = candidateSourceSeconds
        self.tagSampleSeconds = tagSampleSeconds
    }
}

nonisolated private final class DailyPicksSingleResumeBox<Value: Sendable>: Sendable {
    private struct State: Sendable {
        var continuation: CheckedContinuation<Value, Never>?
        var pendingValue: Value?
        var didResume = false
    }
    private let state = OSAllocatedUnfairLock(initialState: State())

    func install(_ continuation: CheckedContinuation<Value, Never>) {
        let pending: Value? = state.withLock { s in
            if let value = s.pendingValue {
                s.didResume = true
                s.pendingValue = nil
                return value
            }
            s.continuation = continuation
            return nil
        }
        if let pending {
            continuation.resume(returning: pending)
        }
    }

    func finish(_ value: Value) -> Bool {
        let outcome: (accepted: Bool, continuation: CheckedContinuation<Value, Never>?) = state.withLock { s in
            guard !s.didResume else { return (false, nil) }
            if let continuation = s.continuation {
                s.didResume = true
                s.continuation = nil
                return (true, continuation)
            }
            guard s.pendingValue == nil else { return (false, nil) }
            s.pendingValue = value
            return (true, nil)
        }
        outcome.continuation?.resume(returning: value)
        return outcome.accepted
    }
}

nonisolated private struct DailyPicksSignalFetchOutcome: Sendable {
    let label: String
    let items: [DailyPicksSignalEntry]
    let didFail: Bool
}

nonisolated private struct DailyPicksCandidateFetchOutcome: Sendable {
    let label: String
    let items: [DailyPicksCandidate]
    let didFail: Bool
}

nonisolated private struct DailyPicksTagFetchOutcome: Sendable {
    let bvid: String
    let tags: [String]
}

nonisolated enum DailyPicksPipeline {
    /// Races an async fetch against a per-source timeout without `withTaskGroup`, returning `timeoutFallback`
    /// promptly if a slow endpoint stalls so the rest of Daily Picks renders quickly.
    private static func runWithTimeout<Result: Sendable>(
        seconds: TimeInterval,
        timeoutFallback: @autoclosure @escaping @Sendable () -> Result,
        operation: @escaping @Sendable () async -> Result
    ) async -> Result {
        guard seconds > 0 else { return await operation() }
        let box = DailyPicksSingleResumeBox<Result>()
        let workerTask = Task.detached(priority: .userInitiated) {
            let value = await operation()
            _ = box.finish(value)
        }
        let timeoutTask = Task.detached(priority: .utility) {
            try? await Task.sleep(nanoseconds: UInt64(max(seconds, 0.01) * 1_000_000_000))
            if box.finish(timeoutFallback()) {
                workerTask.cancel()
            }
        }
        return await withTaskCancellationHandler {
            let result = await withCheckedContinuation { continuation in
                box.install(continuation)
            }
            timeoutTask.cancel()
            workerTask.cancel()
            return result
        } onCancel: {
            workerTask.cancel()
            timeoutTask.cancel()
            _ = box.finish(timeoutFallback())
        }
    }

    /// Executes independent async operations concurrently using detached `Task`s instead of `withTaskGroup`,
    /// avoiding an Xcode 27 / iOS 27.1 Release WMO `swift::TaskGroup::offer` crash under default `@MainActor` isolation.
    private static func runConcurrently<Result: Sendable>(
        _ operations: [@Sendable () async -> Result]
    ) async -> [Result] {
        guard !operations.isEmpty else { return [] }
        let tasks: [Task<Result, Never>] = operations.map { operation in
            Task.detached(priority: .userInitiated) {
                await operation()
            }
        }
        return await withTaskCancellationHandler {
            var results: [Result] = []
            results.reserveCapacity(tasks.count)
            for task in tasks {
                results.append(await task.value)
            }
            return results
        } onCancel: {
            for task in tasks {
                task.cancel()
            }
        }
    }

    static func fetchAndGenerate(
        api: any DailyPicksAPIClientProtocol,
        dayKey: String,
        isSignedIn: Bool,
        accountMID: Int?,
        localWatchedBVIDs: Set<String>,
        blockedOwnerMIDs: Set<Int64>,
        negativeFeedback: DailyPicksNegativeFeedback = .empty,
        userPreferences: DailyPicksUserPreferences = .empty,
        cachedSignalCache: DailyPicksSignalCache? = nil,
        cachedStatSnapshots: [String: [DailyPicksStatSample]] = [:],
        cachedVideoTags: [String: [String]] = [:],
        excludedBVIDs: Set<String>,
        previousBatchIndex: Int,
        configuration: DailyPicksScoringConfiguration,
        timeouts: DailyPicksPipelineTimeouts = .standard,
        now: Date = Date()
    ) async throws -> DailyPicksPipelineResult {
        var signals: [DailyPicksSignalEntry] = []
        var degradedSources: [String] = []
        var resolvedSignalCache: DailyPicksSignalCache? = cachedSignalCache
        var mergedVideoTags = cachedVideoTags
        var newlyFetchedTags: [String: [String]] = [:]

        // Stage 1: Reuse fresh 6h personal signal cache if available, otherwise collect concurrently with per-source timeouts.
        if isSignedIn {
            if let cachedSignalCache,
                cachedSignalCache.isSignedIn == isSignedIn,
                cachedSignalCache.accountMID == accountMID,
                cachedSignalCache.isFresh(now: now)
            {
                signals = cachedSignalCache.signals
                degradedSources.append(contentsOf: cachedSignalCache.degradedSources)
            } else {
                let signalTimeout = timeouts.signalSourceSeconds
                let signalOperations: [@Sendable () async -> DailyPicksSignalFetchOutcome] = [
                    {
                        await runWithTimeout(
                            seconds: signalTimeout,
                            timeoutFallback: DailyPicksSignalFetchOutcome(label: "观看历史", items: [], didFail: true)
                        ) {
                            do {
                                let items = try await api.fetchDailyPicksHistorySignals(maxPages: 3, pageSize: 30)
                                return DailyPicksSignalFetchOutcome(label: "观看历史", items: items, didFail: false)
                            } catch {
                                return DailyPicksSignalFetchOutcome(label: "观看历史", items: [], didFail: true)
                            }
                        }
                    },
                    {
                        await runWithTimeout(
                            seconds: signalTimeout,
                            timeoutFallback: DailyPicksSignalFetchOutcome(label: "收藏夹", items: [], didFail: true)
                        ) {
                            do {
                                let items = try await api.fetchDailyPicksFavoriteSignals(limit: 40)
                                return DailyPicksSignalFetchOutcome(label: "收藏夹", items: items, didFail: false)
                            } catch {
                                return DailyPicksSignalFetchOutcome(label: "收藏夹", items: [], didFail: true)
                            }
                        }
                    },
                    {
                        await runWithTimeout(
                            seconds: signalTimeout,
                            timeoutFallback: DailyPicksSignalFetchOutcome(label: "稍后再看", items: [], didFail: true)
                        ) {
                            do {
                                let items = try await api.fetchDailyPicksWatchLaterSignals()
                                return DailyPicksSignalFetchOutcome(label: "稍后再看", items: items, didFail: false)
                            } catch {
                                return DailyPicksSignalFetchOutcome(label: "稍后再看", items: [], didFail: true)
                            }
                        }
                    },
                    {
                        await runWithTimeout(
                            seconds: signalTimeout,
                            timeoutFallback: DailyPicksSignalFetchOutcome(label: "关注列表", items: [], didFail: true)
                        ) {
                            do {
                                let items = try await api.fetchDailyPicksFollowingSignals()
                                return DailyPicksSignalFetchOutcome(label: "关注列表", items: items, didFail: false)
                            } catch {
                                return DailyPicksSignalFetchOutcome(label: "关注列表", items: [], didFail: true)
                            }
                        }
                    },
                ]
                let outcomes = await runConcurrently(signalOperations)
                try Task.checkCancellation()
                var signalDegraded: [String] = []
                for outcome in outcomes {
                    signals.append(contentsOf: outcome.items)
                    if outcome.didFail {
                        degradedSources.append(outcome.label)
                        signalDegraded.append(outcome.label)
                    }
                }

                // Lightweight risk-control-safe real tag sampling for up to 6 top uncached engaged signals.
                let tagTargets = Self.selectSignalTagTargets(signals: signals, existingCache: mergedVideoTags, limit: 6)
                if !tagTargets.isEmpty {
                    let tagTimeout = timeouts.tagSampleSeconds
                    let tagOps: [@Sendable () async -> DailyPicksTagFetchOutcome] = tagTargets.map { target in
                        {
                            await runWithTimeout(
                                seconds: tagTimeout,
                                timeoutFallback: DailyPicksTagFetchOutcome(bvid: target.bvid, tags: [])
                            ) {
                                let tags = (try? await api.fetchDailyPicksVideoTags(aid: target.aid, bvid: target.bvid)) ?? []
                                return DailyPicksTagFetchOutcome(bvid: target.bvid, tags: tags)
                            }
                        }
                    }
                    let tagResults = await runConcurrently(tagOps)
                    try Task.checkCancellation()
                    for outcome in tagResults where !outcome.tags.isEmpty {
                        mergedVideoTags[outcome.bvid] = outcome.tags
                        newlyFetchedTags[outcome.bvid] = outcome.tags
                    }
                }

                signals = signals.map { entry in
                    guard entry.tags.isEmpty, let bvid = entry.bvid, let tags = mergedVideoTags[bvid], !tags.isEmpty
                    else { return entry }
                    return entry.withTags(tags)
                }

                if !signals.isEmpty {
                    resolvedSignalCache = DailyPicksSignalCache(
                        fetchedAt: now,
                        isSignedIn: isSignedIn,
                        accountMID: accountMID,
                        signals: signals,
                        degradedSources: signalDegraded)
                }
            }
        }

        // Attach cached real tags even when signal cache was reused.
        if !mergedVideoTags.isEmpty {
            signals = signals.map { entry in
                guard entry.tags.isEmpty, let bvid = entry.bvid, let tags = mergedVideoTags[bvid], !tags.isEmpty
                else { return entry }
                return entry.withTags(tags)
            }
        }

        let profile = DailyPicksProfileBuilder.build(
            from: signals, extraWatchedBVIDs: localWatchedBVIDs, now: now)
        let topRegionIDs = profile.topRankingRegionIDs(
            limit: max(3, min(4, 3 + (userPreferences.pinnedRegionIDs.isEmpty ? 0 : 1))),
            pinnedRegionIDs: userPreferences.pinnedRegionIDs)
        let relatedSeedBVIDs = Self.selectRelatedSeedBVIDs(from: signals, limit: 2)

        // Stage 2: Fetch multi-source candidate pool concurrently with independent per-source timeouts.
        let candidateTimeout = timeouts.candidateSourceSeconds
        var candidateOperations: [@Sendable () async -> DailyPicksCandidateFetchOutcome] = [
            {
                await runWithTimeout(
                    seconds: candidateTimeout,
                    timeoutFallback: DailyPicksCandidateFetchOutcome(label: "热门", items: [], didFail: true)
                ) {
                    do {
                        let items = try await api.fetchDailyPicksPopularCandidates(pages: 2)
                        return DailyPicksCandidateFetchOutcome(label: "热门", items: items, didFail: false)
                    } catch {
                        return DailyPicksCandidateFetchOutcome(label: "热门", items: [], didFail: true)
                    }
                }
            },
            {
                await runWithTimeout(
                    seconds: candidateTimeout,
                    timeoutFallback: DailyPicksCandidateFetchOutcome(label: "全站榜", items: [], didFail: true)
                ) {
                    do {
                        let items = try await api.fetchDailyPicksRankingCandidates(regionID: 0, limit: 40)
                        return DailyPicksCandidateFetchOutcome(label: "全站榜", items: items, didFail: false)
                    } catch {
                        return DailyPicksCandidateFetchOutcome(label: "全站榜", items: [], didFail: true)
                    }
                }
            },
            {
                await runWithTimeout(
                    seconds: candidateTimeout,
                    timeoutFallback: DailyPicksCandidateFetchOutcome(label: "每周必看", items: [], didFail: true)
                ) {
                    do {
                        let items = try await api.fetchDailyPicksWeeklyMustWatchCandidates()
                        return DailyPicksCandidateFetchOutcome(label: "每周必看", items: items, didFail: false)
                    } catch {
                        return DailyPicksCandidateFetchOutcome(label: "每周必看", items: [], didFail: true)
                    }
                }
            },
            {
                await runWithTimeout(
                    seconds: candidateTimeout,
                    timeoutFallback: DailyPicksCandidateFetchOutcome(label: "个性化推荐", items: [], didFail: true)
                ) {
                    do {
                        let items = try await api.fetchDailyPicksRecommendCandidates(limit: 20)
                        return DailyPicksCandidateFetchOutcome(label: "个性化推荐", items: items, didFail: false)
                    } catch {
                        return DailyPicksCandidateFetchOutcome(label: "个性化推荐", items: [], didFail: true)
                    }
                }
            },
        ]

        for regionID in topRegionIDs {
            let label = "\(DailyPicksRegion.primary(for: regionID)?.title ?? "分区")榜"
            candidateOperations.append {
                await runWithTimeout(
                    seconds: candidateTimeout,
                    timeoutFallback: DailyPicksCandidateFetchOutcome(label: label, items: [], didFail: true)
                ) {
                    do {
                        let items = try await api.fetchDailyPicksRankingCandidates(regionID: regionID, limit: 25)
                        return DailyPicksCandidateFetchOutcome(label: label, items: items, didFail: false)
                    } catch {
                        return DailyPicksCandidateFetchOutcome(label: label, items: [], didFail: true)
                    }
                }
            }
        }

        if isSignedIn {
            candidateOperations.append {
                await runWithTimeout(
                    seconds: candidateTimeout,
                    timeoutFallback: DailyPicksCandidateFetchOutcome(label: "关注新作", items: [], didFail: true)
                ) {
                    do {
                        let items = try await api.fetchDailyPicksFollowingVideoCandidates(limit: 18)
                        return DailyPicksCandidateFetchOutcome(label: "关注新作", items: items, didFail: false)
                    } catch {
                        return DailyPicksCandidateFetchOutcome(label: "关注新作", items: [], didFail: true)
                    }
                }
            }
        }

        for seedBVID in relatedSeedBVIDs {
            candidateOperations.append {
                await runWithTimeout(
                    seconds: candidateTimeout,
                    timeoutFallback: DailyPicksCandidateFetchOutcome(label: "相关延伸", items: [], didFail: true)
                ) {
                    do {
                        let items = try await api.fetchDailyPicksRelatedCandidates(seedBVID: seedBVID, limit: 12)
                        return DailyPicksCandidateFetchOutcome(label: "相关延伸", items: items, didFail: false)
                    } catch {
                        return DailyPicksCandidateFetchOutcome(label: "相关延伸", items: [], didFail: true)
                    }
                }
            }
        }

        let candidateOutcomes = await runConcurrently(candidateOperations)
        try Task.checkCancellation()

        var allCandidates: [DailyPicksCandidate] = []
        for outcome in candidateOutcomes {
            allCandidates.append(contentsOf: outcome.items)
            if outcome.didFail { degradedSources.append(outcome.label) }
        }

        var dedupedCandidates = DailyPicksScoringEngine.deduplicate(allCandidates)
        guard !dedupedCandidates.isEmpty else {
            throw BiliAPIError.missingPayload
        }

        // Enrich top uncached candidates (up to 6) with real Bilibili tags for finer topic matching.
        if !profile.realTagWeights.isEmpty {
            let candidateTagTargets = Self.selectCandidateTagTargets(
                candidates: dedupedCandidates, existingCache: mergedVideoTags, limit: 6)
            if !candidateTagTargets.isEmpty {
                let tagTimeout = timeouts.tagSampleSeconds
                let tagOps: [@Sendable () async -> DailyPicksTagFetchOutcome] = candidateTagTargets.map { target in
                    {
                        await runWithTimeout(
                            seconds: tagTimeout,
                            timeoutFallback: DailyPicksTagFetchOutcome(bvid: target.bvid, tags: [])
                        ) {
                            let tags = (try? await api.fetchDailyPicksVideoTags(aid: target.aid, bvid: target.bvid)) ?? []
                            return DailyPicksTagFetchOutcome(bvid: target.bvid, tags: tags)
                        }
                    }
                }
                let tagResults = await runConcurrently(tagOps)
                try Task.checkCancellation()
                for outcome in tagResults where !outcome.tags.isEmpty {
                    mergedVideoTags[outcome.bvid] = outcome.tags
                    newlyFetchedTags[outcome.bvid] = outcome.tags
                }
            }
        }
        if !mergedVideoTags.isEmpty {
            dedupedCandidates = dedupedCandidates.map { candidate in
                guard candidate.tags.isEmpty, let tags = mergedVideoTags[candidate.bvid], !tags.isEmpty else {
                    return candidate
                }
                return candidate.withTags(tags)
            }
        }

        let poolCache = DailyPicksDailyPoolCache(
            dayKey: dayKey,
            fetchedAt: now,
            isSignedIn: isSignedIn,
            accountMID: accountMID,
            signals: signals,
            candidates: dedupedCandidates,
            degradedSources: degradedSources)

        let snapshot = DailyPicksScoringEngine.generateSnapshot(
            dayKey: dayKey,
            accountMID: accountMID,
            isSignedIn: isSignedIn,
            candidates: dedupedCandidates,
            profile: profile,
            blockedOwnerMIDs: blockedOwnerMIDs,
            negativeFeedback: negativeFeedback,
            userPreferences: userPreferences,
            statSnapshots: cachedStatSnapshots,
            excludedBVIDs: excludedBVIDs,
            previousBatchIndex: previousBatchIndex,
            degradedSources: degradedSources,
            configuration: configuration,
            now: now)

        return DailyPicksPipelineResult(
            snapshot: snapshot,
            poolCache: poolCache,
            signalCache: resolvedSignalCache,
            newlyFetchedTags: newlyFetchedTags)
    }

    private static func selectRelatedSeedBVIDs(
        from signals: [DailyPicksSignalEntry],
        limit: Int
    ) -> [String] {
        var seeds: [String] = []
        var usedRegions = Set<Int>()
        let eligible = signals
            .filter { $0.kind == .history && ($0.completionRatio ?? 0.5) >= 0.4 }
            .sorted { $0.timestamp > $1.timestamp }
        for entry in eligible {
            guard seeds.count < limit else { break }
            guard let bvid = entry.bvid?.trimmingCharacters(in: .whitespacesAndNewlines),
                !bvid.isEmpty, !seeds.contains(bvid)
            else { continue }
            let regionID = DailyPicksRegion.resolve(tid: entry.tid, tname: entry.tname).id
            if regionID > 0, !usedRegions.insert(regionID).inserted {
                continue
            }
            seeds.append(bvid)
        }
        return seeds
    }

    private static func selectSignalTagTargets(
        signals: [DailyPicksSignalEntry],
        existingCache: [String: [String]],
        limit: Int
    ) -> [(bvid: String, aid: Int?)] {
        var targets: [(bvid: String, aid: Int?)] = []
        var seen = Set<String>()
        let prioritized = signals
            .filter { ($0.kind == .history && ($0.completionRatio ?? 0.5) >= 0.35) || $0.kind == .favorite }
            .sorted { lhs, rhs in
                let lFav = lhs.kind == .favorite ? 1 : 0
                let rFav = rhs.kind == .favorite ? 1 : 0
                if lFav != rFav { return lFav > rFav }
                return lhs.timestamp > rhs.timestamp
            }
        for entry in prioritized {
            guard targets.count < limit else { break }
            guard let bvid = entry.bvid?.trimmingCharacters(in: .whitespacesAndNewlines),
                !bvid.isEmpty, existingCache[bvid] == nil, seen.insert(bvid).inserted
            else { continue }
            targets.append((bvid, entry.aid))
        }
        return targets
    }

    private static func selectCandidateTagTargets(
        candidates: [DailyPicksCandidate],
        existingCache: [String: [String]],
        limit: Int
    ) -> [(bvid: String, aid: Int?)] {
        var targets: [(bvid: String, aid: Int?)] = []
        var seen = Set<String>()
        let prioritized = candidates.sorted { lhs, rhs in
            if lhs.sources.count != rhs.sources.count { return lhs.sources.count > rhs.sources.count }
            return (lhs.video.favorite ?? 0) > (rhs.video.favorite ?? 0)
        }
        for candidate in prioritized {
            guard targets.count < limit else { break }
            guard existingCache[candidate.bvid] == nil, seen.insert(candidate.bvid).inserted else { continue }
            targets.append((candidate.bvid, candidate.video.aid))
        }
        return targets
    }
}
