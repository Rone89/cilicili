import SwiftUI

struct VideoFeedStoryMediaContainer: View {
    let display: VideoCardDisplayModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            cover

            StableVideoTitleText(display.title, style: .feedStory)
                .padding(.horizontal, 12)
                .padding(.vertical, 12)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color(.separator).opacity(0.10), lineWidth: 0.6)
        }
        .mediaContentShadow(.regular)
    }

    private var cover: some View {
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: 16,
            topTrailingRadius: 16,
            style: .continuous
        )

        return Color.clear
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .overlay {
                AdaptiveVideoCoverImage(display: display, style: .exactCrop, metadataInset: 12)
            }
            .frame(maxWidth: .infinity)
            .clipped()
            .clipShape(shape)
            .unifiedVideoCoverBorder(in: shape)
    }
}
