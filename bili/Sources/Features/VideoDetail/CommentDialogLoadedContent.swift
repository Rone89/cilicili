import SwiftUI

struct CommentDialogLoadedContent: View {
    @Environment(\.videoDetailStandardHorizontalInset) private var standardHorizontalInset
    let items: [VideoDetailCommentDialogDisplayItem]
    let focusReplyID: Int
    var isLoadingMore: Bool = false
    var hasMore: Bool = false
    let footerFailureMessage: String?
    let retryDialog: () -> Void
    var loadMoreDialog: () -> Void = {}

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(items) { item in
                CommentDialogRow(
                    item: item,
                    isFocused: item.id == focusReplyID
                )
                .id(item.id)

                Divider()
                    .padding(.leading, standardHorizontalInset + CommentRowMetrics.subReplyContentLeadingOffset)
            }

            if let footerFailureMessage {
                CommentDialogErrorContent(message: footerFailureMessage, retry: retryDialog)
            } else if isLoadingMore {
                InlineLoadingStateView(title: "正在加载更多对话")
                    .padding(.horizontal, standardHorizontalInset)
                    .padding(.vertical, 10)
            } else if hasMore {
                Button(action: loadMoreDialog) {
                    Label("查看更多对话", systemImage: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, standardHorizontalInset)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.plain)
                .foregroundStyle(CommentPalette.replyAction)
            }
        }
    }
}
