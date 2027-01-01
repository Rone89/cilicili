import XCTest

@testable import bili

@MainActor final class HomeRecommendationFeedbackTests: XCTestCase {
    func testLocalBlocksAndNamesPersist() {
        let suite = "HomeFeedbackTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = LibraryStore(userDefaults: defaults)
        store.blockHomeRecommendationUP(mid: 123, name: "测试 UP")
        store.blockHomeRecommendationUP(mid: 123)
        store.blockHomeRecommendationUP(mid: 0)
        XCTAssertEqual(store.blockedHomeRecommendationUPMIDs, [123])
        XCTAssertTrue(store.containsBlockedHomeRecommendationUP(mid: 123))
        let restored = LibraryStore(userDefaults: defaults)
        XCTAssertEqual(restored.blockedHomeRecommendationUPMIDs, [123])
        XCTAssertEqual(restored.blockedHomeRecommendationUPNames["123"], "测试 UP")
        XCTAssertTrue(restored.containsBlockedHomeRecommendationUP(mid: 123))
        restored.unblockHomeRecommendationUP(mid: 123)
        XCTAssertNil(LibraryStore(userDefaults: defaults).blockedHomeRecommendationUPNames["123"])
        XCTAssertFalse(LibraryStore(userDefaults: defaults).containsBlockedHomeRecommendationUP(mid: 123))
    }
    func testAvailabilityIsRecommendationOnly() {
        XCTAssertFalse(HomeRecommendationFeedbackPolicy.isAvailable(mode: .popular))
        XCTAssertTrue(HomeRecommendationFeedbackPolicy.isAvailable(mode: .recommend))
    }
    func testMIDFilterPreservesOrderAndUnknownOwners() throws {
        let videos = try [123, 456, 123, 789].enumerated().map {
            try HomeFeedbackTestData.video(id: $0.offset + 1, mid: $0.element)
        }
        XCTAssertEqual(
            HomeRecommendationFeedbackPolicy.filtered(videos, blockedMIDs: [123]).map(\.owner?.mid), [456, 789])
        let unknown = try JSONDecoder.bili.decode(
            VideoItem.self, from: Data(#"{"bvid":"unknown","title":"unknown"}"#.utf8))
        XCTAssertEqual(HomeRecommendationFeedbackPolicy.filtered([unknown], blockedMIDs: [123]), [unknown])
    }
    func testAPPReasonsParseWithoutInventingWebFeedback() throws {
        let video = try HomeFeedbackTestData.video()
        let metadata = try XCTUnwrap(video.recommendationFeedback)
        XCTAssertEqual(metadata.goto, "av")
        XCTAssertEqual(metadata.targetID, 1001)
        XCTAssertEqual(metadata.upMID, 123)
        XCTAssertEqual(metadata.rid, 21)
        XCTAssertEqual(metadata.tagID, 12345)
        let dislike = metadata.reasons(for: .dislike)
        XCTAssertEqual(dislike.map(\.id), [7])
        XCTAssertEqual(dislike.first?.name, "不想看此类内容")
        XCTAssertEqual(dislike.first?.toast, "将减少此类推荐")
        XCTAssertEqual(metadata.reasons(for: .feedback).map(\.id), [8])
        let web = try JSONDecoder.bili.decode(
            RecommendFeedItem.self,
            from: Data(#"{"id":1001,"bvid":"BVweb","title":"Web","owner":{"mid":123,"name":"UP"}}"#.utf8))
        XCTAssertNil(web.asVideoItem()?.recommendationFeedback)
    }
    func testMetadataSurvivesHydrationSnapshotAndCellCacheUpdates() throws {
        let video = try HomeFeedbackTestData.video()
        let detail = try JSONDecoder.bili.decode(VideoItem.self, from: Data(#"{"bvid":"BV1","title":"详情"}"#.utf8))
        XCTAssertEqual(video.mergingFilledValues(from: detail).recommendationFeedback, video.recommendationFeedback)
        let cached = HomeFeedCachedVideo(video: video)
        let restored = try JSONDecoder.bili.decode(HomeFeedCachedVideo.self, from: JSONEncoder().encode(cached))
        XCTAssertEqual(restored.videoItem.recommendationFeedback, video.recommendationFeedback)
        let legacy = try JSONDecoder.bili.decode(
            HomeFeedCachedVideo.self, from: Data(#"{"bvid":"old","title":"旧缓存"}"#.utf8))
        XCTAssertNil(legacy.recommendationFeedback)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(cached)) as? [String: Any])
        object.removeValue(forKey: "recommendationFeedback")
        let without = try JSONDecoder.bili.decode(
            HomeFeedCachedVideo.self, from: JSONSerialization.data(withJSONObject: object)
        ).videoItem
        var cells = HomeFeedCellStore()
        _ = cells.update(with: [without])
        XCTAssertEqual(cells.update(with: [video]).first?.video.recommendationFeedback, video.recommendationFeedback)
    }
    func testHiddenRecommendationsPersistPerAccountWithTTLAndUndo() {
        let suite = "HomeHiddenFeedbackTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = LibraryStore(userDefaults: defaults)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        store.hideHomeRecommendation(id: "BV1Keep", for: "mid-1001|login-appSMS", now: now)
        store.hideHomeRecommendation(
            id: "BV1Expired", for: "mid-1001|login-appSMS",
            now: now.addingTimeInterval(-(LibraryStore.hiddenHomeRecommendationTTL + 60)))
        store.hideHomeRecommendation(id: "BV2Other", for: "mid-2002|login-appQRCodeTV", now: now)

        let restored = LibraryStore(userDefaults: defaults)
        XCTAssertEqual(restored.hiddenHomeRecommendationIDs(for: "mid-1001|login-appQRCodeTV", now: now), ["BV1Keep"])
        XCTAssertEqual(restored.hiddenHomeRecommendationIDs(for: "mid-2002|login-appSMS", now: now), ["BV2Other"])
        restored.unhideHomeRecommendation(id: "BV1Keep", for: "mid-1001|login-appSMS", now: now)
        XCTAssertTrue(LibraryStore(userDefaults: defaults).hiddenHomeRecommendationIDs(for: "mid-1001", now: now).isEmpty)
    }
    func testAppRecommendItemFiltersAdInfoAndUnplayableCards() throws {
        let adJSON = #"{"id":1,"bvid":"BV1Ad","title":"广告","goto":"av","card_goto":"av","can_play":1,"ad_info":{"creative_id":9}}"#
        let adCardGotoJSON = #"{"id":2,"bvid":"BV1AdCard","title":"广告卡","goto":"av","card_goto":"ad_av","can_play":1}"#
        let unplayableJSON = #"{"id":3,"bvid":"BV1NoPlay","title":"不可播","goto":"av","card_goto":"av","can_play":0}"#
        let organicJSON = #"{"id":4,"bvid":"BV1Play","title":"正常","goto":"av","card_goto":"av","can_play":1,"ad_info":null}"#
        XCTAssertNil(try JSONDecoder.bili.decode(RecommendFeedItem.self, from: Data(adJSON.utf8)).asVideoItem())
        XCTAssertNil(try JSONDecoder.bili.decode(RecommendFeedItem.self, from: Data(adCardGotoJSON.utf8)).asVideoItem())
        XCTAssertNil(try JSONDecoder.bili.decode(RecommendFeedItem.self, from: Data(unplayableJSON.utf8)).asVideoItem())
        XCTAssertEqual(
            try JSONDecoder.bili.decode(RecommendFeedItem.self, from: Data(organicJSON.utf8)).asVideoItem()?.bvid,
            "BV1Play")
    }
}

nonisolated enum HomeFeedbackTestData {
    static func video(id: Int = 1, mid: Int = 123, rid: Int = 21, tid: Int = 12345) throws -> VideoItem {
        let json = """
            {"id":9999,"param":"\(1000 + id)","bvid":"BV\(id)","card_goto":"av","goto":"av","title":"推荐\(id)","owner":{"mid":\(mid),"name":"UP\(mid)"},
             "args":{"up_id":\(mid),"up_name":"UP\(mid)","rid":\(rid),"rname":"日常","tid":\(tid),"tname":"测试标签"},
             "three_point_v2":[
               {"type":"dislike","reasons":[{"id":"7","name":"不想看此类内容","toast":"将减少此类推荐"},{"id":7,"name":"重复"},{"id":9},{"name":"无 ID"}]},
               {"type":"feedback","reasons":[{"id":8,"name":"看过了","toast":"已反馈"}]},
               {"type":"watch_later","title":"稍后再看"}]}
            """
        return try XCTUnwrap(JSONDecoder.bili.decode(RecommendFeedItem.self, from: Data(json.utf8)).asVideoItem())
    }
}
