import SwiftUI

struct CommentRepliesContent: View {
    let rootComment: Comment
    @ObservedObject var store: VideoDetailCommentThreadRenderStore
    let highlightedReplyID: Int?
    @ObservedObject var treeCoordinator: CommentReplyTreeCoordinator
    let blockedAuthorMIDs: Set<Int>
    let reloadReplies: (Comment) async -> Void
    let loadMoreReplies: (Comment) async -> Void
    let loadFoldedReplies: (Comment) async -> Void
    let showDialog: (Comment) -> Void

    init(
        rootComment: Comment,
        store: VideoDetailCommentThreadRenderStore,
        highlightedReplyID: Int? = nil,
        treeCoordinator: CommentReplyTreeCoordinator,
        blockedAuthorMIDs: Set<Int> = [],
        reloadReplies: @escaping (Comment) async -> Void,
        loadMoreReplies: @escaping (Comment) async -> Void,
        loadFoldedReplies: @escaping (Comment) async -> Void = { _ in },
        showDialog: @escaping (Comment) -> Void
    ) {
        self.rootComment = rootComment
        self.store = store
        self.highlightedReplyID = highlightedReplyID
        self._treeCoordinator = ObservedObject(wrappedValue: treeCoordinator)
        self.blockedAuthorMIDs = blockedAuthorMIDs
        self.reloadReplies = reloadReplies
        self.loadMoreReplies = loadMoreReplies
        self.loadFoldedReplies = loadFoldedReplies
        self.showDialog = showDialog
    }

    var body: some View {
        let snapshot = store.repliesSnapshot(for: rootComment)

        CommentRepliesContentStateView(
            state: CommentRepliesContentState(snapshot: snapshot),
            snapshot: snapshot,
            rootComment: rootComment,
            highlightedReplyID: highlightedReplyID,
            treeCoordinator: treeCoordinator,
            blockedAuthorMIDs: blockedAuthorMIDs,
            reloadReplies: reloadReplies,
            loadMoreReplies: loadMoreReplies,
            loadFoldedReplies: loadFoldedReplies,
            showDialog: showDialog
        )
    }
}
