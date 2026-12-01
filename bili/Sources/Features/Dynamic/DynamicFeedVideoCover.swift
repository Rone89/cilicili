import SwiftUI

enum DynamicFeedMediaMetrics {
    static let coverCornerRadius: CGFloat = 16
}

struct DynamicFeedVideoCover: View {
    let display: VideoCardDisplayModel

    var body: some View {
        FixedAspectPreview(aspectRatio: 16 / 9) {
            AdaptiveVideoCoverImage(
                display: display,
                style: .maxSide,
                playBadge: VideoCoverPlayBadge(size: 34, iconSize: 14)
            )
        }
        .videoCoverSurface(cornerRadius: DynamicFeedMediaMetrics.coverCornerRadius, shadowLevel: nil)
    }
}
