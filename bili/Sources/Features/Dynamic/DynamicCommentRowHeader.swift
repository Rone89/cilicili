import SwiftUI

struct DynamicCommentRowHeader: View {
    let comment: Comment
    let display: DynamicCommentRowDisplayModel

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                CommentAuthorIdentity(
                    name: display.authorName,
                    owner: display.authorOwner,
                    isVIP: display.isVIPAuthor
                )

                if display.isPinned {
                    CommentPinnedBadge()
                        .alignmentGuide(.firstTextBaseline) { dimensions in
                            dimensions[.bottom] - 2
                        }
                        .fixedSize()
                }

                if !display.timeText.isEmpty {
                    Text(display.timeText)
                        .appTypography(.commentMeta, fallback: .caption)
                        .foregroundStyle(CommentPalette.secondaryMeta)
                        .monospacedDigit()
                        .fixedSize(horizontal: true, vertical: false)
                }
            }

            Spacer(minLength: 8)

            CommentLikeButton(comment: comment)
        }
    }
}
