import SwiftUI

struct LiveRoomCardMetadataRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let room: LiveRoom
    let title: String
    let anchorName: String
    let metadataText: String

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

            HStack(spacing: 5) {
                AvatarRemoteImage(urlString: room.face, pixelSize: 48) {
                    Image(systemName: "person.crop.circle.fill")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.tertiary)
                }
                .frame(width: 14, height: 14)
                .clipShape(Circle())

                Text(anchorName)
                    .appTypography(.homeCardAuthor, fallback: .caption.weight(.medium))
                    .foregroundStyle(CommentPalette.authorName)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)

                if !metadataText.isEmpty {
                    Spacer(minLength: 6)

                    Text(metadataText)
                        .appTypography(.homeCardMeta, fallback: .caption)
                        .monospacedDigit()
                        .foregroundStyle(CommentPalette.secondaryMeta)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
    }
}
