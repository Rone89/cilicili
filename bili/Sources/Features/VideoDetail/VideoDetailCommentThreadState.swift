import Foundation

struct VideoDetailCommentThreadAnchor: Equatable {
    let contextKey: String
    let rootID: Int
}

struct VideoDetailCommentThreadState {
    var replyThreads: [Int: [Comment]] = [:]
    var replyThreadStates: [Int: LoadingState] = [:]
    var replyThreadPages: [Int: Int] = [:]
    var replyThreadOffsets: [Int: String] = [:]
    var replyThreadHasMore: [Int: Bool] = [:]
    var replyThreadSorts: [Int: CommentSort] = [:]
    var replyThreadFoldCards: [Int: CommentFoldCard] = [:]
    var replyThreadLoadingFoldIDs: Set<Int> = []
    var replyThreadLoadTokens: [Int: UUID] = [:]
    var dialogThreads: [String: [Comment]] = [:]
    var dialogThreadStates: [String: LoadingState] = [:]
    var dialogThreadOffsets: [String: String] = [:]
    var dialogThreadHasMore: [String: Bool] = [:]
    var dialogThreadLoadTokens: [String: UUID] = [:]
    var deepLinkAnchor: VideoDetailCommentThreadAnchor?
}

extension VideoDetailViewModel {
    var replyThreads: [Int: [Comment]] {
        get { commentThreadState.replyThreads }
        set {
            commentThreadState.replyThreads = newValue
            syncCommentThreadRenderStore()
        }
    }

    var replyThreadStates: [Int: LoadingState] {
        get { commentThreadState.replyThreadStates }
        set {
            commentThreadState.replyThreadStates = newValue
            syncCommentThreadRenderStore()
        }
    }

    var replyThreadPages: [Int: Int] {
        get { commentThreadState.replyThreadPages }
        set { commentThreadState.replyThreadPages = newValue }
    }

    var replyThreadOffsets: [Int: String] {
        get { commentThreadState.replyThreadOffsets }
        set { commentThreadState.replyThreadOffsets = newValue }
    }

    var replyThreadFoldCards: [Int: CommentFoldCard] {
        get { commentThreadState.replyThreadFoldCards }
        set {
            commentThreadState.replyThreadFoldCards = newValue
            syncCommentThreadRenderStore()
        }
    }

    var replyThreadLoadingFoldIDs: Set<Int> {
        get { commentThreadState.replyThreadLoadingFoldIDs }
        set {
            commentThreadState.replyThreadLoadingFoldIDs = newValue
            syncCommentThreadRenderStore()
        }
    }

    var replyThreadHasMore: [Int: Bool] {
        get { commentThreadState.replyThreadHasMore }
        set {
            commentThreadState.replyThreadHasMore = newValue
            syncCommentThreadRenderStore()
        }
    }

    var replyThreadSorts: [Int: CommentSort] {
        get { commentThreadState.replyThreadSorts }
        set {
            commentThreadState.replyThreadSorts = newValue
            syncCommentThreadRenderStore()
        }
    }

    var replyThreadLoadTokens: [Int: UUID] {
        get { commentThreadState.replyThreadLoadTokens }
        set { commentThreadState.replyThreadLoadTokens = newValue }
    }

    var dialogThreads: [String: [Comment]] {
        get { commentThreadState.dialogThreads }
        set {
            commentThreadState.dialogThreads = newValue
            syncCommentThreadRenderStore()
        }
    }

    var dialogThreadStates: [String: LoadingState] {
        get { commentThreadState.dialogThreadStates }
        set {
            commentThreadState.dialogThreadStates = newValue
            syncCommentThreadRenderStore()
        }
    }

    var dialogThreadOffsets: [String: String] {
        get { commentThreadState.dialogThreadOffsets }
        set { commentThreadState.dialogThreadOffsets = newValue }
    }

    var dialogThreadHasMore: [String: Bool] {
        get { commentThreadState.dialogThreadHasMore }
        set {
            commentThreadState.dialogThreadHasMore = newValue
            syncCommentThreadRenderStore()
        }
    }

    var dialogThreadLoadTokens: [String: UUID] {
        get { commentThreadState.dialogThreadLoadTokens }
        set { commentThreadState.dialogThreadLoadTokens = newValue }
    }
}
