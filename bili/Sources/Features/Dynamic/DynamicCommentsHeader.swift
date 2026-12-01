import SwiftUI

struct DynamicCommentsHeader: View {
    @Binding var selectedSort: CommentSort
    var canCompose: Bool = true
    var showsInlineComposer: Bool = true
    var commentCount: Int? = nil
    var openCommentComposer: (() -> Void)? = nil

    var body: some View {
        if showsInlineComposer {
            CommentHeaderBar(
                selectedSort: selectedSort,
                canCompose: canCompose,
                onOpenCommentComposer: openCommentComposer,
                selectSort: { selectedSort = $0 }
            )
        } else {
            HStack(alignment: .center, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("评论")
                        .font(.headline)
                        .foregroundStyle(.primary)
                    if let commentCount, commentCount > 0 {
                        Text(BiliFormatters.compactCount(commentCount))
                            .font(.subheadline.weight(.medium))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer(minLength: 8)

                CommentSortControl(
                    selectedSort: selectedSort,
                    isInteractive: true,
                    style: .compact,
                    selectSort: { selectedSort = $0 }
                )
                .dynamicActionHitTarget()
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("comments.header")
        }
    }
}
