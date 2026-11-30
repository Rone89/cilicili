import XCTest
@testable import bili

final class VideoDetailCommentDeepLinkResolutionTests: XCTestCase {
    func testCursorPrefersOpaqueOffsetAndFallsBackToNumericNext() throws {
        let cursor = try JSONDecoder.bili.decode(CommentCursor.self, from: Data(#"{"next":2,"pagination_reply":{"next_offset":"CAEiAggC"}}"#.utf8))
        XCTAssertEqual(cursor.effectiveNext, "CAEiAggC")
        let fallback = try JSONDecoder.bili.decode(CommentCursor.self, from: Data(#"{"next":3,"next_offset":"  "}"#.utf8))
        XCTAssertEqual(fallback.effectiveNext, "3")
    }

    func testLocalDialogIncludesLoadedParent() throws {
        let parent = try JSONDecoder.bili.decode(Comment.self, from: Data(#"{"rpid":201,"parent":101}"#.utf8))
        let reply = try JSONDecoder.bili.decode(Comment.self, from: Data(#"{"rpid":202,"parent":201}"#.utf8))
        XCTAssertEqual(VideoDetailCommentThreadResolver.localDialogReplies(reply, siblings: [parent, reply]).map(\.id), [201, 202])
    }

    func testReplyPageUsesServerPaginationRatherThanVisibleReplyCount() throws {
        let page = try JSONDecoder.bili.decode(CommentPage.self, from: Data(#"{"page":{"num":1,"size":20,"count":21},"replies":[{"rpid":201}]}"#.utf8))
        XCTAssertTrue(page.hasMoreReplyPages(requestedPage: 1))
        XCTAssertFalse(page.hasMoreReplyPages(requestedPage: 2))
    }

    func testEmptyReplyPageIsTerminalEvenWithStaleServerCount() throws {
        let page = try JSONDecoder.bili.decode(CommentPage.self, from: Data(#"{"page":{"num":1,"size":20,"count":99},"replies":[]}"#.utf8))
        XCTAssertFalse(page.hasMoreReplyPages(requestedPage: 1))
    }

    func testLegacyReplyPageWithoutMetadataStopsOnShortPage() throws {
        let reply = try comment(id: 201)
        let short = CommentPage(replies: [reply], topReplies: nil, cursor: nil)
        XCTAssertFalse(short.hasMoreReplyPages(requestedPage: 1))
        let full = CommentPage(replies: Array(repeating: reply, count: 20), topReplies: nil, cursor: nil)
        XCTAssertTrue(full.hasMoreReplyPages(requestedPage: 1))
    }

    func testIncompletePageMetadataDoesNotBreakOtherCommentEndpoints() throws {
        let page = try JSONDecoder.bili.decode(CommentPage.self, from: Data(#"{"page":{"count":3},"replies":[{"rpid":201}]}"#.utf8))
        XCTAssertFalse(page.hasMoreReplyPages(requestedPage: 1))
    }

    func testTargetLookupSkipsExtraPagesWhenTheFirstPageAlreadyContainsTheReply() {
        XCTAssertEqual(
            VideoDetailCommentDeepLinkResolution.additionalPageNumbers(
                replyCount: 120,
                knownReplyIDs: [202],
                targetReplyID: 202
            ),
            []
        )
    }

    func testTargetLookupUsesBoundedFollowUpPages() {
        XCTAssertEqual(
            VideoDetailCommentDeepLinkResolution.additionalPageNumbers(
                replyCount: 60,
                knownReplyIDs: [101],
                targetReplyID: 202
            ),
            [2, 3]
        )
        XCTAssertEqual(
            VideoDetailCommentDeepLinkResolution.additionalPageNumbers(
                replyCount: 500,
                knownReplyIDs: [101],
                targetReplyID: 202
            ),
            Array(2...VideoDetailCommentDeepLinkResolution.maximumTargetSearchPages)
        )
    }

    func testFocusedReplyRequiresTheRequestedSecondaryReply() throws {
        let replies = [try comment(id: 202), try comment(id: 303)]

        XCTAssertEqual(
            VideoDetailCommentDeepLinkResolution.focusedReplyID(
                requestedReplyID: 202,
                rootID: 101,
                replies: replies
            ),
            202
        )
        XCTAssertNil(
            VideoDetailCommentDeepLinkResolution.focusedReplyID(
                requestedReplyID: 404,
                rootID: 101,
                replies: replies
            )
        )
        XCTAssertNil(
            VideoDetailCommentDeepLinkResolution.focusedReplyID(
                requestedReplyID: 101,
                rootID: 101,
                replies: replies
            )
        )
    }

    func testReplyAvailabilityKeepsTheThreadUntilAnEmptyPageIsReached() {
        XCTAssertTrue(
            VideoDetailCommentDeepLinkResolution.hasMoreReplies(
                replyCount: 42,
                loadedReplyCount: 20,
                reachedEmptyPage: false
            )
        )
        XCTAssertFalse(
            VideoDetailCommentDeepLinkResolution.hasMoreReplies(
                replyCount: 42,
                loadedReplyCount: 20,
                reachedEmptyPage: true
            )
        )
        XCTAssertFalse(
            VideoDetailCommentDeepLinkResolution.hasMoreReplies(
                replyCount: 20,
                loadedReplyCount: 20,
                reachedEmptyPage: false
            )
        )
    }

    func testCommentThreadPaginationPolicyStopsOnServerTotalStagnantOffsetOrZeroGrowth() throws {
        let reply = try comment(id: 201)
        let rootWith3 = try JSONDecoder.bili.decode(Comment.self, from: Data(#"{"rpid":101,"rcount":3}"#.utf8))
        let rootWith10 = try JSONDecoder.bili.decode(Comment.self, from: Data(#"{"rpid":101,"rcount":10}"#.utf8))

        // 1. Server total reached -> false even if cursor says non-empty & isEnd == false
        let totalReachedPage = CommentPage(
            replies: [reply],
            topReplies: nil,
            root: rootWith3,
            cursor: CommentCursor(next: nil, nextOffset: "next-1", isEnd: false)
        )
        XCTAssertFalse(
            CommentThreadPaginationPolicy.hasMoreReplies(
                page: totalReachedPage,
                requestedPage: 1,
                requestOffset: nil,
                reset: true,
                existingCount: 0,
                mergedCount: 3
            )
        )

        // 2. Empty page -> false
        let emptyPage = CommentPage(
            replies: [],
            topReplies: nil,
            root: rootWith10,
            cursor: CommentCursor(next: nil, nextOffset: "next-1", isEnd: false)
        )
        XCTAssertFalse(
            CommentThreadPaginationPolicy.hasMoreReplies(
                page: emptyPage,
                requestedPage: 1,
                requestOffset: nil,
                reset: true,
                existingCount: 0,
                mergedCount: 2
            )
        )

        // 3. Zero new replies when loading more (!reset) -> false
        let advancingPage = CommentPage(
            replies: [reply],
            topReplies: nil,
            root: rootWith10,
            cursor: CommentCursor(next: nil, nextOffset: "next-2", isEnd: false)
        )
        XCTAssertFalse(
            CommentThreadPaginationPolicy.hasMoreReplies(
                page: advancingPage,
                requestedPage: 2,
                requestOffset: "next-1",
                reset: false,
                existingCount: 4,
                mergedCount: 4
            )
        )

        // 4. Stagnant cursor offset (nextOffset == requestOffset) -> false
        XCTAssertFalse(
            CommentThreadPaginationPolicy.hasMoreReplies(
                page: advancingPage,
                requestedPage: 2,
                requestOffset: "next-2",
                reset: false,
                existingCount: 4,
                mergedCount: 5
            )
        )

        // 5. Normal advancing page below server total -> true
        XCTAssertTrue(
            CommentThreadPaginationPolicy.hasMoreReplies(
                page: advancingPage,
                requestedPage: 2,
                requestOffset: "next-1",
                reset: false,
                existingCount: 4,
                mergedCount: 5
            )
        )

        // Dialog pagination policy
        XCTAssertFalse(
            CommentThreadPaginationPolicy.hasMoreDialogReplies(
                page: emptyPage,
                requestOffset: nil,
                reset: true,
                existingCount: 0,
                mergedCount: 0
            )
        )
        XCTAssertFalse(
            CommentThreadPaginationPolicy.hasMoreDialogReplies(
                page: advancingPage,
                requestOffset: "next-2",
                reset: false,
                existingCount: 2,
                mergedCount: 3
            )
        )
        XCTAssertFalse(
            CommentThreadPaginationPolicy.hasMoreDialogReplies(
                page: advancingPage,
                requestOffset: "next-1",
                reset: false,
                existingCount: 3,
                mergedCount: 3
            )
        )
        XCTAssertTrue(
            CommentThreadPaginationPolicy.hasMoreDialogReplies(
                page: advancingPage,
                requestOffset: "next-1",
                reset: false,
                existingCount: 2,
                mergedCount: 3
            )
        )
    }

    private func comment(id: Int) throws -> Comment {
        try JSONDecoder().decode(
            Comment.self,
            from: Data(
                """
                {
                  "rpid": \(id),
                  "root": 101,
                  "member": { "uname": "回复者" },
                  "content": { "message": "回复内容" }
                }
                """.utf8
            )
        )
    }
}
