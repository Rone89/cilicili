import Combine
import Foundation

@MainActor
extension VideoDetailCommentsRenderStore {
    func update(
        detail: VideoItem,
        comments: [Comment],
        state: LoadingState,
        loadMoreState: LoadingState,
        selectedSort: CommentSort,
        didCompleteInitialLoad: Bool,
        hasMoreComments: Bool,
        foldCard: CommentFoldCard? = nil,
        isLoadingFoldedComments: Bool = false
    ) {
        setSnapshot(
            VideoDetailCommentsRenderSnapshot(
                detail: detail,
                comments: comments,
                state: state,
                loadMoreState: loadMoreState,
                selectedSort: selectedSort,
                didCompleteInitialLoad: didCompleteInitialLoad,
                hasMoreComments: hasMoreComments,
                foldCard: foldCard,
                isLoadingFoldedComments: isLoadingFoldedComments
            )
        )
    }

    func updateDetail(_ detail: VideoItem) {
        updateSnapshot {
            $0.detail = detail
            $0.replyCountText = VideoDetailCommentsRenderSnapshot.makeReplyCountText(detail: detail)
        }
    }

    func updateComments(_ comments: [Comment]) {
        updateSnapshot { $0.setComments(comments) }
    }

    func appendComments(_ newComments: [Comment]) {
        guard !newComments.isEmpty else { return }
        updateSnapshot { $0.appendComments(newComments) }
    }

    func replaceComment(at index: Int, with comment: Comment) {
        updateSnapshot { $0.replaceComment(at: index, with: comment) }
    }

    func updateFoldState(foldCard: CommentFoldCard?, isLoadingFoldedComments: Bool) {
        updateSnapshot {
            $0.foldCard = foldCard
            $0.isLoadingFoldedComments = isLoadingFoldedComments
        }
    }
}
