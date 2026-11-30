import SwiftUI

struct DynamicCommentRepliesContent: View {
    let rootComment: Comment
    @ObservedObject var replyStore: DynamicCommentReplyStore
    let highlightedReplyID: Int?
    @ObservedObject var treeCoordinator: CommentReplyTreeCoordinator
    var blockedAuthorMIDs: Set<Int> = []
    let showDialog: (Comment) -> Void
    let replyToComment: (Comment) -> Void

    var body: some View {
        let snapshot = replyStore.repliesSnapshot(for: rootComment)

        DynamicCommentRepliesStateContent(
            snapshot: snapshot,
            rootComment: rootComment,
            replyStore: replyStore,
            highlightedReplyID: highlightedReplyID,
            treeCoordinator: treeCoordinator,
            blockedAuthorMIDs: blockedAuthorMIDs,
            showDialog: showDialog,
            replyToComment: replyToComment
        )
    }
}

private struct DynamicCommentRepliesStateContent: View {
    let snapshot: DynamicCommentRepliesSnapshot
    let rootComment: Comment
    @ObservedObject var replyStore: DynamicCommentReplyStore
    let highlightedReplyID: Int?
    @ObservedObject var treeCoordinator: CommentReplyTreeCoordinator
    let blockedAuthorMIDs: Set<Int>
    let showDialog: (Comment) -> Void
    let replyToComment: (Comment) -> Void

    var body: some View {
        let horizontalPadding = LibraryStore.standardPageHorizontalInset

        if snapshot.replies.isEmpty && snapshot.state.isLoading {
            CommentLoadingSkeletonList()
                .padding(.horizontal, horizontalPadding)
                .padding(.vertical, 6)
        } else if snapshot.replies.isEmpty, case .failed(let message) = snapshot.state {
            DynamicCommentErrorView(message: message) {
                Task { await replyStore.reloadReplies(for: rootComment) }
            }
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, 16)
        } else if snapshot.replies.isEmpty {
            EmptyStateView(title: "暂无回复", systemImage: "bubble.left.and.bubble.right", message: "这条评论还没有可展示的回复。")
                .padding(.horizontal, horizontalPadding)
                .padding(.vertical, 16)
        } else {
            DynamicCommentRepliesLoadedList(
                snapshot: snapshot,
                replyItems: snapshot.replyItems,
                rootComment: rootComment,
                replyStore: replyStore,
                highlightedReplyID: highlightedReplyID,
                treeCoordinator: treeCoordinator,
                blockedAuthorMIDs: blockedAuthorMIDs,
                showDialog: showDialog,
                replyToComment: replyToComment
            )
        }
    }

    private func loadMoreReplies() {
        Task { await replyStore.loadMoreReplies(for: rootComment) }
    }
}

private struct DynamicCommentRepliesLoadedList: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    let snapshot: DynamicCommentRepliesSnapshot
    let replyItems: [DynamicCommentReplyItem]
    let rootComment: Comment
    @ObservedObject var replyStore: DynamicCommentReplyStore
    let highlightedReplyID: Int?
    @ObservedObject var treeCoordinator: CommentReplyTreeCoordinator
    let blockedAuthorMIDs: Set<Int>
    let showDialog: (Comment) -> Void
    let replyToComment: (Comment) -> Void

    var body: some View {
        let horizontalPadding = LibraryStore.standardPageHorizontalInset

        LazyVStack(alignment: .leading, spacing: 0) {
            if treeCoordinator.isTreeMode {
                let itemsByID = Dictionary(uniqueKeysWithValues: replyItems.map { ($0.id, $0) })
                let nodes = CommentReplyTreeBuilder.buildVisibleNodes(
                    replies: snapshot.replies,
                    rootID: rootComment.rpid,
                    collapsedNodeIDs: treeCoordinator.collapsedNodeIDs,
                    blockedMIDs: blockedAuthorMIDs
                )
                if !nodes.isEmpty && nodes.allSatisfy({ $0.depth == 0 && !$0.hasChildren }) {
                    Text("当前为树状视图（当前回复均为直接回复主评论，暂无嵌套分支）")
                        .font(.caption2)
                        .foregroundStyle(CommentPalette.secondaryMeta)
                        .padding(.horizontal, horizontalPadding)
                        .padding(.vertical, 6)
                }
                ForEach(nodes) { node in
                    let replyItem = itemsByID[node.id] ?? DynamicCommentReplyItem(
                        reply: node.comment,
                        rootComment: rootComment
                    )
                    CommentThreadedNodeRow(
                        node: node,
                        isCollapsed: treeCoordinator.collapsedNodeIDs.contains(node.id),
                        isHighlighted: node.id == highlightedReplyID || node.id == treeCoordinator.focusedNodeID,
                        onToggleCollapse: node.hasChildren ? {
                            treeCoordinator.toggleCollapse(nodeID: node.id)
                        } : nil,
                        onFocusParent: node.parentID != nil ? {
                            treeCoordinator.focusParent(of: node)
                        } : nil
                    ) {
                        DynamicCommentReplyDetailRow(
                            item: replyItem,
                            avatarSize: node.depth > 0
                                ? CommentRowMetrics.nestedSubReplyAvatarSize
                                : CommentRowMetrics.subReplyAvatarSize,
                            showDialog: nil,
                            reply: { replyToComment(replyItem.reply) }
                        )
                    }
                    .padding(.horizontal, horizontalPadding)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .id(node.id)

                    Divider()
                        .padding(
                            .leading,
                            horizontalPadding
                                + (node.depth > 0 ? CommentRowMetrics.nestedSubReplyContentLeadingOffset : CommentRowMetrics.subReplyContentLeadingOffset)
                                + CommentThreadedLayout.indentWidth(for: node.depth)
                        )
                        .padding(.trailing, horizontalPadding)
                }
            } else {
                ForEach(replyItems) { replyItem in
                    DynamicCommentReplyDetailRow(
                        item: replyItem,
                        showDialog: replyItem.canShowDialog ? {
                            showDialog(replyItem.reply)
                        } : nil,
                        reply: { replyToComment(replyItem.reply) }
                    )
                    .padding(.horizontal, horizontalPadding)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .commentHighlightFlash(
                        isHighlighted: replyItem.id == highlightedReplyID,
                        tintColor: appTintColor,
                        steadyOpacity: 0.0
                    )
                    .id(replyItem.id)

                    Divider()
                        .padding(.leading, horizontalPadding + CommentRowMetrics.subReplyContentLeadingOffset)
                        .padding(.trailing, horizontalPadding)
                }
            }

            DynamicCommentRepliesFooter(
                snapshot: snapshot,
                loadMore: loadMoreReplies,
                loadFolded: loadFoldedReplies
            )
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, 12)
        }
    }

    private func loadMoreReplies() {
        Task { await replyStore.loadMoreReplies(for: rootComment) }
    }

    private func loadFoldedReplies() {
        Task { await replyStore.loadFoldedReplies(for: rootComment) }
    }
}

private struct DynamicCommentRepliesFooter: View {
    let snapshot: DynamicCommentRepliesSnapshot
    let loadMore: () -> Void
    let loadFolded: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if snapshot.hasLoadedReplies, snapshot.state.isLoading {
                InlineLoadingStateView(title: "正在加载更多回复")
            } else if case .failed(let message) = snapshot.state {
                DynamicCommentErrorView(message: message, retry: loadMore)
            } else if snapshot.hasMoreReplies {
                Button(action: loadMore) {
                    Label("查看更多回复", systemImage: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.plain)
                .foregroundStyle(CommentPalette.replyAction)
            } else if let foldCard = snapshot.foldCard {
                if snapshot.isLoadingFoldedReplies {
                    InlineLoadingStateView(title: "正在展开折叠回复")
                } else {
                    Button(action: loadFolded) {
                        Label(foldCard.bottomText, systemImage: "chevron.down")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 8)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(CommentPalette.replyAction)
                }
            }
        }
    }
}
