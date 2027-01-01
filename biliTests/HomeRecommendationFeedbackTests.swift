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
    func testSoftFilterTargetClassifiesUploaderAndRegionReasonsOnly() throws {
        let video = try HomeFeedbackTestData.video(id: 1, mid: 123, rid: 21, tid: 12345)
        let metadata = try XCTUnwrap(video.recommendationFeedback)
        let upReason = try JSONDecoder.bili.decode(
            RecommendationFeedbackReason.self, from: Data(#"{"id":4,"name":"UP主:UP123"}"#.utf8))
        let regionReason = try JSONDecoder.bili.decode(
            RecommendationFeedbackReason.self, from: Data(#"{"id":12,"name":"分区:日常"}"#.utf8))
        let channelReason = try JSONDecoder.bili.decode(
            RecommendationFeedbackReason.self, from: Data(#"{"id":13,"name":"频道：生活"}"#.utf8))
        let genericReason = try JSONDecoder.bili.decode(
            RecommendationFeedbackReason.self, from: Data(#"{"id":7,"name":"不想看此类内容"}"#.utf8))
        XCTAssertEqual(
            HomeRecommendationFeedbackPolicy.softFilterTarget(for: upReason, video: video, metadata: metadata),
            .uploader(mid: 123, name: "UP123"))
        XCTAssertEqual(
            HomeRecommendationFeedbackPolicy.softFilterTarget(for: regionReason, video: video, metadata: metadata),
            .region(rid: 21, name: "日常"))
        XCTAssertEqual(
            HomeRecommendationFeedbackPolicy.softFilterTarget(for: channelReason, video: video, metadata: metadata),
            .region(rid: 21, name: "日常"))
        XCTAssertNil(
            HomeRecommendationFeedbackPolicy.softFilterTarget(for: genericReason, video: video, metadata: metadata))
    }
    func testSoftHiddenFiltersPersistPerAccountRespectTTLAndClear() {
        let suite = "HomeSoftFilterTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = LibraryStore(userDefaults: defaults)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertTrue(store.softHideHomeRecommendationUploader(mid: 101, name: "UP101", for: "mid-1|login-appSMS", now: now))
        XCTAssertTrue(
            store.softHideHomeRecommendationUploader(
                mid: 102, name: "ExpiredUP", for: "mid-1|login-appSMS",
                now: now.addingTimeInterval(-(LibraryStore.softHiddenHomeRecommendationUploaderTTL + 60))))
        XCTAssertTrue(store.softHideHomeRecommendationRegion(rid: 21, name: "日常", for: "mid-1|login-appSMS", now: now))
        XCTAssertTrue(
            store.softHideHomeRecommendationRegion(
                rid: 22, name: "ExpiredRegion", for: "mid-1|login-appSMS",
                now: now.addingTimeInterval(-(LibraryStore.softHiddenHomeRecommendationRegionTTL + 60))))
        XCTAssertTrue(store.softHideHomeRecommendationUploader(mid: 201, name: "UP201", for: "mid-2|login-appSMS", now: now))

        let restored = LibraryStore(userDefaults: defaults)
        let account1 = restored.softHiddenHomeRecommendationFilters(for: "mid-1|login-appQRCodeTV", now: now)
        XCTAssertEqual(account1.uploaderMIDs, [101])
        XCTAssertEqual(account1.regionIDs, [21])
        let account2 = restored.softHiddenHomeRecommendationFilters(for: "mid-2", now: now)
        XCTAssertEqual(account2.uploaderMIDs, [201])
        XCTAssertTrue(account2.regionIDs.isEmpty)

        restored.clearHomeNegativeFeedbackFilters(for: "mid-1", now: now)
        let cleared = LibraryStore(userDefaults: defaults).softHiddenHomeRecommendationFilters(for: "mid-1", now: now)
        XCTAssertTrue(cleared.uploaderMIDs.isEmpty)
        XCTAssertTrue(cleared.regionIDs.isEmpty)
        XCTAssertEqual(
            LibraryStore(userDefaults: defaults).softHiddenHomeRecommendationFilters(for: "mid-2", now: now).uploaderMIDs,
            [201])
    }
    func testContextMenuOffersFallbackDislikeForWebCardsAndLocalHideWithoutAccessKey() throws {
        let webVideo = try XCTUnwrap(
            JSONDecoder.bili.decode(
                RecommendFeedItem.self,
                from: Data(#"{"id":2001,"bvid":"BV1WebCard","title":"Web推荐","owner":{"mid":99,"name":"WebUP"}}"#.utf8)
            ).asVideoItem())
        let signedActions = HomeRecommendationFeedbackActions(
            canSubmit: true, canSynchronizeBlock: true, isBusy: false,
            submit: { _, _, _ in }, block: { _, _ in },
            submitFallbackDislike: { _ in }, hideLocally: { _ in })
        let signedMenu = try XCTUnwrap(
            HomeFeedNativeContextMenuBuilder.makeMenu(
                for: webVideo, cardMenuActions: nil, recommendationFeedback: signedActions))
        let signedTitles = signedMenu.children.compactMap { $0 as? UIMenu }.flatMap(\.children).map(\.title)
        XCTAssertTrue(signedTitles.contains("不感兴趣"))
        XCTAssertFalse(signedTitles.contains("不感兴趣（仅本机隐藏）"))

        let unsignedActions = HomeRecommendationFeedbackActions(
            canSubmit: false, canSynchronizeBlock: true, isBusy: false,
            submit: { _, _, _ in }, block: { _, _ in },
            submitFallbackDislike: { _ in }, hideLocally: { _ in })
        let unsignedMenu = try XCTUnwrap(
            HomeFeedNativeContextMenuBuilder.makeMenu(
                for: webVideo, cardMenuActions: nil, recommendationFeedback: unsignedActions))
        let unsignedTitles = unsignedMenu.children.compactMap { $0 as? UIMenu }.flatMap(\.children).map(\.title)
        XCTAssertTrue(unsignedTitles.contains("不感兴趣（仅本机隐藏）"))
    }
    func testAccountRoleBadgePolicyAndSessionStoreRecommendAccountPersistence() throws {
        let badges = AccountRoleBadgePolicy.badges(
            forAccountMID: 2002, mainMID: 1001, playbackMID: 1001, dynamicFeedMID: 1001, interactionMID: 1001,
            accountCount: 2, recommendMID: 2002)
        XCTAssertEqual(badges.map(\.title), ["推荐"])

        let suite = "RecommendAccountPersistenceTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let keychain = KeychainStore.inMemory(service: "RecommendAccountPersistenceTests.\(UUID().uuidString)")
        let store = SessionStore(keychain: keychain, defaults: defaults)
        try store.saveLoginCookies(
            ["SESSDATA": "main-s", "DedeUserID": "1001", "access_key": "main-ak"], credentialKind: .appSMS)
        _ = try store.saveAdditionalAccount(
            [
                HTTPCookie(properties: [.domain: ".bilibili.com", .path: "/", .name: "SESSDATA", .value: "rcmd-s"])!,
                HTTPCookie(properties: [.domain: ".bilibili.com", .path: "/", .name: "DedeUserID", .value: "2002"])!,
                HTTPCookie(properties: [.domain: ".bilibili.com", .path: "/", .name: "access_key", .value: "rcmd-ak"])!,
            ], credentialKind: .appSMS)
        try store.selectRecommendAccount(mid: 2002)
        XCTAssertEqual(store.recommendAccountMID, 2002)
        XCTAssertTrue(
            store.recommendCacheIdentityKey(guestModeEnabled: false, multiAccountEnabled: true).hasPrefix("mid-2002"))
        XCTAssertTrue(
            store.recommendCacheIdentityKey(guestModeEnabled: false, multiAccountEnabled: false).hasPrefix("mid-1001"))

        let restored = SessionStore(keychain: keychain, defaults: defaults)
        XCTAssertEqual(restored.recommendAccountMID, 2002)
        try restored.removeAccount(mid: 2002)
        XCTAssertEqual(restored.recommendAccountMID, 1001)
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
