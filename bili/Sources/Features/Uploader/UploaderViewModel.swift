import Combine
import Foundation

enum UploaderVideoOrder: String, CaseIterable, Identifiable, Sendable {
    case pubdate, click
    var id: String { rawValue }
    var title: String { self == .pubdate ? "最新发布" : "最多播放" }
}

enum UploaderSpaceLibraryKind: String, Hashable {
    case favorites, bangumi
    var title: String { self == .favorites ? "收藏" : "追番" }
}

struct UploaderVideoCategoryBucket: Equatable {
    var videos: [VideoItem] = []
    var state: LoadingState = .idle
    var page: Int = 1
    var totalCount: Int?
    var hasMore = true
    var videoOrder: UploaderVideoOrder = .pubdate
    var collectionSort: UploaderCollectionSortOrder = .newestFirst
}

struct UploaderOpusCategoryBucket: Equatable {
    var items: [UploaderSpaceOpusItem] = []
    var state: LoadingState = .idle
    var offset: String?
    var hasMore = true
}

@MainActor final class UploaderViewModel: ObservableObject {
    @Published var profile: UploaderProfile?
    @Published var videos: [VideoItem] = []
    @Published var state: LoadingState = .idle
    @Published private(set) var profileState: LoadingState = .idle
    @Published private(set) var isFollowing = false
    @Published private(set) var followerCount: Int?
    @Published private(set) var followingCount: Int?
    @Published private(set) var likeCount: Int?
    @Published private(set) var archiveCount: Int?
    @Published private(set) var isMutatingFollow = false
    @Published var followMessage: String?
    @Published private(set) var videoOrder: UploaderVideoOrder = .pubdate
    @Published private(set) var hasMoreVideos = true
    @Published var dynamicItems: [DynamicFeedItem] = []
    @Published var dynamicState: LoadingState = .idle
    let seedOwner: VideoOwner
    let viewerIdentity: UploaderSpaceRequestIdentity
    @Published private(set) var spaceOverview: UploaderSpaceOverview?
    @Published private(set) var spaceOverviewState: LoadingState = .idle
    @Published private(set) var ownSpaceFavorites: UploaderSpaceFavoriteGroup?
    @Published private(set) var ownSpaceFavoritesState: LoadingState = .idle
    @Published private(set) var ownSpaceBangumi: UploaderSpaceVideoGroup?
    @Published private(set) var ownSpaceBangumiState: LoadingState = .idle
    @Published private(set) var viewerRelationState: LoadingState = .idle
    @Published private(set) var ownBangumiItems: [UploaderSpaceVideoPreview] = []
    @Published private(set) var ownBangumiListState: LoadingState = .idle
    @Published private(set) var ownBangumiLoadMoreState: LoadingState = .idle
    @Published private(set) var ownBangumiHasMore = false
    @Published private(set) var favoriteFolderPreviews: [Int: [AccountVideoEntry]] = [:]
    @Published private(set) var favoriteFolderPreviewStates: [Int: LoadingState] = [:]
    @Published private(set) var selectedSubmissionCategory: UploaderSubmissionCategory = .allVideos
    @Published private(set) var submissionCategories: [UploaderSubmissionCategory] = [.allVideos]
    @Published private(set) var isLoadingSubmissionCategories = false
    @Published private(set) var categoryVideoBuckets: [UploaderSubmissionCategory: UploaderVideoCategoryBucket] = [:]
    @Published private(set) var opusBucket = UploaderOpusCategoryBucket()
    private nonisolated static let paginationPrefetchWindow = FeedPaginationWindow(6)
    private let api: BiliAPIClient
    private let viewerSnapshot: BiliAPIClient.RequestSnapshot
    private let uploaderVideosTimeoutNanoseconds: UInt64 = 8_000_000_000
    private var ownBangumiPage = 0
    private var isLoadingSpaceOverview = false
    private var videoCoverPrefetchTask: Task<Void, Never>?
    private var page = 1
    private var videoCursor: UploaderVideoPageCursor?
    private var dynamicOffset: String?
    private var dynamicHasMore = true
    private var hasLoadedSubmissionCategories = false
    private var discoveredCollections: [UploaderSpaceCollection] = []
    private var discoveredChargingAvailable = false
    private var discoveredOpusAvailable = false
    private var activeCategoryRequestTokens: [UploaderSubmissionCategory: UUID] = [:]
    private var deletionCancellable: AnyCancellable?
    init(seedOwner: VideoOwner, api: BiliAPIClient) {
        self.seedOwner = seedOwner
        self.api = api
        viewerSnapshot = api.requestSnapshot()
        viewerIdentity = UploaderSpaceRequestIdentity(viewerSnapshot)
        deletionCancellable = NotificationCenter.default.publisher(for: .biliDynamicDidDelete)
            .receive(on: RunLoop.main)
            .sink { [weak self] notification in
                guard let self, let deletedID = DynamicMutationBroadcast.deletedDynamicID(from: notification) else {
                    return
                }
                self.removeDynamicLocally(id: deletedID)
            }
    }
    func removeDynamicLocally(id: String) {
        if dynamicItems.contains(where: { $0.idStr == id }) {
            dynamicItems.removeAll { $0.idStr == id }
        }
    }
    var spaceSections: [UploaderSpaceSection] {
        isOwnSpace ? UploaderSpaceSection.allCases : [.home, .dynamics, .videos]
    }
    var favoritePreview: UploaderSpaceFavoriteGroup? {
        if let group = spaceOverview?.favorites, group.items.contains(where: { $0.folder.id > 0 }) { return group }
        return ownSpaceFavorites ?? spaceOverview?.favorites
    }
    var bangumiPreview: UploaderSpaceVideoGroup? {
        if let group = spaceOverview?.bangumi, group.items.contains(where: { $0.seasonID != nil }) { return group }
        return ownSpaceBangumi ?? spaceOverview?.bangumi
    }
    var isCurrentViewerContext: Bool { viewerIdentity == UploaderSpaceRequestIdentity(api.requestSnapshot()) }
    private var canApplyResponse: Bool { isCurrentViewerContext && !Task.isCancelled }
    var canChangeRelation: Bool {
        isCurrentViewerContext && viewerIdentity.isLoggedIn && viewerIdentity.isPurposeEnabled
            && !viewerIdentity.guestModeEnabled && !isOwnSpace
    }
    var isOwnSpace: Bool { viewerIdentity.ownsSpace(mid: seedOwner.mid) }
    var hasMoreDynamicItems: Bool { dynamicHasMore }
    func loadInitial() async { await loadSpaceOverview() }
    func loadSpaceOverview(force: Bool = false) async {
        guard isCurrentViewerContext, !isLoadingSpaceOverview, force || spaceOverviewState == .idle else { return }
        isLoadingSpaceOverview = true
        spaceOverviewState = .loading
        profileState = .loading
        defer {
            isLoadingSpaceOverview = false
            if Task.isCancelled && isCurrentViewerContext {
                spaceOverviewState = .idle
                profileState = profile == nil ? .idle : .loaded
            }
        }
        do {
            let overview = try await api.fetchUploaderSpaceOverview(mid: seedOwner.mid, snapshot: viewerSnapshot)
            guard canApplyResponse else { return }
            spaceOverview = overview
            applyProfile(overview.profile, preservesUnknownFollowing: false)
            spaceOverviewState = .loaded
            profileState = .loaded
        } catch {
            guard canApplyResponse else { return }
            let overviewError = error.localizedDescription
            do {
                let fallback = try await api.fetchUploaderSpaceProfileFallback(
                    mid: seedOwner.mid, snapshot: viewerSnapshot)
                guard canApplyResponse else { return }
                applyProfile(fallback)
                profileState = .loaded
            } catch {
                guard canApplyResponse else { return }
                profileState = .failed(error.localizedDescription)
            }
            if canApplyResponse { spaceOverviewState = .failed(overviewError) }
        }
        guard canApplyResponse else { return }
        if spaceOverviewState == .loaded && spaceOverview?.profile.following == nil {
            await loadViewerRelation(force: force)
        }
        guard canApplyResponse else { return }
        await loadOwnSpaceFavorites(force: force)
        guard canApplyResponse else { return }
        await loadOwnSpaceBangumi(force: force)
    }
    func loadOwnSpaceFavorites(force: Bool = false, requiresCompleteList: Bool = false) async {
        guard isOwnSpace, canApplyResponse, !ownSpaceFavoritesState.isLoading,
            requiresCompleteList || spaceOverview?.favorites?.items.contains(where: { $0.folder.id > 0 }) != true,
            force || ownSpaceFavoritesState == .idle
        else { return }
        ownSpaceFavoritesState = .loading
        defer { if Task.isCancelled, isCurrentViewerContext { ownSpaceFavoritesState = .idle } }
        do {
            let group = try await api.fetchOwnSpaceFavoritePreview(mid: seedOwner.mid, snapshot: viewerSnapshot)
            guard canApplyResponse else { return }
            ownSpaceFavorites = group
            ownSpaceFavoritesState = .loaded
        } catch { if canApplyResponse { ownSpaceFavoritesState = .failed(error.localizedDescription) } }
    }
    func loadViewerRelation(force: Bool = false) async {
        guard canChangeRelation, !Task.isCancelled, !viewerRelationState.isLoading,
            force || viewerRelationState == .idle
        else { return }
        viewerRelationState = .loading
        defer { if Task.isCancelled { viewerRelationState = .idle } }
        do {
            let relation = try await api.fetchSpaceViewerRelation(mid: seedOwner.mid, snapshot: viewerSnapshot)
            guard canApplyResponse else { return }
            applyProfile(relation.profilePatch)
            viewerRelationState = .loaded
        } catch { if canApplyResponse { viewerRelationState = .failed(error.localizedDescription) } }
    }
    func loadFavoriteFolderPreviews(folderIDs: [Int], force: Bool = false) async {
        var seen = Set<Int>()
        for folderID in folderIDs where folderID > 0 && seen.insert(folderID).inserted {
            guard canApplyResponse else { return }
            let current = favoriteFolderPreviewStates[folderID] ?? .idle
            guard !current.isLoading, force || current == .idle else { continue }
            favoriteFolderPreviewStates[folderID] = .loading
            do {
                let result = try await api.fetchFavoriteFolderVideoPage(
                    folderID: folderID, pageSize: 3, viewerSnapshot: viewerSnapshot)
                guard canApplyResponse else {
                    if Task.isCancelled { favoriteFolderPreviewStates[folderID] = .idle }
                    return
                }
                var entryIDs = Set<String>()
                favoriteFolderPreviews[folderID] = Array(
                    result.entries.filter { entryIDs.insert($0.id).inserted }.prefix(3))
                favoriteFolderPreviewStates[folderID] = .loaded
            } catch {
                guard canApplyResponse else {
                    if Task.isCancelled { favoriteFolderPreviewStates[folderID] = .idle }
                    return
                }
                favoriteFolderPreviewStates[folderID] = .failed(error.localizedDescription)
            }
        }
    }
    func loadOwnSpaceBangumi(force: Bool = false) async {
        guard isOwnSpace, canApplyResponse, !ownSpaceBangumiState.isLoading,
            spaceOverview?.bangumi?.items.contains(where: { $0.seasonID != nil }) != true,
            force || ownSpaceBangumiState == .idle
        else { return }
        ownSpaceBangumiState = .loading
        defer { if Task.isCancelled, isCurrentViewerContext { ownSpaceBangumiState = .idle } }
        do {
            let group = try await api.fetchOwnSpaceBangumiPreview(mid: seedOwner.mid, snapshot: viewerSnapshot)
            guard canApplyResponse else { return }
            ownSpaceBangumi = group
            ownSpaceBangumiState = .loaded
        } catch { if canApplyResponse { ownSpaceBangumiState = .failed(error.localizedDescription) } }
    }
    func loadOwnBangumiList(force: Bool = false) async {
        guard isOwnSpace, canApplyResponse, !ownBangumiListState.isLoading, !ownBangumiLoadMoreState.isLoading,
            force || ownBangumiListState == .idle
        else { return }
        ownBangumiListState = .loading
        defer { if Task.isCancelled { ownBangumiListState = .idle } }
        do {
            let result = try await api.fetchOwnSpaceBangumiPage(mid: seedOwner.mid, snapshot: viewerSnapshot, page: 1)
            guard canApplyResponse else { return }
            var seen = Set<Int>()
            ownBangumiItems = result.list.filter { $0.seasonID.map { seen.insert($0).inserted } == true }
            ownBangumiPage = 1
            ownBangumiHasMore =
                !ownBangumiItems.isEmpty
                && (result.total.map { ownBangumiItems.count < $0 } ?? (result.list.count == 20))
            ownBangumiLoadMoreState = .idle
            ownBangumiListState = .loaded
        } catch { if canApplyResponse { ownBangumiListState = .failed(error.localizedDescription) } }
    }
    func loadMoreOwnBangumiIfNeeded(seasonID: Int?) async {
        guard seasonID != nil, seasonID == ownBangumiItems.last?.seasonID, ownBangumiLoadMoreState == .idle else {
            return
        }
        await loadMoreOwnBangumi()
    }
    func loadMoreOwnBangumi() async {
        guard isOwnSpace, canApplyResponse, ownBangumiHasMore, !ownBangumiListState.isLoading,
            !ownBangumiLoadMoreState.isLoading
        else { return }
        ownBangumiLoadMoreState = .loading
        defer { if Task.isCancelled { ownBangumiLoadMoreState = .idle } }
        do {
            let result = try await api.fetchOwnSpaceBangumiPage(
                mid: seedOwner.mid, snapshot: viewerSnapshot, page: ownBangumiPage + 1)
            guard canApplyResponse else { return }
            var seen = Set(ownBangumiItems.compactMap(\.seasonID))
            let incoming = result.list.filter { $0.seasonID.map { seen.insert($0).inserted } == true }
            ownBangumiItems.append(contentsOf: incoming)
            ownBangumiPage += 1
            ownBangumiHasMore =
                !incoming.isEmpty && (result.total.map { ownBangumiItems.count < $0 } ?? (result.list.count == 20))
            ownBangumiLoadMoreState = .idle
        } catch { if canApplyResponse { ownBangumiLoadMoreState = .failed(error.localizedDescription) } }
    }
    func loadVideosIfNeeded() async {
        guard isCurrentViewerContext else { return }
        async let categoriesTask: Void = loadSubmissionCategoriesIfNeeded()
        if state != .loaded && !state.isLoading {
            await refresh()
        }
        _ = await categoriesTask
    }

    var currentOwnerSnapshot: VideoOwner {
        VideoOwner(
            mid: seedOwner.mid,
            name: profile?.card?.name ?? seedOwner.name,
            face: profile?.card?.face ?? seedOwner.face)
    }

    var activeSubmissionVideos: [VideoItem] {
        switch selectedSubmissionCategory {
        case .allVideos:
            videos
        case .opus:
            []
        case .charging, .season, .series:
            categoryVideoBuckets[selectedSubmissionCategory]?.videos ?? []
        }
    }

    var activeSubmissionLoadingState: LoadingState {
        switch selectedSubmissionCategory {
        case .allVideos:
            state
        case .opus:
            opusBucket.state
        case .charging, .season, .series:
            categoryVideoBuckets[selectedSubmissionCategory]?.state ?? .idle
        }
    }

    var activeSubmissionHasMore: Bool {
        switch selectedSubmissionCategory {
        case .allVideos:
            hasMoreVideos
        case .opus:
            opusBucket.hasMore
        case .charging, .season, .series:
            categoryVideoBuckets[selectedSubmissionCategory]?.hasMore ?? true
        }
    }

    var activeSubmissionTotalCount: Int? {
        switch selectedSubmissionCategory {
        case .allVideos:
            archiveCount
        case .opus:
            opusBucket.items.isEmpty ? nil : (opusBucket.hasMore ? nil : opusBucket.items.count)
        case .charging:
            categoryVideoBuckets[.charging]?.totalCount ?? (activeSubmissionVideos.isEmpty ? nil : activeSubmissionVideos.count)
        case .season(let collection), .series(let collection):
            categoryVideoBuckets[selectedSubmissionCategory]?.totalCount
                ?? (collection.totalCount > 0 ? collection.totalCount : nil)
        }
    }

    var activeVideoOrder: UploaderVideoOrder {
        switch selectedSubmissionCategory {
        case .allVideos:
            videoOrder
        case .charging:
            categoryVideoBuckets[.charging]?.videoOrder ?? .pubdate
        case .opus, .season, .series:
            .pubdate
        }
    }

    var activeCollectionSortOrder: UploaderCollectionSortOrder {
        categoryVideoBuckets[selectedSubmissionCategory]?.collectionSort ?? .newestFirst
    }

    func badgeCount(for category: UploaderSubmissionCategory) -> Int? {
        switch category {
        case .allVideos:
            archiveCount
        case .charging:
            categoryVideoBuckets[.charging]?.totalCount
        case .opus:
            opusBucket.items.isEmpty ? nil : (opusBucket.hasMore ? nil : opusBucket.items.count)
        case .season(let collection), .series(let collection):
            collection.totalCount > 0 ? collection.totalCount : nil
        }
    }

    func loadSubmissionCategoriesIfNeeded(force: Bool = false) async {
        guard isCurrentViewerContext, !isLoadingSubmissionCategories, force || !hasLoadedSubmissionCategories else {
            return
        }
        isLoadingSubmissionCategories = true
        defer { isLoadingSubmissionCategories = false }

        let mid = seedOwner.mid
        async let collectionsResult = try? api.fetchUploaderSeasonsSeriesList(mid: mid)
        async let chargingResult = try? api.fetchUploaderChargingVideoPage(mid: mid, page: 1, order: .pubdate)
        async let opusResult = try? api.fetchUploaderOpusPage(mid: mid, offset: nil)

        let collections = await collectionsResult
        let chargingPage = await chargingResult
        let opusPage = await opusResult
        guard canApplyResponse else { return }

        if let collections {
            discoveredCollections = collections
        }
        if let chargingPage, !chargingPage.videos.isEmpty || (chargingPage.totalCount ?? 0) > 0 {
            discoveredChargingAvailable = true
            let existing = categoryVideoBuckets[.charging] ?? UploaderVideoCategoryBucket()
            if force || existing.state == .idle {
                var next = existing
                next.videos = chargingPage.videos
                next.page = 1
                next.totalCount = chargingPage.totalCount ?? chargingPage.videos.count
                next.hasMore = chargingPage.hasMore && !chargingPage.videos.isEmpty
                next.state = .loaded
                categoryVideoBuckets[.charging] = next
            }
        }
        if let opusPage, !opusPage.items.isEmpty {
            discoveredOpusAvailable = true
            if force || opusBucket.state == .idle {
                opusBucket = UploaderOpusCategoryBucket(
                    items: opusPage.items,
                    state: .loaded,
                    offset: opusPage.nextOffset,
                    hasMore: opusPage.hasMore)
            }
        }
        hasLoadedSubmissionCategories = true
        rebuildSubmissionCategories()
    }

    func selectSubmissionCategory(_ category: UploaderSubmissionCategory) async {
        guard isCurrentViewerContext else { return }
        selectedSubmissionCategory = category
        switch category {
        case .allVideos:
            await loadVideosIfNeeded()
        case .opus:
            await loadOpusIfNeeded()
        case .charging, .season, .series:
            await loadCategoryVideosIfNeeded(category)
        }
    }

    func refreshActiveSubmissionCategory() async {
        guard isCurrentViewerContext else { return }
        switch selectedSubmissionCategory {
        case .allVideos:
            async let categoriesTask: Void = loadSubmissionCategoriesIfNeeded(force: true)
            await refresh()
            _ = await categoriesTask
        case .opus:
            await refreshOpus()
        case .charging, .season, .series:
            await refreshCategoryVideos(selectedSubmissionCategory)
        }
    }

    func loadMoreActiveSubmissionIfNeeded(currentVideo: VideoItem?) async {
        switch selectedSubmissionCategory {
        case .allVideos:
            await loadMoreIfNeeded(current: currentVideo)
        case .charging, .season, .series:
            await loadMoreCategoryVideosIfNeeded(selectedSubmissionCategory, current: currentVideo)
        case .opus:
            break
        }
    }

    func loadMoreOpusIfNeeded(currentOpus: UploaderSpaceOpusItem?) async {
        guard isCurrentViewerContext,
            let currentOpus,
            opusBucket.hasMore,
            !opusBucket.state.isLoading,
            FeedPaginationWindow(4).contains(currentOpus, in: opusBucket.items)
        else { return }
        await loadMoreOpus()
    }

    func changeActiveVideoOrder(_ order: UploaderVideoOrder) async {
        switch selectedSubmissionCategory {
        case .allVideos:
            await changeVideoOrder(order)
        case .charging:
            var bucket = categoryVideoBuckets[.charging] ?? UploaderVideoCategoryBucket()
            guard order != bucket.videoOrder else { return }
            bucket.videoOrder = order
            bucket.videos = []
            bucket.page = 1
            bucket.state = .idle
            categoryVideoBuckets[.charging] = bucket
            await refreshCategoryVideos(.charging)
        case .opus, .season, .series:
            break
        }
    }

    func changeActiveCollectionSortOrder(_ sortOrder: UploaderCollectionSortOrder) async {
        let category = selectedSubmissionCategory
        guard category.supportsCollectionSort else { return }
        var bucket = categoryVideoBuckets[category] ?? UploaderVideoCategoryBucket()
        guard sortOrder != bucket.collectionSort else { return }
        bucket.collectionSort = sortOrder
        bucket.videos = []
        bucket.page = 1
        bucket.state = .idle
        categoryVideoBuckets[category] = bucket
        await refreshCategoryVideos(category)
    }

    private func rebuildSubmissionCategories() {
        var next: [UploaderSubmissionCategory] = [.allVideos]
        let hasChargingSignal =
            discoveredChargingAvailable
            || videos.contains(where: \.isChargingExclusive)
            || discoveredCollections.contains(where: { $0.name.contains("充电") })
        if hasChargingSignal {
            next.append(.charging)
        }
        if discoveredOpusAvailable || !opusBucket.items.isEmpty {
            next.append(.opus)
        }
        for collection in discoveredCollections {
            switch collection.kind {
            case .season: next.append(.season(collection))
            case .series: next.append(.series(collection))
            }
        }
        submissionCategories = next
        if !next.contains(selectedSubmissionCategory) {
            selectedSubmissionCategory = .allVideos
        }
    }

    private func loadCategoryVideosIfNeeded(_ category: UploaderSubmissionCategory) async {
        let currentState = categoryVideoBuckets[category]?.state ?? .idle
        guard currentState != .loaded, !currentState.isLoading else { return }
        await refreshCategoryVideos(category)
    }

    private func refreshCategoryVideos(_ category: UploaderSubmissionCategory) async {
        guard isCurrentViewerContext else { return }
        let token = UUID()
        activeCategoryRequestTokens[category] = token
        var bucket = categoryVideoBuckets[category] ?? UploaderVideoCategoryBucket()
        bucket.state = .loading
        bucket.page = 1
        bucket.hasMore = true
        categoryVideoBuckets[category] = bucket

        do {
            let result = try await fetchCategoryVideoPage(category: category, page: 1, bucket: bucket)
            guard canApplyResponse, activeCategoryRequestTokens[category] == token else { return }
            if category == .charging, result.videos.isEmpty, videos.contains(where: \.isChargingExclusive) {
                let fallback = videos.filter(\.isChargingExclusive)
                bucket.videos = fallback
                bucket.totalCount = fallback.count
                bucket.hasMore = false
                bucket.state = .loaded
            } else {
                bucket.videos = result.videos
                bucket.totalCount = result.totalCount ?? bucket.totalCount ?? (result.hasMore ? nil : result.videos.count)
                bucket.hasMore = result.hasMore && !result.videos.isEmpty
                bucket.state = .loaded
                scheduleVideoCoverPrefetch(for: result.videos)
            }
            categoryVideoBuckets[category] = bucket
        } catch {
            guard canApplyResponse, activeCategoryRequestTokens[category] == token else { return }
            if category == .charging, videos.contains(where: \.isChargingExclusive) {
                let fallback = videos.filter(\.isChargingExclusive)
                bucket.videos = fallback
                bucket.totalCount = fallback.count
                bucket.hasMore = false
                bucket.state = .loaded
            } else {
                bucket.state = .failed(error.localizedDescription)
            }
            categoryVideoBuckets[category] = bucket
        }
    }

    private func loadMoreCategoryVideosIfNeeded(_ category: UploaderSubmissionCategory, current: VideoItem?) async {
        guard isCurrentViewerContext,
            let current,
            var bucket = categoryVideoBuckets[category],
            bucket.hasMore,
            !bucket.state.isLoading,
            Self.paginationPrefetchWindow.contains(current, in: bucket.videos)
        else { return }

        let token = UUID()
        activeCategoryRequestTokens[category] = token
        let nextPage = bucket.page + 1
        bucket.state = .loading
        categoryVideoBuckets[category] = bucket

        do {
            let result = try await fetchCategoryVideoPage(category: category, page: nextPage, bucket: bucket)
            guard canApplyResponse, activeCategoryRequestTokens[category] == token else { return }
            var latest = categoryVideoBuckets[category] ?? bucket
            let existing = Set(latest.videos.map(\.id))
            let incoming = result.videos.filter { !existing.contains($0.id) }
            latest.videos.append(contentsOf: incoming)
            latest.page = nextPage
            if let total = result.totalCount { latest.totalCount = total }
            latest.hasMore = result.hasMore && !incoming.isEmpty
            latest.state = .loaded
            categoryVideoBuckets[category] = latest
            scheduleVideoCoverPrefetch(for: incoming)
        } catch {
            guard canApplyResponse, activeCategoryRequestTokens[category] == token else { return }
            var latest = categoryVideoBuckets[category] ?? bucket
            latest.state = .failed(error.localizedDescription)
            categoryVideoBuckets[category] = latest
        }
    }

    private func fetchCategoryVideoPage(
        category: UploaderSubmissionCategory,
        page: Int,
        bucket: UploaderVideoCategoryBucket
    ) async throws -> UploaderVideoPageResult {
        switch category {
        case .charging:
            return try await api.fetchUploaderChargingVideoPage(
                mid: seedOwner.mid, page: page, order: bucket.videoOrder)
        case .season(let collection), .series(let collection):
            return try await api.fetchUploaderCollectionArchivePage(
                mid: seedOwner.mid,
                collection: collection,
                authorName: currentOwnerSnapshot.name,
                page: page,
                sortOrder: bucket.collectionSort)
        case .allVideos, .opus:
            return UploaderVideoPageResult(videos: [], totalCount: nil, hasMore: false, nextCursor: nil)
        }
    }

    private func loadOpusIfNeeded() async {
        guard opusBucket.state != .loaded, !opusBucket.state.isLoading else { return }
        await refreshOpus()
    }

    private func refreshOpus() async {
        guard isCurrentViewerContext, !opusBucket.state.isLoading else { return }
        opusBucket.state = .loading
        do {
            let result = try await api.fetchUploaderOpusPage(mid: seedOwner.mid, offset: nil)
            guard canApplyResponse else { return }
            opusBucket = UploaderOpusCategoryBucket(
                items: result.items,
                state: .loaded,
                offset: result.nextOffset,
                hasMore: result.hasMore)
        } catch {
            guard canApplyResponse else { return }
            opusBucket.state = .failed(error.localizedDescription)
        }
    }

    private func loadMoreOpus() async {
        guard isCurrentViewerContext, opusBucket.hasMore, !opusBucket.state.isLoading else { return }
        opusBucket.state = .loading
        do {
            let result = try await api.fetchUploaderOpusPage(mid: seedOwner.mid, offset: opusBucket.offset)
            guard canApplyResponse else { return }
            let existing = Set(opusBucket.items.map(\.id))
            let incoming = result.items.filter { !existing.contains($0.id) }
            opusBucket.items.append(contentsOf: incoming)
            opusBucket.offset = result.nextOffset
            opusBucket.hasMore = result.hasMore && !incoming.isEmpty
            opusBucket.state = .loaded
        } catch {
            guard canApplyResponse else { return }
            opusBucket.state = .failed(error.localizedDescription)
        }
    }
    func refresh() async {
        guard isCurrentViewerContext, !state.isLoading else { return }
        state = .loading
        defer { if Task.isCancelled, isCurrentViewerContext { state = .idle } }
        page = 1
        videoCursor = nil
        hasMoreVideos = true
        do {
            let result = try await fetchUploaderVideosWithTimeout(page: page)
            guard canApplyResponse else { return }
            applyVideoPage(result, appending: false)
            scheduleVideoCoverPrefetch(for: result.videos)
            state = .loaded
        } catch { if canApplyResponse { state = .failed(error.localizedDescription) } }
    }
    func loadMoreIfNeeded(current video: VideoItem?) async {
        guard isCurrentViewerContext, let video, hasMoreVideos, !state.isLoading,
            Self.paginationPrefetchWindow.contains(video, in: videos)
        else { return }
        state = .loading
        var didApplyResponse = false
        defer {
            if Task.isCancelled, isCurrentViewerContext, !didApplyResponse {
                page = max(1, page - 1)
                state = .idle
            }
        }
        page += 1
        do {
            let result = try await fetchUploaderVideosWithTimeout(page: page)
            guard canApplyResponse else { return }
            applyVideoPage(result, appending: true)
            scheduleVideoCoverPrefetch(for: result.videos)
            didApplyResponse = true
            state = .loaded
        } catch {
            guard canApplyResponse else { return }
            page = max(1, page - 1)
            state = .failed(error.localizedDescription)
        }
    }
    func changeVideoOrder(_ order: UploaderVideoOrder) async {
        guard isCurrentViewerContext, order != videoOrder, !state.isLoading else { return }
        videoCoverPrefetchTask?.cancel()
        videoCoverPrefetchTask = nil
        videoOrder = order
        videos = []
        await refresh()
    }
    func loadDynamicsIfNeeded() async {
        guard dynamicState != .loaded, dynamicItems.isEmpty, !dynamicState.isLoading else { return }
        await refreshDynamics()
    }
    func refreshDynamics() async {
        guard isCurrentViewerContext, !dynamicState.isLoading else { return }
        dynamicState = .loading
        defer { if Task.isCancelled, isCurrentViewerContext { dynamicState = .idle } }
        dynamicOffset = nil
        dynamicHasMore = true
        do {
            let page = try await api.fetchUploaderDynamicFeed(mid: seedOwner.mid)
            guard canApplyResponse else { return }
            applyDynamicPage(page, appending: false)
            dynamicState = .loaded
        } catch { if canApplyResponse { dynamicState = .failed(error.localizedDescription) } }
    }
    func loadMoreDynamicsIfNeeded(current item: DynamicFeedItem?) async {
        if let item, dynamicItems.last?.id == item.id { await loadMoreDynamics() }
    }
    func loadMoreDynamics() async {
        guard isCurrentViewerContext, dynamicHasMore, !dynamicState.isLoading else { return }
        dynamicState = .loading
        defer { if Task.isCancelled, isCurrentViewerContext { dynamicState = .idle } }
        do {
            let page = try await api.fetchUploaderDynamicFeed(mid: seedOwner.mid, offset: dynamicOffset)
            guard canApplyResponse else { return }
            applyDynamicPage(page, appending: true)
            dynamicState = .loaded
        } catch { if canApplyResponse { dynamicState = .failed(error.localizedDescription) } }
    }
    @discardableResult func toggleFollow() async -> Bool {
        guard isCurrentViewerContext, canChangeRelation, !isMutatingFollow else { return false }
        guard seedOwner.mid > 0 else {
            followMessage = "没有找到 UP 主 UID，无法关注"
            return false
        }
        let targetState = !isFollowing
        let previousState = isFollowing
        let previousFollowerCount = followerCount
        isMutatingFollow = true
        isFollowing = targetState
        if let followerCount { self.followerCount = max(0, followerCount + (targetState ? 1 : -1)) }
        followMessage = targetState ? "正在关注" : "正在取消关注"
        do {
            try await api.setUploaderFollowing(
                mid: seedOwner.mid, following: targetState, expectedAccountMID: viewerIdentity.accountMID)
            guard isCurrentViewerContext else { return false }
            followMessage = targetState ? "已关注" : "已取消关注"
            isMutatingFollow = false
            Task { await loadSpaceOverview(force: true) }
            return true
        } catch {
            guard isCurrentViewerContext else { return false }
            isFollowing = previousState
            followerCount = previousFollowerCount
            if case BiliAPIError.missingSESSDATA = error {
                followMessage = "登录后才能关注 UP 主"
            } else {
                followMessage = "关注状态更新失败：\(error.localizedDescription)"
            }
            isMutatingFollow = false
            return false
        }
    }
    private func fetchUploaderVideosWithTimeout(page: Int) async throws -> UploaderVideoPageResult {
        try await withThrowingTaskGroup(of: UploaderVideoPageResult.self) { group in
            let mid = seedOwner.mid
            let timeout = uploaderVideosTimeoutNanoseconds
            let cursor = videoCursor
            let order = videoOrder
            group.addTask(priority: .userInitiated) {
                try await self.api.fetchUploaderVideoPage(mid: mid, page: page, cursor: cursor, order: order)
            }
            group.addTask(priority: .utility) {
                try await Task.sleep(nanoseconds: timeout)
                throw BiliAPIError.api(code: -1, message: "投稿加载超时，请稍后重试")
            }
            guard let pageResult = try await group.next() else {
                group.cancelAll()
                throw BiliAPIError.emptyData
            }
            group.cancelAll()
            return pageResult
        }
    }
    private func scheduleVideoCoverPrefetch(for incomingVideos: [VideoItem]) {
        let isConservative = PlaybackEnvironment.current.shouldPreferConservativePlayback
        let sources = incomingVideos.prefix(isConservative ? 4 : 14).compactMap { video -> RemoteImageSource? in
            guard let pic = video.pic?.normalizedBiliURL(),
                let url = URL(string: pic.biliCoverThumbnailURL(width: 480, height: 270))
            else { return nil }
            return RemoteImageSource(url: url, fallbackURL: URL(string: pic))
        }
        guard !sources.isEmpty else { return }
        videoCoverPrefetchTask?.cancel()
        videoCoverPrefetchTask = Task(priority: .utility) {
            await RemoteImageCache.shared.prefetch(
                sources, targetPixelSize: 480, maximumConcurrentLoads: isConservative ? 2 : 5)
        }
    }
    private func applyVideoPage(_ page: UploaderVideoPageResult, appending: Bool) {
        videoCursor = page.nextCursor
        if let totalCount = page.totalCount { archiveCount = totalCount }
        if appending {
            let existing = Set(videos.map(\.id))
            let unique = page.videos.filter { !existing.contains($0.id) }
            videos.append(contentsOf: unique)
            hasMoreVideos = page.hasMore && !unique.isEmpty
        } else {
            videos = page.videos
            hasMoreVideos = page.hasMore && !page.videos.isEmpty
        }
        rebuildSubmissionCategories()
    }
    private func applyDynamicPage(_ page: DynamicFeedData, appending: Bool) {
        dynamicOffset = page.offset
        dynamicHasMore = page.hasMore ?? false
        let incoming = page.items ?? []
        if appending {
            let existing = Set(dynamicItems.map(\.id))
            dynamicItems.append(contentsOf: incoming.filter { !existing.contains($0.id) })
        } else {
            dynamicItems = incoming
        }
    }
    private func applyProfile(_ profile: UploaderProfile, preservesUnknownFollowing: Bool = true) {
        var merged = self.profile?.merged(with: profile) ?? profile
        if !preservesUnknownFollowing, profile.following == nil {
            merged = UploaderProfile(
                card: merged.card, follower: merged.follower, following: nil, likeNum: merged.likeNum,
                archiveCount: merged.archiveCount)
            isFollowing = false
        }
        self.profile = merged
        if let isFollowing = profile.following { self.isFollowing = isFollowing }
        followerCount = merged.visibleFollowerCount ?? followerCount
        followingCount = merged.visibleFollowingCount ?? followingCount
        likeCount = merged.visibleLikeCount ?? likeCount
        archiveCount = merged.visibleArchiveCount ?? archiveCount
        followMessage = nil
    }
}

@MainActor final class UploaderViewModelHolder: ObservableObject {
    @Published private(set) var viewModel: UploaderViewModel?
    private var spaceIdentity: UploaderSpaceRequestIdentity?
    func configure(owner: VideoOwner, api: BiliAPIClient) {
        let identity = UploaderSpaceRequestIdentity(api.requestSnapshot())
        guard viewModel?.seedOwner.mid != owner.mid || spaceIdentity != identity else { return }
        spaceIdentity = identity
        viewModel = UploaderViewModel(seedOwner: owner, api: api)
    }
}

@MainActor final class UploaderFavoriteFolderViewModel: ObservableObject {
    @Published private(set) var entries: [AccountVideoEntry] = []
    @Published private(set) var state: LoadingState = .idle
    @Published private(set) var loadMoreState: LoadingState = .idle
    @Published private(set) var hasMore = false
    private nonisolated static let paginationPrefetchWindow = FeedPaginationWindow(4)
    private let api: BiliAPIClient
    private let folderID: Int
    private let snapshot: BiliAPIClient.RequestSnapshot
    private var page = 1
    init(folderID: Int, api: BiliAPIClient) {
        self.folderID = folderID
        self.api = api
        snapshot = api.requestSnapshot()
    }
    private var mayApply: Bool {
        !Task.isCancelled
            && UploaderSpaceRequestIdentity(snapshot) == UploaderSpaceRequestIdentity(api.requestSnapshot())
    }
    func refresh() async {
        guard mayApply, !state.isLoading, !loadMoreState.isLoading else { return }
        state = .loading
        defer { if Task.isCancelled { state = .idle } }
        do {
            let result = try await api.fetchFavoriteFolderVideoPage(folderID: folderID, viewerSnapshot: snapshot)
            guard mayApply else { return }
            var seen = Set<String>()
            entries = result.entries.filter { seen.insert($0.id).inserted }
            page = 1
            hasMore = result.hasMore && !entries.isEmpty
            loadMoreState = .idle
            state = .loaded
        } catch { if mayApply { state = .failed(error.localizedDescription) } }
    }
    func loadMoreIfNeeded(current: AccountVideoEntry) async {
        guard loadMoreState == .idle, Self.paginationPrefetchWindow.contains(current, in: entries)
        else { return }
        await loadMore()
    }
    func loadMore() async {
        guard mayApply, hasMore, !state.isLoading, !loadMoreState.isLoading else { return }
        loadMoreState = .loading
        defer { if Task.isCancelled { loadMoreState = .idle } }
        do {
            let result = try await api.fetchFavoriteFolderVideoPage(
                folderID: folderID, page: page + 1, viewerSnapshot: snapshot)
            guard mayApply else { return }
            var seen = Set(entries.map(\.id))
            let incoming = result.entries.filter { seen.insert($0.id).inserted }
            entries.append(contentsOf: incoming)
            page += 1
            hasMore = result.hasMore && !incoming.isEmpty
            loadMoreState = .idle
        } catch { if mayApply { loadMoreState = .failed(error.localizedDescription) } }
    }
}

@MainActor final class UploaderSpaceLibraryViewModel: ObservableObject {
    @Published private(set) var folders: [UploaderSpaceFavoritePreview] = []
    @Published private(set) var bangumi: [UploaderSpaceVideoPreview] = []
    @Published private(set) var state: LoadingState = .idle
    @Published private(set) var loadMoreState: LoadingState = .idle
    @Published private(set) var hasMore = false
    let previewModel: UploaderViewModel
    private let api: BiliAPIClient
    private let mid: Int
    private let kind: UploaderSpaceLibraryKind
    private let snapshot: BiliAPIClient.RequestSnapshot
    private var page = 1
    init(owner: VideoOwner, kind: UploaderSpaceLibraryKind, api: BiliAPIClient) {
        mid = owner.mid
        self.kind = kind
        self.api = api
        snapshot = api.requestSnapshot()
        previewModel = UploaderViewModel(seedOwner: owner, api: api)
    }
    private var mayApply: Bool {
        !Task.isCancelled
            && UploaderSpaceRequestIdentity(snapshot) == UploaderSpaceRequestIdentity(api.requestSnapshot())
    }
    func refresh() async {
        guard mayApply, !state.isLoading, !loadMoreState.isLoading else { return }
        state = .loading
        defer { if Task.isCancelled { state = .idle } }
        do {
            if kind == .favorites {
                let result = try await api.fetchSpaceFavoriteFolders(mid: mid, snapshot: snapshot)
                guard mayApply else { return }
                var seen = Set<Int>()
                folders = result.items.filter { seen.insert($0.folder.id).inserted }
            } else {
                let result = try await api.fetchSpaceBangumiPage(mid: mid, snapshot: snapshot, page: 1)
                guard mayApply else { return }
                var seen = Set<Int>()
                bangumi = result.list.filter { $0.seasonID.map { seen.insert($0).inserted } == true }
                hasMore = !bangumi.isEmpty && (result.total.map { bangumi.count < $0 } ?? (result.list.count == 20))
            }
            page = 1
            loadMoreState = .idle
            state = .loaded
        } catch { if mayApply { state = .failed(error.localizedDescription) } }
    }
    func loadMore() async {
        guard mayApply, kind == .bangumi, hasMore, !state.isLoading, !loadMoreState.isLoading else { return }
        loadMoreState = .loading
        defer { if Task.isCancelled { loadMoreState = .idle } }
        do {
            let result = try await api.fetchSpaceBangumiPage(mid: mid, snapshot: snapshot, page: page + 1)
            guard mayApply else { return }
            var seen = Set(bangumi.compactMap(\.seasonID))
            let incoming = result.list.filter { $0.seasonID.map { seen.insert($0).inserted } == true }
            bangumi.append(contentsOf: incoming)
            page += 1
            hasMore = !incoming.isEmpty && (result.total.map { bangumi.count < $0 } ?? (result.list.count == 20))
            loadMoreState = .idle
        } catch { if mayApply { loadMoreState = .failed(error.localizedDescription) } }
    }
}
