import SwiftUI

struct CommentDialogContent: View {
    let rootComment: Comment
    let focusReply: Comment
    @ObservedObject var store: VideoDetailCommentThreadRenderStore
    let reloadDialog: (Comment, Comment) async -> Void
    let loadMoreDialog: (Comment, Comment) async -> Void

    init(
        rootComment: Comment,
        focusReply: Comment,
        store: VideoDetailCommentThreadRenderStore,
        reloadDialog: @escaping (Comment, Comment) async -> Void,
        loadMoreDialog: @escaping (Comment, Comment) async -> Void = { _, _ in }
    ) {
        self.rootComment = rootComment
        self.focusReply = focusReply
        self.store = store
        self.reloadDialog = reloadDialog
        self.loadMoreDialog = loadMoreDialog
    }

    var body: some View {
        let snapshot = store.dialogSnapshot(for: rootComment, reply: focusReply)

        CommentDialogStateContent(
            snapshot: snapshot,
            focusReplyID: focusReply.id,
            reloadDialog: {
                await reloadDialog(rootComment, focusReply)
            },
            loadMoreDialog: {
                await loadMoreDialog(rootComment, focusReply)
            }
        )
    }
}
