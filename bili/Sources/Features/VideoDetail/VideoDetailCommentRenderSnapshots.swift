import Foundation

struct VideoDetailCommentsRenderSnapshot: Equatable {
    var detail: VideoItem?
    var comments: [Comment]
    var commentItems: [VideoDetailCommentDisplayItem]
    var state: LoadingState
    var loadMoreState: LoadingState
    var selectedSort: CommentSort
    var didCompleteInitialLoad: Bool
    var hasMoreComments: Bool
    var foldCard: CommentFoldCard?
    var isLoadingFoldedComments: Bool
    var replyCountText: String?
    private(set) var commentsSignature: VideoDetailCommentListSignature

    init(
        detail: VideoItem? = nil,
        comments: [Comment] = [],
        state: LoadingState = .idle,
        loadMoreState: LoadingState = .idle,
        selectedSort: CommentSort = .hot,
        didCompleteInitialLoad: Bool = false,
        hasMoreComments: Bool = false,
        foldCard: CommentFoldCard? = nil,
        isLoadingFoldedComments: Bool = false,
        replyCountText: String? = nil
    ) {
        self.detail = detail
        self.comments = comments
        self.commentItems = VideoDetailCommentRenderSnapshotFactory.makeCommentItems(comments)
        self.commentsSignature = VideoDetailCommentListSignature(comments)
        self.state = state
        self.loadMoreState = loadMoreState
        self.selectedSort = selectedSort
        self.didCompleteInitialLoad = didCompleteInitialLoad
        self.hasMoreComments = hasMoreComments
        self.foldCard = foldCard
        self.isLoadingFoldedComments = isLoadingFoldedComments
        self.replyCountText = replyCountText ?? VideoDetailCommentRenderSnapshotFactory.makeReplyCountText(detail: detail)
    }

    var changeSignature: VideoDetailCommentsRenderChangeSignature {
        VideoDetailCommentsRenderChangeSignature(
            detailBVID: detail?.bvid,
            detailReplyCount: detail?.stat?.reply,
            commentsSignature: commentsSignature,
            state: state,
            loadMoreState: loadMoreState,
            selectedSort: selectedSort,
            didCompleteInitialLoad: didCompleteInitialLoad,
            hasMoreComments: hasMoreComments,
            foldCard: foldCard,
            isLoadingFoldedComments: isLoadingFoldedComments,
            replyCountText: replyCountText
        )
    }

    mutating func setComments(_ newComments: [Comment]) {
        guard !comments.isEmpty else {
            comments = newComments
            commentItems = VideoDetailCommentRenderSnapshotFactory.makeCommentItems(newComments)
            commentsSignature = VideoDetailCommentListSignature(newComments)
            return
        }
        var oldIndexByID: [Int: Int] = [:]
        oldIndexByID.reserveCapacity(comments.count)
        for (index, item) in comments.enumerated() where oldIndexByID[item.id] == nil {
            oldIndexByID[item.id] = index
        }
        var updatedDisplayItems: [VideoDetailCommentDisplayItem] = []
        var updatedSignatures: [VideoDetailCommentSignature] = []
        updatedDisplayItems.reserveCapacity(newComments.count)
        updatedSignatures.reserveCapacity(newComments.count)
        let hasMatchingArrays = commentItems.count == comments.count && commentsSignature.items.count == comments.count
        for comment in newComments {
            if hasMatchingArrays,
               let oldIndex = oldIndexByID[comment.id],
               comments[oldIndex] == comment {
                updatedDisplayItems.append(commentItems[oldIndex])
                updatedSignatures.append(commentsSignature.items[oldIndex])
            } else {
                updatedDisplayItems.append(VideoDetailCommentDisplayItem(comment: comment))
                updatedSignatures.append(VideoDetailCommentSignature(comment))
            }
        }
        comments = newComments
        commentItems = updatedDisplayItems
        commentsSignature = VideoDetailCommentListSignature(items: updatedSignatures)
    }

    mutating func appendComments(_ newComments: [Comment]) {
        guard !newComments.isEmpty else { return }
        comments.append(contentsOf: newComments)
        commentItems.append(contentsOf: VideoDetailCommentRenderSnapshotFactory.makeCommentItems(newComments))
        commentsSignature.append(newComments)
    }

    mutating func replaceComment(at index: Int, with comment: Comment) {
        guard comments.indices.contains(index),
              commentItems.indices.contains(index),
              commentsSignature.items.indices.contains(index)
        else { return }
        comments[index] = comment
        commentItems[index] = VideoDetailCommentDisplayItem(comment: comment)
        commentsSignature.replace(at: index, with: comment)
    }

    static func makeCommentItems(_ comments: [Comment]) -> [VideoDetailCommentDisplayItem] {
        VideoDetailCommentRenderSnapshotFactory.makeCommentItems(comments)
    }

    static func makeReplyCountText(detail: VideoItem?) -> String? {
        VideoDetailCommentRenderSnapshotFactory.makeReplyCountText(detail: detail)
    }
}
