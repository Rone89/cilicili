import SwiftUI

struct LiveRoomCardMetadataRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let title: String
    let anchorName: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            StableVideoTitleText(
                title,
                style: .homeCompact
            )
                .frame(
                    minHeight: StableVideoTitleText.minimumTwoLineHeight(
                        for: .homeCompact,
                        dynamicTypeSize: dynamicTypeSize
                    ),
                    alignment: .topLeading
                )
                .frame(maxWidth: .infinity, alignment: .leading)

            Text(anchorName)
                .appTypography(.homeCardAuthor, fallback: .caption.weight(.medium))
                .foregroundStyle(CommentPalette.authorName)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
    }
}
