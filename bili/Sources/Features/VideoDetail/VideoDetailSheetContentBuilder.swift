import SwiftUI

@MainActor
struct VideoDetailReplySheetHost: View {
    let rootComment: Comment
    @ObservedObject var viewModel: VideoDetailViewModel
    let initialReplyID: Int?
    let initialDialogReply: Comment?
    let renderPack: VideoDetailReplySheetRenderPack

    init(
        rootComment: Comment,
        viewModel: VideoDetailViewModel,
        initialReplyID: Int? = nil,
        initialDialogReply: Comment? = nil,
        actions: VideoDetailReplySheetActions,
        submitReply: @escaping (
            DynamicCommentComposerTarget,
            String,
            [DynamicCommentImage]?
        ) async throws -> Void,
        submitReplyWithMetadata: (
            (DynamicCommentComposerTarget, String, [DynamicCommentImage]?, RichCommentSubmissionMetadata) async throws -> Void
        )? = nil
    ) {
        self.rootComment = rootComment
        self.viewModel = viewModel
        self.initialReplyID = initialReplyID
        self.initialDialogReply = initialDialogReply
        renderPack = VideoDetailReplySheetRenderPack(
            viewModel: viewModel,
            actions: actions
        )
        self.submitReply = submitReply
        self.submitReplyWithMetadata = submitReplyWithMetadata
    }

    let submitReply: (DynamicCommentComposerTarget, String, [DynamicCommentImage]?) async throws -> Void
    let submitReplyWithMetadata: (
        (DynamicCommentComposerTarget, String, [DynamicCommentImage]?, RichCommentSubmissionMetadata) async throws -> Void
    )?

    var body: some View {
        CommentRepliesSheet(
            rootComment: rootComment,
            store: renderPack.store,
            initialReplyID: initialReplyID,
            initialDialogReply: initialDialogReply,
            loadReplies: { comment in
                await renderPack.actions.loadReplies(for: comment, focusReplyID: initialReplyID)
            },
            reloadReplies: renderPack.actions.reloadReplies,
            loadMoreReplies: renderPack.actions.loadMoreReplies,
            loadFoldedReplies: renderPack.actions.loadFoldedReplies,
            selectReplySort: renderPack.actions.selectReplySort,
            loadDialog: renderPack.actions.loadDialog,
            reloadDialog: renderPack.actions.reloadDialog,
            loadMoreDialog: renderPack.actions.loadMoreDialog,
            composerExtras: viewModel.makeRichCommentComposerExtras(),
            submitReply: submitReply,
            submitReplyWithMetadata: submitReplyWithMetadata
        )
    }
}
