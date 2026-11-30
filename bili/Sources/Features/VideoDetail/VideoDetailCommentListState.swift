import Foundation

struct VideoDetailCommentListState {
    var comments: [Comment] = []
    var state: LoadingState = .idle
    var loadMoreState: LoadingState = .idle
    var didCompleteInitialLoad = false
    var selectedSort: CommentSort = .hot
    var cursor = ""
    var end = false
    var foldCard: CommentFoldCard?
    var isLoadingFoldedComments = false
    var pageLoadGeneration = 0
    var needsThreadReload = false
    var subjectControl: CommentSubjectControl?
    /// 评论分页最小间隔节流戳（视图层多路径触发时由数据层兜底）。
    var lastPageLoadStartedAt: CFTimeInterval = 0
}

extension VideoDetailViewModel {
    var comments: [Comment] {
        get { commentListState.comments }
        set {
            commentListState.comments = newValue
            commentsRenderStore.updateComments(newValue)
        }
    }

    var commentState: LoadingState {
        get { commentListState.state }
        set {
            commentListState.state = newValue
            commentsRenderStore.updateState(newValue)
        }
    }

    var commentLoadMoreState: LoadingState {
        get { commentListState.loadMoreState }
        set {
            commentListState.loadMoreState = newValue
            commentsRenderStore.updateLoadMoreState(newValue)
        }
    }

    var didCompleteInitialCommentLoad: Bool {
        get { commentListState.didCompleteInitialLoad }
        set {
            commentListState.didCompleteInitialLoad = newValue
            commentsRenderStore.updateDidCompleteInitialLoad(newValue)
        }
    }

    var selectedCommentSort: CommentSort {
        get { commentListState.selectedSort }
        set {
            commentListState.selectedSort = newValue
            commentsRenderStore.updateSelectedSort(newValue)
        }
    }

    var commentCursor: String {
        get { commentListState.cursor }
        set { commentListState.cursor = newValue }
    }

    var commentsEnd: Bool {
        get { commentListState.end }
        set {
            commentListState.end = newValue
            commentsRenderStore.updateHasMoreComments(!newValue)
        }
    }

    var commentFoldCard: CommentFoldCard? {
        get { commentListState.foldCard }
        set {
            commentListState.foldCard = newValue
            commentsRenderStore.updateFoldState(
                foldCard: newValue,
                isLoadingFoldedComments: commentListState.isLoadingFoldedComments
            )
        }
    }

    var isLoadingFoldedComments: Bool {
        get { commentListState.isLoadingFoldedComments }
        set {
            commentListState.isLoadingFoldedComments = newValue
            commentsRenderStore.updateFoldState(
                foldCard: commentListState.foldCard,
                isLoadingFoldedComments: newValue
            )
        }
    }

    var commentPageLoadGeneration: Int {
        get { commentListState.pageLoadGeneration }
        set { commentListState.pageLoadGeneration = newValue }
    }
}
