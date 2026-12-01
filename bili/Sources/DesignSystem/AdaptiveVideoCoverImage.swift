import SwiftUI

struct AdaptiveVideoCoverImage: View {
    enum Style {
        case exactCrop
        case maxSide
    }

    let display: VideoCardDisplayModel
    let style: Style
    var fixedSize: CGSize?
    var maximumPixelLength: Int = 1280
    var showsViewCount = true
    var showsDurationBadge = true
    var usesLightweightDuration = false
    var metadataInset: CGFloat = 8
    var playBadge: VideoCoverPlayBadge?

    @Environment(\.displayScale) private var displayScale

    var body: some View {
        if let fixedSize {
            remoteImage(fitting: fixedSize)
                .frame(width: fixedSize.width, height: fixedSize.height)
                .clipped()
        } else {
            GeometryReader { proxy in
                if proxy.size.width > 1, proxy.size.height > 1 {
                    remoteImage(fitting: proxy.size)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                } else {
                    BiliMediaPlaceholder(style: .video, iconSize: 18)
                }
            }
        }
    }

    @ViewBuilder
    private func remoteImage(fitting size: CGSize) -> some View {
        CachedRemoteImage(
            url: thumbnailURL(fitting: size),
            fallbackURL: fallbackURL(fitting: size),
            targetPixelSize: display.coverTargetPixelSize(
                fitting: size,
                scale: displayScale,
                maximumPixelLength: maximumPixelLength
            ),
            animatesAppearance: false
        ) { image in
            image
                .resizable()
                .scaledToFill()
                .frame(width: size.width, height: size.height)
                .clipped()
                .overlay {
                    VideoCoverMetaOverlay(
                        viewText: showsViewCount ? display.viewText : "",
                        durationText: showsDurationBadge && display.durationText != "--:--" ? display.durationText : "",
                        usesLightweightDuration: usesLightweightDuration,
                        horizontalPadding: metadataInset,
                        bottomPadding: max(metadataInset - 2, 0),
                        playBadge: playBadge
                    )
                }
        } phasePlaceholder: { phase, _ in
            BiliMediaPlaceholder(
                style: .video,
                phase: phase,
                showsSpinner: phase == .loading,
                iconSize: 18
            )
        }
    }

    private func thumbnailURL(fitting size: CGSize) -> URL? {
        switch style {
        case .exactCrop:
            return display.coverThumbnailURL(
                fitting: size,
                scale: displayScale,
                maximumPixelLength: maximumPixelLength
            )
        case .maxSide:
            return display.largeThumbnailURL(
                fitting: size,
                scale: displayScale,
                maximumPixelLength: maximumPixelLength
            )
        }
    }

    private func fallbackURL(fitting size: CGSize) -> URL? {
        switch style {
        case .exactCrop:
            return display.sourceCoverURL ?? display.largeThumbnailURL(
                fitting: size,
                scale: displayScale,
                maximumPixelLength: maximumPixelLength
            )
        case .maxSide:
            return display.sourceCoverURL
        }
    }
}
