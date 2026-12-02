import SwiftUI

private struct PlayerBottomEdgeButtonRowInsetsKey: EnvironmentKey {
    static let defaultValue = EdgeInsets(top: 0, leading: 16, bottom: 8, trailing: 16)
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
    var controlsLeadingAccessory: AnyView? = nil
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
                VStack(spacing: 0) {
                    if layout.showsProgress {
                        HStack(spacing: 10) {
                            PlayerNativeEdgeTimestampLabel(
                                clock: clock,
                                metrics: metrics,
                                kind: .current,
                                isEmphasized: isScrubProgressOnlyActive
                            )

                            PlayerNativeProgressSection(
                                metrics: metrics,
                                clock: clock,
                                canSeek: canSeek,
                                sliderVisualScale: metrics.sliderVisualScale,
                                style: progressStyle,
                                reportsBoundsPreference: true,
                                onScrubStart: actions.onScrubStart,
                                onScrubChanged: actions.onScrubChanged,
                                onScrubEnded: actions.onScrubEnded,
                                onScrubCancelled: actions.onScrubCancelled
                            )
                            .id(ObjectIdentifier(clock))

                            PlayerNativeEdgeTimestampLabel(
                                clock: clock,
                                metrics: metrics,
                                kind: .duration,
                                isEmphasized: isScrubProgressOnlyActive
                            )
                        }
                        .frame(maxWidth: .infinity)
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
                                controlsLeadingAccessory: controlsLeadingAccessory,
                                controlsAccessory: controlsAccessory,
                                controlsCenterAccessory: controlsCenterAccessory,
                                hidesTimeLabel: layout.showsProgress,
                                actions: actions
                            )
                        }
                        .modifier(PlayerProgressBoundsFallbackModifier(isEnabled: !layout.showsProgress))
                    } else {
                        Color.clear
                            .frame(maxWidth: .infinity)
                            .frame(height: metrics.controlHeight)
                            .allowsHitTesting(false)
                    }
                }
                .frame(maxWidth: metrics.maxChromeWidth ?? .infinity)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.leading, bottomEdgeButtonRowInsets.leading)
                .padding(.trailing, bottomEdgeButtonRowInsets.trailing)
                .padding(.bottom, bottomEdgeButtonRowInsets.bottom)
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
                                controlsLeadingAccessory: controlsLeadingAccessory,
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
                    .frame(maxWidth: metrics.maxChromeWidth ?? .infinity)
                    .frame(maxWidth: .infinity, alignment: .center)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .biliLiquidGlassForeground(shadowOpacity: 0.20)
        .controlSize(.mini)
    }
}

private struct PlayerProgressBoundsFallbackModifier: ViewModifier {
    let isEnabled: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if isEnabled {
            content.anchorPreference(key: PlayerProgressBoundsPreferenceKey.self, value: .bounds) { $0 }
        } else {
            content
        }
    }
}
