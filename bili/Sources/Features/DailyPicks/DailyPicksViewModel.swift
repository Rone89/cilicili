import Combine
import Foundation
import UIKit

nonisolated struct DailyPicksNotice: Identifiable, Equatable, Sendable {
    enum Tone: Equatable, Sendable { case success, failure, info }
    let id = UUID()
    let tone: Tone
    let message: String
}

struct DailyPicksDisplayedCellGroups {
    let todayPicks: [HomeVideoCellModel]
    let growthPicks: [HomeVideoCellModel]
    let regionSectionsByID: [Int: [HomeVideoCellModel]]

    static let empty = DailyPicksDisplayedCellGroups(todayPicks: [], growthPicks: [], regionSectionsByID: [:])

    static func build(from snapshot: DailyPicksSnapshot?) -> Self {
        guard let snapshot else { return .empty }
        let today = snapshot.todayPicks.enumerated().map { HomeVideoCellModel(video: $1.videoItem, index: $0) }
        let growth = snapshot.growthPicks.enumerated().map { HomeVideoCellModel(video: $1.videoItem, index: $0) }
        var sectionsByID = [Int: [HomeVideoCellModel]](minimumCapacity: snapshot.regionSections.count)
        for section in snapshot.regionSections {
            sectionsByID[section.regionID] = section.items.enumerated().map {
                HomeVideoCellModel(video: $1.videoItem, index: $0)
            }
        }
        return Self(todayPicks: today, growthPicks: growth, regionSectionsByID: sectionsByID)
    }
}

@MainActor final class DailyPicksViewModel: ObservableObject, PortraitFeedSource {
    @Published private(set) var snapshot: DailyPicksSnapshot? {
        didSet { rebuildDisplayedCellGroupsIfNeeded() }
    }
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
    @Published private(set) var archivedDailySnapshots: [DailyPicksSnapshot] = [] {
        didSet { rebuildDisplayedCellGroupsIfNeeded() }
    }
    @Published private(set) var viewingArchiveDayKey: String? {
        didSet { rebuildDisplayedCellGroupsIfNeeded() }
    }
    @Published private(set) var isBatchAddingWatchLater = false
    @Published var isPoolSearchPresented = false
    @Published var poolSearchQuery = ""
    @Published private(set) var debouncedPoolSearchResults: [DailyPicksScoredVideo] = []
    private(set) var displayedCellGroups: DailyPicksDisplayedCellGroups = .empty
    private(set) var debouncedPoolSearchCells: [HomeVideoCellModel] = []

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
    private var poolSearchTask: Task<Void, Never>?
    private var cancellables: Set<AnyCancellable> = []
    private var lastObservedAccountKey: String = ""
    private var lastAppliedItemsPerRegion: Int
    private var lastAppliedRecommendationStyle: DailyPicksRecommendationStyle
    private var lastBuiltCellGroupsSnapshot: DailyPicksSnapshot?
    private var cachedPoolSearchKey: PoolSearchCacheKey?

    private nonisolated struct PoolSearchCacheKey: Equatable, Sendable {
        let query: String
        let isViewingArchive: Bool
        let displayedDayKey: String?
        let batchIndex: Int?
        let poolFetchedAt: TimeInterval?
        let watchedCount: Int
        let blockedCount: Int
        let diskRevision: UInt64
        let configuration: DailyPicksScoringConfiguration
    }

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
        poolSearchTask?.cancel()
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
        let key = makePoolSearchCacheKey(trimmedQuery: trimmed)
        if cachedPoolSearchKey == key {
            return debouncedPoolSearchResults
        }
        return filterDisplayedVideosInMemory(query: trimmed)
    }

    var poolSearchCells: [HomeVideoCellModel] {
        let trimmed = poolSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let key = makePoolSearchCacheKey(trimmedQuery: trimmed)
        if cachedPoolSearchKey == key {
            return debouncedPoolSearchCells
        }
        return filterDisplayedVideosInMemory(query: trimmed).enumerated().map {
            HomeVideoCellModel(video: $1.videoItem, index: $0)
        }
    }

    private func filterDisplayedVideosInMemory(query trimmed: String) -> [DailyPicksScoredVideo] {
        let terms = trimmed.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        return (displayedSnapshot?.allDisplayedVideos ?? []).filter { item in
            let haystack = "\(item.video.title) \(item.video.ownerName ?? "") \(item.primaryRegionTitle) \(item.reasonText)"
                .lowercased()
            return terms.allSatisfy { haystack.contains($0) }
        }
    }

    private func makePoolSearchCacheKey(trimmedQuery: String) -> PoolSearchCacheKey {
        PoolSearchCacheKey(
            query: trimmedQuery,
            isViewingArchive: isViewingArchive,
            displayedDayKey: displayedSnapshot?.dayKey,
            batchIndex: displayedSnapshot?.batchIndex,
            poolFetchedAt: cachedPool?.fetchedAt.timeIntervalSince1970,
            watchedCount: locallyWatchedBVIDs.count,
            blockedCount: libraryStore.blockedHomeRecommendationUPMIDs.count,
            diskRevision: diskStore.currentRevision,
            configuration: currentConfiguration)
    }

    private func clearPoolSearchCache() {
        poolSearchTask?.cancel()
        poolSearchTask = nil
        cachedPoolSearchKey = nil
        debouncedPoolSearchCells = []
        if !debouncedPoolSearchResults.isEmpty {
            debouncedPoolSearchResults = []
        }
    }

    private func schedulePoolSearch(for trimmed: String) {
        poolSearchTask?.cancel()
        poolSearchTask = nil
        guard isPoolSearchPresented, !trimmed.isEmpty else {
            clearPoolSearchCache()
            return
        }
        let key = makePoolSearchCacheKey(trimmedQuery: trimmed)
        if cachedPoolSearchKey == key {
            return
        }
        let now = nowProvider()
        if !isViewingArchive,
            let current = snapshot,
            let pool = resolvedPoolCache(
                dayKey: current.dayKey, accountMID: current.accountMID, isSignedIn: current.isSignedIn)
        {
            let watched = libraryStore.watchedVideoBVIDs().union(locallyWatchedBVIDs)
            let blocked = libraryStore.blockedHomeRecommendationUPMIDs
            let feedback = negativeFeedback
            let preferences = userPreferences
            let configuration = currentConfiguration
            let store = diskStore
            poolSearchTask = Task.detached(priority: .userInitiated) { [weak self] in
                guard !Task.isCancelled else { return }
                let statSnapshots = store.loadStatSnapshots()
                let profile = DailyPicksProfileBuilder.build(
                    from: pool.signals, extraWatchedBVIDs: watched, now: now)
                let results = DailyPicksScoringEngine.searchPool(
                    query: trimmed,
                    candidates: pool.candidates,
                    profile: profile,
                    blockedOwnerMIDs: blocked,
                    negativeFeedback: feedback,
                    userPreferences: preferences,
                    statSnapshots: statSnapshots,
                    configuration: configuration,
                    limit: 24,
                    now: now)
                guard !Task.isCancelled else { return }
                await MainActor.run { [weak self] in
                    guard let self, !Task.isCancelled, self.isPoolSearchPresented else { return }
                    let currentTrimmed = self.poolSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard currentTrimmed == trimmed,
                        self.makePoolSearchCacheKey(trimmedQuery: currentTrimmed) == key
                    else { return }
                    self.cachedPoolSearchKey = key
                    self.debouncedPoolSearchCells = results.enumerated().map {
                        HomeVideoCellModel(video: $1.videoItem, index: $0)
                    }
                    self.debouncedPoolSearchResults = results
                }
            }
        } else {
            let results = filterDisplayedVideosInMemory(query: trimmed)
            cachedPoolSearchKey = key
            debouncedPoolSearchCells = results.enumerated().map {
                HomeVideoCellModel(video: $1.videoItem, index: $0)
            }
            debouncedPoolSearchResults = results
        }
    }

    private func rebuildDisplayedCellGroupsIfNeeded() {
        let active = displayedSnapshot
        guard active != lastBuiltCellGroupsSnapshot else { return }
        lastBuiltCellGroupsSnapshot = active
        displayedCellGroups = DailyPicksDisplayedCellGroups.build(from: active)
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
            clearPoolSearchCache()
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
        clearPoolSearchCache()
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
        clearPoolSearchCache()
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
        $poolSearchQuery
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .removeDuplicates()
            .sink { [weak self] trimmed in
                guard let self else { return }
                if trimmed.isEmpty {
                    self.clearPoolSearchCache()
                }
            }
            .store(in: &cancellables)

        $poolSearchQuery
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .removeDuplicates()
            .debounce(for: .milliseconds(150), scheduler: DispatchQueue.main)
            .sink { [weak self] trimmed in
                guard let self, !trimmed.isEmpty else { return }
                self.schedulePoolSearch(for: trimmed)
            }
            .store(in: &cancellables)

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
            self.clearPoolSearchCache()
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
