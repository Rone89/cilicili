import AVKit
import SwiftUI
import UIKit

struct VideoSurfaceView: UIViewRepresentable {
    @ObservedObject var viewModel: PlayerStateViewModel
    let prefersNativePlaybackControls: Bool
    let isPictureInPictureEnabled: Bool
    var showsNativePlaybackControls: Bool?
    var showsNativePlaybackSpeeds: Bool?
    var enablesNativeSurfaceGestures: Bool?
    var nativeAllowsPictureInPicturePlayback: Bool?
    var disablesImplicitLayoutAnimations = false
    var usesLiveSurfaceDuringLayoutTransition = false
    var isLayoutTransitioningForSurfaceHandoff: Bool?

    func makeUIView(context _: Context) -> VideoSurfaceContainerView {
        let view = VideoSurfaceContainerView()
        view.backgroundColor = .black
        view.disablesImplicitLayoutAnimations = disablesImplicitLayoutAnimations
        view.configureSurfaceHandoff(
            usesLiveSurfaceDuringLayoutTransition: usesLiveSurfaceDuringLayoutTransition,
            isLayoutTransitioning: isLayoutTransitioningForSurfaceHandoff ?? disablesImplicitLayoutAnimations
        )
        view.configureBoundsRefresh(for: viewModel)
        applyNativeControlsPreferences(to: view)
        view.setPlayerViewModel(viewModel, prefersNativePlaybackControls: prefersNativePlaybackControls)
        viewModel.setPictureInPictureEnabled(isPictureInPictureEnabled)
        viewModel.attachSurface(
            view,
            prefersNativePlaybackControls: prefersNativePlaybackControls,
            preservesReadinessDuringSurfaceHandoff: view.isLiveSurfaceHandoffActive
        )
        return view
    }

    func updateUIView(_ uiView: VideoSurfaceContainerView, context _: Context) {
        uiView.disablesImplicitLayoutAnimations = disablesImplicitLayoutAnimations
        uiView.configureSurfaceHandoff(
            usesLiveSurfaceDuringLayoutTransition: usesLiveSurfaceDuringLayoutTransition,
            isLayoutTransitioning: isLayoutTransitioningForSurfaceHandoff ?? disablesImplicitLayoutAnimations
        )
        guard !viewModel.isTerminated else {
            uiView.detachPlayerSurface()
            return
        }
        if uiView.isPreparingForSurfaceDetach {
            guard uiView.cancelPendingSurfaceDetachIfPossible(for: viewModel) else { return }
        }
        uiView.configureBoundsRefresh(for: viewModel)
        applyNativeControlsPreferences(to: uiView)
        uiView.setPlayerViewModel(viewModel, prefersNativePlaybackControls: prefersNativePlaybackControls)
        viewModel.setPictureInPictureEnabled(isPictureInPictureEnabled)
        viewModel.attachSurface(
            uiView,
            prefersNativePlaybackControls: prefersNativePlaybackControls,
            preservesReadinessDuringSurfaceHandoff: uiView.isLiveSurfaceHandoffActive
        )
        viewModel.endSurfaceMigrationHold()
        uiView.setNeedsLayout()
        uiView.invalidateVideoLayout()
        if disablesImplicitLayoutAnimations || usesLiveSurfaceDuringLayoutTransition {
            uiView.scheduleCoordinatedSurfaceLayoutRefresh(for: viewModel)
        } else {
            uiView.cancelCoordinatedSurfaceLayoutRefresh()
        }
    }

    private func applyNativeControlsPreferences(to view: VideoSurfaceContainerView) {
        let resolvedShowsControls = prefersNativePlaybackControls
            && (showsNativePlaybackControls ?? NativePlaybackControlsExperiment.storedShowsPlaybackControls())
        let resolvedShowsSpeeds = prefersNativePlaybackControls
            && resolvedShowsControls
            && (showsNativePlaybackSpeeds ?? NativePlaybackControlsExperiment.storedSpeedsEnabled())
        let resolvedEnablesGestures = prefersNativePlaybackControls
            && (enablesNativeSurfaceGestures ?? NativePlaybackControlsExperiment.usesNativeSurfaceGestureController())
        let resolvedNativePiP: Bool? = prefersNativePlaybackControls
            ? (nativeAllowsPictureInPicturePlayback ?? (resolvedShowsControls
                ? NativePlaybackControlsExperiment.storedAllowsPictureInPicturePlayback(fallback: isPictureInPictureEnabled)
                : nil))
            : nil
        view.setPictureInPictureEnabled(isPictureInPictureEnabled)
        view.setNativeAllowsPictureInPicturePlayback(resolvedNativePiP)
        view.setEnablesNativeSurfaceGestures(resolvedEnablesGestures)
        view.setShowsSystemPlaybackControls(resolvedShowsControls)
        view.setShowsSystemPlaybackSpeeds(resolvedShowsSpeeds)
    }

    static func dismantleUIView(_ uiView: VideoSurfaceContainerView, coordinator _: ()) {
        PlayerMetricsLog.diagnostic("surface dismantle view=\(ObjectIdentifier(uiView).hashValue)")
        uiView.detachPlayerSurfaceAfterCurrentTransitionIfNeeded()
    }
}

enum PlayerFullscreenMode: Equatable {
    case landscape(UIDeviceOrientation)
    case portrait

    var isLandscape: Bool {
        if case .landscape = self { return true }
        return false
    }

    var isPortrait: Bool {
        if case .portrait = self { return true }
        return false
    }

    var playbackDetailInterfaceOrientationMask: UIInterfaceOrientationMask {
        switch self {
        case .portrait:
            return .portrait
        case .landscape(let orientation):
            switch orientation {
            case .landscapeLeft:
                return .landscapeRight
            case .landscapeRight:
                return .landscapeLeft
            default:
                return .landscapeRight
            }
        }
    }
}

/// 系统全屏由 AVKit 直接展示该控制器；子类只负责声明支持的方向，
/// 进出全屏的转场与视图摆位全部交给 AVKit。
final class NativeFullScreenPlayerViewController: AVPlayerViewController {
    var nativeAllowsPictureInPicturePlaybackOverride: Bool?
    var isPlaybackControlsSuppressedBySurfaceGesture = false
    var onPlaybackControlsSuppressionChanged: ((Bool) -> Void)?

    override init(nibName nibNameOrNil: String?, bundle nibBundleOrNil: Bundle?) {
        super.init(nibName: nibNameOrNil, bundle: nibBundleOrNil)
        overrideUserInterfaceStyle = .dark
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        view.overrideUserInterfaceStyle = .dark
    }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        .allButUpsideDown
    }
}

final class VideoSurfaceContainerView: UIView {
    let drawableView = UIView()
    let nativePlayerViewController = NativeFullScreenPlayerViewController()
    var onBoundsChange: (() -> Void)?
    var disablesImplicitLayoutAnimations = false

    private weak var playerViewModel: PlayerStateViewModel?
    private let nativeSurfaceGestureController = NativePlayerSurfaceGestureController()
    private(set) var prefersNativePlaybackControls = true
    private var showsSystemPlaybackControls = false
    private var enablesNativeSurfaceGestures = true
    private var isSystemPlaybackControlsSuppressedByGesture = false
    private var showsSystemPlaybackSpeeds = false
    private var isPictureInPictureEnabled = false
    private var allowsAutomaticPictureInPictureFromInline = true
    private var nativeAllowsPictureInPicturePlaybackOverride: Bool?
    private var isNativePlaybackControllerEnabled = false
    private var usesLiveSurfaceDuringLayoutTransition = false
    private var isLayoutTransitioningForSurfaceHandoff = false
    private var lastReportedBounds = CGRect.null
    private var isPendingSurfaceDetach = false
    private var surfaceBindingGeneration = 0
    private var coordinatedSurfaceLayoutTask: Task<Void, Never>?
    private var deferredSurfaceDetachTask: Task<Void, Never>?
    private var deferredBoundSurfaceLayoutRefreshTask: Task<Void, Never>?
#if DEBUG
    private(set) var debugBoundSurfaceLayoutRefreshCount = 0
    var debugNativeSurfaceGestureController: NativePlayerSurfaceGestureController {
        nativeSurfaceGestureController
    }
#endif

    var isLiveSurfaceHandoffActive: Bool {
        usesLiveSurfaceDuringLayoutTransition && isLayoutTransitioningForSurfaceHandoff
    }

    func isBound(to viewModel: PlayerStateViewModel) -> Bool {
        !isPendingSurfaceDetach && playerViewModel === viewModel && !viewModel.isTerminated
    }

    var isPreparingForSurfaceDetach: Bool {
        isPendingSurfaceDetach
    }

    func cancelPendingSurfaceDetachIfPossible(for viewModel: PlayerStateViewModel) -> Bool {
        guard playerViewModel === viewModel, !viewModel.isTerminated else { return false }
        cancelDeferredSurfaceDetach()
        isPendingSurfaceDetach = false
        configureBoundsRefresh(for: viewModel)
        return true
    }

    func configureSurfaceHandoff(
        usesLiveSurfaceDuringLayoutTransition: Bool,
        isLayoutTransitioning: Bool
    ) {
        self.usesLiveSurfaceDuringLayoutTransition = usesLiveSurfaceDuringLayoutTransition
        isLayoutTransitioningForSurfaceHandoff = isLayoutTransitioning
    }

    func configureBoundsRefresh(
        for viewModel: PlayerStateViewModel,
        synchronously: Bool = false
    ) {
        onBoundsChange = { [weak self, weak viewModel] in
            guard let self,
                  let viewModel,
                  self.isBound(to: viewModel)
            else { return }
            // layoutSubviews has already applied drawableView.bounds. The direct
            // detail surface can update AVPlayerLayer in this same layout pass;
            // every other caller retains the existing deferred refresh.
            if synchronously {
                self.cancelDeferredBoundSurfaceLayoutRefresh()
#if DEBUG
                PlayerMetricsLog.signpostEvent("VideoDetailSynchronousBoundsRefresh")
#endif
                self.refreshBoundPlayerSurfaceLayout(for: viewModel)
            } else {
                self.scheduleDeferredBoundSurfaceLayoutRefresh(for: viewModel)
            }
        }
    }

    func setPlayerViewModel(_ viewModel: PlayerStateViewModel, prefersNativePlaybackControls: Bool) {
        cancelDeferredSurfaceDetach()
        let bindingChanged = playerViewModel !== viewModel
            || self.prefersNativePlaybackControls != prefersNativePlaybackControls
            || isPendingSurfaceDetach
        if playerViewModel !== viewModel || isPendingSurfaceDetach {
            surfaceBindingGeneration &+= 1
        }
        isPendingSurfaceDetach = false
        playerViewModel = viewModel
        self.prefersNativePlaybackControls = prefersNativePlaybackControls
        if !prefersNativePlaybackControls {
            setNativePlaybackControllerEnabled(false)
        }
        if bindingChanged {
            configureNativeSurfaceGestures()
        }
    }

    func setPictureInPictureEnabled(_ isEnabled: Bool) {
        guard isPictureInPictureEnabled != isEnabled else { return }
        isPictureInPictureEnabled = isEnabled
        configureNativePlayerViewController()
    }

    func setAutomaticPictureInPictureFromInlineAllowed(_ isAllowed: Bool) {
        guard allowsAutomaticPictureInPictureFromInline != isAllowed else { return }
        allowsAutomaticPictureInPictureFromInline = isAllowed
        configureNativePlayerViewController()
    }

    func setNativeAllowsPictureInPicturePlayback(_ isAllowed: Bool?) {
        guard nativeAllowsPictureInPicturePlaybackOverride != isAllowed else { return }
        nativeAllowsPictureInPicturePlaybackOverride = isAllowed
        nativePlayerViewController.nativeAllowsPictureInPicturePlaybackOverride = isAllowed
        configureNativePlayerViewController()
    }

    func setShowsSystemPlaybackControls(_ showsPlaybackControls: Bool) {
        guard showsSystemPlaybackControls != showsPlaybackControls else { return }
        showsSystemPlaybackControls = showsPlaybackControls
        configureNativePlayerViewController()
        configureNativeSurfaceGestures()
    }

    func setEnablesNativeSurfaceGestures(_ isEnabled: Bool) {
        guard enablesNativeSurfaceGestures != isEnabled else { return }
        enablesNativeSurfaceGestures = isEnabled
        configureNativePlayerViewController()
        configureNativeSurfaceGestures()
    }

    func setShowsSystemPlaybackSpeeds(_ showsSpeeds: Bool) {
        guard showsSystemPlaybackSpeeds != showsSpeeds else { return }
        showsSystemPlaybackSpeeds = showsSpeeds
        configureNativePlayerViewController()
    }

    func makePlaybackTransitionSnapshotView() -> UIView? {
        drawableView.layoutIfNeeded()
        guard drawableView.bounds.width > 1, drawableView.bounds.height > 1 else { return nil }

        if let snapshotView = drawableView.snapshotView(afterScreenUpdates: false) {
            snapshotView.frame = CGRect(origin: .zero, size: drawableView.bounds.size)
            snapshotView.backgroundColor = .black
            snapshotView.isOpaque = true
            snapshotView.clipsToBounds = true
            return snapshotView
        }

        let renderer = UIGraphicsImageRenderer(bounds: drawableView.bounds)
        let image = renderer.image { context in
            drawableView.layer.render(in: context.cgContext)
        }
        let imageView = UIImageView(image: image)
        imageView.frame = CGRect(origin: .zero, size: drawableView.bounds.size)
        imageView.backgroundColor = .black
        imageView.contentMode = .scaleAspectFit
        imageView.clipsToBounds = true
        imageView.isOpaque = true
        return imageView
    }

    func makePlaybackTransitionSnapshotImage() -> UIImage? {
        drawableView.layoutIfNeeded()
        guard drawableView.bounds.width > 1, drawableView.bounds.height > 1 else { return nil }

        let format = UIGraphicsImageRendererFormat.default()
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(bounds: drawableView.bounds, format: format)
        return renderer.image { context in
            UIColor.black.setFill()
            context.fill(drawableView.bounds)
            if !drawableView.drawHierarchy(in: drawableView.bounds, afterScreenUpdates: false) {
                drawableView.layer.render(in: context.cgContext)
            }
        }
    }

    func detachPlayerSurface(preservingReadinessDuringSurfaceHandoff: Bool = false) {
        cancelDeferredSurfaceDetach()
        cancelCoordinatedSurfaceLayoutRefresh()
        cancelDeferredBoundSurfaceLayoutRefresh()
        surfaceBindingGeneration &+= 1
        isPendingSurfaceDetach = true
        onBoundsChange = nil
        playerViewModel?.detachSurface(
            self,
            preservesReadinessDuringSurfaceHandoff: preservingReadinessDuringSurfaceHandoff
        )
        setNativePlaybackControllerEnabled(false)
        playerViewModel = nil
    }

    func detachPlayerSurfaceAfterCurrentTransitionIfNeeded() {
        cancelCoordinatedSurfaceLayoutRefresh()
        cancelDeferredBoundSurfaceLayoutRefresh()
        surfaceBindingGeneration &+= 1
        let detachGeneration = surfaceBindingGeneration
        let pendingPlayerViewModel = playerViewModel
        let shouldKeepLiveSurfaceForHandoff = (isLiveSurfaceHandoffActive || pendingPlayerViewModel?.hasPresentedPlayback == true)
            && pendingPlayerViewModel?.hasPresentedPlayback == true
            && pendingPlayerViewModel?.isTerminated == false
        PlayerMetricsLog.diagnostic(
            "surface pendingDetach view=\(ObjectIdentifier(self).hashValue) liveHandoff=\(isLiveSurfaceHandoffActive) keep=\(shouldKeepLiveSurfaceForHandoff)"
        )
        isPendingSurfaceDetach = true
        onBoundsChange = nil
        if shouldKeepLiveSurfaceForHandoff {
            pendingPlayerViewModel?.beginSurfaceMigrationHold()
            deferPlayerSurfaceDetachAfterLayoutHandoff(
                generation: detachGeneration,
                pendingPlayerViewModel: pendingPlayerViewModel,
                delayNanoseconds: Self.liveSurfaceHandoffDetachDelayNanoseconds,
                preservingReadinessDuringSurfaceHandoff: true
            )
            return
        }
        guard let coordinator = enclosingNavigationController()?.transitionCoordinator else {
            deferPlayerSurfaceDetachAfterLayoutHandoff(
                generation: detachGeneration,
                pendingPlayerViewModel: pendingPlayerViewModel,
                delayNanoseconds: Self.deferredSurfaceDetachDelayNanoseconds,
                preservingReadinessDuringSurfaceHandoff: false
            )
            return
        }

        coordinator.animate(alongsideTransition: nil) { [weak self] context in
            guard let self else { return }
            guard self.surfaceBindingGeneration == detachGeneration,
                  self.playerViewModel === pendingPlayerViewModel
            else { return }
            if context.isCancelled {
                self.isPendingSurfaceDetach = false
                if let playerViewModel = self.playerViewModel,
                   !playerViewModel.isTerminated {
                    self.configureBoundsRefresh(for: playerViewModel)
                    playerViewModel.refreshSurfaceLayout()
                    self.scheduleCoordinatedSurfaceLayoutRefresh(for: playerViewModel)
                } else {
                    self.detachPlayerSurface()
                }
            } else {
                self.detachPlayerSurface()
            }
        }
    }

    private func deferPlayerSurfaceDetachAfterLayoutHandoff(
        generation: Int,
        pendingPlayerViewModel: PlayerStateViewModel?,
        delayNanoseconds: UInt64,
        preservingReadinessDuringSurfaceHandoff: Bool
    ) {
        deferredSurfaceDetachTask?.cancel()
        deferredSurfaceDetachTask = Task { @MainActor [weak pendingPlayerViewModel] in
            try? await Task.sleep(nanoseconds: delayNanoseconds)
            guard !Task.isCancelled,
                  self.surfaceBindingGeneration == generation,
                  self.playerViewModel === pendingPlayerViewModel
            else { return }
            self.detachPlayerSurface(
                preservingReadinessDuringSurfaceHandoff: preservingReadinessDuringSurfaceHandoff
            )
        }
    }

    func scheduleCoordinatedSurfaceLayoutRefresh(for viewModel: PlayerStateViewModel) {
        coordinatedSurfaceLayoutTask?.cancel()
        let refreshGeneration = surfaceBindingGeneration
        coordinatedSurfaceLayoutTask = Task { @MainActor [weak self, weak viewModel] in
            for delay in Self.coordinatedSurfaceLayoutRefreshDelays {
                if delay == 0 {
                    await Task.yield()
                } else {
                    try? await Task.sleep(nanoseconds: delay)
                }
                guard let self,
                      let viewModel,
                      !Task.isCancelled,
                      self.surfaceBindingGeneration == refreshGeneration,
                      self.isBound(to: viewModel)
                else { return }
                viewModel.refreshSurfaceLayout()
            }
            guard let self,
                  self.surfaceBindingGeneration == refreshGeneration
            else { return }
            self.coordinatedSurfaceLayoutTask = nil
        }
    }

    private static let coordinatedSurfaceLayoutRefreshDelays: [UInt64] = [
        0,
        80_000_000,
        180_000_000,
        320_000_000,
        520_000_000
    ]

    private static let deferredSurfaceDetachDelayNanoseconds: UInt64 = 220_000_000
    private static let liveSurfaceHandoffDetachDelayNanoseconds: UInt64 = 900_000_000

    private func cancelDeferredSurfaceDetach() {
        deferredSurfaceDetachTask?.cancel()
        deferredSurfaceDetachTask = nil
    }

    private func cancelDeferredBoundSurfaceLayoutRefresh() {
        deferredBoundSurfaceLayoutRefreshTask?.cancel()
        deferredBoundSurfaceLayoutRefreshTask = nil
    }

    func cancelCoordinatedSurfaceLayoutRefresh() {
        coordinatedSurfaceLayoutTask?.cancel()
        coordinatedSurfaceLayoutTask = nil
    }

    func setNativePlaybackControllerEnabled(_ isEnabled: Bool) {
        let resolvedIsEnabled = isEnabled && prefersNativePlaybackControls
        guard isNativePlaybackControllerEnabled != resolvedIsEnabled else {
            if resolvedIsEnabled {
                installNativePlayerViewControllerIfPossible()
                configureNativeSurfaceGestures()
            }
            return
        }

        isNativePlaybackControllerEnabled = resolvedIsEnabled
        if resolvedIsEnabled {
            configureNativePlayerViewController()
            installNativePlayerViewControllerIfPossible()
            configureNativeSurfaceGestures()
        } else {
            nativeSurfaceGestureController.detach()
            removeNativePlayerViewController()
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        isOpaque = true
        clipsToBounds = true
        drawableView.backgroundColor = .black
        drawableView.isOpaque = true
        drawableView.clipsToBounds = true
        addSubview(drawableView)
        configureNativePlayerViewController()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        deferredSurfaceDetachTask?.cancel()
        coordinatedSurfaceLayoutTask?.cancel()
        deferredBoundSurfaceLayoutRefreshTask?.cancel()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let previousBounds = lastReportedBounds
        performLayoutUpdates {
            applyVideoSurfaceLayout()
        }
        guard bounds.width > 1, bounds.height > 1 else { return }
        guard previousBounds != bounds else { return }
        lastReportedBounds = bounds
#if DEBUG
        let layer = drawableView.layer.sublayers?.compactMap { $0 as? AVPlayerLayer }.first
        print(
            "[VideoDetailGeometry] stage=surfaceLayout surfaceFrame(parent)=\(frame) surfaceBounds(local)=\(bounds) surfaceWindow=\(convert(bounds, to: window)) drawableFrame(surface)=\(drawableView.frame) drawableBounds(local)=\(drawableView.bounds) nativeFrame(drawable)=\(isNativePlaybackControllerEnabled ? String(describing: nativePlayerViewController.view.frame) : "unused") layerFrame(drawable)=\(layer?.frame as Any) videoRect(layer)=\(layer?.videoRect as Any) gravity=\(layer?.videoGravity.rawValue as Any) presentationSize=\(layer?.player?.currentItem?.presentationSize as Any)"
        )
#endif
        onBoundsChange?()
#if DEBUG
        reportVideoDetailGeometryIfCorrect()
#endif
    }

#if DEBUG
    func reportVideoDetailGeometryIfCorrect() {
        guard let playerViewModel,
              bounds.width > 1,
              bounds.height > 1,
              let playerLayer = drawableView.layer.sublayers?.compactMap({ $0 as? AVPlayerLayer }).first
        else { return }

        let expectedSize = drawableView.bounds.size
        let layerSize = playerLayer.frame.size
        guard abs(expectedSize.width - bounds.width) < 0.5,
              abs(expectedSize.height - bounds.height) < 0.5,
              abs(layerSize.width - expectedSize.width) < 0.5,
              abs(layerSize.height - expectedSize.height) < 0.5
        else { return }

        playerViewModel.onVideoDetailPlaybackDiagnosticLayoutEvent?(
            .surfaceGeometry(surfaceID: ObjectIdentifier(self))
        )
    }
#endif

    func invalidateVideoLayout() {
        performLayoutUpdates {
            applyVideoSurfaceLayout()
        }
        scheduleDeferredBoundSurfaceLayoutRefresh()
    }

    private func applyVideoSurfaceLayout() {
        drawableView.frame = bounds
        if isNativePlaybackControllerEnabled {
            installNativePlayerViewControllerIfPossible()
            applyNativePlayerLayout()
        }
        synchronizePlayerLayerFrames()
        drawableView.setNeedsLayout()
    }

    /// 容器尺寸变化时当帧把 AVPlayerLayer 对齐到 drawable 的实际 bounds。
    ///
    /// 播放层此前只由 AVPlayerLayoutCoordinator 在特定时机设置 frame：若最后一次
    /// 赋值发生在旧几何上（旋转／全屏换绑竞态），后续布局不会再回调协调器，播放层
    /// 就永久停在旧尺寸上，表现为画面按竖屏比例居中、偏位。这里在每次 surface 布局
    /// 时做一次尺寸校正，作为与调用时机无关的兜底。
    private func synchronizePlayerLayerFrames() {
        guard drawableView.bounds.width > 1, drawableView.bounds.height > 1 else { return }
        if disablesImplicitLayoutAnimations {
            drawableView.layer.removeAllAnimations()
        }
        guard let sublayers = drawableView.layer.sublayers, !sublayers.isEmpty else { return }
        let target = CGRect(origin: .zero, size: drawableView.bounds.size)
        let targetPosition = CGPoint(x: target.midX, y: target.midY)
        for case let playerLayer as AVPlayerLayer in sublayers {
            let hasAnimations = !(playerLayer.animationKeys()?.isEmpty ?? true)
            guard playerLayer.frame != target || playerLayer.position != targetPosition || hasAnimations else {
                continue
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            playerLayer.removeAllAnimations()
            playerLayer.frame = target
            playerLayer.position = targetPosition
            playerLayer.setNeedsLayout()
            playerLayer.layoutIfNeeded()
            CATransaction.commit()
        }
    }

    private func scheduleDeferredBoundSurfaceLayoutRefresh(for viewModel: PlayerStateViewModel? = nil) {
        guard deferredBoundSurfaceLayoutRefreshTask == nil else { return }
        let refreshGeneration = surfaceBindingGeneration
        deferredBoundSurfaceLayoutRefreshTask = Task { @MainActor [weak self, weak viewModel] in
            await Task.yield()
            guard let self,
                  !Task.isCancelled,
                  self.surfaceBindingGeneration == refreshGeneration
            else { return }

            let resolvedViewModel = viewModel ?? self.playerViewModel
            guard let resolvedViewModel else {
                if self.surfaceBindingGeneration == refreshGeneration {
                    self.deferredBoundSurfaceLayoutRefreshTask = nil
                }
                return
            }

            self.refreshBoundPlayerSurfaceLayout(for: resolvedViewModel)
#if DEBUG
            self.reportVideoDetailGeometryIfCorrect()
#endif
            if self.surfaceBindingGeneration == refreshGeneration {
                self.deferredBoundSurfaceLayoutRefreshTask = nil
            }
        }
    }

    private func refreshBoundPlayerSurfaceLayout(for playerViewModel: PlayerStateViewModel) {
        guard isBound(to: playerViewModel),
              bounds.width > 1,
              bounds.height > 1
        else { return }
#if DEBUG
        debugBoundSurfaceLayoutRefreshCount += 1
#endif
        playerViewModel.refreshSurfaceLayout()
    }

    private func performLayoutUpdates(_ updates: () -> Void) {
        guard disablesImplicitLayoutAnimations else {
            updates()
            return
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        UIView.performWithoutAnimation(updates)
        CATransaction.commit()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            removeNativePlayerViewController()
        } else if isNativePlaybackControllerEnabled {
            installNativePlayerViewControllerIfPossible()
        }
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        if isNativePlaybackControllerEnabled {
            applyNativePlayerLayout()
        }
    }

    private func enclosingNavigationController() -> UINavigationController? {
        var responder: UIResponder? = self
        while let current = responder {
            if let viewController = current as? UIViewController,
               let navigationController = viewController.navigationController {
                return navigationController
            }
            responder = current.next
        }
        return nil
    }

    private var effectiveShowsSystemPlaybackControls: Bool {
        showsSystemPlaybackControls && !isSystemPlaybackControlsSuppressedByGesture
    }

    private func setSystemPlaybackControlsSuppressedByGesture(
        _ isSuppressed: Bool,
        hidesNativeTransportControls: Bool
    ) {
        let previousEffective = effectiveShowsSystemPlaybackControls
        let previousSuppressed = nativePlayerViewController.isPlaybackControlsSuppressedBySurfaceGesture
        isSystemPlaybackControlsSuppressedByGesture = isSuppressed && hidesNativeTransportControls
        nativePlayerViewController.isPlaybackControlsSuppressedBySurfaceGesture = isSuppressed
        let updatedEffective = effectiveShowsSystemPlaybackControls
        if previousEffective != updatedEffective || nativePlayerViewController.showsPlaybackControls != updatedEffective {
            nativePlayerViewController.showsPlaybackControls = updatedEffective
        }
        if previousSuppressed != isSuppressed || previousEffective != updatedEffective {
            nativePlayerViewController.onPlaybackControlsSuppressionChanged?(isSuppressed)
        }
    }

    private func configureNativePlayerViewController() {
        if overrideUserInterfaceStyle != .dark {
            overrideUserInterfaceStyle = .dark
        }
        if drawableView.overrideUserInterfaceStyle != .dark {
            drawableView.overrideUserInterfaceStyle = .dark
        }
        if nativePlayerViewController.overrideUserInterfaceStyle != .dark {
            nativePlayerViewController.overrideUserInterfaceStyle = .dark
        }
        if nativePlayerViewController.view.overrideUserInterfaceStyle != .dark {
            nativePlayerViewController.view.overrideUserInterfaceStyle = .dark
        }
        nativePlayerViewController.nativeAllowsPictureInPicturePlaybackOverride =
            nativeAllowsPictureInPicturePlaybackOverride
        let desiredShowsPlaybackControls = effectiveShowsSystemPlaybackControls
        if nativePlayerViewController.showsPlaybackControls != desiredShowsPlaybackControls {
            nativePlayerViewController.showsPlaybackControls = desiredShowsPlaybackControls
        }
        let desiredAllowsVideoFrameAnalysis = !showsSystemPlaybackControls && enablesNativeSurfaceGestures
        if nativePlayerViewController.allowsVideoFrameAnalysis != desiredAllowsVideoFrameAnalysis {
            nativePlayerViewController.allowsVideoFrameAnalysis = desiredAllowsVideoFrameAnalysis
        }
        let desiredSpeeds = showsSystemPlaybackSpeeds ? AVPlaybackSpeed.systemDefaultSpeeds : []
        if nativePlayerViewController.speeds.map(\.rate) != desiredSpeeds.map(\.rate) {
            nativePlayerViewController.speeds = desiredSpeeds
        }
        if nativePlayerViewController.videoGravity != .resizeAspect {
            nativePlayerViewController.videoGravity = .resizeAspect
        }
        let effectivePictureInPictureEnabled =
            nativeAllowsPictureInPicturePlaybackOverride ?? isPictureInPictureEnabled
        let isPictureInPictureAllowed = effectivePictureInPictureEnabled
            && AVPictureInPictureController.isPictureInPictureSupported()
        if nativePlayerViewController.allowsPictureInPicturePlayback != isPictureInPictureAllowed {
            nativePlayerViewController.allowsPictureInPicturePlayback = isPictureInPictureAllowed
        }
        let desiredAutoInlinePiP =
            isPictureInPictureAllowed && isPictureInPictureEnabled && allowsAutomaticPictureInPictureFromInline
        if nativePlayerViewController.canStartPictureInPictureAutomaticallyFromInline != desiredAutoInlinePiP {
            nativePlayerViewController.canStartPictureInPictureAutomaticallyFromInline = desiredAutoInlinePiP
        }
        if nativePlayerViewController.requiresLinearPlayback {
            nativePlayerViewController.requiresLinearPlayback = false
        }
        if nativePlayerViewController.updatesNowPlayingInfoCenter {
            nativePlayerViewController.updatesNowPlayingInfoCenter = false
        }
        // 全屏进出完全交给系统全屏按钮与 AVKit 转场，不自动进出。
        if nativePlayerViewController.entersFullScreenWhenPlaybackBegins {
            nativePlayerViewController.entersFullScreenWhenPlaybackBegins = false
        }
        if nativePlayerViewController.exitsFullScreenWhenPlaybackEnds {
            nativePlayerViewController.exitsFullScreenWhenPlaybackEnds = false
        }
        if nativePlayerViewController.view.backgroundColor != .black {
            nativePlayerViewController.view.backgroundColor = .black
        }
        if !nativePlayerViewController.view.isOpaque {
            nativePlayerViewController.view.isOpaque = true
        }
    }

    private func configureNativeSurfaceGestures() {
        guard isNativePlaybackControllerEnabled,
              enablesNativeSurfaceGestures,
              let playerViewModel,
              !playerViewModel.isTerminated
        else {
            setSystemPlaybackControlsSuppressedByGesture(false, hidesNativeTransportControls: false)
            nativeSurfaceGestureController.detach()
            return
        }
        nativeSurfaceGestureController.onCustomGestureSuppressionChanged = { [weak self] isSuppressed, hidesNativeTransportControls in
            self?.setSystemPlaybackControlsSuppressedByGesture(
                isSuppressed,
                hidesNativeTransportControls: hidesNativeTransportControls
            )
        }
        nativeSurfaceGestureController.attach(
            to: nativePlayerViewController,
            viewModel: playerViewModel
        )
    }

    private func installNativePlayerViewControllerIfPossible() {
        guard isNativePlaybackControllerEnabled else { return }
        guard playerViewModel?.isNativeFullScreenPresented != true,
              nativePlayerViewController.presentingViewController == nil
        else { return }
        guard let parentController = nearestViewController else { return }

        if nativePlayerViewController.parent !== parentController {
            removeNativePlayerViewController()
            parentController.addChild(nativePlayerViewController)
            drawableView.insertSubview(nativePlayerViewController.view, at: 0)
            nativePlayerViewController.didMove(toParent: parentController)
        } else if nativePlayerViewController.view.superview !== drawableView {
            nativePlayerViewController.view.removeFromSuperview()
            drawableView.insertSubview(nativePlayerViewController.view, at: 0)
        }

        applyNativePlayerLayout()
        nativePlayerViewController.view.isHidden = false
    }

    private func applyNativePlayerLayout() {
        guard playerViewModel?.isNativeFullScreenPresented != true,
              nativePlayerViewController.presentingViewController == nil
        else { return }
        if NativePlaybackControlsExperiment.stored(),
           let window,
           let parentController = nativePlayerViewController.parent {
            let parentTop = parentController.view.safeAreaInsets.top
            let windowTop = window.safeAreaInsets.top
            let residualTop = max(0, parentTop - windowTop)
            let desiredTopInset = -residualTop
            if abs(nativePlayerViewController.additionalSafeAreaInsets.top - desiredTopInset) > 0.5 {
                nativePlayerViewController.additionalSafeAreaInsets.top = desiredTopInset
            }
        }
        AVPlayerLayoutCoordinator.shared.apply(
            playerController: nativePlayerViewController,
            in: drawableView,
            gravity: nativePlayerViewController.videoGravity
        )
    }

    private func removeNativePlayerViewController() {
        guard nativePlayerViewController.parent != nil || nativePlayerViewController.view.superview != nil else { return }
        nativePlayerViewController.willMove(toParent: nil)
        nativePlayerViewController.view.removeFromSuperview()
        nativePlayerViewController.removeFromParent()
    }
}

extension UIView {
    var nearestViewController: UIViewController? {
        var responder: UIResponder? = self
        while let currentResponder = responder {
            if let viewController = currentResponder as? UIViewController {
                return viewController
            }
            responder = currentResponder.next
        }
        return nil
    }
}
