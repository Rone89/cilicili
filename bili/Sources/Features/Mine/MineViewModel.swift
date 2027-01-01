import Combine
import Foundation

@MainActor final class MineViewModel: ObservableObject {
    @Published var state: LoadingState = .idle
    @Published var loginMessage = ""
    @Published var qrLoginState: QRCodeLoginState = .idle
    @Published var historyState: LoadingState = .idle
    @Published var favoriteState: LoadingState = .idle
    @Published var watchLaterState: LoadingState = .idle
    @Published private(set) var historyLoadMoreState: LoadingState = .idle { didSet { accountLibraryRevision &+= 1 } }
    @Published private(set) var historyHasMore = false { didSet { accountLibraryRevision &+= 1 } }
    @Published var accountHistory: [AccountVideoEntry] = [] { didSet { accountLibraryRevision &+= 1 } }
    @Published var accountFavorites: [AccountVideoEntry] = [] { didSet { accountLibraryRevision &+= 1 } }
    @Published var accountWatchLater: [AccountVideoEntry] = [] { didSet { accountLibraryRevision &+= 1 } }
    @Published var favoriteFolders: [FavoriteFolder] = [] { didSet { accountLibraryRevision &+= 1 } }
    @Published var favoriteFolderEntries: [Int: [AccountVideoEntry]] = [:] { didSet { favoriteFolderRevision &+= 1 } }
    @Published var favoriteFolderEntryStates: [Int: LoadingState] = [:] { didSet { favoriteFolderRevision &+= 1 } }
    @Published private(set) var favoriteFolderLoadMoreStates: [Int: LoadingState] = [:] {
        didSet { favoriteFolderRevision &+= 1 }
    }
    @Published private(set) var favoriteFolderHasMore: [Int: Bool] = [:] { didSet { favoriteFolderRevision &+= 1 } }
    @Published private(set) var deletingHistoryIDs = Set<String>()
    @Published private(set) var accountLibraryRevision = 0
    @Published private(set) var favoriteFolderRevision = 0
    let libraryManagement: AccountLibraryManagementController
    private let api: BiliAPIClient
    private let sessionStore: SessionStore
    private var qrLoginTask: Task<Void, Never>?
    private let accountLibraryPageSize = 20
    private let historyPageSize = AccountHistoryPaginationPolicy.pageSize
    private var historyCursor: AccountHistoryCursor?
    private var historyLoadAdmission = FeedLoadAdmission()
    private var historyLoadMoreTask: Task<Void, Never>?
    private var historyLoadMoreTaskToken: UUID?
    private var historyCoverPrefetchTask: Task<Void, Never>?
    private var historyPlaybackPreloadTask: Task<Void, Never>?
    private var historyDataRevision = 0
    private var historyDayAnchor: AccountHistoryDayAnchor?
    private var historyPreparedRowsByID: [String: AccountHistoryPreparedRow] = [:]
    private var cachedHistorySnapshot: (key: HistorySnapshotCacheKey, snapshot: AccountHistorySectionSnapshot)?
    private var pausedHistoryFilterKeys = Set<String>()
    private var favoriteFolderPages: [Int: Int] = [:]
    private var favoriteFolderLoadAdmissions: [Int: FeedLoadAdmission] = [:]
    private var favoriteFolderLoadMoreTasks: [Int: Task<Void, Never>] = [:]
    private var favoriteFolderLoadMoreTaskTokens: [Int: UUID] = [:]
    private var favoriteFolderCoverPrefetchTasks: [Int: Task<Void, Never>] = [:]
    private var favoriteFolderDataRevisions: [Int: Int] = [:]
    private var cachedFavoriteFolderSnapshots: [Int: (key: FavoriteFolderSnapshotCacheKey, snapshot: FavoriteFolderContentSnapshot)] = [:]
    private var managedLibraryIdentity: [BiliAccountPurpose: String] = [:]
    private var managedLibraryRevision: [String: Int] = [:]
    private struct HistorySnapshotCacheKey: Equatable {
        let revision: Int
        let filter: AccountHistoryFilter
        let query: String
        let timestampTitle: String
        let dayStart: Date
    }
    private struct FavoriteFolderSnapshotCacheKey: Equatable {
        let revision: Int
        let sortOrder: LibraryVideoOrder
        let query: String
    }
    deinit {
        historyLoadMoreTask?.cancel()
        historyCoverPrefetchTask?.cancel()
        historyPlaybackPreloadTask?.cancel()
        favoriteFolderLoadMoreTasks.values.forEach { $0.cancel() }
        favoriteFolderCoverPrefetchTasks.values.forEach { $0.cancel() }
    }
    init(api: BiliAPIClient, sessionStore: SessionStore) {
        self.libraryManagement = AccountLibraryManagementController(api: api)
        self.api = api
        self.sessionStore = sessionStore
    }
    func refreshUser() async {
        guard sessionStore.isLoggedIn else { return }
        do {
            let user = try await api.fetchNavUser()
            if user.isLogin == true {
                sessionStore.updateUser(user)
            } else {
                try? sessionStore.logout()
                loginMessage = "登录已失效，请重新登录"
            }
        } catch { sessionStore.updateUser(nil) }
    }
    func refreshHistory() async {
        let identity = api.requestSnapshot(purpose: .historyRead)
        guard sessionStore.isLoggedIn else { return }
        historyLoadMoreTask?.cancel()
        historyLoadMoreTask = nil
        historyLoadMoreTaskToken = nil
        let token = historyLoadAdmission.supersedeAndAdmit(.refresh)
        if historyState != .loading { historyState = .loading }
        do {
            let page = try await api.fetchAccountHistoryPage(pageSize: historyPageSize)
            guard historyLoadAdmission.isCurrent(token), historyRequestIdentityMatches(identity) else { return }
            historyLoadAdmission.finish(token, succeeded: true)
            libraryManagement.setDisplayedContext(identity, purpose: .historyRead)
            let uniqueEntries = Self.uniqued(page.entries)
            pausedHistoryFilterKeys.removeAll()
            resetHistoryPreparedCache(for: uniqueEntries)
            accountHistory = uniqueEntries
            historyCursor = page.nextHistoryCursor
            setHistoryHasMoreIfChanged(page.hasMore)
            setHistoryLoadMoreStateIfChanged(.idle)
            historyState = .loaded
            scheduleHistoryCoverPrefetch(for: uniqueEntries)
            scheduleTopHistoryPlaybackPreload(for: uniqueEntries)
            persistHistorySnapshot(entries: uniqueEntries, cursor: page.nextHistoryCursor, hasMore: page.hasMore, userMID: identity.currentUserMID)
        } catch {
            guard historyLoadAdmission.isCurrent(token), historyRequestIdentityMatches(identity) else { return }
            historyLoadAdmission.finish(token, succeeded: false)
            if error is CancellationError || Task.isCancelled { return }
            historyState = .failed(error.localizedDescription)
        }
    }
    func deleteHistoryEntry(_ entry: AccountVideoEntry) async -> Result<Void, Error> {
        guard sessionStore.isLoggedIn else { return .failure(BiliAPIError.missingSESSDATA) }
        guard let kid = entry.historyDeleteKID else { return .failure(BiliAPIError.missingPayload) }
        guard !deletingHistoryIDs.contains(entry.id) else { return .success(()) }
        deletingHistoryIDs.insert(entry.id)
        defer { deletingHistoryIDs.remove(entry.id) }
        do {
            let context: LibraryManagementContext
            if let displayed = libraryManagement.displayedContexts[.historyRead],
                await api.isCurrentLibraryContext(displayed),
                displayed.snapshot.csrfToken?.isEmpty == false
            {
                context = displayed
            } else {
                context = try await api.libraryManagementContext(purpose: .historyRead)
            }
            try await api.deleteHistoryItem(kid: kid, context: context)
            guard await api.isCurrentLibraryContext(context) else { return .failure(CancellationError()) }
            historyPreparedRowsByID.removeValue(forKey: entry.id)
            historyDataRevision &+= 1
            cachedHistorySnapshot = nil
            accountHistory.removeAll { $0.id == entry.id }
            persistHistorySnapshot(
                entries: accountHistory, cursor: historyCursor, hasMore: historyHasMore,
                userMID: context.snapshot.currentUserMID)
            return .success(())
        } catch {
            return .failure(error)
        }
    }
    func refreshFavorites() async {
        let revision = api.libraryStore.accountFavoriteChangeRevision
        let identity = api.requestSnapshot(purpose: .interaction)
        guard sessionStore.isLoggedIn else { return }
        favoriteState = .loading
        do {
            let folders = try await api.fetchFavoriteFolders()
            guard await libraryReadMayApply(identity: identity, revision: revision, purpose: .interaction) else {
                return
            }
            let favorites = try await api.fetchAccountFavorites(knownFolders: folders)
            guard await libraryReadMayApply(identity: identity, revision: revision, purpose: .interaction) else {
                return
            }
            libraryManagement.setDisplayedContext(identity, purpose: .interaction)
            favoriteFolders = folders
            accountFavorites = favorites
            favoriteState = .loaded
            persistFavoritesSnapshot(folders: folders, entries: favorites, userMID: identity.currentUserMID)
        } catch {
            if await libraryReadMayApply(identity: identity, revision: revision, purpose: .interaction) {
                favoriteState = .failed(error.localizedDescription)
            }
        }
    }
    func refreshWatchLater() async {
        let revision = api.libraryStore.accountWatchLaterChangeRevision
        let identity = api.requestSnapshot(purpose: .historyRead)
        guard sessionStore.isLoggedIn else { return }
        watchLaterState = .loading
        do {
            let entries = try await api.fetchAccountWatchLater()
            guard await libraryReadMayApply(identity: identity, revision: revision, purpose: .historyRead) else {
                return
            }
            libraryManagement.setDisplayedContext(identity, purpose: .historyRead)
            let uniqueWatchLater = Self.uniqued(entries)
            accountWatchLater = uniqueWatchLater
            watchLaterState = .loaded
            persistWatchLaterSnapshot(entries: uniqueWatchLater, userMID: identity.currentUserMID)
        } catch {
            if await libraryReadMayApply(identity: identity, revision: revision, purpose: .historyRead) {
                watchLaterState = .failed(error.localizedDescription)
            }
        }
    }
    func refreshFavoriteFolder(_ folder: FavoriteFolder) async {
        let revision = api.libraryStore.accountFavoriteChangeRevision
        let identity = api.requestSnapshot(purpose: .interaction)
        guard sessionStore.isLoggedIn else { return }
        favoriteFolderLoadMoreTasks.removeValue(forKey: folder.id)?.cancel()
        favoriteFolderLoadMoreTaskTokens.removeValue(forKey: folder.id)
        var admission = favoriteFolderLoadAdmissions[folder.id] ?? FeedLoadAdmission()
        let token = admission.supersedeAndAdmit(.refresh)
        favoriteFolderLoadAdmissions[folder.id] = admission
        if favoriteFolderEntryStates[folder.id] != .loading {
            favoriteFolderEntryStates[folder.id] = .loading
        }
        let loadedPages = max(favoriteFolderPages[folder.id] ?? 1, 1)
        do {
            var entries: [AccountVideoEntry] = []
            var more = false
            var finalPage = 1
            for number in 1...loadedPages {
                let page = try await api.fetchFavoriteFolderVideoPage(
                    folderID: folder.id, page: number, pageSize: accountLibraryPageSize)
                guard favoriteFolderLoadAdmissions[folder.id]?.isCurrent(token) == true,
                    await libraryReadMayApply(identity: identity, revision: revision, purpose: .interaction)
                else { return }
                entries = Self.appendingUnique(page.entries, to: entries)
                more = page.hasMore
                finalPage = number
                if !more { break }
            }
            guard favoriteFolderLoadAdmissions[folder.id]?.isCurrent(token) == true,
                await libraryReadMayApply(identity: identity, revision: revision, purpose: .interaction)
            else { return }
            let folders = try await api.fetchFavoriteFolders()
            guard favoriteFolderLoadAdmissions[folder.id]?.isCurrent(token) == true,
                await libraryReadMayApply(identity: identity, revision: revision, purpose: .interaction)
            else { return }
            favoriteFolderLoadAdmissions[folder.id]?.finish(token, succeeded: true)
            favoriteFolders = folders
            libraryManagement.setDisplayedContext(identity, purpose: .interaction)
            favoriteFolderDataRevisions[folder.id, default: 0] &+= 1
            cachedFavoriteFolderSnapshots.removeValue(forKey: folder.id)
            favoriteFolderEntries[folder.id] = entries
            if favoriteFolderHasMore[folder.id] != more { favoriteFolderHasMore[folder.id] = more }
            if favoriteFolderLoadMoreStates[folder.id] != .idle { favoriteFolderLoadMoreStates[folder.id] = .idle }
            favoriteFolderPages[folder.id] = finalPage
            favoriteFolderEntryStates[folder.id] = .loaded
            scheduleFavoriteFolderCoverPrefetch(folderID: folder.id, entries: entries)
            persistFavoriteFolderSnapshot(folderID: folder.id, entries: entries, hasMore: more, userMID: identity.currentUserMID)
        } catch {
            guard favoriteFolderLoadAdmissions[folder.id]?.isCurrent(token) == true,
                await libraryReadMayApply(identity: identity, revision: revision, purpose: .interaction)
            else { return }
            favoriteFolderLoadAdmissions[folder.id]?.finish(token, succeeded: false)
            if error is CancellationError || Task.isCancelled { return }
            favoriteFolderEntryStates[folder.id] = .failed(error.localizedDescription)
        }
    }
    func isHistoryAutoLoadPaused(filter: AccountHistoryFilter, query: String) -> Bool {
        pausedHistoryFilterKeys.contains(AccountHistoryPaginationPolicy.filterKey(filter: filter, query: query))
    }
    func historySectionSnapshot(
        filter: AccountHistoryFilter,
        query: String,
        timestampTitle: String,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> AccountHistorySectionSnapshot {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let anchor = ensureHistoryDayAnchor(now: now, calendar: calendar)
        let key = HistorySnapshotCacheKey(
            revision: historyDataRevision,
            filter: filter,
            query: trimmed,
            timestampTitle: timestampTitle,
            dayStart: anchor.startOfToday)
        if let cached = cachedHistorySnapshot, cached.key == key {
            return cached.snapshot
        }
        if let previous = cachedHistorySnapshot,
            previous.key.timestampTitle != timestampTitle || previous.key.dayStart != anchor.startOfToday
        {
            historyPreparedRowsByID.removeAll(keepingCapacity: true)
        }
        var preparedRows: [AccountHistoryPreparedRow] = []
        preparedRows.reserveCapacity(accountHistory.count)
        for entry in accountHistory {
            if let existing = historyPreparedRowsByID[entry.id], existing.entry == entry {
                preparedRows.append(existing)
            } else {
                let prepared = AccountHistoryPresentationPolicy.makePreparedRow(
                    for: entry,
                    anchor: anchor,
                    timestampTitle: timestampTitle,
                    timeString: LibraryVideoDateFormatter.timeString(from:),
                    fullDateTimeString: LibraryVideoDateFormatter.string(from:))
                historyPreparedRowsByID[entry.id] = prepared
                preparedRows.append(prepared)
            }
        }
        let snapshot = AccountHistoryPresentationPolicy.makeSnapshot(
            preparedRows: preparedRows, filter: filter, query: trimmed)
        cachedHistorySnapshot = (key, snapshot)
        return snapshot
    }
    func requestHistoryPrefetchIfNeeded(
        currentID: String,
        filter: AccountHistoryFilter,
        query: String,
        timestampTitle: String
    ) {
        let snapshot = historySectionSnapshot(filter: filter, query: query, timestampTitle: timestampTitle)
        guard AccountHistoryPaginationPolicy.shouldTriggerPrefetch(
            currentID: currentID,
            prefetchTriggerIDs: snapshot.prefetchTriggerIDs,
            isFilteringOrSearching: snapshot.isFilteringOrSearching,
            isAutoLoadPausedForFilter: isHistoryAutoLoadPaused(filter: filter, query: query),
            hasMore: historyHasMore,
            isLoading: historyState.isLoading || historyLoadMoreState.isLoading)
        else { return }
        requestHistoryLoadMore(filter: filter, query: query, manual: false)
    }
    func requestHistoryLoadMore(
        filter: AccountHistoryFilter = .all,
        query: String = "",
        manual: Bool = false
    ) {
        let filterKey = AccountHistoryPaginationPolicy.filterKey(filter: filter, query: query)
        if manual {
            pausedHistoryFilterKeys.remove(filterKey)
        } else if pausedHistoryFilterKeys.contains(filterKey) {
            return
        }
        guard historyLoadMoreTask == nil,
            sessionStore.isLoggedIn,
            historyHasMore,
            !historyState.isLoading,
            !historyLoadMoreState.isLoading
        else { return }
        let token = UUID()
        historyLoadMoreTaskToken = token
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.historyLoadMoreTaskToken == token {
                    self.historyLoadMoreTask = nil
                    self.historyLoadMoreTaskToken = nil
                }
            }
            await self.loadMoreHistory(triggerFilter: filter, triggerQuery: query, manual: manual)
        }
        historyLoadMoreTask = task
    }
    func loadMoreHistoryIfNeeded(current item: AccountVideoEntry?) async {
        guard let item else { return }
        let snapshot = historySectionSnapshot(filter: .all, query: "", timestampTitle: AccountLibraryKind.history.timestampTitle)
        guard AccountHistoryPaginationPolicy.shouldTriggerPrefetch(
            currentID: item.id,
            prefetchTriggerIDs: snapshot.prefetchTriggerIDs,
            isFilteringOrSearching: false,
            isAutoLoadPausedForFilter: false,
            hasMore: historyHasMore,
            isLoading: historyState.isLoading || historyLoadMoreState.isLoading)
        else { return }
        await loadMoreHistory()
    }
    func loadMoreHistory(
        triggerFilter: AccountHistoryFilter = .all,
        triggerQuery: String = "",
        manual: Bool = false
    ) async {
        guard sessionStore.isLoggedIn, historyHasMore, !historyState.isLoading, !historyLoadMoreState.isLoading else {
            return
        }
        let trimmedQuery = triggerQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let filterKey = AccountHistoryPaginationPolicy.filterKey(filter: triggerFilter, query: trimmedQuery)
        if manual {
            pausedHistoryFilterKeys.remove(filterKey)
        } else if pausedHistoryFilterKeys.contains(filterKey) {
            return
        }
        let identity = api.requestSnapshot(purpose: .historyRead)
        let requestCursor = historyCursor
        let cursorKey = requestCursor.map { "\($0.max):\($0.viewAt)" } ?? "initial"
        guard let token = historyLoadAdmission.admit(.loadMore(cursor: cursorKey)) else { return }
        setHistoryLoadMoreStateIfChanged(.loading)
        do {
            let page = try await api.fetchAccountHistoryPage(cursor: requestCursor, pageSize: historyPageSize)
            guard historyLoadAdmission.isCurrent(token), historyRequestIdentityMatches(identity) else { return }
            historyLoadAdmission.finish(token, succeeded: true)
            let existingIDs = Set(accountHistory.map(\.id))
            var newUniqueEntries: [AccountVideoEntry] = []
            newUniqueEntries.reserveCapacity(page.entries.count)
            var seen = existingIDs
            for entry in page.entries where seen.insert(entry.id).inserted {
                newUniqueEntries.append(entry)
            }
            let isFilteringOrSearching = triggerFilter != .all || !trimmedQuery.isEmpty
            if isFilteringOrSearching {
                let matchedNewCount = AccountHistoryPresentationPolicy.filterAndSearch(
                    entries: newUniqueEntries, filter: triggerFilter, query: trimmedQuery
                ).count
                if AccountHistoryPaginationPolicy.shouldPauseAutoLoadAfterAppend(
                    isFilteringOrSearching: true, matchedNewItemCount: matchedNewCount)
                {
                    pausedHistoryFilterKeys.insert(filterKey)
                } else {
                    pausedHistoryFilterKeys.remove(filterKey)
                }
            }
            if !newUniqueEntries.isEmpty {
                var merged = accountHistory
                merged.append(contentsOf: newUniqueEntries)
                historyDataRevision &+= 1
                cachedHistorySnapshot = nil
                accountHistory = merged
                scheduleHistoryCoverPrefetch(for: newUniqueEntries)
            }
            historyCursor = page.nextHistoryCursor
            setHistoryHasMoreIfChanged(page.hasMore && !newUniqueEntries.isEmpty)
            setHistoryLoadMoreStateIfChanged(.idle)
        } catch {
            guard historyLoadAdmission.isCurrent(token), historyRequestIdentityMatches(identity) else { return }
            historyLoadAdmission.finish(token, succeeded: false)
            if error is CancellationError || Task.isCancelled {
                setHistoryLoadMoreStateIfChanged(.idle)
                return
            }
            setHistoryLoadMoreStateIfChanged(.failed(error.localizedDescription))
        }
    }
    func favoriteFolderSnapshot(
        folderID: Int, sortOrder: LibraryVideoOrder, query: String
    ) -> FavoriteFolderContentSnapshot {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = FavoriteFolderSnapshotCacheKey(
            revision: favoriteFolderDataRevisions[folderID] ?? 0, sortOrder: sortOrder, query: trimmed)
        if let cached = cachedFavoriteFolderSnapshots[folderID], cached.key == key {
            return cached.snapshot
        }
        let entries = favoriteFolderEntries[folderID] ?? []
        let arranged = sortOrder.arrange(entries, query: trimmed)
        let snapshot = FavoriteFolderContentSnapshot(
            entries: arranged,
            prefetchTriggerIDs: FavoriteFolderPaginationPolicy.prefetchTriggerIDs(for: arranged.map(\.id)),
            usesLocalArrangement: !trimmed.isEmpty || sortOrder != .original)
        cachedFavoriteFolderSnapshots[folderID] = (key, snapshot)
        return snapshot
    }
    func requestFavoriteFolderPrefetchIfNeeded(
        folder: FavoriteFolder, currentID: String, sortOrder: LibraryVideoOrder, query: String
    ) {
        let snapshot = favoriteFolderSnapshot(folderID: folder.id, sortOrder: sortOrder, query: query)
        let isLoading =
            (favoriteFolderEntryStates[folder.id]?.isLoading ?? false)
            || (favoriteFolderLoadMoreStates[folder.id]?.isLoading ?? false)
        guard FavoriteFolderPaginationPolicy.shouldTriggerPrefetch(
            currentID: currentID,
            prefetchTriggerIDs: snapshot.prefetchTriggerIDs,
            usesLocalArrangement: snapshot.usesLocalArrangement,
            hasMore: favoriteFolderHasMore[folder.id] == true,
            isLoading: isLoading)
        else { return }
        requestFavoriteFolderLoadMore(folder)
    }
    func requestFavoriteFolderLoadMore(_ folder: FavoriteFolder) {
        guard favoriteFolderLoadMoreTasks[folder.id] == nil,
            sessionStore.isLoggedIn,
            favoriteFolderHasMore[folder.id] == true,
            !(favoriteFolderEntryStates[folder.id]?.isLoading ?? false),
            !(favoriteFolderLoadMoreStates[folder.id]?.isLoading ?? false)
        else { return }
        let token = UUID()
        favoriteFolderLoadMoreTaskTokens[folder.id] = token
        favoriteFolderLoadMoreTasks[folder.id] = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.favoriteFolderLoadMoreTaskTokens[folder.id] == token {
                    self.favoriteFolderLoadMoreTasks.removeValue(forKey: folder.id)
                    self.favoriteFolderLoadMoreTaskTokens.removeValue(forKey: folder.id)
                }
            }
            await self.loadMoreFavoriteFolder(folder)
        }
    }
    func loadMoreFavoriteFolderIfNeeded(_ folder: FavoriteFolder, current item: AccountVideoEntry?) async {
        guard let item else { return }
        let snapshot = favoriteFolderSnapshot(folderID: folder.id, sortOrder: .original, query: "")
        let isLoading =
            (favoriteFolderEntryStates[folder.id]?.isLoading ?? false)
            || (favoriteFolderLoadMoreStates[folder.id]?.isLoading ?? false)
        guard FavoriteFolderPaginationPolicy.shouldTriggerPrefetch(
            currentID: item.id,
            prefetchTriggerIDs: snapshot.prefetchTriggerIDs,
            usesLocalArrangement: false,
            hasMore: favoriteFolderHasMore[folder.id] == true,
            isLoading: isLoading)
        else { return }
        await loadMoreFavoriteFolder(folder)
    }
    func loadMoreFavoriteFolder(_ folder: FavoriteFolder) async {
        let revision = api.libraryStore.accountFavoriteChangeRevision
        let identity = api.requestSnapshot(purpose: .interaction)
        guard sessionStore.isLoggedIn, favoriteFolderHasMore[folder.id] == true,
            !(favoriteFolderEntryStates[folder.id]?.isLoading ?? false),
            !(favoriteFolderLoadMoreStates[folder.id]?.isLoading ?? false)
        else { return }
        let nextPage = (favoriteFolderPages[folder.id] ?? 1) + 1
        var admission = favoriteFolderLoadAdmissions[folder.id] ?? FeedLoadAdmission()
        guard let token = admission.admit(.loadMore(cursor: "page:\(nextPage)")) else { return }
        favoriteFolderLoadAdmissions[folder.id] = admission
        if favoriteFolderLoadMoreStates[folder.id] != .loading {
            favoriteFolderLoadMoreStates[folder.id] = .loading
        }
        do {
            let page = try await api.fetchFavoriteFolderVideoPage(
                folderID: folder.id, page: nextPage, pageSize: accountLibraryPageSize)
            guard favoriteFolderLoadAdmissions[folder.id]?.isCurrent(token) == true,
                await libraryReadMayApply(identity: identity, revision: revision, purpose: .interaction)
            else { return }
            favoriteFolderLoadAdmissions[folder.id]?.finish(token, succeeded: true)
            let existing = favoriteFolderEntries[folder.id] ?? []
            var seen = Set(existing.map(\.id))
            var newUnique: [AccountVideoEntry] = []
            for entry in page.entries where seen.insert(entry.id).inserted { newUnique.append(entry) }
            if !newUnique.isEmpty {
                var merged = existing
                merged.append(contentsOf: newUnique)
                favoriteFolderDataRevisions[folder.id, default: 0] &+= 1
                cachedFavoriteFolderSnapshots.removeValue(forKey: folder.id)
                favoriteFolderEntries[folder.id] = merged
                scheduleFavoriteFolderCoverPrefetch(folderID: folder.id, entries: newUnique)
            }
            favoriteFolderPages[folder.id] = nextPage
            let hasMore = page.hasMore && !newUnique.isEmpty
            if favoriteFolderHasMore[folder.id] != hasMore { favoriteFolderHasMore[folder.id] = hasMore }
            if favoriteFolderLoadMoreStates[folder.id] != .idle { favoriteFolderLoadMoreStates[folder.id] = .idle }
        } catch {
            guard favoriteFolderLoadAdmissions[folder.id]?.isCurrent(token) == true,
                await libraryReadMayApply(identity: identity, revision: revision, purpose: .interaction)
            else { return }
            favoriteFolderLoadAdmissions[folder.id]?.finish(token, succeeded: false)
            if error is CancellationError || Task.isCancelled {
                if favoriteFolderLoadMoreStates[folder.id] != .idle { favoriteFolderLoadMoreStates[folder.id] = .idle }
                return
            }
            favoriteFolderLoadMoreStates[folder.id] = .failed(error.localizedDescription)
        }
    }
    func completeWebLogin(with cookies: [HTTPCookie]) async {
        do {
            cancelQRCodeLogin()
            try sessionStore.saveLoginCookies(cookies, credentialKind: .web)
            loginMessage = "网页登录成功，首页推荐建议优先选择网页端。"
            await api.ensureRiskControlSessionReady(force: true)
            await refreshUser()
        } catch { loginMessage = error.localizedDescription }
    }
    func logout() {
        cancelQRCodeLogin()
        try? sessionStore.logout()
        BiliWebCookieStore.clearLoginCookies()
        resetAccountLibraryState()
        loginMessage = ""
        qrLoginState = .idle
    }
    func startQRCodeLogin() async {
        cancelQRCodeLogin()
        qrLoginState = .loading
        loginMessage = ""
        do {
            let info = try await api.generateAppQRCodeLogin()
            guard !Task.isCancelled else { return }
            let autoConfirmMessage: String
            do {
                try await api.confirmAppQRCodeLoginWithCurrentSession(authCode: info.qrcodeKey)
                autoConfirmMessage = ""
            } catch { autoConfirmMessage = error.localizedDescription }
            guard !Task.isCancelled else { return }
            qrLoginState =
                autoConfirmMessage.isEmpty
                ? .scanned(info, "已用当前账号确认，正在获取移动端凭证") : .waiting(info, "自动确认未完成：\(autoConfirmMessage)。可用 B 站扫码或打开确认")
            qrLoginTask = Task { [weak self] in await self?.pollQRCodeLogin(info) }
        } catch { qrLoginState = .failed(error.localizedDescription) }
    }
    func cancelQRCodeLogin() {
        qrLoginTask?.cancel()
        qrLoginTask = nil
    }
    func sendAppSMSCode(phone: String, countryCode: String) async throws -> String {
        cancelQRCodeLogin()
        await api.ensureRiskControlSessionReady(force: false)
        let info = try await api.sendAppSMSCode(
            phone: Self.normalizedPhone(phone), countryCode: Self.normalizedCountryCode(countryCode))
        guard let captchaKey = info.captchaKey, !captchaKey.isEmpty else { throw BiliAPIError.missingPayload }
        return captchaKey
    }
    func completeAppSMSLogin(phone: String, countryCode: String, code: String, captchaKey: String) async throws {
        cancelQRCodeLogin()
        let loginData = try await api.loginWithAppSMS(
            phone: Self.normalizedPhone(phone), countryCode: Self.normalizedCountryCode(countryCode),
            code: code.trimmingCharacters(in: .whitespacesAndNewlines), captchaKey: captchaKey)
        let cookieValues = loginData.loginCookieValues
        guard !cookieValues.isEmpty else { throw BiliAPIError.missingPayload }
        try sessionStore.saveLoginCookies(cookieValues, credentialKind: .appSMS)
        guard sessionStore.isLoggedIn else { throw BiliAPIError.missingSESSDATA }
        loginMessage = sessionStore.appAccessKey() == nil ? "登录成功，但没有拿到 access_key" : "短信登录成功，App 端推荐会更接近官方客户端。"
        await api.ensureRiskControlSessionReady(force: true)
        await refreshUser()
    }
    private func pollQRCodeLogin(_ info: QRCodeLoginInfo) async {
        while !Task.isCancelled {
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            do {
                let result = try await api.pollAppQRCodeLogin(authCode: info.qrcodeKey)
                switch result.status {
                case .waitingForScan:
                    if case .waiting = qrLoginState { break }
                    qrLoginState = .waiting(info, result.message ?? "请使用 B 站客户端扫码")
                case .waitingForConfirm: qrLoginState = .scanned(info, result.message ?? "已扫码，请在手机上确认")
                case .expired:
                    qrLoginState = .expired(result.message ?? "二维码已过期")
                    return
                case .confirmed:
                    guard let loginData = result.loginData else {
                        qrLoginState = .failed("登录成功但没有拿到移动端凭证，请改用网页登录。")
                        return
                    }
                    let cookieValues = loginData.loginCookieValues
                    guard !cookieValues.isEmpty else {
                        qrLoginState = .failed("登录成功但没有拿到 Cookie，请改用网页登录。")
                        return
                    }
                    try sessionStore.saveLoginCookies(cookieValues, credentialKind: .appQRCodeTV)
                    guard sessionStore.isLoggedIn else {
                        qrLoginState = .failed("登录成功但没有拿到 Cookie，请改用网页登录。")
                        return
                    }
                    if sessionStore.appAccessKey() == nil {
                        loginMessage = "登录成功，但没有拿到 access_key"
                        qrLoginState = .succeeded("登录成功，但移动端凭证缺失")
                    } else {
                        loginMessage = "扫码登录成功；如 App 端推荐不准，可改用短信登录或网页端推荐。"
                        qrLoginState = .succeeded("扫码登录成功")
                    }
                    await api.ensureRiskControlSessionReady(force: true)
                    await refreshUser()
                    return
                case .unknown(let code): qrLoginState = .waiting(info, "\(result.message ?? "未知状态") (\(code))")
                }
            } catch {
                if !Task.isCancelled, !Self.isTransientQRCodePollingError(error) {
                    qrLoginState = .waiting(info, error.localizedDescription)
                }
            }
        }
    }
    private nonisolated static func normalizedPhone(_ value: String) -> String {
        value.filter(\.isNumber).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private nonisolated static func normalizedCountryCode(_ value: String) -> String {
        let digits = value.filter(\.isNumber)
        return digits.isEmpty ? "86" : digits
    }
    private nonisolated static func isTransientQRCodePollingError(_ error: Error) -> Bool {
        let nsError = error as NSError
        guard nsError.domain == NSURLErrorDomain else { return false }
        switch URLError.Code(rawValue: nsError.code) {
        case .networkConnectionLost, .notConnectedToInternet, .timedOut, .cancelled: return true
        default: return false
        }
    }
    func synchronizeManagedLibrary(kind: AccountLibraryKind, folder: FavoriteFolder? = nil) async {
        guard kind != .history else { return }
        let purpose: BiliAccountPurpose = kind == .watchLater ? .historyRead : .interaction
        let snapshot = api.requestSnapshot(purpose: purpose)
        let key = "\(snapshot.currentUserMID ?? 0)-\(snapshot.playbackCredentialVersion)-\(snapshot.isLoggedIn)"
        let changedAccount = managedLibraryIdentity[purpose] != key
        let pageKey = "\(purpose.rawValue)-\(folder?.id ?? 0)"
        let changedData = managedLibraryRevision[pageKey] != api.libraryStore.accountLibraryRevision(for: purpose)
        if changedAccount {
            libraryManagement.clearDisplayedContext(purpose: purpose)
            if purpose == .historyRead {
                accountWatchLater = []
                watchLaterState = .idle
            } else {
                resetFavoriteLibraryState()
            }
        }
        managedLibraryIdentity[purpose] = key
        managedLibraryRevision[pageKey] = api.libraryStore.accountLibraryRevision(for: purpose)
        guard snapshot.isLoggedIn, changedAccount || changedData else { return }
        if let folder {
            guard folder.canManage(accountMID: snapshot.currentUserMID) else {
                favoriteFolderEntryStates[folder.id] = .failed("该收藏夹不属于当前收藏账号")
                return
            }
            await refreshFavoriteFolder(folder)
        } else if kind == .favorites {
            await refreshFavorites()
        } else if kind == .watchLater {
            await refreshWatchLater()
        }
    }
    private func libraryReadMayApply(
        identity: BiliAPIClient.RequestSnapshot, revision: Int, purpose: BiliAccountPurpose
    ) async -> Bool {
        let current = api.requestSnapshot(purpose: purpose)
        return api.libraryStore.accountLibraryRevision(for: purpose) == revision && current.isLoggedIn
            && current.currentUserMID == identity.currentUserMID
            && current.playbackCredentialVersion == identity.playbackCredentialVersion
            && current.cookieHeader == identity.cookieHeader
    }
    private func resetFavoriteLibraryState() {
        favoriteFolderLoadMoreTasks.values.forEach { $0.cancel() }
        favoriteFolderLoadMoreTasks.removeAll()
        favoriteFolderLoadMoreTaskTokens.removeAll()
        favoriteFolderCoverPrefetchTasks.values.forEach { $0.cancel() }
        favoriteFolderCoverPrefetchTasks.removeAll()
        favoriteFolderLoadAdmissions.removeAll()
        favoriteFolderDataRevisions.removeAll()
        cachedFavoriteFolderSnapshots.removeAll()
        favoriteFolders = []
        accountFavorites = []
        favoriteFolderEntries = [:]
        favoriteFolderEntryStates = [:]
        favoriteFolderLoadMoreStates = [:]
        favoriteFolderPages = [:]
        favoriteFolderHasMore = [:]
        favoriteState = .idle
    }
    private func scheduleFavoriteFolderCoverPrefetch(folderID: Int, entries: [AccountVideoEntry]) {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        let isConservative = PlaybackEnvironment.current.shouldPreferConservativePlayback
        let thumbnailHeight = Int(api.libraryStore.videoCoverAspectRatio.height(forWidth: 288))
        let sources = entries.prefix(isConservative ? 6 : 20).compactMap { entry -> RemoteImageSource? in
            guard let pic = entry.pic?.normalizedBiliURL(),
                let url = URL(string: pic.biliCoverThumbnailURL(width: 288, height: thumbnailHeight))
            else { return nil }
            return RemoteImageSource(url: url, fallbackURL: URL(string: pic))
        }
        guard !sources.isEmpty else { return }
        favoriteFolderCoverPrefetchTasks.removeValue(forKey: folderID)?.cancel()
        favoriteFolderCoverPrefetchTasks[folderID] = Task(priority: .utility) {
            await RemoteImageCache.shared.prefetch(
                sources, targetPixelSize: 288, maximumConcurrentLoads: isConservative ? 2 : 4)
        }
    }
    private func resetAccountLibraryState() {
        historyLoadMoreTask?.cancel()
        historyLoadMoreTask = nil
        historyLoadMoreTaskToken = nil
        historyCoverPrefetchTask?.cancel()
        historyCoverPrefetchTask = nil
        historyPlaybackPreloadTask?.cancel()
        historyPlaybackPreloadTask = nil
        historyLoadAdmission.supersede()
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
            Task(priority: .utility) { await AccountLibrarySnapshotStore.shared.clearAll() }
        }
        historyPreparedRowsByID.removeAll()
        historyDayAnchor = nil
        cachedHistorySnapshot = nil
        pausedHistoryFilterKeys.removeAll()
        historyDataRevision &+= 1
        accountHistory = []
        accountWatchLater = []
        setHistoryLoadMoreStateIfChanged(.idle)
        setHistoryHasMoreIfChanged(false)
        historyCursor = nil
        historyState = .idle
        watchLaterState = .idle
        resetFavoriteLibraryState()
    }
    private func historyRequestIdentityMatches(_ identity: BiliAPIClient.RequestSnapshot) -> Bool {
        let current = api.requestSnapshot(purpose: .historyRead)
        return current.isLoggedIn
            && current.currentUserMID == identity.currentUserMID
            && current.playbackCredentialVersion == identity.playbackCredentialVersion
            && current.cookieHeader == identity.cookieHeader
    }
    private func setHistoryLoadMoreStateIfChanged(_ next: LoadingState) {
        if historyLoadMoreState != next { historyLoadMoreState = next }
    }
    private func setHistoryHasMoreIfChanged(_ next: Bool) {
        if historyHasMore != next { historyHasMore = next }
    }
    @discardableResult
    private func ensureHistoryDayAnchor(now: Date = Date(), calendar: Calendar = .current) -> AccountHistoryDayAnchor {
        let startOfToday = calendar.startOfDay(for: now)
        if let existing = historyDayAnchor, existing.startOfToday == startOfToday {
            return existing
        }
        let anchor = AccountHistoryDayAnchor.make(now: now, calendar: calendar)
        historyDayAnchor = anchor
        historyPreparedRowsByID.removeAll(keepingCapacity: true)
        cachedHistorySnapshot = nil
        return anchor
    }
    private func resetHistoryPreparedCache(for entries: [AccountVideoEntry]) {
        historyDayAnchor = AccountHistoryDayAnchor.make()
        historyPreparedRowsByID.removeAll(keepingCapacity: true)
        historyPreparedRowsByID.reserveCapacity(entries.count)
        cachedHistorySnapshot = nil
        historyDataRevision &+= 1
    }
    private func scheduleHistoryCoverPrefetch(for incomingEntries: [AccountVideoEntry]) {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        let isConservative = PlaybackEnvironment.current.shouldPreferConservativePlayback
        let thumbnailHeight = Int(api.libraryStore.videoCoverAspectRatio.height(forWidth: 288))
        let sources = incomingEntries.prefix(isConservative ? 6 : 20).compactMap { entry -> RemoteImageSource? in
            guard let pic = entry.pic?.normalizedBiliURL(),
                let url = URL(string: pic.biliCoverThumbnailURL(width: 288, height: thumbnailHeight))
            else { return nil }
            return RemoteImageSource(url: url, fallbackURL: URL(string: pic))
        }
        guard !sources.isEmpty else { return }
        historyCoverPrefetchTask?.cancel()
        historyCoverPrefetchTask = Task(priority: .utility) {
            await RemoteImageCache.shared.prefetch(
                sources, targetPixelSize: 288, maximumConcurrentLoads: isConservative ? 2 : 4)
        }
    }
    func restoreHistorySnapshotIfAvailable() async {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil,
            sessionStore.isLoggedIn, accountHistory.isEmpty,
            let userMID = api.requestSnapshot(purpose: .historyRead).currentUserMID, userMID > 0
        else { return }
        let identity = api.requestSnapshot(purpose: .historyRead)
        guard let snapshot = await AccountLibrarySnapshotStore.shared.loadHistory(userMID: userMID),
            accountHistory.isEmpty, historyRequestIdentityMatches(identity)
        else { return }
        let entries = snapshot.entries.map { $0.toEntry() }
        resetHistoryPreparedCache(for: entries)
        accountHistory = entries
        historyCursor = snapshot.cursor.map { AccountHistoryCursor(max: $0.max, viewAt: $0.viewAt) }
        setHistoryHasMoreIfChanged(snapshot.hasMore)
        if historyState == .idle { historyState = .loaded }
        scheduleHistoryCoverPrefetch(for: entries)
        scheduleTopHistoryPlaybackPreload(for: entries)
    }
    func restoreWatchLaterSnapshotIfAvailable() async {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil,
            sessionStore.isLoggedIn, accountWatchLater.isEmpty,
            let userMID = api.requestSnapshot(purpose: .historyRead).currentUserMID, userMID > 0
        else { return }
        let identity = api.requestSnapshot(purpose: .historyRead)
        guard let snapshot = await AccountLibrarySnapshotStore.shared.loadWatchLater(userMID: userMID),
            accountWatchLater.isEmpty, historyRequestIdentityMatches(identity)
        else { return }
        accountWatchLater = snapshot.entries.map { $0.toEntry() }
        if watchLaterState == .idle { watchLaterState = .loaded }
    }
    func restoreFavoritesSnapshotIfAvailable() async {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil,
            sessionStore.isLoggedIn, favoriteFolders.isEmpty, accountFavorites.isEmpty
        else { return }
        let identity = api.requestSnapshot(purpose: .interaction)
        guard let userMID = identity.currentUserMID, userMID > 0,
            let snapshot = await AccountLibrarySnapshotStore.shared.loadFavorites(userMID: userMID),
            favoriteFolders.isEmpty, accountFavorites.isEmpty
        else { return }
        let current = api.requestSnapshot(purpose: .interaction)
        guard current.isLoggedIn, current.currentUserMID == identity.currentUserMID,
            current.playbackCredentialVersion == identity.playbackCredentialVersion,
            current.cookieHeader == identity.cookieHeader
        else { return }
        favoriteFolders = snapshot.folders.map { $0.toFolder() }
        accountFavorites = snapshot.entries.map { $0.toEntry() }
        if favoriteState == .idle { favoriteState = .loaded }
    }
    func restoreFavoriteFolderSnapshotIfAvailable(_ folder: FavoriteFolder) async {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil,
            sessionStore.isLoggedIn, (favoriteFolderEntries[folder.id] ?? []).isEmpty
        else { return }
        let identity = api.requestSnapshot(purpose: .interaction)
        guard let userMID = identity.currentUserMID, userMID > 0,
            let snapshot = await AccountLibrarySnapshotStore.shared.loadFavoriteFolder(
                folderID: folder.id, userMID: userMID),
            (favoriteFolderEntries[folder.id] ?? []).isEmpty
        else { return }
        let current = api.requestSnapshot(purpose: .interaction)
        guard current.isLoggedIn, current.currentUserMID == identity.currentUserMID,
            current.playbackCredentialVersion == identity.playbackCredentialVersion,
            current.cookieHeader == identity.cookieHeader
        else { return }
        let entries = snapshot.entries.map { $0.toEntry() }
        favoriteFolderDataRevisions[folder.id, default: 0] &+= 1
        cachedFavoriteFolderSnapshots.removeValue(forKey: folder.id)
        favoriteFolderEntries[folder.id] = entries
        if favoriteFolderHasMore[folder.id] != snapshot.hasMore { favoriteFolderHasMore[folder.id] = snapshot.hasMore }
        if (favoriteFolderEntryStates[folder.id] ?? .idle) == .idle { favoriteFolderEntryStates[folder.id] = .loaded }
        scheduleFavoriteFolderCoverPrefetch(folderID: folder.id, entries: entries)
    }
    private func persistHistorySnapshot(
        entries: [AccountVideoEntry], cursor: AccountHistoryCursor?, hasMore: Bool, userMID: Int?
    ) {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil, let userMID, userMID > 0 else {
            return
        }
        Task(priority: .utility) {
            await AccountLibrarySnapshotStore.shared.saveHistory(
                entries: entries, cursor: cursor, hasMore: hasMore, userMID: userMID)
        }
    }
    private func persistWatchLaterSnapshot(entries: [AccountVideoEntry], userMID: Int?) {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil, let userMID, userMID > 0 else {
            return
        }
        Task(priority: .utility) {
            await AccountLibrarySnapshotStore.shared.saveWatchLater(entries: entries, userMID: userMID)
        }
    }
    private func persistFavoritesSnapshot(folders: [FavoriteFolder], entries: [AccountVideoEntry], userMID: Int?) {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil, let userMID, userMID > 0 else {
            return
        }
        Task(priority: .utility) {
            await AccountLibrarySnapshotStore.shared.saveFavorites(folders: folders, entries: entries, userMID: userMID)
        }
    }
    private func persistFavoriteFolderSnapshot(
        folderID: Int, entries: [AccountVideoEntry], hasMore: Bool, userMID: Int?
    ) {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil, let userMID, userMID > 0 else {
            return
        }
        Task(priority: .utility) {
            await AccountLibrarySnapshotStore.shared.saveFavoriteFolder(
                folderID: folderID, entries: entries, hasMore: hasMore, userMID: userMID)
        }
    }
    private func scheduleTopHistoryPlaybackPreload(for entries: [AccountVideoEntry]) {
        historyPlaybackPreloadTask?.cancel()
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil,
            !PlaybackEnvironment.current.shouldPreferConservativePlayback,
            let first = entries.first(where: { !$0.bvid.isEmpty && !$0.bvid.hasPrefix("av") && !$0.isPGCHistoryEntry && $0.cid != nil })
        else {
            historyPlaybackPreloadTask = nil
            return
        }
        let video = first.videoItem
        let api = self.api
        let preferredQuality = api.libraryStore.effectivePreferredVideoQuality
        let cdnPreference = api.libraryStore.effectivePlaybackCDNPreference
        historyPlaybackPreloadTask = Task(priority: .utility) {
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled, !PlaybackEnvironment.current.shouldPreferConservativePlayback else { return }
            await VideoPreloadCenter.shared.updatePlaybackPreferences(
                preferredQuality: preferredQuality, cdnPreference: cdnPreference)
            await VideoPreloadCenter.shared.preloadPlayInfo(
                video, api: api, preferredQuality: preferredQuality, cdnPreference: cdnPreference,
                priority: .utility, warmsMedia: true, mediaWarmupMode: .routePlanOnly, mediaWarmupDelay: 0.1,
                preloadSource: "history")
        }
    }
    private nonisolated static func uniqued(_ entries: [AccountVideoEntry]) -> [AccountVideoEntry] {
        appendingUnique(entries, to: [])
    }
    private nonisolated static func appendingUnique(
        _ newEntries: [AccountVideoEntry], to existingEntries: [AccountVideoEntry]
    ) -> [AccountVideoEntry] {
        var result = existingEntries
        var seen = Set(existingEntries.map(\.id))
        for entry in newEntries where seen.insert(entry.id).inserted { result.append(entry) }
        return result
    }
}

enum QRCodeLoginState: Equatable {
    case idle
    case loading
    case waiting(QRCodeLoginInfo, String)
    case scanned(QRCodeLoginInfo, String)
    case expired(String)
    case succeeded(String)
    case failed(String)
    var codeInfo: QRCodeLoginInfo? {
        switch self {
        case .waiting(let info, _), .scanned(let info, _): return info
        default: return nil
        }
    }
    var message: String {
        switch self {
        case .idle: return ""
        case .loading: return "正在生成二维码"
        case .waiting(_, let message), .scanned(_, let message), .expired(let message), .succeeded(let message),
            .failed(let message):
            return message
        }
    }
}
