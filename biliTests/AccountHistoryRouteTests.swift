import XCTest
import os

@testable import bili

final class AccountHistoryRouteTests: XCTestCase {
    func testPGCHistoryEntryKeepsEpisodeIdentityForUnifiedPlaybackPage() throws {
        let payload = try decodePayload(
            """
            {
              "list": [{
                "title": "测试番剧",
                "long_title": "第一集",
                "cover": "https://example.com/cover.jpg",
                "uri": "https://www.bilibili.com/bangumi/play/ep987654",
                "duration": 1440,
                "progress": 120,
                "view_at": 1720000000,
                "history": {
                  "business": "pgc",
                  "bvid": "BV1PGCTest01",
                  "oid": 123456,
                  "cid": 654321,
                  "epid": 987654
                }
              }]
            }
            """)
        let entry = try XCTUnwrap(payload.accountVideoEntries.first)
        XCTAssertEqual(entry.pgcEpisodeID, 987654)
        XCTAssertTrue(entry.videoItem.isPGCEpisode)
        XCTAssertEqual(entry.videoItem.pgcEpisodeID, 987654)
        XCTAssertEqual(entry.videoItem.historyCID, 654321)
        XCTAssertEqual(entry.videoItem.historyResumeTime, 120)
    }
    func testRegularHistoryEntryRemainsRegularVideo() throws {
        let payload = try decodePayload(
            """
            {
              "list": [{
                "title": "普通视频",
                "bvid": "BV1VideoTest1",
                "duration": 300,
                "progress": 30,
                "view_at": 1720000000,
                "history": {
                  "business": "archive",
                  "bvid": "BV1VideoTest1",
                  "oid": 123,
                  "cid": 456
                }
              }]
            }
            """)
        let entry = try XCTUnwrap(payload.accountVideoEntries.first)
        XCTAssertNil(entry.pgcSeasonID)
        XCTAssertNil(entry.pgcEpisodeID)
        XCTAssertFalse(entry.videoItem.isPGCEpisode)
    }
    func testPGCHistoryIgnoresZeroEpisodeIDAndUsesRouteEpisode() throws {
        let payload = try decodePayload(
            """
            {
              "list": [{
                "title": "测试番剧",
                "bvid": "BV1PGCTest02",
                "uri": "bilibili://pgc/season/ep/246810",
                "duration": 1200,
                "history": {
                  "business": "pgc",
                  "bvid": "BV1PGCTest02",
                  "cid": 13579,
                  "epid": 0
                }
              }]
            }
            """)
        let entry = try XCTUnwrap(payload.accountVideoEntries.first)
        XCTAssertEqual(entry.pgcEpisodeID, 246810)
        XCTAssertTrue(entry.videoItem.isPGCEpisode)
    }
    func testPGCHistoryUsesOIDAsEpisodeIDWhenTheAPIOmitsEPIDAndBVID() throws {
        let payload = try decodePayload(
            """
            {
              "list": [{
                "title": "测试番剧",
                "uri": "https://www.bilibili.com/bangumi/play/ss13579",
                "duration": 1200,
                "progress": 180,
                "history": {
                  "business": "pgc",
                  "oid": 246810,
                  "cid": 135790,
                  "epid": 0
                }
              }]
            }
            """)
        let entry = try XCTUnwrap(payload.accountVideoEntries.first)
        XCTAssertEqual(entry.pgcSeasonID, 13579)
        XCTAssertEqual(entry.pgcEpisodeID, 246810)
        XCTAssertEqual(entry.videoItem.bvid, "ep246810")
        XCTAssertTrue(entry.videoItem.isPGCEpisode)
        XCTAssertNil(entry.videoItem.aid)
    }
    func testVideoDetailRedirectURLRecoversPGCEpisodeIdentity() throws {
        let json = """
        {
          "bvid": "BV1PGCMuShenJi62",
          "aid": 1157500000,
          "cid": 3488000000,
          "title": "【独家】牧神记 第62集 都天王",
          "redirect_url": "https://www.bilibili.com/bangumi/play/ep1234567?from=search",
          "season_id": 48729
        }
        """
        let item = try JSONDecoder.bili.decode(VideoItem.self, from: Data(json.utf8))
        XCTAssertTrue(item.isPGCEpisode)
        XCTAssertEqual(item.pgcEpisodeID, 1234567)
        XCTAssertEqual(item.pgcSeasonID, 48729)
    }
    func testUGCCollectionTopLevelSeasonIDDoesNotFalseTriggerPGC() throws {
        let json = """
        {
          "bvid": "BV1ep1234567",
          "aid": 9001,
          "cid": 9002,
          "title": "普通合集视频",
          "season_id": 900,
          "ugc_season": {
            "id": 900,
            "title": "测试合集",
            "sections": []
          }
        }
        """
        let item = try JSONDecoder.bili.decode(VideoItem.self, from: Data(json.utf8))
        XCTAssertFalse(item.isPGCEpisode)
        XCTAssertNil(item.pgcEpisodeID)
        XCTAssertNil(item.pgcSeasonID)
        XCTAssertEqual(item.ugcSeason?.id, 900)
    }
    func testMergingFullDetailUpgradesArchiveHistoryVideoItemToPGCEpisode() throws {
        let historySeed = VideoItem(
            bvid: "BV1PGCMuShenJi62", aid: 1157500000, title: "【独家】牧神记 第62集 都天王",
            pic: nil, desc: nil, duration: 1248, pubdate: nil, owner: nil, stat: nil,
            cid: 3488000000, pages: nil, dimension: nil, historyResumeTime: 320, historyCID: 3488000000)
        XCTAssertFalse(historySeed.isPGCEpisode)
        let fullDetailJSON = """
        {
          "bvid": "BV1PGCMuShenJi62",
          "aid": 1157500000,
          "cid": 3488000000,
          "title": "【独家】牧神记 第62集 都天王",
          "redirect_url": "https://www.bilibili.com/bangumi/play/ep1234567",
          "season_id": 48729
        }
        """
        let fullDetail = try JSONDecoder.bili.decode(VideoItem.self, from: Data(fullDetailJSON.utf8))
        let merged = historySeed.mergingFilledValues(from: fullDetail)
        XCTAssertTrue(merged.isPGCEpisode)
        XCTAssertEqual(merged.pgcEpisodeID, 1234567)
        XCTAssertEqual(merged.pgcSeasonID, 48729)
        XCTAssertEqual(merged.historyResumeTime, 320)
        XCTAssertEqual(merged.historyCID, 3488000000)
    }
    func testArchiveHistoryWithPGCBadgeOrOfficialUploaderPrefersPGCPlaceholder() throws {
        let badgePayload = try decodePayload(
            """
            {
              "list": [{
                "title": "【独家】牧神记 第62集 都天王",
                "bvid": "BV1PGCMuShenJi62",
                "badge": "国创",
                "duration": 1248,
                "history": { "business": "archive", "bvid": "BV1PGCMuShenJi62", "oid": 11575, "cid": 3488 }
              }]
            }
            """)
        let badgeEntry = try XCTUnwrap(badgePayload.accountVideoEntries.first)
        XCTAssertTrue(badgeEntry.prefersPGCPlaceholder)
        XCTAssertFalse(badgeEntry.videoItem.isPGCEpisode)
        XCTAssertTrue(badgeEntry.videoItem.usesPGCPlaceholderPresentation)

        let ownerPayload = try decodePayload(
            """
            {
              "list": [{
                "title": "某番剧",
                "bvid": "BV1PGCOwnerOnly",
                "author_name": "哔哩哔哩番剧",
                "duration": 1440,
                "history": { "business": "archive", "bvid": "BV1PGCOwnerOnly", "oid": 999, "cid": 888 }
              }]
            }
            """)
        let ownerEntry = try XCTUnwrap(ownerPayload.accountVideoEntries.first)
        XCTAssertTrue(ownerEntry.prefersPGCPlaceholder)
        XCTAssertTrue(ownerEntry.videoItem.usesPGCPlaceholderPresentation)

        let regularDetail = VideoItem(
            bvid: "BV1PGCOwnerOnly", aid: 999, title: "普通投稿", pic: nil, desc: "简介",
            duration: 1440, pubdate: nil, owner: nil, stat: nil, cid: 888, pages: nil, dimension: nil)
        let merged = ownerEntry.videoItem.mergingFilledValues(from: regularDetail)
        XCTAssertFalse(merged.prefersPGCPlaceholder)
        XCTAssertFalse(merged.usesPGCPlaceholderPresentation)
    }
    @MainActor func testLibraryStoreEnrichesArchiveSeedVideoWithCachedPGCIdentity() {
        let suiteName = "AccountHistoryRouteTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = LibraryStore(userDefaults: defaults)
        store.recordPGCIdentity(bvid: "BV1PGCTest99", seasonID: 48729, episodeID: 1234567)

        let archiveSeed = VideoItem(
            bvid: "BV1PGCTest99", aid: 11575, title: "牧神记", pic: nil, desc: nil,
            duration: 1248, pubdate: nil, owner: nil, stat: nil, cid: 3488, pages: nil, dimension: nil)
        XCTAssertFalse(archiveSeed.isPGCEpisode)

        let enriched = store.enrichedVideoWithLocalPGCIdentity(archiveSeed)
        XCTAssertTrue(enriched.isPGCEpisode)
        XCTAssertEqual(enriched.pgcSeasonID, 48729)
        XCTAssertEqual(enriched.pgcEpisodeID, 1234567)
        XCTAssertTrue(enriched.usesPGCPlaceholderPresentation)
    }
    func testHistoryFilterGroupsByDateAndBuildsDeleteKID() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let now = Date(timeIntervalSince1970: 1_797_600_000)  // 2026-12-18 21:20:00 +08:00
        let todayTime = Int(now.addingTimeInterval(-3_600).timeIntervalSince1970)
        let yesterdayTime = Int(calendar.date(byAdding: .day, value: -1, to: now)!.timeIntervalSince1970)
        let earlierTime = Int(calendar.date(byAdding: .day, value: -4, to: now)!.timeIntervalSince1970)

        let payload = try decodePayload(
            """
            {
              "list": [
                {
                  "title": "今天看的普通视频",
                  "bvid": "BV1TodayVid",
                  "view_at": \(todayTime),
                  "history": { "business": "archive", "bvid": "BV1TodayVid", "oid": 1001, "cid": 2001 }
                },
                {
                  "title": "昨天看的番剧",
                  "bvid": "BV1YesterdayPGC",
                  "badge": "国创",
                  "uri": "https://www.bilibili.com/bangumi/play/ep9876",
                  "view_at": \(yesterdayTime),
                  "history": { "business": "pgc", "oid": 48729, "epid": 9876, "cid": 3001 }
                },
                {
                  "title": "更早看的视频",
                  "bvid": "BV1EarlierVid",
                  "view_at": \(earlierTime),
                  "history": { "business": "archive", "bvid": "BV1EarlierVid", "oid": 1003, "cid": 4001 }
                }
              ]
            }
            """)
        let entries = payload.accountVideoEntries
        XCTAssertEqual(entries.count, 3)
        XCTAssertEqual(entries[0].historyDeleteKID, "archive_1001")
        XCTAssertFalse(entries[0].isPGCHistoryEntry)
        XCTAssertEqual(entries[1].historyDeleteKID, "pgc_48729")
        XCTAssertTrue(entries[1].isPGCHistoryEntry)
        XCTAssertEqual(entries[1].historyBadge, "国创")
        XCTAssertEqual(entries[2].historyDeleteKID, "archive_1003")

        let videos = AccountHistoryPresentationPolicy.filterAndSearch(entries: entries, filter: .video, query: "")
        XCTAssertEqual(videos.map(\.bvid), ["BV1TodayVid", "BV1EarlierVid"])
        let pgc = AccountHistoryPresentationPolicy.filterAndSearch(entries: entries, filter: .pgc, query: "")
        XCTAssertEqual(pgc.map(\.bvid), ["BV1YesterdayPGC"])

        let groups = AccountHistoryPresentationPolicy.groupedSections(from: entries, now: now, calendar: calendar)
        XCTAssertEqual(groups.map(\.bucket), [.today, .yesterday, .earlier])
        XCTAssertEqual(groups[0].items.map(\.bvid), ["BV1TodayVid"])
        XCTAssertEqual(groups[1].items.map(\.bvid), ["BV1YesterdayPGC"])
        XCTAssertEqual(groups[2].items.map(\.bvid), ["BV1EarlierVid"])

        XCTAssertEqual(
            AccountHistoryPresentationPolicy.rowTimestampText(
                title: "最近观看", savedAt: entries[0].savedAt, bucket: .today,
                timeString: "20:20", fullDateTimeString: "2026/12/18 20:20"),
            "最近观看 20:20")
        XCTAssertEqual(
            AccountHistoryPresentationPolicy.rowTimestampText(
                title: "最近观看", savedAt: entries[2].savedAt, bucket: .earlier,
                timeString: "21:20", fullDateTimeString: "2026/12/14 21:20"),
            "最近观看 2026/12/14 21:20")
    }

    func testHistoryPaginationPolicyPrefetchWindowAndFilterPause() {
        let ids = (1...30).map { "BV\($0)" }
        let triggers = AccountHistoryPaginationPolicy.prefetchTriggerIDs(for: ids, threshold: 6)
        XCTAssertEqual(triggers, Set(["BV25", "BV26", "BV27", "BV28", "BV29", "BV30"]))
        XCTAssertTrue(
            AccountHistoryPaginationPolicy.shouldTriggerPrefetch(
                currentID: "BV25", prefetchTriggerIDs: triggers, isFilteringOrSearching: false,
                isAutoLoadPausedForFilter: false, hasMore: true, isLoading: false))
        XCTAssertFalse(
            AccountHistoryPaginationPolicy.shouldTriggerPrefetch(
                currentID: "BV24", prefetchTriggerIDs: triggers, isFilteringOrSearching: false,
                isAutoLoadPausedForFilter: false, hasMore: true, isLoading: false))
        XCTAssertFalse(
            AccountHistoryPaginationPolicy.shouldTriggerPrefetch(
                currentID: "BV30", prefetchTriggerIDs: triggers, isFilteringOrSearching: true,
                isAutoLoadPausedForFilter: true, hasMore: true, isLoading: false))
        XCTAssertTrue(
            AccountHistoryPaginationPolicy.shouldPauseAutoLoadAfterAppend(
                isFilteringOrSearching: true, matchedNewItemCount: 0))
        XCTAssertFalse(
            AccountHistoryPaginationPolicy.shouldPauseAutoLoadAfterAppend(
                isFilteringOrSearching: true, matchedNewItemCount: 1))
        XCTAssertFalse(
            AccountHistoryPaginationPolicy.shouldPauseAutoLoadAfterAppend(
                isFilteringOrSearching: false, matchedNewItemCount: 0))
    }

    func testHistoryDayAnchorAndPreparedSnapshotGrouping() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let now = Date(timeIntervalSince1970: 1_797_600_000)  // 2026-12-18 21:20:00 +08:00
        let anchor = AccountHistoryDayAnchor.make(now: now, calendar: calendar)
        let startOfToday = calendar.startOfDay(for: now)
        let yesterdayEnd = startOfToday.addingTimeInterval(-1)
        let earlierEnd = anchor.startOfYesterday.addingTimeInterval(-1)
        XCTAssertEqual(anchor.bucket(for: startOfToday), .today)
        XCTAssertEqual(anchor.bucket(for: yesterdayEnd), .yesterday)
        XCTAssertEqual(anchor.bucket(for: earlierEnd), .earlier)

        let payload = try decodePayload(
            """
            {
              "list": [
                {
                  "title": "今天视频",
                  "bvid": "BV1Today",
                  "view_at": \(Int(now.addingTimeInterval(-60).timeIntervalSince1970)),
                  "history": { "business": "archive", "bvid": "BV1Today", "oid": 1, "cid": 1 }
                },
                {
                  "title": "昨天番剧",
                  "bvid": "BV1PGCYest",
                  "badge": "国创",
                  "uri": "https://www.bilibili.com/bangumi/play/ep101",
                  "view_at": \(Int(yesterdayEnd.timeIntervalSince1970)),
                  "history": { "business": "pgc", "oid": 500, "epid": 101, "cid": 2 }
                }
              ]
            }
            """)
        let prepared = payload.accountVideoEntries.map {
            AccountHistoryPresentationPolicy.makePreparedRow(
                for: $0, anchor: anchor, timestampTitle: "最近观看",
                timeString: { _ in "21:19" }, fullDateTimeString: { _ in "2026/12/17 23:59" })
        }
        let allSnapshot = AccountHistoryPresentationPolicy.makeSnapshot(
            preparedRows: prepared, filter: .all, query: "")
        XCTAssertEqual(allSnapshot.visibleCount, 2)
        XCTAssertEqual(allSnapshot.sections.map(\.bucket), [.today, .yesterday])
        XCTAssertEqual(allSnapshot.sections[0].rows[0].formattedTimestamp, "最近观看 21:19")
        XCTAssertFalse(allSnapshot.isFilteringOrSearching)

        let pgcSnapshot = AccountHistoryPresentationPolicy.makeSnapshot(
            preparedRows: prepared, filter: .pgc, query: "")
        XCTAssertEqual(pgcSnapshot.visibleCount, 1)
        XCTAssertEqual(pgcSnapshot.sections.map(\.bucket), [.yesterday])
        XCTAssertTrue(pgcSnapshot.isFilteringOrSearching)
    }

    @MainActor func testMineViewModelHistoryUsesPageSize30PrefetchWindowAndCachesSnapshot() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let recordedQueries = OSAllocatedUnfairLock<[String]>(initialState: [])
        HistoryPaginationMockURLProtocol.setHandler { request in
            let url = try XCTUnwrap(request.url)
            recordedQueries.withLock { $0.append(url.query ?? "") }
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            let maxParam = components?.queryItems?.first(where: { $0.name == "max" })?.value ?? "0"
            if maxParam == "0" {
                return Self.mockResponse(for: request, body: Self.historyListJSON(startIndex: 1, count: 30, baseViewAt: 1_797_600_000))
            }
            return Self.mockResponse(for: request, body: Self.historyListJSON(startIndex: 31, count: 5, baseViewAt: 1_797_500_000))
        }
        defer { HistoryPaginationMockURLProtocol.reset() }

        let (viewModel, sessionStore) = makeHistoryViewModel()
        _ = sessionStore
        await viewModel.refreshHistory()

        XCTAssertEqual(viewModel.accountHistory.count, 30)
        XCTAssertTrue(viewModel.historyHasMore)
        XCTAssertEqual(viewModel.historyState, .loaded)
        let firstQuery = recordedQueries.withLock { $0.first ?? "" }
        XCTAssertTrue(firstQuery.contains("ps=30"), "Expected ps=30 in \(firstQuery)")

        let snap1 = viewModel.historySectionSnapshot(filter: .all, query: "", timestampTitle: "最近观看")
        let snap2 = viewModel.historySectionSnapshot(filter: .all, query: "", timestampTitle: "最近观看")
        XCTAssertEqual(snap1, snap2)
        XCTAssertEqual(snap1.visibleCount, 30)
        XCTAssertEqual(snap1.prefetchTriggerIDs.count, AccountHistoryPaginationPolicy.prefetchThreshold)

        // Item 10 is outside the tail window; should not trigger page 2.
        viewModel.requestHistoryPrefetchIfNeeded(
            currentID: viewModel.accountHistory[9].id, filter: .all, query: "", timestampTitle: "最近观看")
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(recordedQueries.withLock { $0.count }, 1)

        // Item 25 (index 24) is inside the last-6 window; should prefetch page 2 automatically.
        viewModel.requestHistoryPrefetchIfNeeded(
            currentID: viewModel.accountHistory[24].id, filter: .all, query: "", timestampTitle: "最近观看")
        try await waitUntil { viewModel.accountHistory.count == 35 }
        XCTAssertEqual(recordedQueries.withLock { $0.count }, 2)
        XCTAssertEqual(viewModel.historyLoadMoreState, .idle)
    }

    @MainActor func testMineViewModelHistorySuppressesDuplicatesAndDiscardsStaleLoadMoreAfterRefresh() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let page2Started = expectation(description: "page 2 started")
        let page2Continuation = OSAllocatedUnfairLock<CheckedContinuation<Void, Never>?>(initialState: nil)
        let requestCount = OSAllocatedUnfairLock<Int>(initialState: 0)

        HistoryPaginationMockURLProtocol.setHandler { request in
            let url = try XCTUnwrap(request.url)
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            let maxParam = components?.queryItems?.first(where: { $0.name == "max" })?.value ?? "0"
            let seq = requestCount.withLock { value -> Int in
                value += 1
                return value
            }
            if seq == 1 {
                return Self.mockResponse(for: request, body: Self.historyListJSON(startIndex: 1, count: 3, baseViewAt: 1_797_600_000))
            }
            if maxParam != "0" {
                page2Started.fulfill()
                let semaphore = DispatchSemaphore(value: 0)
                page2Continuation.withLock { _ in }
                let release = HistoryPaginationMockURLProtocol.waitForGate(semaphore)
                _ = release
                return Self.mockResponse(for: request, body: Self.historyListJSON(startIndex: 99, count: 2, baseViewAt: 1_797_400_000))
            }
            return Self.mockResponse(for: request, body: Self.historyListJSON(startIndex: 201, count: 2, baseViewAt: 1_797_610_000))
        }
        defer { HistoryPaginationMockURLProtocol.reset() }

        let (viewModel, _) = makeHistoryViewModel()
        await viewModel.refreshHistory()
        XCTAssertEqual(viewModel.accountHistory.map(\.bvid), ["BV1Hist00001", "BV1Hist00002", "BV1Hist00003"])

        let loadMoreTask = Task { @MainActor in await viewModel.loadMoreHistory() }
        await fulfillment(of: [page2Started], timeout: 2.0)

        // Concurrent duplicate loadMore should be ignored by admission/state guard.
        await viewModel.loadMoreHistory()
        XCTAssertEqual(requestCount.withLock { $0 }, 2)

        // Pull to refresh while page 2 is still in flight; stale page 2 must be discarded.
        await viewModel.refreshHistory()
        HistoryPaginationMockURLProtocol.openGate()
        await loadMoreTask.value

        XCTAssertEqual(viewModel.accountHistory.map(\.bvid), ["BV1Hist00201", "BV1Hist00202"])
        XCTAssertEqual(viewModel.historyState, .loaded)
        XCTAssertEqual(viewModel.historyLoadMoreState, .idle)
    }

    @MainActor func testMineViewModelHistoryAllowsRetryAfterLoadMoreFailureAndPreservesItemsOnRefreshFailure() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let phase = OSAllocatedUnfairLock<Int>(initialState: 0)
        HistoryPaginationMockURLProtocol.setHandler { request in
            let current = phase.withLock { $0 }
            switch current {
            case 0:
                return Self.mockResponse(for: request, body: Self.historyListJSON(startIndex: 1, count: 2, baseViewAt: 1_797_600_000))
            case 1:
                return Self.mockResponse(for: request, body: #"{"code":-500,"message":"mock loadMore failure","data":null}"#)
            case 2:
                return Self.mockResponse(for: request, body: Self.historyListJSON(startIndex: 3, count: 2, baseViewAt: 1_797_500_000))
            default:
                return Self.mockResponse(for: request, body: #"{"code":-500,"message":"mock refresh failure","data":null}"#)
            }
        }
        defer { HistoryPaginationMockURLProtocol.reset() }

        let (viewModel, _) = makeHistoryViewModel()
        await viewModel.refreshHistory()
        XCTAssertEqual(viewModel.accountHistory.count, 2)
        XCTAssertTrue(viewModel.historyHasMore)

        phase.withLock { $0 = 1 }
        await viewModel.loadMoreHistory()
        XCTAssertTrue(viewModel.historyHasMore)
        if case .failed = viewModel.historyLoadMoreState {
            // Expected failure state.
        } else {
            return XCTFail("Expected loadMoreState to be .failed, got \(viewModel.historyLoadMoreState)")
        }

        // Retrying the same cursor must succeed.
        phase.withLock { $0 = 2 }
        await viewModel.loadMoreHistory()
        XCTAssertEqual(viewModel.accountHistory.count, 4)
        XCTAssertEqual(viewModel.historyLoadMoreState, .idle)

        // Refresh failure must preserve loaded items and pagination state.
        phase.withLock { $0 = 3 }
        await viewModel.refreshHistory()
        XCTAssertEqual(viewModel.accountHistory.count, 4)
        XCTAssertTrue(viewModel.historyHasMore)
    }

    @MainActor func testMineViewModelHistoryPausesAutoLoadWhenFilteredPageAddsZeroMatches() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let callIndex = OSAllocatedUnfairLock<Int>(initialState: 0)
        HistoryPaginationMockURLProtocol.setHandler { request in
            let current = callIndex.withLock { value -> Int in
                value += 1
                return value
            }
            if current == 1 {
                return Self.mockResponse(
                    for: request, body: Self.historyListJSON(startIndex: 1, count: 2, baseViewAt: 1_797_600_000))
            }
            return Self.mockResponse(
                for: request, body: Self.historyListJSON(startIndex: 10 + current, count: 2, baseViewAt: 1_797_500_000 - current * 100))
        }
        defer { HistoryPaginationMockURLProtocol.reset() }

        let (viewModel, _) = makeHistoryViewModel()
        await viewModel.refreshHistory()

        await viewModel.loadMoreHistory(triggerFilter: .pgc, triggerQuery: "", manual: false)
        XCTAssertTrue(viewModel.isHistoryAutoLoadPaused(filter: .pgc, query: ""))
        XCTAssertFalse(viewModel.isHistoryAutoLoadPaused(filter: .all, query: ""))

        // Non-manual call for the paused filter must be skipped.
        let countBeforeSkip = callIndex.withLock { $0 }
        await viewModel.loadMoreHistory(triggerFilter: .pgc, triggerQuery: "", manual: false)
        XCTAssertEqual(callIndex.withLock { $0 }, countBeforeSkip)

        // Manual retry lifts the pause and fires the request.
        await viewModel.loadMoreHistory(triggerFilter: .pgc, triggerQuery: "", manual: true)
        XCTAssertEqual(callIndex.withLock { $0 }, countBeforeSkip + 1)
    }

    func testAccountLibrarySnapshotStoreRoundTripIsolationExpiryAndTrimming() async throws {
        let dir = URL.temporaryDirectory.appending(path: "AccountLibSnapTest-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = AccountLibrarySnapshotStore(directory: dir, ttl: 60, maximumFileCount: 2)

        let pgcEntry = AccountVideoEntry(
            bvid: "BV1SnapPGC", aid: 88, title: "番剧快照", pic: "https://example.com/p.jpg", duration: 1440,
            owner: VideoOwner(mid: 7, name: "哔哩哔哩番剧", face: nil),
            stat: VideoStat(view: 1000, danmaku: 50, reply: 10, like: 80, coin: 20, favorite: 30),
            cid: 99, savedAt: Date(timeIntervalSince1970: 1_797_600_000), playbackTime: 120,
            playbackDuration: 1440, pgcSeasonID: 123, pgcEpisodeID: 456, prefersPGCPlaceholder: true,
            historyBusiness: "pgc", historyOID: 123, historyBadge: "国创", historyRawKID: "pgc_123")
        let cursor = AccountHistoryCursor(max: 88, viewAt: 1_797_600_000)
        let now = Date(timeIntervalSince1970: 1_797_600_100)

        await store.saveHistory(entries: [pgcEntry], cursor: cursor, hasMore: true, userMID: 1001, now: now)
        let loaded = await store.loadHistory(userMID: 1001, now: now)
        XCTAssertEqual(loaded?.entries.count, 1)
        XCTAssertEqual(loaded?.hasMore, true)
        XCTAssertEqual(loaded?.cursor, AccountHistoryCursorDTO(max: 88, viewAt: 1_797_600_000))
        let restored = try XCTUnwrap(loaded?.entries.first?.toEntry())
        XCTAssertEqual(restored.bvid, "BV1SnapPGC")
        XCTAssertEqual(restored.historyDeleteKID, "pgc_123")
        XCTAssertEqual(restored.historyBadge, "国创")
        XCTAssertEqual(restored.pgcEpisodeID, 456)
        XCTAssertTrue(restored.isPGCHistoryEntry)

        // Account isolation: different userMID must miss.
        let otherAccount = await store.loadHistory(userMID: 2002, now: now)
        XCTAssertNil(otherAccount)

        // TTL expiry: far future date must return nil.
        let expired = await store.loadHistory(userMID: 1001, now: now.addingTimeInterval(3_600))
        XCTAssertNil(expired)

        // Favorites & WatchLater & Folder round-trip with trimming.
        let folder = FavoriteFolder(id: 9, ownerMID: 1001, title: "默认收藏夹", mediaCount: 1, attr: 0)
        await store.saveWatchLater(entries: [pgcEntry], userMID: 1001, now: now)
        await store.saveFavorites(folders: [folder], entries: [pgcEntry], userMID: 1001, now: now)
        await store.saveFavoriteFolder(folderID: 9, entries: [pgcEntry], hasMore: true, userMID: 1001, now: now)
        let loadedFolder = await store.loadFavoriteFolder(folderID: 9, userMID: 1001, now: now)
        XCTAssertEqual(loadedFolder?.entries.count, 1)
        XCTAssertEqual(loadedFolder?.hasMore, true)

        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        XCTAssertLessThanOrEqual(files.count, 2)

        await store.clearAll()
        let afterClear = await store.loadFavoriteFolder(folderID: 9, userMID: 1001, now: now)
        XCTAssertNil(afterClear)
    }

    @MainActor func testMineLibraryAndMessageTitleScrollSamplesClampBeyondThreshold() {
        let saturation = FeedChromeTitleState.fadeDistance + 4

        let mineTopA = MineTitleScrollSample.quantized(sum: 8.0, insetsTop: 59)
        let mineTopB = MineTitleScrollSample.quantized(sum: 8.6, insetsTop: 59)
        let mineDeepA = MineTitleScrollSample.quantized(sum: 120, insetsTop: 59)
        let mineDeepB = MineTitleScrollSample.quantized(sum: 8_000, insetsTop: 59)
        XCTAssertNotEqual(mineTopA, mineTopB)
        XCTAssertEqual(mineDeepA, mineDeepB)
        XCTAssertEqual(mineDeepA.sum, saturation)

        let libTopA = AccountLibraryTitleScrollSample.quantized(sum: 8.0, insetsTop: 59)
        let libTopB = AccountLibraryTitleScrollSample.quantized(sum: 8.6, insetsTop: 59)
        let libDeepA = AccountLibraryTitleScrollSample.quantized(sum: 120, insetsTop: 59)
        let libDeepB = AccountLibraryTitleScrollSample.quantized(sum: 8_000, insetsTop: 59)
        XCTAssertNotEqual(libTopA, libTopB)
        XCTAssertEqual(libDeepA, libDeepB)
        XCTAssertEqual(libDeepA.sum, saturation)

        let msgTopA = AccountMessageTitleScrollSample.quantized(sum: 8.0, insetsTop: 59)
        let msgTopB = AccountMessageTitleScrollSample.quantized(sum: 8.6, insetsTop: 59)
        let msgDeepA = AccountMessageTitleScrollSample.quantized(sum: 120, insetsTop: 59)
        let msgDeepB = AccountMessageTitleScrollSample.quantized(sum: 8_000, insetsTop: 59)
        XCTAssertNotEqual(msgTopA, msgTopB)
        XCTAssertEqual(msgDeepA, msgDeepB)
        XCTAssertEqual(msgDeepA.sum, saturation)
    }

    @MainActor func testAccountLibraryVisibleItemsCacheReusesDerivedArrayUntilKeyChanges() {
        let cache = AccountLibraryVisibleItemsCache()
        let entry = AccountVideoEntry(
            bvid: "BV1Cache001", aid: 1, title: "缓存测试视频", pic: nil, duration: 120,
            owner: VideoOwner(mid: 1, name: "测试UP", face: nil),
            stat: nil, cid: 1, savedAt: Date(timeIntervalSince1970: 1_797_600_000),
            playbackTime: nil, playbackDuration: nil, pgcSeasonID: nil, pgcEpisodeID: nil)
        let keyA = AccountLibraryVisibleItemsCache.Key(
            kind: .watchLater, accountLibraryRevision: 1, itemsCount: 1,
            firstItemID: entry.id, lastItemID: entry.id,
            sortOrder: .original, viewingFilter: .all, historyFilter: .all, debouncedSearch: "")
        let keyB = AccountLibraryVisibleItemsCache.Key(
            kind: .watchLater, accountLibraryRevision: 1, itemsCount: 1,
            firstItemID: entry.id, lastItemID: entry.id,
            sortOrder: .original, viewingFilter: .all, historyFilter: .all, debouncedSearch: "缓存")

        var computeCount = 0
        let first = cache.resolve(key: keyA) {
            computeCount += 1
            return [entry]
        }
        let second = cache.resolve(key: keyA) {
            computeCount += 1
            return [entry]
        }
        XCTAssertEqual(computeCount, 1)
        XCTAssertEqual(first.map(\.id), second.map(\.id))

        _ = cache.resolve(key: keyB) {
            computeCount += 1
            return [entry]
        }
        XCTAssertEqual(computeCount, 2)
    }

    @MainActor func testUploaderVideoDisplayModelCacheReusesByVideoIDAndUpdatesOnChange() {
        let cache = UploaderVideoDisplayModelCache()
        let video1 = VideoItem(
            bvid: "BV1UpCache01", aid: 10, title: "原始标题", pic: "https://example.com/a.jpg",
            desc: nil, duration: 180, pubdate: 1_720_000_000,
            owner: VideoOwner(mid: 42, name: "UP主", face: nil),
            stat: VideoStat(view: 100, danmaku: 1, reply: 1, like: 1, coin: 1, favorite: 1),
            cid: 11, pages: nil, dimension: nil)
        let model1 = cache.displayModel(for: video1)
        let model2 = cache.displayModel(for: video1)
        XCTAssertEqual(model1, model2)
        XCTAssertEqual(model1.title, "原始标题")

        let video1Updated = VideoItem(
            bvid: "BV1UpCache01", aid: 10, title: "更新后标题", pic: "https://example.com/a.jpg",
            desc: nil, duration: 180, pubdate: 1_720_000_000,
            owner: VideoOwner(mid: 42, name: "UP主", face: nil),
            stat: VideoStat(view: 200, danmaku: 1, reply: 1, like: 1, coin: 1, favorite: 1),
            cid: 11, pages: nil, dimension: nil)
        let model3 = cache.displayModel(for: video1Updated)
        XCTAssertEqual(model3.title, "更新后标题")
        XCTAssertNotEqual(model1, model3)
    }

    @MainActor private func makeHistoryViewModel() -> (MineViewModel, SessionStore) {
        let suiteName = "AccountHistoryRouteTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let libraryStore = LibraryStore(userDefaults: defaults)
        let keychain = KeychainStore.inMemory(service: "AccountHistoryRouteTests-\(UUID().uuidString)")
        let sessionStore = SessionStore(keychain: keychain)
        try? sessionStore.saveLoginCookies(
            ["SESSDATA": "history-test", "DedeUserID": "1001", "bili_jct": "csrf-test"],
            credentialKind: .appQRCodeTV)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [HistoryPaginationMockURLProtocol.self]
        let session = URLSession(configuration: config)
        let api = BiliAPIClient(
            session: session, sessionStore: sessionStore, libraryStore: libraryStore,
            homeRecommendDiagnosticsStore: HomeRecommendDiagnosticsStore.shared)
        return (MineViewModel(api: api, sessionStore: sessionStore), sessionStore)
    }

    @MainActor private func waitUntil(
        timeout: TimeInterval = 2.0,
        condition: () -> Bool
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(15))
        }
        XCTFail("Timed out waiting for condition")
    }

    private static func historyListJSON(startIndex: Int, count: Int, baseViewAt: Int) -> String {
        let items = (0..<count).map { offset -> String in
            let index = startIndex + offset
            let bvid = String(format: "BV1Hist%05d", index)
            let aid = 10_000 + index
            let viewAt = baseViewAt - offset * 10
            return """
                {
                  "title": "历史视频 \(index)",
                  "bvid": "\(bvid)",
                  "duration": 120,
                  "progress": 30,
                  "view_at": \(viewAt),
                  "history": { "business": "archive", "bvid": "\(bvid)", "oid": \(aid), "cid": \(20_000 + index) }
                }
                """
        }.joined(separator: ",")
        return #"{"code":0,"data":{"cursor":{"max":0,"view_at":0},"list":[\#(items)]}}"#
    }

    private static func mockResponse(for request: URLRequest, body: String) -> (HTTPURLResponse, Data) {
        let response = HTTPURLResponse(
            url: request.url!, statusCode: 200, httpVersion: nil,
            headerFields: ["Content-Type": "application/json"])!
        return (response, Data(body.utf8))
    }

    private func decodePayload(_ json: String) throws -> DynamicJSONValue {
        try JSONDecoder().decode(DynamicJSONValue.self, from: Data(json.utf8))
    }
}

private final class HistoryPaginationMockURLProtocol: URLProtocol {
    typealias Handler = @Sendable (URLRequest) throws -> (HTTPURLResponse, Data)
    private static let handlerLock = OSAllocatedUnfairLock<Handler?>(initialState: nil)
    private static let gateLock = OSAllocatedUnfairLock<[DispatchSemaphore]>(initialState: [])

    static func setHandler(_ handler: @escaping Handler) {
        handlerLock.withLock { $0 = handler }
    }

    static func reset() {
        handlerLock.withLock { $0 = nil }
        openGate()
    }

    static func waitForGate(_ semaphore: DispatchSemaphore) {
        gateLock.withLock { $0.append(semaphore) }
        _ = semaphore.wait(timeout: .now() + 3.0)
    }

    static func openGate() {
        let pending = gateLock.withLock { list -> [DispatchSemaphore] in
            let copy = list
            list.removeAll()
            return copy
        }
        pending.forEach { $0.signal() }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let request = self.request
        let client = self.client
        guard let handler = Self.handlerLock.withLock({ $0 }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let (response, data) = try handler(request)
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: data)
                client?.urlProtocolDidFinishLoading(self)
            } catch {
                client?.urlProtocol(self, didFailWithError: error)
            }
        }
    }

    override func stopLoading() {}
}
