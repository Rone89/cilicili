import Combine
import Foundation
import UIKit

nonisolated struct DailyPicksNotice: Identifiable, Equatable, Sendable {
    enum Tone: Equatable, Sendable { case success, failure, info }
    let id = UUID()
    let tone: Tone
    let message: String
}

nonisolated struct DailyPicksPipelineResult: Sendable {
    let snapshot: DailyPicksSnapshot
    let poolCache: DailyPicksDailyPoolCache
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

nonisolated enum DailyPicksPipeline {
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
        excludedBVIDs: Set<String>,
        previousBatchIndex: Int,
        configuration: DailyPicksScoringConfiguration,
        now: Date = Date()
    ) async throws -> DailyPicksPipelineResult {
        var signals: [DailyPicksSignalEntry] = []
        var degradedSources: [String] = []

        // Stage 1: Collect read-only personal signals concurrently when signed in.
        if isSignedIn {
            let signalOperations: [@Sendable () async -> DailyPicksSignalFetchOutcome] = [
                {
                    do {
                        let items = try await api.fetchDailyPicksHistorySignals(maxPages: 3, pageSize: 30)
                        return DailyPicksSignalFetchOutcome(label: "观看历史", items: items, didFail: false)
                    } catch {
                        return DailyPicksSignalFetchOutcome(label: "观看历史", items: [], didFail: true)
                    }
                },
                {
                    do {
                        let items = try await api.fetchDailyPicksFavoriteSignals(limit: 40)
                        return DailyPicksSignalFetchOutcome(label: "收藏夹", items: items, didFail: false)
                    } catch {
                        return DailyPicksSignalFetchOutcome(label: "收藏夹", items: [], didFail: true)
                    }
                },
                {
                    do {
                        let items = try await api.fetchDailyPicksWatchLaterSignals()
                        return DailyPicksSignalFetchOutcome(label: "稍后再看", items: items, didFail: false)
                    } catch {
                        return DailyPicksSignalFetchOutcome(label: "稍后再看", items: [], didFail: true)
                    }
                },
                {
                    do {
                        let items = try await api.fetchDailyPicksFollowingSignals()
                        return DailyPicksSignalFetchOutcome(label: "关注列表", items: items, didFail: false)
                    } catch {
                        return DailyPicksSignalFetchOutcome(label: "关注列表", items: [], didFail: true)
                    }
                },
            ]
            let outcomes = await runConcurrently(signalOperations)
            try Task.checkCancellation()
            for outcome in outcomes {
                signals.append(contentsOf: outcome.items)
                if outcome.didFail { degradedSources.append(outcome.label) }
            }
        }

        let profile = DailyPicksProfileBuilder.build(
            from: signals, extraWatchedBVIDs: localWatchedBVIDs, now: now)
        let topRegionIDs = profile.topRankingRegionIDs(limit: 3)
        let relatedSeedBVID = signals.first(where: {
            $0.kind == .history && ($0.completionRatio ?? 0.5) >= 0.4 && ($0.bvid?.isEmpty == false)
        })?.bvid

        // Stage 2: Fetch multi-source candidate pool concurrently with graceful per-source degradation.
        var candidateOperations: [@Sendable () async -> DailyPicksCandidateFetchOutcome] = [
            {
                do {
                    let items = try await api.fetchDailyPicksPopularCandidates(pages: 2)
                    return DailyPicksCandidateFetchOutcome(label: "热门", items: items, didFail: false)
                } catch {
                    return DailyPicksCandidateFetchOutcome(label: "热门", items: [], didFail: true)
                }
            },
            {
                do {
                    let items = try await api.fetchDailyPicksRankingCandidates(regionID: 0, limit: 40)
                    return DailyPicksCandidateFetchOutcome(label: "全站榜", items: items, didFail: false)
                } catch {
                    return DailyPicksCandidateFetchOutcome(label: "全站榜", items: [], didFail: true)
                }
            },
            {
                do {
                    let items = try await api.fetchDailyPicksWeeklyMustWatchCandidates()
                    return DailyPicksCandidateFetchOutcome(label: "每周必看", items: items, didFail: false)
                } catch {
                    return DailyPicksCandidateFetchOutcome(label: "每周必看", items: [], didFail: true)
                }
            },
            {
                do {
                    let items = try await api.fetchDailyPicksRecommendCandidates(limit: 20)
                    return DailyPicksCandidateFetchOutcome(label: "个性化推荐", items: items, didFail: false)
                } catch {
                    return DailyPicksCandidateFetchOutcome(label: "个性化推荐", items: [], didFail: true)
                }
            },
        ]

        for regionID in topRegionIDs {
            let label = "\(DailyPicksRegion.primary(for: regionID)?.title ?? "分区")榜"
            candidateOperations.append {
                do {
                    let items = try await api.fetchDailyPicksRankingCandidates(regionID: regionID, limit: 25)
                    return DailyPicksCandidateFetchOutcome(label: label, items: items, didFail: false)
                } catch {
                    return DailyPicksCandidateFetchOutcome(label: label, items: [], didFail: true)
                }
            }
        }

        if let seedBVID = relatedSeedBVID {
            candidateOperations.append {
                do {
                    let items = try await api.fetchDailyPicksRelatedCandidates(seedBVID: seedBVID, limit: 16)
                    return DailyPicksCandidateFetchOutcome(label: "相关延伸", items: items, didFail: false)
                } catch {
                    return DailyPicksCandidateFetchOutcome(label: "相关延伸", items: [], didFail: true)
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

        let dedupedCandidates = DailyPicksScoringEngine.deduplicate(allCandidates)
        guard !dedupedCandidates.isEmpty else {
            throw BiliAPIError.missingPayload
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
            excludedBVIDs: excludedBVIDs,
            previousBatchIndex: previousBatchIndex,
            degradedSources: degradedSources,
            configuration: configuration,
            now: now)

        return DailyPicksPipelineResult(snapshot: snapshot, poolCache: poolCache)
    }
}

@MainActor final class DailyPicksViewModel: ObservableObject {
    @Published private(set) var snapshot: DailyPicksSnapshot?
    @Published private(set) var isLoading = false
    @Published private(set) var isRefreshing = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var notice: DailyPicksNotice?

    let api: any DailyPicksAPIClientProtocol
    let libraryStore: LibraryStore
    let sessionStore: SessionStore
    let diskStore: DailyPicksDiskStore
    private let nowProvider: @Sendable () -> Date

    private var cachedPool: DailyPicksDailyPoolCache?
    private var activeFetchTask: Task<DailyPicksPipelineResult, Error>?
    private var activeRequestToken = UUID()
    private var noticeDismissTask: Task<Void, Never>?
    private var cancellables: Set<AnyCancellable> = []
    private var lastObservedAccountKey: String = ""

    init(
        api: any DailyPicksAPIClientProtocol,
        libraryStore: LibraryStore,
        sessionStore: SessionStore,
        diskStore: DailyPicksDiskStore = .shared,
        nowProvider: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.api = api
        self.libraryStore = libraryStore
        self.sessionStore = sessionStore
        self.diskStore = diskStore
        self.nowProvider = nowProvider
        self.lastObservedAccountKey = Self.accountKey(sessionStore: sessionStore)

        observeStoreChanges()
    }

    deinit {
        activeFetchTask?.cancel()
        noticeDismissTask?.cancel()
    }

    var currentConfiguration: DailyPicksScoringConfiguration {
        DailyPicksScoringConfiguration(itemsPerRegion: libraryStore.dailyPicksPerRegionCount)
    }

    var itemsPerRegion: Int {
        libraryStore.dailyPicksPerRegionCount
    }

    func loadIfNeeded() async {
        let now = nowProvider()
        let dayKey = DailyPicksDayKey.string(for: now)
        let isSignedIn = sessionStore.isLoggedIn
        let accountMID = sessionStore.user?.mid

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
            cachedPool = diskStore.loadPoolCache(forDayKey: dayKey, accountMID: accountMID, isSignedIn: isSignedIn)
            snapshot = applyCurrentFilters(to: stored)
            errorMessage = nil
            return
        }

        await generateFromNetwork(forceResetShown: false, isPullRefresh: false)
    }

    func forceRefresh() async {
        await generateFromNetwork(forceResetShown: false, isPullRefresh: true)
    }

    func rotateBatch() async {
        let now = nowProvider()
        let dayKey = DailyPicksDayKey.string(for: now)
        let isSignedIn = sessionStore.isLoggedIn
        let accountMID = sessionStore.user?.mid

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
        let accountMID = sessionStore.user?.mid
        guard let pool = resolvedPoolCache(dayKey: dayKey, accountMID: accountMID, isSignedIn: isSignedIn) else {
            Task { await generateFromNetwork(forceResetShown: true, isPullRefresh: true) }
            return
        }
        let resetSnapshot = rescore(from: pool, excludedBVIDs: [], previousBatchIndex: 0, now: now)
        snapshot = resetSnapshot
        diskStore.save(snapshot: resetSnapshot, poolCache: pool)
        Haptics.light()
        presentNotice(.info, "已重置今日批次，回到第 1 批")
    }

    func updateItemsPerRegion(_ count: Int) {
        let clamped = DailyPicksScoringConfiguration.clampedItemsPerRegion(count)
        guard clamped != libraryStore.dailyPicksPerRegionCount else { return }
        libraryStore.setDailyPicksPerRegionCount(clamped)
        recomputeCurrentBatchInPlace()
        presentNotice(.info, "已设为每个分区推荐 \(clamped) 条")
    }

    func clearLocalCache() {
        activeFetchTask?.cancel()
        activeFetchTask = nil
        activeRequestToken = UUID()
        diskStore.clearAll()
        cachedPool = nil
        snapshot = nil
        errorMessage = nil
        isLoading = false
        isRefreshing = false
        Haptics.light()
        presentNotice(.info, "已清空本地每日必看缓存")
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
        rotateExcluded: Set<String>? = nil
    ) async {
        activeFetchTask?.cancel()
        let requestToken = UUID()
        activeRequestToken = requestToken

        let now = nowProvider()
        let dayKey = DailyPicksDayKey.string(for: now)
        let isSignedIn = sessionStore.isLoggedIn
        let accountMID = sessionStore.user?.mid
        let watched = libraryStore.watchedVideoBVIDs()
        let blocked = libraryStore.blockedHomeRecommendationUPMIDs
        let configuration = currentConfiguration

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
                excludedBVIDs: excluded,
                previousBatchIndex: previousBatchIndex,
                configuration: configuration,
                now: now)
        }
        activeFetchTask = fetchTask

        do {
            let result = try await withTaskCancellationHandler {
                try await fetchTask.value
            } onCancel: {
                fetchTask.cancel()
            }
            guard activeRequestToken == requestToken else { return }
            if result.snapshot.isEmpty, !excluded.isEmpty {
                presentNotice(.info, "今日新鲜候选已看完，可在右上角菜单重置今日批次")
            } else {
                cachedPool = result.poolCache
                snapshot = result.snapshot
                diskStore.save(snapshot: result.snapshot, poolCache: result.poolCache)
                if rotateExcluded != nil {
                    Haptics.light()
                    presentNotice(.info, "已刷新并换至第 \(result.snapshot.batchIndex) 批")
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

        if activeRequestToken == requestToken {
            activeFetchTask = nil
            isLoading = false
            isRefreshing = false
        }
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
        let profile = DailyPicksProfileBuilder.build(
            from: pool.signals, extraWatchedBVIDs: libraryStore.watchedVideoBVIDs(), now: now)
        return DailyPicksScoringEngine.generateSnapshot(
            dayKey: pool.dayKey,
            accountMID: pool.accountMID,
            isSignedIn: pool.isSignedIn,
            candidates: pool.candidates,
            profile: profile,
            blockedOwnerMIDs: libraryStore.blockedHomeRecommendationUPMIDs,
            excludedBVIDs: excludedBVIDs,
            previousBatchIndex: previousBatchIndex,
            degradedSources: pool.degradedSources,
            configuration: currentConfiguration,
            now: now)
    }

    private func recomputeCurrentBatchInPlace() {
        let now = nowProvider()
        let dayKey = DailyPicksDayKey.string(for: now)
        guard let current = snapshot,
            current.dayKey == dayKey,
            let pool = resolvedPoolCache(
                dayKey: dayKey, accountMID: current.accountMID, isSignedIn: current.isSignedIn)
        else { return }
        let currentlyDisplayed = Set(current.allDisplayedVideos.map(\.video.bvid))
        let priorExcluded = Set(current.shownBVIDsToday).subtracting(currentlyDisplayed)
        let recomputed = rescore(
            from: pool,
            excludedBVIDs: priorExcluded,
            previousBatchIndex: max(0, current.batchIndex - 1),
            now: now)
        if !recomputed.isEmpty {
            snapshot = recomputed
            diskStore.save(snapshot: recomputed, poolCache: pool)
        }
    }

    private func applyCurrentFilters(to snapshot: DailyPicksSnapshot) -> DailyPicksSnapshot {
        let blocked = libraryStore.blockedHomeRecommendationUPMIDs
        guard !blocked.isEmpty else { return snapshot }
        let filteredToday = snapshot.todayPicks.filter { item in
            guard let mid = item.video.ownerMID, mid > 0 else { return true }
            return !blocked.contains(Int64(mid))
        }
        let filteredSections = snapshot.regionSections.compactMap { section -> DailyPicksSection? in
            let items = section.items.filter { item in
                guard let mid = item.video.ownerMID, mid > 0 else { return true }
                return !blocked.contains(Int64(mid))
            }
            guard !items.isEmpty else { return nil }
            return DailyPicksSection(
                regionID: section.regionID, title: section.title, systemImage: section.systemImage,
                affinityScore: section.affinityScore, items: items)
        }
        return DailyPicksSnapshot(
            dayKey: snapshot.dayKey, generatedAt: snapshot.generatedAt, batchIndex: snapshot.batchIndex,
            isSignedIn: snapshot.isSignedIn, accountMID: snapshot.accountMID,
            profileSummary: snapshot.profileSummary, todayPicks: filteredToday, regionSections: filteredSections,
            degradedSources: snapshot.degradedSources, shownBVIDsToday: snapshot.shownBVIDsToday,
            hasRemainingCandidates: snapshot.hasRemainingCandidates)
    }

    private func observeStoreChanges() {
        libraryStore.$blockedHomeRecommendationUPMIDs.dropFirst().sink { [weak self] _ in
            guard let self, let current = self.snapshot else { return }
            self.snapshot = self.applyCurrentFilters(to: current)
        }.store(in: &cancellables)

        sessionStore.$user.dropFirst().sink { [weak self] _ in
            guard let self else { return }
            let nextKey = Self.accountKey(sessionStore: self.sessionStore)
            guard nextKey != self.lastObservedAccountKey else { return }
            self.lastObservedAccountKey = nextKey
            self.cachedPool = nil
            self.snapshot = nil
        }.store(in: &cancellables)
    }

    private func presentNotice(_ tone: DailyPicksNotice.Tone, _ message: String) {
        noticeDismissTask?.cancel()
        let next = DailyPicksNotice(tone: tone, message: message)
        notice = next
        noticeDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(3.0))
            guard !Task.isCancelled, self?.notice?.id == next.id else { return }
            self?.notice = nil
        }
    }

    private static func accountKey(sessionStore: SessionStore) -> String {
        "\(sessionStore.isLoggedIn)|\(sessionStore.user?.mid ?? 0)"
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
