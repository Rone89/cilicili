import Foundation

struct VideoDetailCommentThreadRepliesSnapshot: Equatable {
    let state: LoadingState
    let replies: [Comment]
    let replyDisplays: [VideoDetailCommentReplyDisplayItem]
    let hasMoreReplies: Bool
    let foldCard: CommentFoldCard?
    let isLoadingFoldedReplies: Bool

    var hasLoadedReplies: Bool {
        !replies.isEmpty
    }
}

struct VideoDetailCommentThreadDialogSnapshot: Equatable {
    let state: LoadingState
    let items: [VideoDetailCommentDialogDisplayItem]
    let hasMore: Bool
}

struct VideoDetailCommentThreadRenderSnapshot: Equatable {
    var replyThreads: [Int: [Comment]]
    var replyThreadStates: [Int: LoadingState]
    var replyThreadHasMore: [Int: Bool]
    var replyThreadSorts: [Int: CommentSort]
    var replyThreadFoldCards: [Int: CommentFoldCard]
    var replyThreadLoadingFoldIDs: Set<Int>
    var dialogThreads: [String: [Comment]]
    var dialogThreadStates: [String: LoadingState]
    var dialogThreadHasMore: [String: Bool]

    init(
        replyThreads: [Int: [Comment]] = [:],
        replyThreadStates: [Int: LoadingState] = [:],
        replyThreadHasMore: [Int: Bool] = [:],
        replyThreadSorts: [Int: CommentSort] = [:],
        replyThreadFoldCards: [Int: CommentFoldCard] = [:],
        replyThreadLoadingFoldIDs: Set<Int> = [],
        dialogThreads: [String: [Comment]] = [:],
        dialogThreadStates: [String: LoadingState] = [:],
        dialogThreadHasMore: [String: Bool] = [:]
    ) {
        self.replyThreads = replyThreads
        self.replyThreadStates = replyThreadStates
        self.replyThreadHasMore = replyThreadHasMore
        self.replyThreadSorts = replyThreadSorts
        self.replyThreadFoldCards = replyThreadFoldCards
        self.replyThreadLoadingFoldIDs = replyThreadLoadingFoldIDs
        self.dialogThreads = dialogThreads
        self.dialogThreadStates = dialogThreadStates
        self.dialogThreadHasMore = dialogThreadHasMore
    }

    var changeSignature: VideoDetailCommentThreadRenderChangeSignature {
        VideoDetailCommentThreadRenderChangeSignature(
            replyThreads: replyThreads.mapValues(VideoDetailCommentListSignature.init),
            replyThreadStates: replyThreadStates,
            replyThreadHasMore: replyThreadHasMore,
            replyThreadSorts: replyThreadSorts,
            replyThreadFoldCards: replyThreadFoldCards,
            replyThreadLoadingFoldIDs: replyThreadLoadingFoldIDs,
            dialogThreads: dialogThreads.mapValues(VideoDetailCommentListSignature.init),
            dialogThreadStates: dialogThreadStates,
            dialogThreadHasMore: dialogThreadHasMore
        )
    }
}

nonisolated struct VideoDetailCommentThreadRenderChangeSignature: Equatable {
    let replyThreads: [Int: VideoDetailCommentListSignature]
    let replyThreadStates: [Int: LoadingState]
    let replyThreadHasMore: [Int: Bool]
    let replyThreadSorts: [Int: CommentSort]
    let replyThreadFoldCards: [Int: CommentFoldCard]
    let replyThreadLoadingFoldIDs: Set<Int>
    let dialogThreads: [String: VideoDetailCommentListSignature]
    let dialogThreadStates: [String: LoadingState]
    let dialogThreadHasMore: [String: Bool]
}
