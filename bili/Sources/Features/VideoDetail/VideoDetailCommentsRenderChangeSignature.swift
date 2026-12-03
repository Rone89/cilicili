import Foundation

nonisolated struct VideoDetailCommentsRenderChangeSignature: Equatable {
    let detailBVID: String?
    let detailReplyCount: Int?
    let commentsSignature: VideoDetailCommentListSignature
    let state, loadMoreState: LoadingState
    let selectedSort: CommentSort
    let didCompleteInitialLoad, hasMoreComments: Bool
    let foldCard: CommentFoldCard?
    let isLoadingFoldedComments: Bool
    let replyCountText: String?
}
