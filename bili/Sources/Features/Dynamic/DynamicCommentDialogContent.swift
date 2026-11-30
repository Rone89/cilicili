import SwiftUI

struct DynamicCommentDialogContent: View {
    let rootComment: Comment
    let focusReply: Comment
    let replyToComment: (Comment) -> Void
    @ObservedObject var replyStore: DynamicCommentReplyStore

    var body: some View {
        let snapshot = replyStore.dialogSnapshot(for: rootComment, reply: focusReply)

        DynamicCommentDialogStateContent(
            snapshot: snapshot,
            rootComment: rootComment,
            focusReply: focusReply,
            replyToComment: replyToComment,
            replyStore: replyStore
        )
    }
}

private struct DynamicCommentDialogStateContent: View {
    let snapshot: DynamicCommentDialogSnapshot
    let rootComment: Comment
    let focusReply: Comment
    let replyToComment: (Comment) -> Void
    @ObservedObject var replyStore: DynamicCommentReplyStore

    var body: some View {
        if snapshot.items.isEmpty && snapshot.state.isLoading {
            CommentLoadingSkeletonList()
                .padding(.horizontal, 20)
                .padding(.vertical, 6)
        } else if snapshot.items.isEmpty, case .failed(let message) = snapshot.state {
            DynamicCommentErrorView(message: message, retry: reloadDialog)
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
        } else if snapshot.items.isEmpty {
            EmptyStateView(title: "暂无对话", systemImage: "text.bubble", message: "暂时没有找到这条回复的上下文。")
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
        } else {
            DynamicCommentDialogLoadedList(
                snapshot: snapshot,
                items: snapshot.items,
                focusReply: focusReply,
                replyToComment: replyToComment,
                reloadDialog: reloadDialog,
                loadMoreDialog: loadMoreDialog
            )
        }
    }

    private func reloadDialog() {
        Task { await replyStore.reloadDialog(for: rootComment, reply: focusReply) }
    }

    private func loadMoreDialog() {
        Task { await replyStore.loadMoreDialog(for: rootComment, reply: focusReply) }
    }
}

private struct DynamicCommentDialogLoadedList: View {
    let snapshot: DynamicCommentDialogSnapshot
    let items: [DynamicCommentDialogItem]
    let focusReply: Comment
    let replyToComment: (Comment) -> Void
    let reloadDialog: () -> Void
    let loadMoreDialog: () -> Void

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(items) { item in
                DynamicCommentDialogRow(
                    item: item,
                    isFocused: item.id == focusReply.id,
                    reply: { replyToComment(item.reply) }
                )
                .id(item.id)

                Divider()
                    .padding(.leading, 20 + CommentRowMetrics.subReplyContentLeadingOffset)
            }

            if case .failed(let message) = snapshot.state {
                DynamicCommentErrorView(message: message, retry: reloadDialog)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 16)
            } else if snapshot.state.isLoading {
                InlineLoadingStateView(title: "正在加载更多对话")
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
            } else if snapshot.hasMore {
                Button(action: loadMoreDialog) {
                    Label("查看更多对话", systemImage: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.plain)
                .foregroundStyle(CommentPalette.replyAction)
            }
        }
    }
}
