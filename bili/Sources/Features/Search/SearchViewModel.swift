import Combine
import Foundation
import SwiftUI

enum SearchSortOrder: String, CaseIterable, Identifiable, Hashable {
    case comprehensive, mostPlayed, newest, mostSaved
    var id: String { rawValue }
    var title: String {
        switch self {
        case .comprehensive: "综合排序"
        case .mostPlayed: "最多播放"
        case .newest: "最新发布"
        case .mostSaved: "最多收藏"
        }
    }
    var apiValue: String? {
        switch self {
        case .comprehensive: nil
        case .mostPlayed: "click"
        case .newest: "pubdate"
        case .mostSaved: "stow"
        }
    }
}

enum SearchScope: String, CaseIterable, Identifiable, Hashable, Sendable {
    case video, live, bangumi, movie, article, user
    var id: String { rawValue }
    var title: String {
        switch self {
        case .video: "视频"
        case .live: "直播"
        case .bangumi: "番剧"
        case .movie: "影视"
        case .article: "专栏"
        case .user: "UP主"
        }
    }
    var systemImage: String {
        switch self {
        case .video: "play.rectangle"
        case .live: "dot.radiowaves.left.and.right"
        case .bangumi: "play.tv"
        case .movie: "film"
        case .article: "doc.text"
        case .user: "person.crop.circle"
        }
    }
    var supportsOrder: Bool { self == .video }
}

enum SearchResultItem: Identifiable, Hashable, Sendable {
    case video(VideoItem)
    case live(SearchLiveRoomItem)
    case user(SearchUserItem)
    case bangumi(SearchMediaItem)
    case movie(SearchMediaItem)
    case article(SearchArticleItem)
    private var scope: SearchScope {
        switch self {
        case .video: .video
        case .live: .live
        case .user: .user
        case .bangumi: .bangumi
        case .movie: .movie
        case .article: .article
        }
    }
    var id: String {
        switch self {
        case .video(let video): "video-\(video.id)"
        case .live(let room): "live-\(room.roomID)"
        case .user(let user): "user-\(user.id)"
        case .bangumi(let media): "bangumi-\(media.id)"
        case .movie(let media): "movie-\(media.id)"
        case .article(let article): "article-\(article.id)"
        }
    }
    var sectionTitle: String { scope.title }
    var sectionSystemImage: String { scope.systemImage }
}

nonisolated struct SearchSuggestionEntry: Identifiable, Hashable, Sendable {
    enum Source: Hashable, Sendable { case history, remote }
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

@MainActor final class SearchViewModel: ObservableObject {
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
    static let paginationPrefetchWindow = 4
    private let api: any SearchAPIProviding
    private let historyDefaults: UserDefaults
    private let debouncer = TaskDebouncer()
    private var activeSearchTask, coverPrefetchTask, playbackPreloadTask: Task<Void, Never>?
    private var page = 1
    private var lastKeyword = ""
    @Published private(set) var hasMore = false
    private var searchGeneration = 0
    private(set) var loadAdmission = FeedLoadAdmission()
    init(api: any SearchAPIProviding, historyDefaults: UserDefaults = .standard) {
        self.api = api
        self.historyDefaults = historyDefaults
        self.searchHistory = Self.loadSearchHistory(from: historyDefaults)
    }
    var showsDiscovery: Bool { results.isEmpty && lastKeyword.isEmpty }
    var showsSuggestions: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && lastKeyword.isEmpty }
    var showsEmptyResults: Bool { results.isEmpty && !lastKeyword.isEmpty && state == .loaded }
    var searchPrompt: String { "搜索\(selectedScope.title)" }
    var emptyResultsTitle: String { "没有找到\(selectedScope.title)" }
    var displayedSuggestions: [SearchSuggestionEntry] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return [] }
        let lower = term.lowercased()
        let prefix = searchHistory.filter { $0.lowercased().hasPrefix(lower) }
        let contains = searchHistory.filter { !$0.lowercased().hasPrefix(lower) && $0.lowercased().contains(lower) }
        var combined = (prefix + contains).prefix(Self.maxMatchedHistorySuggestions).map {
            SearchSuggestionEntry(value: $0, highlightedMarkup: nil, source: .history)
        }
        var seen = Set(combined.map { $0.value.lowercased() })
        for item in suggestions where seen.insert(item.value.lowercased()).inserted {
            combined.append(SearchSuggestionEntry(value: item.value, highlightedMarkup: item.name, source: .remote))
            if combined.count >= Self.maxDisplayedSuggestions { break }
        }
        return combined
    }
    func loadHotSearch() async {
        guard !hotSearchState.isLoading else { return }
        hotSearchState = .loading
        do {
            let values = try await api.fetchHotSearch()
            if hotSearches != values {
                hotSearches = values
                hotSearchesRevision &+= 1
            }
            hotSearchState = .loaded
        } catch { hotSearchState = Task.isCancelled ? .idle : .failed(error.localizedDescription) }
    }
    func restoreDiscoveryState(loadHotSearches: Bool = true) async {
        guard showsDiscovery, loadHotSearches, hotSearches.isEmpty, hotSearchState != .loaded else { return }
        await loadHotSearch()
    }
    func queryChanged() {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else {
            debouncer.cancel()
            resetSearchState(clearSuggestions: true)
            return
        }
        if term != lastKeyword { resetSearchState(clearSuggestions: false) }
        debouncer.schedule(delay: Self.suggestionDebounceDelay) { [weak self] in await self?.loadSuggestions(term: term)
        }
    }
    func clearQuery() {
        debouncer.cancel()
        query = ""
        resetSearchState(clearSuggestions: true)
    }
    func search(_ keyword: String? = nil) async {
        let term = (keyword ?? query).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return }
        recordSearchHistory(term)
        debouncer.cancel()
        invalidateSearchRequests()
        let token = loadAdmission.supersedeAndAdmit(.initial)
        searchGeneration = token.generation
        query = term
        page = 1
        lastKeyword = term
        hasMore = false
        updateSuggestions([])
        updateResults([])
        state = .loading
        let scope = selectedScope
        let order = selectedOrder
        let task = Task<Void, Never> { [weak self] in
            await self?.performSearch(keyword: term, token: token, scope: scope, order: order)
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
    func searchSuggestion(_ item: SearchSuggestItem) async { await search(item.value) }
    func searchSuggestion(_ entry: SearchSuggestionEntry) async { await search(entry.value) }
    func applySuggestionToQuery(_ text: String) {
        query = text
        queryChanged()
    }
    func searchHistoryItem(_ keyword: String) async { await search(keyword) }
    func removeSearchHistoryItem(_ keyword: String) {
        searchHistory.removeAll { $0 == keyword }
        historyDefaults.set(searchHistory, forKey: Self.searchHistoryStorageKey)
    }
    func clearSearchHistory() {
        searchHistory = []
        historyDefaults.removeObject(forKey: Self.searchHistoryStorageKey)
    }
    func selectScope(_ scope: SearchScope, animation: Animation? = nil) async {
        guard selectedScope != scope else { return }
        if let animation { withAnimation(animation) { selectedScope = scope } } else { selectedScope = scope }
        if !lastKeyword.isEmpty { await search(lastKeyword) }
    }
    func selectOrder(_ order: SearchSortOrder) async {
        guard selectedOrder != order else { return }
        selectedOrder = order
        if selectedScope.supportsOrder, !lastKeyword.isEmpty { await search(lastKeyword) }
    }
    func retryLoadMore() async {
        await loadMoreIfNeeded(current: results.last)
    }
    func loadMoreIfNeeded(current item: SearchResultItem?) async {
        guard let item, !state.isLoading, !lastKeyword.isEmpty, hasMore,
            let index = results.lastIndex(where: { $0.id == item.id }),
            index >= max(0, results.count - Self.paginationPrefetchWindow)
        else { return }
        let keyword = lastKeyword
        let nextPage = page + 1
        let scope = selectedScope
        let order = selectedOrder
        let cursor = "\(keyword)|\(scope.rawValue)|\(order.rawValue)|p\(nextPage)"
        guard let token = loadAdmission.admit(.loadMore(cursor: cursor)) else { return }
        var loadSucceeded = false
        defer { loadAdmission.finish(token, succeeded: loadSucceeded) }
        page = nextPage
        state = .loading
        do {
            let more = try await fetchResults(keyword: keyword, page: nextPage, scope: scope, order: order)
            guard loadAdmission.isCurrent(token) else { return }
            if more.isEmpty { hasMore = false }
            let existing = Set(results.map(\.id))
            let unique = more.filter { !existing.contains($0.id) }
            if !unique.isEmpty {
                results.append(contentsOf: unique)
                resultsRevision &+= 1
            }
            scheduleCoverPrefetch(for: more)
            state = .loaded
            loadSucceeded = true
        } catch {
            guard loadAdmission.isCurrent(token) else { return }
            page = max(1, page - 1)
            state = .failed(error.localizedDescription)
        }
    }
    private func performSearch(keyword: String, token: FeedLoadToken, scope: SearchScope, order: SearchSortOrder) async {
        var searchSucceeded = false
        defer { loadAdmission.finish(token, succeeded: searchSucceeded) }
        do {
            let fetched = try await fetchResults(keyword: keyword, page: 1, scope: scope, order: order)
            try Task.checkCancellation()
            guard loadAdmission.isCurrent(token) else { return }
            updateResults(fetched)
            scheduleCoverPrefetch(for: fetched)
            scheduleTopVideoPlaybackPreload(for: fetched)
            hasMore = !fetched.isEmpty
            state = .loaded
            searchSucceeded = true
        } catch is CancellationError { if loadAdmission.isCurrent(token) { state = .idle } } catch {
            if loadAdmission.isCurrent(token) { state = .failed(error.localizedDescription) }
        }
    }
    private func fetchResults(keyword: String, page: Int, scope: SearchScope, order: SearchSortOrder) async throws
        -> [SearchResultItem]
    {
        switch scope {
        case .video:
            try await api.searchVideos(keyword: keyword, page: page, order: order.apiValue).map(SearchResultItem.video)
        case .live: try await api.searchLiveRooms(keyword: keyword, page: page).map(SearchResultItem.live)
        case .bangumi: try await api.searchBangumi(keyword: keyword, page: page).map(SearchResultItem.bangumi)
        case .movie: try await api.searchMovies(keyword: keyword, page: page).map(SearchResultItem.movie)
        case .article: try await api.searchArticles(keyword: keyword, page: page).map(SearchResultItem.article)
        case .user: try await api.searchUsers(keyword: keyword, page: page).map(SearchResultItem.user)
        }
    }
    private func loadSuggestions(term: String) async {
        let fetched = try? await api.fetchSearchSuggest(term: term)
        guard query.trimmingCharacters(in: .whitespacesAndNewlines) == term else { return }
        updateSuggestions(fetched ?? [])
    }
    private func recordSearchHistory(_ keyword: String) {
        let next = Array(([keyword] + searchHistory.filter { $0 != keyword }).prefix(Self.maxSearchHistoryCount))
        searchHistory = next
        historyDefaults.set(next, forKey: Self.searchHistoryStorageKey)
    }
    private static func loadSearchHistory(from defaults: UserDefaults) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for item in defaults.stringArray(forKey: searchHistoryStorageKey) ?? [] {
            let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { continue }
            result.append(trimmed)
            if result.count >= maxSearchHistoryCount { break }
        }
        return result
    }
    private func resetSearchState(clearSuggestions: Bool) {
        invalidateSearchRequests()
        if clearSuggestions { updateSuggestions([]) }
        updateResults([])
        lastKeyword = ""
        hasMore = false
        state = .idle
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
    private func invalidateSearchRequests() {
        activeSearchTask?.cancel()
        activeSearchTask = nil
        coverPrefetchTask?.cancel()
        coverPrefetchTask = nil
        playbackPreloadTask?.cancel()
        playbackPreloadTask = nil
        searchGeneration = loadAdmission.supersede()
    }
    private func scheduleCoverPrefetch(for items: [SearchResultItem]) {
        let isConservative = PlaybackEnvironment.current.shouldPreferConservativePlayback
        let sources = items.prefix(isConservative ? 4 : 14).compactMap { item -> RemoteImageSource? in
            switch item {
            case .video(let video):
                guard let pic = video.pic?.normalizedBiliURL(),
                    let url = URL(string: pic.biliCoverThumbnailURL(width: 480, height: 270))
                else { return nil }
                return RemoteImageSource(url: url, fallbackURL: URL(string: pic))
            case .live(let room): return room.resolvedCoverURL.map { RemoteImageSource(url: $0) }
            case .bangumi(let media), .movie(let media):
                return media.cover.flatMap { URL(string: $0.normalizedBiliURL()) }.map { RemoteImageSource(url: $0) }
            case .user(let user):
                guard let avatar = user.face?.normalizedBiliURL(),
                    let url = URL(string: avatar.biliAvatarThumbnailURL(size: 120))
                else { return nil }
                return RemoteImageSource(url: url, fallbackURL: URL(string: avatar))
            case .article: return nil
            }
        }
        guard !sources.isEmpty else { return }
        coverPrefetchTask?.cancel()
        coverPrefetchTask = Task(priority: .utility) {
            await RemoteImageCache.shared.prefetch(
                sources, targetPixelSize: 480, maximumConcurrentLoads: isConservative ? 2 : 5)
        }
    }
    private func scheduleTopVideoPlaybackPreload(for items: [SearchResultItem]) {
        playbackPreloadTask?.cancel()
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil,
            !PlaybackEnvironment.current.shouldPreferConservativePlayback
        else {
            playbackPreloadTask = nil
            return
        }
        let candidates = Array(
            items.compactMap { item -> VideoItem? in
                guard case .video(let video) = item, !video.bvid.isEmpty, !video.bvid.hasPrefix("av"), video.cid != nil
                else { return nil }
                return video
            }.prefix(2))
        guard !candidates.isEmpty else {
            playbackPreloadTask = nil
            return
        }
        guard let client = self.api as? BiliAPIClient else {
            playbackPreloadTask = nil
            return
        }
        let preferredQuality = client.libraryStore.effectivePreferredVideoQuality
        let cdnPreference = client.libraryStore.effectivePlaybackCDNPreference
        let generation = searchGeneration
        playbackPreloadTask = Task(priority: .utility) { [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled, let self, self.searchGeneration == generation,
                !PlaybackEnvironment.current.shouldPreferConservativePlayback
            else { return }
            await VideoPreloadCenter.shared.updatePlaybackPreferences(
                preferredQuality: preferredQuality, cdnPreference: cdnPreference)
            for (index, video) in candidates.enumerated() {
                guard !Task.isCancelled, self.searchGeneration == generation,
                    !PlaybackEnvironment.current.shouldPreferConservativePlayback
                else { return }
                await VideoPreloadCenter.shared.preloadPlayInfo(
                    video, api: client, preferredQuality: preferredQuality, cdnPreference: cdnPreference,
                    priority: .utility, warmsMedia: index == 0, mediaWarmupMode: .routePlanOnly,
                    mediaWarmupDelay: index == 0 ? 0.1 : 0, preloadSource: "search")
                if index < candidates.count - 1 { try? await Task.sleep(nanoseconds: 220_000_000) }
            }
        }
    }
}

@MainActor final class SearchViewModelHolder: ObservableObject {
    @Published var viewModel: SearchViewModel?
    private var cancellable: AnyCancellable?
    private var lastSnapshot: SearchRenderSnapshot?
    func configure(api: BiliAPIClient) {
        guard viewModel == nil else { return }
        let viewModel = SearchViewModel(api: api)
        self.viewModel = viewModel
        lastSnapshot = SearchRenderSnapshot(viewModel)
        cancellable = viewModel.objectWillChange.sink { [weak self] _ in
            Task { @MainActor [weak self, weak viewModel] in
                guard let self, let viewModel else { return }
                let snapshot = SearchRenderSnapshot(viewModel)
                guard snapshot != self.lastSnapshot else { return }
                self.lastSnapshot = snapshot
                self.objectWillChange.send()
            }
        }
    }
}

@MainActor final class SearchBottomAccessoryStore: ObservableObject {
    @Published private(set) var viewModel: SearchViewModel?
    @Published var isSearchFocused = false
    var usesKeyboardControls: Bool { isSearchFocused }
    func attach(_ viewModel: SearchViewModel) { if self.viewModel !== viewModel { self.viewModel = viewModel } }
}

private struct SearchRenderSnapshot: Equatable {
    let query: String
    let showsDiscovery: Bool
    let selectedScope: SearchScope
    let selectedOrder: SearchSortOrder
    let state, hotSearchState: LoadingState
    let hotSearchCount, hotSearchRevision, suggestionCount, suggestionRevision, resultCount, resultRevision: Int
    let firstResultID, lastResultID: String?
    let searchHistory: [String]
    init(_ vm: SearchViewModel) {
        query = vm.query
        showsDiscovery = vm.showsDiscovery
        selectedScope = vm.selectedScope
        selectedOrder = vm.selectedOrder
        state = vm.state
        hotSearchState = vm.hotSearchState
        hotSearchCount = vm.hotSearches.count
        hotSearchRevision = vm.hotSearchesRevision
        suggestionCount = vm.suggestions.count
        suggestionRevision = vm.suggestionsRevision
        resultCount = vm.results.count
        resultRevision = vm.resultsRevision
        firstResultID = vm.results.first?.id
        lastResultID = vm.results.last?.id
        searchHistory = vm.searchHistory
    }
}

enum SearchSuggestionHighlightFormatter {
    struct Segment: Equatable, Sendable {
        let text: String
        let isHighlighted: Bool
    }
    static func segments(value: String, markup: String?, query: String) -> [Segment] {
        if let markup, !markup.isEmpty {
            let parsed = parseEmMarkup(markup)
            if parsed.contains(where: \.isHighlighted) { return parsed }
        }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
            let range = value.range(of: trimmed, options: [.caseInsensitive, .diacriticInsensitive])
        else { return [Segment(text: value, isHighlighted: false)] }
        var out: [Segment] = []
        if range.lowerBound > value.startIndex {
            out.append(Segment(text: String(value[..<range.lowerBound]), isHighlighted: false))
        }
        out.append(Segment(text: String(value[range]), isHighlighted: true))
        if range.upperBound < value.endIndex {
            out.append(Segment(text: String(value[range.upperBound...]), isHighlighted: false))
        }
        return out
    }
    static func attributedText(value: String, markup: String?, query: String) -> AttributedString {
        var result = AttributedString()
        for segment in segments(value: value, markup: markup, query: query) {
            var part = AttributedString(segment.text)
            part.foregroundColor = segment.isHighlighted ? .accentColor : .primary
            part.font = segment.isHighlighted ? .body.weight(.semibold) : .body
            result.append(part)
        }
        return result
    }
    private static func parseEmMarkup(_ markup: String) -> [Segment] {
        var segments: [Segment] = []
        var cursor = markup.startIndex
        while cursor < markup.endIndex {
            guard let openStart = markup.range(of: "<em", options: .caseInsensitive, range: cursor..<markup.endIndex),
                let openEnd = markup[openStart.upperBound...].firstIndex(of: ">")
            else {
                let tail = decodeEntities(String(markup[cursor..<markup.endIndex]))
                if !tail.isEmpty { segments.append(Segment(text: tail, isHighlighted: false)) }
                break
            }
            if openStart.lowerBound > cursor {
                let plain = decodeEntities(String(markup[cursor..<openStart.lowerBound]))
                if !plain.isEmpty { segments.append(Segment(text: plain, isHighlighted: false)) }
            }
            let contentStart = markup.index(after: openEnd)
            if let closeRange = markup.range(
                of: "</em>", options: .caseInsensitive, range: contentStart..<markup.endIndex)
            {
                let highlighted = decodeEntities(String(markup[contentStart..<closeRange.lowerBound]))
                if !highlighted.isEmpty { segments.append(Segment(text: highlighted, isHighlighted: true)) }
                cursor = closeRange.upperBound
            } else {
                let rest = decodeEntities(String(markup[contentStart..<markup.endIndex]))
                if !rest.isEmpty { segments.append(Segment(text: rest, isHighlighted: false)) }
                break
            }
        }
        return segments
    }
    private static func decodeEntities(_ text: String) -> String {
        text.replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
    }
}
