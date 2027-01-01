import Foundation

struct HomeFeedRefreshMergeResult {
    let videos: [VideoItem]
    let lastSeenMarkerIndex: Int?
}

enum HomeFeedMergePolicy {
    static func refreshedFeed(
        fresh: [VideoItem], previousVideos: [VideoItem], mode: HomeFeedMode, preservesExistingRecommendations: Bool,
        usesNativeReplacement: Bool = false
    ) -> HomeFeedRefreshMergeResult {
        if usesNativeReplacement && !preservesExistingRecommendations {
            return HomeFeedRefreshMergeResult(videos: fresh, lastSeenMarkerIndex: nil)
        }
        if preservesExistingRecommendations {
            guard mode == .recommend, !fresh.isEmpty, !previousVideos.isEmpty else {
                return HomeFeedRefreshMergeResult(
                    videos: fresh.isEmpty ? previousVideos : fresh, lastSeenMarkerIndex: nil)
            }
            var seen = Set(fresh.map(\.id))
            let limit = previousVideos.count > 200 ? 50 : previousVideos.count
            let retained = previousVideos.prefix(limit).filter { seen.insert($0.id).inserted }
            return HomeFeedRefreshMergeResult(
                videos: fresh + retained, lastSeenMarkerIndex: retained.isEmpty ? nil : fresh.count)
        }
        guard mode == .recommend, !fresh.isEmpty, !previousVideos.isEmpty else {
            return HomeFeedRefreshMergeResult(videos: fresh, lastSeenMarkerIndex: nil)
        }
        var seen = Set(fresh.map(\.id))
        let retainedTail = previousVideos.prefix(50).filter { seen.insert($0.id).inserted }
        return HomeFeedRefreshMergeResult(videos: fresh + retainedTail, lastSeenMarkerIndex: nil)
    }
    static func uniqueAppendVideos(_ more: [VideoItem], to videos: [VideoItem]) -> [VideoItem] {
        let existing = Set(videos.map(\.id))
        return more.filter { !existing.contains($0.id) }
    }
}

nonisolated enum HomeFeedVisibleChangeDetector {
    static func hasVisibleChange(in page: [VideoItem], comparedTo previousIDs: [String]) -> Bool {
        guard !page.isEmpty else { return false }
        guard !previousIDs.isEmpty else { return true }
        return page.prefix(8).map(\.id) != Array(previousIDs.prefix(8))
    }
}

@MainActor final class HomeFeedPageCoordinator {
    let api: BiliAPIClient
    let libraryStore: LibraryStore
    /// The home feed uses `.home`; the portrait player's own stream pages a separate cursor (Issue #78).
    let recommendCursorScope: RecommendFeedCursorScope
    var freshIndex = 0
    var popularPage = 1
    private var appDuplicatePullOffset = 0
    private var lastAppDuplicatePullAt: Date?
    init(api: BiliAPIClient, libraryStore: LibraryStore, recommendCursorScope: RecommendFeedCursorScope = .home) {
        self.api = api
        self.libraryStore = libraryStore
        self.recommendCursorScope = recommendCursorScope
    }
    func usesGuestRecommendDiversity(for mode: HomeFeedMode) -> Bool {
        mode == .recommend && libraryStore.guestModeEnabled
    }
    func usesNativeAppRecommendSource(for mode: HomeFeedMode) -> Bool {
        mode == .recommend && libraryStore.homeRecommendFeedSourcePreference == .app
    }
    func filterFeedRecommendations(_ videos: [VideoItem]) -> [VideoItem] {
        VideoRecommendationFilter.filtered(
            HomeRecommendationFeedbackPolicy.filtered(
                videos, blockedMIDs: libraryStore.blockedHomeRecommendationUPMIDs),
            configuration: libraryStore.videoRecommendationFilterConfiguration, context: .feed)
    }
    func resetCursor(for mode: HomeFeedMode) {
        switch mode {
        case .recommend:
            freshIndex =
                (!usesNativeAppRecommendSource(for: mode) && usesGuestRecommendDiversity(for: mode))
                ? HomeGuestRecommendState.nextFreshIndex() : 0
            appDuplicatePullOffset = 0
            lastAppDuplicatePullAt = nil
        case .popular: popularPage = 1
        }
    }
    func advanceRefreshCursor(for mode: HomeFeedMode) {
        switch mode {
        case .recommend:
            if usesNativeAppRecommendSource(for: mode) {
                freshIndex = 0
            } else if usesGuestRecommendDiversity(for: mode) {
                freshIndex = max(freshIndex + 1, HomeGuestRecommendState.nextFreshIndex())
            } else {
                freshIndex += 1
            }
        case .popular: popularPage = 1
        }
    }
    func advanceCursor(for mode: HomeFeedMode) {
        switch mode {
        case .recommend:
            if !usesNativeAppRecommendSource(for: mode) && usesGuestRecommendDiversity(for: mode) {
                freshIndex = max(freshIndex + 1, HomeGuestRecommendState.nextFreshIndex())
            } else {
                freshIndex += 1
            }
        case .popular: popularPage += 1
        }
    }
    func rollbackCursor(for mode: HomeFeedMode) {
        switch mode {
        case .recommend: freshIndex = max(0, freshIndex - 1)
        case .popular: popularPage = max(1, popularPage - 1)
        }
    }
    func fetchCurrentPage(for mode: HomeFeedMode, existingIDs: Set<String>) async throws -> [VideoItem] {
        switch mode {
        case .recommend:
            if !usesNativeAppRecommendSource(for: mode) && usesGuestRecommendDiversity(for: mode) {
                return filterFeedRecommendations(
                    try await fetchGuestRecommendPage(excluding: existingIDs, minimumFreshCount: 10, maximumAttempts: 4)
                )
            }
            return filterFeedRecommendations(
                try await api.fetchRecommendFeed(
                    freshIndex: freshIndex, cursorScope: recommendCursorScope, isPullRefresh: false))
        case .popular: return try await api.fetchPopularVideos(page: popularPage)
        }
    }
    func fetchFreshPage(
        for mode: HomeFeedMode, replacing previousIDs: [String], minimumFreshCount: Int? = nil,
        maximumFreshCount: Int? = nil
    ) async throws -> [VideoItem] {
        switch mode {
        case .popular: return try await api.fetchPopularVideos(page: popularPage, bypassCache: !previousIDs.isEmpty)
        case .recommend:
            if usesNativeAppRecommendSource(for: mode) {
                let excluded = Set(previousIDs)
                var lastFiltered = [VideoItem]()
                var collected = [VideoItem]()
                var collectedIDs = Set<String>()
                let continuingDuplicateWalk =
                    !excluded.isEmpty && appDuplicatePullOffset > 0
                    && lastAppDuplicatePullAt.map { Date().timeIntervalSince($0) < 15 } == true
                if continuingDuplicateWalk {
                    appDuplicatePullOffset += 1
                    freshIndex = appDuplicatePullOffset
                } else {
                    appDuplicatePullOffset = 0
                    lastAppDuplicatePullAt = nil
                }
                let maxAttempts = excluded.isEmpty ? 1 : 3
                for attempt in 0..<maxAttempts {
                    if attempt > 0 {
                        appDuplicatePullOffset += 1
                        freshIndex = max(1, appDuplicatePullOffset)
                        lastAppDuplicatePullAt = Date()
                    }
                    let filtered = filterFeedRecommendations(
                        try await api.fetchRecommendFeed(
                            freshIndex: freshIndex, limit: maximumFreshCount, cursorScope: recommendCursorScope,
                            isPullRefresh: true))
                    lastFiltered = filtered
                    guard !excluded.isEmpty else { return filtered }
                    for video in filtered where !video.id.isEmpty && !excluded.contains(video.id) {
                        if collectedIDs.insert(video.id).inserted { collected.append(video) }
                    }
                    if !collected.isEmpty,
                        minimumFreshCount == nil || collected.count >= min(minimumFreshCount ?? 0, 6)
                    {
                        if attempt == 0 && !continuingDuplicateWalk {
                            appDuplicatePullOffset = 0
                            lastAppDuplicatePullAt = nil
                        } else if continuingDuplicateWalk {
                            lastAppDuplicatePullAt = Date()
                        }
                        break
                    }
                }
                if !collected.isEmpty {
                    let limit = maximumFreshCount ?? collected.count
                    return Array(collected.prefix(limit))
                }
                return lastFiltered
            }
            if usesGuestRecommendDiversity(for: mode) {
                return filterFeedRecommendations(
                    try await fetchGuestRecommendPage(
                        excluding: Set(previousIDs),
                        minimumFreshCount: minimumFreshCount ?? (previousIDs.isEmpty ? 14 : 10),
                        maximumFreshCount: maximumFreshCount, maximumAttempts: 5))
            }
            if let minimumFreshCount {
                return filterFeedRecommendations(
                    try await fetchUniqueRecommendRefreshPage(
                        excluding: Set(previousIDs), minimumFreshCount: minimumFreshCount,
                        maximumFreshCount: maximumFreshCount, maximumAttempts: 5))
            }
            var lastPage = [VideoItem]()
            for attempt in 0..<5 {
                if attempt > 0 { freshIndex += 1 }
                let filtered = filterFeedRecommendations(
                    try await api.fetchRecommendFeed(
                        freshIndex: freshIndex, limit: maximumFreshCount, cursorScope: recommendCursorScope,
                        isPullRefresh: true))
                lastPage = filtered
                if HomeFeedVisibleChangeDetector.hasVisibleChange(in: filtered, comparedTo: previousIDs) {
                    return filtered
                }
            }
            return lastPage
        }
    }
    func fetchGuestRecommendPage(
        excluding excludedIDs: Set<String>, minimumFreshCount: Int, maximumFreshCount: Int? = nil, maximumAttempts: Int
    ) async throws -> [VideoItem] {
        var accumulator = HomeGuestRecommendPageAccumulator(
            excludedIDs: excludedIDs, recentExposureIDs: HomeGuestRecommendState.recentExposureIDs(),
            minimumFreshCount: minimumFreshCount, maximumFreshCount: maximumFreshCount)
        var lastRawPage = [VideoItem]()
        for attempt in 0..<maximumAttempts {
            if attempt > 0 { freshIndex += 1 }
            let page = try await api.fetchRecommendFeed(
                freshIndex: freshIndex, limit: maximumFreshCount, cursorScope: recommendCursorScope)
            lastRawPage = page
            accumulator.append(page)
            if accumulator.hasEnoughFreshVideos { break }
        }
        // Only the home feed advances the shared guest cursor; another stream reads it but never moves it.
        if recommendCursorScope == .home { HomeGuestRecommendState.storeNextFreshIndex(after: freshIndex) }
        return accumulator.resolvedPage(lastRawPage: lastRawPage)
    }
    func fetchUniqueRecommendRefreshPage(
        excluding excludedIDs: Set<String>, minimumFreshCount: Int, maximumFreshCount: Int? = nil, maximumAttempts: Int
    ) async throws -> [VideoItem] {
        let limit = maximumFreshCount ?? minimumFreshCount
        var freshVideos = [VideoItem]()
        var freshIDs = Set<String>()
        var lastRawPage = [VideoItem]()
        for attempt in 0..<maximumAttempts {
            if attempt > 0 { freshIndex += 1 }
            let page = try await api.fetchRecommendFeed(
                freshIndex: freshIndex, limit: maximumFreshCount, cursorScope: recommendCursorScope,
                isPullRefresh: true)
            lastRawPage = page
            for video in page where !video.id.isEmpty && !excludedIDs.contains(video.id) {
                if freshIDs.insert(video.id).inserted {
                    freshVideos.append(video)
                    if freshVideos.count >= minimumFreshCount { break }
                }
            }
            if freshVideos.count >= minimumFreshCount { break }
        }
        return Array((freshVideos.isEmpty ? lastRawPage : freshVideos).prefix(limit))
    }
}

private nonisolated struct HomeGuestRecommendPageAccumulator {
    let excludedIDs: Set<String>
    let minimumFreshCount: Int
    let maximumFreshCount: Int?
    var exposureIDs: Set<String>
    var freshVideos = [VideoItem]()
    var freshIDs = Set<String>()
    var fallbackVideos = [VideoItem]()
    var fallbackIDs = Set<String>()
    init(
        excludedIDs: Set<String>, recentExposureIDs: Set<String>, minimumFreshCount: Int, maximumFreshCount: Int? = nil
    ) {
        self.excludedIDs = excludedIDs
        self.minimumFreshCount = minimumFreshCount
        self.maximumFreshCount = maximumFreshCount
        self.exposureIDs = recentExposureIDs.union(excludedIDs)
    }
    var hasEnoughFreshVideos: Bool { freshVideos.count >= minimumFreshCount }
    mutating func append(_ page: [VideoItem]) {
        for video in page where !video.id.isEmpty {
            if !excludedIDs.contains(video.id), fallbackIDs.insert(video.id).inserted { fallbackVideos.append(video) }
            if !exposureIDs.contains(video.id), freshIDs.insert(video.id).inserted {
                freshVideos.append(video)
                exposureIDs.insert(video.id)
            }
        }
    }
    func resolvedPage(lastRawPage: [VideoItem]) -> [VideoItem] {
        guard !freshVideos.isEmpty else { return limited(fallbackVideos.isEmpty ? lastRawPage : fallbackVideos) }
        let target = max(minimumFreshCount, min(20, fallbackVideos.count))
        let resolvedTarget = maximumFreshCount.map { min(target, $0) } ?? target
        guard freshVideos.count < resolvedTarget else { return limited(freshVideos) }
        var merged = freshVideos
        var mergedIDs = Set(freshVideos.map(\.id))
        for video in fallbackVideos where mergedIDs.insert(video.id).inserted {
            merged.append(video)
            if merged.count >= resolvedTarget { break }
        }
        return limited(merged)
    }
    private func limited(_ videos: [VideoItem]) -> [VideoItem] {
        guard let maximumFreshCount, videos.count > maximumFreshCount else { return videos }
        return Array(videos.prefix(maximumFreshCount))
    }
}

enum HomeGuestRecommendState {
    static let exposureKey = "cc.bili.home.guestRecommend.exposure.v1"
    private static let cursorKey = "cc.bili.home.guestRecommend.cursor.v1"
    static let maxExposureAge: TimeInterval = 24 * 60 * 60
    static let maxExposureCount = 900
    nonisolated struct ExposureSnapshot: Codable { let entries: [ExposureEntry] }
    nonisolated struct ExposureEntry: Codable {
        let id: String
        let exposedAt: Date
    }
    static func recentExposureIDs(now: Date = Date()) -> Set<String> { Set(prunedEntries(now: now).map(\.id)) }
    static func recordExposure(_ videos: [VideoItem], now: Date = Date()) {
        let ids = videos.map(\.id).filter { !$0.isEmpty }
        guard !ids.isEmpty else { return }
        let newIDSet = Set(ids)
        var entries = prunedEntries(now: now).filter { !newIDSet.contains($0.id) }
        entries.append(contentsOf: ids.map { ExposureEntry(id: $0, exposedAt: now) })
        save(Array(entries.suffix(maxExposureCount)))
    }
    static func nextFreshIndex() -> Int { max(0, UserDefaults.standard.object(forKey: cursorKey) as? Int ?? 0) }
    static func storeNextFreshIndex(after currentIndex: Int) {
        UserDefaults.standard.set(max(nextFreshIndex(), currentIndex + 1), forKey: cursorKey)
    }
    static func prunedEntries(now: Date = Date()) -> [ExposureEntry] {
        let loaded =
            UserDefaults.standard.data(forKey: exposureKey).flatMap {
                try? JSONDecoder.bili.decode(ExposureSnapshot.self, from: $0)
            }?.entries ?? []
        let pruned = Array(
            loaded.filter { now.timeIntervalSince($0.exposedAt) < maxExposureAge }.suffix(maxExposureCount))
        if pruned.count != loaded.count { save(pruned) }
        return pruned
    }
    private static func save(_ entries: [ExposureEntry]) {
        if let data = try? JSONEncoder.bili.encode(ExposureSnapshot(entries: entries)) {
            UserDefaults.standard.set(data, forKey: exposureKey)
        }
    }
}

nonisolated enum VideoRecommendationFilterContext: Sendable { case feed, related }

nonisolated struct VideoRecommendationFilterConfiguration: Equatable, Sendable {
    let minimumDurationSeconds, minimumViewCount, minimumLikeRatioPercent: Int
    let blockedKeywords: [String]
    let normalizedBlockedKeywords: [String]
    let appliesToRelatedVideos, blocksChargingVideos: Bool
    init(
        minimumDurationSeconds: Int, minimumViewCount: Int, minimumLikeRatioPercent: Int, blockedKeywords: [String],
        appliesToRelatedVideos: Bool, blocksChargingVideos: Bool = false
    ) {
        self.minimumDurationSeconds = minimumDurationSeconds
        self.minimumViewCount = minimumViewCount
        self.minimumLikeRatioPercent = minimumLikeRatioPercent
        self.blockedKeywords = blockedKeywords
        self.normalizedBlockedKeywords = blockedKeywords.map(VideoRecommendationFilter.normalizedKeywordText)
        self.appliesToRelatedVideos = appliesToRelatedVideos
        self.blocksChargingVideos = blocksChargingVideos
    }
    var isRecommendRuleActive: Bool {
        minimumDurationSeconds > 0 || minimumViewCount > 0 || minimumLikeRatioPercent > 0 || !blockedKeywords.isEmpty
    }
    var isActive: Bool { isRecommendRuleActive || blocksChargingVideos }
}

nonisolated enum VideoRecommendationFilter {
    static func filtered(
        _ videos: [VideoItem], configuration: VideoRecommendationFilterConfiguration,
        context: VideoRecommendationFilterContext
    ) -> [VideoItem] {
        guard configuration.isActive else { return videos }
        let appliesRecommendRules =
            configuration.isRecommendRuleActive && (context == .feed || configuration.appliesToRelatedVideos)
        guard appliesRecommendRules || configuration.blocksChargingVideos else { return videos }
        return videos.filter { video in
            if configuration.blocksChargingVideos, video.isChargingExclusive { return false }
            return appliesRecommendRules ? includes(video, configuration: configuration) : true
        }
    }
    static func includes(_ video: VideoItem, configuration: VideoRecommendationFilterConfiguration) -> Bool {
        if configuration.blocksChargingVideos, video.isChargingExclusive { return false }
        if configuration.minimumDurationSeconds > 0, let d = video.duration, d > 0,
            d < configuration.minimumDurationSeconds
        {
            return false
        }
        if configuration.minimumViewCount > 0, let v = video.stat?.view, v >= 0, v < configuration.minimumViewCount {
            return false
        }
        if configuration.minimumLikeRatioPercent > 0, let like = video.stat?.like, let view = video.stat?.view,
            like >= 0, view > 0, like * 100 < configuration.minimumLikeRatioPercent * view
        {
            return false
        }
        if !configuration.normalizedBlockedKeywords.isEmpty {
            let title = normalizedKeywordText(video.title)
            if configuration.normalizedBlockedKeywords.contains(where: { title.contains($0) }) {
                return false
            }
        }
        return true
    }
    static func normalizedKeywordText(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
    }
}

@MainActor extension LibraryStore {
    var videoRecommendationFilterConfiguration: VideoRecommendationFilterConfiguration {
        VideoRecommendationFilterConfiguration(
            minimumDurationSeconds: recommendMinimumDurationSeconds, minimumViewCount: recommendMinimumViewCount,
            minimumLikeRatioPercent: recommendMinimumLikeRatioPercent, blockedKeywords: blockedRecommendKeywords,
            appliesToRelatedVideos: appliesRecommendFiltersToRelatedVideos, blocksChargingVideos: blocksChargingVideos)
    }
}
