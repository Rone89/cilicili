import SwiftUI

struct BiliPlayerViewRenderState {
    let controlMetrics: PlayerNativeControlMetrics
    let visibilityActions: BiliPlayerPlaybackControlsVisibilityActions
    let speedBoostActions: BiliPlayerSpeedBoostActions
    let showsActivePlaybackControls: Bool
    let showsPlayerLoadingChrome: Bool
    let showsInlineLoadingProgress: Bool

    init(
        context: BiliPlayerViewRenderContext,
        verticalSizeClass: UserInterfaceSizeClass?,
        containerSize: CGSize = .zero,
        horizontalSizeClass: UserInterfaceSizeClass? = nil
    ) {
        controlMetrics = Self.makeControlMetrics(
            configuration: context.configuration,
            verticalSizeClass: verticalSizeClass,
            containerSize: containerSize,
            horizontalSizeClass: horizontalSizeClass
        )
        visibilityActions = BiliPlayerPlaybackControlsVisibilityActions(
            playbackControlsVisibility: context.playbackControlsVisibility,
            configuration: context.configuration
        )
        speedBoostActions = BiliPlayerSpeedBoostActions(
            viewModel: context.viewModel,
            surfaceState: context.surfaceState,
            speedBoostModel: context.speedBoostModel,
            visibilityActions: visibilityActions
        )
        showsActivePlaybackControls = context.configuration.showsPlaybackControls
            && context.playbackControlsVisibility.isVisible
        showsPlayerLoadingChrome = Self.makeShowsPlayerLoadingChrome(context: context)
        showsInlineLoadingProgress = context.surfaceState.hasPresentedPlayback
            && (context.surfaceState.isBuffering || context.surfaceState.isUserSeeking)
    }

    private static func makeControlMetrics(
        configuration: BiliPlayerViewConfiguration,
        verticalSizeClass: UserInterfaceSizeClass?,
        containerSize: CGSize,
        horizontalSizeClass: UserInterfaceSizeClass?
    ) -> PlayerNativeControlMetrics {
        PlayerNativeControlMetrics.adaptive(
            for: containerSize,
            horizontalSizeClass: horizontalSizeClass,
            verticalSizeClass: verticalSizeClass,
            isFullscreen: configuration.isFullscreenActive || configuration.presentation == .fullScreen,
            isLandscapeFullscreen: configuration.fullscreenMode?.isLandscape == true,
            isLive: configuration.controlLayout.isLive
        )
    }

    private static func makeShowsPlayerLoadingChrome(
        context: BiliPlayerViewRenderContext
    ) -> Bool {
        guard context.surfaceState.isPreparing || context.surfaceState.isBuffering else { return false }
        guard !context.surfaceState.hasPresentedPlayback else { return false }
        return context.configuration.showsStartupLoadingIndicator
    }
}
