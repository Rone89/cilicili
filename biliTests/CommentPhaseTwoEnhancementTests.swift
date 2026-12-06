import Foundation
import UIKit
import XCTest

@testable import bili

@MainActor final class CommentPhaseTwoEnhancementTests: XCTestCase {
    // MARK: - 1. 评论过滤策略（关键词/正则、纯@、@数量限制、作者黑名单）
    func testCommentFilterPolicyFiltersKeywordsRegexAtOnlyAtLimitAndBlacklist() {
        let policy = BiliCommentFilterPolicy(
            blocksGoodsComments: true, blocksAtOnlyComments: true, blockedAtMentionLimit: 3,
            blockedKeywords: ["广告词", #"/代\s*练/"#], blockedAuthorMIDs: [999])
        let normal = makeComment(rpid: 1, mid: 10, message: "视频做得很棒 01:23")
        let goods = Comment(
            rpid: 2, member: CommentMember(mid: "11", uname: "带货君", avatar: nil),
            content: CommentContent(message: "看商品", hasGoodsMetadata: true))
        let keywordHit = makeComment(rpid: 3, mid: 12, message: "这是包含广告词的评论")
        let regexHit = makeComment(rpid: 4, mid: 13, message: "承接各种 代 练 服务")
        let blacklisted = makeComment(rpid: 5, mid: 999, message: "黑名单用户发言")
        let makeMentions: ([(String, Int)]) -> [BiliMention] = { pairs in
            pairs.compactMap { BiliMention(text: $0.0, mid: $0.1) }
        }
        let atOnlyRoot = makeComment(
            rpid: 6, mid: 14, message: "@好友A @好友B ", mentions: makeMentions([("好友A", 201), ("好友B", 202)]))
        let atOnlyReply = Comment(
            rpid: 7, rootID: 1, parentID: 50, member: CommentMember(mid: "15", uname: "用户15", avatar: nil),
            content: CommentContent(message: "回复 @原回复者 : @好友C", mentions: makeMentions([("原回复者", 300), ("好友C", 301)])))
        let normalWithMention = makeComment(
            rpid: 8, mid: 16, message: "@好友A 快来看这段", mentions: makeMentions([("好友A", 201)]))
        let excessiveMentions = makeComment(
            rpid: 9, mid: 17, message: "快来看 @A @B @C", mentions: makeMentions([("A", 401), ("B", 402), ("C", 403)]))
        let filtered = policy.filter([
            normal, goods, keywordHit, regexHit, blacklisted, atOnlyRoot, atOnlyReply, normalWithMention,
            excessiveMentions,
        ])
        XCTAssertEqual(filtered.map(\.rpid), [1, 8])
    }
    // MARK: - 2. 设置持久化（默认排序、折叠行数、过滤项）
    func testLibraryStorePersistsCommentPhaseTwoSettings() {
        let suiteName = "CommentPhaseTwoEnhancementTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = LibraryStore(userDefaults: defaults)
        XCTAssertEqual(store.defaultCommentSort, .hot)
        XCTAssertEqual(store.defaultCommentReplySort, .hot)
        XCTAssertEqual(store.commentBodyCollapseLineLimit, 6)
        XCTAssertFalse(store.blocksAtOnlyComments)
        XCTAssertEqual(store.blockedCommentAtLimit, 0)
        XCTAssertTrue(store.blockedCommentKeywords.isEmpty)
        XCTAssertTrue(store.blockedCommentAuthorMIDs.isEmpty)
        store.setDefaultCommentSort(.time)
        store.setDefaultCommentReplySort(.time)
        store.setCommentBodyCollapseLineLimit(0)
        store.setBlocksAtOnlyComments(true)
        store.setBlockedCommentAtLimit(3)
        store.addBlockedCommentKeyword("刷屏词")
        store.addBlockedCommentKeyword("/spam\\d+/")
        store.addBlockedCommentAuthorMID(123456)
        let restored = LibraryStore(userDefaults: defaults)
        XCTAssertEqual(restored.defaultCommentSort, .time)
        XCTAssertEqual(restored.defaultCommentReplySort, .time)
        XCTAssertEqual(restored.commentBodyCollapseLineLimit, 0)
        XCTAssertTrue(restored.blocksAtOnlyComments)
        XCTAssertEqual(restored.blockedCommentAtLimit, 3)
        XCTAssertEqual(restored.blockedCommentKeywords, ["刷屏词", "/spam\\d+/"])
        XCTAssertEqual(restored.blockedCommentAuthorMIDs, [123456])
    }
    // MARK: - 3. 点踩覆盖与点赞互斥
    func testCommentLikeStateStoreDislikeClearsLikeOverride() {
        let store = CommentLikeStateStore()
        let comment = Comment(rpid: 1001, like: 10, likeState: 1)
        let key = CommentLikeEntryKey(accountScope: "1", oid: "2", type: 1, rpid: 1001)
        XCTAssertFalse(store.isDisliked(for: key))
        XCTAssertTrue(store.resolvedState(for: comment, key: key).isLiked)
        store.setDisliked(true, for: key, comment: comment)
        XCTAssertTrue(store.isDisliked(for: key))
        XCTAssertEqual(
            store.resolvedState(for: comment, key: key), CommentLikeDisplayState(isLiked: false, likeCount: 9))
        store.setOverride(CommentLikeDisplayState(isLiked: true, likeCount: 10), for: key)
        XCTAssertFalse(store.isDisliked(for: key))
    }
    // MARK: - 4. VideoDetail / Dynamic 删评、置顶、屏蔽与默认排序
    func testVideoDetailAndDynamicModerationUpdatesAndDefaultSorts() {
        let (api, defaults, suiteName) = makeIsolatedAPI()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        api.libraryStore.setDefaultCommentSort(.time)
        api.libraryStore.setDefaultCommentReplySort(.time)
        let seed = makeVideo(bvid: "BV1PhaseTwo", aid: 9001, ownerMID: 555)
        let vm = VideoDetailViewModel(
            seedVideo: seed, api: api, libraryStore: api.libraryStore, sessionStore: api.sessionStore,
            sponsorBlockService: SponsorBlockService())
        XCTAssertEqual(vm.selectedCommentSort, .time)
        let c1 = makeComment(rpid: 10, mid: 100, message: "一楼")
        let c2 = makeComment(rpid: 20, mid: 200, message: "二楼")
        let c3 = makeComment(rpid: 30, mid: 100, message: "同作者")
        XCTAssertEqual(vm.replySort(for: c1), .time)
        vm.comments = [c1, c2, c3]
        vm.updatePinnedCommentLocally(rpid: 20, pinned: true)
        XCTAssertEqual(vm.comments.map(\.rpid), [20, 10, 30])
        XCTAssertTrue(vm.comments.first?.isPinned == true)
        vm.removeCommentsByAuthorLocally(mid: 100)
        XCTAssertEqual(vm.comments.map(\.rpid), [20])
        vm.removeCommentLocally(rpid: 20)
        XCTAssertTrue(vm.comments.isEmpty)
        let extras = vm.makeRichCommentComposerExtras()
        XCTAssertEqual(extras.suggestedMentions.map(\.mid), [555])
        let dynVM = DynamicCommentsViewModel(commentOID: "888", commentType: 17, replyCount: 2, api: api)
        XCTAssertEqual(dynVM.selectedSort, .time)
        XCTAssertEqual(dynVM.replyStore.replySort(for: c1), .time)
        dynVM.insertSubmittedComment(c1, target: .dynamic)
        dynVM.insertSubmittedComment(c2, target: .dynamic)
        dynVM.updatePinnedCommentLocally(rpid: 20, pinned: true)
        XCTAssertEqual(dynVM.comments.map(\.rpid), [20, 10])
        dynVM.removeCommentLocally(rpid: 10)
        XCTAssertEqual(dynVM.comments.map(\.rpid), [20])
    }
    // MARK: - 5. 发评草稿：@提及、时间戳插入、转发动态
    func testRichCommentDraftMentionTimestampAndSyncToDynamic() {
        var draft = RichCommentDraft(elements: [.text("看这里")])
        draft = draft.insertingPlaybackTimestamp(seconds: 83)
        XCTAssertEqual(draft.serializedMessage, "看这里 01:23 ")
        draft = draft.insertingMention(name: "影视飓风", mid: 946974)
        draft = draft.insertingMention(name: "小透明", mid: 777)
        draft.syncToDynamic = true
        let msg = draft.serializedMessage
        XCTAssertTrue(msg.contains("@影视飓风 "))
        XCTAssertTrue(msg.contains("@小透明 "))
        XCTAssertEqual(draft.resolvedAtNameToMid(in: msg), ["影视飓风": 946974, "小透明": 777])
        // 手动删掉其中一个 @ 后不应再上传它的 mid
        let partialMessage = msg.replacingOccurrences(of: "@小透明 ", with: "")
        XCTAssertEqual(draft.resolvedAtNameToMid(in: partialMessage), ["影视飓风": 946974])
        var submitted = draft
        XCTAssertTrue(submitted.clearIfMatchingSubmission(draft))
        XCTAssertFalse(submitted.syncToDynamic)
        XCTAssertTrue(submitted.mentionedUsers.isEmpty)
    }
    // MARK: - 6. 屏蔽置顶抽奖动态：第一层同步识别与零误杀
    func testPinnedLotteryDynamicCommentFilterLayerOnePrecisionAndNoFalsePositives() throws {
        let decoder = JSONDecoder.bili
        let pinnedStructured = try decoder.decode(Comment.self, from: Data("""
            {
              "rpid": 101,
              "is_pinned": true,
              "member": { "mid": "88", "uname": "测试UP" },
              "content": {
                "message": "点击参与活动",
                "jump_url": {
                  "https://t.bilibili.com/900001": {
                    "title": "互动抽奖",
                    "pc_url": "https://t.bilibili.com/900001"
                  }
                }
              }
            }
            """.utf8))
        let pinnedLinkWithContext = makeComment(
            rpid: 102, mid: 88, message: "戳动态抽3位小伙伴送周边 https://www.bilibili.com/opus/900002", isPinned: true)
        let pinnedTextOnlyLottery = makeComment(
            rpid: 103, mid: 88, message: "评论区抽3位粉丝送出礼物，下周五开奖", isPinned: true)
        let normalUserWithLottery = makeComment(
            rpid: 104, mid: 99, message: "转发抽奖 https://t.bilibili.com/900001", isPinned: false)
        let pinnedErratumWithOpus = makeComment(
            rpid: 105, mid: 88, message: "勘误说明见动态 https://www.bilibili.com/opus/900003", isPinned: true)
        let pinnedFalseLotteryFields = try decoder.decode(Comment.self, from: Data("""
            {
              "rpid": 106,
              "is_pinned": true,
              "member": { "mid": "88", "uname": "测试UP" },
              "content": {
                "message": "补充一下教程素材链接",
                "jump_url": {
                  "https://www.bilibili.com/video/BV1xx411c7mD": {
                    "title": "相关视频",
                    "extra": { "is_lottery": false, "lottery_id": 0 }
                  }
                }
              }
            }
            """.utf8))
        let pinnedWordSearchLottery = try decoder.decode(Comment.self, from: Data("""
            {
              "rpid": 107,
              "is_pinned": true,
              "member": { "mid": "88", "uname": "测试UP" },
              "content": {
                "message": "视频里提到的抽奖概率算法勘误",
                "jump_url": {
                  "抽奖": {
                    "title": "互动抽奖",
                    "is_word_search": true
                  }
                }
              }
            }
            """.utf8))

        let allComments = [
            pinnedStructured, pinnedLinkWithContext, pinnedTextOnlyLottery, normalUserWithLottery,
            pinnedErratumWithOpus, pinnedFalseLotteryFields, pinnedWordSearchLottery,
        ]
        let offPolicy = BiliCommentFilterPolicy(blocksPinnedLotteryComments: false)
        XCTAssertEqual(offPolicy.filter(allComments).map(\.rpid), [101, 102, 103, 104, 105, 106, 107])

        let onPolicy = BiliCommentFilterPolicy(blocksPinnedLotteryComments: true)
        XCTAssertEqual(onPolicy.filter(allComments).map(\.rpid), [104, 105, 106, 107])
    }
    // MARK: - 7. 屏蔽置顶抽奖动态：设置持久化、策略透传与备份
    func testLibraryStorePersistsAndBacksUpBlocksPinnedLotteryComments() {
        let suiteName = "CommentPhaseTwoEnhancementTests.LotteryBackup.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = LibraryStore(userDefaults: defaults)
        XCTAssertFalse(store.blocksPinnedLotteryComments)
        XCTAssertFalse(store.commentFilterPolicy.blocksPinnedLotteryComments)

        store.setBlocksPinnedLotteryComments(true)
        XCTAssertTrue(store.blocksPinnedLotteryComments)
        XCTAssertTrue(store.commentFilterPolicy.blocksPinnedLotteryComments)

        let restored = LibraryStore(userDefaults: defaults)
        XCTAssertTrue(restored.blocksPinnedLotteryComments)
        XCTAssertTrue(restored.commentFilterPolicy.blocksPinnedLotteryComments)

        let archive = SettingsBackupService.exportArchive(from: defaults)
        XCTAssertEqual(archive.entries["cc.bili.content.blocksPinnedLotteryComments.v1"], .bool(true))

        let runtimeSnapshot = DynamicCommentsRuntimeSettingsSnapshot(
            blocksGoodsComments: restored.blocksGoodsComments,
            blocksPinnedLotteryComments: restored.blocksPinnedLotteryComments)
        XCTAssertTrue(runtimeSnapshot.filterPolicy.blocksPinnedLotteryComments)
    }
    // MARK: - 8. 动态模型抽奖识别（含转发与预约区分）
    func testDynamicFeedItemDetectsLotteryPromotionMetadata() throws {
        let decoder = JSONDecoder.bili
        let richTextLottery = try decoder.decode(DynamicFeedItem.self, from: Data("""
            {
              "id_str": "1001",
              "type": "DYNAMIC_TYPE_DRAW",
              "modules": {
                "module_dynamic": {
                  "desc": {
                    "text": "互动抽奖",
                    "rich_text_nodes": [
                      { "type": "RICH_TEXT_NODE_TYPE_LOTTERY", "text": "点击参与" }
                    ]
                  }
                }
              }
            }
            """.utf8))
        let upowerLottery = try decoder.decode(DynamicFeedItem.self, from: Data("""
            {
              "id_str": "1002",
              "type": "DYNAMIC_TYPE_WORD",
              "modules": {
                "module_dynamic": {
                  "additional": {
                    "type": "ADDITIONAL_TYPE_UPOWER_LOTTERY",
                    "upower_lottery": { "title": "充电抽奖" }
                  }
                }
              }
            }
            """.utf8))
        let reserveNormalLive = try decoder.decode(DynamicFeedItem.self, from: Data("""
            {
              "id_str": "1003",
              "type": "DYNAMIC_TYPE_WORD",
              "modules": {
                "module_dynamic": {
                  "additional": {
                    "type": "ADDITIONAL_TYPE_RESERVE",
                    "reserve": { "title": "今晚8点直播预告", "lottery_id": 0 }
                  }
                }
              }
            }
            """.utf8))
        let reserveGiftLottery = try decoder.decode(DynamicFeedItem.self, from: Data("""
            {
              "id_str": "1004",
              "type": "DYNAMIC_TYPE_WORD",
              "modules": {
                "module_dynamic": {
                  "additional": {
                    "type": "ADDITIONAL_TYPE_RESERVE",
                    "reserve": { "title": "直播预约有礼" }
                  }
                }
              }
            }
            """.utf8))
        let forwardedLottery = try decoder.decode(DynamicFeedItem.self, from: Data("""
            {
              "id_str": "1005",
              "type": "DYNAMIC_TYPE_FORWARD",
              "orig": {
                "id_str": "1001",
                "type": "DYNAMIC_TYPE_DRAW",
                "modules": {
                  "module_dynamic": {
                    "desc": {
                      "rich_text_nodes": [
                        { "type": "RICHTEXT_NODE_TYPE_LOTTERY", "text": "互动抽奖" }
                      ]
                    }
                  }
                }
              }
            }
            """.utf8))
        XCTAssertTrue(richTextLottery.containsLotteryPromotion)
        XCTAssertTrue(upowerLottery.containsLotteryPromotion)
        XCTAssertFalse(reserveNormalLive.containsLotteryPromotion)
        XCTAssertTrue(reserveGiftLottery.containsLotteryPromotion)
        XCTAssertTrue(forwardedLottery.containsLotteryPromotion)
    }
    // MARK: - 9. 第二层异步动态反查与缓存命中
    func testPinnedLotteryDynamicLayerTwoAsyncVerificationAndCaching() async {
        BiliAPIClient.resetPinnedLotteryDynamicVerdictCacheForTesting()
        PinnedLotteryMockURLProtocol.reset()
        defer {
            BiliAPIClient.resetPinnedLotteryDynamicVerdictCacheForTesting()
            PinnedLotteryMockURLProtocol.reset()
        }

        PinnedLotteryMockURLProtocol.handler = { request in
            let url = try XCTUnwrap(request.url)
            let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "id" })?.value
            let body: String
            if id == "777001" || id == "777003" {
                body = """
                    {"code":0,"message":"0","data":{"item":{"id_str":"\(id ?? "777001")","type":"DYNAMIC_TYPE_WORD","modules":{"module_dynamic":{"desc":{"text":"福利","rich_text_nodes":[{"type":"RICH_TEXT_NODE_TYPE_LOTTERY","text":"点击参与"}]}}}}}}
                    """
            } else {
                body = """
                    {"code":0,"message":"0","data":{"item":{"id_str":"\(id ?? "0")","type":"DYNAMIC_TYPE_WORD","modules":{"module_dynamic":{"desc":{"text":"正常勘误说明"}}}}}}
                    """
            }
            let response = HTTPURLResponse(
                url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
            return (response, Data(body.utf8))
        }

        let suiteName = "CommentPhaseTwoEnhancementTests.Layer2.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [PinnedLotteryMockURLProtocol.self]
        let api = BiliAPIClient(
            session: URLSession(configuration: config), sessionStore: SessionStore(keychain: .inMemory(service: suiteName)),
            libraryStore: LibraryStore(userDefaults: defaults), homeRecommendDiagnosticsStore: .shared)

        let bareLotteryPinned = makeComment(
            rpid: 201, mid: 88, message: "看这里 https://www.bilibili.com/opus/777001", isPinned: true)
        let bareNormalPinned = makeComment(
            rpid: 202, mid: 88, message: "看这里 https://www.bilibili.com/opus/777002", isPinned: true)
        let shortLotteryPinned = makeComment(
            rpid: 203, mid: 88, message: "点这个链接 https://b23.tv/lotteryShort", isPinned: true)

        XCTAssertFalse(bareLotteryPinned.containsPinnedLotteryDynamic)
        XCTAssertNil(BiliAPIClient.cachedPinnedLotteryDynamicVerdict(for: bareLotteryPinned))

        let firstResult = await api.verifyPinnedCommentLinksToLotteryDynamic(bareLotteryPinned)
        XCTAssertTrue(firstResult)
        XCTAssertEqual(BiliAPIClient.cachedPinnedLotteryDynamicVerdict(for: bareLotteryPinned), true)
        let requestsAfterFirst = PinnedLotteryMockURLProtocol.requestCount(forID: "777001")
        XCTAssertEqual(requestsAfterFirst, 1)

        // Second check hits in-memory cache with 0 extra network requests
        let secondResult = await api.verifyPinnedCommentLinksToLotteryDynamic(bareLotteryPinned)
        XCTAssertTrue(secondResult)
        XCTAssertEqual(PinnedLotteryMockURLProtocol.requestCount(forID: "777001"), 1)

        // Normal erratum opus returns false and caches false
        let normalResult = await api.verifyPinnedCommentLinksToLotteryDynamic(bareNormalPinned)
        XCTAssertFalse(normalResult)
        XCTAssertEqual(BiliAPIClient.cachedPinnedLotteryDynamicVerdict(for: bareNormalPinned), false)

        // Short link resolves to dynamic ID 777001 (hits cached dynamic verdict)
        let shortResult = await api.verifyPinnedCommentLinksToLotteryDynamic(shortLotteryPinned) { _ in
            URL(string: "https://t.bilibili.com/777001")
        }
        XCTAssertTrue(shortResult)
        XCTAssertEqual(BiliAPIClient.cachedPinnedLotteryDynamicVerdict(for: shortLotteryPinned), true)

        // End-to-end VideoDetailViewModel Layer 2 async removal on bare opus lottery link
        let libraryStore = api.libraryStore
        libraryStore.setBlocksPinnedLotteryComments(true)
        let vm = VideoDetailViewModel(
            seedVideo: makeVideo(bvid: "BV1LotteryE2E", aid: 9002, ownerMID: 88), api: api, libraryStore: libraryStore,
            sessionStore: api.sessionStore, sponsorBlockService: SponsorBlockService())
        defer { vm.stopPlaybackForNavigation() }
        let e2ePinnedLottery = makeComment(
            rpid: 301, mid: 88, message: "看这里 https://www.bilibili.com/opus/777003", isPinned: true)
        let e2eNormalReply = makeComment(rpid: 302, mid: 99, message: "普通评论", isPinned: false)
        vm.applyLoadedCommentPage(
            CommentPage(replies: [e2eNormalReply], topReplies: [e2ePinnedLottery], cursor: nil), isInitialPage: true)
        XCTAssertEqual(vm.comments.map(\.rpid), [301, 302])
        for task in Array(vm.backgroundTasks.values) { await task.value }
        XCTAssertEqual(vm.comments.map(\.rpid), [302])
    }
    // MARK: - Helpers
    private func makeIsolatedAPI() -> (BiliAPIClient, UserDefaults, String) {
        let suiteName = "CommentPhaseTwoEnhancementTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let keychain = KeychainStore.inMemory(service: suiteName)
        let sessionStore = SessionStore(keychain: keychain)
        let libraryStore = LibraryStore(userDefaults: defaults)
        let api = BiliAPIClient(
            session: URLSession(configuration: .ephemeral), sessionStore: sessionStore, libraryStore: libraryStore,
            homeRecommendDiagnosticsStore: .shared)
        return (api, defaults, suiteName)
    }
    private func makeComment(
        rpid: Int, mid: Int, message: String, mentions: [BiliMention] = [], isPinned: Bool = false
    ) -> Comment {
        Comment(
            rpid: rpid, member: CommentMember(mid: String(mid), uname: "User\(mid)", avatar: nil),
            content: CommentContent(message: message, mentions: mentions), isPinned: isPinned)
    }
    private func makeVideo(bvid: String, aid: Int, ownerMID: Int) -> VideoItem {
        let json = """
            {
              "bvid": "\(bvid)",
              "aid": \(aid),
              "title": "测试视频",
              "owner": { "mid": \(ownerMID), "name": "测试UP", "face": "https://example.invalid/face.jpg" }
            }
            """
        return (try? JSONDecoder.bili.decode(VideoItem.self, from: Data(json.utf8)))!
    }
}

private final class PinnedLotteryMockURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) static var handler: (@Sendable (URLRequest) throws -> (HTTPURLResponse, Data))?
    nonisolated(unsafe) private static var countsByID: [String: Int] = [:]
    static func reset() {
        lock.withLock {
            handler = nil
            countsByID.removeAll()
        }
    }
    static func requestCount(forID id: String) -> Int {
        lock.withLock { countsByID[id] ?? 0 }
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        if let url = request.url,
            let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "id" })?.value
        {
            Self.lock.withLock { Self.countsByID[id, default: 0] += 1 }
        }
        guard let handler = Self.lock.withLock({ Self.handler }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }
    override func stopLoading() {}
}
