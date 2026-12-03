import SwiftUI

struct PlayerNativeControlButtonRow: View {
    let clock: PlayerPlaybackClock
    let metrics: PlayerNativeControlMetrics
    let layout: BiliPlayerControlLayout
    let isPlaying: Bool
    let isDanmakuEnabled: Bool
    let showsDanmakuButton: Bool
    let canToggleFullscreen: Bool
    let isFullscreenActive: Bool
    var controlsLeadingAccessory: AnyView? = nil
    let controlsAccessory: AnyView?
    let controlsCenterAccessory: AnyView?
    var hidesTimeLabel: Bool = false
    let actions: PlayerNativePlaybackControlsActions

    var body: some View {
        ZStack {
            HStack(spacing: metrics.controlSpacing) {
                if layout.showsPlaybackToggle {
                    PlayerNativeGlassIconButton(
                        systemName: isPlaying ? "pause.fill" : "play.fill",
                        accessibilityLabel: isPlaying ? "暂停" : "播放",
                        accessibilityIdentifier: "ui.player.playback.toggle",
                        metrics: metrics,
                        action: actions.onTogglePlayback
                    )
                }

                if let controlsLeadingAccessory {
                    controlsLeadingAccessory
                        .frame(height: metrics.controlHeight)
                }

                if layout.showsTimeLabel && !hidesTimeLabel {
                    PlayerNativeTimeLabel(clock: clock, metrics: metrics)
                        .frame(
                            width: metrics.timeLabelWidth,
                            height: metrics.controlHeight
                        )
                        .biliPlayerClearGlass(
                            interactive: false,
                            in: Capsule(),
                            isEnabled: true
                        )
                }

                if layout.isLive, let controlsAccessory {
                    controlsAccessory
                        .frame(height: metrics.controlHeight)
                }

                Spacer(minLength: 0)

                if !layout.isLive, let controlsAccessory {
                    controlsAccessory
                        .frame(height: metrics.controlHeight)
                }

                if showsDanmakuButton {
                    PlayerNativeGlassIconButton(
                        systemName: danmakuControlSymbol,
                        accessibilityLabel: layout.isLive ? "直播播放设置" : "弹幕设置",
                        accessibilityIdentifier: "ui.player.danmaku.toggle",
                        metrics: metrics,
                        action: actions.onToggleDanmaku
                    )
                }

                if canToggleFullscreen {
                    PlayerNativeGlassIconButton(
                        systemName: isFullscreenActive ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                        accessibilityLabel: isFullscreenActive ? "退出全屏" : "全屏",
                        accessibilityIdentifier: "ui.player.fullscreen.toggle",
                        metrics: metrics,
                        action: actions.onToggleFullscreen
                    )
                }
            }

            if let controlsCenterAccessory {
                controlsCenterAccessory
                    .frame(height: metrics.controlHeight)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: metrics.controlHeight)
    }

    private var danmakuControlSymbol: String {
        layout.isLive
            ? "gear"
            : (isDanmakuEnabled ? "text.bubble.fill" : "text.bubble")
    }
}
