import AVFoundation
import Combine
import CoreGraphics
import Foundation
import MediaPlayer
import SwiftUI
import UIKit

nonisolated enum PlayerDoubleTapGesturePolicy {
    static func shouldTogglePlayback(locationX: CGFloat, width: CGFloat) -> Bool {
        width > 0 && locationX >= 0 && locationX <= width
    }
}

enum PlayerHorizontalSeekSensitivity {
    private static let piliPlusDefaultSecondsPerFullWidth: TimeInterval = 90
    private static let velocityBoostThresholdPointsPerSecond: CGFloat = 75
    private static let velocityBoostSaturationPointsPerSecond: CGFloat = 650
    static func secondsPerFullWidth(duration _: TimeInterval?) -> TimeInterval { piliPlusDefaultSecondsPerFullWidth }
    static func effectiveSecondsPerFullWidth(duration: TimeInterval?, horizontalVelocity: CGFloat) -> TimeInterval {
        let baseSeconds = secondsPerFullWidth(duration: duration)
        let speed = abs(horizontalVelocity)
        guard speed > velocityBoostThresholdPointsPerSecond else { return baseSeconds }
        let normalized = min(max((speed - velocityBoostThresholdPointsPerSecond)
                    / (velocityBoostSaturationPointsPerSecond - velocityBoostThresholdPointsPerSecond), 0), 1)
        let maxFastSeconds: TimeInterval = if let duration, duration > 0 {
                min(max(baseSeconds, min(max(360, duration * 0.85), 1_500)), duration)
            } else { 360 }
        guard maxFastSeconds > baseSeconds else { return baseSeconds }
        return baseSeconds + (maxFastSeconds - baseSeconds) * Double(pow(normalized, 0.82))
    }
}

enum PlayerSurfaceVerticalAdjustmentTarget: Equatable {
    case brightness
    case volume
    var accessibilityLabel: String {
        switch self {
        case .brightness: "屏幕亮度"
        case .volume: "音量"
        }
    }
}

nonisolated enum PlayerSurfaceGestureAxis: Equatable {
    case horizontal
    case vertical
}

nonisolated enum PlayerSurfaceGestureAxisPolicy {
    static func axis(translation: CGSize, activationDistance: CGFloat, dominanceRatio: CGFloat)
        -> PlayerSurfaceGestureAxis? {
        let h = abs(translation.width)
        let v = abs(translation.height)
        if h >= activationDistance, h > v * dominanceRatio { return .horizontal }
        if v >= activationDistance, v > h * dominanceRatio { return .vertical }
        return nil
    }
}

nonisolated enum PlayerSurfaceVerticalZoneAction: Equatable {
    case brightness
    case volume
    case fullscreenToggle
    var adjustmentTarget: PlayerSurfaceVerticalAdjustmentTarget? {
        switch self {
        case .brightness: .brightness
        case .volume: .volume
        case .fullscreenToggle: nil
        }
    }
}

nonisolated enum PlayerSurfaceFullscreenSwipeDirection: Equatable {
    case enterFullscreen
    case exitFullscreen
}

nonisolated enum PlayerSurfaceVerticalAdjustmentPolicy {
    static func target(startLocationX: CGFloat, width: CGFloat) -> PlayerSurfaceVerticalAdjustmentTarget? {
        guard width > 0, startLocationX >= 0, startLocationX <= width else { return nil }
        return startLocationX < width / 2 ? .brightness : .volume
    }
    static func zoneAction(startLocationX: CGFloat, width: CGFloat, threeZoneEnabled: Bool)
        -> PlayerSurfaceVerticalZoneAction? {
        guard width > 0, startLocationX >= 0, startLocationX <= width else { return nil }
        guard threeZoneEnabled else { return startLocationX < width / 2 ? .brightness : .volume }
        let third = width / 3
        if startLocationX < third { return .brightness }
        return startLocationX < third * 2 ? .fullscreenToggle : .volume
    }
    static func fullscreenSwipeDirection(verticalTranslation: CGFloat, isFullscreenActive: Bool, threshold: CGFloat = 36
    ) -> PlayerSurfaceFullscreenSwipeDirection? {
        if !isFullscreenActive && verticalTranslation <= -threshold { return .enterFullscreen }
        if isFullscreenActive && verticalTranslation >= threshold { return .exitFullscreen }
        return nil
    }
    static func shouldBegin(translation: CGSize, activationDistance: CGFloat, dominanceRatio: CGFloat) -> Bool {
        PlayerSurfaceGestureAxisPolicy.axis(
            translation: translation, activationDistance: activationDistance, dominanceRatio: dominanceRatio)
            == .vertical
    }
    static func adjustedValue(initialValue: Float, verticalTranslation: CGFloat, height: CGFloat) -> Float {
        let clamped = min(max(initialValue, 0), 1)
        guard height > 0 else { return clamped }
        return min(max(clamped - Float(verticalTranslation / height), 0), 1)
    }
    static func shouldPresentHardwareVolumeIndicator(
        previousValue: Float, currentValue: Float, isVerticalAdjusting: Bool) -> Bool {
        !isVerticalAdjusting && abs(currentValue - previousValue) > 0.0001
    }
    static func systemEdgeVerticalExclusionInsets(
        containerHeight: CGFloat,
        safeAreaInsets: UIEdgeInsets,
        isFullscreenActive: Bool,
        protectsBottomEdge: Bool = false
    ) -> (top: CGFloat, bottom: CGFloat) {
        guard containerHeight > 0 else { return (0, 0) }
        let topExclusion = isFullscreenActive
            ? min(max(safeAreaInsets.top + 16, 48), containerHeight * 0.28)
            : 0
        let bottomExclusion = (isFullscreenActive || protectsBottomEdge)
            ? min(max(safeAreaInsets.bottom + 36, 56), containerHeight * 0.22)
            : 0
        return (topExclusion, bottomExclusion)
    }
    static func bottomEdgeVerticalExclusion(
        atX locationX: CGFloat,
        in bounds: CGRect,
        safeAreaInsets: UIEdgeInsets,
        isFullscreenActive: Bool,
        protectsBottomEdge: Bool = false
    ) -> CGFloat {
        let baseBottom = systemEdgeVerticalExclusionInsets(
            containerHeight: bounds.height,
            safeAreaInsets: safeAreaInsets,
            isFullscreenActive: isFullscreenActive,
            protectsBottomEdge: protectsBottomEdge
        ).bottom
        guard baseBottom > 0, bounds.width > 0, bounds.height > 0 else { return 0 }
        let centerHalfWidth = min(max(bounds.width * 0.24, 110), 200)
        let isInHomeIndicatorBand = abs(locationX - bounds.width / 2) <= centerHalfWidth
        guard isInHomeIndicatorBand else { return baseBottom }
        return min(baseBottom + 24, bounds.height * 0.28)
    }
    static func allowsVerticalGestureStart(
        at location: CGPoint,
        in bounds: CGRect,
        safeAreaInsets: UIEdgeInsets,
        isFullscreenActive: Bool,
        protectsBottomEdge: Bool = false
    ) -> Bool {
        guard bounds.width > 0, bounds.height > 0,
              location.x >= 0, location.x <= bounds.width,
              location.y >= 0, location.y <= bounds.height
        else { return false }
        let topExclusion = systemEdgeVerticalExclusionInsets(
            containerHeight: bounds.height,
            safeAreaInsets: safeAreaInsets,
            isFullscreenActive: isFullscreenActive,
            protectsBottomEdge: protectsBottomEdge
        ).top
        let bottomExclusion = bottomEdgeVerticalExclusion(
            atX: location.x,
            in: bounds,
            safeAreaInsets: safeAreaInsets,
            isFullscreenActive: isFullscreenActive,
            protectsBottomEdge: protectsBottomEdge
        )
        return location.y >= topExclusion && location.y <= bounds.height - bottomExclusion
    }
}

/// Gestures of the home portrait player (Issue #78). Present only while that player is shown; every other
/// player keeps the regular tap, double tap and vertical swipe behavior.
struct PlayerSurfacePortraitFeedGestures {
    /// Returns false when paging is not possible right now (locked, switching, no feed).
    let onPagingBegan: () -> Bool
    let onPagingChanged: (_ translationY: CGFloat) -> Void
    let onPagingEnded: (_ translationY: CGFloat, _ velocityY: CGFloat, _ cancelled: Bool) -> Void
    let onAccessibilityPage: (PortraitFeedDirection) -> Void
}

/// In the portrait player every vertical swipe pages between videos; there is no brightness or volume swipe.
nonisolated enum PlayerSurfacePortraitFeedZonePolicy {
    /// Touches starting this close to the left edge are left to the navigation back gesture.
    static let systemBackEdgeWidth: CGFloat = 24
    static func reservesSystemBackEdge(touchX: CGFloat) -> Bool { touchX <= systemBackEdgeWidth }
}

/// Coordinates iOS native full-width swipe-back vs horizontal surface scrubbing in portrait stream / portrait playback.
nonisolated enum PlayerPortraitNativeSwipeBackPolicy {
    /// Disables horizontal surface seek only during upright portrait stream / portrait playback when the setting is on.
    /// Classic video detail and landscape fullscreen always keep horizontal surface seek.
    static func allowsHorizontalSurfaceSeek(
        isPortraitFeedActive: Bool,
        isLandscapeFullscreen: Bool,
        nativeSwipeBackEnabled: Bool
    ) -> Bool {
        guard isPortraitFeedActive, !isLandscapeFullscreen else { return true }
        return !nativeSwipeBackEnabled
    }

    /// When `nativeSwipeBackEnabled` is true in portrait playback, both edge pop and full-width content pop are allowed;
    /// when false, only the left-edge pop is allowed so horizontal swipes remain available for seeking.
    static func allowsPortraitSystemBackGesture(
        isEdgeBackGesture: Bool,
        isContentBackGesture: Bool,
        nativeSwipeBackEnabled: Bool
    ) -> Bool {
        if isEdgeBackGesture { return true }
        return isContentBackGesture && nativeSwipeBackEnabled
    }

    /// Validates swipe direction when beginning a portrait system back gesture.
    static func shouldBeginPortraitSystemBackGesture(
        isEdgeBackGesture: Bool,
        isContentBackGesture: Bool,
        nativeSwipeBackEnabled: Bool,
        velocity: CGPoint?,
        translation: CGPoint?
    ) -> Bool {
        guard allowsPortraitSystemBackGesture(
            isEdgeBackGesture: isEdgeBackGesture,
            isContentBackGesture: isContentBackGesture,
            nativeSwipeBackEnabled: nativeSwipeBackEnabled
        ) else { return false }
        if isEdgeBackGesture { return true }
        return VideoDetailTabSwipeNavigationPolicy.shouldBeginSystemBackGesture(
            swipeTabSwitchEnabled: false,
            selectedTab: .detail,
            defaultContentTab: .detail,
            velocity: velocity,
            translation: translation,
            isEdgeBackGesture: false
        )
    }

    /// When horizontal surface seek is disabled, the player pan recognizer only begins on clearly vertical drags
    /// so horizontal drags yield cleanly to iOS's `interactiveContentPopGestureRecognizer`.
    static func shouldBeginSurfacePan(
        velocity: CGPoint,
        translation: CGPoint,
        allowsHorizontalSeek: Bool
    ) -> Bool {
        if allowsHorizontalSeek { return true }
        let absVX = abs(velocity.x)
        let absVY = abs(velocity.y)
        if absVX > 1 || absVY > 1 {
            return absVY > absVX
        }
        let absTX = abs(translation.x)
        let absTY = abs(translation.y)
        if absTX > 0.5 || absTY > 0.5 {
            return absTY > absTX
        }
        return false
    }
}

nonisolated enum PlayerSurfacePinchFullscreenPolicy {
    static let enterFullscreenScaleThreshold: CGFloat = 1.22
    static let exitFullscreenScaleThreshold: CGFloat = 0.80
    static func action(scale: CGFloat, isFullscreenActive: Bool) -> PlayerSurfaceFullscreenSwipeDirection? {
        guard scale.isFinite, scale > 0 else { return nil }
        if !isFullscreenActive, scale >= enterFullscreenScaleThreshold { return .enterFullscreen }
        if isFullscreenActive, scale <= exitFullscreenScaleThreshold { return .exitFullscreen }
        return nil
    }
}

@MainActor final class PlayerSystemControlsController: ObservableObject {
    private weak var volumeView: MPVolumeView?
    private weak var hostWindow: UIWindow?
    private weak var screen: UIScreen?
    private var outputVolumeCancellable: AnyCancellable?
    @Published private(set) var outputVolume: Float
    init() {
        let audioSession = AVAudioSession.sharedInstance()
        outputVolume = audioSession.outputVolume
        outputVolumeCancellable = audioSession.publisher(for: \.outputVolume, options: [.new]).removeDuplicates()
            .receive(on: DispatchQueue.main).sink { [weak self] value in self?.outputVolume = value }
    }
    var displayBrightness: Float? { screen.map { Float($0.brightness) } }
    func attach(volumeView: MPVolumeView?, window: UIWindow?, screen: UIScreen?) {
        self.volumeView = volumeView
        self.hostWindow = window
        self.screen = screen
    }
    func attach(volumeView: MPVolumeView, screen: UIScreen?) {
        attach(volumeView: volumeView, window: volumeView.window, screen: screen)
    }
    func prepareForVolumeAdjustment() {
        if let hostWindow,
           let host = PlayerWindowVolumeHostCoordinator.shared.ensureMountedAndLaidOut(in: hostWindow)
        {
            self.volumeView = host.volumeView
        }
        if let volumeView {
            PlayerSystemControlsHostView.configureHiddenVolumeView(volumeView)
            volumeView.layoutIfNeeded()
        }
    }
    @discardableResult func setOutputVolume(_ value: Float) -> Bool {
        prepareForVolumeAdjustment()
        guard let volumeView, let slider = Self.findVolumeSlider(in: volumeView) else { return false }
        slider.setValue(min(max(value, 0), 1), animated: false)
        slider.sendActions(for: .valueChanged)
        return true
    }
    private static func findVolumeSlider(in view: UIView) -> UISlider? {
        if let slider = view as? UISlider { return slider }
        for subview in view.subviews { if let slider = findVolumeSlider(in: subview) { return slider } }
        return nil
    }
    func setDisplayBrightness(_ value: Float) { screen?.brightness = CGFloat(min(max(value, 0), 1)) }
}

@MainActor final class PlayerWindowVolumeHostCoordinator {
    static let shared = PlayerWindowVolumeHostCoordinator()

    private struct Entry {
        weak var window: UIWindow?
        let hostView: PlayerSystemControlsHostView
        var ownerIDs: Set<UUID>
    }

    private var entriesByWindowID: [ObjectIdentifier: Entry] = [:]
    private var windowIDByOwnerID: [UUID: ObjectIdentifier] = [:]
    private var deferredReleaseGenerationByOwnerID: [UUID: UInt64] = [:]

    init() {}

    func acquire(ownerID: UUID, in window: UIWindow) -> PlayerSystemControlsHostView {
        pruneDeadWindows()
        deferredReleaseGenerationByOwnerID[ownerID, default: 0] &+= 1
        let windowID = ObjectIdentifier(window)
        if let previousWindowID = windowIDByOwnerID[ownerID], previousWindowID != windowID {
            releaseImmediately(ownerID: ownerID)
        }
        var entry = entriesByWindowID[windowID] ?? Entry(
            window: window,
            hostView: PlayerSystemControlsHostView(frame: PlayerSystemControlsHostView.hiddenVolumeViewFrame),
            ownerIDs: []
        )
        entry.window = window
        entry.ownerIDs.insert(ownerID)
        entriesByWindowID[windowID] = entry
        windowIDByOwnerID[ownerID] = windowID
        mountAtBack(entry.hostView, in: window)
        return entry.hostView
    }

    @discardableResult func ensureMountedAndLaidOut(in window: UIWindow) -> PlayerSystemControlsHostView? {
        pruneDeadWindows()
        let windowID = ObjectIdentifier(window)
        guard let entry = entriesByWindowID[windowID], !entry.ownerIDs.isEmpty else { return nil }
        mountAtBack(entry.hostView, in: window)
        return entry.hostView
    }

    func scheduleDeferredRelease(ownerID: UUID) {
        let nextGeneration = deferredReleaseGenerationByOwnerID[ownerID, default: 0] &+ 1
        deferredReleaseGenerationByOwnerID[ownerID] = nextGeneration
        DispatchQueue.main.async { [weak self] in
            guard let self, self.deferredReleaseGenerationByOwnerID[ownerID] == nextGeneration else { return }
            self.releaseImmediately(ownerID: ownerID)
        }
    }

    func release(ownerID: UUID) {
        releaseImmediately(ownerID: ownerID)
    }

    private func releaseImmediately(ownerID: UUID) {
        pruneDeadWindows()
        deferredReleaseGenerationByOwnerID.removeValue(forKey: ownerID)
        guard let windowID = windowIDByOwnerID.removeValue(forKey: ownerID),
              var entry = entriesByWindowID[windowID]
        else { return }
        entry.ownerIDs.remove(ownerID)
        if entry.ownerIDs.isEmpty {
            entriesByWindowID.removeValue(forKey: windowID)
            entry.hostView.removeFromSuperview()
        } else {
            entriesByWindowID[windowID] = entry
        }
    }

    func activeHostView(in window: UIWindow) -> PlayerSystemControlsHostView? {
        pruneDeadWindows()
        let windowID = ObjectIdentifier(window)
        guard let entry = entriesByWindowID[windowID], !entry.ownerIDs.isEmpty else { return nil }
        return entry.hostView
    }

    private func mountAtBack(_ hostView: PlayerSystemControlsHostView, in window: UIWindow) {
        if hostView.superview !== window {
            hostView.removeFromSuperview()
            window.insertSubview(hostView, at: 0)
        } else if window.subviews.first !== hostView {
            window.sendSubviewToBack(hostView)
        }
        hostView.prepareForWindowHosting()
    }

    private func pruneDeadWindows() {
        let deadWindowIDs = entriesByWindowID.compactMap { windowID, entry in
            entry.window == nil ? windowID : nil
        }
        guard !deadWindowIDs.isEmpty else { return }
        let deadSet = Set(deadWindowIDs)
        for windowID in deadWindowIDs {
            if let removed = entriesByWindowID.removeValue(forKey: windowID) {
                removed.hostView.removeFromSuperview()
            }
        }
        windowIDByOwnerID = windowIDByOwnerID.filter { !deadSet.contains($0.value) }
    }
}

final class PlayerSystemControlsAnchorView: UIView {
    private let ownerID = UUID()
    private let coordinator: PlayerWindowVolumeHostCoordinator
    var onAttachmentChange: ((MPVolumeView?, UIWindow?, UIScreen?) -> Void)?

    init(coordinator: PlayerWindowVolumeHostCoordinator = .shared) {
        self.coordinator = coordinator
        super.init(frame: .zero)
        backgroundColor = .clear
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        let ownerID = ownerID
        let coordinator = coordinator
        Task { @MainActor in
            coordinator.release(ownerID: ownerID)
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        syncWindowAttachment(deferReleaseWhenWindowMissing: true)
    }

    func syncWindowAttachment(fallbackWindow: UIWindow? = nil, deferReleaseWhenWindowMissing: Bool = false) {
        if let resolvedWindow = window ?? fallbackWindow {
            let host = coordinator.acquire(ownerID: ownerID, in: resolvedWindow)
            onAttachmentChange?(host.volumeView, resolvedWindow, resolvedWindow.windowScene?.screen)
        } else {
            if deferReleaseWhenWindowMissing {
                coordinator.scheduleDeferredRelease(ownerID: ownerID)
            } else {
                coordinator.release(ownerID: ownerID)
            }
            onAttachmentChange?(nil, nil, nil)
        }
    }

    func detachFromCoordinator() {
        coordinator.release(ownerID: ownerID)
        onAttachmentChange?(nil, nil, nil)
    }
}

struct PlayerSystemControlsHost: UIViewRepresentable {
    let controller: PlayerSystemControlsController
    func makeUIView(context _: Context) -> PlayerSystemControlsAnchorView {
        let view = PlayerSystemControlsAnchorView()
        view.onAttachmentChange = { [weak controller] volumeView, window, screen in
            controller?.attach(volumeView: volumeView, window: window, screen: screen)
        }
        view.syncWindowAttachment()
        return view
    }
    func updateUIView(_ uiView: PlayerSystemControlsAnchorView, context _: Context) {
        uiView.onAttachmentChange = { [weak controller] volumeView, window, screen in
            controller?.attach(volumeView: volumeView, window: window, screen: screen)
        }
        uiView.syncWindowAttachment()
    }
    static func dismantleUIView(_ uiView: PlayerSystemControlsAnchorView, coordinator _: ()) {
        uiView.detachFromCoordinator()
    }
}

final class PlayerSystemControlsHostView: UIView {
    static let hiddenVolumeViewFrame = CGRect(x: 0, y: 0, width: 120, height: 40)
    static func configureHiddenVolumeView(_ volumeView: MPVolumeView) {
        volumeView.showsVolumeSlider = true
        volumeView.isUserInteractionEnabled = false
        volumeView.isHidden = false
        volumeView.alpha = 1.0
        volumeView.clipsToBounds = false
        volumeView.backgroundColor = .clear
        volumeView.tintColor = .clear
        volumeView.isAccessibilityElement = false
        volumeView.accessibilityElementsHidden = true
        volumeView.setMinimumVolumeSliderImage(UIImage(), for: .normal)
        volumeView.setMaximumVolumeSliderImage(UIImage(), for: .normal)
        volumeView.setVolumeThumbImage(UIImage(), for: .normal)
    }
    let volumeView = MPVolumeView(frame: PlayerSystemControlsHostView.hiddenVolumeViewFrame)
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false
        clipsToBounds = false
        isHidden = false
        alpha = 1.0
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        Self.configureHiddenVolumeView(volumeView)
        addSubview(volumeView)
    }
    required init?(coder: NSCoder) { nil }
    func prepareForWindowHosting() {
        frame = Self.hiddenVolumeViewFrame
        clipsToBounds = false
        isHidden = false
        alpha = 1.0
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        Self.configureHiddenVolumeView(volumeView)
        volumeView.frame = bounds
        setNeedsLayout()
        layoutIfNeeded()
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        volumeView.frame = bounds.isEmpty ? Self.hiddenVolumeViewFrame : bounds
    }
}

struct BiliPlayerSurfaceGestureLayerHost<Content: View>: View {
    @EnvironmentObject private var dependencies: AppDependencies
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let content: Content
    let visibilityActions: BiliPlayerPlaybackControlsVisibilityActions
    let speedBoostActions: BiliPlayerSpeedBoostActions
    let viewModel: PlayerStateViewModel
    let allowsDoubleTapPlaybackToggle: Bool
    let seekPreviewModel: PlayerSeekPreviewModel
    let seekPreviewAPI: BiliAPIClient?
    let seekPreviewContext: PlayerSeekPreviewContext?
    let holdCurrentFrameForSeek: () -> Void
    let prepareUserSeekWarmup: (Double, Bool) -> Void
    let resetPreparedScrubProgress: () -> Void
    var isFullscreenActive = false
    var isScreenLocked = false
    var onLockedSingleTap: (() -> Void)? = nil
    var onRequestFullscreen: (() -> Void)? = nil
    var onExitFullscreen: (() -> Void)? = nil
    var portraitFeedGestures: PlayerSurfacePortraitFeedGestures? = nil
    var isPortraitFeedActive = false
    var isLandscapeFullscreen = false
    @StateObject private var systemControlsController = PlayerSystemControlsController()
    @State private var verticalAdjustmentTarget: PlayerSurfaceVerticalAdjustmentTarget?
    @State private var verticalAdjustmentValue: Float?
    @State private var isVerticalAdjusting = false
    @State private var hardwareVolumeIndicatorValue: Float?
    @State private var hardwareVolumeIndicatorDismissTask: Task<Void, Never>?
    @State private var lastGestureRequestedVolume: Float?
    @State private var threeZoneVerticalGestureOverride: Bool?
    @State private var pinchFullscreenGestureOverride: Bool?
    @State private var portraitNativeSwipeBackOverride: Bool?
    private var resolvedDuration: TimeInterval { viewModel.playbackClock.duration ?? viewModel.displayDuration ?? 0 }
    private var allowsHorizontalSurfaceSeek: Bool {
        PlayerPortraitNativeSwipeBackPolicy.allowsHorizontalSurfaceSeek(
            isPortraitFeedActive: isPortraitFeedActive,
            isLandscapeFullscreen: isLandscapeFullscreen,
            nativeSwipeBackEnabled: portraitNativeSwipeBackOverride
                ?? dependencies.libraryStore.portraitNativeSwipeBackEnabled)
    }
    var body: some View {
        ZStack {
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
            PlayerSystemControlsHost(controller: systemControlsController).frame(width: 1, height: 1)
                .allowsHitTesting(false).accessibilityHidden(true)
            BiliPlayerUIKitSurfaceGestureOverlay(
                clock: viewModel.playbackClock, durationHint: viewModel.displayDuration, canSeek: viewModel.canSeek,
                allowsDoubleTapPlaybackToggle: allowsDoubleTapPlaybackToggle, onSingleTap: {
                    if !viewModel.isTerminated { visibilityActions.toggle() }
                }, onDoubleTap: {
                    guard !viewModel.isTerminated else { return }
                    viewModel.togglePlayback()
                    visibilityActions.showAndSchedule()
                }, onBeginSpeedBoost: { speedBoostActions.beginIfNeeded() }, onUpdateSpeedBoost: { h, v in
                    speedBoostActions.updateGestureOffset(horizontalOffset: h, verticalOffset: v)
                }, onEndSpeedBoost: { reason in speedBoostActions.end(reason: reason) },
                onHorizontalSeekStart: { progress in
                    seekPreviewModel.beginScrub(
                        api: seekPreviewAPI, context: seekPreviewContext, source: .surfaceGesture, progress: progress,
                        duration: resolvedDuration)
                    guard !viewModel.isTerminated else { return }
                    visibilityActions.playbackControlsVisibility.hide(animated: false)
                    prepareUserSeekWarmup(progress, true)
                    viewModel.beginUserScrubInteraction(source: .surfaceGesture)
                }, onHorizontalSeekChanged: { progress, velocity in
                    seekPreviewModel.updateScrub(progress: progress, duration: resolvedDuration)
                    guard !viewModel.isTerminated else { return }
                    prepareUserSeekWarmup(progress, false)
                    viewModel.updateLiveScrubPreview(toProgress: progress, horizontalVelocity: velocity)
                }, onHorizontalSeekEnded: { progress in
                    seekPreviewModel.endScrub()
                    if !viewModel.isTerminated {
                        prepareUserSeekWarmup(progress, true)
                        holdCurrentFrameForSeek()
                        viewModel.seekAfterSliderCommit(to: progress)
                    }
                    viewModel.playbackClock.clearSeekPreview()
                    resetPreparedScrubProgress()
                }, onHorizontalSeekCancelled: {
                    seekPreviewModel.endScrub()
                    viewModel.cancelUserScrubInteraction()
                    viewModel.playbackClock.clearSeekPreview()
                    resetPreparedScrubProgress()
                }, onHorizontalSeekCancelPendingChanged: { seekPreviewModel.setCancellationPending($0) },
                threeZoneVerticalGestureEnabled: threeZoneVerticalGestureOverride
                    ?? dependencies.libraryStore.playerThreeZoneVerticalGestureEnabled,
                pinchFullscreenGestureEnabled: pinchFullscreenGestureOverride
                    ?? dependencies.libraryStore.playerPinchFullscreenGestureEnabled,
                isFullscreenActive: isFullscreenActive, isScreenLocked: isScreenLocked,
                onLockedSingleTap: onLockedSingleTap, onRequestFullscreen: onRequestFullscreen,
                onExitFullscreen: onExitFullscreen, systemValueProvider: { target in
                    target == .brightness ? systemControlsController.displayBrightness
                        : systemControlsController.outputVolume
                }, onVerticalAdjustmentBegan: { target, value in
                    if target == .volume {
                        systemControlsController.prepareForVolumeAdjustment()
                    }
                    isVerticalAdjusting = true
                    dismissHardwareVolumeIndicator()
                    verticalAdjustmentTarget = target
                    verticalAdjustmentValue = value
                }, onVerticalAdjustmentChanged: { target, value in
                    verticalAdjustmentTarget = target
                    verticalAdjustmentValue = value
                    switch target {
                    case .brightness: systemControlsController.setDisplayBrightness(value)
                    case .volume: lastGestureRequestedVolume = value
                        systemControlsController.setOutputVolume(value)
                    }
                }, onVerticalAdjustmentEnded: {
                    isVerticalAdjusting = false
                    verticalAdjustmentTarget = nil
                    verticalAdjustmentValue = nil
                }, portraitFeedPaging: portraitFeedGestures,
                allowsHorizontalSurfaceSeek: allowsHorizontalSurfaceSeek,
                isPortraitFeedActive: isPortraitFeedActive
            ).frame(maxWidth: .infinity, maxHeight: .infinity).accessibilityHidden(true)
            if isVerticalAdjusting, let verticalAdjustmentTarget, let verticalAdjustmentValue {
                PlayerSurfaceVerticalAdjustmentIndicator(
                    target: verticalAdjustmentTarget, value: verticalAdjustmentValue).allowsHitTesting(false)
            } else if let hardwareVolumeIndicatorValue {
                PlayerSurfaceVerticalAdjustmentIndicator(target: .volume, value: hardwareVolumeIndicatorValue)
                    .allowsHitTesting(false)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.96)))
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
            .onReceive(dependencies.libraryStore.$playerThreeZoneVerticalGestureEnabled.removeDuplicates()) { enabled in
                if threeZoneVerticalGestureOverride != enabled { threeZoneVerticalGestureOverride = enabled }
            }
            .onReceive(dependencies.libraryStore.$playerPinchFullscreenGestureEnabled.removeDuplicates()) { enabled in
                if pinchFullscreenGestureOverride != enabled { pinchFullscreenGestureOverride = enabled }
            }
            .onReceive(dependencies.libraryStore.$portraitNativeSwipeBackEnabled.removeDuplicates()) { enabled in
                if portraitNativeSwipeBackOverride != enabled { portraitNativeSwipeBackOverride = enabled }
            }
            .onChange(of: systemControlsController.outputVolume) { prev, curr in
                handleOutputVolumeChange(previousValue: prev, currentValue: curr)
            }.onDisappear {
                dismissHardwareVolumeIndicator()
                seekPreviewModel.endScrub()
                speedBoostActions.end(reason: .disappear)
            }.accessibilityElement().accessibilityLabel("播放器画面").accessibilityIdentifier("ui.player.surface")
            .accessibilityAddTraits(.isButton).accessibilityAction {
                if isScreenLocked {
                    onLockedSingleTap?()
                } else if !viewModel.isTerminated {
                    visibilityActions.toggle()
                }
            }.accessibilityActions {
                if let portraitFeedGestures, !isScreenLocked {
                    Button("下一个视频") { portraitFeedGestures.onAccessibilityPage(.next) }
                    Button("上一个视频") { portraitFeedGestures.onAccessibilityPage(.previous) }
                }
            }.id(ObjectIdentifier(viewModel))
    }
    private func handleOutputVolumeChange(previousValue: Float, currentValue: Float) {
        if isVerticalAdjusting { return }
        if let lastGestureRequestedVolume, abs(lastGestureRequestedVolume - currentValue) <= 0.0001 {
            self.lastGestureRequestedVolume = nil
            return }
        lastGestureRequestedVolume = nil
        guard PlayerSurfaceVerticalAdjustmentPolicy.shouldPresentHardwareVolumeIndicator(
                previousValue: previousValue, currentValue: currentValue, isVerticalAdjusting: isVerticalAdjusting)
        else { return }
        hardwareVolumeIndicatorDismissTask?.cancel()
        if reduceMotion {
            hardwareVolumeIndicatorValue = currentValue
        } else {
            withAnimation(.easeOut(duration: 0.14)) { hardwareVolumeIndicatorValue = currentValue }
        }
        hardwareVolumeIndicatorDismissTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled else { return }
            if reduceMotion {
                hardwareVolumeIndicatorValue = nil
            } else {
                withAnimation(.easeIn(duration: 0.16)) { hardwareVolumeIndicatorValue = nil }
            }
        }
    }
    private func dismissHardwareVolumeIndicator() {
        hardwareVolumeIndicatorDismissTask?.cancel()
        hardwareVolumeIndicatorDismissTask = nil
        hardwareVolumeIndicatorValue = nil
    }
}

struct BiliPlayerUIKitSurfaceGestureOverlay: UIViewRepresentable {
    let clock: PlayerPlaybackClock
    let durationHint: TimeInterval?
    let canSeek, allowsDoubleTapPlaybackToggle: Bool
    let onSingleTap, onDoubleTap: () -> Void
    let onBeginSpeedBoost: () -> Bool
    let onUpdateSpeedBoost: (CGFloat, CGFloat) -> Void
    let onEndSpeedBoost: (PlayerSpeedBoostEndReason) -> Void
    let onHorizontalSeekStart: (Double) -> Void
    let onHorizontalSeekChanged: (Double, CGFloat) -> Void
    let onHorizontalSeekEnded: (Double) -> Void
    let onHorizontalSeekCancelled: () -> Void
    let onHorizontalSeekCancelPendingChanged: (Bool) -> Void
    let threeZoneVerticalGestureEnabled, pinchFullscreenGestureEnabled, isFullscreenActive: Bool
    var isScreenLocked = false
    var onLockedSingleTap: (() -> Void)? = nil
    let onRequestFullscreen, onExitFullscreen: (() -> Void)?
    let systemValueProvider: (PlayerSurfaceVerticalAdjustmentTarget) -> Float?
    let onVerticalAdjustmentBegan, onVerticalAdjustmentChanged: (PlayerSurfaceVerticalAdjustmentTarget, Float) -> Void
    let onVerticalAdjustmentEnded: () -> Void
    /// Portrait player only: vertical swipes page between videos.
    var portraitFeedPaging: PlayerSurfacePortraitFeedGestures? = nil
    var allowsHorizontalSurfaceSeek = true
    var isPortraitFeedActive = false
    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }
    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: .zero)
        view.backgroundColor = .clear
        view.isOpaque = false
        context.coordinator.install(on: view)
        return view
    }
    func updateUIView(_ uiView: UIView, context: Context) { context.coordinator.update(parent: self, on: uiView) }
    static func dismantleUIView(_: UIView, coordinator: Coordinator) {
        coordinator.cancelActiveInteractions(speedBoostReason: .disappear)
    }
    @MainActor final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        private enum PanMode {
            case undecided
            case ignored
            case seeking(duration: TimeInterval)
            case adjusting(target: PlayerSurfaceVerticalAdjustmentTarget, initialValue: Float, didApplyValue: Bool)
            case fullscreenToggle(didTrigger: Bool)
            case paging
        }
        private var parent: BiliPlayerUIKitSurfaceGestureOverlay
        private lazy var singleTapGesture = UITapGestureRecognizer(target: self, action: #selector(handleSingleTap(_:)))
        private lazy var doubleTapGesture = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        private lazy var panGesture = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        private lazy var longPressGesture = UILongPressGestureRecognizer(
            target: self, action: #selector(handleLongPress(_:)))
        private lazy var pinchGesture = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
        private var panMode: PanMode = .undecided
        private var panTouchBeganLocation: CGPoint?
        private var panStartLocation: CGPoint = .zero
        private var lastHorizontalTranslationX: CGFloat = 0
        private var currentSeekProgress: Double?
        private var isHorizontalSeekCancelPending = false
        private var isSpeedBoostActive = false
        private var speedBoostStartLocation: CGPoint = .zero
        private var isPinchInteractionActive = false
        private var didTriggerPinchFullscreen = false
        private var wasScreenLocked = false
        private var resignActiveCancellable: AnyCancellable?
        init(parent: BiliPlayerUIKitSurfaceGestureOverlay) {
            self.parent = parent
            super.init()
            resignActiveCancellable = NotificationCenter.default.publisher(
                for: UIApplication.willResignActiveNotification
            ).sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.cancelActiveInteractions(
                        speedBoostReason: .systemInterrupted,
                        rollsBackVerticalAdjustment: true
                    )
                }
            }
        }
        func install(on view: UIView) {
            for tap in [singleTapGesture, doubleTapGesture] {
                tap.cancelsTouchesInView = false
                tap.delaysTouchesBegan = false
                tap.delegate = self
            }
            singleTapGesture.numberOfTapsRequired = 1
            doubleTapGesture.numberOfTapsRequired = 2
            panGesture.maximumNumberOfTouches = 1
            panGesture.cancelsTouchesInView = true
            panGesture.delaysTouchesBegan = false
            panGesture.delaysTouchesEnded = false
            panGesture.delegate = self
            longPressGesture.minimumPressDuration = 0.28
            longPressGesture.allowableMovement = 24
            longPressGesture.cancelsTouchesInView = true
            longPressGesture.delaysTouchesBegan = false
            longPressGesture.delaysTouchesEnded = true
            longPressGesture.delegate = self
            pinchGesture.cancelsTouchesInView = true
            pinchGesture.delaysTouchesBegan = false
            pinchGesture.delegate = self
            for g in [singleTapGesture, doubleTapGesture, panGesture, longPressGesture, pinchGesture] {
                view.addGestureRecognizer(g)
            }
            syncGestureConfig()
        }
        func update(parent: BiliPlayerUIKitSurfaceGestureOverlay, on _: UIView) {
            self.parent = parent
            syncGestureConfig()
        }
        private func syncGestureConfig() {
            let locked = parent.isScreenLocked
            if locked && !wasScreenLocked {
                cancelActiveInteractions(speedBoostReason: .systemInterrupted, rollsBackVerticalAdjustment: false)
            }
            wasScreenLocked = locked
            let allowsGestures = PlayerFullscreenScreenLockPolicy.allowsSurfaceControlGestures(isLocked: locked)
            doubleTapGesture.isEnabled = allowsGestures && parent.allowsDoubleTapPlaybackToggle
            if parent.allowsDoubleTapPlaybackToggle { singleTapGesture.require(toFail: doubleTapGesture) }
            panGesture.isEnabled = allowsGestures
            longPressGesture.isEnabled = allowsGestures
            pinchGesture.isEnabled = allowsGestures && parent.pinchFullscreenGestureEnabled
        }
        func cancelActiveInteractions(
            speedBoostReason: PlayerSpeedBoostEndReason,
            rollsBackVerticalAdjustment: Bool = false
        ) {
            if case .seeking = panMode {
                parent.onHorizontalSeekCancelled()
                parent.clock.clearSeekPreview()
            } else if case .adjusting(let target, let initialValue, let didApplyValue) = panMode {
                if rollsBackVerticalAdjustment, didApplyValue {
                    parent.onVerticalAdjustmentChanged(target, initialValue)
                }
                parent.onVerticalAdjustmentEnded()
            } else if case .paging = panMode {
                parent.portraitFeedPaging?.onPagingEnded(0, 0, true)
            }
            resetPanState()
            isPinchInteractionActive = false
            didTriggerPinchFullscreen = false
            if isSpeedBoostActive {
                isSpeedBoostActive = false
                parent.onEndSpeedBoost(speedBoostReason)
            }
        }
        @objc private func handleSingleTap(_ gesture: UITapGestureRecognizer) {
            guard gesture.state == .ended else { return }
            if parent.isScreenLocked {
                parent.onLockedSingleTap?()
                return
            }
            guard !isSpeedBoostActive, !isPanInteractionActive, !isPinchInteractionActive else { return }
            parent.onSingleTap()
        }
        @objc private func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
            guard gesture.state == .ended, let view = gesture.view, !isSpeedBoostActive, !isPinchInteractionActive
            else { return }
            let location = gesture.location(in: view)
            if PlayerDoubleTapGesturePolicy.shouldTogglePlayback(locationX: location.x, width: view.bounds.width) {
                parent.onDoubleTap()
            } else { parent.onSingleTap() }
        }
        @objc private func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
            switch gesture.state {
            case .began: guard !isSpeedBoostActive, !isPanInteractionActive, !isPinchInteractionActive else { return }
                if let view = gesture.view {
                    let location = gesture.location(in: view)
                    guard PlayerSpeedBoostPolicy.allowsGestureStart(at: location.x, containerWidth: view.bounds.width)
                    else { return }
                    speedBoostStartLocation = location
                } else { speedBoostStartLocation = .zero }
                let didBegin = parent.onBeginSpeedBoost()
                isSpeedBoostActive = didBegin
                if didBegin, case .undecided = panMode { panMode = .ignored }
            case .changed: guard isSpeedBoostActive, let view = gesture.view else { return }
                let location = gesture.location(in: view)
                parent.onUpdateSpeedBoost(location.x - speedBoostStartLocation.x,
                    location.y - speedBoostStartLocation.y)
            case .ended: guard isSpeedBoostActive else { return }
                isSpeedBoostActive = false
                parent.onEndSpeedBoost(.gestureEnded)
            case .cancelled, .failed: guard isSpeedBoostActive else { return }
                isSpeedBoostActive = false
                parent.onEndSpeedBoost(.systemInterrupted)
            default: break
            }
        }
        @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
            guard let view = gesture.view else { return }
            switch gesture.state {
            case .began: panStartLocation = panTouchBeganLocation ?? gesture.location(in: view)
                lastHorizontalTranslationX = 0
                currentSeekProgress = nil
                isHorizontalSeekCancelPending = false
                panMode = (isSpeedBoostActive || isPinchInteractionActive) ? .ignored : .undecided
            case .changed: guard !isSpeedBoostActive, !isPinchInteractionActive else { return }
                let translation = gesture.translation(in: view)
                let location = gesture.location(in: view)
                let velocity = gesture.velocity(in: view)
                let size = view.bounds.size
                if case .undecided = panMode {
                    beginPanIfNeeded(
                        translation: translation,
                        location: location,
                        size: size,
                        safeAreaInsets: effectiveSafeAreaInsets(for: view),
                        protectsBottomEdge: isTouchingWindowBottomEdge(for: view)
                    )
                }
                if case .paging = panMode {
                    // The paging transition moves this view, so the drag is measured in window space.
                    parent.portraitFeedPaging?.onPagingChanged(gesture.translation(in: nil).y)
                    return
                }
                updatePan(translation: translation, location: location, velocity: velocity, size: size)
            case .ended:
                finishPan(
                    commitsSeek: !isSpeedBoostActive,
                    rollsBackVerticalAdjustment: false,
                    gesture: gesture,
                    in: view
                )
            case .cancelled, .failed:
                finishPan(
                    commitsSeek: false,
                    rollsBackVerticalAdjustment: true,
                    gesture: gesture,
                    in: view
                )
            default: break
            }
        }
        private var isPanInteractionActive: Bool {
            switch panMode {
            case .seeking, .adjusting, .fullscreenToggle, .paging: true
            case .undecided, .ignored: false
            }
        }
        private func effectiveSafeAreaInsets(for view: UIView) -> UIEdgeInsets {
            let windowSafe = view.window?.safeAreaInsets ?? .zero
            return UIEdgeInsets(
                top: max(view.safeAreaInsets.top, windowSafe.top),
                left: max(view.safeAreaInsets.left, windowSafe.left),
                bottom: max(view.safeAreaInsets.bottom, windowSafe.bottom),
                right: max(view.safeAreaInsets.right, windowSafe.right)
            )
        }
        private func isTouchingWindowBottomEdge(for view: UIView) -> Bool {
            guard let window = view.window, window.bounds.height > 0 else { return false }
            let frameInWindow = view.convert(view.bounds, to: window)
            return window.bounds.maxY - frameInWindow.maxY <= 24
        }
        private func beginPanIfNeeded(
            translation: CGPoint,
            location: CGPoint,
            size: CGSize,
            safeAreaInsets: UIEdgeInsets,
            protectsBottomEdge: Bool
        ) {
            guard let axis = PlayerSurfaceGestureAxisPolicy.axis(
                    translation: CGSize(width: translation.x, height: translation.y), activationDistance: 8,
                    dominanceRatio: 2.0) else { return }
            switch axis {
            case .horizontal:
                guard parent.allowsHorizontalSurfaceSeek,
                    parent.canSeek, let duration = parent.clock.duration ?? parent.durationHint, duration > 0,
                    size.width > 0 else {
                    panMode = .ignored
                    return }
                let startProgress = min(max(parent.clock.progress, 0), 1)
                panMode = .seeking(duration: duration)
                lastHorizontalTranslationX = 0
                currentSeekProgress = startProgress
                isHorizontalSeekCancelPending = Self.horizontalSeekShouldCancel(at: location, size: size)
                parent.clock.updateSeekPreview(progress: startProgress, force: true)
                parent.onHorizontalSeekStart(startProgress)
                parent.onHorizontalSeekCancelPendingChanged(isHorizontalSeekCancelPending)
            case .vertical:
                guard PlayerSurfaceVerticalAdjustmentPolicy.allowsVerticalGestureStart(
                    at: panStartLocation,
                    in: CGRect(origin: .zero, size: size),
                    safeAreaInsets: safeAreaInsets,
                    isFullscreenActive: parent.isFullscreenActive,
                    protectsBottomEdge: protectsBottomEdge
                ) else {
                    panMode = .ignored
                    return
                }
                if let portraitFeedPaging = parent.portraitFeedPaging {
                    panMode = portraitFeedPaging.onPagingBegan() ? .paging : .ignored
                    return
                }
                guard let action = PlayerSurfaceVerticalAdjustmentPolicy.zoneAction(
                        startLocationX: panStartLocation.x, width: size.width,
                        threeZoneEnabled: parent.threeZoneVerticalGestureEnabled) else {
                    panMode = .ignored
                    return }
                switch action {
                case .brightness, .volume:
                    guard let target = action.adjustmentTarget, let initialValue = parent.systemValueProvider(target)
                    else {
                        panMode = .ignored
                        return }
                    panMode = .adjusting(target: target, initialValue: initialValue, didApplyValue: false)
                    parent.onVerticalAdjustmentBegan(target, initialValue)
                case .fullscreenToggle:
                    let canTrigger =
                        parent.isFullscreenActive ? parent.onExitFullscreen != nil : parent.onRequestFullscreen != nil
                    panMode = canTrigger ? .fullscreenToggle(didTrigger: false) : .ignored
                }
            }
        }
        private func updatePan(translation: CGPoint, location: CGPoint, velocity: CGPoint, size: CGSize) {
            switch panMode {
            case .seeking(let duration): guard size.width > 0 else { return }
                let stepDX = translation.x - lastHorizontalTranslationX
                lastHorizontalTranslationX = translation.x
                let baseProgress = currentSeekProgress ?? parent.clock.progress
                let effectiveSeconds = PlayerHorizontalSeekSensitivity.effectiveSecondsPerFullWidth(
                    duration: duration, horizontalVelocity: velocity.x)
                let progress = min(max(baseProgress + Double(stepDX / size.width) * effectiveSeconds / duration, 0), 1)
                currentSeekProgress = progress
                parent.clock.updateSeekPreview(progress: progress)
                let cancelPending = Self.horizontalSeekShouldCancel(at: location, size: size)
                if cancelPending != isHorizontalSeekCancelPending {
                    isHorizontalSeekCancelPending = cancelPending
                    parent.onHorizontalSeekCancelPendingChanged(cancelPending)
                }
                parent.onHorizontalSeekChanged(progress, velocity.x)
            case .adjusting(let target, let initialValue, _):
                panMode = .adjusting(target: target, initialValue: initialValue, didApplyValue: true)
                parent.onVerticalAdjustmentChanged(
                    target, PlayerSurfaceVerticalAdjustmentPolicy.adjustedValue(
                        initialValue: initialValue, verticalTranslation: translation.y, height: size.height))
            case .fullscreenToggle(let didTrigger): guard !didTrigger,
                    let direction = PlayerSurfaceVerticalAdjustmentPolicy.fullscreenSwipeDirection(
                        verticalTranslation: translation.y, isFullscreenActive: parent.isFullscreenActive)
                else { return }
                panMode = .fullscreenToggle(didTrigger: true)
                Haptics.light()
                if direction == .enterFullscreen { parent.onRequestFullscreen?() } else { parent.onExitFullscreen?() }
            case .paging: parent.portraitFeedPaging?.onPagingChanged(translation.y)
            case .undecided, .ignored: break
            }
        }
        private func finishPan(
            commitsSeek: Bool,
            rollsBackVerticalAdjustment: Bool,
            gesture: UIPanGestureRecognizer,
            in view: UIView
        ) {
            switch panMode {
            case .seeking: if commitsSeek {
                    updatePan(translation: gesture.translation(in: view), location: gesture.location(in: view),
                        velocity: gesture.velocity(in: view), size: view.bounds.size)
                }
                if commitsSeek, !isHorizontalSeekCancelPending {
                    parent.onHorizontalSeekEnded(currentSeekProgress ?? parent.clock.progress)
                } else {
                    parent.onHorizontalSeekCancelled()
                    parent.clock.clearSeekPreview()
                }
            case .adjusting(let target, let initialValue, let didApplyValue):
                if rollsBackVerticalAdjustment, didApplyValue {
                    parent.onVerticalAdjustmentChanged(target, initialValue)
                }
                parent.onVerticalAdjustmentEnded()
            case .paging:
                parent.portraitFeedPaging?.onPagingEnded(
                    gesture.translation(in: nil).y, gesture.velocity(in: nil).y, rollsBackVerticalAdjustment)
            case .fullscreenToggle, .undecided, .ignored: break
            }
            resetPanState()
        }
        private func resetPanState() {
            panMode = .undecided
            panTouchBeganLocation = nil
            panStartLocation = .zero
            lastHorizontalTranslationX = 0
            currentSeekProgress = nil
            isHorizontalSeekCancelPending = false
        }
        private static func horizontalSeekShouldCancel(at location: CGPoint, size: CGSize) -> Bool {
            guard size.width > 0, size.height > 0 else { return false }
            let edgeW = size.width * 0.125
            return location.y <= size.height * 0.125 && (location.x <= edgeW || location.x >= size.width - edgeW)
        }
        @objc private func handlePinch(_ gesture: UIPinchGestureRecognizer) {
            switch gesture.state {
            case .began:
                guard parent.pinchFullscreenGestureEnabled, !isSpeedBoostActive, !isPanInteractionActive else { return }
                isPinchInteractionActive = true
                didTriggerPinchFullscreen = false
                if case .undecided = panMode { panMode = .ignored }
            case .changed:
                guard isPinchInteractionActive, parent.pinchFullscreenGestureEnabled, !didTriggerPinchFullscreen,
                    !isSpeedBoostActive, let direction = PlayerSurfacePinchFullscreenPolicy.action(
                        scale: gesture.scale, isFullscreenActive: parent.isFullscreenActive) else { return }
                let action = direction == .enterFullscreen ? parent.onRequestFullscreen : parent.onExitFullscreen
                guard let action else { return }
                didTriggerPinchFullscreen = true
                Haptics.light()
                action()
            case .ended, .cancelled, .failed: isPinchInteractionActive = false
                didTriggerPinchFullscreen = false
            default: break
            }
        }
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            if gestureRecognizer === panGesture, let view = gestureRecognizer.view {
                let location = touch.location(in: view)
                if (parent.portraitFeedPaging != nil || parent.isPortraitFeedActive),
                    PlayerSurfacePortraitFeedZonePolicy.reservesSystemBackEdge(touchX: location.x)
                {
                    return false
                }
                panTouchBeganLocation = location
            }
            return true
        }
        #if DEBUG
            func debugRecordPanTouchBegan(at location: CGPoint) {
                panTouchBeganLocation = location
            }
            func debugShouldBeginPan(
                fallbackLocation: CGPoint,
                velocity: CGPoint,
                translation: CGPoint = .zero,
                in view: UIView
            ) -> Bool {
                if !PlayerPortraitNativeSwipeBackPolicy.shouldBeginSurfacePan(
                    velocity: velocity,
                    translation: translation,
                    allowsHorizontalSeek: parent.allowsHorizontalSurfaceSeek
                ) {
                    panTouchBeganLocation = nil
                    return false
                }
                let startLocation = panTouchBeganLocation ?? fallbackLocation
                if abs(velocity.y) > abs(velocity.x),
                   !PlayerSurfaceVerticalAdjustmentPolicy.allowsVerticalGestureStart(
                       at: startLocation,
                       in: view.bounds,
                       safeAreaInsets: effectiveSafeAreaInsets(for: view),
                       isFullscreenActive: parent.isFullscreenActive,
                       protectsBottomEdge: isTouchingWindowBottomEdge(for: view)
                   )
                {
                    panTouchBeganLocation = nil
                    return false
                }
                return true
            }
            func debugSimulatePan(
                state: UIGestureRecognizer.State,
                location: CGPoint,
                translation: CGPoint,
                velocity: CGPoint = .zero,
                in view: UIView
            ) {
                switch state {
                case .began:
                    panStartLocation = panTouchBeganLocation ?? location
                    lastHorizontalTranslationX = 0
                    currentSeekProgress = nil
                    isHorizontalSeekCancelPending = false
                    panMode = (isSpeedBoostActive || isPinchInteractionActive) ? .ignored : .undecided
                case .changed:
                    guard !isSpeedBoostActive, !isPinchInteractionActive else { return }
                    let size = view.bounds.size
                    if case .undecided = panMode {
                        beginPanIfNeeded(
                            translation: translation,
                            location: location,
                            size: size,
                            safeAreaInsets: effectiveSafeAreaInsets(for: view),
                            protectsBottomEdge: isTouchingWindowBottomEdge(for: view)
                        )
                    }
                    updatePan(translation: translation, location: location, velocity: velocity, size: size)
                case .ended:
                    if case .adjusting = panMode { parent.onVerticalAdjustmentEnded() }
                    resetPanState()
                case .cancelled, .failed:
                    if case .adjusting(let target, let initialValue, let didApplyValue) = panMode {
                        if didApplyValue { parent.onVerticalAdjustmentChanged(target, initialValue) }
                        parent.onVerticalAdjustmentEnded()
                    }
                    resetPanState()
                default: break
                }
            }
        #endif
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            if parent.isScreenLocked, gestureRecognizer !== singleTapGesture { return false }
            if gestureRecognizer === panGesture, let view = gestureRecognizer.view {
                let velocity = panGesture.velocity(in: view)
                let translation = panGesture.translation(in: view)
                if !PlayerPortraitNativeSwipeBackPolicy.shouldBeginSurfacePan(
                    velocity: velocity,
                    translation: translation,
                    allowsHorizontalSeek: parent.allowsHorizontalSurfaceSeek
                ) {
                    panTouchBeganLocation = nil
                    return false
                }
                let startLocation = panTouchBeganLocation ?? panGesture.location(in: view)
                if abs(velocity.y) > abs(velocity.x),
                   !PlayerSurfaceVerticalAdjustmentPolicy.allowsVerticalGestureStart(
                       at: startLocation,
                       in: view.bounds,
                       safeAreaInsets: effectiveSafeAreaInsets(for: view),
                       isFullscreenActive: parent.isFullscreenActive,
                       protectsBottomEdge: isTouchingWindowBottomEdge(for: view)
                   )
                {
                    panTouchBeganLocation = nil
                    return false
                }
            }
            if gestureRecognizer === pinchGesture {
                return parent.pinchFullscreenGestureEnabled && !isSpeedBoostActive && !isPanInteractionActive
            }
            return true
        }
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            let pair = (gestureRecognizer, otherGestureRecognizer)
            if (pair.0 === panGesture && pair.1 === longPressGesture)
                || (pair.0 === longPressGesture && pair.1 === panGesture)
            { return true }
            if (pair.0 === pinchGesture && pair.1 === panGesture) || (pair.0 === panGesture
                && pair.1 === pinchGesture) {
                return !isPanInteractionActive
            }
            return false
        }
    }
}

struct PlayerSurfaceVerticalAdjustmentIndicator: View {
    let target: PlayerSurfaceVerticalAdjustmentTarget
    let value: Float
    var body: some View {
        let percentText = "\(Int((value * 100).rounded()))%"
        VStack(spacing: 8) {
            Image(systemName: systemImage).font(.title3.weight(.semibold))
            Text(percentText).font(.caption.weight(.semibold)).monospacedDigit()
            ProgressView(value: Double(value), total: 1).tint(.white).frame(width: 86)
        }.biliLiquidGlassForeground(shadowOpacity: 0.24).padding(14).frame(minWidth: 112)
            .biliPlayerLegibleClearGlass(interactive: false, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .accessibilityElement(children: .ignore).accessibilityLabel(target.accessibilityLabel)
            .accessibilityValue(percentText).accessibilityAddTraits(.updatesFrequently)
    }
    private var systemImage: String {
        switch target {
        case .brightness: return "sun.max.fill"
        case .volume: if value <= 0.01 { return "speaker.slash.fill" }
            return value < 0.5 ? "speaker.wave.1.fill" : "speaker.wave.2.fill"
        }
    }
}
