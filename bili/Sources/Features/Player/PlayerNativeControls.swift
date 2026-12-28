import Foundation
import SwiftUI
import UIKit

nonisolated enum PlayerHardwareKeyboardCommand: String, CaseIterable, Equatable, Sendable {
    case togglePlayPause
    case seekBackward
    case seekForward
    case toggleFullscreen
    case toggleMute
    case toggleDanmaku
    var seekDeltaSeconds: Double? {
        switch self {
        case .seekBackward: -5
        case .seekForward: 5
        default: nil
        }
    }
}

nonisolated enum PlayerHardwareKeyboardPolicy {
    static let defaultSeekStepSeconds: Double = 5
    static func shouldHandleCommand(isTextInputActive: Bool, hasBlockingModal: Bool) -> Bool {
        !isTextInputActive && !hasBlockingModal
    }
    static func resolvedSeekTarget(currentTime: Double, duration: Double?, deltaSeconds: Double) -> Double {
        let base = currentTime.isFinite ? currentTime : 0
        let raw = base + deltaSeconds
        if let duration, duration.isFinite, duration > 0 {
            return min(max(raw, 0), duration)
        }
        return max(raw, 0)
    }
}

/// Match optical bounds across filled, outlined and custom symbols without resizing their hit targets.
nonisolated enum PlayerControlIcon {
    static func pointSize(_ symbol: String, base: CGFloat) -> CGFloat {
        let scale: CGFloat
        switch symbol {
        case "play.fill": scale = 1.10
        case "pause.fill": scale = 1.14
        case "arrow.up.left.and.arrow.down.right", "arrow.down.right.and.arrow.up.left": scale = 1.08
        case "gear": scale = 0.90
        case "DanmakuCompose", "captions.bubble", "captions.bubble.fill", "text.bubble", "text.bubble.fill":
            scale = 0.94
        case "tv.badge.wifi", "rectangle.portrait.rotate": scale = 0.82
        default: scale = 1
        }
        return (base * scale * 2).rounded() / 2
    }

    static func configuration(_ symbol: String, base: CGFloat) -> UIImage.SymbolConfiguration {
        UIImage.SymbolConfiguration(pointSize: pointSize(symbol, base: base), weight: .semibold, scale: .medium)
    }
}

nonisolated struct PlayerNativeControlMetrics: Equatable {
    let controlHeight, progressControlHeight, sliderVisualScale, iconSize: CGFloat
    let timeFont: Font
    let stackSpacing, groupSpacing, controlSpacing, timeLabelWidth, qualityButtonMaxWidth: CGFloat
    let qualityHorizontalPadding: CGFloat
    var horizontalEdgeInset: CGFloat = 20
    var maxChromeWidth: CGFloat? = nil
    static let portrait = PlayerNativeControlMetrics(
        controlHeight: 36, progressControlHeight: 26, sliderVisualScale: 0.90, iconSize: 15.5,
        timeFont: .caption.monospacedDigit(), stackSpacing: 6, groupSpacing: 12, controlSpacing: 10, timeLabelWidth: 108,
        qualityButtonMaxWidth: 112, qualityHorizontalPadding: 9)
    static let livePortrait = PlayerNativeControlMetrics(
        controlHeight: 36, progressControlHeight: 26, sliderVisualScale: 0.90, iconSize: 15,
        timeFont: .caption.monospacedDigit(), stackSpacing: 7, groupSpacing: 12, controlSpacing: 8, timeLabelWidth: 104,
        qualityButtonMaxWidth: 112, qualityHorizontalPadding: 9)
    static let landscape = PlayerNativeControlMetrics(
        controlHeight: 40, progressControlHeight: 28, sliderVisualScale: 0.96, iconSize: 17,
        timeFont: .caption.monospacedDigit(), stackSpacing: 8, groupSpacing: 14, controlSpacing: 10, timeLabelWidth: 96,
        qualityButtonMaxWidth: 112, qualityHorizontalPadding: 11, horizontalEdgeInset: 28, maxChromeWidth: 960)
    private static let mediumFullscreenFallback = PlayerNativeControlMetrics(
        controlHeight: 38, progressControlHeight: 28, sliderVisualScale: 0.94, iconSize: 16,
        timeFont: .caption.monospacedDigit(), stackSpacing: 8, groupSpacing: 14, controlSpacing: 8, timeLabelWidth: 112,
        qualityButtonMaxWidth: 104, qualityHorizontalPadding: 10)
    nonisolated static func adaptive(for containerSize: CGSize, horizontalSizeClass: UserInterfaceSizeClass? = nil,
        verticalSizeClass: UserInterfaceSizeClass? = nil, isFullscreen: Bool = false,
        isLandscapeFullscreen: Bool = false, isLive: Bool = false) -> PlayerNativeControlMetrics {
        let width = containerSize.width
        guard width > 0 else {
            if isLandscapeFullscreen || verticalSizeClass == .compact { return .landscape }
            if isLive { return .livePortrait }
            return isFullscreen ? .mediumFullscreenFallback : .portrait
        }
        let height = containerSize.height > 0 ? containerSize.height : 900
        let adaptiveInset = AdaptiveLayoutPolicy.horizontalInset(
            for: width, horizontalSizeClass: horizontalSizeClass, containerHeight: height, adaptiveEnabled: true)
        if (width >= 1120 && (isFullscreen || isLandscapeFullscreen)) || (!isFullscreen && width >= 960) {
            return PlayerNativeControlMetrics(
                controlHeight: 44, progressControlHeight: 30, sliderVisualScale: 1.0, iconSize: 18,
                timeFont: .footnote.monospacedDigit(), stackSpacing: 10, groupSpacing: 16, controlSpacing: 10,
                timeLabelWidth: 104, qualityButtonMaxWidth: 104, qualityHorizontalPadding: 12,
                horizontalEdgeInset: max(adaptiveInset, 32), maxChromeWidth: nil)
        }
        if isLandscapeFullscreen || verticalSizeClass == .compact {
            return PlayerNativeControlMetrics(
                controlHeight: 40, progressControlHeight: 28, sliderVisualScale: 0.96, iconSize: 17,
                timeFont: .caption.monospacedDigit(), stackSpacing: 8, groupSpacing: 14, controlSpacing: 10,
                timeLabelWidth: 96, qualityButtonMaxWidth: 112, qualityHorizontalPadding: 11,
                horizontalEdgeInset: width >= 840 ? 28 : max(adaptiveInset, 20),
                maxChromeWidth: horizontalSizeClass == .regular ? nil : 960)
        }
        if isFullscreen || width >= 560 {
            return PlayerNativeControlMetrics(
                controlHeight: 38, progressControlHeight: 28, sliderVisualScale: 0.94, iconSize: 16,
                timeFont: .caption.monospacedDigit(), stackSpacing: 8, groupSpacing: 14, controlSpacing: 8,
                timeLabelWidth: 112, qualityButtonMaxWidth: 104, qualityHorizontalPadding: 10,
                horizontalEdgeInset: adaptiveInset,
                maxChromeWidth: (horizontalSizeClass == .regular || width < 720) ? nil : 880)
        }
        if width >= 414 {
            return PlayerNativeControlMetrics(
                controlHeight: 36, progressControlHeight: 26, sliderVisualScale: 0.90, iconSize: 15.5,
                timeFont: .caption.monospacedDigit(), stackSpacing: 6, groupSpacing: 12, controlSpacing: 10,
                timeLabelWidth: 108, qualityButtonMaxWidth: 112, qualityHorizontalPadding: 9)
        }
        if width >= 390 {
            return PlayerNativeControlMetrics(
                controlHeight: 34, progressControlHeight: 24, sliderVisualScale: 0.88, iconSize: 15,
                timeFont: .caption2.monospacedDigit(), stackSpacing: 6, groupSpacing: 10, controlSpacing: 10,
                timeLabelWidth: 104, qualityButtonMaxWidth: 72, qualityHorizontalPadding: 8, horizontalEdgeInset: 16)
        }
        return PlayerNativeControlMetrics(
            controlHeight: isLive ? 34 : 32, progressControlHeight: 24, sliderVisualScale: 0.86, iconSize: 14,
            timeFont: .caption2.monospacedDigit(), stackSpacing: 6, groupSpacing: 10, controlSpacing: 12,
            timeLabelWidth: 104, qualityButtonMaxWidth: 68, qualityHorizontalPadding: 8, horizontalEdgeInset: 16)
    }
    func sized(controlHeight: CGFloat, iconSize: CGFloat) -> PlayerNativeControlMetrics {
        PlayerNativeControlMetrics(controlHeight: controlHeight, progressControlHeight: progressControlHeight,
            sliderVisualScale: sliderVisualScale, iconSize: iconSize, timeFont: timeFont, stackSpacing: stackSpacing,
            groupSpacing: groupSpacing, controlSpacing: controlSpacing, timeLabelWidth: timeLabelWidth,
            qualityButtonMaxWidth: qualityButtonMaxWidth, qualityHorizontalPadding: qualityHorizontalPadding,
            horizontalEdgeInset: horizontalEdgeInset, maxChromeWidth: maxChromeWidth)
    }
}

private struct PlayerNativeControlMetricsKey: EnvironmentKey { static let defaultValue =
    PlayerNativeControlMetrics.portrait }
private struct PlayerBottomEdgeButtonRowInsetsKey: EnvironmentKey {
    static let defaultValue = EdgeInsets(top: 0, leading: 16, bottom: 8, trailing: 16)
}
private struct PlayerScrubProgressOnlyActiveKey: EnvironmentKey { static let defaultValue = false }
private struct PlayerShowsControlButtonRowKey: EnvironmentKey { static let defaultValue = true }
private struct PlayerControlsAcceptHitTestingKey: EnvironmentKey { static let defaultValue = true }

extension EnvironmentValues {
    var playerNativeControlMetrics: PlayerNativeControlMetrics {
        get { self[PlayerNativeControlMetricsKey.self] }
        set { self[PlayerNativeControlMetricsKey.self] = newValue }
    }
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
    var playerControlsAcceptHitTesting: Bool {
        get { self[PlayerControlsAcceptHitTestingKey.self] }
        set { self[PlayerControlsAcceptHitTestingKey.self] = newValue }
    }
}

struct PlayerNativePlaybackControlsActions {
    let onScrubStart: (Double) -> Void
    let onScrubChanged: (Double) -> Void
    let onScrubEnded: (Double) -> Void
    let onScrubCancelled: () -> Void
    var onFineScrubScaleChanged: ((Double) -> Void)? = nil
    let onTogglePlayback: () -> Void
    let onToggleDanmaku: () -> Void
    let onToggleFullscreen: () -> Void
}

struct BiliPlayerNativeControlsActionBuilder {
    let viewModel: PlayerStateViewModel
    let configuration: BiliPlayerViewConfiguration
    let visibilityActions: BiliPlayerPlaybackControlsVisibilityActions
    let seekPreviewModel: PlayerSeekPreviewModel
    let seekPreviewAPI: BiliAPIClient?
    let seekPreviewContext: PlayerSeekPreviewContext?
    let holdCurrentFrameForSeek: () -> Void
    let prepareUserSeekWarmup: (Double, Bool) -> Void
    let resetPreparedScrubProgress: () -> Void
    var isFullscreenActiveOverride: Bool? = nil
    var actions: PlayerNativePlaybackControlsActions {
        let resolvedDuration = { viewModel.playbackClock.duration ?? viewModel.displayDuration ?? 0 }
        return PlayerNativePlaybackControlsActions(onScrubStart: { progress in
                guard !viewModel.isTerminated else { return }
                seekPreviewModel.beginScrub(
                    api: seekPreviewAPI, context: seekPreviewContext, source: .nativeProgress, progress: progress,
                    duration: resolvedDuration())
                visibilityActions.markInteraction(keepsVisible: true)
                prepareUserSeekWarmup(progress, true)
                viewModel.beginUserScrubInteraction(source: .nativeProgress)
            }, onScrubChanged: { progress in
                guard !viewModel.isTerminated else { return }
                seekPreviewModel.updateScrub(progress: progress, duration: resolvedDuration())
                prepareUserSeekWarmup(progress, false)
                viewModel.updateLiveScrubPreview(toProgress: progress)
            }, onScrubEnded: { progress in
                seekPreviewModel.endScrub()
                guard !viewModel.isTerminated else {
                    resetPreparedScrubProgress()
                    return }
                prepareUserSeekWarmup(progress, true)
                holdCurrentFrameForSeek()
                viewModel.seekAfterSliderCommit(to: progress)
                resetPreparedScrubProgress()
                visibilityActions.markInteraction()
            }, onScrubCancelled: { seekPreviewModel.endScrub() }, onFineScrubScaleChanged: { scale in
                seekPreviewModel.updateFineScrubScale(scale)
            }, onTogglePlayback: {
                guard !viewModel.isTerminated else { return }
                visibilityActions.markInteraction()
                viewModel.togglePlayback()
            }, onToggleDanmaku: {
                guard !viewModel.isTerminated else { return }
                if let onShow = configuration.onShowDanmakuSettings {
                    visibilityActions.markInteraction(keepsVisible: true)
                    onShow()
                } else {
                    visibilityActions.markInteraction()
                    configuration.onToggleDanmaku?()
                }
            }, onToggleFullscreen: {
                guard !viewModel.isTerminated else { return }
                visibilityActions.hideForRotation()
                if isFullscreenActiveOverride ?? configuration.isFullscreenActive {
                    configuration.onExitFullscreen?()
                } else { configuration.onRequestFullscreen?() }
            })
    }
}

struct BiliPlayerNativeControlsHost: View {
    @Environment(\.playerNativeControlMetrics) private var environmentControlMetrics
    let context: BiliPlayerViewRenderContext
    let renderState: BiliPlayerViewRenderState
    var actions: PlayerNativePlaybackControlsActions?
    var progressStyle: PlayerNativeProgressStyle = .standard
    var isFullscreenActiveOverride: Bool? = nil
    var usesEnvironmentControlMetrics = false
    var body: some View {
        let cfg = context.configuration
        let resolvedActions = actions ?? BiliPlayerNativeControlsActionBuilder(
                viewModel: context.viewModel, configuration: cfg, visibilityActions: renderState.visibilityActions,
                seekPreviewModel: context.seekPreviewModel, seekPreviewAPI: context.seekPreviewAPI,
                seekPreviewContext: context.seekPreviewContext,
                    holdCurrentFrameForSeek: context.holdCurrentFrameForSeek,
                prepareUserSeekWarmup: context.prepareUserSeekWarmup,
                resetPreparedScrubProgress: context.resetPreparedScrubProgress,
                isFullscreenActiveOverride: isFullscreenActiveOverride).actions
        PlayerNativePlaybackControls(clock: context.viewModel.playbackClock,
            metrics: usesEnvironmentControlMetrics ? environmentControlMetrics : renderState.controlMetrics,
            layout: cfg.controlLayout, canSeek: context.surfaceState.canSeek, isPlaying: context.surfaceState.isPlaying,
            isDanmakuEnabled: cfg.isDanmakuEnabled,
            showsDanmakuButton: cfg.controlLayout.isLive && cfg.onShowDanmakuSettings != nil,
            canToggleFullscreen: cfg.canToggleFullscreen,
            isFullscreenActive: isFullscreenActiveOverride ?? cfg.isFullscreenActive,
            controlsLeadingAccessory: cfg.controlsLeadingAccessory, controlsAccessory: cfg.controlsAccessory,
            controlsCenterAccessory: cfg.controlsCenterAccessory, progressStyle: progressStyle,
                actions: resolvedActions)
    }
}

struct PlayerNativeGlassIconButton: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let systemName, accessibilityLabel: String
    var accessibilityIdentifier: String? = nil
    var usesSymbolReplaceTransition = false
    let metrics: PlayerNativeControlMetrics
    let action: () -> Void
    @ViewBuilder var body: some View {
        let icon = Image(systemName: systemName)
            .font(.system(size: PlayerControlIcon.pointSize(systemName, base: metrics.iconSize), weight: .semibold))
            .imageScale(.medium)
            .frame(width: metrics.controlHeight, height: metrics.controlHeight)
        let btn = Button(action: action) {
            if usesSymbolReplaceTransition && !reduceMotion {
                icon.contentTransition(.symbolEffect(.replace))
            } else {
                icon
            }
        }.biliPlayerCompactGlassCircle(metrics: metrics).accessibilityLabel(accessibilityLabel)
        if let accessibilityIdentifier { btn.accessibilityIdentifier(accessibilityIdentifier) } else { btn }
    }
}

struct PlayerNativeTimeLabel: View {
    @ObservedObject var clock: PlayerPlaybackClock
    let metrics: PlayerNativeControlMetrics
    private var currentText: String { BiliFormatters.duration(Int(clock.displayCurrentTime.rounded())) }
    private var fullTimeText: String {
        guard let duration = clock.duration, duration > 0 else { return "\(currentText) / --:--" }
        return "\(currentText) / \(BiliFormatters.duration(Int(duration.rounded())))"
    }
    var body: some View {
        ViewThatFits(in: .horizontal) {
            Text(fullTimeText)
            Text(currentText)
        }.font(metrics.timeFont).biliLiquidGlassForeground(shadowOpacity: 0.20).lineLimit(1).minimumScaleFactor(0.82)
            .accessibilityLabel("播放时间 \(fullTimeText)")
    }
}

struct PlayerNativeEdgeTimestampLabel: View {
    enum Kind {
        case current
        case duration
    }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var clock: PlayerPlaybackClock
    let metrics: PlayerNativeControlMetrics
    let kind: Kind
    let isEmphasized: Bool
    private var displayText: String {
        switch kind {
        case .current: return BiliFormatters.duration(Int(clock.displayCurrentTime.rounded()))
        case .duration: guard let duration = clock.duration, duration > 0 else { return "--:--" }
            return BiliFormatters.duration(Int(duration.rounded()))
        }
    }
    var body: some View {
        Text(displayText).font(metrics.timeFont.weight(isEmphasized ? .semibold : .medium))
            .foregroundStyle(Color.white.opacity(isEmphasized ? 1.0 : 0.88))
            .scaleEffect(isEmphasized ? 1.08 : 1.0)
            .shadow(color: .black.opacity(0.45), radius: 2, y: 1).lineLimit(1).fixedSize(horizontal: true,
                vertical: false)
            .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: isEmphasized)
            .allowsHitTesting(false).accessibilityLabel(kind == .current ? "当前时间 \(displayText)" : "总时长 \(displayText)")
    }
}

/// Replaces the bottom-right fullscreen button, e.g. the portrait player's rotate button for landscape videos.
struct PlayerFullscreenToggleOverride {
    let systemName, accessibilityLabel, accessibilityIdentifier: String
    let action: () -> Void
}

extension EnvironmentValues {
    @Entry var playerFullscreenToggleOverride: PlayerFullscreenToggleOverride? = nil
    @Entry var playerPortraitFeedEntry: PlayerPortraitFeedEntry? = nil
    /// Shown above the progress bar with the other controls, e.g. the portrait player's uploader row.
    @Entry var playerControlsTopAccessory: AnyView? = nil
    /// Shown below the playback button row with the other controls, e.g. the portrait player's bottom toolbar.
    @Entry var playerControlsBottomAccessory: AnyView? = nil
    /// Hides the trailing fullscreen/collapse button when collapse already lives in the top-leading bar.
    @Entry var playerHidesFullscreenToggle = false
    /// Hides the entire playback button row (e.g. portrait swipe-feed mode where actions live in top/bottom toolbars).
    @Entry var playerHidesControlButtonRow = false
    /// Uses a refined 3.5 pt idle hairline track (expanding to 8 pt while scrubbing) in portrait feed playback.
    @Entry var playerProgressCompactTrack = false
}

/// The detail player's 竖屏 button next to fullscreen (Issue #78).
struct PlayerPortraitFeedEntry {
    let action: () -> Void
}

/// Same size as the other round buttons, so the row keeps its width on every iPhone. The symbol is the
/// official client's: four corner brackets around a portrait rectangle.
struct PlayerPortraitFeedEntryButton: View {
    let metrics: PlayerNativeControlMetrics
    let action: () -> Void
    var body: some View {
        Button {
            Haptics.light()
            action()
        } label: {
            PlayerPortraitFeedEntrySymbol(
                width: (metrics.iconSize * 0.80).rounded(), height: metrics.iconSize
            ).frame(width: metrics.controlHeight, height: metrics.controlHeight)
                .biliLiquidGlassForeground(shadowOpacity: 0.20)
        }.biliPlayerCompactGlassCircle(metrics: metrics)
            .accessibilityLabel("竖屏播放").accessibilityHint("全屏竖着播放，上下滑动切换视频")
            .accessibilityIdentifier("ui.player.portraitFeed.enter")
    }
}

struct PlayerPortraitFeedEntrySymbol: View {
    let width, height: CGFloat
    var body: some View {
        let arm = min(width, height) * 0.4
        Path { path in
            path.move(to: CGPoint(x: 0, y: arm))
            path.addLine(to: .zero)
            path.addLine(to: CGPoint(x: arm, y: 0))
            path.move(to: CGPoint(x: width - arm, y: 0))
            path.addLine(to: CGPoint(x: width, y: 0))
            path.addLine(to: CGPoint(x: width, y: arm))
            path.move(to: CGPoint(x: width, y: height - arm))
            path.addLine(to: CGPoint(x: width, y: height))
            path.addLine(to: CGPoint(x: width - arm, y: height))
            path.move(to: CGPoint(x: arm, y: height))
            path.addLine(to: CGPoint(x: 0, y: height))
            path.addLine(to: CGPoint(x: 0, y: height - arm))
        }.stroke(style: StrokeStyle(lineWidth: height * 0.12, lineCap: .round, lineJoin: .round))
            .frame(width: width, height: height).accessibilityHidden(true)
    }
}

nonisolated enum PlayerPortraitFeedEntryLayoutPolicy {
    /// With the extra portrait-entry button the row tightens its gaps so it fits every iPhone width cleanly.
    static let maximumRowSpacing: CGFloat = 8
    static func rowSpacing(controlSpacing: CGFloat, showsEntry: Bool) -> CGFloat {
        showsEntry ? min(controlSpacing, maximumRowSpacing) : controlSpacing
    }
}

struct PlayerNativeControlButtonRow: View {
    @Environment(\.playerFullscreenToggleOverride) private var fullscreenToggleOverride
    @Environment(\.playerPortraitFeedEntry) private var portraitFeedEntry
    @Environment(\.playerHidesFullscreenToggle) private var hidesFullscreenToggle
    let clock: PlayerPlaybackClock
    let metrics: PlayerNativeControlMetrics
    let layout: BiliPlayerControlLayout
    let isPlaying, isDanmakuEnabled, showsDanmakuButton, canToggleFullscreen, isFullscreenActive: Bool
    var controlsLeadingAccessory: AnyView? = nil
    let controlsAccessory, controlsCenterAccessory: AnyView?
    var hidesTimeLabel = false
    let actions: PlayerNativePlaybackControlsActions
    private var showsPortraitFeedEntry: Bool {
        canToggleFullscreen && !isFullscreenActive && portraitFeedEntry != nil
    }
    var body: some View {
        ZStack {
            HStack(
                spacing: PlayerPortraitFeedEntryLayoutPolicy.rowSpacing(
                    controlSpacing: metrics.controlSpacing, showsEntry: showsPortraitFeedEntry)
            ) {
                if layout.showsPlaybackToggle {
                    PlayerNativeGlassIconButton(systemName: isPlaying ? "pause.fill" : "play.fill",
                        accessibilityLabel: isPlaying ? "暂停" : "播放",
                        accessibilityIdentifier: "ui.player.playback.toggle",
                        usesSymbolReplaceTransition: true,
                        metrics: metrics,
                        action: actions.onTogglePlayback)
                }
                if let controlsLeadingAccessory { controlsLeadingAccessory.frame(height: metrics.controlHeight) }
                if layout.showsTimeLabel && !hidesTimeLabel {
                    PlayerNativeTimeLabel(clock: clock, metrics: metrics)
                        .frame(width: metrics.timeLabelWidth, height: metrics.controlHeight)
                        .biliPlayerClearGlass(interactive: false, in: Capsule(), isEnabled: true)
                }
                if layout.isLive, let controlsAccessory { controlsAccessory.frame(height: metrics.controlHeight) }
                Spacer(minLength: 0)
                if !layout.isLive, let controlsAccessory { controlsAccessory.frame(height: metrics.controlHeight) }
                if showsDanmakuButton {
                    PlayerNativeGlassIconButton(
                        systemName: layout.isLive ? "gear" : (isDanmakuEnabled ? "text.bubble.fill" : "text.bubble"),
                        accessibilityLabel: layout.isLive ? "直播播放设置" : "弹幕设置",
                        accessibilityIdentifier: "ui.player.danmaku.toggle", metrics: metrics,
                        action: actions.onToggleDanmaku)
                }
                if showsPortraitFeedEntry, let portraitFeedEntry {
                    PlayerPortraitFeedEntryButton(metrics: metrics, action: portraitFeedEntry.action)
                }
                let effectiveCanToggleFullscreen = canToggleFullscreen && !hidesFullscreenToggle
                if effectiveCanToggleFullscreen, let fullscreenToggleOverride {
                    PlayerNativeGlassIconButton(
                        systemName: fullscreenToggleOverride.systemName,
                        accessibilityLabel: fullscreenToggleOverride.accessibilityLabel,
                        accessibilityIdentifier: fullscreenToggleOverride.accessibilityIdentifier, metrics: metrics,
                        action: fullscreenToggleOverride.action)
                } else if effectiveCanToggleFullscreen {
                    PlayerNativeGlassIconButton(systemName: isFullscreenActive
                            ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                        accessibilityLabel: isFullscreenActive ? "退出全屏" : "全屏",
                        accessibilityIdentifier: "ui.player.fullscreen.toggle", metrics: metrics,
                        action: actions.onToggleFullscreen)
                }
            }
            if let controlsCenterAccessory { controlsCenterAccessory.frame(height: metrics.controlHeight) }
        }.frame(maxWidth: .infinity).frame(height: metrics.controlHeight)
    }
}

struct PlayerNativePlaybackControls: View {
    @Environment(\.playerControlsTopAccessory) private var topAccessory
    @Environment(\.playerControlsBottomAccessory) private var bottomAccessory
    @Environment(\.playerBottomEdgeButtonRowInsets) private var bottomEdgeButtonRowInsets
    @Environment(\.playerScrubProgressOnlyActive) private var isScrubProgressOnlyActive
    @Environment(\.playerShowsControlButtonRow) private var showsControlButtonRowEnvironment
    @Environment(\.playerHidesControlButtonRow) private var hidesControlButtonRow
    let clock: PlayerPlaybackClock
    let metrics: PlayerNativeControlMetrics
    let layout: BiliPlayerControlLayout
    let canSeek, isPlaying, isDanmakuEnabled, showsDanmakuButton, canToggleFullscreen, isFullscreenActive: Bool
    var controlsLeadingAccessory: AnyView? = nil
    let controlsAccessory, controlsCenterAccessory: AnyView?
    let progressStyle: PlayerNativeProgressStyle
    let actions: PlayerNativePlaybackControlsActions
    private var showsControlButtonRow: Bool { showsControlButtonRowEnvironment && !isScrubProgressOnlyActive }
    private var progressSection: some View {
        let height = progressStyle.usesEdgeToEdgeBottomAlignment
            ? PlayerNativeProgressSlider.bottomEdgeLayoutHeight : metrics.progressControlHeight
        return PlayerNativeProgressSlider(
            clock: clock, canSeek: canSeek, sliderVisualScale: metrics.sliderVisualScale, style: progressStyle,
            onScrubStart: actions.onScrubStart, onScrubChanged: actions.onScrubChanged,
            onScrubEnded: actions.onScrubEnded, onScrubCancelled: actions.onScrubCancelled,
            onFineScrubScaleChanged: actions.onFineScrubScaleChanged
        ).frame(maxWidth: .infinity).frame(height: height)
            .anchorPreference(key: PlayerProgressBoundsPreferenceKey.self, value: .bounds) { $0 }
            .accessibilityIdentifier("ui.player.progress").id(ObjectIdentifier(clock))
    }
    private func buttonRow(hidesTimeLabel: Bool) -> some View {
        PlayerNativeControlButtonRow(
            clock: clock, metrics: metrics, layout: layout, isPlaying: isPlaying, isDanmakuEnabled: isDanmakuEnabled,
            showsDanmakuButton: showsDanmakuButton, canToggleFullscreen: canToggleFullscreen,
            isFullscreenActive: isFullscreenActive, controlsLeadingAccessory: controlsLeadingAccessory,
            controlsAccessory: controlsAccessory, controlsCenterAccessory: controlsCenterAccessory,
            hidesTimeLabel: hidesTimeLabel, actions: actions)
    }
    var body: some View {
        let placeholderRow = Color.clear.frame(maxWidth: .infinity).frame(height: metrics.controlHeight)
            .allowsHitTesting(false)
        Group {
            if progressStyle.usesEdgeToEdgeBottomAlignment {
                VStack(spacing: 2) {
                    if let topAccessory, !isScrubProgressOnlyActive {
                        topAccessory.frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 8)
                    }
                    if layout.showsProgress {
                        HStack(spacing: 10) {
                            PlayerNativeEdgeTimestampLabel(
                                clock: clock, metrics: metrics, kind: .current, isEmphasized: isScrubProgressOnlyActive)
                            progressSection
                            PlayerNativeEdgeTimestampLabel(
                                clock: clock, metrics: metrics, kind: .duration,
                                    isEmphasized: isScrubProgressOnlyActive)
                        }.frame(maxWidth: .infinity)
                    }
                    if !hidesControlButtonRow {
                        if showsControlButtonRow {
                            let container = GlassEffectContainer(spacing: metrics.groupSpacing) {
                                buttonRow(hidesTimeLabel: layout.showsProgress)
                            }
                            if !layout.showsProgress {
                                container.anchorPreference(key: PlayerProgressBoundsPreferenceKey.self,
                                    value: .bounds) { $0 }
                            } else { container }
                        } else { placeholderRow }
                    }
                    if let bottomAccessory, !isScrubProgressOnlyActive {
                        bottomAccessory.frame(maxWidth: .infinity).padding(.top, 10)
                    }
                }.frame(maxWidth: metrics.maxChromeWidth ?? .infinity).frame(maxWidth: .infinity, alignment: .center)
                    .padding(.leading, bottomEdgeButtonRowInsets.leading)
                    .padding(.trailing, bottomEdgeButtonRowInsets.trailing)
                    .padding(.bottom, bottomEdgeButtonRowInsets.bottom).frame(maxWidth: .infinity)
            } else {
                GlassEffectContainer(spacing: metrics.groupSpacing) {
                    VStack(spacing: metrics.stackSpacing) {
                        if let topAccessory, !isScrubProgressOnlyActive {
                            topAccessory.frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if layout.showsProgress { progressSection }
                        if !hidesControlButtonRow {
                            if showsControlButtonRow { buttonRow(hidesTimeLabel: false) } else { placeholderRow }
                        }
                        if let bottomAccessory, !isScrubProgressOnlyActive {
                            bottomAccessory.frame(maxWidth: .infinity).padding(.top, 6)
                        }
                    }.frame(maxWidth: metrics.maxChromeWidth ?? .infinity).frame(maxWidth: .infinity,
                        alignment: .center)
                }
            }
        }.frame(maxWidth: .infinity).biliLiquidGlassForeground(shadowOpacity: 0.20).controlSize(.mini)
    }
}

enum PlayerNativeProgressScrubCalculator {
    static let halfSpeedLiftThreshold: CGFloat = 32
    static let quarterSpeedLiftThreshold: CGFloat = 64
    static func progress(locationX: CGFloat, width: CGFloat) -> Double {
        width > 0 ? min(max(Double(locationX / width), 0), 1) : 0
    }
    static func fineScrubScale(verticalLift: CGFloat) -> Double {
        if verticalLift >= quarterSpeedLiftThreshold { return 0.25 }
        return verticalLift >= halfSpeedLiftThreshold ? 0.5 : 1.0
    }
    static func adjustedProgress(
        anchorProgress: Double, anchorX: CGFloat, currentX: CGFloat, width: CGFloat, scale: Double) -> Double {
        guard width > 0 else { return 0 }
        return min(max(anchorProgress + Double((currentX - anchorX) / width) * scale, 0), 1)
    }
}

private struct PlayerNativeProgressScrubbingState {
    var editingProgress = 0.0
    var isEditing = false
    var hasReportedScrubStart = false
    private var lastReportedChangeProgress: Double?
    mutating func beginScrub(at progress: Double, canSeek: Bool, onScrubStart: (Double) -> Void) {
        guard canSeek else { return }
        let clamped = min(max(progress, 0), 1)
        isEditing = true
        editingProgress = clamped
        guard !hasReportedScrubStart else { return }
        hasReportedScrubStart = true
        lastReportedChangeProgress = nil
        onScrubStart(clamped)
    }
    mutating func finishScrub(at progress: Double, canSeek: Bool, onScrubEnded: (Double) -> Void) {
        guard canSeek else { return }
        let clamped = min(max(progress, 0), 1)
        editingProgress = clamped
        reset()
        onScrubEnded(clamped)
    }
    mutating func shouldReportChange(at progress: Double, minimumDelta: Double) -> Bool {
        let clamped = min(max(progress, 0), 1)
        if let last = lastReportedChangeProgress, abs(clamped - last) < minimumDelta { return false }
        lastReportedChangeProgress = clamped
        return true
    }
    mutating func reset() {
        hasReportedScrubStart = false
        isEditing = false
        lastReportedChangeProgress = nil
    }
}

/// Zero-cost transparent marker view placed behind interactive horizontal controls (such as the progress slider)
/// so full-width `interactiveContentPopGestureRecognizer` excludes their exact frame without interfering with SwiftUI hit-testing.
final class PlayerSystemBackExclusionRegionView: UIView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

private struct PlayerSystemBackExclusionRegionHost: UIViewRepresentable {
    let isActive: Bool
    func makeUIView(context _: Context) -> PlayerSystemBackExclusionRegionView {
        let view = PlayerSystemBackExclusionRegionView()
        view.isHidden = !isActive
        return view
    }
    func updateUIView(_ uiView: PlayerSystemBackExclusionRegionView, context _: Context) {
        uiView.isHidden = !isActive
    }
}

private struct PlayerNativeProgressGestureCaptureLayer: View {
    @Environment(\.playerControlsAcceptHitTesting) private var controlsAcceptHitTesting
    private struct FineScrubSession {
        var anchorProgress: Double
        var anchorX, startY: CGFloat
        var scale: Double
    }
    let isEnabled: Bool
    var verticalHitPadding: CGFloat = -8
    var usesFineScrubbing = false
    let onScrubChanged: (Double) -> Void
    let onScrubEnded: (Double) -> Void
    var onFineScrubScaleChanged: ((Double) -> Void)? = nil
    @State private var activeFineScrubSession: FineScrubSession?
    var body: some View {
        GeometryReader { proxy in
            Color.clear
                .background(PlayerSystemBackExclusionRegionHost(isActive: isEnabled && controlsAcceptHitTesting))
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                    if isEnabled { onScrubChanged(resolvedScrubChangedProgress(for: value, width: proxy.size.width)) }
                }.onEnded { value in
                    if isEnabled {
                        onScrubEnded(resolvedScrubEndedProgress(for: value, width: proxy.size.width))
                    } else {
                        activeFineScrubSession = nil
                        onFineScrubScaleChanged?(1.0)
                    }
                }).allowsHitTesting(isEnabled)
        }.padding(.vertical, verticalHitPadding)
            .onChange(of: isEnabled) { _, enabled in
                if !enabled {
                    activeFineScrubSession = nil
                    onFineScrubScaleChanged?(1.0)
                }
            }
            .onDisappear {
                activeFineScrubSession = nil
                onFineScrubScaleChanged?(1.0)
            }
    }
    private func resolvedScrubChangedProgress(for value: DragGesture.Value, width: CGFloat) -> Double {
        guard usesFineScrubbing else {
            return PlayerNativeProgressScrubCalculator.progress(locationX: value.location.x, width: width)
        }
        var session = activeFineScrubSession
            ?? FineScrubSession(anchorProgress: PlayerNativeProgressScrubCalculator.progress(
                    locationX: value.startLocation.x, width: width),
                anchorX: value.startLocation.x, startY: value.startLocation.y, scale: 1.0)
        let newScale = PlayerNativeProgressScrubCalculator.fineScrubScale(
            verticalLift: max(0, session.startY - value.location.y))
        let current = PlayerNativeProgressScrubCalculator.adjustedProgress(
            anchorProgress: session.anchorProgress, anchorX: session.anchorX, currentX: value.location.x, width: width,
            scale: session.scale)
        if newScale != session.scale {
            session.anchorProgress = current
            session.anchorX = value.location.x
            session.scale = newScale
            onFineScrubScaleChanged?(newScale)
            Haptics.light()
        }
        activeFineScrubSession = session
        return current
    }
    private func resolvedScrubEndedProgress(for value: DragGesture.Value, width: CGFloat) -> Double {
        defer {
            activeFineScrubSession = nil
            onFineScrubScaleChanged?(1.0)
        }
        guard usesFineScrubbing, let session = activeFineScrubSession else {
            return PlayerNativeProgressScrubCalculator.progress(locationX: value.location.x, width: width)
        }
        return PlayerNativeProgressScrubCalculator.adjustedProgress(
            anchorProgress: session.anchorProgress, anchorX: session.anchorX, currentX: value.location.x, width: width,
            scale: session.scale)
    }
}

nonisolated enum PlayerNativeProgressStyle: Equatable {
    case standard
    case telegram
    case bottomEdgeHairline
    var usesEdgeToEdgeBottomAlignment: Bool { self == .bottomEdgeHairline }
}

nonisolated enum PlayerProgressAccessibilityFormatter {
    static func accessibilityValue(progress: Double, duration: TimeInterval?) -> String {
        let clampedProgress = progress.isFinite ? min(max(progress, 0), 1) : 0
        let percent = Int((clampedProgress * 100).rounded())
        guard let duration, duration.isFinite, duration > 0 else {
            return "\(percent)%"
        }
        let currentSeconds = max(0, Int((clampedProgress * duration).rounded()))
        let totalSeconds = max(1, Int(duration.rounded()))
        return "\(formatTimestamp(currentSeconds)) / \(formatTimestamp(totalSeconds))（\(percent)%）"
    }
    static func formatTimestamp(_ totalSeconds: Int) -> String {
        let clamped = max(0, totalSeconds)
        let hours = clamped / 3600
        let minutes = (clamped % 3600) / 60
        let seconds = clamped % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, seconds)
            : String(format: "%02d:%02d", minutes, seconds)
    }
}

nonisolated enum PlayerNativeProgressTrackStylePolicy {
    static let idlePlayedOpacity: Double = 0.56
    static let editingPlayedOpacity: Double = 0.84
    static let highContrastIdlePlayedOpacity: Double = 0.86
    static let highContrastEditingPlayedOpacity: Double = 0.98
    static let compactHairlineUnplayedOpacity: Double = 0.22

    static func usesClearGlassTrack(style: PlayerNativeProgressStyle, usesCompactTrack: Bool, isEditing: Bool) -> Bool {
        switch style {
        case .bottomEdgeHairline: !usesCompactTrack || isEditing
        case .telegram: true
        case .standard: false
        }
    }

    static func unplayedTrackOpacity(style: PlayerNativeProgressStyle, usesCompactTrack: Bool, isEditing: Bool) -> Double {
        if usesClearGlassTrack(style: style, usesCompactTrack: usesCompactTrack, isEditing: isEditing) {
            return 0
        }
        return style == .bottomEdgeHairline ? compactHairlineUnplayedOpacity : 0.28
    }

    static func playedTrackOpacity(isEditing: Bool, highContrast: Bool) -> Double {
        if highContrast {
            return isEditing ? highContrastEditingPlayedOpacity : highContrastIdlePlayedOpacity
        }
        return isEditing ? editingPlayedOpacity : idlePlayedOpacity
    }

    static func drawsManualStroke(style: PlayerNativeProgressStyle, usesCompactTrack: Bool, isEditing: Bool) -> Bool {
        // Pure `.glassEffect(.clear)` renders its own optical specular rim; extra white strokes cloud the glass.
        let _ = (style, usesCompactTrack, isEditing)
        return false
    }
}

struct PlayerNativeProgressSlider: View {
    static let bottomEdgeIdleTrackHeight: CGFloat = 4.0
    static let bottomEdgeHighContrastIdleTrackHeight: CGFloat = 5.0
    static let bottomEdgeEditingTrackHeight: CGFloat = 10.0
    static let bottomEdgeLayoutHeight: CGFloat = 28.0
    static let bottomEdgeHitHeight: CGFloat = 44.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.playerScrubProgressOnlyActive) private var isExternallyScrubbing
    @Environment(\.playerProgressCompactTrack) private var usesCompactTrack
    @ObservedObject var clock: PlayerPlaybackClock
    let canSeek: Bool
    let sliderVisualScale: CGFloat
    let style: PlayerNativeProgressStyle
    let onScrubStart: (Double) -> Void
    let onScrubChanged: (Double) -> Void
    let onScrubEnded: (Double) -> Void
    let onScrubCancelled: () -> Void
    var onFineScrubScaleChanged: ((Double) -> Void)? = nil
    @State private var scrubbingState = PlayerNativeProgressScrubbingState()
    @State private var hasDeliveredScrubStart = false
    private var isVisuallyEditing: Bool { scrubbingState.isEditing || isExternallyScrubbing }
    private var effectiveCanSeek: Bool { canSeek && (clock.duration ?? 0) > 0 }
    private var displayProgress: Double {
        min(max(scrubbingState.isEditing ? scrubbingState.editingProgress : clock.displayProgress, 0), 1)
    }
    private var trackHeight: CGFloat {
        if usesCompactTrack, style == .bottomEdgeHairline {
            return isVisuallyEditing ? 8.0 : 3.5
        }
        if style == .bottomEdgeHairline, !isVisuallyEditing,
            reduceTransparency || colorSchemeContrast == .increased
        {
            return Self.bottomEdgeHighContrastIdleTrackHeight
        }
        return Self.resolvedTrackHeight(for: style, isEditing: isVisuallyEditing, sliderVisualScale: sliderVisualScale)
    }
    private var thumbDiameter: CGFloat { 16 * min(max(sliderVisualScale / 0.82, 1), 1.15) }
    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                progressTrack(width: proxy.size.width)
                if style == .standard {
                    Circle().fill(.white.opacity(0.96)).frame(width: thumbDiameter, height: thumbDiameter)
                        .overlay { Circle().stroke(.white, lineWidth: 0.75) }
                        .shadow(color: .black.opacity(0.34), radius: 4, y: 1.5)
                        .offset(x: Self.thumbLeadingOffset(
                                progress: displayProgress, width: proxy.size.width, thumbDiameter: thumbDiameter)
                        ).opacity(isVisuallyEditing ? 1 : 0.001).allowsHitTesting(false)
                }
                PlayerNativeProgressGestureCaptureLayer(isEnabled: effectiveCanSeek,
                    verticalHitPadding: style.usesEdgeToEdgeBottomAlignment
                        ? -max((Self.bottomEdgeHitHeight - Self.bottomEdgeLayoutHeight) / 2, 0) : -8,
                    usesFineScrubbing: true,
                    onScrubChanged: { updateScrub(at: $0) }, onScrubEnded: { finishScrub(at: $0) },
                    onFineScrubScaleChanged: onFineScrubScaleChanged)
            }.frame(width: proxy.size.width, height: proxy.size.height)
        }.disabled(!effectiveCanSeek).onChange(of: effectiveCanSeek) { _, canSeek in
                if !canSeek {
                    hasDeliveredScrubStart = false
                    if scrubbingState.isEditing { onScrubCancelled() }
                    scrubbingState.reset()
                }
            }.onDisappear { hasDeliveredScrubStart = false }
            .transaction { transaction in if !style.usesEdgeToEdgeBottomAlignment { transaction.animation = nil } }
            .accessibilityLabel("播放进度").accessibilityValue(
                PlayerProgressAccessibilityFormatter.accessibilityValue(
                    progress: displayProgress, duration: clock.duration))
            .accessibilityAdjustableAction { direction in
                guard effectiveCanSeek, let duration = clock.duration, duration > 0 else { return }
                let step = min(max(10.0 / duration, 0.02), 0.10)
                let delta = direction == .increment ? step : -step
                let target = min(max(displayProgress + delta, 0), 1)
                onScrubStart(displayProgress)
                onScrubChanged(target)
                onScrubEnded(target)
            }
    }
    @ViewBuilder private func progressTrack(width: CGFloat) -> some View {
        let isEditing = isVisuallyEditing
        let highContrast = reduceTransparency || colorSchemeContrast == .increased
        let usesClearGlass = PlayerNativeProgressTrackStylePolicy.usesClearGlassTrack(
            style: style, usesCompactTrack: usesCompactTrack, isEditing: isEditing)
        let unplayedOpacity = PlayerNativeProgressTrackStylePolicy.unplayedTrackOpacity(
            style: style, usesCompactTrack: usesCompactTrack, isEditing: isEditing)
        let playedOpacity = PlayerNativeProgressTrackStylePolicy.playedTrackOpacity(
            isEditing: isEditing, highContrast: highContrast)
        if style == .bottomEdgeHairline {
            let height = trackHeight
            ZStack(alignment: .leading) {
                Capsule().fill(unplayedOpacity > 0 ? Color.white.opacity(unplayedOpacity) : Color.clear)
                Capsule().fill(Color.white.opacity(playedOpacity))
                    .frame(width: max(0, width * CGFloat(displayProgress)), height: height)
                    .animation(nil, value: displayProgress)
            }.frame(width: width, height: height, alignment: .leading).clipShape(Capsule())
                .biliPlayerClearGlass(interactive: isEditing, in: Capsule(), isEnabled: usesClearGlass)
                .environment(\.colorScheme, .dark)
                .shadow(
                    color: Color.black.opacity(isEditing ? 0.22 : 0.12),
                    radius: isEditing ? 5 : 2, y: isEditing ? 1.5 : 0.5)
                .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: isEditing).allowsHitTesting(false)
        } else {
            ZStack(alignment: .leading) {
                Capsule().fill(unplayedOpacity > 0 ? Color.white.opacity(unplayedOpacity) : Color.clear)
                    .frame(width: width, height: trackHeight)
                if style == .telegram {
                    Capsule().fill(Color.white.opacity(playedOpacity))
                        .frame(width: max(0, width * CGFloat(displayProgress)), height: trackHeight)
                } else {
                    Capsule().fill(Color.white.opacity(highContrast ? 0.96 : playedOpacity))
                        .frame(width: max(0, width * CGFloat(displayProgress)), height: trackHeight)
                }
            }.frame(width: width, height: trackHeight).clipShape(Capsule())
                .biliPlayerClearGlass(interactive: isEditing, in: Capsule(), isEnabled: usesClearGlass)
                .environment(\.colorScheme, .dark)
                .allowsHitTesting(false)
        }
    }
    static func resolvedTrackHeight(for style: PlayerNativeProgressStyle, isEditing: Bool, sliderVisualScale: CGFloat
    ) -> CGFloat {
        switch style {
        case .bottomEdgeHairline: isEditing ? bottomEdgeEditingTrackHeight : bottomEdgeIdleTrackHeight
        case .telegram: isEditing ? 10 : 8
        case .standard: max(2, 2.5 * sliderVisualScale)
        }
    }
    static func thumbLeadingOffset(progress: Double, width: CGFloat, thumbDiameter: CGFloat) -> CGFloat {
        guard width > 0, thumbDiameter > 0 else { return 0 }
        let proposed = width * CGFloat(min(max(progress, 0), 1)) - thumbDiameter / 2
        return min(max(proposed, 0), max(width - thumbDiameter, 0))
    }
    private func updateScrub(at progress: Double) {
        var didBegin = false
        scrubbingState.beginScrub(at: progress, canSeek: effectiveCanSeek, onScrubStart: { startProgress in
                didBegin = true
                Haptics.light()
                onScrubStart(startProgress)
                hasDeliveredScrubStart = true
            })
        if !didBegin, hasDeliveredScrubStart, scrubbingState.shouldReportChange(at: progress, minimumDelta: 0.001) {
            onScrubChanged(progress)
        }
    }
    private func finishScrub(at progress: Double) {
        let shouldHaptic = scrubbingState.isEditing && effectiveCanSeek
        if scrubbingState.isEditing, !hasDeliveredScrubStart { onScrubStart(scrubbingState.editingProgress) }
        hasDeliveredScrubStart = false
        scrubbingState.finishScrub(at: progress, canSeek: effectiveCanSeek, onScrubEnded: onScrubEnded)
        if shouldHaptic { Haptics.light() }
    }
}
