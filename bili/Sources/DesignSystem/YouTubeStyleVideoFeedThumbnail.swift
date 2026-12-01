import SwiftUI

struct YouTubeStyleVideoFeedThumbnail: View {
    let display: VideoCardDisplayModel
    let showsPlayBadge: Bool
    let coverAspectRatio: CGFloat
    let fixedCoverSize: CGSize?
    let coverMaximumPixelLength: Int
    let coverShadowLevel: MediaShadowLevel
    var usesLightweightDuration: Bool = false

    var body: some View {
        Color.clear
            .aspectRatio(coverAspectRatio, contentMode: .fit)
            .overlay {
                AdaptiveVideoCoverImage(
                    display: display,
                    style: .maxSide,
                    fixedSize: fixedCoverSize,
                    maximumPixelLength: coverMaximumPixelLength,
                    usesLightweightDuration: usesLightweightDuration,
                    metadataInset: usesLightweightDuration ? 10 : 12,
                    playBadge: showsPlayBadge ? VideoCoverPlayBadge() : nil
                )
                .clipped()
            }
            .frame(maxWidth: .infinity)
            .videoCoverSurface(cornerRadius: usesLightweightDuration ? 16 : 18, shadowLevel: coverShadowLevel)
    }
}
