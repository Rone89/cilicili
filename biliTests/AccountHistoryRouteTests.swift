import XCTest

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
    private func decodePayload(_ json: String) throws -> DynamicJSONValue {
        try JSONDecoder().decode(DynamicJSONValue.self, from: Data(json.utf8))
    }
}
