import SwiftUI

private struct PlayerBottomEdgeButtonRowInsetsKey: EnvironmentKey {
    static let defaultValue = EdgeInsets(top: 0, leading: 20, bottom: 10, trailing: 20)
}

private struct PlayerScrubProgressOnlyActiveKey: EnvironmentKey {
    static let defaultValue = false
}

private struct PlayerShowsControlButtonRowKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var playerBottomEdgeButtonRowInsets: EdgeInsets {
        get { self[PlayerBottomEdgeButtonRowInsetsKey.self] }
        set { self[PlayerBottomEdgeButtonRowInsetsKey.self] = newValue }
    }

    var playerScrubProgressOnlyActive: Bool {
        get { self[PlayerScrubProgressOnlyActiveKey.self] }
        set { self[PlayerScrubProgressOnlyActiveKey.self] = newValue }
    }

    var playerShowsControlButtonRow: Bool {
        get { self[PlayerShowsControlButtonRowKey.self] }
        set { self[PlayerShowsControlButtonRowKey.self] = newValue }
    }
}

struct PlayerNativePlaybackControls: View {
    @Environment(\.playerBottomEdgeButtonRowInsets) private var bottomEdgeButtonRowInsets
    @Environment(\.playerScrubProgressOnlyActive) private var isScrubProgressOnlyActive
    @Environment(\.playerShowsControlButtonRow) private var showsControlButtonRowEnvironment

    let clock: PlayerPlaybackClock
    let metrics: PlayerNativeControlMetrics
    let layout: BiliPlayerControlLayout
    let canSeek: Bool
    let isPlaying: Bool
    let isDanmakuEnabled: Bool
    let showsDanmakuButton: Bool
    let canToggleFullscreen: Bool
    let isFullscreenActive: Bool
    let controlsAccessory: AnyView?
    let controlsCenterAccessory: AnyView?
    let progressStyle: PlayerNativeProgressStyle
    let actions: PlayerNativePlaybackControlsActions

    private var showsControlButtonRow: Bool {
        showsControlButtonRowEnvironment && !isScrubProgressOnlyActive
    }

    var body: some View {
        Group {
            if progressStyle.usesEdgeToEdgeBottomAlignment {
                ZStack(alignment: .bottom) {
                    if layout.showsProgress {
                        PlayerNativeProgressSection(
                            metrics: metrics,
                            clock: clock,
                            canSeek: canSeek,
                            sliderVisualScale: metrics.sliderVisualScale,
                            style: progressStyle,
                            reportsBoundsPreference: false,
                            onScrubStart: actions.onScrubStart,
                            onScrubChanged: actions.onScrubChanged,
                            onScrubEnded: actions.onScrubEnded,
                            onScrubCancelled: actions.onScrubCancelled
                        )
                        .id(ObjectIdentifier(clock))
                    }

                    if showsControlButtonRow {
                        GlassEffectContainer(spacing: metrics.groupSpacing) {
                            PlayerNativeControlButtonRow(
                                clock: clock,
                                metrics: metrics,
                                layout: layout,
                                isPlaying: isPlaying,
                                isDanmakuEnabled: isDanmakuEnabled,
                                showsDanmakuButton: showsDanmakuButton,
                                canToggleFullscreen: canToggleFullscreen,
                                isFullscreenActive: isFullscreenActive,
                                controlsAccessory: controlsAccessory,
                                controlsCenterAccessory: controlsCenterAccessory,
                                actions: actions
                            )
                        }
                        .padding(.leading, bottomEdgeButtonRowInsets.leading)
                        .padding(.trailing, bottomEdgeButtonRowInsets.trailing)
                        .padding(.bottom, bottomEdgeButtonRowInsets.bottom)
                        .anchorPreference(key: PlayerProgressBoundsPreferenceKey.self, value: .bounds) { $0 }
                    }
                }
                .frame(maxWidth: .infinity)
            } else {
                GlassEffectContainer(spacing: metrics.groupSpacing) {
                    VStack(spacing: metrics.stackSpacing) {
                        if layout.showsProgress {
                            PlayerNativeProgressSection(
                                metrics: metrics,
                                clock: clock,
                                canSeek: canSeek,
                                sliderVisualScale: metrics.sliderVisualScale,
                                style: progressStyle,
                                onScrubStart: actions.onScrubStart,
                                onScrubChanged: actions.onScrubChanged,
                                onScrubEnded: actions.onScrubEnded,
                                onScrubCancelled: actions.onScrubCancelled
                            )
                            .id(ObjectIdentifier(clock))
                        }

                        if showsControlButtonRow {
                            PlayerNativeControlButtonRow(
                                clock: clock,
                                metrics: metrics,
                                layout: layout,
                                isPlaying: isPlaying,
                                isDanmakuEnabled: isDanmakuEnabled,
                                showsDanmakuButton: showsDanmakuButton,
                                canToggleFullscreen: canToggleFullscreen,
                                isFullscreenActive: isFullscreenActive,
                                controlsAccessory: controlsAccessory,
                                controlsCenterAccessory: controlsCenterAccessory,
                                actions: actions
                            )
                        } else {
                            Color.clear
                                .frame(maxWidth: .infinity)
                                .frame(height: metrics.controlHeight)
                                .allowsHitTesting(false)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .biliLiquidGlassForeground(shadowOpacity: 0.20)
        .controlSize(.mini)
    }
}
