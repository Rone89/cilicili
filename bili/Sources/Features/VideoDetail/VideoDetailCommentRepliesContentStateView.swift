import SwiftUI

struct CommentRepliesContentStateView: View {
    @Environment(\.videoDetailStandardHorizontalInset) private var standardHorizontalInset
    let state: CommentRepliesContentState
    let snapshot: VideoDetailCommentThreadRepliesSnapshot
    let rootComment: Comment
    let highlightedReplyID: Int?
    @ObservedObject var treeCoordinator: CommentReplyTreeCoordinator
    let blockedAuthorMIDs: Set<Int>
    let loadMoreReplies: (Comment) async -> Void
    let loadFoldedReplies: (Comment) async -> Void
    let showDialog: (Comment) -> Void
    let actions: CommentRepliesContentStateActions

    init(
        state: CommentRepliesContentState,
        snapshot: VideoDetailCommentThreadRepliesSnapshot,
        rootComment: Comment,
        highlightedReplyID: Int? = nil,
        treeCoordinator: CommentReplyTreeCoordinator,
        blockedAuthorMIDs: Set<Int> = [],
        reloadReplies: @escaping (Comment) async -> Void,
        loadMoreReplies: @escaping (Comment) async -> Void,
        loadFoldedReplies: @escaping (Comment) async -> Void = { _ in },
        showDialog: @escaping (Comment) -> Void
    ) {
        self.state = state
        self.snapshot = snapshot
        self.rootComment = rootComment
        self.highlightedReplyID = highlightedReplyID
        self._treeCoordinator = ObservedObject(wrappedValue: treeCoordinator)
        self.blockedAuthorMIDs = blockedAuthorMIDs
        self.loadMoreReplies = loadMoreReplies
        self.loadFoldedReplies = loadFoldedReplies
        self.showDialog = showDialog
        actions = CommentRepliesContentStateActions(
            rootComment: rootComment,
            reloadReplies: reloadReplies
        )
    }

    var body: some View {
        let horizontalPadding = standardHorizontalInset

        switch state {
        case .loading:
            CommentLoadingSkeletonList()
                .padding(.horizontal, horizontalPadding)
                .padding(.vertical, 6)
        case .failed(let message):
            CommentErrorView(message: message, retry: actions.reloadRepliesAction)
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, 16)
        case .empty:
            EmptyStateView(
                title: "暂无回复",
                systemImage: "bubble.left.and.bubble.right",
                message: "这条评论还没有可展示的回复。"
            )
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, 16)
        case .loaded:
            CommentRepliesLoadedList(
                snapshot: snapshot,
                rootComment: rootComment,
                highlightedReplyID: highlightedReplyID,
                treeCoordinator: treeCoordinator,
                blockedAuthorMIDs: blockedAuthorMIDs,
                loadMoreReplies: loadMoreReplies,
                loadFoldedReplies: loadFoldedReplies,
                showDialog: showDialog,
                horizontalPadding: horizontalPadding
            )
        }
    }
}
