import Combine
import SwiftUI
import UIKit
import XCTest

@testable import bili

@MainActor
final class CommentPhaseOneEnhancementTests: XCTestCase {

    // MARK: - 1. 时间戳空降与裸 BV/av/cv 识别

    func testTimestampExtractorMatchesValidTimesAndRejectsInvalidOrOutOfRange() {
        let text = "空降 00:00、01:23、02：45、1:05:10，无效 01:65、1:62:00、99:00，端口 :8080"
        let matches = BiliCommentTimestampExtractor.matches(in: text, maxDurationSeconds: 4000)

        XCTAssertEqual(matches.map(\.normalizedLabel), ["00:00", "01:23", "02:45", "1:05:10"])
        XCTAssertEqual(matches.map(\.seconds), [0, 83, 165, 3910])

        let shortMatches = BiliCommentTimestampExtractor.matches(in: text, maxDurationSeconds: 100)
        XCTAssertEqual(shortMatches.map(\.normalizedLabel), ["00:00", "01:23"])
    }

    func testTimestampLinkRoundTripAndInlineAttributedRendering() throws {
        let attributed = BiliMentionTextRenderer.inlineAttributedString(
            for: "名场面 01：23 还有 BV1xx411c7mD 和 cv12345，链接 https://example.com:8080/01:10",
            baseColor: .label,
            font: .preferredFont(forTextStyle: .subheadline),
            mentions: [],
            timestampDurationLimitSeconds: 300
        )

        var foundLinks: [(text: String, url: URL)] = []
        attributed.enumerateAttribute(
            .biliMentionURL,
            in: NSRange(location: 0, length: attributed.length)
        ) { value, range, _ in
            guard let url = value as? URL else { return }
            let segment = (attributed.string as NSString).substring(with: range)
            foundLinks.append((segment, url))
        }

        let timestampEntry = try XCTUnwrap(foundLinks.first(where: { $0.text == "01:23" }))
        let parsed = try XCTUnwrap(BiliCommentTimestampExtractor.parseLinkURL(timestampEntry.url))
        XCTAssertEqual(parsed.seconds, 83)
        XCTAssertEqual(parsed.label, "01:23")

        let bvEntry = try XCTUnwrap(foundLinks.first(where: { $0.text == "BV1xx411c7mD" }))
        XCTAssertEqual(bvEntry.url.absoluteString, "https://www.bilibili.com/video/BV1xx411c7mD")

        let cvEntry = try XCTUnwrap(foundLinks.first(where: { $0.text == "cv12345" }))
        XCTAssertEqual(cvEntry.url.absoluteString, "https://www.bilibili.com/read/cv12345")

        // URL 内部不应被拆分成时间戳
        XCTAssertFalse(foundLinks.contains(where: { $0.text == "01:10" }))
    }

    func testTimestampNotHighlightedWhenVideoDurationAbsent() {
        let attributed = BiliMentionTextRenderer.inlineAttributedString(
            for: "动态里的 01:23 不应高亮",
            baseColor: .label,
            font: .preferredFont(forTextStyle: .subheadline),
            mentions: [],
            timestampDurationLimitSeconds: nil
        )

        var hasLink = false
        attributed.enumerateAttribute(
            .biliMentionURL,
            in: NSRange(location: 0, length: attributed.length)
        ) { value, _, _ in
            if value != nil { hasLink = true }
        }
        XCTAssertFalse(hasLink)
    }

    // MARK: - 2. 评论点赞状态跨复用与跨弹窗覆盖层

    func testCommentLikeStateStorePersistsAcrossStaleCommentReuseAndIsolatesAccounts() {
        let store = CommentLikeStateStore()
        let staleComment = Comment(rpid: 1001, like: 10, likeState: 0)
        let keyA = CommentLikeEntryKey(accountScope: "100", oid: "999", type: 1, rpid: 1001)
        let keyB = CommentLikeEntryKey(accountScope: "200", oid: "999", type: 1, rpid: 1001)

        XCTAssertEqual(
            store.resolvedState(for: staleComment, key: keyA),
            CommentLikeDisplayState(isLiked: false, likeCount: 10)
        )

        var received: [(CommentLikeEntryKey, CommentLikeDisplayState)] = []
        let cancellable = store.didChange.sink { received.append(($0.key, $0.state)) }
        defer { cancellable.cancel() }

        let likedState = CommentLikeDisplayState(isLiked: true, likeCount: 11)
        store.setOverride(likedState, for: keyA)

        // cell 复用重用旧 Comment 快照时仍返回最新已赞态
        XCTAssertEqual(store.resolvedState(for: staleComment, key: keyA), likedState)
        // 另一账号隔离，不受影响
        XCTAssertEqual(
            store.resolvedState(for: staleComment, key: keyB),
            CommentLikeDisplayState(isLiked: false, likeCount: 10)
        )
        XCTAssertEqual(received.count, 1)
        XCTAssertEqual(received.first?.0, keyA)
        XCTAssertEqual(received.first?.1, likedState)

        XCTAssertTrue(store.beginMutation(for: keyA))
        XCTAssertFalse(store.beginMutation(for: keyA))
        store.endMutation(for: keyA)
        XCTAssertTrue(store.beginMutation(for: keyA))
    }

    // MARK: - 3. 表情面板颜文字直接插入纯文本

    func testInsertPlainTextInsertsKaomojiAsEditableTextAtCursor() {
        var draft = RichCommentDraft(elements: [.text("不错 ")])
        let coordinator = RichCommentTextView.Coordinator(
            draft: Binding(get: { draft }, set: { draft = $0 }),
            onFocusChange: { _ in },
            onHeightChange: { _ in }
        )
        let editor = RichCommentUIKitTextView()
        coordinator.applyIfNeeded(draft: draft, to: editor, emotes: [])
        editor.selectedRange = NSRange(location: editor.text.utf16.count, length: 0)

        coordinator.insertPlainText("(⌒▽⌒)", into: editor)

        XCTAssertEqual(draft.serializedMessage, "不错 (⌒▽⌒)")
        XCTAssertFalse(draft.containsEmote)
        XCTAssertEqual(editor.text, "不错 (⌒▽⌒)")
    }

    // MARK: - 4. 发评乐观插入（视频与动态）

    func testVideoDetailOptimisticInsertionPlacesRootAfterPinnedAndUpdatesSubReplies() {
        let sessionStore = SessionStore()
        let libraryStore = LibraryStore()
        let session = URLSession(configuration: .ephemeral)
        let api = BiliAPIClient(
            session: session,
            sessionStore: sessionStore,
            libraryStore: libraryStore,
            homeRecommendDiagnosticsStore: .shared
        )
        let detail = VideoItem(
            bvid: "BV1test12345",
            aid: 12345,
            title: "测试视频",
            pic: nil,
            desc: nil,
            duration: 180,
            pubdate: nil,
            owner: nil,
            stat: VideoStat(view: 10, reply: 2, like: 1, coin: 0, favorite: 0),
            cid: 1001,
            pages: nil,
            dimension: nil
        )
        let viewModel = VideoDetailViewModel(
            seedVideo: detail,
            api: api,
            libraryStore: libraryStore,
            sessionStore: sessionStore,
            sponsorBlockService: SponsorBlockService(session: session)
        )

        let pinned = Comment(rpid: 1, content: CommentContent(message: "置顶"), isPinned: true)
        let existing = Comment(rpid: 2, content: CommentContent(message: "原有热评"), replyCount: 1)
        viewModel.comments = [pinned, existing]

        let newRoot = Comment(rpid: 3, content: CommentContent(message: "刚发的主评"))
        viewModel.insertSubmittedComment(newRoot, target: .dynamic)

        XCTAssertEqual(viewModel.comments.map(\.id), [1, 3, 2])
        XCTAssertEqual(viewModel.commentState, .loaded)

        // 模拟已打开的楼中楼与对话缓存，回复楼中楼内已有评论后精准插入父评后并更新主评计数
        let existingSub = Comment(rpid: 21, rootID: 2, parentID: 2, dialogID: 21, content: CommentContent(message: "一楼回复"))
        viewModel.replyThreads[2] = [existingSub]
        let dialogKey = viewModel.dialogKey(root: existing, reply: existingSub)
        viewModel.dialogThreads[dialogKey] = [existingSub]

        let newSub = Comment(rpid: 22, rootID: 2, parentID: 21, dialogID: 21, content: CommentContent(message: "追评"))
        viewModel.insertSubmittedComment(newSub, target: .reply(root: existing, parent: existingSub))

        XCTAssertEqual(viewModel.replyThreads[2]?.map(\.id), [21, 22])
        XCTAssertEqual(viewModel.dialogThreads[dialogKey]?.map(\.id), [21, 22])
        let updatedRoot = viewModel.comments.first(where: { $0.id == 2 })
        XCTAssertEqual(updatedRoot?.replyCount, 2)
        XCTAssertEqual(updatedRoot?.replies?.first?.id, 22)
    }

    func testDynamicCommentsOptimisticInsertionUpdatesRootCountAndReplyStore() {
        let sessionStore = SessionStore()
        let libraryStore = LibraryStore()
        let api = BiliAPIClient(
            session: URLSession(configuration: .ephemeral),
            sessionStore: sessionStore,
            libraryStore: libraryStore,
            homeRecommendDiagnosticsStore: .shared
        )
        let viewModel = DynamicCommentsViewModel(commentOID: "555", commentType: 17, replyCount: 5, api: api)

        let root = Comment(rpid: 10, content: CommentContent(message: "动态主评"), replyCount: 0)
        viewModel.insertSubmittedComment(root, target: .dynamic)

        XCTAssertEqual(viewModel.comments.map(\.id), [10])
        XCTAssertEqual(viewModel.displayedReplyCount, 6)

        let sub = Comment(rpid: 11, rootID: 10, parentID: 10, dialogID: 11, content: CommentContent(message: "动态子评"))
        viewModel.insertSubmittedComment(sub, target: .reply(root: root, parent: root))

        XCTAssertEqual(viewModel.displayedReplyCount, 7)
        XCTAssertEqual(viewModel.comments.first?.replyCount, 1)
        XCTAssertEqual(viewModel.replyStore.replies(for: root).map(\.id), [11])
    }

    func testCommentsSectionContentStateResolvesEmptyReloadPromptAndFailed() {
        let store = VideoDetailCommentsRenderStore()
        XCTAssertEqual(
            CommentsSectionContentState(store: store, shouldShowLoadingPlaceholder: true),
            .loading
        )

        store.updateSnapshot { snapshot in
            snapshot.state = .loaded
            snapshot.didCompleteInitialLoad = true
            snapshot.hasMoreComments = false
        }
        XCTAssertEqual(
            CommentsSectionContentState(
                store: store,
                shouldShowLoadingPlaceholder: store.state.isLoading || (store.state == .idle && !store.didCompleteInitialLoad)
            ),
            .empty
        )

        store.updateSnapshot { snapshot in
            snapshot.hasMoreComments = true
        }
        XCTAssertEqual(
            CommentsSectionContentState(
                store: store,
                shouldShowLoadingPlaceholder: store.state.isLoading || (store.state == .idle && !store.didCompleteInitialLoad)
            ),
            .reloadPrompt
        )

        store.updateSnapshot { snapshot in
            snapshot.state = .failed("网络超时")
            snapshot.hasMoreComments = false
        }
        XCTAssertEqual(
            CommentsSectionContentState(
                store: store,
                shouldShowLoadingPlaceholder: store.state.isLoading || (store.state == .idle && !store.didCompleteInitialLoad)
            ),
            .failed("网络超时")
        )
    }
}
