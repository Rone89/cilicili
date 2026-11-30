import SwiftUI

struct DynamicCommentsSheet: View {
    let item: DynamicFeedItem
    @EnvironmentObject private var dependencies: AppDependencies
    @EnvironmentObject private var libraryStore: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var viewModel: DynamicCommentsViewModel
    @StateObject private var runtimeSettings = DynamicCommentsRuntimeSettingsStore()
    @State private var replySheetPresentation: DynamicCommentRepliesSheetPresentation?
    @State private var composerTarget: DynamicCommentComposerTarget?
    @StateObject private var richCommentDrafts = RichCommentDraftStore()
    @StateObject private var commentActionCoordinator = CommentActionCoordinator()

    init(item: DynamicFeedItem, api: BiliAPIClient) {
        self.item = item
        _viewModel = StateObject(wrappedValue: DynamicCommentsViewModel(item: item, api: api))
    }

    var body: some View {
        CommentOwnerProfileNavigationContainer {
            ScrollView {
                DynamicCommentsSheetContent(
                    viewModel: viewModel,
                    highlightedCommentID: nil,
                    selectSort: selectCommentSort,
                    showReplies: { comment in
                        replySheetPresentation = DynamicCommentRepliesSheetPresentation(
                            rootComment: comment,
                            initialReplyID: nil
                        )
                    },
                    showReplyInThread: { root, reply in
                        replySheetPresentation = DynamicCommentRepliesSheetPresentation(
                            rootComment: root,
                            initialReplyID: reply.id,
                            initialDialogReply: VideoDetailCommentReplyDialogEligibility.initialDialogReply(
                                for: reply,
                                rootComment: root
                            )
                        )
                    },
                    dividerHorizontalPadding: 0,
                    openCommentComposer: {
                        composerTarget = .dynamic
                    },
                    replyToComment: { root, parent in
                        composerTarget = .reply(root: root, parent: parent)
                    }
                )
            }
            .defersRemoteImageLoadsDuringFastScroll()
            .accessibilityIdentifier("dynamic.comments.scroll")
            .hiddenInlineNavigationTitle()
            .nativeTopScrollEdgeEffect()
            .task {
                runtimeSettings.bind(dependencies.libraryStore)
                viewModel.setFilterPolicy(runtimeSettings.filterPolicy)
                await viewModel.loadInitial()
            }
        }
        .environment(
            \.dynamicCommentHitAreaVisualizationEnabled,
            libraryStore.dynamicCommentHitAreaVisualizationExperimentEnabled
        )
        .environment(\.commentContentOwnerMID, item.author?.mid)
        .environment(
            \.commentModerationContext,
            viewModel.makeCommentModerationContext(
                contentOwnerMID: item.author?.mid,
                referer: "https://t.bilibili.com/\(item.idStr)",
                onToast: { message in
                    commentActionCoordinator.showToast(message)
                }
            )
        )
        .commentActionModals(
            coordinator: commentActionCoordinator,
            libraryStore: dependencies.libraryStore
        )
        .commentLikeTarget(
            oid: item.commentOID,
            type: item.commentType,
            referer: "https://t.bilibili.com/\(item.idStr)"
        )
        .onChange(of: runtimeSettings.filterPolicy) { _, policy in
            viewModel.setFilterPolicy(policy)
        }
        .commentSheetPresentation(
            onDismiss: { dismiss() },
            onRefresh: { Task { await viewModel.reload() } }
        )
        .sheet(item: $replySheetPresentation) { presentation in
            DynamicCommentRepliesSheet(
                rootComment: presentation.rootComment,
                replyStore: viewModel.replyStore,
                api: dependencies.api,
                initialReplyID: presentation.initialReplyID,
                initialDialogReply: presentation.initialDialogReply,
                composerExtras: composerExtras,
                submitReply: submitReplyAction,
                submitReplyWithMetadata: submitReplyWithMetadataAction
            )
                .environment(
                    \.dynamicCommentHitAreaVisualizationEnabled,
                    libraryStore.dynamicCommentHitAreaVisualizationExperimentEnabled
                )
                .environment(\.commentContentOwnerMID, item.author?.mid)
                .environment(
                    \.commentModerationContext,
                    viewModel.makeCommentModerationContext(
                        contentOwnerMID: item.author?.mid,
                        referer: "https://t.bilibili.com/\(item.idStr)",
                        onToast: { message in
                            commentActionCoordinator.showToast(message)
                        }
                    )
                )
                .commentLikeTarget(
                    oid: item.commentOID,
                    type: item.commentType,
                    referer: "https://t.bilibili.com/\(item.idStr)"
                )
        }
        .background {
            RichCommentComposerPresenter(
                target: $composerTarget,
                draft: richCommentDraftBinding,
                api: dependencies.api,
                contentTarget: CommentLikeTarget(oid: item.commentOID, type: item.commentType, referer: ""),
                extras: composerExtras,
                submit: submitReplyAction,
                submitWithMetadata: submitReplyWithMetadataAction
            )
            .allowsHitTesting(false)
        }
    }

    private var composerExtras: RichCommentComposerExtras {
        RichCommentComposerExtras.suggestedAuthor(
            mid: item.author?.mid,
            name: item.author?.name,
            face: item.author?.face
        )
    }

    private func selectCommentSort(_ sort: CommentSort) {
        Task { await viewModel.selectSort(sort) }
    }

    private func richCommentDraftBinding(for target: DynamicCommentComposerTarget) -> Binding<RichCommentDraft> {
        richCommentDrafts.binding(for: target)
    }

    private var submitReplyAction: (DynamicCommentComposerTarget, String, [DynamicCommentImage]?) async throws -> Void {
        { target, message, pictures in
            try await submitComment(target, message, pictures: pictures, metadata: .empty)
        }
    }

    private var submitReplyWithMetadataAction: (DynamicCommentComposerTarget, String, [DynamicCommentImage]?, RichCommentSubmissionMetadata) async throws -> Void {
        { target, message, pictures, metadata in
            try await submitComment(target, message, pictures: pictures, metadata: metadata)
        }
    }

    private func submitComment(
        _ target: DynamicCommentComposerTarget,
        _ message: String,
        pictures: [DynamicCommentImage]?,
        metadata: RichCommentSubmissionMetadata
    ) async throws {
        guard let oid = item.commentOID, let type = item.commentType else {
            throw BiliAPIError.missingPayload
        }
        let inserted = try await dependencies.api.addDynamicComment(
            oid: oid,
            type: type,
            message: message,
            root: target.rootID,
            parent: target.parentID,
            pictures: target.rootID == nil ? pictures : nil,
            atNameToMid: metadata.atNameToMid.isEmpty ? nil : metadata.atNameToMid,
            syncToDynamic: metadata.syncToDynamic
        )
        if let inserted {
            viewModel.insertSubmittedComment(inserted, target: target)
        } else {
            viewModel.registerSubmittedComment()
            await viewModel.reload()
        }
    }
}
