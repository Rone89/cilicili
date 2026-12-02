import AVFoundation
import OSLog
import UIKit

/// 弹幕时间轴时钟来源。
/// 点播绑定 `AVPlayerItem` 媒体时钟（`AVSynchronizedLayer`）；
/// 直播与无播放器测试夹具使用独立 Core Animation 时钟，不受 HLS PTS 偏移或切线影响。
enum DanmakuTimelineClockMode: Equatable {
    case avPlayer
    case standalone
}

struct DanmakuOverlayConfiguration {
    let items: [DanmakuItem]
    let itemsRevision: Int
    var currentTime: TimeInterval
    let isPlaying: Bool
    let playbackRate: Double
    let isEnabled: Bool
    let hasPresentedPlayback: Bool
    let isLoadShedding: Bool
    let settings: DanmakuSettings
    let topInset: CGFloat
    let bottomInset: CGFloat
    var videoAspectRatio: CGFloat? = nil
}

@MainActor
protocol DanmakuOverlayRendering: AnyObject {
    var isLoadSheddingValue: Bool { get }
    func apply(configuration: DanmakuOverlayConfiguration)
    func synchronizePlaybackTime(_ time: TimeInterval, force: Bool)
    func setLayoutTransitioning(_ transitioning: Bool)
    func setClockMode(_ mode: DanmakuTimelineClockMode)
    func stop()
    func attachPlaybackPlayer(_ player: AVPlayer?)
}

/// One UIKit host and one clock subscription wrapping `DanmakuSynchronizedLayerView`.
/// Keeps the visible clip window separate from the child's logical track coordinates.
final class DanmakuRendererHostView: UIView {
    private var renderer: DanmakuSynchronizedLayerView?
    private var clockMode: DanmakuTimelineClockMode = .avPlayer
    private var playbackPlayer: AVPlayer?
    private var logicalCanvasSize: CGSize?
    private var isTransitioning = false
    private(set) var usesSynchronizedLayer = false
    var debugActiveRenderer: (UIView & DanmakuOverlayRendering)? { renderer }
    var isLoadSheddingValue: Bool { renderer?.isLoadSheddingValue ?? false }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        clipsToBounds = true
    }

    required init?(coder: NSCoder) { nil }

    isolated deinit { renderer?.stop() }

    func setClockMode(_ mode: DanmakuTimelineClockMode) {
        let modeChanged = clockMode != mode
        clockMode = mode
        ensureRendererInstalled()
        if modeChanged {
            renderer?.setClockMode(mode)
        }
    }

    private func ensureRendererInstalled() {
        guard renderer == nil else { return }
        let view = DanmakuSynchronizedLayerView(frame: bounds)
        renderer = view
        usesSynchronizedLayer = true
        view.setClockMode(clockMode)
        view.attachPlaybackPlayer(playbackPlayer)
        addSubview(view)
        layoutRenderer()
        view.setLayoutTransitioning(isTransitioning)
        PlayerMetricsLog.logger.info(
            "danmakuSync host installed mode=\(String(describing: self.clockMode), privacy: .public) player=\(self.playbackPlayer != nil, privacy: .public)"
        )
    }

    /// 点播同步层模式需要绑定 AVPlayer 以挂载 AVSynchronizedLayer；独立时钟模式忽略。
    func setPlaybackPlayer(_ player: AVPlayer?) {
        guard playbackPlayer !== player else { return }
        playbackPlayer = player
        renderer?.attachPlaybackPlayer(player)
    }

    /// Only the host follows the visible window. The child keeps its track coordinates.
    func setLogicalCanvasSize(_ size: CGSize?) {
        let valid = size.flatMap { size -> CGSize? in
            guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return nil }
            return size
        }
        guard logicalCanvasSize != valid else { return }
        logicalCanvasSize = valid
        setNeedsLayout()
        layoutRenderer()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutRenderer()
    }

    private func layoutRenderer() {
        guard let renderer else { return }
        let frame = CGRect(origin: .zero, size: logicalCanvasSize ?? bounds.size)
        guard renderer.transform != .identity || renderer.frame != frame else { return }
        UIView.performWithoutAnimation {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            renderer.transform = .identity
            renderer.frame = frame
            CATransaction.commit()
        }
    }

    func apply(configuration: DanmakuOverlayConfiguration) {
        ensureRendererInstalled()
        layoutRenderer()
        renderer?.apply(configuration: configuration)
    }

    func synchronizePlaybackTime(_ time: TimeInterval, force: Bool = false) {
        renderer?.synchronizePlaybackTime(time, force: force)
    }

    func setLayoutTransitioning(_ transitioning: Bool) {
        isTransitioning = transitioning
        renderer?.setLayoutTransitioning(transitioning)
    }

    func stop() {
        renderer?.stop()
        renderer?.removeFromSuperview()
        renderer = nil
        usesSynchronizedLayer = false
    }
}
