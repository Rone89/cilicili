import SwiftUI

struct InitialCommentsSection: View {
    @Environment(\.videoDetailStandardHorizontalInset) private var standardHorizontalInset

    private var horizontalPadding: CGFloat {
        standardHorizontalInset
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CommentHeaderBar(
                selectedSort: .hot,
                isInteractive: false,
                onOpenCommentComposer: nil,
                selectSort: { _ in }
            )
            .padding(.horizontal, horizontalPadding)

            CommentsSkeletonContent(horizontalPadding: horizontalPadding)
        }
        .padding(.vertical, 10)
        .allowsHitTesting(false)
    }
}
