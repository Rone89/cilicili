import SwiftUI

struct CommentRepliesLoadedList: View {
    @Environment(\.videoDetailStandardHorizontalInset) private var standardHorizontalInset
    let snapshot: VideoDetailCommentThreadRepliesSnapshot
    let rootComment: Comment
    let highlightedReplyID: Int?
    @ObservedObject var treeCoordinator: CommentReplyTreeCoordinator
    let blockedAuthorMIDs: Set<Int>
    let loadMoreReplies: (Comment) async -> Void
    let loadFoldedReplies: (Comment) async -> Void
    let showDialog: (Comment) -> Void
    let horizontalPadding: CGFloat?

    init(
        snapshot: VideoDetailCommentThreadRepliesSnapshot,
        rootComment: Comment,
        highlightedReplyID: Int? = nil,
        treeCoordinator: CommentReplyTreeCoordinator,
        blockedAuthorMIDs: Set<Int> = [],
        loadMoreReplies: @escaping (Comment) async -> Void,
        loadFoldedReplies: @escaping (Comment) async -> Void = { _ in },
        showDialog: @escaping (Comment) -> Void,
        horizontalPadding: CGFloat? = nil
    ) {
        self.snapshot = snapshot
        self.rootComment = rootComment
        self.highlightedReplyID = highlightedReplyID
        self._treeCoordinator = ObservedObject(wrappedValue: treeCoordinator)
        self.blockedAuthorMIDs = blockedAuthorMIDs
        self.loadMoreReplies = loadMoreReplies
        self.loadFoldedReplies = loadFoldedReplies
        self.showDialog = showDialog
        self.horizontalPadding = horizontalPadding
    }

    var body: some View {
        let effectiveHorizontalPadding = horizontalPadding ?? standardHorizontalInset

        LazyVStack(alignment: .leading, spacing: 0) {
            if treeCoordinator.isTreeMode {
                let displaysByID = Dictionary(uniqueKeysWithValues: snapshot.replyDisplays.map { ($0.id, $0) })
                let nodes = CommentReplyTreeBuilder.buildVisibleNodes(
                    replies: snapshot.replies,
                    rootID: rootComment.rpid,
                    collapsedNodeIDs: treeCoordinator.collapsedNodeIDs,
                    blockedMIDs: blockedAuthorMIDs
                )
                if !nodes.isEmpty && nodes.allSatisfy({ $0.depth == 0 && !$0.hasChildren }) {
                    Text("当前为树状视图（当前回复均为直接回复主评论，暂无嵌套分支）")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, effectiveHorizontalPadding)
                        .padding(.vertical, 6)
                }
                ForEach(nodes) { node in
                    let item = displaysByID[node.id] ?? VideoDetailCommentReplyDisplayItem(
                        id: node.comment.id,
                        reply: node.comment,
                        display: VideoDetailCommentDisplayModel(comment: node.comment),
                        canShowDialog: false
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
                        CommentReplyDetailRow(
                            item: item,
                            isHighlighted: false,
                            avatarSize: node.depth > 0
                                ? CommentRowMetrics.nestedSubReplyAvatarSize
                                : CommentRowMetrics.subReplyAvatarSize,
                            showDialog: nil
                        )
                    }
                    .padding(.horizontal, effectiveHorizontalPadding)
                    .id(node.id)

                    Divider()
                        .padding(
                            .leading,
                            effectiveHorizontalPadding
                                + (node.depth > 0 ? CommentRowMetrics.nestedSubReplyContentLeadingOffset : CommentRowMetrics.subReplyContentLeadingOffset)
                                + CommentThreadedLayout.indentWidth(for: node.depth)
                        )
                        .padding(.trailing, effectiveHorizontalPadding)
                }
            } else {
                ForEach(snapshot.replyDisplays) { replyDisplay in
                    CommentReplyDetailRow(
                        item: replyDisplay,
                        isHighlighted: replyDisplay.id == highlightedReplyID,
                        showDialog: replyDisplay.canShowDialog ? {
                            showDialog(replyDisplay.reply)
                        } : nil
                    )
                    .padding(.horizontal, effectiveHorizontalPadding)
                    .id(replyDisplay.id)

                    Divider()
                        .padding(.leading, effectiveHorizontalPadding + CommentRowMetrics.subReplyContentLeadingOffset)
                        .padding(.trailing, effectiveHorizontalPadding)
                }
            }

            CommentRepliesFooter(
                snapshot: snapshot,
                rootComment: rootComment,
                loadMoreReplies: loadMoreReplies,
                loadFoldedReplies: loadFoldedReplies
            )
            .padding(.horizontal, effectiveHorizontalPadding)
            .padding(.vertical, 12)
        }
    }
}
