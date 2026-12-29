import AVKit
import Combine
import MediaPlayer
import SwiftUI
import UIKit

struct VideoSurfaceView: UIViewRepresentable {
    let viewModel: PlayerStateViewModel
    let prefersNativePlaybackControls: Bool
    let isPictureInPictureEnabled: Bool
    var showsNativePlaybackControls, showsNativePlaybackSpeeds, enablesNativeSurfaceGestures: Bool?
    var nativeAllowsPictureInPicturePlayback: Bool?
    var disablesImplicitLayoutAnimations = false
    var usesLiveSurfaceDuringLayoutTransition = false
    var isLayoutTransitioningForSurfaceHandoff: Bool?

    fileprivate struct ResolvedNativePreferences: Equatable {
        let showsControls: Bool
        let showsSpeeds: Bool
        let enablesGestures: Bool
        let effectivePictureInPictureEnabled: Bool
        let nativeAllowsPictureInPicturePlayback: Bool?
    }

    fileprivate struct SurfaceUpdateSignature: Equatable {
        let viewModelID: ObjectIdentifier
        let isTerminated: Bool
        let prefersNativePlaybackControls: Bool
        let isPictureInPictureEnabled: Bool
        let nativePreferences: ResolvedNativePreferences
        let disablesImplicitLayoutAnimations: Bool
        let usesLiveSurfaceDuringLayoutTransition: Bool
        let isLayoutTransitioning: Bool
        let videoAspectMode: PlayerVideoAspectMode
        let videoMirrorTransform: PlayerVideoMirrorTransform
    }

    @MainActor final class Coordinator {
        fileprivate var lastAppliedSignature: SurfaceUpdateSignature?
        private weak var observedViewModel: PlayerStateViewModel?
        private weak var observedContainer: VideoSurfaceContainerView?
        private var cancellables: Set<AnyCancellable> = []

        func bind(viewModel: PlayerStateViewModel, container: VideoSurfaceContainerView) {
            guard observedViewModel !== viewModel || observedContainer !== container else { return }
            cancellables.removeAll()
            observedViewModel = viewModel
            observedContainer = container

            viewModel.$videoAspectMode
                .dropFirst()
                .removeDuplicates()
                .sink { [weak container] mode in
                    container?.setVideoGravity(mode.videoGravity)
                }
                .store(in: &cancellables)

            viewModel.$videoMirrorTransform
                .dropFirst()
                .removeDuplicates()
                .sink { [weak container] transform in
                    container?.setMirrorTransform(transform)
                }
                .store(in: &cancellables)
        }

        func unbind() {
            cancellables.removeAll()
            observedViewModel = nil
            observedContainer = nil
            lastAppliedSignature = nil
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> VideoSurfaceContainerView {
        let view = VideoSurfaceContainerView()
        view.backgroundColor = .black
        let isLayoutTransitioning = isLayoutTransitioningForSurfaceHandoff ?? disablesImplicitLayoutAnimations
        view.disablesImplicitLayoutAnimations = disablesImplicitLayoutAnimations
        view.configureSurfaceHandoff(usesLiveSurfaceDuringLayoutTransition: usesLiveSurfaceDuringLayoutTransition,
            isLayoutTransitioning: isLayoutTransitioning)
        view.configureBoundsRefresh(for: viewModel)
        let nativePreferences = resolveNativeControlsPreferences()
        applyNativeControlsPreferences(nativePreferences, to: view)
        view.setPlayerViewModel(viewModel, prefersNativePlaybackControls: prefersNativePlaybackControls)
        viewModel.schedulePictureInPictureEnabled(isPictureInPictureEnabled, from: view)
        viewModel.attachSurface(view, prefersNativePlaybackControls: prefersNativePlaybackControls,
            preservesReadinessDuringSurfaceHandoff: view.isLiveSurfaceHandoffActive,
            defersPublishedStateUpdates: true)
        context.coordinator.bind(viewModel: viewModel, container: view)
        context.coordinator.lastAppliedSignature = makeUpdateSignature(
            isTerminated: viewModel.isTerminated,
            nativePreferences: nativePreferences,
            isLayoutTransitioning: isLayoutTransitioning)
        return view
    }

    func updateUIView(_ uiView: VideoSurfaceContainerView, context: Context) {
        let isLayoutTransitioning = isLayoutTransitioningForSurfaceHandoff ?? disablesImplicitLayoutAnimations
        let nativePreferences = resolveNativeControlsPreferences()
        let isTerminated = viewModel.isTerminated
        let signature = makeUpdateSignature(
            isTerminated: isTerminated,
            nativePreferences: nativePreferences,
            isLayoutTransitioning: isLayoutTransitioning)

        context.coordinator.bind(viewModel: viewModel, container: uiView)

        if isTerminated {
            if context.coordinator.lastAppliedSignature != signature || uiView.isBound(to: viewModel) {
                uiView.disablesImplicitLayoutAnimations = disablesImplicitLayoutAnimations
                uiView.configureSurfaceHandoff(
                    usesLiveSurfaceDuringLayoutTransition: usesLiveSurfaceDuringLayoutTransition,
                    isLayoutTransitioning: isLayoutTransitioning)
                uiView.detachPlayerSurface(defersPublishedStateUpdates: true)
                context.coordinator.lastAppliedSignature = signature
            }
            return
        }

        if uiView.isPreparingForSurfaceDetach {
            guard uiView.cancelPendingSurfaceDetachIfPossible(for: viewModel) else { return }
        } else if context.coordinator.lastAppliedSignature == signature {
            return
        }

        uiView.disablesImplicitLayoutAnimations = disablesImplicitLayoutAnimations
        uiView.configureSurfaceHandoff(usesLiveSurfaceDuringLayoutTransition: usesLiveSurfaceDuringLayoutTransition,
            isLayoutTransitioning: isLayoutTransitioning)
        uiView.configureBoundsRefresh(for: viewModel)
        applyNativeControlsPreferences(nativePreferences, to: uiView)
        uiView.setPlayerViewModel(viewModel, prefersNativePlaybackControls: prefersNativePlaybackControls)
        viewModel.schedulePictureInPictureEnabled(isPictureInPictureEnabled, from: uiView)
        viewModel.attachSurface(uiView, prefersNativePlaybackControls: prefersNativePlaybackControls,
            preservesReadinessDuringSurfaceHandoff: uiView.isLiveSurfaceHandoffActive,
            defersPublishedStateUpdates: true)
        viewModel.endSurfaceMigrationHold()
        uiView.setNeedsLayout()
        uiView.invalidateVideoLayout()
        if disablesImplicitLayoutAnimations || usesLiveSurfaceDuringLayoutTransition {
            uiView.scheduleCoordinatedSurfaceLayoutRefresh(for: viewModel)
        } else { uiView.cancelCoordinatedSurfaceLayoutRefresh() }
        context.coordinator.lastAppliedSignature = signature
    }

    private func makeUpdateSignature(
        isTerminated: Bool,
        nativePreferences: ResolvedNativePreferences,
        isLayoutTransitioning: Bool
    ) -> SurfaceUpdateSignature {
        SurfaceUpdateSignature(
            viewModelID: ObjectIdentifier(viewModel),
            isTerminated: isTerminated,
            prefersNativePlaybackControls: prefersNativePlaybackControls,
            isPictureInPictureEnabled: isPictureInPictureEnabled,
            nativePreferences: nativePreferences,
            disablesImplicitLayoutAnimations: disablesImplicitLayoutAnimations,
            usesLiveSurfaceDuringLayoutTransition: usesLiveSurfaceDuringLayoutTransition,
            isLayoutTransitioning: isLayoutTransitioning,
            videoAspectMode: viewModel.videoAspectMode,
            videoMirrorTransform: viewModel.videoMirrorTransform)
    }

    private func resolveNativeControlsPreferences() -> ResolvedNativePreferences {
        let resolvedShowsControls = prefersNativePlaybackControls
            && (showsNativePlaybackControls ?? NativePlaybackControlsExperiment.storedShowsPlaybackControls())
        let resolvedShowsSpeeds = prefersNativePlaybackControls && resolvedShowsControls
            && (showsNativePlaybackSpeeds ?? NativePlaybackControlsExperiment.storedSpeedsEnabled())
        let resolvedEnablesGestures = prefersNativePlaybackControls
            && (enablesNativeSurfaceGestures ?? NativePlaybackControlsExperiment.usesNativeSurfaceGestureController())
        let effectivePictureInPictureEnabled = isPictureInPictureEnabled && viewModel.playbackContentMode == .video
        let resolvedNativePiP: Bool? = prefersNativePlaybackControls
            ? (viewModel.playbackContentMode != .video
                ? false
                : (nativeAllowsPictureInPicturePlayback ?? (resolvedShowsControls
                    ? NativePlaybackControlsExperiment.storedAllowsPictureInPicturePlayback(
                        fallback: effectivePictureInPictureEnabled) : nil))) : nil
        return ResolvedNativePreferences(
            showsControls: resolvedShowsControls,
            showsSpeeds: resolvedShowsSpeeds,
            enablesGestures: resolvedEnablesGestures,
            effectivePictureInPictureEnabled: effectivePictureInPictureEnabled,
            nativeAllowsPictureInPicturePlayback: resolvedNativePiP)
    }

    private func applyNativeControlsPreferences(
        _ preferences: ResolvedNativePreferences, to view: VideoSurfaceContainerView
    ) {
        view.setPictureInPictureEnabled(preferences.effectivePictureInPictureEnabled)
        view.setNativeAllowsPictureInPicturePlayback(preferences.nativeAllowsPictureInPicturePlayback)
        view.setEnablesNativeSurfaceGestures(preferences.enablesGestures)
        view.setShowsSystemPlaybackControls(preferences.showsControls)
        view.setShowsSystemPlaybackSpeeds(preferences.showsSpeeds)
    }

    static func dismantleUIView(_ uiView: VideoSurfaceContainerView, coordinator: Coordinator) {
        PlayerMetricsLog.diagnostic("surface dismantle view=\(ObjectIdentifier(uiView).hashValue)")
        coordinator.unbind()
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
    var isPortrait: Bool { self == .portrait }
}

final class NativeFullScreenPlayerViewController: AVPlayerViewController {
    var nativeAllowsPictureInPicturePlaybackOverride: Bool?
    var isPlaybackControlsSuppressedBySurfaceGesture = false
    var onPlaybackControlsSuppressionChanged: ((Bool) -> Void)?
    override init(nibName nibNameOrNil: String?, bundle nibBundleOrNil: Bundle?) {
        super.init(nibName: nibNameOrNil, bundle: nibBundleOrNil)
        overrideUserInterfaceStyle = .dark
        updatesNowPlayingInfoCenter = false
    }
    @available(*, unavailable) required init?(coder _: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        view.overrideUserInterfaceStyle = .dark
    }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        if VideoFullscreenOrientationLease.shared.isOrientationLocked,
           let lockedMask = VideoFullscreenOrientationLease.shared.supportedInterfaceOrientations(
               for: view.window?.windowScene)
        {
            return lockedMask
        }
        return .allButUpsideDown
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
    private var videoGravity: AVLayerVideoGravity = .resizeAspect
    private var mirrorTransform: PlayerVideoMirrorTransform = .identity
    private var usesLiveSurfaceDuringLayoutTransition = false
    private var isLayoutTransitioningForSurfaceHandoff = false
    private var lastReportedBounds = CGRect.null
    private var isPendingSurfaceDetach = false
    private var surfaceBindingGeneration = 0
    private var coordinatedSurfaceLayoutTask, deferredSurfaceDetachTask: Task<Void, Never>?
    private var deferredBoundSurfaceLayoutRefreshTask: Task<Void, Never>?
    #if DEBUG
        private(set) var debugBoundSurfaceLayoutRefreshCount = 0
        var debugNativeSurfaceGestureController: NativePlayerSurfaceGestureController { nativeSurfaceGestureController }
    #endif
    private static let coordinatedSurfaceLayoutRefreshDelays: [UInt64] = [
        0, 80_000_000, 180_000_000, 320_000_000, 520_000_000, ]
    private static let deferredSurfaceDetachDelayNanoseconds: UInt64 = 220_000_000
    private static let liveSurfaceHandoffDetachDelayNanoseconds: UInt64 = 900_000_000
    var isLiveSurfaceHandoffActive: Bool {
        usesLiveSurfaceDuringLayoutTransition && isLayoutTransitioningForSurfaceHandoff
    }
    func isBound(to viewModel: PlayerStateViewModel) -> Bool {
        !isPendingSurfaceDetach && playerViewModel === viewModel && !viewModel.isTerminated
    }
    var isPreparingForSurfaceDetach: Bool { isPendingSurfaceDetach }
    func cancelPendingSurfaceDetachIfPossible(for viewModel: PlayerStateViewModel) -> Bool {
        guard playerViewModel === viewModel, !viewModel.isTerminated else { return false }
        cancelDeferredSurfaceDetach()
        isPendingSurfaceDetach = false
        configureBoundsRefresh(for: viewModel)
        return true
    }
    func configureSurfaceHandoff(usesLiveSurfaceDuringLayoutTransition: Bool, isLayoutTransitioning: Bool) {
        self.usesLiveSurfaceDuringLayoutTransition = usesLiveSurfaceDuringLayoutTransition
        isLayoutTransitioningForSurfaceHandoff = isLayoutTransitioning
    }
    func configureBoundsRefresh(for viewModel: PlayerStateViewModel, synchronously: Bool = false) {
        onBoundsChange = { [weak self, weak viewModel] in
            guard let self, let viewModel, self.isBound(to: viewModel) else { return }
            if synchronously {
                self.cancelDeferredBoundSurfaceLayoutRefresh()
                #if DEBUG
                    PlayerMetricsLog.signpostEvent("VideoDetailSynchronousBoundsRefresh")
                #endif
                self.refreshBoundPlayerSurfaceLayout(for: viewModel)
            } else { self.scheduleDeferredBoundSurfaceLayoutRefresh(for: viewModel) }
        }
    }
    func setPlayerViewModel(_ viewModel: PlayerStateViewModel, prefersNativePlaybackControls: Bool) {
        cancelDeferredSurfaceDetach()
        let bindingChanged =
            playerViewModel !== viewModel || self.prefersNativePlaybackControls != prefersNativePlaybackControls
            || isPendingSurfaceDetach
        if playerViewModel !== viewModel || isPendingSurfaceDetach { surfaceBindingGeneration &+= 1 }
        isPendingSurfaceDetach = false
        playerViewModel = viewModel
        self.prefersNativePlaybackControls = prefersNativePlaybackControls
        let nextGravity = viewModel.videoAspectMode.videoGravity
        let nextMirror = viewModel.videoMirrorTransform
        if videoGravity != nextGravity { videoGravity = nextGravity }
        if mirrorTransform != nextMirror { mirrorTransform = nextMirror }
        applyVideoDisplayConfiguration()
        if !prefersNativePlaybackControls { setNativePlaybackControllerEnabled(false) }
        if bindingChanged { configureNativeSurfaceGestures() }
    }
    func setVideoGravity(_ gravity: AVLayerVideoGravity) {
        guard videoGravity != gravity else { return }
        videoGravity = gravity
        applyVideoDisplayConfiguration()
    }
    func setMirrorTransform(_ transform: PlayerVideoMirrorTransform) {
        guard mirrorTransform != transform else { return }
        mirrorTransform = transform
        applyVideoDisplayConfiguration()
    }
    private func applyVideoDisplayConfiguration() {
        if nativePlayerViewController.videoGravity != videoGravity {
            nativePlayerViewController.videoGravity = videoGravity
        }
        if drawableView.transform != mirrorTransform.affineTransform {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            UIView.performWithoutAnimation {
                drawableView.transform = mirrorTransform.affineTransform
            }
            CATransaction.commit()
        }
        if isNativePlaybackControllerEnabled {
            applyNativePlayerLayout()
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
    func makePlaybackTransitionSnapshotImage() -> UIImage? {
        drawableView.layoutIfNeeded()
        guard drawableView.bounds.width > 1, drawableView.bounds.height > 1 else { return nil }
        let format = UIGraphicsImageRendererFormat.default()
        format.opaque = true
        return UIGraphicsImageRenderer(bounds: drawableView.bounds, format: format).image { context in
            UIColor.black.setFill()
            context.fill(drawableView.bounds)
            if !drawableView.drawHierarchy(in: drawableView.bounds, afterScreenUpdates: false) {
                drawableView.layer.render(in: context.cgContext)
            }
        }
    }
    func detachPlayerSurface(
        preservingReadinessDuringSurfaceHandoff: Bool = false, defersPublishedStateUpdates: Bool = false
    ) {
        cancelDeferredSurfaceDetach()
        cancelCoordinatedSurfaceLayoutRefresh()
        cancelDeferredBoundSurfaceLayoutRefresh()
        surfaceBindingGeneration &+= 1
        isPendingSurfaceDetach = true
        onBoundsChange = nil
        playerViewModel?.detachSurface(
            self, preservesReadinessDuringSurfaceHandoff: preservingReadinessDuringSurfaceHandoff,
            defersPublishedStateUpdates: defersPublishedStateUpdates)
        setNativePlaybackControllerEnabled(false)
        playerViewModel = nil
    }
    func detachPlayerSurfaceAfterCurrentTransitionIfNeeded() {
        cancelCoordinatedSurfaceLayoutRefresh()
        cancelDeferredBoundSurfaceLayoutRefresh()
        surfaceBindingGeneration &+= 1
        let detachGeneration = surfaceBindingGeneration
        let pendingPlayerViewModel = playerViewModel
        let shouldKeepLiveSurfaceForHandoff =
            pendingPlayerViewModel?.hasPresentedPlayback == true && pendingPlayerViewModel?.isTerminated == false
        PlayerMetricsLog.diagnostic(
            "surface pendingDetach view=\(ObjectIdentifier(self).hashValue) liveHandoff=\(isLiveSurfaceHandoffActive) keep=\(shouldKeepLiveSurfaceForHandoff)"
        )
        isPendingSurfaceDetach = true
        onBoundsChange = nil
        if shouldKeepLiveSurfaceForHandoff {
            pendingPlayerViewModel?.beginSurfaceMigrationHold()
            deferPlayerSurfaceDetachAfterLayoutHandoff(
                generation: detachGeneration, pendingPlayerViewModel: pendingPlayerViewModel,
                delayNanoseconds: Self.liveSurfaceHandoffDetachDelayNanoseconds,
                preservingReadinessDuringSurfaceHandoff: true)
            return }
        guard let coordinator = enclosingNavigationController()?.transitionCoordinator else {
            deferPlayerSurfaceDetachAfterLayoutHandoff(
                generation: detachGeneration, pendingPlayerViewModel: pendingPlayerViewModel,
                delayNanoseconds: Self.deferredSurfaceDetachDelayNanoseconds,
                preservingReadinessDuringSurfaceHandoff: false)
            return }
        coordinator.animate(alongsideTransition: nil) { [weak self] context in
            guard let self, self.surfaceBindingGeneration == detachGeneration,
                self.playerViewModel === pendingPlayerViewModel else { return }
            if context.isCancelled {
                self.isPendingSurfaceDetach = false
                if let playerViewModel = self.playerViewModel, !playerViewModel.isTerminated {
                    self.configureBoundsRefresh(for: playerViewModel)
                    playerViewModel.refreshSurfaceLayout()
                    self.scheduleCoordinatedSurfaceLayoutRefresh(for: playerViewModel)
                } else { self.detachPlayerSurface() }
            } else { self.detachPlayerSurface() }
        }
    }
    private func deferPlayerSurfaceDetachAfterLayoutHandoff(
        generation: Int, pendingPlayerViewModel: PlayerStateViewModel?, delayNanoseconds: UInt64,
        preservingReadinessDuringSurfaceHandoff: Bool) {
        deferredSurfaceDetachTask?.cancel()
        deferredSurfaceDetachTask = Task { @MainActor [weak pendingPlayerViewModel] in
            try? await Task.sleep(nanoseconds: delayNanoseconds)
            guard !Task.isCancelled, self.surfaceBindingGeneration == generation,
                self.playerViewModel === pendingPlayerViewModel else { return }
            self.detachPlayerSurface(preservingReadinessDuringSurfaceHandoff: preservingReadinessDuringSurfaceHandoff)
        }
    }
    func scheduleCoordinatedSurfaceLayoutRefresh(for viewModel: PlayerStateViewModel) {
        coordinatedSurfaceLayoutTask?.cancel()
        let refreshGeneration = surfaceBindingGeneration
        coordinatedSurfaceLayoutTask = Task { @MainActor [weak self, weak viewModel] in
            for delay in Self.coordinatedSurfaceLayoutRefreshDelays {
                if delay == 0 { await Task.yield() } else { try? await Task.sleep(nanoseconds: delay) }
                guard let self, let viewModel, !Task.isCancelled, self.surfaceBindingGeneration == refreshGeneration,
                    self.isBound(to: viewModel) else { return }
                viewModel.refreshSurfaceLayout()
            }
            if let self, self.surfaceBindingGeneration == refreshGeneration { self.coordinatedSurfaceLayoutTask = nil }
        }
    }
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
            return }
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
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit {
        deferredSurfaceDetachTask?.cancel()
        coordinatedSurfaceLayoutTask?.cancel()
        deferredBoundSurfaceLayoutRefreshTask?.cancel()
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        let previousBounds = lastReportedBounds
        performLayoutUpdates { applyVideoSurfaceLayout() }
        guard bounds.width > 1, bounds.height > 1, previousBounds != bounds else { return }
        lastReportedBounds = bounds
        onBoundsChange?()
        #if DEBUG
            reportVideoDetailGeometryIfCorrect()
        #endif
    }
    #if DEBUG
        func reportVideoDetailGeometryIfCorrect() {
            guard let playerViewModel, bounds.width > 1, bounds.height > 1,
                let playerLayer = drawableView.layer.sublayers?.compactMap({ $0 as? AVPlayerLayer }).first
            else { return }
            let expectedSize = drawableView.bounds.size
            let layerSize = playerLayer.frame.size
            guard abs(expectedSize.width - bounds.width) < 0.5, abs(expectedSize.height - bounds.height) < 0.5,
                abs(layerSize.width - expectedSize.width) < 0.5, abs(layerSize.height - expectedSize.height) < 0.5
            else { return }
            playerViewModel.onVideoDetailPlaybackDiagnosticLayoutEvent?(
                .surfaceGeometry(surfaceID: ObjectIdentifier(self)))
        }
    #endif
    func invalidateVideoLayout() {
        performLayoutUpdates { applyVideoSurfaceLayout() }
        scheduleDeferredBoundSurfaceLayoutRefresh()
    }
    private func applyVideoSurfaceLayout() {
        let targetBounds = CGRect(origin: .zero, size: bounds.size)
        let targetCenter = CGPoint(x: bounds.midX, y: bounds.midY)
        if drawableView.bounds != targetBounds { drawableView.bounds = targetBounds }
        if drawableView.center != targetCenter { drawableView.center = targetCenter }
        if drawableView.transform != mirrorTransform.affineTransform {
            drawableView.transform = mirrorTransform.affineTransform
        }
        if isNativePlaybackControllerEnabled {
            installNativePlayerViewControllerIfPossible()
            applyNativePlayerLayout()
        }
        synchronizePlayerLayerFrames()
        drawableView.setNeedsLayout()
    }
    private func synchronizePlayerLayerFrames() {
        guard drawableView.bounds.width > 1, drawableView.bounds.height > 1 else { return }
        if disablesImplicitLayoutAnimations { drawableView.layer.removeAllAnimations() }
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
            guard let self, !Task.isCancelled, self.surfaceBindingGeneration == refreshGeneration else { return }
            guard let resolvedViewModel = viewModel ?? self.playerViewModel else {
                if self.surfaceBindingGeneration == refreshGeneration {
                    self.deferredBoundSurfaceLayoutRefreshTask = nil
                }
                return }
            self.refreshBoundPlayerSurfaceLayout(for: resolvedViewModel)
            #if DEBUG
                self.reportVideoDetailGeometryIfCorrect()
            #endif
            if self.surfaceBindingGeneration == refreshGeneration { self.deferredBoundSurfaceLayoutRefreshTask = nil }
        }
    }
    private func refreshBoundPlayerSurfaceLayout(for playerViewModel: PlayerStateViewModel) {
        guard isBound(to: playerViewModel), bounds.width > 1, bounds.height > 1 else { return }
        #if DEBUG
            debugBoundSurfaceLayoutRefreshCount += 1
        #endif
        playerViewModel.refreshSurfaceLayout()
    }
    private func performLayoutUpdates(_ updates: () -> Void) {
        guard disablesImplicitLayoutAnimations else {
            updates()
            return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        UIView.performWithoutAnimation(updates)
        CATransaction.commit()
    }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            removeNativePlayerViewController()
        } else if isNativePlaybackControllerEnabled { installNativePlayerViewControllerIfPossible() }
    }
    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        if isNativePlaybackControllerEnabled { applyNativePlayerLayout() }
    }
    private func enclosingNavigationController() -> UINavigationController? {
        var responder: UIResponder? = self
        while let current = responder {
            if let viewController = current as? UIViewController, let nav = viewController.navigationController {
                return nav
            }
            responder = current.next
        }
        return nil
    }
    private var effectiveShowsSystemPlaybackControls: Bool {
        showsSystemPlaybackControls && !isSystemPlaybackControlsSuppressedByGesture
    }
    private func setSystemPlaybackControlsSuppressedByGesture(_ isSuppressed: Bool, hidesNativeTransportControls: Bool)
    {
        let previousEffective = effectiveShowsSystemPlaybackControls
        let previousSuppressed = nativePlayerViewController.isPlaybackControlsSuppressedBySurfaceGesture
        isSystemPlaybackControlsSuppressedByGesture = isSuppressed && hidesNativeTransportControls
        nativePlayerViewController.isPlaybackControlsSuppressedBySurfaceGesture = isSuppressed
        let updatedEffective = effectiveShowsSystemPlaybackControls
        if previousEffective != updatedEffective || nativePlayerViewController.showsPlaybackControls != updatedEffective
        {
            nativePlayerViewController.showsPlaybackControls = updatedEffective
        }
        if previousSuppressed != isSuppressed || previousEffective != updatedEffective {
            nativePlayerViewController.onPlaybackControlsSuppressionChanged?(isSuppressed)
        }
    }
    private func configureNativePlayerViewController() {
        overrideUserInterfaceStyle = .dark
        drawableView.overrideUserInterfaceStyle = .dark
        nativePlayerViewController.overrideUserInterfaceStyle = .dark
        nativePlayerViewController.view.overrideUserInterfaceStyle = .dark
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
        if nativePlayerViewController.videoGravity != videoGravity {
            nativePlayerViewController.videoGravity = videoGravity
        }
        let effectivePictureInPictureEnabled = nativeAllowsPictureInPicturePlaybackOverride ?? isPictureInPictureEnabled
        let isPictureInPictureAllowed =
            effectivePictureInPictureEnabled && AVPictureInPictureController.isPictureInPictureSupported()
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
        if nativePlayerViewController.entersFullScreenWhenPlaybackBegins {
            nativePlayerViewController.entersFullScreenWhenPlaybackBegins = false
        }
        if nativePlayerViewController.exitsFullScreenWhenPlaybackEnds {
            nativePlayerViewController.exitsFullScreenWhenPlaybackEnds = false
        }
        if nativePlayerViewController.view.backgroundColor != .black {
            nativePlayerViewController.view.backgroundColor = .black
        }
        if !nativePlayerViewController.view.isOpaque { nativePlayerViewController.view.isOpaque = true }
    }
    private func configureNativeSurfaceGestures() {
        guard isNativePlaybackControllerEnabled, enablesNativeSurfaceGestures, let playerViewModel,
            !playerViewModel.isTerminated else {
            setSystemPlaybackControlsSuppressedByGesture(false, hidesNativeTransportControls: false)
            nativeSurfaceGestureController.detach()
            return }
        nativeSurfaceGestureController.onCustomGestureSuppressionChanged = {
            [weak self] isSuppressed, hidesNativeTransportControls in
            self?.setSystemPlaybackControlsSuppressedByGesture(
                isSuppressed, hidesNativeTransportControls: hidesNativeTransportControls)
        }
        nativeSurfaceGestureController.attach(to: nativePlayerViewController, viewModel: playerViewModel)
    }
    private func installNativePlayerViewControllerIfPossible() {
        guard isNativePlaybackControllerEnabled, playerViewModel?.isNativeFullScreenPresented != true,
            nativePlayerViewController.presentingViewController == nil
        else { return }
        if let existingParent = nativePlayerViewController.parent,
           let window,
           existingParent.viewIfLoaded?.window === window,
           nativePlayerViewController.view.superview === drawableView
        {
            applyNativePlayerLayout()
            nativePlayerViewController.view.isHidden = false
            return
        }
        guard let parentController = nearestViewController,
              !(parentController is UINavigationController),
              !(parentController is UITabBarController)
        else { return }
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
            nativePlayerViewController.presentingViewController == nil else { return }
        if NativePlaybackControlsExperiment.stored(), let window,
            let parentController = nativePlayerViewController.parent {
            let desiredTopInset = -max(0, parentController.view.safeAreaInsets.top - window.safeAreaInsets.top)
            if abs(nativePlayerViewController.additionalSafeAreaInsets.top - desiredTopInset) > 0.5 {
                nativePlayerViewController.additionalSafeAreaInsets.top = desiredTopInset
            }
        }
        AVPlayerLayoutCoordinator.shared.apply(playerController: nativePlayerViewController, in: drawableView,
            gravity: nativePlayerViewController.videoGravity)
    }
    private func removeNativePlayerViewController() {
        guard nativePlayerViewController.parent != nil || nativePlayerViewController.view.superview != nil else {
            return }
        nativePlayerViewController.willMove(toParent: nil)
        nativePlayerViewController.view.removeFromSuperview()
        nativePlayerViewController.removeFromParent()
    }
}

extension UIView {
    var nearestViewController: UIViewController? {
        var responder: UIResponder? = self
        while let currentResponder = responder {
            if let viewController = currentResponder as? UIViewController { return viewController }
            responder = currentResponder.next
        }
        return nil
    }
}

@MainActor final class NativeFullscreenOrientationLease {
    static let shared = NativeFullscreenOrientationLease()
    enum Phase: Equatable {
        case entering(target: UIInterfaceOrientation)
        case fullscreen
        case restoring(target: UIInterfaceOrientation)
    }
    private(set) var phase: Phase?
    private var entryOrientation: UIInterfaceOrientation = .portrait
    private var entryTargetOrientation: UIInterfaceOrientation = .landscapeRight
    private weak var scene: UIWindowScene?
    private weak var orientationController: UIViewController?
    private var geometryObservation: NSKeyValueObservation?
    private var pendingRequestMask: UIInterfaceOrientationMask?
    private var retryTask, timeoutTask: Task<Void, Never>?
    var onRelease: (@MainActor () -> Void)?
    func beginEntry(target: UIInterfaceOrientation, entry: UIInterfaceOrientation, scene: UIWindowScene?,
        orientationController: UIViewController? = nil) {
        cancel()
        entryOrientation = entry
        entryTargetOrientation = target
        self.scene = scene
        self.orientationController = orientationController
        phase = .entering(target: target)
        observeGeometry()
        orientationController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        apply(target: target, allowsAnyLandscapeLock: true)
        scheduleTimeout()
    }
    func beginFullscreenRotation() {
        guard phase != nil else { return }
        cancelTasks()
        let desiredTarget = entryTargetOrientation
        let currentOrientation = scene?.effectiveGeometry.interfaceOrientation
        phase = .fullscreen
        pendingRequestMask = nil
        AppOrientationLock.update(to: .allButUpsideDown, in: scene)
        orientationController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        if !Self.isOrientationSatisfied(currentOrientation, for: desiredTarget, allowsAnyLandscape: true),
            let mask = Self.mask(for: desiredTarget) {
            scene?.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
        }
    }
    func beginRestore() {
        guard phase != nil else { return }
        let target = Self.exitOrientation(
            entry: entryOrientation, fullscreen: scene?.effectiveGeometry.interfaceOrientation)
        phase = .restoring(target: target)
        apply(target: target, allowsAnyLandscapeLock: false)
        scheduleTimeout()
    }
    func finishRestoreIfNeeded() {
        guard case .restoring(let target) = phase else { return }
        if scene?.effectiveGeometry.interfaceOrientation == target {
            release()
            return }
        apply(target: target, allowsAnyLandscapeLock: false)
        scheduleRetry()
    }
    func enforceActiveOrientationIfNeeded(in targetScene: UIWindowScene) {
        guard scene === targetScene else { return }
        handleGeometryChange()
    }
    func cancel() {
        cancelTasks()
        geometryObservation?.invalidate()
        geometryObservation = nil
        pendingRequestMask = nil
        scene = nil
        orientationController = nil
        phase = nil
    }
    private func release() {
        cancel()
        onRelease?()
        onRelease = nil
    }
    private func apply(target: UIInterfaceOrientation, allowsAnyLandscapeLock: Bool) {
        guard let requestMask = Self.mask(for: target),
            let lockMask = allowsAnyLandscapeLock ? Self.entryLockMask(for: target) : Self.mask(for: target),
            pendingRequestMask != requestMask else { return }
        pendingRequestMask = requestMask
        AppOrientationLock.update(to: lockMask, in: scene)
        scene?.requestGeometryUpdate(.iOS(interfaceOrientations: requestMask)) { [weak self] _ in
            Task { @MainActor [weak self] in
                if let self, self.pendingRequestMask == requestMask { self.pendingRequestMask = nil }
            }
        }
    }
    private func handleGeometryChange() {
        let current = scene?.effectiveGeometry.interfaceOrientation
        switch phase {
        case .entering(let target): if !Self.isOrientationSatisfied(current, for: target, allowsAnyLandscape: true) {
                apply(target: target, allowsAnyLandscapeLock: true)
            }
        case .restoring(let target): if Self.isOrientationSatisfied(current, for: target, allowsAnyLandscape: false) {
                release()
            } else { apply(target: target, allowsAnyLandscapeLock: false) }
        case .fullscreen, nil: break
        }
    }
    private func observeGeometry() {
        guard geometryObservation == nil, let scene else { return }
        geometryObservation = scene.observe(\.effectiveGeometry, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.handleGeometryChange() }
        }
    }
    private func scheduleRetry() {
        retryTask?.cancel()
        retryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 180_000_000)
            if let self, !Task.isCancelled { self.finishRestoreIfNeeded() }
        }
    }
    private func scheduleTimeout() {
        timeoutTask?.cancel()
        timeoutTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if let self, !Task.isCancelled { self.release() }
        }
    }
    private func cancelTasks() {
        retryTask?.cancel()
        retryTask = nil
        timeoutTask?.cancel()
        timeoutTask = nil
    }
    static func fullscreenTargetOrientation(
        presentationSize: CGSize, currentInterfaceOrientation: UIInterfaceOrientation? = nil,
        deviceOrientation: UIDeviceOrientation = .unknown) -> UIInterfaceOrientation {
        let width = abs(presentationSize.width)
        let height = abs(presentationSize.height)
        if width > 0, height > 0, width.isFinite, height.isFinite, height >= width { return .portrait }
        return preferredLandscapeOrientation(
            currentInterfaceOrientation: currentInterfaceOrientation, deviceOrientation: deviceOrientation)
    }
    static func preferredLandscapeOrientation(
        currentInterfaceOrientation: UIInterfaceOrientation?, deviceOrientation: UIDeviceOrientation
    ) -> UIInterfaceOrientation {
        if currentInterfaceOrientation == .landscapeLeft { return .landscapeLeft }
        if currentInterfaceOrientation == .landscapeRight { return .landscapeRight }
        return deviceOrientation == .landscapeRight ? .landscapeLeft : .landscapeRight
    }
    static func entryLockMask(for target: UIInterfaceOrientation) -> UIInterfaceOrientationMask? {
        target.isLandscape ? .landscape : mask(for: target)
    }
    static func isOrientationSatisfied(
        _ current: UIInterfaceOrientation?, for target: UIInterfaceOrientation, allowsAnyLandscape: Bool) -> Bool {
        allowsAnyLandscape && target.isLandscape ? current?.isLandscape == true : current == target
    }
    static func mask(for orientation: UIInterfaceOrientation) -> UIInterfaceOrientationMask? {
        switch orientation {
        case .portrait: .portrait
        case .portraitUpsideDown: .portraitUpsideDown
        case .landscapeLeft: .landscapeLeft
        case .landscapeRight: .landscapeRight
        case .unknown: nil
        @unknown default: nil
        }
    }
    static func exitOrientation(entry: UIInterfaceOrientation, fullscreen: UIInterfaceOrientation?
    ) -> UIInterfaceOrientation {
        if entry.isPortrait { return .portrait }
        if entry.isLandscape, let fullscreen, fullscreen != .unknown, fullscreen != .portraitUpsideDown {
            return fullscreen
        }
        return entry.isLandscape ? entry : .portrait
    }
}

@MainActor final class NativePlayerSurfaceGestureController: NSObject {
    private enum PanMode {
        case undecided, ignored
        case seeking(duration: TimeInterval)
        case adjusting(target: PlayerSurfaceVerticalAdjustmentTarget, initialValue: Float, didApplyValue: Bool)
    }
    var onCustomGestureSuppressionChanged: ((_ isSuppressed: Bool, _ hidesNativeTransportControls: Bool) -> Void)?
    private weak var playerViewController: AVPlayerViewController?
    private weak var viewModel: PlayerStateViewModel?
    private let hudModel = NativePlayerSurfaceGestureHUDModel()
    private let speedBoostModel = PlayerSpeedBoostModel()
    private let systemControlsController = PlayerSystemControlsController()
    private let volumeAnchorView = PlayerSystemControlsAnchorView()
    private lazy var hostingController: UIHostingController<NativePlayerSurfaceGestureHUD> = {
        let controller = UIHostingController(rootView: NativePlayerSurfaceGestureHUD(
                model: hudModel, speedBoostModel: speedBoostModel,
                onUnlockSpeedBoost: { [weak self] in self?.unlockSpeedBoost() }))
        controller.overrideUserInterfaceStyle = .dark
        return controller
    }()
    private lazy var doubleTapGesture = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
    private lazy var panGesture = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
    private lazy var longPressGesture = UILongPressGestureRecognizer(
        target: self, action: #selector(handleLongPress(_:)))
    private var panMode = PanMode.undecided
    private var panTouchBeganLocation: CGPoint?
    private var panStartLocation: CGPoint?
    private var lastHorizontalTranslationX: CGFloat = 0
    private var currentSeekProgress: Double?
    private var isSpeedBoostGestureActive = false
    private var speedBoostStartLocation: CGPoint?
    private var isCustomGestureSuppressingControls = false
    private var didGestureHideVisibleNativeControls = false
    private var directRestoredShowsPlaybackControls: Bool?
    private var resignActiveCancellable: AnyCancellable?
    private var isPanInteractionActive: Bool {
        switch panMode {
        case .seeking, .adjusting: true
        case .undecided, .ignored: false
        }
    }
    override init() {
        super.init()
        resignActiveCancellable = NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in self?.cancelActiveInteraction(speedBoostReason: .background) }
            }
    }
    #if DEBUG
        var debugLongPressGesture: UILongPressGestureRecognizer { longPressGesture }
        var debugPanGesture: UIPanGestureRecognizer { panGesture }
        var debugSpeedBoostPhase: PlayerSpeedBoostPhase { speedBoostModel.phase }
        var debugSpeedBoostDisplayedRate: BiliPlaybackRate { speedBoostModel.displayedRate }
        var debugIsSpeedBoostIndicatorVisible: Bool { speedBoostModel.isIndicatorVisible }
        var debugHostingViewController: UIViewController { hostingController }
        func debugTriggerLongPress(
            state: UIGestureRecognizer.State, location: CGPoint? = nil, containerWidth: CGFloat = 0) {
            handleLongPressState(state, location: location, containerWidth: containerWidth)
        }
        func debugSimulatePanActive(isSeeking: Bool) {
            if isSeeking {
                panMode = .seeking(duration: 100)
                currentSeekProgress = 0.2
                beginCustomGestureControlsSuppressionIfNeeded()
            } else {
                panMode = .undecided
                endCustomGestureControlsSuppressionIfNeeded()
            }
        }
        func debugShouldBeginLongPress(
            at location: CGPoint, in bounds: CGRect, safeAreaInsets: UIEdgeInsets = .zero, showsPlaybackControls: Bool
        ) -> Bool {
            shouldBeginLongPress(
                at: location, in: bounds, safeAreaInsets: safeAreaInsets, showsPlaybackControls: showsPlaybackControls)
        }
    #endif
    func attach(to playerViewController: AVPlayerViewController, viewModel: PlayerStateViewModel) {
        if self.viewModel !== viewModel {
            cancelActiveInteraction(speedBoostReason: .playerChanged)
            self.viewModel = viewModel
        }
        guard let containerView = playerViewController.contentOverlayView else { return }
        if self.playerViewController === playerViewController, hostingController.view.superview === containerView {
            containerView.isUserInteractionEnabled = true
            hostingController.overrideUserInterfaceStyle = .dark
            hostingController.view.overrideUserInterfaceStyle = .dark
            hostingController.view.isUserInteractionEnabled = true
            refreshSystemControlsAttachment()
            return }
        removeHostedViews()
        self.playerViewController = playerViewController
        containerView.backgroundColor = .clear
        containerView.isOpaque = false
        containerView.isUserInteractionEnabled = true
        configureGestureRecognizersIfNeeded()
        let hostedView = hostingController.view!
        hostingController.overrideUserInterfaceStyle = .dark
        hostedView.overrideUserInterfaceStyle = .dark
        hostedView.translatesAutoresizingMaskIntoConstraints = false
        hostedView.backgroundColor = .clear
        hostedView.isOpaque = false
        hostedView.isUserInteractionEnabled = true
        containerView.addSubview(hostedView)
        NSLayoutConstraint.activate([hostedView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            hostedView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            hostedView.topAnchor.constraint(equalTo: containerView.topAnchor),
            hostedView.bottomAnchor.constraint(equalTo: containerView.bottomAnchor), ])
        volumeAnchorView.translatesAutoresizingMaskIntoConstraints = false
        volumeAnchorView.onAttachmentChange = { [weak systemControlsController] volumeView, window, screen in
            systemControlsController?.attach(volumeView: volumeView, window: window, screen: screen)
        }
        containerView.addSubview(volumeAnchorView)
        NSLayoutConstraint.activate([volumeAnchorView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            volumeAnchorView.topAnchor.constraint(equalTo: containerView.topAnchor),
            volumeAnchorView.widthAnchor.constraint(equalToConstant: 1),
            volumeAnchorView.heightAnchor.constraint(equalToConstant: 1), ])
        refreshSystemControlsAttachment()
    }
    func detach() {
        cancelActiveInteraction(speedBoostReason: .disappear)
        endCustomGestureControlsSuppressionIfNeeded()
        removeHostedViews()
        playerViewController = nil
        viewModel = nil
    }
    private func configureGestureRecognizersIfNeeded() {
        let hostedView = hostingController.view!
        if doubleTapGesture.view == nil {
            doubleTapGesture.numberOfTapsRequired = 2
            doubleTapGesture.cancelsTouchesInView = false
            doubleTapGesture.delaysTouchesBegan = false
            doubleTapGesture.delegate = self
            hostedView.addGestureRecognizer(doubleTapGesture)
        }
        if panGesture.view == nil {
            panGesture.maximumNumberOfTouches = 1
            panGesture.cancelsTouchesInView = true
            panGesture.delaysTouchesBegan = false
            panGesture.delaysTouchesEnded = false
            panGesture.delegate = self
            hostedView.addGestureRecognizer(panGesture)
        }
        if longPressGesture.view == nil {
            longPressGesture.minimumPressDuration = 0.28
            longPressGesture.allowableMovement = 24
            longPressGesture.cancelsTouchesInView = true
            longPressGesture.delaysTouchesBegan = false
            longPressGesture.delaysTouchesEnded = true
            longPressGesture.delegate = self
            hostedView.addGestureRecognizer(longPressGesture)
        }
    }
    private func refreshSystemControlsAttachment() {
        volumeAnchorView.syncWindowAttachment(
            fallbackWindow: playerViewController?.view.window ?? hostingController.view.window)
    }
    @objc private func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended, let view = gesture.view, let viewModel, !viewModel.isTerminated,
            PlayerDoubleTapGesturePolicy.shouldTogglePlayback(
                locationX: gesture.location(in: view).x, width: view.bounds.width) else { return }
        viewModel.togglePlayback()
    }
    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        guard let view = gesture.view, let viewModel, !viewModel.isTerminated else {
            cancelActiveInteraction()
            return }
        switch gesture.state {
        case .began: panStartLocation = panTouchBeganLocation ?? gesture.location(in: view)
            lastHorizontalTranslationX = 0
            currentSeekProgress = nil
            panMode = isSpeedBoostGestureActive ? .ignored : .undecided
        case .changed: guard !isSpeedBoostGestureActive else { return }
            let translation = gesture.translation(in: view)
            let velocity = gesture.velocity(in: view)
            if case .undecided = panMode {
                beginPanInteractionIfNeeded(
                    translation: translation, startLocation: panStartLocation ?? gesture.location(in: view),
                    view: view, viewModel: viewModel)
            }
            updatePanInteraction(
                translation: translation, velocity: velocity, size: view.bounds.size, viewModel: viewModel)
        case .ended: finishPanInteraction(commitsSeek: !isSpeedBoostGestureActive, rollsBackVerticalAdjustment: false)
        case .cancelled, .failed: finishPanInteraction(commitsSeek: false, rollsBackVerticalAdjustment: true)
        default: break
        }
    }
    @objc private func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
        if let view = gesture.view {
            handleLongPressState(gesture.state, location: gesture.location(in: view), containerWidth: view.bounds.width)
        } else { handleLongPressState(gesture.state) }
    }
    private func handleLongPressState(
        _ state: UIGestureRecognizer.State, location: CGPoint? = nil, containerWidth: CGFloat = 0) {
        guard let viewModel, !viewModel.isTerminated else {
            cancelActiveInteraction(speedBoostReason: .terminated)
            return }
        switch state {
        case .began: guard !isSpeedBoostGestureActive, !isPanInteractionActive else { return }
            if let location, containerWidth > 0,
                !PlayerSpeedBoostPolicy.allowsGestureStart(at: location.x, containerWidth: containerWidth) {
                return }
            speedBoostStartLocation = location
            let isSurfacePlaying = viewModel.isPlaying || (playerViewController?.player?.rate ?? 0) > 0
            let didBegin = speedBoostModel.beginIfNeeded(playerViewModel: viewModel, isSurfacePlaying: isSurfacePlaying,
                hidePlaybackControls: { [weak self] in self?.beginCustomGestureControlsSuppressionIfNeeded() })
            isSpeedBoostGestureActive = didBegin
            if didBegin {
                beginCustomGestureControlsSuppressionIfNeeded()
                if case .undecided = panMode { panMode = .ignored }
            }
        case .changed:
            guard isSpeedBoostGestureActive, let location, let start = speedBoostStartLocation else { return }
            speedBoostModel.updateGestureOffset(
                horizontalOffset: location.x - start.x, verticalOffset: location.y - start.y, playerViewModel: viewModel
            )
        case .ended: speedBoostStartLocation = nil
            if isSpeedBoostGestureActive || speedBoostModel.phase == .boosting {
                endSpeedBoostIfActive(reason: .gestureEnded)
            }
        case .cancelled, .failed: speedBoostStartLocation = nil
            if isSpeedBoostGestureActive || speedBoostModel.phase == .boosting {
                endSpeedBoostIfActive(reason: .systemInterrupted)
            }
        default: break
        }
    }
    private func unlockSpeedBoost() {
        guard let viewModel else { return }
        speedBoostModel.unlock(playerViewModel: viewModel) {}
        if !isPanInteractionActive { endCustomGestureControlsSuppressionIfNeeded() }
    }
    private func beginPanInteractionIfNeeded(
        translation: CGPoint, startLocation: CGPoint, view: UIView, viewModel: PlayerStateViewModel) {
        let size = view.bounds.size
        guard let axis = PlayerSurfaceGestureAxisPolicy.axis(
                translation: CGSize(width: translation.x, height: translation.y), activationDistance: 8,
                dominanceRatio: 3) else { return }
        switch axis {
        case .horizontal:
            guard viewModel.canSeek, let duration = resolvedDuration(for: viewModel), duration > 0, size.width > 0
            else {
                panMode = .ignored
                return }
            let startProgress = min(max(viewModel.playbackClock.currentTime / duration, 0), 1)
            panMode = .seeking(duration: duration)
            lastHorizontalTranslationX = 0
            currentSeekProgress = startProgress
            beginCustomGestureControlsSuppressionIfNeeded()
            viewModel.playbackClock.updateSeekPreview(progress: startProgress, force: true)
            viewModel.beginUserScrubInteraction(source: .surfaceGesture)
        case .vertical:
            let edgeContext = verticalEdgeContext(for: view)
            guard PlayerSurfaceVerticalAdjustmentPolicy.allowsVerticalGestureStart(
                at: startLocation,
                in: view.bounds,
                safeAreaInsets: edgeContext.safeAreaInsets,
                isFullscreenActive: edgeContext.isFullscreen,
                protectsBottomEdge: edgeContext.protectsBottomEdge
            ) else {
                panMode = .ignored
                return
            }
            guard let target = PlayerSurfaceVerticalAdjustmentPolicy.target(
                    startLocationX: startLocation.x, width: size.width) else {
                panMode = .ignored
                return }
            refreshSystemControlsAttachment()
            guard let initialValue = systemValue(for: target) else {
                panMode = .ignored
                return }
            panMode = .adjusting(target: target, initialValue: initialValue, didApplyValue: false)
            beginCustomGestureControlsSuppressionIfNeeded()
        }
    }
    private func updatePanInteraction(
        translation: CGPoint, velocity: CGPoint, size: CGSize, viewModel: PlayerStateViewModel) {
        switch panMode {
        case .seeking(let duration): guard size.width > 0 else { return }
            let stepDX = translation.x - lastHorizontalTranslationX
            lastHorizontalTranslationX = translation.x
            let baseProgress = currentSeekProgress ?? viewModel.playbackClock.progress
            let secondsPerWidth = PlayerHorizontalSeekSensitivity.effectiveSecondsPerFullWidth(
                duration: duration, horizontalVelocity: velocity.x)
            let progress = min(max(baseProgress + Double(stepDX / size.width) * secondsPerWidth / duration, 0), 1)
            currentSeekProgress = progress
            viewModel.playbackClock.updateSeekPreview(progress: progress)
            hudModel.presentation = .seek(progress: progress, duration: duration)
        case .adjusting(let target, let initialValue, _):
            let value = PlayerSurfaceVerticalAdjustmentPolicy.adjustedValue(
                initialValue: initialValue, verticalTranslation: translation.y, height: size.height)
            panMode = .adjusting(target: target, initialValue: initialValue, didApplyValue: true)
            applySystemValue(value, for: target)
            hudModel.presentation = .adjustment(target: target, value: value)
        case .undecided, .ignored: break
        }
    }
    private func finishPanInteraction(commitsSeek: Bool, rollsBackVerticalAdjustment: Bool = false) {
        if case .seeking = panMode {
            if commitsSeek, let currentSeekProgress {
                viewModel?.seekAfterSliderCommit(to: currentSeekProgress)
            } else { viewModel?.cancelUserScrubInteraction() }
            viewModel?.playbackClock.clearSeekPreview()
        } else if case .adjusting(let target, let initialValue, let didApplyValue) = panMode,
            rollsBackVerticalAdjustment, didApplyValue
        {
            applySystemValue(initialValue, for: target)
        }
        panMode = .undecided
        panTouchBeganLocation = nil
        panStartLocation = nil
        lastHorizontalTranslationX = 0
        currentSeekProgress = nil
        hudModel.presentation = nil
        if !isSpeedBoostGestureActive && speedBoostModel.phase != .boosting {
            endCustomGestureControlsSuppressionIfNeeded()
        }
    }
    private func cancelActiveInteraction(speedBoostReason: PlayerSpeedBoostEndReason = .systemInterrupted) {
        finishPanInteraction(
            commitsSeek: false,
            rollsBackVerticalAdjustment: speedBoostReason == .background || speedBoostReason == .systemInterrupted
        )
        endSpeedBoostIfActive(reason: speedBoostReason)
        endCustomGestureControlsSuppressionIfNeeded()
    }
    private func endSpeedBoostIfActive(reason: PlayerSpeedBoostEndReason) {
        let shouldEndLocked = reason != .gestureEnded && speedBoostModel.phase == .locked
        let wasActive = isSpeedBoostGestureActive || speedBoostModel.phase == .boosting || shouldEndLocked
        isSpeedBoostGestureActive = false
        if wasActive, let viewModel {
            speedBoostModel.end(reason: reason, playerViewModel: viewModel, showPlaybackControls: {})
        }
        if !isPanInteractionActive { endCustomGestureControlsSuppressionIfNeeded() }
    }
    private func beginCustomGestureControlsSuppressionIfNeeded() {
        guard !isCustomGestureSuppressingControls else { return }
        if Self.areNativeControlsCurrentlyVisible(in: playerViewController) {
            didGestureHideVisibleNativeControls = true
        }
        isCustomGestureSuppressingControls = true
        if let onCustomGestureSuppressionChanged {
            onCustomGestureSuppressionChanged(true, didGestureHideVisibleNativeControls)
        } else if didGestureHideVisibleNativeControls, let playerViewController,
            playerViewController.showsPlaybackControls {
            directRestoredShowsPlaybackControls = true
            playerViewController.showsPlaybackControls = false
        }
    }
    private func endCustomGestureControlsSuppressionIfNeeded() {
        guard isCustomGestureSuppressingControls || directRestoredShowsPlaybackControls != nil else { return }
        isCustomGestureSuppressingControls = false
        didGestureHideVisibleNativeControls = false
        onCustomGestureSuppressionChanged?(false, false)
        if let restored = directRestoredShowsPlaybackControls {
            directRestoredShowsPlaybackControls = nil
            playerViewController?.showsPlaybackControls = restored
        }
    }
    static func areNativeControlsCurrentlyVisible(in playerViewController: AVPlayerViewController?) -> Bool {
        guard let playerViewController, playerViewController.showsPlaybackControls,
            let rootView = playerViewController.viewIfLoaded else { return false }
        let overlay = playerViewController.contentOverlayView
        var queue: [UIView] = rootView.subviews.filter { $0 !== overlay }
        var controlsRoot: UIView?
        var animatedViews: [UIView] = []
        while !queue.isEmpty {
            let view = queue.removeFirst()
            if view === overlay { continue }
            let className = NSStringFromClass(type(of: view))
            if controlsRoot == nil,
                className.contains("MobileGlassControls") || className.contains("ChromelessControls") {
                controlsRoot = view
            } else if className.contains("DisplayModeControls") || className.contains("TimelineView")
                || className.contains("AuxiliaryControls") || className.contains("PlaybackControls") {
                animatedViews.append(view)
            }
            queue.append(contentsOf: view.subviews)
        }
        if let controlsRoot, controlsRoot.isHidden || controlsRoot.alpha <= 0.05 { return false }
        if !animatedViews.isEmpty {
            return animatedViews.contains { !$0.isHidden && $0.window != nil && $0.alpha > 0.05 }
        }
        return true
    }
    private func verticalEdgeContext(for view: UIView)
        -> (safeAreaInsets: UIEdgeInsets, isFullscreen: Bool, protectsBottomEdge: Bool)
    {
        let window = view.window ?? playerViewController?.view.window
        let windowSafe = window?.safeAreaInsets ?? .zero
        let effectiveSafe = UIEdgeInsets(
            top: max(view.safeAreaInsets.top, windowSafe.top),
            left: max(view.safeAreaInsets.left, windowSafe.left),
            bottom: max(view.safeAreaInsets.bottom, windowSafe.bottom),
            right: max(view.safeAreaInsets.right, windowSafe.right)
        )
        let isFullscreen = viewModel?.isNativeFullScreenPresented == true
            || (window.map { view.bounds.height >= $0.bounds.height - 2 } ?? false)
        let protectsBottomEdge: Bool = {
            guard let window, window.bounds.height > 0 else { return false }
            let frameInWindow = view.convert(view.bounds, to: window)
            return window.bounds.maxY - frameInWindow.maxY <= 24
        }()
        return (effectiveSafe, isFullscreen, protectsBottomEdge)
    }
    private func shouldBeginSurfaceGesture(
        at location: CGPoint, in bounds: CGRect, safeAreaInsets: UIEdgeInsets, showsPlaybackControls: Bool) -> Bool {
        guard location.x > max(safeAreaInsets.left, 24), location.x < bounds.width - max(safeAreaInsets.right, 24)
        else { return false }
        let windowBounds = playerViewController?.view.window?.bounds
        let isFullscreen = viewModel?.isNativeFullScreenPresented == true
            || (windowBounds.map { bounds.height >= $0.height - 2 } ?? false)
        if isFullscreen {
            let windowSafe = playerViewController?.view.window?.safeAreaInsets ?? .zero
            let effectiveSafe = UIEdgeInsets(
                top: max(safeAreaInsets.top, windowSafe.top),
                left: max(safeAreaInsets.left, windowSafe.left),
                bottom: max(safeAreaInsets.bottom, windowSafe.bottom),
                right: max(safeAreaInsets.right, windowSafe.right)
            )
            let exclusions = PlayerSurfaceVerticalAdjustmentPolicy.systemEdgeVerticalExclusionInsets(
                containerHeight: bounds.height,
                safeAreaInsets: effectiveSafe,
                isFullscreenActive: true
            )
            if location.y < exclusions.top { return false }
        }
        return !(showsPlaybackControls && location.y > bounds.height - safeAreaInsets.bottom - 52)
    }
    private func shouldBeginLongPress(
        at location: CGPoint, in bounds: CGRect, safeAreaInsets: UIEdgeInsets, showsPlaybackControls: Bool) -> Bool {
        shouldBeginSurfaceGesture(
            at: location, in: bounds, safeAreaInsets: safeAreaInsets, showsPlaybackControls: showsPlaybackControls)
            && !isPanInteractionActive
    }
    private func resolvedDuration(for viewModel: PlayerStateViewModel) -> TimeInterval? {
        viewModel.playbackClock.duration ?? viewModel.displayDuration
    }
    private func systemValue(for target: PlayerSurfaceVerticalAdjustmentTarget) -> Float? {
        target == .brightness ? systemControlsController.displayBrightness : systemControlsController.outputVolume
    }
    private func applySystemValue(_ value: Float, for target: PlayerSurfaceVerticalAdjustmentTarget) {
        if target == .brightness {
            systemControlsController.setDisplayBrightness(value)
        } else {
            refreshSystemControlsAttachment()
            systemControlsController.setOutputVolume(value)
        }
    }
    private func removeHostedViews() {
        volumeAnchorView.detachFromCoordinator()
        volumeAnchorView.removeFromSuperview()
        guard hostingController.parent != nil || hostingController.view.superview != nil else { return }
        if hostingController.parent != nil { hostingController.willMove(toParent: nil) }
        hostingController.view.removeFromSuperview()
        if hostingController.parent != nil { hostingController.removeFromParent() }
    }
}

extension NativePlayerSurfaceGestureController: UIGestureRecognizerDelegate {
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let view = gestureRecognizer.view else { return true }
        let location = gestureRecognizer.location(in: view)
        let nativeControlsVisible = Self.areNativeControlsCurrentlyVisible(in: playerViewController)
        if gestureRecognizer === panGesture {
            let startLocation = panTouchBeganLocation ?? location
            guard !isSpeedBoostGestureActive, shouldBeginSurfaceGesture(
                at: startLocation, in: view.bounds, safeAreaInsets: view.safeAreaInsets,
                showsPlaybackControls: nativeControlsVisible)
            else {
                panTouchBeganLocation = nil
                return false
            }
            let velocity = panGesture.velocity(in: view)
            let edgeContext = verticalEdgeContext(for: view)
            if abs(velocity.y) > abs(velocity.x),
               !PlayerSurfaceVerticalAdjustmentPolicy.allowsVerticalGestureStart(
                   at: startLocation,
                   in: view.bounds,
                   safeAreaInsets: edgeContext.safeAreaInsets,
                   isFullscreenActive: edgeContext.isFullscreen,
                   protectsBottomEdge: edgeContext.protectsBottomEdge
               )
            {
                panTouchBeganLocation = nil
                return false
            }
            return true
        }
        if gestureRecognizer === longPressGesture {
            return shouldBeginLongPress(at: location, in: view.bounds, safeAreaInsets: view.safeAreaInsets,
                showsPlaybackControls: nativeControlsVisible)
        }
        return true
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        let isOwn = gestureRecognizer === panGesture || gestureRecognizer === longPressGesture
            || gestureRecognizer === doubleTapGesture
        let isOtherOwn = otherGestureRecognizer === panGesture || otherGestureRecognizer === longPressGesture
            || otherGestureRecognizer === doubleTapGesture
        if isOwn && isOtherOwn {
            return gestureRecognizer !== doubleTapGesture && otherGestureRecognizer !== doubleTapGesture
        }
        return gestureRecognizer === doubleTapGesture
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        var touchedView = touch.view
        while let currentView = touchedView, currentView !== gestureRecognizer.view {
            if currentView is UIControl { return false }
            touchedView = currentView.superview
        }
        if gestureRecognizer === panGesture, let view = gestureRecognizer.view {
            panTouchBeganLocation = touch.location(in: view)
        }
        return true
    }
}

@MainActor private final class NativePlayerSurfaceGestureHUDModel: ObservableObject {
    enum Presentation {
        case seek(progress: Double, duration: TimeInterval)
        case adjustment(target: PlayerSurfaceVerticalAdjustmentTarget, value: Float)
    }
    @Published var presentation: Presentation?
}

private struct NativePlayerSurfaceGestureHUD: View {
    @AppStorage(LibraryStore.hidesLockedSpeedBoostIndicatorKey)
    private var storedHidesLockedSpeedBoostIndicator = false
    @ObservedObject var model: NativePlayerSurfaceGestureHUDModel
    @ObservedObject var speedBoostModel: PlayerSpeedBoostModel
    var hidesLockedSpeedBoostIndicatorOverride: Bool? = nil
    let onUnlockSpeedBoost: () -> Void
    private var hidesLockedSpeedBoostIndicator: Bool {
        hidesLockedSpeedBoostIndicatorOverride ?? storedHidesLockedSpeedBoostIndicator
    }
    var body: some View {
        ZStack {
            Group {
                switch model.presentation {
                case .seek(let progress, let duration): PlayerSeekPreviewOverlay(
                        presentation: PlayerSeekPreviewPresentation(
                            progress: progress, duration: duration, image: nil, imageAspectRatio: nil, isLoading: false,
                            isCancelPending: false))
                case .adjustment(let target, let value):
                    PlayerSurfaceVerticalAdjustmentIndicator(target: target, value: value)
                case nil: EmptyView()
                }
            }.allowsHitTesting(false)
            if speedBoostModel.isIndicatorVisible(hidesLockedIndicator: hidesLockedSpeedBoostIndicator) {
                PlayerSpeedBoostIndicator(phase: speedBoostModel.phase, displayedRate: speedBoostModel.displayedRate,
                    displayedRateTitle: speedBoostModel.displayedRateTitle,
                    isLockTargetHighlighted: speedBoostModel.isLockTargetHighlighted, onUnlock: onUnlockSpeedBoost
                ).allowsHitTesting(speedBoostModel.phase == .locked).padding(.top, 12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    .accessibilityIdentifier("ui.player.nativeSpeedBoostIndicator")
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).environment(\.colorScheme, .dark)
    }
}
