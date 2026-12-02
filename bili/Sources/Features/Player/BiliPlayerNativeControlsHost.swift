import SwiftUI

struct BiliPlayerNativeControlsHost: View {
    @Environment(\.playerNativeControlMetrics) private var environmentControlMetrics

    let context: BiliPlayerViewRenderContext
    let renderState: BiliPlayerViewRenderState
    var actions: PlayerNativePlaybackControlsActions?
    var progressStyle: PlayerNativeProgressStyle = .standard
    var isFullscreenActiveOverride: Bool? = nil
    var usesEnvironmentControlMetrics: Bool = false

    var body: some View {
        let isFullscreenActive = isFullscreenActiveOverride ?? context.configuration.isFullscreenActive
        PlayerNativePlaybackControls(
            clock: context.viewModel.playbackClock,
            metrics: usesEnvironmentControlMetrics ? environmentControlMetrics : renderState.controlMetrics,
            layout: context.configuration.controlLayout,
            canSeek: context.surfaceState.canSeek,
            isPlaying: context.surfaceState.isPlaying,
            isDanmakuEnabled: context.configuration.isDanmakuEnabled,
            showsDanmakuButton: context.configuration.controlLayout.isLive
                && context.configuration.onShowDanmakuSettings != nil,
            canToggleFullscreen: context.configuration.canToggleFullscreen,
            isFullscreenActive: isFullscreenActive,
            controlsLeadingAccessory: context.configuration.controlsLeadingAccessory,
            controlsAccessory: context.configuration.controlsAccessory,
            controlsCenterAccessory: context.configuration.controlsCenterAccessory,
            progressStyle: progressStyle,
            actions: actions ?? nativePlaybackControlsActions
        )
    }

    private var nativePlaybackControlsActions: PlayerNativePlaybackControlsActions {
        BiliPlayerNativeControlsActionBuilder(
            viewModel: context.viewModel,
            configuration: context.configuration,
            visibilityActions: renderState.visibilityActions,
            seekPreviewModel: context.seekPreviewModel,
            seekPreviewAPI: context.seekPreviewAPI,
            seekPreviewContext: context.seekPreviewContext,
            holdCurrentFrameForSeek: context.holdCurrentFrameForSeek,
            prepareUserSeekWarmup: context.prepareUserSeekWarmup,
            resetPreparedScrubProgress: context.resetPreparedScrubProgress,
            isFullscreenActiveOverride: isFullscreenActiveOverride
        ).actions
    }
}
