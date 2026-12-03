import Combine
import Foundation

nonisolated enum LiveFeedSource: Equatable {
    case recommended
    case followed
}

nonisolated struct LiveFeedCategory: Hashable {
    let parentID: Int
    var areaID = 0
}

@MainActor
final class LiveViewModelHolder: ObservableObject {
    @Published private(set) var viewModel: LiveViewModel?
    private(set) var followedViewModel: LiveViewModel?
    private var cancellable: AnyCancellable?
    private var lastSnapshot: LiveRenderSnapshot?

    func configure(api: BiliAPIClient) {
        guard viewModel == nil else { return }
        followedViewModel = LiveViewModel(api: api, source: .followed)
        let feed = LiveViewModel(api: api)
        viewModel = feed
        lastSnapshot = LiveRenderSnapshot(feed)
        cancellable = feed.objectWillChange.sink { [weak self, weak feed] _ in
            Task { @MainActor in
                guard let self, let feed, self.viewModel === feed else { return }
                let snapshot = LiveRenderSnapshot(feed)
                guard snapshot != self.lastSnapshot else { return }
                self.lastSnapshot = snapshot
                self.objectWillChange.send()
            }
        }
    }

    func refresh() async {
        async let followed: Void? = followedViewModel?.refresh()
        await viewModel?.refresh()
        _ = await followed
    }
}

@MainActor
final class LiveViewModel: ObservableObject {
    @Published private(set) var rooms: [LiveRoom] = [] {
        didSet { roomsRevision &+= 1 }
    }
    @Published var state: LoadingState = .idle
    @Published private(set) var isLoadingMore = false
    @Published private(set) var isRefreshing = false
    @Published private(set) var loadMoreMessage: String?
    @Published private(set) var roomsRevision = 0
    @Published private(set) var hasMore = false
    @Published private(set) var accountRevision = 0
    @Published private(set) var categories: [LiveAreaGroup] = []
    @Published private(set) var categoryLoadFailed = false
    @Published private(set) var selectedCategory: LiveFeedCategory?

    let source: LiveFeedSource
    private let api: BiliAPIClient
    private var accountChanges: AnyCancellable?
    private var page = 1
    private var generation = 0
    private var refreshIndex = 0
    private let pageSize = 20
    private var imagePrefetchTask: Task<Void, Never>?
    private var recommendedRefreshPage = 1
    private var cachedInitialRefreshTask: Task<Void, Never>?
    private var isLoadingCategories = false

    init(api: BiliAPIClient, source: LiveFeedSource = .recommended) {
        self.api = api
        self.source = source
        if source == .followed {
            accountChanges = api.sessionStore.$playbackCredentialVersion
                .dropFirst()
                .sink { [weak self] revision in self?.resetFollowedFeed(accountRevision: revision) }
        }
    }

    deinit {
        imagePrefetchTask?.cancel()
        cachedInitialRefreshTask?.cancel()
    }

    var requiresLogin: Bool {
        source == .followed && !api.sessionStore.isLoggedIn
    }

    var emptyTitle: String {
        if source == .followed { return "关注的 UP 主暂未开播" }
        return selectedCategory == nil ? "暂无推荐直播" : "这个分区暂无直播"
    }

    func loadCategories() async {
        guard categories.isEmpty, !isLoadingCategories else { return }
        isLoadingCategories = true
        categoryLoadFailed = false
        defer { isLoadingCategories = false }
        do {
            let result = try await api.fetchLiveAreas()
            try Task.checkCancellation()
            categories = result
            categoryLoadFailed = result.isEmpty
        } catch {
            if !Task.isCancelled { categoryLoadFailed = true }
        }
    }

    func selectCategory(_ category: LiveFeedCategory?) {
        guard source == .recommended, selectedCategory != category else { return }
        cachedInitialRefreshTask?.cancel()
        cachedInitialRefreshTask = nil
        resetFeed()
        selectedCategory = category
    }

    private func resetFollowedFeed(accountRevision revision: Int) {
        resetFeed()
        accountRevision = revision
    }

    private func resetFeed() {
        generation &+= 1
        imagePrefetchTask?.cancel()
        rooms = []
        page = 1
        recommendedRefreshPage = 1
        hasMore = false
        isLoadingMore = false
        isRefreshing = false
        loadMoreMessage = nil
        state = .idle
    }

    func loadInitial() async {
        guard !requiresLogin, state == .idle else { return }
        let currentGeneration = generation
        let cachedRooms = source == .recommended && selectedCategory == nil
            ? await LiveFeedWarmCache.shared.rooms() : nil
        guard !Task.isCancelled, currentGeneration == generation, state == .idle else { return }
        if let cachedRooms {
            rooms = cachedRooms
            state = .loaded
            scheduleImagePrefetch(for: cachedRooms)
            refreshCachedInitialPage()
            return
        }
        await loadFirstPage(isUserInitiated: false)
    }

    func refresh() async {
        guard !requiresLogin, !isRefreshing else { return }
        cachedInitialRefreshTask?.cancel()
        cachedInitialRefreshTask = nil
        await loadFirstPage(isUserInitiated: true)
    }

    private func loadFirstPage(isUserInitiated: Bool) async {
        generation &+= 1
        refreshIndex &+= 1
        let currentGeneration = generation
        let currentRefreshIndex = refreshIndex
        let previousRooms = rooms
        let previousPage = page
        let previousHasMore = hasMore
        isRefreshing = isUserInitiated
        isLoadingMore = false
        loadMoreMessage = nil
        state = .loading
        let startPage: Int
        if isUserInitiated && source == .recommended {
            recommendedRefreshPage = (recommendedRefreshPage % 5) + 1
            startPage = recommendedRefreshPage
        } else {
            recommendedRefreshPage = 1
            startPage = 1
        }
        await loadPage(
            startPage,
            reset: true,
            generation: currentGeneration,
            refreshIndex: currentRefreshIndex,
            previousRooms: previousRooms,
            previousPage: previousPage,
            previousHasMore: previousHasMore
        )
    }

    func loadMore() async {
        guard !requiresLogin, hasMore, !state.isLoading, !isLoadingMore else { return }
        let currentGeneration = generation
        let nextPage = page
        loadMoreMessage = nil
        isLoadingMore = true
        await loadPage(
            nextPage,
            reset: false,
            generation: currentGeneration,
            refreshIndex: refreshIndex,
            previousRooms: rooms,
            previousPage: page,
            previousHasMore: hasMore
        )
    }

    private func loadPage(
        _ targetPage: Int,
        reset: Bool,
        generation targetGeneration: Int,
        refreshIndex targetRefreshIndex: Int,
        previousRooms: [LiveRoom],
        previousPage: Int,
        previousHasMore: Bool
    ) async {
        defer {
            if targetGeneration == generation {
                isLoadingMore = false
                isRefreshing = false
            }
        }

        do {
            var updatedRooms = reset ? [] : previousRooms
            let startingCount = updatedRooms.count
            var nextPage = targetPage
            var canContinue = true

            // A page can contain only duplicate recommendations or offline followed accounts.
            for _ in 0..<3 {
                let result = try await fetchPage(nextPage, refreshIndex: targetRefreshIndex)
                try Task.checkCancellation()
                guard targetGeneration == generation else { return }
                updatedRooms = Self.appendingUnique(result.rooms, to: updatedRooms)
                nextPage += 1
                canContinue = result.hasMore
                    && !result.rooms.isEmpty
                    && (result.liveCount.map { updatedRooms.count < $0 } ?? true)
                if !canContinue || updatedRooms.count > startingCount { break }
            }

            if reset, updatedRooms.isEmpty, targetPage > 1, source == .recommended {
                let fallback = try await fetchPage(1, refreshIndex: targetRefreshIndex)
                try Task.checkCancellation()
                guard targetGeneration == generation else { return }
                updatedRooms = fallback.rooms
                nextPage = 2
                canContinue = fallback.hasMore
            }

            if rooms != updatedRooms {
                rooms = updatedRooms
            }
            page = nextPage
            hasMore = canContinue
            if canContinue && updatedRooms.count == startingCount {
                loadMoreMessage = "暂未获取到新的直播间"
            }
            state = .loaded
            scheduleImagePrefetch(for: Array(updatedRooms.dropFirst(startingCount)))
            if reset, source == .recommended, selectedCategory == nil {
                await LiveFeedWarmCache.shared.store(updatedRooms)
            }
        } catch {
            guard targetGeneration == generation else { return }
            if Task.isCancelled || error is CancellationError {
                state = previousRooms.isEmpty ? .idle : .loaded
            } else if reset, !previousRooms.isEmpty {
                page = previousPage
                hasMore = previousHasMore
                loadMoreMessage = "刷新失败，已保留当前直播列表"
                state = .loaded
            } else if reset {
                page = 1
                hasMore = false
                state = .failed(error.localizedDescription)
            } else {
                loadMoreMessage = "加载更多失败"
                state = .loaded
            }
        }
    }

    private func fetchPage(
        _ page: Int,
        refreshIndex: Int
    ) async throws -> (rooms: [LiveRoom], hasMore: Bool, liveCount: Int?) {
        switch source {
        case .recommended:
            let rooms: [LiveRoom]
            if let selectedCategory {
                rooms = try await api.fetchLiveRooms(
                    parentAreaID: selectedCategory.parentID,
                    areaID: selectedCategory.areaID,
                    page: page
                )
            } else {
                rooms = try await api.fetchLiveRooms(page: page, refreshIndex: refreshIndex)
            }
            return (rooms, !rooms.isEmpty, nil)
        case .followed:
            let result = try await api.fetchFollowedLiveRooms(page: page, pageSize: pageSize)
            let rooms = result.roomList.filter { $0.roomID > 0 && $0.isLive }
            let reachedOfflineTail = rooms.count < result.roomList.count || rooms.isEmpty
            let hasMoreByPage = result.totalPages.map { page < $0 } ?? (result.roomList.count >= pageSize)
            let hasMoreByCount = result.liveCount.map { (page * pageSize) < $0 } ?? true
            let hasMore = !reachedOfflineTail && hasMoreByPage && hasMoreByCount
            return (rooms, hasMore, result.liveCount)
        }
    }

    private func refreshCachedInitialPage() {
        cachedInitialRefreshTask?.cancel()
        cachedInitialRefreshTask = Task { [weak self] in
            guard let self else { return }
            await loadFirstPage(isUserInitiated: false)
            guard !Task.isCancelled else { return }
            cachedInitialRefreshTask = nil
        }
    }

    private static func appendingUnique(_ newRooms: [LiveRoom], to existingRooms: [LiveRoom]) -> [LiveRoom] {
        var seen = Set(existingRooms.map(\.roomID))
        var result = existingRooms
        for room in newRooms where seen.insert(room.roomID).inserted {
            result.append(room)
        }
        return result
    }

    private func scheduleImagePrefetch(for rooms: [LiveRoom]) {
        guard source == .recommended else { return }
        imagePrefetchTask?.cancel()
        let conservative = PlaybackEnvironment.current.shouldPreferConservativePlayback
        var seenCovers = Set<String>()
        let coverSources = rooms.prefix(conservative ? 6 : 10).compactMap { room -> RemoteImageSource? in
            guard let cover = coverSource(for: room), seenCovers.insert(cover.identity).inserted else { return nil }
            return cover.source
        }
        guard !coverSources.isEmpty else { return }
        imagePrefetchTask = Task(priority: .utility) {
            await RemoteImageCache.shared.prefetch(
                coverSources,
                targetPixelSize: 420,
                maximumConcurrentLoads: conservative ? 1 : 2
            )
        }
    }

    private func coverSource(for room: LiveRoom) -> (identity: String, source: RemoteImageSource)? {
        let coverCandidates = room.coverCandidates
        if let cover = coverCandidates.first,
           let url = URL(string: cover.biliCoverThumbnailURL(width: 420, height: 236)) {
            let fallbackURL: URL?
            if coverCandidates.count > 1 {
                fallbackURL = URL(string: coverCandidates[1].biliCoverThumbnailURL(width: 420, height: 236))
            } else if let face = room.face?.normalizedBiliURL() {
                fallbackURL = URL(string: face.biliAvatarThumbnailURL(size: 240))
            } else {
                fallbackURL = nil
            }
            return (coverCandidates.joined(separator: "|"), RemoteImageSource(url: url, fallbackURL: fallbackURL))
        }

        guard let face = room.face?.normalizedBiliURL(),
              let url = URL(string: face.biliImageThumbnailURL(maxSide: 420))
        else { return nil }
        return ("avatar|\(face)", RemoteImageSource(url: url, fallbackURL: URL(string: face)))
    }
}

private struct LiveRenderSnapshot: Equatable {
    let state: LoadingState
    let isLoadingMore: Bool
    let isRefreshing: Bool
    let loadMoreMessage: String?
    let roomCount: Int
    let firstRoomID: Int?
    let lastRoomID: Int?
    let roomsRevision: Int
    let accountRevision: Int

    init(_ viewModel: LiveViewModel) {
        state = viewModel.state
        isLoadingMore = viewModel.isLoadingMore
        isRefreshing = viewModel.isRefreshing
        loadMoreMessage = viewModel.loadMoreMessage
        roomCount = viewModel.rooms.count
        firstRoomID = viewModel.rooms.first?.roomID
        lastRoomID = viewModel.rooms.last?.roomID
        roomsRevision = viewModel.roomsRevision
        accountRevision = viewModel.accountRevision
    }
}
