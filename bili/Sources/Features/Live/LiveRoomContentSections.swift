import SwiftUI

extension LiveRoomContentView {
    func detailScrollPage(
        _ viewModel: LiveRoomViewModel,
        layoutWidth: CGFloat,
        containerHeight: CGFloat = 900,
        horizontalSizeClass: UserInterfaceSizeClass? = nil
    ) -> some View {
        let horizontalPadding = AdaptiveLayoutPolicy.horizontalInset(
            for: layoutWidth,
            horizontalSizeClass: horizontalSizeClass,
            containerHeight: containerHeight,
            adaptiveEnabled: true
        )
        return PlaybackDetailContentPage(
            layoutWidth: layoutWidth,
            horizontalPadding: horizontalPadding,
            topPadding: PlaybackDetailContentMetrics.topPadding,
            bottomPadding: 28,
            spacing: PlaybackDetailContentMetrics.spacing,
            background: VideoDetailTheme.background
        ) { contentWidth in
            liveDetailControls(viewModel, contentWidth: contentWidth)
        }
    }

    func liveDetailControls(_ viewModel: LiveRoomViewModel, contentWidth: CGFloat) -> some View {
        LiveRoomMinimalDetailHeader(viewModel: viewModel)
        .frame(width: contentWidth, alignment: .leading)
    }
}
