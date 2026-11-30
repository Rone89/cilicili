import Foundation
import UIKit
import XCTest

@testable import bili

@MainActor
final class CommentPhaseTwoEnhancementTests: XCTestCase {

    // MARK: - 1. 评论过滤策略（关键词/正则、纯@、@数量限制、作者黑名单）

    func testCommentFilterPolicyFiltersKeywordsRegexAtOnlyAtLimitAndBlacklist() {
        let policy = BiliCommentFilterPolicy(
            blocksGoodsComments: true,
            blocksAtOnlyComments: true,
            blockedAtMentionLimit: 3,
            blockedKeywords: ["广告词", #"/代\s*练/"#],
            blockedAuthorMIDs: [999]
        )

        let normal = makeComment(rpid: 1, mid: 10, message: "视频做得很棒 01:23")
        let goods = Comment(
            rpid: 2,
            member: CommentMember(mid: "11", uname: "带货君", avatar: nil),
            content: CommentContent(message: "看商品", hasGoodsMetadata: true)
        )
        let keywordHit = makeComment(rpid: 3, mid: 12, message: "这是包含广告词的评论")
        let regexHit = makeComment(rpid: 4, mid: 13, message: "承接各种 代 练 服务")
        let blacklisted = makeComment(rpid: 5, mid: 999, message: "黑名单用户发言")
        let makeMentions: ([(String, Int)]) -> [BiliMention] = { pairs in
            pairs.compactMap { BiliMention(text: $0.0, mid: $0.1) }
        }
        let atOnlyRoot = makeComment(
            rpid: 6,
            mid: 14,
            message: "@好友A @好友B ",
            mentions: makeMentions([("好友A", 201), ("好友B", 202)])
        )
        let atOnlyReply = Comment(
            rpid: 7,
            rootID: 1,
            parentID: 50,
            member: CommentMember(mid: "15", uname: "用户15", avatar: nil),
            content: CommentContent(
                message: "回复 @原回复者 : @好友C",
                mentions: makeMentions([("原回复者", 300), ("好友C", 301)])
            )
        )
        let normalWithMention = makeComment(
            rpid: 8,
            mid: 16,
            message: "@好友A 快来看这段",
            mentions: makeMentions([("好友A", 201)])
        )
        let excessiveMentions = makeComment(
            rpid: 9,
            mid: 17,
            message: "快来看 @A @B @C",
            mentions: makeMentions([("A", 401), ("B", 402), ("C", 403)])
        )

        let filtered = policy.filter([
            normal,
            goods,
            keywordHit,
            regexHit,
            blacklisted,
            atOnlyRoot,
            atOnlyReply,
            normalWithMention,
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
            store.resolvedState(for: comment, key: key),
            CommentLikeDisplayState(isLiked: false, likeCount: 9)
        )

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
            seedVideo: seed,
            api: api,
            libraryStore: api.libraryStore,
            sessionStore: api.sessionStore,
            sponsorBlockService: SponsorBlockService()
        )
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

        let dynVM = DynamicCommentsViewModel(
            commentOID: "888",
            commentType: 17,
            replyCount: 2,
            api: api
        )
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

    // MARK: - Helpers

    private func makeIsolatedAPI() -> (BiliAPIClient, UserDefaults, String) {
        let suiteName = "CommentPhaseTwoEnhancementTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let keychain = KeychainStore.inMemory(service: suiteName)
        let sessionStore = SessionStore(keychain: keychain)
        let libraryStore = LibraryStore(userDefaults: defaults)
        let api = BiliAPIClient(
            session: URLSession(configuration: .ephemeral),
            sessionStore: sessionStore,
            libraryStore: libraryStore,
            homeRecommendDiagnosticsStore: .shared
        )
        return (api, defaults, suiteName)
    }

    private func makeComment(
        rpid: Int,
        mid: Int,
        message: String,
        mentions: [BiliMention] = []
    ) -> Comment {
        Comment(
            rpid: rpid,
            member: CommentMember(mid: String(mid), uname: "User\(mid)", avatar: nil),
            content: CommentContent(message: message, mentions: mentions)
        )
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
