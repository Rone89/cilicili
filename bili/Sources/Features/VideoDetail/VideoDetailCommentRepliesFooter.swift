import SwiftUI

struct CommentRepliesFooter: View {
    let snapshot: VideoDetailCommentThreadRepliesSnapshot
    let actions: CommentRepliesFooterActions

    init(
        snapshot: VideoDetailCommentThreadRepliesSnapshot,
        rootComment: Comment,
        loadMoreReplies: @escaping (Comment) async -> Void,
        loadFoldedReplies: @escaping (Comment) async -> Void = { _ in }
    ) {
        self.snapshot = snapshot
        actions = CommentRepliesFooterActions(
            rootComment: rootComment,
            loadMoreReplies: loadMoreReplies,
            loadFoldedReplies: loadFoldedReplies
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if snapshot.hasLoadedReplies, snapshot.state.isLoading {
                InlineLoadingStateView(title: "加载更多回复")
            } else if case .failed(let message) = snapshot.state {
                CommentErrorView(message: message) {
                    actions.performLoadMoreReplies()
                }
            } else if snapshot.hasMoreReplies {
                Button {
                    actions.performLoadMoreReplies()
                } label: {
                    Label("查看更多回复", systemImage: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 9)
                }
                .buttonStyle(.plain)
                .foregroundStyle(CommentPalette.replyAction)
            } else if let foldCard = snapshot.foldCard {
                if snapshot.isLoadingFoldedReplies {
                    InlineLoadingStateView(title: "正在展开折叠回复")
                } else {
                    Button {
                        actions.performLoadFoldedReplies()
                    } label: {
                        Label(foldCard.bottomText, systemImage: "chevron.down")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 9)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(CommentPalette.replyAction)
                }
            }
        }
    }
}
