import SwiftUI

/// 播放器底部的字幕渲染层。时间驱动复用 PlayerPlaybackClock 的 0.2s 节流发布。
///
/// 位置与样式默认值对齐 PiliPlus：底部/水平 24pt、背景黑 67%、
/// 字号 16 ×（全屏 1.5 / 竖屏 1.0）；控制条可见时底部至少抬到 70pt 避免遮挡。
struct VideoDetailPlayerSurfaceSubtitleLayer: View {
    @ObservedObject var store: VideoDetailSubtitleStore
    @ObservedObject private var cueState: VideoDetailSubtitleStore.CueState
    @ObservedObject var controlsVisibility: PlayerPlaybackControlsVisibilityModel
    let clock: PlayerPlaybackClock
    let cid: Int?
    let isFullscreen: Bool
    var contentInsets: EdgeInsets = EdgeInsets()
    let loadTracks: () async -> Void

    init(
        store: VideoDetailSubtitleStore,
        controlsVisibility: PlayerPlaybackControlsVisibilityModel,
        clock: PlayerPlaybackClock,
        cid: Int?,
        isFullscreen: Bool,
        contentInsets: EdgeInsets = EdgeInsets(),
        loadTracks: @escaping () async -> Void
    ) {
        self.store = store
        self._cueState = ObservedObject(wrappedValue: store.cueState)
        self.controlsVisibility = controlsVisibility
        self.clock = clock
        self.cid = cid
        self.isFullscreen = isFullscreen
        self.contentInsets = contentInsets
        self.loadTracks = loadTracks
    }

    /// PiliPlus 默认值；竖屏嵌入态改为贴底细线进度条后，控制栏总高缩减至 ~38pt，
    /// 底部避让由 70pt 收紧至 48pt，避免字幕被顶入画面中部。
    private enum Layout {
        static let horizontalPadding: CGFloat = 24
        static let bottomPadding: CGFloat = 24
        static let portraitBottomPaddingWithControls: CGFloat = 48
        static let fullscreenBottomPaddingWithControls: CGFloat = 70
        static let portraitFontSize: CGFloat = 16
        static let fullscreenFontScale: CGFloat = 1.5
        static let backgroundOpacity: Double = 0.67
    }

    static func resolvedBottomPadding(
        controlsVisible: Bool,
        isFullscreen: Bool,
        contentBottomInset: CGFloat
    ) -> CGFloat {
        let controlsClearance = isFullscreen
            ? Layout.fullscreenBottomPaddingWithControls
            : Layout.portraitBottomPaddingWithControls
        let base = controlsVisible
            ? max(Layout.bottomPadding, controlsClearance)
            : Layout.bottomPadding
        return base + max(0, contentBottomInset)
    }

    private var fontSize: CGFloat {
        Layout.portraitFontSize * (isFullscreen ? Layout.fullscreenFontScale : 1)
    }

    private var bottomPadding: CGFloat {
        Self.resolvedBottomPadding(
            controlsVisible: controlsVisibilityAreVisible,
            isFullscreen: isFullscreen,
            contentBottomInset: contentInsets.bottom
        )
    }

    private var horizontalPadding: CGFloat {
        Layout.horizontalPadding + max(0, max(contentInsets.leading, contentInsets.trailing))
    }

    private var controlsVisibilityAreVisible: Bool {
        controlsVisibility.isVisible && controlsVisibility.opacity > 0.5
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            if let cue = cueState.currentCue {
                Text(cue.content)
                    .font(.system(size: fontSize, weight: .semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        Color.black.opacity(Layout.backgroundOpacity),
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                    )
                    .padding(.horizontal, horizontalPadding)
                    .shadow(color: .black.opacity(0.55), radius: 3, x: 0, y: 1)
                    .padding(.bottom, bottomPadding)
                    .animation(.easeOut(duration: 0.2), value: bottomPadding)
            } else if let message = store.loadErrorMessage {
                // 选轨失败/空内容时给出可见反馈，避免「选了但什么都不显示」。
                Text(message)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        Color.black.opacity(Layout.backgroundOpacity),
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                    )
                    .padding(.horizontal, horizontalPadding)
                    .padding(.bottom, bottomPadding)
            }
        }
        .allowsHitTesting(false)
        .onReceive(clock.$currentTime) { time in
            store.updateCurrentCue(at: time)
        }
        .task(id: cid) {
            await loadTracks()
        }
    }
}
