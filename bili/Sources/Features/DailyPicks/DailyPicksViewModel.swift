import Combine
import Foundation
import UIKit
import os

nonisolated struct DailyPicksNotice: Identifiable, Equatable, Sendable {
    enum Tone: Equatable, Sendable { case success, failure, info }
    let id = UUID()
    let tone: Tone
    let message: String
}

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

nonisolated struct DailyPicksSignalFetchOutcome: Sendable {
    let label: String
    let items: [DailyPicksSignalEntry]
    let didFail: Bool
}

nonisolated struct DailyPicksCandidateFetchOutcome: Sendable {
    let label: String
    let items: [DailyPicksCandidate]
    let didFail: Bool
}

nonisolated struct DailyPicksTagFetchOutcome: Sendable {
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

nonisolated struct DailyPicksProfileRenderSnapshot: Equatable, Sendable {
    let window: DailyPicksProfileWindow
    let summary: DailyPicksProfileSummary
    let trackedGrowthSnapshotCount: Int
    let personaTitle: String
    let personaSubtitle: String
}

nonisolated enum DailyPicksProfilePersona {
    static func describe(summary: DailyPicksProfileSummary) -> (title: String, subtitle: String) {
        guard summary.totalSignalCount > 0 else {
            return (
                "本机观看画像建立中",
                "仅在本机分析你的观看历史、收藏、稍后再看与关注列表，数据不出设备"
            )
        }

        let topRegions = summary.insights?.regionBreakdown.prefix(2).map(\.title) ?? summary.topRegionTitles.prefix(2).map { $0 }
        let peakHour = summary.insights?.peakHourRangeLabel
        let timeAdjective: String = {
            guard let peakHour else { return "" }
            if peakHour.contains("21") || peakHour.contains("22") || peakHour.contains("23") || peakHour.contains("00") || peakHour.contains("01") {
                return "深夜"
            }
            if peakHour.contains("06") || peakHour.contains("07") || peakHour.contains("08") || peakHour.contains("09") {
                return "晨间"
            }
            if peakHour.contains("12") || peakHour.contains("13") {
                return "午间"
            }
            if peakHour.contains("18") || peakHour.contains("19") || peakHour.contains("20") {
                return "晚间"
            }
            return ""
        }()

        let title: String
        if topRegions.count >= 2 {
            title = "\(timeAdjective)\(topRegions[0])与\(topRegions[1])探索者"
        } else if let first = topRegions.first {
            title = "\(timeAdjective)\(first)偏好观众"
        } else {
            title = "\(timeAdjective)多元内容观众"
        }

        var detailParts: [String] = []
        if let duration = summary.preferredDurationSeconds, duration > 0 {
            let mins = max(1, Int((Double(duration) / 60.0).rounded()))
            detailParts.append(duration < 60 ? "偏好 \(duration) 秒短视频" : "偏好约 \(mins) 分钟内容")
        }
        if let completion = summary.insights?.averageCompletionRate {
            let pct = Int((completion * 100).rounded())
            detailParts.append("平均完播率 \(pct)%")
        }
        if let peakHour, !peakHour.isEmpty {
            detailParts.append("活跃于 \(peakHour)")
        }
        let subtitle = detailParts.isEmpty ? "基于本机观看记录实时生成" : detailParts.joined(separator: " · ")
        return (title, subtitle)
    }
}

@MainActor final class DailyPicksViewModel: ObservableObject, PortraitFeedSource {
    @Published private(set) var snapshot: DailyPicksSnapshot?
    @Published private(set) var isLoading = false
    @Published private(set) var isRefreshing = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var notice: DailyPicksNotice?
    @Published private(set) var negativeFeedback: DailyPicksNegativeFeedback
    @Published private(set) var userPreferences: DailyPicksUserPreferences
    @Published var isProfileSheetPresented = false
    @Published var isWeeklyReportSheetPresented = false
    @Published var explainingVideo: DailyPicksScoredVideo?
    @Published private(set) var archivedWeeklyReports: [DailyPicksWeeklyReport] = []
    @Published private(set) var hasUnreadWeeklyReport = false
    @Published private(set) var locallyWatchedBVIDs: Set<String> = []
    @Published var durationFilter: DailyPicksDurationFilter = .all
    @Published private(set) var archivedDailySnapshots: [DailyPicksSnapshot] = []
    @Published private(set) var viewingArchiveDayKey: String?
    @Published private(set) var isBatchAddingWatchLater = false
    @Published var isPoolSearchPresented = false
    @Published var poolSearchQuery = ""

    let api: any DailyPicksAPIClientProtocol
    let libraryStore: LibraryStore
    let sessionStore: SessionStore
    let diskStore: DailyPicksDiskStore
    private let timeouts: DailyPicksPipelineTimeouts
    private let nowProvider: @Sendable () -> Date

    private var cachedPool: DailyPicksDailyPoolCache?
    private var openedScoredVideosByBVID: [String: DailyPicksScoredVideo] = [:]
    private var activeFetchTask: Task<DailyPicksPipelineResult, Error>?
    private var activeRequestToken = UUID()
    private var noticeDismissTask: Task<Void, Never>?
    private var cancellables: Set<AnyCancellable> = []
    private var lastObservedAccountKey: String = ""
    private var lastAppliedItemsPerRegion: Int
    private var lastAppliedRecommendationStyle: DailyPicksRecommendationStyle

    private struct ProfileCacheKey: Hashable {
        let diskRevision: UInt64
        let dayKey: String
        let accountMID: Int?
        let isSignedIn: Bool
        let watchedCount: Int
        let poolGeneratedAt: TimeInterval?
        let window: DailyPicksProfileWindow
    }

    private struct WeeklyCacheKey: Hashable {
        let diskRevision: UInt64
        let dayKey: String
        let accountMID: Int?
        let isSignedIn: Bool
        let archivedCount: Int
        let poolSignalCount: Int
    }

    private var cachedProfileSnapshots: [ProfileCacheKey: DailyPicksProfileRenderSnapshot] = [:]
    private var cachedWeeklyDisplayKey: WeeklyCacheKey?
    private var cachedWeeklyDisplayReports: [DailyPicksWeeklyReport] = []
    private var hasPendingSheetFeedbackRecompute = false

    init(
        api: any DailyPicksAPIClientProtocol,
        libraryStore: LibraryStore,
        sessionStore: SessionStore,
        diskStore: DailyPicksDiskStore = .shared,
        timeouts: DailyPicksPipelineTimeouts = .standard,
        nowProvider: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.api = api
        self.libraryStore = libraryStore
        self.sessionStore = sessionStore
        self.diskStore = diskStore
        self.timeouts = timeouts
        self.nowProvider = nowProvider
        self.negativeFeedback = diskStore.loadNegativeFeedback()
        self.userPreferences = diskStore.loadUserPreferences()
        self.locallyWatchedBVIDs = libraryStore.watchedVideoBVIDs()
        self.lastAppliedItemsPerRegion = libraryStore.dailyPicksPerRegionCount
        self.lastAppliedRecommendationStyle = libraryStore.dailyPicksRecommendationStyle
        self.lastObservedAccountKey = Self.accountKey(sessionStore: sessionStore)
        let resolvedMID = Self.resolvedAccountMID(sessionStore: sessionStore)
        self.archivedWeeklyReports = diskStore.loadWeeklyReports(accountMID: resolvedMID)
        self.hasUnreadWeeklyReport = diskStore.hasUnreadWeeklyReport(accountMID: resolvedMID)
        self.archivedDailySnapshots = diskStore.loadArchivedDailySnapshots(
            accountMID: resolvedMID, isSignedIn: sessionStore.isLoggedIn)

        observeStoreChanges()
    }

    private var currentAccountMID: Int? {
        Self.resolvedAccountMID(sessionStore: sessionStore)
    }

    deinit {
        activeFetchTask?.cancel()
        noticeDismissTask?.cancel()
    }

    var currentConfiguration: DailyPicksScoringConfiguration {
        DailyPicksScoringConfiguration(
            itemsPerRegion: libraryStore.dailyPicksPerRegionCount,
            recommendationStyle: libraryStore.dailyPicksRecommendationStyle,
            durationFilter: durationFilter)
    }

    var displayedSnapshot: DailyPicksSnapshot? {
        if let archiveKey = viewingArchiveDayKey,
            let matched = archivedDailySnapshots.first(where: { $0.dayKey == archiveKey })
        {
            return matched
        }
        return snapshot
    }

    var isViewingArchive: Bool {
        viewingArchiveDayKey != nil
    }

    var hasPreviousDayArchives: Bool {
        let todayKey = DailyPicksDayKey.string(for: nowProvider())
        return archivedDailySnapshots.contains(where: { $0.dayKey != todayKey })
    }

    var itemsPerRegion: Int {
        libraryStore.dailyPicksPerRegionCount
    }

    var recommendationStyle: DailyPicksRecommendationStyle {
        libraryStore.dailyPicksRecommendationStyle
    }

    var watchedDisplayedCount: Int {
        guard let active = displayedSnapshot, !locallyWatchedBVIDs.isEmpty else { return 0 }
        return active.allDisplayedVideos.filter { locallyWatchedBVIDs.contains($0.video.bvid) }.count
    }

    var cachedPoolCandidateCount: Int {
        if !isViewingArchive, let pool = cachedPool {
            return pool.candidates.count
        }
        return displayedSnapshot?.allDisplayedVideos.count ?? 0
    }

    var isPoolSearchActive: Bool {
        isPoolSearchPresented && !poolSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var poolSearchResults: [DailyPicksScoredVideo] {
        let trimmed = poolSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let now = nowProvider()
        if !isViewingArchive,
            let current = snapshot,
            let pool = resolvedPoolCache(
                dayKey: current.dayKey, accountMID: current.accountMID, isSignedIn: current.isSignedIn)
        {
            let watched = libraryStore.watchedVideoBVIDs().union(locallyWatchedBVIDs)
            let profile = DailyPicksProfileBuilder.build(
                from: pool.signals, extraWatchedBVIDs: watched, now: now)
            return DailyPicksScoringEngine.searchPool(
                query: trimmed,
                candidates: pool.candidates,
                profile: profile,
                blockedOwnerMIDs: libraryStore.blockedHomeRecommendationUPMIDs,
                negativeFeedback: negativeFeedback,
                userPreferences: userPreferences,
                statSnapshots: diskStore.loadStatSnapshots(),
                configuration: currentConfiguration,
                limit: 24,
                now: now)
        }
        let terms = trimmed.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        return (displayedSnapshot?.allDisplayedVideos ?? []).filter { item in
            let haystack = "\(item.video.title) \(item.video.ownerName ?? "") \(item.primaryRegionTitle) \(item.reasonText)"
                .lowercased()
            return terms.allSatisfy { haystack.contains($0) }
        }
    }

    var portraitFeedVideos: [VideoItem] {
        let sourceScored = isPoolSearchActive ? poolSearchResults : (displayedSnapshot?.allDisplayedVideos ?? [])
        var seen = Set<String>()
        var unwatched: [VideoItem] = []
        var watched: [VideoItem] = []
        for item in sourceScored where seen.insert(item.video.bvid).inserted {
            let video = item.videoItem
            if locallyWatchedBVIDs.contains(item.video.bvid) {
                watched.append(video)
            } else {
                unwatched.append(video)
            }
        }
        return unwatched + watched
    }

    func makePortraitFeedRoute(startingAt preferredVideo: VideoItem? = nil) -> PortraitFeedRoute? {
        let queue = portraitFeedVideos
        guard let start = preferredVideo ?? queue.first else { return nil }
        let session = PortraitFeedSession(
            startVideo: start,
            candidates: queue,
            source: self,
            allowsVerticalPaging: true,
            verticalOnlyFilter: false,
            streamKind: .recommend)
        return PortraitFeedRoute(startVideo: start, session: session)
    }

    func togglePoolSearch() {
        Haptics.light()
        if isPoolSearchPresented {
            poolSearchQuery = ""
            isPoolSearchPresented = false
        } else {
            isPoolSearchPresented = true
        }
    }

    func loadIfNeeded() async {
        let now = nowProvider()
        let dayKey = DailyPicksDayKey.string(for: now)
        let isSignedIn = sessionStore.isLoggedIn
        let accountMID = currentAccountMID

        if let current = snapshot,
            current.dayKey == dayKey,
            current.isSignedIn == isSignedIn,
            current.accountMID == accountMID,
            !current.isEmpty
        {
            return
        }

        if let stored = diskStore.loadSnapshot(forDayKey: dayKey, accountMID: accountMID, isSignedIn: isSignedIn),
            !stored.isEmpty
        {
            invalidateActiveFetch()
            cachedPool = diskStore.loadPoolCache(forDayKey: dayKey, accountMID: accountMID, isSignedIn: isSignedIn)
            snapshot = applyCurrentFilters(to: stored)
            errorMessage = nil
            refreshDailyArchiveList(accountMID: accountMID, isSignedIn: isSignedIn)
            if isSignedIn {
                reconcileWeeklyReports(from: cachedPool?.signals ?? [], accountMID: accountMID, now: now)
            } else {
                refreshWeeklyReportState(accountMID: accountMID)
            }
            return
        }

        await generateFromNetwork(forceResetShown: false, isPullRefresh: false)
    }

    func selectArchiveDay(_ dayKey: String?) {
        let todayKey = DailyPicksDayKey.string(for: nowProvider())
        guard let dayKey, dayKey != todayKey else {
            if viewingArchiveDayKey != nil {
                viewingArchiveDayKey = nil
                Haptics.light()
            }
            return
        }
        guard archivedDailySnapshots.contains(where: { $0.dayKey == dayKey }) else { return }
        viewingArchiveDayKey = dayKey
        Haptics.light()
    }

    func updateDurationFilter(_ filter: DailyPicksDurationFilter) {
        guard filter != durationFilter else { return }
        let previous = durationFilter
        viewingArchiveDayKey = nil
        durationFilter = filter
        Haptics.light()
        let didApply = recomputeCurrentBatchInPlace()
        if !didApply, filter != .all {
            durationFilter = previous
            presentNotice(.info, "今日候选池暂未匹配到「\(filter.shortTitle)」视频")
            return
        }
        presentNotice(.info, filter == .all ? "已恢复不限时长推荐" : "已按「\(filter.shortTitle)」重排今日清单")
    }

    func forceRefresh(bypassSignalCache: Bool = false) async {
        await generateFromNetwork(forceResetShown: false, isPullRefresh: true, bypassSignalCache: bypassSignalCache)
    }

    func refreshByRotatingBatch() async {
        if viewingArchiveDayKey != nil {
            viewingArchiveDayKey = nil
        }
        if isPoolSearchPresented {
            isPoolSearchPresented = false
            poolSearchQuery = ""
        }
        guard snapshot != nil else {
            await generateFromNetwork(forceResetShown: false, isPullRefresh: true)
            return
        }
        await rotateBatch()
    }

    func rotateBatch() async {
        let now = nowProvider()
        let dayKey = DailyPicksDayKey.string(for: now)
        let isSignedIn = sessionStore.isLoggedIn
        let accountMID = currentAccountMID

        guard let currentSnapshot = snapshot, currentSnapshot.dayKey == dayKey else {
            await generateFromNetwork(forceResetShown: false, isPullRefresh: false)
            return
        }

        let excluded = Set(currentSnapshot.shownBVIDsToday)
        if let pool = resolvedPoolCache(dayKey: dayKey, accountMID: accountMID, isSignedIn: isSignedIn) {
            let nextSnapshot = rescore(
                from: pool,
                excludedBVIDs: excluded,
                previousBatchIndex: currentSnapshot.batchIndex,
                now: now)
            if !nextSnapshot.isEmpty {
                snapshot = nextSnapshot
                diskStore.save(snapshot: nextSnapshot, poolCache: pool)
                refreshDailyArchiveList(accountMID: accountMID, isSignedIn: isSignedIn)
                Haptics.light()
                presentNotice(.info, "已换至第 \(nextSnapshot.batchIndex) 批每日推荐")
                return
            }
        }

        // Cached daily pool is exhausted; pull fresh candidates while still excluding today's shown videos.
        await generateFromNetwork(forceResetShown: false, isPullRefresh: true, rotateExcluded: excluded)
    }

    func resetTodayBatch() {
        let now = nowProvider()
        let dayKey = DailyPicksDayKey.string(for: now)
        let isSignedIn = sessionStore.isLoggedIn
        let accountMID = currentAccountMID
        guard let pool = resolvedPoolCache(dayKey: dayKey, accountMID: accountMID, isSignedIn: isSignedIn) else {
            Task { await generateFromNetwork(forceResetShown: true, isPullRefresh: true) }
            return
        }
        let resetSnapshot = rescore(from: pool, excludedBVIDs: [], previousBatchIndex: 0, now: now)
        snapshot = resetSnapshot
        diskStore.save(snapshot: resetSnapshot, poolCache: pool)
        refreshDailyArchiveList(accountMID: accountMID, isSignedIn: isSignedIn)
        Haptics.light()
        presentNotice(.info, "已重置今日批次，回到第 1 批")
    }

    func updateItemsPerRegion(_ count: Int) {
        let clamped = DailyPicksScoringConfiguration.clampedItemsPerRegion(count)
        guard clamped != libraryStore.dailyPicksPerRegionCount else { return }
        lastAppliedItemsPerRegion = clamped
        libraryStore.setDailyPicksPerRegionCount(clamped)
        recomputeCurrentBatchInPlace()
        presentNotice(.info, "已设为每个分区推荐 \(clamped) 条")
    }

    func updateRecommendationStyle(_ style: DailyPicksRecommendationStyle) {
        guard style != libraryStore.dailyPicksRecommendationStyle else { return }
        lastAppliedRecommendationStyle = style
        libraryStore.setDailyPicksRecommendationStyle(style)
        Haptics.light()
        if isProfileSheetPresented {
            hasPendingSheetFeedbackRecompute = true
        } else {
            recomputeCurrentBatchInPlace()
            presentNotice(.info, "已切换为「\(style.title)」推荐风格")
        }
    }

    func togglePinRegion(regionID: Int, title: String) {
        var updatedPrefs = userPreferences
        let isNowPinned = updatedPrefs.togglePinRegion(regionID)
        userPreferences = updatedPrefs
        diskStore.saveUserPreferences(updatedPrefs)
        if isNowPinned, negativeFeedback.isRegionPenalized(regionID) {
            var updatedFeedback = negativeFeedback
            updatedFeedback.penalizedRegionWeights.removeValue(forKey: regionID)
            negativeFeedback = updatedFeedback
            diskStore.saveNegativeFeedback(updatedFeedback)
        }
        Haptics.light()
        scheduleOrPerformFeedbackRecompute()
        presentNotice(.info, isNowPinned ? "已置顶关注「\(title)」分区" : "已取消置顶「\(title)」分区")
    }

    @discardableResult
    func addBoostedKeyword(_ raw: String) -> Bool {
        var updatedPrefs = userPreferences
        guard let added = updatedPrefs.addBoostedKeyword(raw) else { return false }
        userPreferences = updatedPrefs
        diskStore.saveUserPreferences(updatedPrefs)
        if negativeFeedback.isTagMuted(added) {
            var updatedFeedback = negativeFeedback
            _ = updatedFeedback.toggleTagMute(added)
            negativeFeedback = updatedFeedback
            diskStore.saveNegativeFeedback(updatedFeedback)
        }
        Haptics.light()
        scheduleOrPerformFeedbackRecompute()
        presentNotice(.info, "已添加想看主题词「\(added)」")
        return true
    }

    func removeBoostedKeyword(_ keyword: String) {
        guard userPreferences.isKeywordBoosted(keyword) else { return }
        var updatedPrefs = userPreferences
        updatedPrefs.removeBoostedKeyword(keyword)
        userPreferences = updatedPrefs
        diskStore.saveUserPreferences(updatedPrefs)
        Haptics.light()
        scheduleOrPerformFeedbackRecompute()
        presentNotice(.info, "已移除想看主题词「\(keyword)」")
    }

    func explainRecommendation(for video: VideoItem) {
        let matched =
            displayedSnapshot?.allDisplayedVideos.first(where: { $0.video.bvid == video.bvid })
            ?? poolSearchResults.first(where: { $0.video.bvid == video.bvid })
        guard let matched else { return }
        Haptics.light()
        explainingVideo = matched
    }

    func markVideoOpened(_ video: VideoItem) {
        let bvid = video.bvid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !bvid.isEmpty else { return }
        if !libraryStore.incognitoModeEnabled {
            locallyWatchedBVIDs.insert(bvid)
            if let scored = displayedSnapshot?.allDisplayedVideos.first(where: { $0.video.bvid == bvid }) {
                openedScoredVideosByBVID[bvid] = scored
            }
        }
    }

    func syncLocalWatchedState() {
        guard !libraryStore.incognitoModeEnabled else { return }
        let stored = libraryStore.watchedVideoBVIDs()
        let merged = locallyWatchedBVIDs.union(stored)
        if merged != locallyWatchedBVIDs {
            locallyWatchedBVIDs = merged
        }
        guard !openedScoredVideosByBVID.isEmpty else { return }
        let now = nowProvider()
        let accountMID = currentAccountMID
        var localSignals: [DailyPicksSignalEntry] = []
        for (bvid, scored) in openedScoredVideosByBVID {
            let ratio = libraryStore.localCompletionRatio(for: bvid, fallbackDuration: scored.video.duration)
            let isConfirmedWatched = ratio != nil || stored.contains(bvid)
            guard isConfirmedWatched else { continue }
            localSignals.append(
                DailyPicksSignalEntry(
                    bvid: bvid,
                    aid: scored.video.aid,
                    title: scored.video.title,
                    ownerMID: scored.video.ownerMID,
                    ownerName: scored.video.ownerName,
                    tid: scored.primaryRegionID > 0 ? scored.primaryRegionID : nil,
                    tname: scored.primaryRegionID > 0 ? scored.primaryRegionTitle : nil,
                    duration: scored.video.duration,
                    timestamp: now,
                    completionRatio: ratio ?? 0.55,
                    kind: .history))
        }
        if !localSignals.isEmpty {
            archivedWeeklyReports = diskStore.recordLocalWatchSignals(
                localSignals, accountMID: accountMID, now: now)
            hasUnreadWeeklyReport = diskStore.hasUnreadWeeklyReport(accountMID: accountMID)
        }
    }

    func addTodayPicksToWatchLater() async {
        guard sessionStore.isLoggedIn else {
            presentNotice(.info, "请先登录后再批量添加到稍后再看")
            return
        }
        guard !isBatchAddingWatchLater else { return }
        let targets = (displayedSnapshot?.todayPicks ?? []).compactMap { item -> Int? in
            guard let aid = item.video.aid, aid > 0 else { return nil }
            return aid
        }
        guard !targets.isEmpty else {
            presentNotice(.failure, "当前清单暂不支持加入稍后再看")
            return
        }
        isBatchAddingWatchLater = true
        defer { isBatchAddingWatchLater = false }

        var successCount = 0
        for (index, aid) in targets.enumerated() {
            if Task.isCancelled { break }
            do {
                try await api.addDailyPickToWatchLater(aid: aid)
                successCount += 1
            } catch {
                // Continue remaining items gracefully on individual failure.
            }
            if index + 1 < targets.count {
                try? await Task.sleep(nanoseconds: 120_000_000)
            }
        }
        if successCount > 0 {
            Haptics.success()
            presentNotice(.success, "已将 \(successCount)/\(targets.count) 条今日必看加入稍后再看")
        } else {
            presentNotice(.failure, "批量加入稍后再看失败，请稍后重试")
        }
    }

    func dismissWatchedDisplayedVideos() {
        syncLocalWatchedState()
        let count = watchedDisplayedCount
        guard count > 0 else { return }
        Haptics.light()
        recomputeOrFilterAfterFeedback(excludeWatched: true)
        presentNotice(.info, "已隐去 \(count) 条已看视频并就地补齐")
    }

    func clearLocalCache() {
        invalidateActiveFetch()
        diskStore.clearDailyCachesPreservingFeedback()
        cachedPool = nil
        snapshot = nil
        viewingArchiveDayKey = nil
        durationFilter = .all
        errorMessage = nil
        isLoading = false
        isRefreshing = false
        Haptics.light()
        presentNotice(.info, "已清空今日推荐缓存")
    }

    func regionTitle(for video: VideoItem) -> String? {
        guard let matched = snapshot?.allDisplayedVideos.first(where: { $0.video.bvid == video.bvid }),
            matched.primaryRegionID > 0
        else { return nil }
        return matched.primaryRegionTitle
    }

    func dislikeVideo(_ video: VideoItem) {
        var updated = negativeFeedback
        let keywords = DailyPicksProfileBuilder.extractKeywords(from: video.title)
        updated.recordDislike(bvid: video.bvid, ownerMID: video.owner?.mid, keywords: keywords)
        negativeFeedback = updated
        diskStore.saveNegativeFeedback(updated)
        Haptics.light()
        recomputeOrFilterAfterFeedback()
        presentNotice(.info, "已减少类似推荐")
    }

    func reduceRegion(for video: VideoItem) {
        guard let matched = snapshot?.allDisplayedVideos.first(where: { $0.video.bvid == video.bvid }),
            matched.primaryRegionID > 0
        else {
            dislikeVideo(video)
            return
        }
        var updated = negativeFeedback
        updated.recordReduceRegion(regionID: matched.primaryRegionID)
        negativeFeedback = updated
        diskStore.saveNegativeFeedback(updated)
        if userPreferences.isRegionPinned(matched.primaryRegionID) {
            var updatedPrefs = userPreferences
            updatedPrefs.unpinRegion(matched.primaryRegionID)
            userPreferences = updatedPrefs
            diskStore.saveUserPreferences(updatedPrefs)
        }
        Haptics.light()
        recomputeOrFilterAfterFeedback()
        presentNotice(.info, "已减少推荐「\(matched.primaryRegionTitle)」分区")
    }

    func blockOwnerLocally(_ owner: VideoOwner) {
        guard owner.mid > 0 else { return }
        libraryStore.blockHomeRecommendationUP(mid: Int64(owner.mid), name: owner.name)
        Haptics.light()
        recomputeOrFilterAfterFeedback()
        let displayName = owner.name.trimmingCharacters(in: .whitespacesAndNewlines)
        presentNotice(.info, displayName.isEmpty ? "已在本机屏蔽该 UP" : "已在本机屏蔽「\(displayName)」")
    }

    func resetNegativeFeedback() {
        negativeFeedback = .empty
        diskStore.saveNegativeFeedback(.empty)
        Haptics.light()
        if isProfileSheetPresented {
            hasPendingSheetFeedbackRecompute = true
        } else {
            recomputeCurrentBatchInPlace()
            presentNotice(.info, "已重置本地不感兴趣偏好")
        }
    }

    func toggleRegionPenalty(regionID: Int, title: String) {
        var updated = negativeFeedback
        let isNowMuted = updated.toggleRegionPenalty(regionID: regionID)
        negativeFeedback = updated
        diskStore.saveNegativeFeedback(updated)
        if isNowMuted, userPreferences.isRegionPinned(regionID) {
            var updatedPrefs = userPreferences
            updatedPrefs.unpinRegion(regionID)
            userPreferences = updatedPrefs
            diskStore.saveUserPreferences(updatedPrefs)
        }
        Haptics.light()
        scheduleOrPerformFeedbackRecompute()
        presentNotice(.info, isNowMuted ? "已减少推荐「\(title)」分区" : "已恢复推荐「\(title)」分区")
    }

    func toggleTagMute(_ tag: String) {
        var updated = negativeFeedback
        let isNowMuted = updated.toggleTagMute(tag)
        negativeFeedback = updated
        diskStore.saveNegativeFeedback(updated)
        if isNowMuted, userPreferences.isKeywordBoosted(tag) {
            var updatedPrefs = userPreferences
            updatedPrefs.removeBoostedKeyword(tag)
            userPreferences = updatedPrefs
            diskStore.saveUserPreferences(updatedPrefs)
        }
        Haptics.light()
        scheduleOrPerformFeedbackRecompute()
        presentNotice(.info, isNowMuted ? "已减少推荐标签「\(tag)」" : "已恢复标签「\(tag)」")
    }

    var profileDataRevisionToken: String {
        let dayKey = DailyPicksDayKey.string(for: nowProvider())
        let poolStamp = cachedPool?.fetchedAt.timeIntervalSince1970 ?? 0
        return "\(diskStore.currentRevision)|\(dayKey)|\(currentAccountMID ?? 0)|\(sessionStore.isLoggedIn)|\(locallyWatchedBVIDs.count)|\(poolStamp)"
    }

    var weeklyReportRevisionToken: String {
        let dayKey = DailyPicksDayKey.string(for: nowProvider())
        let poolSignals = sessionStore.isLoggedIn ? (cachedPool?.signals.count ?? 0) : 0
        return "\(diskStore.currentRevision)|\(dayKey)|\(currentAccountMID ?? 0)|\(sessionStore.isLoggedIn)|\(archivedWeeklyReports.count)|\(poolSignals)"
    }

    func flushPendingSheetFeedbackRecompute() {
        guard hasPendingSheetFeedbackRecompute else { return }
        hasPendingSheetFeedbackRecompute = false
        recomputeOrFilterAfterFeedback()
    }

    func cachedProfileSnapshot(for window: DailyPicksProfileWindow) -> DailyPicksProfileRenderSnapshot? {
        let now = nowProvider()
        let key = makeProfileCacheKey(for: window, now: now)
        return cachedProfileSnapshots[key]
    }

    func loadProfileSnapshot(for window: DailyPicksProfileWindow) async -> DailyPicksProfileRenderSnapshot {
        let now = nowProvider()
        let key = makeProfileCacheKey(for: window, now: now)
        if let cached = cachedProfileSnapshots[key] {
            return cached
        }
        let inputs = makeProfileBuildInputs(now: now)
        let snapshot = await Task.detached(priority: .userInitiated) {
            Self.buildProfileRenderSnapshot(
                signals: inputs.signals,
                extraWatchedBVIDs: inputs.extraWatchedBVIDs,
                fallbackSummary: inputs.fallbackSummary,
                trackedCount: inputs.trackedCount,
                window: window,
                now: now)
        }.value
        storeProfileSnapshot(snapshot, for: key)
        return snapshot
    }

    func profileSummary(for window: DailyPicksProfileWindow) -> DailyPicksProfileSummary {
        let now = nowProvider()
        let key = makeProfileCacheKey(for: window, now: now)
        if let cached = cachedProfileSnapshots[key] {
            return cached.summary
        }
        let inputs = makeProfileBuildInputs(now: now)
        let built = Self.buildProfileRenderSnapshot(
            signals: inputs.signals,
            extraWatchedBVIDs: inputs.extraWatchedBVIDs,
            fallbackSummary: inputs.fallbackSummary,
            trackedCount: inputs.trackedCount,
            window: window,
            now: now)
        storeProfileSnapshot(built, for: key)
        return built.summary
    }

    var trackedGrowthSnapshotCount: Int {
        diskStore.loadStatSnapshots().count
    }

    var allWeeklyReportsForDisplay: [DailyPicksWeeklyReport] {
        let now = nowProvider()
        let key = makeWeeklyCacheKey(now: now)
        if cachedWeeklyDisplayKey == key {
            return cachedWeeklyDisplayReports
        }
        var list: [DailyPicksWeeklyReport] = []
        if let preview = currentWeekPreviewReport() {
            list.append(preview)
        }
        list.append(contentsOf: archivedWeeklyReports)
        cachedWeeklyDisplayKey = key
        cachedWeeklyDisplayReports = list
        return list
    }

    func loadWeeklyReportsForDisplay() async -> [DailyPicksWeeklyReport] {
        let now = nowProvider()
        let key = makeWeeklyCacheKey(now: now)
        if cachedWeeklyDisplayKey == key {
            return cachedWeeklyDisplayReports
        }
        let archivedHistory = diskStore.loadArchivedHistorySignals()
        let liveSignals = sessionStore.isLoggedIn ? (cachedPool?.signals ?? []) : []
        let combined = archivedHistory + liveSignals
        let accountMID = currentAccountMID
        let archived = archivedWeeklyReports
        let currentInterval = DailyPicksWeekInterval.currentWeek(for: now)
        let latestArchived = archived.first(where: { $0.weekKey != currentInterval.weekKey })

        let list: [DailyPicksWeeklyReport] = await Task.detached(priority: .userInitiated) {
            var built: [DailyPicksWeeklyReport] = []
            if !combined.isEmpty,
                let preview = DailyPicksWeeklyReportBuilder.buildReport(
                    for: currentInterval,
                    signals: combined,
                    previousReport: latestArchived,
                    accountMID: accountMID,
                    isInProgressPreview: true,
                    now: now)
            {
                built.append(preview)
            }
            built.append(contentsOf: archived)
            return built
        }.value

        cachedWeeklyDisplayKey = key
        cachedWeeklyDisplayReports = list
        return list
    }

    func currentWeekPreviewReport() -> DailyPicksWeeklyReport? {
        let now = nowProvider()
        let accountMID = currentAccountMID
        let currentInterval = DailyPicksWeekInterval.currentWeek(for: now)
        let archivedHistory = diskStore.loadArchivedHistorySignals()
        let liveSignals = sessionStore.isLoggedIn ? (cachedPool?.signals ?? []) : []
        let combined = archivedHistory + liveSignals
        guard !combined.isEmpty else { return nil }
        let latestArchived = archivedWeeklyReports.first(where: { $0.weekKey != currentInterval.weekKey })
        return DailyPicksWeeklyReportBuilder.buildReport(
            for: currentInterval,
            signals: combined,
            previousReport: latestArchived,
            accountMID: accountMID,
            isInProgressPreview: true,
            now: now)
    }

    func markLatestWeeklyReportViewed() {
        guard let latest = archivedWeeklyReports.first else { return }
        diskStore.markWeeklyReportViewed(weekKey: latest.weekKey)
        hasUnreadWeeklyReport = false
    }

    func exportBackupJSONData() throws -> Data {
        let appVersion =
            (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "2.2.1"
        let archive = diskStore.exportBackupArchive(appVersion: appVersion, now: nowProvider())
        return try archive.encodeJSONData()
    }

    @discardableResult
    func importBackupJSONData(_ data: Data) throws -> DailyPicksBackupImportSummary {
        let archive = try DailyPicksBackupArchive.decodeJSONData(data)
        let now = nowProvider()
        let summary = diskStore.importBackupArchive(archive, now: now)
        negativeFeedback = diskStore.loadNegativeFeedback()
        userPreferences = diskStore.loadUserPreferences()
        if sessionStore.isLoggedIn {
            reconcileWeeklyReports(from: cachedPool?.signals ?? [], accountMID: currentAccountMID, now: now)
        } else {
            refreshWeeklyReportState(accountMID: currentAccountMID)
        }
        recomputeOrFilterAfterFeedback()
        Haptics.success()
        presentNotice(
            .success,
            "已导入 \(summary.weeklyReportCount) 份周报与 \(summary.historySignalCount) 条本地历史")
        return summary
    }

    func clearAllLocalData() {
        invalidateActiveFetch()
        diskStore.clearAll()
        cachedPool = nil
        openedScoredVideosByBVID = [:]
        snapshot = nil
        viewingArchiveDayKey = nil
        durationFilter = .all
        negativeFeedback = .empty
        userPreferences = .empty
        explainingVideo = nil
        archivedWeeklyReports = []
        archivedDailySnapshots = []
        cachedProfileSnapshots.removeAll()
        cachedWeeklyDisplayKey = nil
        cachedWeeklyDisplayReports.removeAll()
        hasPendingSheetFeedbackRecompute = false
        hasUnreadWeeklyReport = false
        locallyWatchedBVIDs = libraryStore.watchedVideoBVIDs()
        errorMessage = nil
        isLoading = false
        isRefreshing = false
        Haptics.light()
        presentNotice(.info, "已彻底清空全部本地每日必看数据")
    }

    func addVideoToWatchLater(_ video: VideoItem) async {
        guard let aid = video.aid, aid > 0 else {
            presentNotice(.failure, "当前视频暂不支持稍后再看")
            return
        }
        do {
            try await api.addDailyPickToWatchLater(aid: aid)
            Haptics.success()
            presentNotice(.success, "已添加到稍后再看")
        } catch {
            presentNotice(.failure, "添加稍后再看失败：\(error.localizedDescription)")
        }
    }

    func presentTransientSuccessNotice(_ message: String) {
        presentNotice(.success, message)
    }

    func clearNotice() {
        noticeDismissTask?.cancel()
        notice = nil
    }

    private func generateFromNetwork(
        forceResetShown: Bool,
        isPullRefresh: Bool,
        rotateExcluded: Set<String>? = nil,
        bypassSignalCache: Bool = false
    ) async {
        activeFetchTask?.cancel()
        let requestToken = UUID()
        activeRequestToken = requestToken

        let now = nowProvider()
        let dayKey = DailyPicksDayKey.string(for: now)
        let isSignedIn = sessionStore.isLoggedIn
        let accountMID = currentAccountMID
        let watched = libraryStore.watchedVideoBVIDs().union(locallyWatchedBVIDs)
        let blocked = libraryStore.blockedHomeRecommendationUPMIDs
        let feedback = negativeFeedback
        let preferences = userPreferences
        let configuration = currentConfiguration
        let pipelineTimeouts = timeouts
        let cachedSignals: DailyPicksSignalCache? =
            bypassSignalCache
            ? nil : diskStore.loadFreshSignalCache(accountMID: accountMID, isSignedIn: isSignedIn, now: now)
        let existingStatSnapshots = diskStore.loadStatSnapshots()
        let existingVideoTags = diskStore.loadVideoTagCache()

        let previousBatchIndex: Int
        let excluded: Set<String>
        if forceResetShown {
            previousBatchIndex = 0
            excluded = []
        } else if let rotateExcluded {
            previousBatchIndex = snapshot?.batchIndex ?? 0
            excluded = rotateExcluded
        } else if let existing = snapshot, existing.dayKey == dayKey, !isPullRefresh {
            previousBatchIndex = max(0, existing.batchIndex - 1)
            excluded = []
        } else {
            previousBatchIndex = 0
            excluded = []
        }

        if snapshot == nil {
            isLoading = true
        } else {
            isRefreshing = true
        }
        errorMessage = nil

        let api = self.api
        let fetchTask = Task.detached(priority: .userInitiated) {
            try await DailyPicksPipeline.fetchAndGenerate(
                api: api,
                dayKey: dayKey,
                isSignedIn: isSignedIn,
                accountMID: accountMID,
                localWatchedBVIDs: watched,
                blockedOwnerMIDs: blocked,
                negativeFeedback: feedback,
                userPreferences: preferences,
                cachedSignalCache: cachedSignals,
                cachedStatSnapshots: existingStatSnapshots,
                cachedVideoTags: existingVideoTags,
                excludedBVIDs: excluded,
                previousBatchIndex: previousBatchIndex,
                configuration: configuration,
                timeouts: pipelineTimeouts,
                now: now)
        }
        activeFetchTask = fetchTask
        defer {
            if activeRequestToken == requestToken {
                activeFetchTask = nil
                isLoading = false
                isRefreshing = false
            }
        }

        do {
            let result = try await withTaskCancellationHandler {
                try await fetchTask.value
            } onCancel: {
                fetchTask.cancel()
            }
            guard activeRequestToken == requestToken,
                sessionStore.isLoggedIn == isSignedIn, currentAccountMID == accountMID
            else { return }
            let updatedSnapshots = diskStore.recordStatSnapshots(from: result.poolCache.candidates, now: now)
            let updatedTagCache = diskStore.mergeVideoTags(result.newlyFetchedTags)
            // Settings and local feedback can change while the network request is suspended.
            // Score its fresh pool using the latest inputs before publishing or persisting it.
            let currentWatched = libraryStore.watchedVideoBVIDs().union(locallyWatchedBVIDs)
            let needsRescore =
                feedback != negativeFeedback || preferences != userPreferences
                || blocked != libraryStore.blockedHomeRecommendationUPMIDs || watched != currentWatched
                || configuration != currentConfiguration
            let resolvedSnapshot =
                needsRescore
                ? rescore(
                    from: result.poolCache, excludedBVIDs: excluded,
                    previousBatchIndex: previousBatchIndex, now: now)
                : result.snapshot
            if isSignedIn {
                reconcileWeeklyReports(from: result.poolCache.signals, accountMID: accountMID, now: now)
            } else {
                refreshWeeklyReportState(accountMID: accountMID)
            }
            if resolvedSnapshot.isEmpty, !excluded.isEmpty {
                presentNotice(.info, "今日新鲜候选已看完，可在右上角菜单重置今日批次")
            } else {
                cachedPool = result.poolCache
                snapshot = resolvedSnapshot
                diskStore.save(
                    snapshot: resolvedSnapshot,
                    poolCache: result.poolCache,
                    signalCache: result.signalCache,
                    statSnapshots: updatedSnapshots,
                    videoTagCache: updatedTagCache)
                refreshDailyArchiveList(accountMID: accountMID, isSignedIn: isSignedIn)
                if rotateExcluded != nil {
                    Haptics.light()
                    presentNotice(.info, "已刷新并换至第 \(resolvedSnapshot.batchIndex) 批")
                }
            }
            errorMessage = nil
        } catch is CancellationError {
            // Preserve current UI state when superseded.
        } catch {
            guard activeRequestToken == requestToken else { return }
            if snapshot == nil {
                errorMessage = "生成每日必看失败：\(error.localizedDescription)"
            } else {
                presentNotice(.failure, "刷新失败，已保留当前清单")
            }
        }
    }

    private func invalidateActiveFetch() {
        activeRequestToken = UUID()
        activeFetchTask?.cancel()
        activeFetchTask = nil
        isLoading = false
        isRefreshing = false
    }

    private func resolvedPoolCache(dayKey: String, accountMID: Int?, isSignedIn: Bool) -> DailyPicksDailyPoolCache? {
        if let cachedPool,
            cachedPool.dayKey == dayKey,
            cachedPool.isSignedIn == isSignedIn,
            cachedPool.accountMID == accountMID
        {
            return cachedPool
        }
        let loaded = diskStore.loadPoolCache(forDayKey: dayKey, accountMID: accountMID, isSignedIn: isSignedIn)
        cachedPool = loaded
        return loaded
    }

    private func rescore(
        from pool: DailyPicksDailyPoolCache,
        excludedBVIDs: Set<String>,
        previousBatchIndex: Int,
        now: Date
    ) -> DailyPicksSnapshot {
        let watched = libraryStore.watchedVideoBVIDs().union(locallyWatchedBVIDs)
        let profile = DailyPicksProfileBuilder.build(
            from: pool.signals, extraWatchedBVIDs: watched, now: now)
        return DailyPicksScoringEngine.generateSnapshot(
            dayKey: pool.dayKey,
            accountMID: pool.accountMID,
            isSignedIn: pool.isSignedIn,
            candidates: pool.candidates,
            profile: profile,
            blockedOwnerMIDs: libraryStore.blockedHomeRecommendationUPMIDs,
            negativeFeedback: negativeFeedback,
            userPreferences: userPreferences,
            statSnapshots: diskStore.loadStatSnapshots(),
            excludedBVIDs: excludedBVIDs,
            previousBatchIndex: previousBatchIndex,
            degradedSources: pool.degradedSources,
            configuration: currentConfiguration,
            now: now)
    }

    private func scheduleOrPerformFeedbackRecompute(excludeWatched: Bool = false) {
        if isProfileSheetPresented, !excludeWatched {
            hasPendingSheetFeedbackRecompute = true
            return
        }
        recomputeOrFilterAfterFeedback(excludeWatched: excludeWatched)
    }

    private func makeProfileCacheKey(for window: DailyPicksProfileWindow, now: Date) -> ProfileCacheKey {
        ProfileCacheKey(
            diskRevision: diskStore.currentRevision,
            dayKey: DailyPicksDayKey.string(for: now),
            accountMID: currentAccountMID,
            isSignedIn: sessionStore.isLoggedIn,
            watchedCount: libraryStore.watchedVideoBVIDs().count,
            poolGeneratedAt: cachedPool?.fetchedAt.timeIntervalSince1970,
            window: window)
    }

    private func makeWeeklyCacheKey(now: Date) -> WeeklyCacheKey {
        WeeklyCacheKey(
            diskRevision: diskStore.currentRevision,
            dayKey: DailyPicksDayKey.string(for: now),
            accountMID: currentAccountMID,
            isSignedIn: sessionStore.isLoggedIn,
            archivedCount: archivedWeeklyReports.count,
            poolSignalCount: sessionStore.isLoggedIn ? (cachedPool?.signals.count ?? 0) : 0)
    }

    private func storeProfileSnapshot(_ snapshot: DailyPicksProfileRenderSnapshot, for key: ProfileCacheKey) {
        if cachedProfileSnapshots.count >= 8 {
            cachedProfileSnapshots.removeAll()
        }
        cachedProfileSnapshots[key] = snapshot
    }

    private func makeProfileBuildInputs(now: Date) -> (
        signals: [DailyPicksSignalEntry],
        extraWatchedBVIDs: Set<String>,
        fallbackSummary: DailyPicksProfileSummary,
        trackedCount: Int
    ) {
        let dayKey = DailyPicksDayKey.string(for: now)
        let isSignedIn = sessionStore.isLoggedIn
        let accountMID = currentAccountMID
        let archivedHistory = diskStore.loadArchivedHistorySignals()
        let extraWatched = libraryStore.watchedVideoBVIDs()
        let trackedCount = diskStore.loadStatSnapshots().count
        let fallback =
            snapshot?.profileSummary
            ?? DailyPicksProfileSummary(
                historySampleCount: 0, favoriteCount: 0, watchLaterCount: 0, followingCount: 0,
                topRegionTitles: [], preferredDurationSeconds: nil, insights: .empty)

        if let pool = resolvedPoolCache(dayKey: dayKey, accountMID: accountMID, isSignedIn: isSignedIn),
            !pool.signals.isEmpty
        {
            return (pool.signals + archivedHistory, extraWatched, fallback, trackedCount)
        }
        if let cachedSignals = diskStore.loadFreshSignalCache(
            accountMID: accountMID, isSignedIn: isSignedIn, now: now, ttl: 7 * 86_400),
            !cachedSignals.signals.isEmpty
        {
            return (cachedSignals.signals + archivedHistory, extraWatched, fallback, trackedCount)
        }
        return (archivedHistory, extraWatched, fallback, trackedCount)
    }

    nonisolated private static func buildProfileRenderSnapshot(
        signals: [DailyPicksSignalEntry],
        extraWatchedBVIDs: Set<String>,
        fallbackSummary: DailyPicksProfileSummary,
        trackedCount: Int,
        window: DailyPicksProfileWindow,
        now: Date
    ) -> DailyPicksProfileRenderSnapshot {
        let summary: DailyPicksProfileSummary
        if !signals.isEmpty {
            summary = DailyPicksProfileBuilder.build(
                from: signals,
                extraWatchedBVIDs: extraWatchedBVIDs,
                lookbackDays: window.lookbackDays,
                now: now
            ).summary
        } else {
            summary = fallbackSummary
        }
        let persona = DailyPicksProfilePersona.describe(summary: summary)
        return DailyPicksProfileRenderSnapshot(
            window: window,
            summary: summary,
            trackedGrowthSnapshotCount: trackedCount,
            personaTitle: persona.title,
            personaSubtitle: persona.subtitle)
    }

    private func recomputeOrFilterAfterFeedback(excludeWatched: Bool = false) {
        let now = nowProvider()
        let dayKey = DailyPicksDayKey.string(for: now)
        if let current = snapshot,
            current.dayKey == dayKey,
            resolvedPoolCache(dayKey: dayKey, accountMID: current.accountMID, isSignedIn: current.isSignedIn) != nil
        {
            recomputeCurrentBatchInPlace()
        } else if let current = snapshot {
            snapshot = applyCurrentFilters(to: current, excludeWatched: excludeWatched)
        }
    }

    @discardableResult
    private func recomputeCurrentBatchInPlace() -> Bool {
        let now = nowProvider()
        let dayKey = DailyPicksDayKey.string(for: now)
        guard let current = snapshot,
            current.dayKey == dayKey,
            let pool = resolvedPoolCache(
                dayKey: dayKey, accountMID: current.accountMID, isSignedIn: current.isSignedIn)
        else { return false }
        let currentlyDisplayed = Set(current.allDisplayedVideos.map(\.video.bvid))
        let priorExcluded = Set(current.shownBVIDsToday).subtracting(currentlyDisplayed)
        let recomputed = rescore(
            from: pool,
            excludedBVIDs: priorExcluded,
            previousBatchIndex: max(0, current.batchIndex - 1),
            now: now)
        if !recomputed.isEmpty {
            snapshot = recomputed
            if durationFilter == .all {
                diskStore.save(
                    snapshot: recomputed, poolCache: pool, negativeFeedback: negativeFeedback,
                    userPreferences: userPreferences)
                refreshDailyArchiveList(accountMID: current.accountMID, isSignedIn: current.isSignedIn)
            }
            return true
        }
        return false
    }

    private func applyCurrentFilters(
        to snapshot: DailyPicksSnapshot, excludeWatched: Bool = false, blockedMIDs: Set<Int64>? = nil
    ) -> DailyPicksSnapshot {
        let blocked = blockedMIDs ?? libraryStore.blockedHomeRecommendationUPMIDs
        let disliked = negativeFeedback.dislikedBVIDSet
        let watched = excludeWatched ? locallyWatchedBVIDs : []
        guard !blocked.isEmpty || !disliked.isEmpty || !watched.isEmpty else { return snapshot }
        let keeps: (DailyPicksScoredVideo) -> Bool = { item in
            if disliked.contains(item.video.bvid) { return false }
            if watched.contains(item.video.bvid) { return false }
            if let mid = item.video.ownerMID, mid > 0, blocked.contains(Int64(mid)) { return false }
            return true
        }
        let filteredToday = snapshot.todayPicks.filter(keeps)
        let filteredGrowth = snapshot.growthPicks.filter(keeps)
        let filteredSections = snapshot.regionSections.compactMap { section -> DailyPicksSection? in
            let items = section.items.filter(keeps)
            guard !items.isEmpty else { return nil }
            return DailyPicksSection(
                regionID: section.regionID, title: section.title, systemImage: section.systemImage,
                affinityScore: section.affinityScore, isPinned: section.isPinned, items: items)
        }
        return DailyPicksSnapshot(
            dayKey: snapshot.dayKey, generatedAt: snapshot.generatedAt, batchIndex: snapshot.batchIndex,
            isSignedIn: snapshot.isSignedIn, accountMID: snapshot.accountMID,
            profileSummary: snapshot.profileSummary, todayPicks: filteredToday, growthPicks: filteredGrowth,
            hasMeasuredGrowthSnapshots: filteredGrowth.contains(where: { $0.growthMetric?.isEstimated == false }),
            regionSections: filteredSections,
            degradedSources: snapshot.degradedSources, shownBVIDsToday: snapshot.shownBVIDsToday,
            hasRemainingCandidates: snapshot.hasRemainingCandidates)
    }

    private func observeStoreChanges() {
        libraryStore.$blockedHomeRecommendationUPMIDs.dropFirst().sink { [weak self] blocked in
            guard let self, let current = self.snapshot else { return }
            self.snapshot = self.applyCurrentFilters(to: current, blockedMIDs: blocked)
        }.store(in: &cancellables)

        libraryStore.$dailyPicksRecommendationStyle.dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] nextStyle in
                guard let self, nextStyle != self.lastAppliedRecommendationStyle else { return }
                self.lastAppliedRecommendationStyle = nextStyle
                guard self.snapshot != nil else { return }
                self.recomputeCurrentBatchInPlace()
            }.store(in: &cancellables)

        libraryStore.$dailyPicksPerRegionCount.dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] nextCount in
                guard let self, nextCount != self.lastAppliedItemsPerRegion else { return }
                self.lastAppliedItemsPerRegion = nextCount
                guard self.snapshot != nil else { return }
                self.recomputeCurrentBatchInPlace()
            }.store(in: &cancellables)

        sessionStore.$user.dropFirst().sink { [weak self] nextUser in
            guard let self else { return }
            // @Published sends in willSet. The emitted user is already the next identity.
            let isSignedIn = self.sessionStore.isLoggedIn
            let nextMID = isSignedIn ? (nextUser?.mid ?? self.sessionStore.mainAccountMID) : nil
            let nextKey = "\(isSignedIn)|\(nextMID ?? 0)"
            guard nextKey != self.lastObservedAccountKey else { return }
            self.lastObservedAccountKey = nextKey
            self.invalidateActiveFetch()
            self.cachedPool = nil
            self.openedScoredVideosByBVID.removeAll()
            self.snapshot = nil
            self.viewingArchiveDayKey = nil
            self.cachedProfileSnapshots.removeAll()
            self.cachedWeeklyDisplayKey = nil
            self.cachedWeeklyDisplayReports.removeAll()
            self.refreshWeeklyReportState(accountMID: nextMID)
            self.refreshDailyArchiveList(
                accountMID: nextMID, isSignedIn: isSignedIn)
        }.store(in: &cancellables)
    }

    private func refreshDailyArchiveList(accountMID: Int?, isSignedIn: Bool) {
        archivedDailySnapshots = diskStore.loadArchivedDailySnapshots(
            accountMID: accountMID, isSignedIn: isSignedIn)
    }

    private func reconcileWeeklyReports(
        from incomingSignals: [DailyPicksSignalEntry],
        accountMID: Int?,
        now: Date
    ) {
        archivedWeeklyReports = diskStore.mergeHistoryAndReconcileWeeklyReports(
            incomingSignals: incomingSignals,
            accountMID: accountMID,
            now: now)
        hasUnreadWeeklyReport = diskStore.hasUnreadWeeklyReport(accountMID: accountMID)
    }

    private func refreshWeeklyReportState(accountMID: Int?) {
        archivedWeeklyReports = diskStore.loadWeeklyReports(accountMID: accountMID)
        hasUnreadWeeklyReport = diskStore.hasUnreadWeeklyReport(accountMID: accountMID)
    }

    private func presentNotice(_ tone: DailyPicksNotice.Tone, _ message: String) {
        guard !isProfileSheetPresented else { return }
        noticeDismissTask?.cancel()
        let next = DailyPicksNotice(tone: tone, message: message)
        notice = next
        noticeDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(3.0))
            guard !Task.isCancelled, self?.notice?.id == next.id else { return }
            self?.notice = nil
        }
    }

    private static func resolvedAccountMID(sessionStore: SessionStore) -> Int? {
        guard sessionStore.isLoggedIn else { return nil }
        return sessionStore.user?.mid ?? sessionStore.mainAccountMID
    }

    private static func accountKey(sessionStore: SessionStore) -> String {
        "\(sessionStore.isLoggedIn)|\(resolvedAccountMID(sessionStore: sessionStore) ?? 0)"
    }
}

@MainActor final class DailyPicksViewModelHolder: ObservableObject {
    @Published private(set) var viewModel: DailyPicksViewModel?

    func configure(api: BiliAPIClient, libraryStore: LibraryStore, sessionStore: SessionStore) {
        guard viewModel == nil else { return }
        viewModel = DailyPicksViewModel(api: api, libraryStore: libraryStore, sessionStore: sessionStore)
    }

    func refresh() async {
        await viewModel?.forceRefresh()
    }
}
