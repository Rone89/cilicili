import Foundation
import XCTest
@testable import bili

@MainActor
final class SearchViewModelProgressiveLoadingTests: XCTestCase {
    func testDefaultSearchRequestsOnlyVideoAndPaginates() async {
        let api = SearchAPIStub()
        let model = SearchViewModel(api: api)
        XCTAssertEqual(model.selectedScope, .video)
        await model.search("默认视频")
        XCTAssertEqual(model.results.map(\.id), ["video-BV-progressive"])
        await model.loadMoreIfNeeded(current: model.results.last)
        XCTAssertEqual(model.results.map(\.id), ["video-BV-progressive", "video-BV-page-2"])
        let calls = await api.requestedScopes
        XCTAssertEqual(calls, [.video, .video])
    }

    func testPaginationPrefetchesWithinTailWindowBeforeLastItem() async {
        let api = SearchAPIStub(videoPageSize: 10)
        let model = SearchViewModel(api: api)
        await model.search("分页预加载")
        XCTAssertEqual(model.results.count, 10)

        // Item far from tail (index 2 of 10) should NOT prefetch page 2.
        await model.loadMoreIfNeeded(current: model.results[2])
        XCTAssertEqual(model.results.count, 10)

        // Item within tail prefetch window (index 7 of 10, 3 items from end) SHOULD prefetch page 2.
        await model.loadMoreIfNeeded(current: model.results[7])
        XCTAssertEqual(model.results.count, 20)
    }

    func testHotSearchReturnsFromUserScopeToVideoOnly() async {
        let api = SearchAPIStub()
        let model = SearchViewModel(api: api)
        await model.selectScope(.user)
        await model.searchHotSearch(HotSearchItem(keyword: "热搜视频", showName: nil, icon: nil))
        XCTAssertEqual(model.selectedScope, .video)
        XCTAssertEqual(model.query, "热搜视频")
        let calls = await api.requestedScopes
        XCTAssertEqual(calls, [.video])
        XCTAssertEqual(model.results.map(\.sectionTitle), ["视频"])
    }

    func testStartingNewSearchCancelsOldNetworkWorkAndRejectsOldResults() async {
        let api = SearchAPIStub()
        let model = SearchViewModel(api: api)

        let oldSearch = Task { await model.search("旧关键词") }
        let didStartOldSearch = await eventually { await api.oldSearchStarted }
        XCTAssertTrue(didStartOldSearch)

        await model.search("新关键词")
        await oldSearch.value

        let didCancelOldSearch = await eventually { await api.oldSearchCancelled }
        XCTAssertTrue(didCancelOldSearch)
        XCTAssertEqual(
            model.results.compactMap { result -> String? in
                if case .video(let video) = result { return video.bvid }
                return nil
            },
            ["BV-new"]
        )
    }

    func testSwitchingScopeCancelsPendingVideoSearchAndShowsOnlyUsers() async throws {
        let user = try JSONDecoder.bili.decode(
            SearchUserItem.self,
            from: Data(#"{"mid":100,"uname":"目标用户"}"#.utf8)
        )
        let api = SearchAPIStub(user: user)
        let model = SearchViewModel(api: api)
        let oldSearch = Task { await model.search("旧关键词") }
        let started = await eventually { await api.oldSearchStarted }
        XCTAssertTrue(started)

        await model.selectScope(.user)
        await oldSearch.value
        XCTAssertEqual(model.selectedScope, .user)
        XCTAssertEqual(model.query, "旧关键词")
        XCTAssertEqual(model.results.map(\.id), ["user-100"])
        let cancelled = await eventually { await api.oldSearchCancelled }
        XCTAssertTrue(cancelled)

        await model.search("新关键词")
        await model.selectScope(.video)
        XCTAssertEqual(model.results.map(\.id), ["video-BV-new"])
    }

    func testDisplayedSuggestionsPrioritizesHistoryDeduplicatesAndCapsAtEight() async {
        let suiteName = "SearchSuggestionsTest-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let api = SearchAPIStub(suggestItems: [
            SearchSuggestItem(value: "swift 教程", name: #"<em class="suggest_high_light">swift</em> 教程"#),
            SearchSuggestItem(value: "swiftui 实战", name: #"<em class="suggest_high_light">swift</em>ui 实战"#),
            SearchSuggestItem(value: "swift 6 并发"),
            SearchSuggestItem(value: "swift 动画"),
            SearchSuggestItem(value: "swiftdata"),
            SearchSuggestItem(value: "swift macros"),
            SearchSuggestItem(value: "swift testing"),
            SearchSuggestItem(value: "swift package"),
        ])
        let model = SearchViewModel(api: api, historyDefaults: defaults)
        await model.search("swift 教程")
        await model.search("swift 性能")
        await model.search("swift 内存")
        model.clearQuery()

        model.query = "swift"
        model.queryChanged()
        XCTAssertTrue(model.showsSuggestions)

        let loaded = await eventually { !model.suggestions.isEmpty }
        XCTAssertTrue(loaded)

        let displayed = model.displayedSuggestions
        XCTAssertEqual(displayed.count, 8)
        XCTAssertEqual(displayed.prefix(2).map(\.source), [.history, .history])
        XCTAssertEqual(displayed.prefix(2).map(\.value), ["swift 内存", "swift 性能"])
        XCTAssertFalse(displayed.dropFirst(2).contains { $0.value == "swift 教程" && $0.source == .history })
        XCTAssertEqual(displayed[2].value, "swift 教程")
        XCTAssertEqual(displayed[2].source, .remote)
    }

    func testApplySuggestionToQueryFillsWithoutSubmittingAndFetchesNextSuggestions() async {
        let api = SearchAPIStub(suggestItems: [
            SearchSuggestItem(value: "swiftui 动画", name: #"<em class="suggest_high_light">swiftui</em> 动画"#)
        ])
        let model = SearchViewModel(api: api)

        model.applySuggestionToQuery("swiftui")
        XCTAssertEqual(model.query, "swiftui")
        XCTAssertTrue(model.showsSuggestions)
        XCTAssertTrue(model.results.isEmpty)

        let loaded = await eventually {
            model.displayedSuggestions.contains { $0.value == "swiftui 动画" }
        }
        XCTAssertTrue(loaded)
    }

    func testHighlightFormatterParsesEmMarkupAndFallsBackToQuerySubstring() {
        let markupSegments = SearchSuggestionHighlightFormatter.segments(
            value: "swift从入门到精通",
            markup: #"<em class="suggest_high_light">swift</em>从入门到精通"#,
            query: "sw"
        )
        XCTAssertEqual(
            markupSegments,
            [
                .init(text: "swift", isHighlighted: true),
                .init(text: "从入门到精通", isHighlighted: false),
            ]
        )

        let fallbackSegments = SearchSuggestionHighlightFormatter.segments(
            value: "学习 SwiftUI 教程",
            markup: nil,
            query: "swiftui"
        )
        XCTAssertEqual(
            fallbackSegments,
            [
                .init(text: "学习 ", isHighlighted: false),
                .init(text: "SwiftUI", isHighlighted: true),
                .init(text: " 教程", isHighlighted: false),
            ]
        )
    }

    private func eventually(
        timeout: Duration = .seconds(2),
        condition: @escaping @MainActor () async -> Bool
    ) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while clock.now < deadline {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return await condition()
    }
}

private actor SearchAPIStub: SearchAPIProviding {
    private let user: SearchUserItem?
    private let videoPageSize: Int
    private let suggestItems: [SearchSuggestItem]
    private(set) var oldSearchStarted = false
    private(set) var oldSearchCancelled = false

    private(set) var requestedScopes: [SearchScope] = []

    init(user: SearchUserItem? = nil, videoPageSize: Int = 1, suggestItems: [SearchSuggestItem] = []) {
        self.user = user
        self.videoPageSize = max(1, videoPageSize)
        self.suggestItems = suggestItems
    }

    func fetchHotSearch() async throws -> [HotSearchItem] { [] }

    func fetchSearchSuggest(term: String) async throws -> [SearchSuggestItem] { suggestItems }

    func searchLiveRooms(keyword: String, page: Int) async throws -> [SearchLiveRoomItem] { [] }

    func searchVideos(keyword: String, page: Int, order: String?) async throws -> [VideoItem] {
        requestedScopes.append(.video)
        if keyword == "旧关键词" {
            oldSearchStarted = true
            do {
                try await Task.sleep(for: .seconds(30))
            } catch is CancellationError {
                oldSearchCancelled = true
                throw CancellationError()
            }
        }
        if videoPageSize > 1 {
            return (0..<videoPageSize).map { index in
                VideoItem(
                    bvid: "BV-p\(page)-\(index)",
                    aid: page * 100 + index,
                    title: "\(keyword)-\(page)-\(index)",
                    pic: nil,
                    desc: nil,
                    duration: 60,
                    pubdate: nil,
                    owner: nil,
                    stat: nil,
                    cid: 1,
                    pages: nil,
                    dimension: nil
                )
            }
        }
        let bvid = page > 1 ? "BV-page-\(page)" : (keyword == "新关键词" ? "BV-new" : "BV-progressive")
        return [
            VideoItem(
                bvid: bvid,
                aid: 1,
                title: keyword,
                pic: nil,
                desc: nil,
                duration: 60,
                pubdate: nil,
                owner: nil,
                stat: nil,
                cid: 1,
                pages: nil,
                dimension: nil
            )
        ]
    }

    func searchUsers(keyword: String, page: Int) async throws -> [SearchUserItem] {
        requestedScopes.append(.user)
        return user.map { [$0] } ?? []
    }

    func searchBangumi(keyword: String, page: Int) async throws -> [SearchMediaItem] {
        requestedScopes.append(.bangumi)
        return []
    }

    func searchMovies(keyword: String, page: Int) async throws -> [SearchMediaItem] {
        requestedScopes.append(.movie)
        return []
    }

    func searchArticles(keyword: String, page: Int) async throws -> [SearchArticleItem] {
        requestedScopes.append(.article)
        return []
    }
}
