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
    private static let paginationPrefetchWindow = 6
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
    init(seedOwner: VideoOwner, api: BiliAPIClient) {
        self.seedOwner = seedOwner
        self.api = api
        viewerSnapshot = api.requestSnapshot()
        viewerIdentity = UploaderSpaceRequestIdentity(viewerSnapshot)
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
        guard isCurrentViewerContext, state != .loaded, !state.isLoading else { return }
        await refresh()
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
            let index = videos.lastIndex(where: { $0.id == video.id }),
            index >= max(0, videos.count - Self.paginationPrefetchWindow)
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
    private static let paginationPrefetchWindow = 4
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
        guard loadMoreState == .idle, let index = entries.lastIndex(where: { $0.id == current.id }),
            index >= max(0, entries.count - Self.paginationPrefetchWindow)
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
