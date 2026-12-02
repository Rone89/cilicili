import Combine
import Foundation

nonisolated enum LiveFeedSource: CaseIterable, Hashable {
    case recommended
    case followed

    var title: String {
        switch self {
        case .recommended: "推荐"
        case .followed: "我关注的直播"
        }
    }
}

@MainActor
final class LiveViewModelHolder: ObservableObject {
    @Published private(set) var viewModel: LiveViewModel?
    private var feeds: [LiveFeedSource: LiveViewModel] = [:]
    private var cancellable: AnyCancellable?
    private var lastSnapshot: LiveRenderSnapshot?

    var selectedSource: LiveFeedSource { viewModel?.source ?? .recommended }

    func configure(api: BiliAPIClient) {
        guard viewModel == nil else { return }
        feeds = [
            .recommended: LiveViewModel(api: api),
            .followed: LiveViewModel(api: api, source: .followed)
        ]
        select(.recommended)
    }

    func select(_ source: LiveFeedSource) {
        guard let feed = feeds[source], viewModel !== feed else { return }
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

    let source: LiveFeedSource
    private let api: BiliAPIClient
    private var accountChanges: AnyCancellable?
    private var page = 1
    private var generation = 0
    private var refreshIndex = 0
    private let pageSize = 20
    private var imagePrefetchTask: Task<Void, Never>?
    private var cachedInitialRefreshTask: Task<Void, Never>?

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
        source == .followed ? "关注的 UP 主暂未开播" : "暂无推荐直播"
    }

    private func resetFollowedFeed(accountRevision revision: Int) {
        generation &+= 1
        imagePrefetchTask?.cancel()
        rooms = []
        page = 1
        hasMore = false
        isLoadingMore = false
        isRefreshing = false
        loadMoreMessage = nil
        state = .idle
        accountRevision = revision
    }

    func loadInitial() async {
        guard !requiresLogin, rooms.isEmpty, !state.isLoading else { return }
        if source == .recommended, let cachedRooms = await LiveFeedWarmCache.shared.rooms() {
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
        await loadPage(
            1,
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
                canContinue = result.hasMore && (result.liveCount.map { updatedRooms.count < $0 } ?? true)
                if !canContinue || updatedRooms.count > startingCount { break }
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
            if reset, source == .recommended {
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
            let rooms = try await api.fetchLiveRooms(page: page, refreshIndex: refreshIndex)
            return (rooms, !rooms.isEmpty, nil)
        case .followed:
            let result = try await api.fetchFollowedLiveRooms(page: page, pageSize: pageSize)
            let rooms = result.roomList.filter { $0.roomID > 0 && $0.isLive }
            let hasMore = result.totalPages.map { page < $0 } ?? !result.roomList.isEmpty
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
