import Combine
import Foundation
import SwiftUI

enum SearchSortOrder: String, CaseIterable, Identifiable, Hashable {
    case comprehensive
    case mostPlayed
    case newest
    case mostSaved

    var id: String { rawValue }

    var title: String {
        switch self {
        case .comprehensive:
            return "综合排序"
        case .mostPlayed:
            return "最多播放"
        case .newest:
            return "最新发布"
        case .mostSaved:
            return "最多收藏"
        }
    }

    var apiValue: String? {
        switch self {
        case .comprehensive:
            return nil
        case .mostPlayed:
            return "click"
        case .newest:
            return "pubdate"
        case .mostSaved:
            return "stow"
        }
    }
}

enum SearchScope: String, CaseIterable, Identifiable, Hashable, Sendable {
    case video
    case live
    case bangumi
    case movie
    case article
    case user

    var id: String { rawValue }

    var title: String {
        switch self {
        case .video:
            return "视频"
        case .live:
            return "直播"
        case .bangumi:
            return "番剧"
        case .movie:
            return "影视"
        case .article:
            return "专栏"
        case .user:
            return "UP主"
        }
    }

    var systemImage: String {
        switch self {
        case .video:
            return "play.rectangle"
        case .live:
            return "dot.radiowaves.left.and.right"
        case .bangumi:
            return "play.tv"
        case .movie:
            return "film"
        case .article:
            return "doc.text"
        case .user:
            return "person.crop.circle"
        }
    }

    var supportsOrder: Bool {
        self == .video
    }
}

enum SearchResultItem: Identifiable, Hashable, Sendable {
    case video(VideoItem)
    case live(SearchLiveRoomItem)
    case user(SearchUserItem)
    case bangumi(SearchMediaItem)
    case movie(SearchMediaItem)
    case article(SearchArticleItem)

    var id: String {
        switch self {
        case .video(let video):
            return "video-\(video.id)"
        case .live(let room):
            return "live-\(room.roomID)"
        case .user(let user):
            return "user-\(user.id)"
        case .bangumi(let media):
            return "bangumi-\(media.id)"
        case .movie(let media):
            return "movie-\(media.id)"
        case .article(let article):
            return "article-\(article.id)"
        }
    }

    var sectionTitle: String {
        switch self {
        case .video:
            return "视频"
        case .live:
            return "直播"
        case .user:
            return "UP主"
        case .bangumi:
            return "番剧"
        case .movie:
            return "影视"
        case .article:
            return "专栏"
        }
    }

    var sectionSystemImage: String {
        switch self {
        case .video:
            return "play.rectangle"
        case .live:
            return "dot.radiowaves.left.and.right"
        case .user:
            return "person.crop.circle"
        case .bangumi:
            return "play.tv"
        case .movie:
            return "film"
        case .article:
            return "doc.text"
        }
    }
}

nonisolated struct SearchSuggestionEntry: Identifiable, Hashable, Sendable {
    enum Source: Hashable, Sendable {
        case history
        case remote
    }

    let value: String
    let highlightedMarkup: String?
    let source: Source

    var id: String { "\(source)-\(value)" }
}

nonisolated protocol SearchAPIProviding: Sendable {
    func fetchHotSearch() async throws -> [HotSearchItem]
    func fetchSearchSuggest(term: String) async throws -> [SearchSuggestItem]
    func searchVideos(keyword: String, page: Int, order: String?) async throws -> [VideoItem]
    func searchLiveRooms(keyword: String, page: Int) async throws -> [SearchLiveRoomItem]
    func searchUsers(keyword: String, page: Int) async throws -> [SearchUserItem]
    func searchBangumi(keyword: String, page: Int) async throws -> [SearchMediaItem]
    func searchMovies(keyword: String, page: Int) async throws -> [SearchMediaItem]
    func searchArticles(keyword: String, page: Int) async throws -> [SearchArticleItem]
}

extension BiliAPIClient: SearchAPIProviding {}

@MainActor
final class SearchViewModel: ObservableObject {
    @Published var query = ""
    @Published var selectedScope: SearchScope = .video
    @Published var selectedOrder: SearchSortOrder = .comprehensive
    @Published var hotSearches: [HotSearchItem] = []
    @Published var suggestions: [SearchSuggestItem] = []
    @Published var results: [SearchResultItem] = []
    @Published var state: LoadingState = .idle
    @Published var hotSearchState: LoadingState = .idle
    @Published private(set) var searchHistory: [String] = []
    private(set) var hotSearchesRevision = 0
    private(set) var suggestionsRevision = 0
    private(set) var resultsRevision = 0

    static let maxSearchHistoryCount = 10
    static let suggestionDebounceDelay: Duration = .milliseconds(200)
    static let maxDisplayedSuggestions = 8
    static let maxMatchedHistorySuggestions = 2
    private static let searchHistoryStorageKey = "bili.search.recentHistory"

    private let api: any SearchAPIProviding
    private let historyDefaults: UserDefaults
    private let debouncer = TaskDebouncer()
    private var activeSearchTask: Task<Void, Never>?
    private var coverPrefetchTask: Task<Void, Never>?
    private var page = 1
    private var lastKeyword = ""
    private var hasMore = false
    private var searchGeneration = 0

    init(api: any SearchAPIProviding, historyDefaults: UserDefaults = .standard) {
        self.api = api
        self.historyDefaults = historyDefaults
        self.searchHistory = Self.loadSearchHistory(from: historyDefaults)
    }

    var showsDiscovery: Bool {
        results.isEmpty && lastKeyword.isEmpty
    }

    var showsSuggestions: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && lastKeyword.isEmpty
    }

    var displayedSuggestions: [SearchSuggestionEntry] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return [] }

        let lowercasedTerm = term.lowercased()
        let prefixMatches = searchHistory.filter { $0.lowercased().hasPrefix(lowercasedTerm) }
        let containsMatches = searchHistory.filter {
            let lowercasedItem = $0.lowercased()
            return !lowercasedItem.hasPrefix(lowercasedTerm) && lowercasedItem.contains(lowercasedTerm)
        }
        let historyEntries = (prefixMatches + containsMatches)
            .prefix(Self.maxMatchedHistorySuggestions)
            .map { SearchSuggestionEntry(value: $0, highlightedMarkup: nil, source: .history) }

        var seen = Set(historyEntries.map { $0.value.lowercased() })
        var combined = historyEntries
        for item in suggestions {
            let key = item.value.lowercased()
            guard seen.insert(key).inserted else { continue }
            combined.append(
                SearchSuggestionEntry(
                    value: item.value,
                    highlightedMarkup: item.name,
                    source: .remote
                )
            )
            if combined.count >= Self.maxDisplayedSuggestions { break }
        }
        return combined
    }

    var showsEmptyResults: Bool {
        results.isEmpty && !lastKeyword.isEmpty && state == .loaded
    }

    var searchPrompt: String {
        "搜索\(selectedScope.title)"
    }

    var emptyResultsTitle: String {
        "没有找到\(selectedScope.title)"
    }

    func loadHotSearch() async {
        guard !hotSearchState.isLoading else { return }
        hotSearchState = .loading
        do {
            updateHotSearches(try await api.fetchHotSearch())
            hotSearchState = .loaded
        } catch {
            hotSearchState = Task.isCancelled ? .idle : .failed(error.localizedDescription)
        }
    }

    func restoreDiscoveryState(loadHotSearches: Bool = true) async {
        guard showsDiscovery else { return }

        guard loadHotSearches else { return }
        guard hotSearches.isEmpty, hotSearchState != .loaded else { return }
        await loadHotSearch()
    }

    func queryChanged() {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else {
            debouncer.cancel()
            invalidateSearchRequests()
            updateSuggestions([])
            updateResults([])
            lastKeyword = ""
            hasMore = false
            state = .idle
            return
        }
        if term != lastKeyword {
            invalidateSearchRequests()
            updateResults([])
            lastKeyword = ""
            hasMore = false
            state = .idle
        }
        debouncer.schedule(delay: Self.suggestionDebounceDelay) { [weak self] in
            await self?.loadSuggestions(term: term)
        }
    }

    func clearQuery() {
        debouncer.cancel()
        invalidateSearchRequests()
        query = ""
        updateSuggestions([])
        updateResults([])
        lastKeyword = ""
        hasMore = false
        state = .idle
    }

    func search(_ keyword: String? = nil) async {
        let term = (keyword ?? query).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return }
        recordSearchHistory(term)
        debouncer.cancel()
        let generation = beginSearchRequest()
        query = term
        page = 1
        lastKeyword = term
        hasMore = false
        updateSuggestions([])
        updateResults([])
        state = .loading
        let scope = selectedScope
        let order = selectedOrder
        let task = Task { [weak self] in
            guard let self else { return }
            await self.performSearch(
                keyword: term,
                generation: generation,
                scope: scope,
                order: order
            )
        }
        activeSearchTask = task
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }

    func searchHotSearch(_ item: HotSearchItem) async {
        selectedScope = .video
        selectedOrder = .comprehensive
        await search(item.keyword)
    }

    func searchSuggestion(_ item: SearchSuggestItem) async {
        await search(item.value)
    }

    func searchSuggestion(_ entry: SearchSuggestionEntry) async {
        await search(entry.value)
    }

    func applySuggestionToQuery(_ text: String) {
        query = text
        queryChanged()
    }

    func searchHistoryItem(_ keyword: String) async {
        await search(keyword)
    }

    func removeSearchHistoryItem(_ keyword: String) {
        searchHistory.removeAll { $0 == keyword }
        historyDefaults.set(searchHistory, forKey: Self.searchHistoryStorageKey)
    }

    func clearSearchHistory() {
        searchHistory = []
        historyDefaults.removeObject(forKey: Self.searchHistoryStorageKey)
    }

    private func recordSearchHistory(_ keyword: String) {
        var next = searchHistory.filter { $0 != keyword }
        next.insert(keyword, at: 0)
        if next.count > Self.maxSearchHistoryCount {
            next = Array(next.prefix(Self.maxSearchHistoryCount))
        }
        searchHistory = next
        historyDefaults.set(next, forKey: Self.searchHistoryStorageKey)
    }

    private static func loadSearchHistory(from defaults: UserDefaults) -> [String] {
        let raw = defaults.stringArray(forKey: searchHistoryStorageKey) ?? []
        var seen = Set<String>()
        var result = [String]()
        for item in raw {
            let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { continue }
            result.append(trimmed)
            if result.count >= maxSearchHistoryCount { break }
        }
        return result
    }

    func selectScope(_ scope: SearchScope, animation: Animation? = nil) async {
        guard selectedScope != scope else { return }
        if let animation {
            withAnimation(animation) {
                selectedScope = scope
            }
        } else {
            selectedScope = scope
        }
        guard !lastKeyword.isEmpty else { return }
        await search(lastKeyword)
    }

    func selectOrder(_ order: SearchSortOrder) async {
        guard selectedOrder != order else { return }
        selectedOrder = order
        guard selectedScope.supportsOrder, !lastKeyword.isEmpty else { return }
        await search(lastKeyword)
    }

    private static let paginationPrefetchWindow = 4

    func loadMoreIfNeeded(current item: SearchResultItem?) async {
        guard let item,
            !state.isLoading,
            !lastKeyword.isEmpty,
            hasMore,
            let index = results.lastIndex(where: { $0.id == item.id }),
            index >= max(0, results.count - Self.paginationPrefetchWindow)
        else { return }
        let generation = searchGeneration
        let keyword = lastKeyword
        let nextPage = page + 1
        let scope = selectedScope
        let order = selectedOrder
        page = nextPage
        state = .loading
        do {
            let more = try await fetchResults(
                keyword: keyword,
                page: nextPage,
                scope: scope,
                order: order
            )
            guard generation == searchGeneration else { return }
            if more.isEmpty {
                hasMore = false
            }
            appendUnique(more)
            scheduleCoverPrefetch(for: more)
            state = .loaded
        } catch {
            guard generation == searchGeneration else { return }
            page = max(1, page - 1)
            state = .failed(error.localizedDescription)
        }
    }

    private func performSearch(
        keyword: String,
        generation: Int,
        scope: SearchScope,
        order: SearchSortOrder
    ) async {
        do {
            let fetched = try await fetchResults(
                keyword: keyword,
                page: 1,
                scope: scope,
                order: order
            )
            try Task.checkCancellation()
            guard generation == searchGeneration else { return }
            updateResults(fetched)
            scheduleCoverPrefetch(for: fetched)
            hasMore = !fetched.isEmpty
            state = .loaded
        } catch is CancellationError {
            guard generation == searchGeneration else { return }
            state = .idle
        } catch {
            guard generation == searchGeneration else { return }
            state = .failed(error.localizedDescription)
        }
    }

    private func fetchResults(
        keyword: String,
        page: Int,
        scope: SearchScope,
        order: SearchSortOrder
    ) async throws -> [SearchResultItem] {
        switch scope {
        case .video:
            return try await api.searchVideos(keyword: keyword, page: page, order: order.apiValue)
                .map(SearchResultItem.video)
        case .live:
            return try await api.searchLiveRooms(keyword: keyword, page: page)
                .map(SearchResultItem.live)
        case .bangumi:
            return try await api.searchBangumi(keyword: keyword, page: page)
                .map(SearchResultItem.bangumi)
        case .movie:
            return try await api.searchMovies(keyword: keyword, page: page)
                .map(SearchResultItem.movie)
        case .article:
            return try await api.searchArticles(keyword: keyword, page: page)
                .map(SearchResultItem.article)
        case .user:
            return try await api.searchUsers(keyword: keyword, page: page)
                .map(SearchResultItem.user)
        }
    }

    private func loadSuggestions(term: String) async {
        do {
            let fetched = try await api.fetchSearchSuggest(term: term)
            guard query.trimmingCharacters(in: .whitespacesAndNewlines) == term else { return }
            updateSuggestions(fetched)
        } catch {
            guard query.trimmingCharacters(in: .whitespacesAndNewlines) == term else { return }
            updateSuggestions([])
        }
    }

    private func appendUnique(_ more: [SearchResultItem]) {
        let existing = Set(results.map(\.id))
        let uniqueItems = more.filter { !existing.contains($0.id) }
        guard !uniqueItems.isEmpty else { return }
        results.append(contentsOf: uniqueItems)
        resultsRevision &+= 1
    }

    private func updateHotSearches(_ values: [HotSearchItem]) {
        guard hotSearches != values else { return }
        hotSearches = values
        hotSearchesRevision &+= 1
    }

    private func updateSuggestions(_ values: [SearchSuggestItem]) {
        guard suggestions != values else { return }
        suggestions = values
        suggestionsRevision &+= 1
    }

    private func updateResults(_ values: [SearchResultItem]) {
        guard results != values else { return }
        results = values
        resultsRevision &+= 1
    }

    private func beginSearchRequest() -> Int {
        invalidateSearchRequests()
        return searchGeneration
    }

    private func invalidateSearchRequests() {
        activeSearchTask?.cancel()
        activeSearchTask = nil
        coverPrefetchTask?.cancel()
        coverPrefetchTask = nil
        searchGeneration &+= 1
    }

    private func scheduleCoverPrefetch(for items: [SearchResultItem]) {
        let isConservative = PlaybackEnvironment.current.shouldPreferConservativePlayback
        let limit = isConservative ? 4 : 8
        let sources = items.prefix(limit).compactMap { item -> RemoteImageSource? in
            switch item {
            case .video(let video):
                guard let pic = video.pic?.normalizedBiliURL(),
                      let url = URL(string: pic.biliCoverThumbnailURL(width: 480, height: 270))
                else { return nil }
                return RemoteImageSource(url: url, fallbackURL: URL(string: pic))
            case .live(let room):
                guard let url = room.resolvedCoverURL else { return nil }
                return RemoteImageSource(url: url)
            case .bangumi(let media), .movie(let media):
                guard let cover = media.cover?.normalizedBiliURL(),
                      let url = URL(string: cover)
                else { return nil }
                return RemoteImageSource(url: url)
            case .user(let user):
                guard let avatar = user.face?.normalizedBiliURL(),
                      let url = URL(string: avatar.biliAvatarThumbnailURL(size: 120))
                else { return nil }
                return RemoteImageSource(url: url, fallbackURL: URL(string: avatar))
            case .article:
                return nil
            }
        }
        guard !sources.isEmpty else { return }
        coverPrefetchTask?.cancel()
        coverPrefetchTask = Task(priority: .utility) {
            await RemoteImageCache.shared.prefetch(
                sources,
                targetPixelSize: 480,
                maximumConcurrentLoads: isConservative ? 1 : 2
            )
        }
    }
}
