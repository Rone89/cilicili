import SwiftUI

struct HomeFeedVideoCardLabel: View, Equatable {
    let metrics: HomeFeedLayoutMetrics
    let display: VideoCardDisplayModel
    var showsAuthorIdentity = true
    var usesGenericAuthorIcon = true

    static func == (lhs: HomeFeedVideoCardLabel, rhs: HomeFeedVideoCardLabel) -> Bool {
        lhs.metrics == rhs.metrics
            && lhs.display == rhs.display
            && lhs.showsAuthorIdentity == rhs.showsAuthorIdentity
            && lhs.usesGenericAuthorIcon == rhs.usesGenericAuthorIcon
    }

    var body: some View {
        switch metrics.mode {
        case .singleColumn:
            YouTubeStyleVideoFeedCardView(
                display: display,
                usesGenericAuthorIcon: usesGenericAuthorIcon,
                placesViewAndPublishTimeTrailing: true,
                fixedCoverAspectRatio: 16 / 9,
                fixedCoverSize: metrics.singleColumnFixedCoverSize,
                coverMaximumPixelLength: 720,
                usesHomeTypography: true,
                titleLineLimit: 1,
                usesLightweightCoverDuration: true
            )
            .equatable()
        case .borderedSingleColumn:
            VideoCardBorderedCompactBody(
                display: display,
                coverSize: metrics.borderedSingleColumnCoverSize ?? CGSize(width: 140, height: 88),
                usesGenericAuthorIcon: usesGenericAuthorIcon,
                showsRecommendReason: false,
                usesHomeTypography: true,
                usesLightweightCoverDuration: true
            )
            .equatable()
        case .doubleColumn:
            VideoCardView(
                display: display,
                showsPublishTimeInAuthorRow: true,
                showsAuthorIdentity: showsAuthorIdentity,
                usesGenericAuthorIcon: usesGenericAuthorIcon,
                showsCoverViewCountBadge: false,
                surfaceStyle: .blended,
                fixedCoverSize: metrics.doubleColumnFixedCoverSize,
                coverMaximumPixelLength: 480,
                usesLightweightCoverDuration: true
            )
            .equatable()
        case .borderedDoubleColumn:
            VideoCardView(
                display: display,
                showsPublishTimeInAuthorRow: true,
                showsAuthorIdentity: showsAuthorIdentity,
                usesGenericAuthorIcon: usesGenericAuthorIcon,
                showsCoverViewCountBadge: false,
                surfaceStyle: .bordered,
                coverAspectRatio: 16 / 10,
                fixedCoverSize: metrics.doubleColumnFixedCoverSize,
                coverMaximumPixelLength: 480,
                usesLightweightCoverDuration: true
            )
            .equatable()
        }
    }
}
