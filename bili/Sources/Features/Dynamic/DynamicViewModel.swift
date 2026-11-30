import Combine
import Foundation

@MainActor
final class DynamicViewModel: ObservableObject {
    let feedKind: DynamicFeedKind
    let query: DynamicFeedQuery
    // Geometry samples are not published; scrolling must not invalidate cards.
    var savedScrollOffset: CGFloat = 0
    @Published var items: [DynamicFeedItem] = [] {
        didSet {
            cells = cellStore.update(with: items)
            itemsRevision &+= 1
        }
    }
    private(set) var cells: [DynamicFeedCellModel] = []
    private(set) var cellStore = DynamicFeedCellStore()
    @Published private(set) var topUploaderStripItems: [DynamicTopUploaderStripItem] = [] {
        didSet {
            topUploaderStripRevision &+= 1
        }
    }
    @Published private(set) var isTopUploaderStripLoading = false
    @Published private(set) var isRefreshing = false
    @Published var state: LoadingState = .idle
    @Published private(set) var itemsRevision = 0
    @Published private(set) var topUploaderStripRevision = 0

    private let lifecycleCoordinator: DynamicFeedLifecycleCoordinator
    private var filterCancellable: AnyCancellable?
    private var loadRequestRevision = 0
    private var cachedInitialRefreshTask: Task<Void, Never>?
    private var activeRefreshTask: Task<Void, Never>?

    var hasMoreItems: Bool {
        lifecycleCoordinator.hasMoreItems
    }

    init(api: BiliAPIClient, libraryStore: LibraryStore, sessionStore: SessionStore, feedKind: DynamicFeedKind = .all, hostMID: Int? = nil) {
        self.feedKind = feedKind
        query = DynamicFeedQuery(kind: feedKind, hostMID: hostMID)
        let contentFilter = DynamicFeedContentFilter(libraryStore: libraryStore)
        let resourcePrefetchCoordinator = DynamicFeedResourcePrefetchCoordinator(
            api: api,
            libraryStore: libraryStore
        )
        lifecycleCoordinator = DynamicFeedLifecycleCoordinator(
            api: api,
            sessionStore: sessionStore,
            libraryStore: libraryStore,
            contentFilter: contentFilter,
            resourcePrefetchCoordinator: resourcePrefetchCoordinator,
            feedKind: feedKind,
            hostMID: query.hostMID
        )
        filterCancellable = libraryStore.$blocksAdDynamics
            .combineLatest(libraryStore.$blocksGoodsDynamics, libraryStore.$blocksChargingVideos)
            .combineLatest(libraryStore.$blockedDynamicKeywords)
            .removeDuplicates { lhs, rhs in
                lhs.0.0 == rhs.0.0
                    && lhs.0.1 == rhs.0.1
                    && lhs.0.2 == rhs.0.2
                    && lhs.1 == rhs.1
            }
            .dropFirst()
            .sink { [weak self] _ in
                self?.applyCurrentFilter()
            }
    }

    deinit {
        cachedInitialRefreshTask?.cancel()
        activeRefreshTask?.cancel()
    }

    func loadInitial() async {
        guard items.isEmpty else { return }
        guard !state.isLoading, state != .loaded else { return }
        guard lifecycleCoordinator.isLoggedIn else {
            prepareLoggedOutState()
            return
        }
        loadRequestRevision &+= 1
        let requestRevision = loadRequestRevision
        if let cachedItems = await lifecycleCoordinator.cachedInitialPage() {
            guard !Task.isCancelled, requestRevision == loadRequestRevision else { return }
            items = cachedItems
            state = .loaded
            refreshTopUploaderStrip()
            refreshCachedInitialPage(requestRevision: requestRevision)
            return
        }
        guard !Task.isCancelled, requestRevision == loadRequestRevision else { return }
        state = .loading
        refreshTopUploaderStrip()
        do {
            let loadedItems = try await lifecycleCoordinator.loadInitialPage()
            guard requestRevision == loadRequestRevision else { return }
            items = loadedItems
            state = .loaded
        } catch is CancellationError {
            guard requestRevision == loadRequestRevision else { return }
            state = .idle
        } catch {
            guard requestRevision == loadRequestRevision else { return }
            state = .failed(error.localizedDescription)
        }
    }

    func refresh() async {
        guard lifecycleCoordinator.isLoggedIn else {
            prepareLoggedOutState()
            return
        }
        if let existingTask = activeRefreshTask {
            await existingTask.value
            return
        }
        loadRequestRevision &+= 1
        let requestRevision = loadRequestRevision
        cachedInitialRefreshTask?.cancel()
        cachedInitialRefreshTask = nil
        isRefreshing = true
        state = .loading
        refreshTopUploaderStrip()

        // Run the actual network refresh in an unstructured MainActor task so
        // SwiftUI's `.refreshable` gesture teardown cannot cancel an in-flight
        // user pull-to-refresh before new items commit.
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if requestRevision == self.loadRequestRevision {
                    self.isRefreshing = false
                    self.activeRefreshTask = nil
                }
            }
            do {
                let refreshedItems = try await self.lifecycleCoordinator.refreshPage()
                guard requestRevision == self.loadRequestRevision else { return }
                self.cellStore.invalidate()
                self.items = refreshedItems
                self.state = .loaded
            } catch is CancellationError {
                guard requestRevision == self.loadRequestRevision else { return }
                self.state = self.items.isEmpty ? .idle : .loaded
            } catch {
                guard requestRevision == self.loadRequestRevision else { return }
                self.state = self.items.isEmpty ? .failed(error.localizedDescription) : .loaded
            }
        }
        activeRefreshTask = task
        await task.value
    }

    private static let paginationPrefetchWindow = 4

    func loadMoreIfNeeded(current item: DynamicFeedItem?) async {
        guard let item,
              let index = items.lastIndex(where: { $0.id == item.id }),
              index >= max(0, items.count - Self.paginationPrefetchWindow)
        else { return }
        await loadMore()
    }

    func loadMore() async {
        guard lifecycleCoordinator.isLoggedIn else {
            prepareLoggedOutState()
            return
        }
        guard lifecycleCoordinator.hasMoreItems,
              !state.isLoading,
              cachedInitialRefreshTask == nil
        else { return }
        let requestRevision = loadRequestRevision
        state = .loading
        do {
            let loadedItems = try await lifecycleCoordinator.loadMorePage()
            guard requestRevision == loadRequestRevision else { return }
            items = loadedItems
            state = .loaded
        } catch {
            guard requestRevision == loadRequestRevision else { return }
            state = .failed(error.localizedDescription)
        }
    }

    private func prepareLoggedOutState() {
        loadRequestRevision &+= 1
        cachedInitialRefreshTask?.cancel()
        cachedInitialRefreshTask = nil
        activeRefreshTask?.cancel()
        activeRefreshTask = nil
        isRefreshing = false
        lifecycleCoordinator.prepareLoggedOutState()
        cellStore.invalidate()
        items = []
        savedScrollOffset = 0
        topUploaderStripItems = []
        isTopUploaderStripLoading = false
        state = .idle
    }

    func invalidateAccount() {
        prepareLoggedOutState()
    }

    private func refreshCachedInitialPage(requestRevision: Int) {
        cachedInitialRefreshTask?.cancel()
        cachedInitialRefreshTask = Task { [weak self] in
            guard let self else { return }
            do {
                let refreshedItems = try await lifecycleCoordinator.refreshPage()
                guard !Task.isCancelled, requestRevision == loadRequestRevision else { return }
                items = refreshedItems
                state = .loaded
            } catch is CancellationError {
                return
            } catch {
                // Keep the cached feed visible when the background refresh fails.
            }
            guard requestRevision == loadRequestRevision else { return }
            cachedInitialRefreshTask = nil
        }
    }

    private func applyCurrentFilter() {
        items = lifecycleCoordinator.filteredCurrentItems()
    }

    func loadTopUploaderStripIfNeeded() {
        guard topUploaderStripItems.isEmpty, !isTopUploaderStripLoading else { return }
        refreshTopUploaderStrip()
    }

    func refreshTopUploaderStrip() {
        guard feedKind == .all, lifecycleCoordinator.isLoggedIn else { return }
        isTopUploaderStripLoading = true
        lifecycleCoordinator.refreshTopUploaderStripItems { [weak self] items in
            self?.topUploaderStripItems = items
            self?.isTopUploaderStripLoading = false
        }
    }
}
