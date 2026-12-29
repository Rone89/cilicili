import UIKit
import XCTest

@testable import bili

final class BiliEmoteCacheBudgetTests: XCTestCase {
    func testRenderCostAccountsForTextAndAttachmentImages() {
        XCTAssertEqual(BiliEmoteCacheBudget.renderCost(textLength: 10, attachmentImageCost: 3_072), 3_392)
    }
    func testCacheBudgetsAreBoundedByCountAndDecodedBytes() {
        XCTAssertLessThanOrEqual(BiliEmoteCacheBudget.renderCountLimit, 480)
        XCTAssertLessThanOrEqual(BiliEmoteCacheBudget.renderCostLimit, 24 * 1024 * 1024)
        XCTAssertLessThanOrEqual(BiliEmoteCacheBudget.imageCountLimit, 160)
        XCTAssertLessThanOrEqual(BiliEmoteCacheBudget.imageCostLimit, 16 * 1024 * 1024)
    }

    private func makeBulkInlineEmotes(count: Int = 200) -> [String: BiliInlineEmote] {
        var emotes: [String: BiliInlineEmote] = [:]
        emotes.reserveCapacity(count + 2)
        emotes["[doge]"] = BiliInlineEmote(token: "[doge]", url: "https://example.com/doge.png")
        emotes["[笑哭]"] = BiliInlineEmote(token: "[笑哭]", url: "https://example.com/xiaoku.png")
        for index in 0..<count {
            let token = "[emote_\(index)]"
            emotes[token] = BiliInlineEmote(token: token, url: "https://example.com/emote_\(index).png")
        }
        return emotes
    }

    @MainActor func testRenderInputDropsAllInlineEmotesForPlainTextWithoutOpenBracket() {
        let emotes = makeBulkInlineEmotes()
        let input = BiliEmoteRenderInput(
            content: nil, inlineEmotes: emotes, plainText: "这是一段不含任何表情符号的纯文本私信",
            baseFont: UIFont.systemFont(ofSize: 15), textColor: .label, accentColor: .systemPink,
            leadingName: nil, leadingNameColor: .secondaryLabel, leadingNameFont: nil,
            emoteSize: 20, lineLimit: nil, lineSpacing: 0)
        XCTAssertTrue(input.inlineEmotes.isEmpty)
        XCTAssertTrue(input.isSimplePlainText)
        XCTAssertTrue(input.cacheKey.hasPrefix("P\u{1f}"))
    }

    @MainActor func testRenderInputKeepsOnlyMatchedInlineEmotesWhenBracketsPresent() {
        let emotes = makeBulkInlineEmotes()
        let input = BiliEmoteRenderInput(
            content: nil, inlineEmotes: emotes, plainText: "哈哈[doge]真不错[不存在]再加一个[笑哭]",
            baseFont: UIFont.systemFont(ofSize: 15), textColor: .label, accentColor: .systemPink,
            leadingName: nil, leadingNameColor: .secondaryLabel, leadingNameFont: nil,
            emoteSize: 20, lineLimit: nil, lineSpacing: 0)
        XCTAssertEqual(Set(input.inlineEmotes.keys), Set(["[doge]", "[笑哭]"]))
        XCTAssertFalse(input.isSimplePlainText)
        XCTAssertTrue(input.cacheKey.hasPrefix("R\u{1f}"))
    }

    @MainActor func testRenderInputFallsBackToPlainFastPathWhenBracketsMatchNoEmotes() {
        let emotes = makeBulkInlineEmotes()
        let input = BiliEmoteRenderInput(
            content: nil, inlineEmotes: emotes, plainText: "数组索引[0]和[1]不是表情",
            baseFont: UIFont.systemFont(ofSize: 15), textColor: .label, accentColor: .systemPink,
            leadingName: nil, leadingNameColor: .secondaryLabel, leadingNameFont: nil,
            emoteSize: 20, lineLimit: nil, lineSpacing: 0)
        XCTAssertTrue(input.inlineEmotes.isEmpty)
        XCTAssertTrue(input.isSimplePlainText)
        XCTAssertTrue(input.cacheKey.hasPrefix("P\u{1f}"))
    }

    @MainActor func testVideoDetailCommentsRenderStoreItemsRevisionMonotonicity() {
        let store = VideoDetailCommentsRenderStore()
        XCTAssertEqual(store.itemsRevision, 0)

        store.updateSnapshot { $0.loadMoreState = .loading }
        XCTAssertEqual(store.itemsRevision, 0)

        let c1 = Comment(rpid: 101, content: CommentContent(message: "第一条评论"))
        let c2 = Comment(rpid: 102, content: CommentContent(message: "第二条评论"))
        store.appendComments([c1])
        XCTAssertEqual(store.itemsRevision, 1)

        store.updateSnapshot {
            $0.loadMoreState = .idle
            $0.hasMoreComments = true
            $0.replyCountText = "128"
        }
        XCTAssertEqual(store.itemsRevision, 1)

        store.appendComments([c2])
        XCTAssertEqual(store.itemsRevision, 2)

        let updatedC1 = Comment(rpid: 101, content: CommentContent(message: "第一条评论（已更新）"))
        store.replaceComment(at: 0, with: updatedC1)
        XCTAssertEqual(store.itemsRevision, 3)

        let sameCommentsSnapshot = VideoDetailCommentsRenderSnapshot(
            comments: [updatedC1, c2], state: .loaded, loadMoreState: .failed("网络错误"),
            didCompleteInitialLoad: true, hasMoreComments: true)
        store.setSnapshot(sameCommentsSnapshot)
        XCTAssertEqual(store.itemsRevision, 3)

        let c3 = Comment(rpid: 103, content: CommentContent(message: "第三条评论"))
        let differentCommentsSnapshot = VideoDetailCommentsRenderSnapshot(
            comments: [updatedC1, c2, c3], state: .loaded, loadMoreState: .idle,
            didCompleteInitialLoad: true, hasMoreComments: false)
        store.setSnapshot(differentCommentsSnapshot)
        XCTAssertEqual(store.itemsRevision, 4)
    }
}
