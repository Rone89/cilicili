import SwiftUI

struct VideoCardView: View, Equatable {
    enum SurfaceStyle: Equatable {
        case elevated
        case blended
        case bordered
    }

    let display: VideoCardDisplayModel
    private let showsPublishTimeInAuthorRow: Bool
    private let showsAuthorIdentity: Bool
    private let usesGenericAuthorIcon: Bool
    private let surfaceStyle: SurfaceStyle
    private let coverAspectRatio: CGFloat
    private let fixedCoverSize: CGSize?
    private let coverMaximumPixelLength: Int
    private let usesLightweightCoverDuration: Bool

    init(
        video: VideoItem,
        showsPublishTimeInAuthorRow: Bool = false,
        showsAuthorIdentity: Bool = true,
        usesGenericAuthorIcon: Bool = false,
        surfaceStyle: SurfaceStyle = .elevated,
        coverAspectRatio: CGFloat = 16.0 / 9.0,
        fixedCoverSize: CGSize? = nil,
        coverMaximumPixelLength: Int = 1280,
        usesLightweightCoverDuration: Bool = false
    ) {
        self.display = VideoCardDisplayModel(video: video)
        self.showsPublishTimeInAuthorRow = showsPublishTimeInAuthorRow
        self.showsAuthorIdentity = showsAuthorIdentity
        self.usesGenericAuthorIcon = usesGenericAuthorIcon
        self.surfaceStyle = surfaceStyle
        self.coverAspectRatio = coverAspectRatio
        self.fixedCoverSize = fixedCoverSize
        self.coverMaximumPixelLength = coverMaximumPixelLength
        self.usesLightweightCoverDuration = usesLightweightCoverDuration
    }

    init(
        display: VideoCardDisplayModel,
        showsPublishTimeInAuthorRow: Bool = false,
        showsAuthorIdentity: Bool = true,
        usesGenericAuthorIcon: Bool = false,
        surfaceStyle: SurfaceStyle = .elevated,
        coverAspectRatio: CGFloat = 16.0 / 9.0,
        fixedCoverSize: CGSize? = nil,
        coverMaximumPixelLength: Int = 1280,
        usesLightweightCoverDuration: Bool = false
    ) {
        self.display = display
        self.showsPublishTimeInAuthorRow = showsPublishTimeInAuthorRow
        self.showsAuthorIdentity = showsAuthorIdentity
        self.usesGenericAuthorIcon = usesGenericAuthorIcon
        self.surfaceStyle = surfaceStyle
        self.coverAspectRatio = coverAspectRatio
        self.fixedCoverSize = fixedCoverSize
        self.coverMaximumPixelLength = coverMaximumPixelLength
        self.usesLightweightCoverDuration = usesLightweightCoverDuration
    }

    static func == (lhs: VideoCardView, rhs: VideoCardView) -> Bool {
        lhs.display == rhs.display
            && lhs.showsPublishTimeInAuthorRow == rhs.showsPublishTimeInAuthorRow
            && lhs.showsAuthorIdentity == rhs.showsAuthorIdentity
            && lhs.usesGenericAuthorIcon == rhs.usesGenericAuthorIcon
            && lhs.surfaceStyle == rhs.surfaceStyle
            && lhs.coverAspectRatio == rhs.coverAspectRatio
            && lhs.fixedCoverSize == rhs.fixedCoverSize
            && lhs.coverMaximumPixelLength == rhs.coverMaximumPixelLength
            && lhs.usesLightweightCoverDuration == rhs.usesLightweightCoverDuration
    }

    var body: some View {
        Group {
            switch surfaceStyle {
            case .elevated:
                elevatedBody
            case .blended:
                blendedBody
            case .bordered:
                borderedBody
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .contentShape(Rectangle())
    }

    private var elevatedBody: some View {
        VideoCardElevatedBody(
            display: display,
            cover: cover,
            showsPublishTimeInAuthorRow: showsPublishTimeInAuthorRow,
            showsAuthorIdentity: showsAuthorIdentity,
            usesGenericAuthorIcon: usesGenericAuthorIcon
        )
    }

    private var blendedBody: some View {
        VideoCardBlendedBody(
            display: display,
            cover: cover,
            showsPublishTimeInAuthorRow: showsPublishTimeInAuthorRow,
            showsAuthorIdentity: showsAuthorIdentity,
            usesGenericAuthorIcon: usesGenericAuthorIcon
        )
    }

    private var borderedBody: some View {
        VideoCardBorderedBody(
            display: display,
            cover: cover,
            showsPublishTimeInAuthorRow: showsPublishTimeInAuthorRow,
            showsAuthorIdentity: showsAuthorIdentity,
            usesGenericAuthorIcon: usesGenericAuthorIcon
        )
    }

    private var cover: some View {
        Color.clear
            .aspectRatio(coverAspectRatio, contentMode: .fit)
            .overlay {
                AdaptiveVideoCoverImage(
                    display: display,
                    style: .exactCrop,
                    fixedSize: fixedCoverSize,
                    maximumPixelLength: coverMaximumPixelLength,
                    usesLightweightDuration: usesLightweightCoverDuration,
                    metadataInset: usesLightweightCoverDuration ? 8 : 10
                )
            }
            .frame(maxWidth: .infinity)
            .clipped()
    }
}
