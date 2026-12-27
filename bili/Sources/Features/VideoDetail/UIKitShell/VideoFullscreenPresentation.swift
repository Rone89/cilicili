import AVFoundation
import Foundation
import UIKit

nonisolated struct VideoFullscreenInteractiveDragMetrics: Equatable {
    let progress: CGFloat
    let scale: CGFloat
    let cornerRadius: CGFloat
    let backdropAlpha: CGFloat
    let offset: CGPoint
    let shouldCommit: Bool

    static func shouldCommit(translationY: CGFloat, velocityY: CGFloat) -> Bool {
        translationY > 92 || velocityY > 620
    }
}

nonisolated enum VideoFullscreenTransitionGeometry {
    static func displayedVideoRect(
        aspectRatio: CGFloat,
        videoGravity: AVLayerVideoGravity,
        in bounds: CGRect
    ) -> CGRect {
        guard bounds.width > 0, bounds.height > 0 else { return .zero }
        if videoGravity == .resize || videoGravity == .resizeAspectFill {
            return bounds
        }
        let safeAspect = (aspectRatio.isFinite && aspectRatio > 0.1) ? aspectRatio : (16.0 / 9.0)
        return AVMakeRect(aspectRatio: CGSize(width: safeAspect, height: 1.0), insideRect: bounds)
    }

    /// Resting visual center of the video inside `inlineBounds`. Portrait feed lifts landscape videos to 41% height
    /// (`PortraitFeedChromePolicy.videoLift`), so landscape fullscreen entry/exit must start and end at that exact
    /// lifted center to prevent a vertical jump when `videoLift` is reset/reapplied.
    static func portraitInlineVideoCenter(
        in inlineBounds: CGRect,
        aspectRatio: CGFloat,
        appliesPortraitFeedLift: Bool
    ) -> CGPoint {
        let lift = appliesPortraitFeedLift
            ? PortraitFeedChromePolicy.videoLift(containerSize: inlineBounds.size, aspectRatio: aspectRatio)
            : 0
        return CGPoint(x: inlineBounds.midX, y: inlineBounds.midY - lift)
    }

    static func scaleFactor(
        inlineBounds: CGRect,
        fullscreenBounds: CGRect,
        videoAspectRatio: CGFloat,
        videoGravity: AVLayerVideoGravity
    ) -> CGFloat {
        guard inlineBounds.width > 1, inlineBounds.height > 1,
              fullscreenBounds.width > 1, fullscreenBounds.height > 1
        else { return 1 }

        let rawScale: CGFloat
        if videoGravity == .resizeAspectFill {
            rawScale = max(
                inlineBounds.width / fullscreenBounds.width,
                inlineBounds.height / fullscreenBounds.height
            )
        } else {
            let inlineVideo = displayedVideoRect(
                aspectRatio: videoAspectRatio,
                videoGravity: videoGravity,
                in: inlineBounds
            )
            let fullscreenVideo = displayedVideoRect(
                aspectRatio: videoAspectRatio,
                videoGravity: videoGravity,
                in: fullscreenBounds
            )
            if fullscreenVideo.width > 1 {
                rawScale = inlineVideo.width / fullscreenVideo.width
            } else {
                rawScale = inlineBounds.width / fullscreenBounds.width
            }
        }
        return min(max(rawScale, 0.15), 2.0)
    }

    static func interactiveDragState(
        translation: CGSize,
        velocity: CGPoint,
        containerSize: CGSize,
        isLandscape: Bool
    ) -> VideoFullscreenInteractiveDragMetrics {
        let distanceDenominator = max(min(containerSize.height * 0.48, 240), 140)
        let progress = min(max(translation.height / distanceDenominator, 0), 1)
        let scale = 1.0 - 0.30 * progress
        let cornerRadius = 22.0 * progress
        let backdropAlpha = isLandscape ? (1.0 - 0.48 * progress) : (1.0 - 0.92 * progress)
        let offset = CGPoint(x: translation.width * 0.35, y: max(translation.height, -24) * 0.80)
        return VideoFullscreenInteractiveDragMetrics(
            progress: progress,
            scale: scale,
            cornerRadius: cornerRadius,
            backdropAlpha: backdropAlpha,
            offset: offset,
            shouldCommit: VideoFullscreenInteractiveDragMetrics.shouldCommit(
                translationY: translation.height,
                velocityY: velocity.y
            )
        )
    }

    static func shouldBeginInteractiveDismiss(
        startLocation: CGPoint,
        velocity: CGPoint,
        bounds: CGRect,
        safeAreaInsets: UIEdgeInsets = .zero,
        threeZoneEnabled: Bool
    ) -> Bool {
        guard bounds.width > 1, bounds.height > 1 else { return false }
        guard velocity.y > 0, abs(velocity.y) > abs(velocity.x) * 1.25 else { return false }
        guard PlayerSurfaceVerticalAdjustmentPolicy.allowsVerticalGestureStart(
            at: startLocation,
            in: bounds,
            safeAreaInsets: safeAreaInsets,
            isFullscreenActive: true
        ) else {
            return false
        }
        let third = bounds.width / 3
        let inCenterThird = startLocation.x >= third && startLocation.x <= third * 2
        if threeZoneEnabled {
            return inCenterThird
        }
        let topExclusion = PlayerSurfaceVerticalAdjustmentPolicy.systemEdgeVerticalExclusionInsets(
            containerHeight: bounds.height,
            safeAreaInsets: safeAreaInsets,
            isFullscreenActive: true
        ).top
        let upperDismissMaxY = min(topExclusion + 64, bounds.height * 0.42)
        return inCenterThird && startLocation.y <= upperDismissMaxY
    }
}

@MainActor final class VideoFullscreenOrientationLease {
    static let shared = VideoFullscreenOrientationLease()

    enum Phase: Equatable {
        case entering(target: UIInterfaceOrientation)
        case interactive(current: UIInterfaceOrientation)
        case restoring(target: UIInterfaceOrientation)
    }

    private struct LeaseState {
        let ownerID: ObjectIdentifier
        let sceneID: ObjectIdentifier
        weak var scene: UIWindowScene?
        let entryOrientation: UIInterfaceOrientation
        var phase: Phase
        var revision: UInt64
        var releasesWhenTargetIsReached = false
        var locksSupportedOrientations = false
        var didRetryWithLockedOrientations = false
    }

    private var leases: [ObjectIdentifier: LeaseState] = [:]
    private var nextRevision: UInt64 = 0
    private var pendingGeometryRequestRevision: [ObjectIdentifier: UInt64] = [:]
    private var releaseTimeoutTasks: [ObjectIdentifier: Task<Void, Never>] = [:]
    private var deviceOrientationObserver: NSObjectProtocol?
    private var lastObservedDeviceOrientation: UIDeviceOrientation?
    private(set) var isOrientationLocked = false
    private(set) var lockedOrientationMask: UIInterfaceOrientationMask?

    private init() {}

    func setOrientationLocked(_ locked: Bool, in scene: UIWindowScene? = nil) {
        let targetScenes: [UIWindowScene] = {
            if let scene { return [scene] }
            let leaseScenes = leases.values.compactMap(\.scene)
            if !leaseScenes.isEmpty { return leaseScenes }
            if let keyScene = UIApplication.shared.playbackDetailForegroundKeyWindow?.windowScene {
                return [keyScene]
            }
            return UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        }()
        let primaryScene = scene ?? targetScenes.first
        if locked {
            let resolvedMask: UIInterfaceOrientationMask = {
                if let primaryScene,
                   let current = currentInterfaceOrientation(in: primaryScene),
                   let mask = Self.mask(for: current)
                {
                    return mask
                }
                if let lease = primaryScene.flatMap({ leases[ObjectIdentifier($0)] }) ?? leases.values.first {
                    switch lease.phase {
                    case .entering(let target), .interactive(let target), .restoring(let target):
                        if let mask = Self.mask(for: target) { return mask }
                    }
                }
                return .landscape
            }()
            let changed = !isOrientationLocked || lockedOrientationMask != resolvedMask
            isOrientationLocked = true
            lockedOrientationMask = resolvedMask
            guard changed else { return }
            for targetScene in targetScenes {
                invalidateSupportedOrientations(in: targetScene)
                targetScene.requestGeometryUpdate(.iOS(interfaceOrientations: resolvedMask)) { _ in }
            }
        } else {
            let changed = isOrientationLocked || lockedOrientationMask != nil
            isOrientationLocked = false
            lockedOrientationMask = nil
            guard changed else { return }
            for targetScene in targetScenes {
                invalidateSupportedOrientations(in: targetScene)
            }
        }
    }

    func supportedInterfaceOrientations(for scene: UIWindowScene?) -> UIInterfaceOrientationMask? {
        let lease: LeaseState?
        if let scene {
            lease = leases[ObjectIdentifier(scene)]
        } else {
            lease = leases.count == 1 ? leases.values.first : nil
        }
        if isOrientationLocked {
            if let lockedOrientationMask {
                return lockedOrientationMask
            }
            if let scene,
               let current = currentInterfaceOrientation(in: scene),
               let mask = Self.mask(for: current)
            {
                return mask
            }
            if let lease {
                switch lease.phase {
                case .entering(let target), .interactive(let target), .restoring(let target):
                    return Self.mask(for: target) ?? .landscape
                }
            }
            return .landscape
        }
        guard let lease else { return nil }
        switch lease.phase {
        case .interactive:
            return .allButUpsideDown
        case .entering(let target), .restoring(let target):
            return lease.locksSupportedOrientations ? (Self.mask(for: target) ?? .allButUpsideDown) : .allButUpsideDown
        }
    }

    @discardableResult
    func beginEntry(
        ownerID: ObjectIdentifier,
        target: UIInterfaceOrientation,
        entry: UIInterfaceOrientation,
        scene: UIWindowScene?,
        onRejected: (@MainActor () -> Void)? = nil
    ) -> Bool {
        guard let scene else { return false }
        let sceneID = ObjectIdentifier(scene)
        let beforeMask = AppOrientationLock.resolvedSupportedOrientations(for: scene)
        cancelReleaseTimeout(for: sceneID)
        nextRevision &+= 1
        let lease = LeaseState(
            ownerID: ownerID,
            sceneID: sceneID,
            scene: scene,
            entryOrientation: entry,
            phase: .entering(target: target),
            revision: nextRevision,
            locksSupportedOrientations: false,
            didRetryWithLockedOrientations: false
        )
        leases[sceneID] = lease
        refreshDeviceOrientationObservation()
        invalidateSupportedOrientationsIfMaskChanged(in: scene, previousMask: beforeMask)
        if currentInterfaceOrientation(in: scene) != target {
            requestGeometryUpdate(for: lease, onRejected: onRejected)
        }
        return true
    }

    func enterInteractiveImmediately(
        ownerID: ObjectIdentifier,
        current: UIInterfaceOrientation,
        entry: UIInterfaceOrientation,
        scene: UIWindowScene?
    ) {
        guard let scene else { return }
        let sceneID = ObjectIdentifier(scene)
        let beforeMask = AppOrientationLock.resolvedSupportedOrientations(for: scene)
        cancelReleaseTimeout(for: sceneID)
        nextRevision &+= 1
        leases[sceneID] = LeaseState(
            ownerID: ownerID,
            sceneID: sceneID,
            scene: scene,
            entryOrientation: entry,
            phase: .interactive(current: current),
            revision: nextRevision,
            locksSupportedOrientations: false,
            didRetryWithLockedOrientations: false
        )
        pendingGeometryRequestRevision.removeValue(forKey: sceneID)
        refreshDeviceOrientationObservation()
        invalidateSupportedOrientationsIfMaskChanged(in: scene, previousMask: beforeMask)
    }

    func beginInteractiveRotation(ownerID: ObjectIdentifier) {
        guard let sceneID = sceneID(for: ownerID), var lease = leases[sceneID], let scene = lease.scene else { return }
        let beforeMask = AppOrientationLock.resolvedSupportedOrientations(for: scene)
        let current = currentInterfaceOrientation(in: scene) ?? {
            switch lease.phase {
            case .entering(let target), .interactive(let target), .restoring(let target):
                return target
            }
        }()
        lease.phase = .interactive(current: current)
        lease.releasesWhenTargetIsReached = false
        lease.locksSupportedOrientations = false
        lease.didRetryWithLockedOrientations = false
        nextRevision &+= 1
        lease.revision = nextRevision
        leases[sceneID] = lease
        pendingGeometryRequestRevision.removeValue(forKey: sceneID)
        refreshDeviceOrientationObservation()
        invalidateSupportedOrientationsIfMaskChanged(in: scene, previousMask: beforeMask)
    }

    @discardableResult
    func beginRestoringExitOrientation(
        ownerID: ObjectIdentifier,
        fallbackEntry: UIInterfaceOrientation = .portrait,
        fallbackScene: UIWindowScene? = nil,
        forcesPortrait: Bool = false,
        locksSupportedOrientations: Bool = false,
        onRejected: (@MainActor () -> Void)? = nil
    ) -> UIInterfaceOrientation? {
        let resolvedScene: UIWindowScene
        let resolvedSceneID: ObjectIdentifier
        var lease: LeaseState
        if let existingSceneID = sceneID(for: ownerID),
           let existingLease = leases[existingSceneID],
           let existingScene = existingLease.scene
        {
            resolvedSceneID = existingSceneID
            resolvedScene = existingScene
            lease = existingLease
        } else if let fallbackScene {
            resolvedScene = fallbackScene
            resolvedSceneID = ObjectIdentifier(fallbackScene)
            cancelReleaseTimeout(for: resolvedSceneID)
            lease = LeaseState(
                ownerID: ownerID,
                sceneID: resolvedSceneID,
                scene: fallbackScene,
                entryOrientation: forcesPortrait ? .portrait : fallbackEntry,
                phase: .restoring(target: forcesPortrait ? .portrait : fallbackEntry),
                revision: nextRevision
            )
        } else {
            return nil
        }

        let beforeMask = AppOrientationLock.resolvedSupportedOrientations(for: resolvedScene)
        let current = currentInterfaceOrientation(in: resolvedScene)
        let effectiveEntry = forcesPortrait ? .portrait : lease.entryOrientation
        let target = Self.exitOrientation(entry: effectiveEntry, fullscreen: current)
        lease.phase = .restoring(target: target)
        lease.releasesWhenTargetIsReached = false
        lease.locksSupportedOrientations = locksSupportedOrientations
        lease.didRetryWithLockedOrientations = locksSupportedOrientations
        nextRevision &+= 1
        lease.revision = nextRevision
        leases[resolvedSceneID] = lease
        refreshDeviceOrientationObservation()
        invalidateSupportedOrientationsIfMaskChanged(in: resolvedScene, previousMask: beforeMask)
        if current != target {
            requestGeometryUpdate(for: lease, onRejected: onRejected)
        }
        return target
    }

    func finishRestoringExitOrientation(ownerID: ObjectIdentifier) {
        guard let sceneID = sceneID(for: ownerID), var lease = leases[sceneID] else { return }
        guard case .restoring(let target) = lease.phase else {
            release(ownerID: ownerID)
            return
        }
        if let scene = lease.scene, currentInterfaceOrientation(in: scene) == target {
            release(ownerID: ownerID)
            return
        }
        lease.releasesWhenTargetIsReached = true
        leases[sceneID] = lease
        pendingGeometryRequestRevision.removeValue(forKey: sceneID)
        requestGeometryUpdate(for: lease, onRejected: nil)
        scheduleReleaseTimeout(for: sceneID, ownerID: ownerID)
    }

    func enforceActiveOrientationIfNeeded(in scene: UIWindowScene) {
        if isOrientationLocked, let lockedMask = lockedOrientationMask {
            if let current = currentInterfaceOrientation(in: scene),
               let currentMask = Self.mask(for: current),
               lockedMask.intersection(currentMask).isEmpty
            {
                invalidateSupportedOrientations(in: scene)
                scene.requestGeometryUpdate(.iOS(interfaceOrientations: lockedMask)) { _ in }
            }
            return
        }
        let sceneID = ObjectIdentifier(scene)
        guard var lease = leases[sceneID] else { return }
        let current = currentInterfaceOrientation(in: scene)
        switch lease.phase {
        case .interactive:
            if let current, current != .unknown {
                lease.phase = .interactive(current: current)
                leases[sceneID] = lease
            }
            pendingGeometryRequestRevision.removeValue(forKey: sceneID)
        case .entering(let target), .restoring(let target):
            if current == target {
                pendingGeometryRequestRevision.removeValue(forKey: sceneID)
                if lease.releasesWhenTargetIsReached {
                    release(ownerID: lease.ownerID)
                }
                return
            }
            guard pendingGeometryRequestRevision[sceneID] != lease.revision else { return }
            requestGeometryUpdate(for: lease, onRejected: nil)
        }
    }

    func release(ownerID: ObjectIdentifier) {
        guard let sceneID = sceneID(for: ownerID), let removed = leases[sceneID] else { return }
        let beforeMask = removed.scene.map { AppOrientationLock.resolvedSupportedOrientations(for: $0) }
        leases.removeValue(forKey: sceneID)
        cancelReleaseTimeout(for: sceneID)
        pendingGeometryRequestRevision.removeValue(forKey: sceneID)
        refreshDeviceOrientationObservation()
        if let scene = removed.scene, let beforeMask {
            invalidateSupportedOrientationsIfMaskChanged(in: scene, previousMask: beforeMask)
        }
    }

    func phase(for scene: UIWindowScene) -> Phase? {
        leases[ObjectIdentifier(scene)]?.phase
    }

    private func sceneID(for ownerID: ObjectIdentifier) -> ObjectIdentifier? {
        leases.first(where: { $0.value.ownerID == ownerID })?.key
    }

    private func currentInterfaceOrientation(in scene: UIWindowScene) -> UIInterfaceOrientation? {
        scene.effectiveGeometry.interfaceOrientation
    }

    private func invalidateSupportedOrientationsIfMaskChanged(
        in scene: UIWindowScene,
        previousMask: UIInterfaceOrientationMask
    ) {
        let nextMask = AppOrientationLock.resolvedSupportedOrientations(for: scene)
        guard previousMask != nextMask else { return }
        invalidateSupportedOrientations(in: scene)
    }

    private func invalidateSupportedOrientations(in scene: UIWindowScene) {
        for window in scene.windows {
            if let root = window.rootViewController {
                invalidateSupportedOrientationsRecursively(from: root)
            }
        }
    }

    private func invalidateSupportedOrientationsRecursively(from controller: UIViewController) {
        controller.setNeedsUpdateOfSupportedInterfaceOrientations()
        for child in controller.children {
            invalidateSupportedOrientationsRecursively(from: child)
        }
        if let presented = controller.presentedViewController {
            invalidateSupportedOrientationsRecursively(from: presented)
        }
    }

    private func requestGeometryUpdate(
        for lease: LeaseState,
        onRejected: (@MainActor () -> Void)?
    ) {
        guard let scene = lease.scene else { return }
        let target: UIInterfaceOrientation
        switch lease.phase {
        case .entering(let t), .interactive(let t), .restoring(let t):
            target = t
        }
        guard let mask = Self.mask(for: target) else { return }
        guard pendingGeometryRequestRevision[lease.sceneID] != lease.revision else { return }
        pendingGeometryRequestRevision[lease.sceneID] = lease.revision
        let revision = lease.revision
        let sceneID = lease.sceneID
        let ownerID = lease.ownerID
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.leases[sceneID]?.revision == revision else { return }
                self.pendingGeometryRequestRevision.removeValue(forKey: sceneID)
                if var activeLease = self.leases[sceneID],
                   !activeLease.didRetryWithLockedOrientations,
                   let activeScene = activeLease.scene,
                   self.currentInterfaceOrientation(in: activeScene) != target
                {
                    switch activeLease.phase {
                    case .entering, .restoring:
                        let beforeMask = AppOrientationLock.resolvedSupportedOrientations(for: activeScene)
                        activeLease.locksSupportedOrientations = true
                        activeLease.didRetryWithLockedOrientations = true
                        self.nextRevision &+= 1
                        activeLease.revision = self.nextRevision
                        self.leases[sceneID] = activeLease
                        self.invalidateSupportedOrientationsIfMaskChanged(in: activeScene, previousMask: beforeMask)
                        self.requestGeometryUpdate(for: activeLease, onRejected: onRejected)
                        return
                    case .interactive:
                        break
                    }
                }
                if self.leases[sceneID]?.releasesWhenTargetIsReached == true {
                    self.release(ownerID: ownerID)
                }
                onRejected?()
            }
        }
    }

    private func refreshDeviceOrientationObservation() {
        let needsObservation = leases.values.contains {
            if case .interactive = $0.phase { return true }
            return false
        }
        if needsObservation, deviceOrientationObserver == nil {
            UIDevice.current.beginGeneratingDeviceOrientationNotifications()
            lastObservedDeviceOrientation = UIDevice.current.orientation
            deviceOrientationObserver = NotificationCenter.default.addObserver(
                forName: UIDevice.orientationDidChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleDeviceOrientationChange()
                }
            }
        } else if !needsObservation, let observer = deviceOrientationObserver {
            NotificationCenter.default.removeObserver(observer)
            deviceOrientationObserver = nil
            lastObservedDeviceOrientation = nil
            UIDevice.current.endGeneratingDeviceOrientationNotifications()
        }
    }

    private func handleDeviceOrientationChange() {
        guard PlayerFullscreenScreenLockPolicy.allowsAutoOrientationExit(isLocked: isOrientationLocked) else { return }
        let deviceOrientation = UIDevice.current.orientation
        guard deviceOrientation != lastObservedDeviceOrientation else { return }
        lastObservedDeviceOrientation = deviceOrientation
        guard let target = Self.interfaceOrientation(for: deviceOrientation), target.isLandscape else { return }

        for (sceneID, var lease) in leases {
            guard case .interactive = lease.phase, let scene = lease.scene else { continue }
            guard currentInterfaceOrientation(in: scene) != target else { continue }
            nextRevision &+= 1
            lease.phase = .interactive(current: target)
            lease.revision = nextRevision
            leases[sceneID] = lease
            invalidateSupportedOrientations(in: scene)
            requestGeometryUpdate(for: lease, onRejected: nil)
        }
    }

    private func scheduleReleaseTimeout(for sceneID: ObjectIdentifier, ownerID: ObjectIdentifier) {
        cancelReleaseTimeout(for: sceneID)
        releaseTimeoutTasks[sceneID] = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled, let self else { return }
            self.release(ownerID: ownerID)
        }
    }

    private func cancelReleaseTimeout(for sceneID: ObjectIdentifier) {
        releaseTimeoutTasks.removeValue(forKey: sceneID)?.cancel()
    }

    nonisolated static func mask(for orientation: UIInterfaceOrientation) -> UIInterfaceOrientationMask? {
        switch orientation {
        case .portrait: return .portrait
        case .portraitUpsideDown: return .portraitUpsideDown
        case .landscapeLeft: return .landscapeLeft
        case .landscapeRight: return .landscapeRight
        case .unknown: return nil
        @unknown default: return nil
        }
    }

    nonisolated static func exitOrientation(
        entry: UIInterfaceOrientation,
        fullscreen: UIInterfaceOrientation?
    ) -> UIInterfaceOrientation {
        if entry.isPortrait { return .portrait }
        if entry.isLandscape,
           let fullscreen,
           fullscreen != .unknown,
           fullscreen != .portraitUpsideDown
        {
            return fullscreen
        }
        return entry.isLandscape ? entry : .portrait
    }

    nonisolated static func interfaceOrientation(for deviceOrientation: UIDeviceOrientation) -> UIInterfaceOrientation? {
        switch deviceOrientation {
        case .portrait: return .portrait
        case .landscapeLeft: return .landscapeRight
        case .landscapeRight: return .landscapeLeft
        case .portraitUpsideDown, .faceUp, .faceDown, .unknown: return nil
        @unknown default: return nil
        }
    }
}

@MainActor final class VideoFullscreenStageController: NSObject, UIGestureRecognizerDelegate {
    private enum StageMode: Equatable {
        case inactive
        case enteringLandscape
        case activeLandscape
        case exitingLandscape
        case enteringInPlace(isPortraitVideo: Bool)
        case activeInPlace(isPortraitVideo: Bool)
        case exitingInPlace
    }

    private weak var bridgeController: UIViewController?
    private weak var surfaceHost: VideoDetailShellSurfaceHost?
    private let rotationCoordinator: PlaybackRotationCoordinator
    private let libraryStore: LibraryStore
    private let onImmersiveChanged: (Bool) -> Void
    private let onStageActiveChanged: (Bool) -> Void
    private let expectedPortraitInlineFrameProvider: (CGSize, UIView) -> CGRect

    private var mode: StageMode = .inactive {
        didSet {
            let wasActive = oldValue != .inactive
            let nowActive = mode != .inactive
            if wasActive != nowActive {
                onStageActiveChanged(nowActive)
            }
        }
    }

    private let stageRootView = UIView()
    private let backdropView = UIView()
    private let stageClipView = UIView()
    private let stageView = UIView()
    private lazy var dismissPanGesture: UIPanGestureRecognizer = {
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handleDismissPan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        return pan
    }()

    private weak var mountedHostView: UIView?
    private var savedInlineFrameInHostView: CGRect = .zero
    private var savedInlineSize: CGSize = .zero
    private var entryOrientation: UIInterfaceOrientation = .portrait
    private var entryWatchdogTask: Task<Void, Never>?
    private var exitWatchdogTask: Task<Void, Never>?
    private var activePropertyAnimator: UIViewPropertyAnimator?
    private var isInteractiveDragging = false
    private var interactiveStartLocation: CGPoint = .zero
    private var interactiveDragIsLandscape = false

    private var leaseOwnerID: ObjectIdentifier { ObjectIdentifier(self) }

    /// True while the page should return to its portrait fullscreen presentation after the stage exits
    /// (the home portrait player, Issue #78). Defaults to the regular return to the inline player.
    var keepsPortraitFullscreenAfterExit: () -> Bool = { false }

    private var requiresPortraitExit: Bool {
        !AdaptiveLayoutPolicy.allowsUnrestrictedRootOrientation(
            for: mountedHostView?.window ?? bridgeController?.view.window
        )
    }

    nonisolated static func resolvedEntryOrientation(
        sceneOrientation: UIInterfaceOrientation,
        allowsUnrestrictedRootOrientation: Bool
    ) -> UIInterfaceOrientation {
        guard allowsUnrestrictedRootOrientation else { return .portrait }
        return sceneOrientation == .unknown ? .portrait : sceneOrientation
    }

    nonisolated static func shouldAnimateDirectExitToInline(
        currentOrientation: UIInterfaceOrientation?,
        targetOrientation: UIInterfaceOrientation?,
        requiresPortraitExit: Bool
    ) -> Bool {
        guard let currentOrientation, let targetOrientation else { return false }
        if requiresPortraitExit && !targetOrientation.isPortrait { return false }
        if requiresPortraitExit && currentOrientation.isLandscape { return false }
        return currentOrientation == targetOrientation
    }

    var isActive: Bool { mode != .inactive }

    var isTransitioning: Bool {
        switch mode {
        case .enteringLandscape, .exitingLandscape, .enteringInPlace, .exitingInPlace:
            return true
        case .inactive, .activeLandscape, .activeInPlace:
            return false
        }
    }

    init(
        bridgeController: UIViewController,
        rotationCoordinator: PlaybackRotationCoordinator,
        libraryStore: LibraryStore,
        onImmersiveChanged: @escaping (Bool) -> Void,
        onStageActiveChanged: @escaping (Bool) -> Void,
        expectedPortraitInlineFrameProvider: @escaping (CGSize, UIView) -> CGRect
    ) {
        self.bridgeController = bridgeController
        self.rotationCoordinator = rotationCoordinator
        self.libraryStore = libraryStore
        self.onImmersiveChanged = onImmersiveChanged
        self.onStageActiveChanged = onStageActiveChanged
        self.expectedPortraitInlineFrameProvider = expectedPortraitInlineFrameProvider
        super.init()
        configureViews()
    }

    private func configureViews() {
        stageRootView.backgroundColor = .clear
        stageRootView.clipsToBounds = false
        stageRootView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        backdropView.backgroundColor = .black
        backdropView.alpha = 0
        backdropView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        stageClipView.backgroundColor = .black
        stageClipView.clipsToBounds = true
        stageClipView.layer.cornerCurve = .continuous
        stageView.backgroundColor = .black

        stageRootView.addSubview(backdropView)
        stageRootView.addSubview(stageClipView)
        stageClipView.addSubview(stageView)
        stageRootView.addGestureRecognizer(dismissPanGesture)
    }

    func enterLandscapeFullscreen(surfaceHost: VideoDetailShellSurfaceHost, target: UIInterfaceOrientation) {
        guard mode == .inactive,
              let hostView = resolvedHostView(),
              let windowScene = hostView.window?.windowScene
        else { return }
        guard mountStageAndLoanContent(surfaceHost: surfaceHost, in: hostView) else { return }

        let currentOrientation = windowScene.effectiveGeometry.interfaceOrientation
        entryOrientation = Self.resolvedEntryOrientation(
            sceneOrientation: currentOrientation,
            allowsUnrestrictedRootOrientation: AdaptiveLayoutPolicy.allowsUnrestrictedRootOrientation(for: hostView.window)
        )

        surfaceHost.requestPlaybackControlsHideForRotation()
        surfaceHost.setTransitionChromeHidden(true, animated: true, duration: 0.10)
        mode = .enteringLandscape

        if currentOrientation == target {
            rotationCoordinator.reconcileStableState(isLandscape: true, isPortraitFullscreen: false)
            VideoFullscreenOrientationLease.shared.enterInteractiveImmediately(
                ownerID: leaseOwnerID,
                current: target,
                entry: entryOrientation,
                scene: windowScene
            )
            animateDirectIntoLandscape(in: hostView, surfaceHost: surfaceHost)
            return
        }

        rotationCoordinator.allowLandscape(in: windowScene)
        let requested = VideoFullscreenOrientationLease.shared.beginEntry(
            ownerID: leaseOwnerID,
            target: target,
            entry: entryOrientation,
            scene: windowScene
        ) { [weak self] in
            self?.rollbackFailedEntry()
        }
        guard requested else {
            rollbackFailedEntry()
            return
        }
        scheduleEntryWatchdog()
    }

    func handlePhysicalRotationToLandscape(
        surfaceHost: VideoDetailShellSurfaceHost,
        to size: CGSize,
        with coordinator: UIViewControllerTransitionCoordinator
    ) {
        guard mode == .inactive,
              let hostView = resolvedHostView()
        else { return }
        guard mountStageAndLoanContent(surfaceHost: surfaceHost, in: hostView) else { return }

        let sceneOrientation = hostView.window?.windowScene?.effectiveGeometry.interfaceOrientation ?? .portrait
        entryOrientation = Self.resolvedEntryOrientation(
            sceneOrientation: sceneOrientation,
            allowsUnrestrictedRootOrientation: AdaptiveLayoutPolicy.allowsUnrestrictedRootOrientation(for: hostView.window)
        )
        mode = .enteringLandscape
        surfaceHost.requestPlaybackControlsHideForRotation()
        surfaceHost.setTransitionChromeHidden(true, animated: true, duration: 0.08)
        animateRotationTransition(to: size, isEntering: true, with: coordinator) { [weak self] in
            guard let self, self.mode == .activeLandscape else { return }
            let liveOrientation = self.mountedHostView?.window?.windowScene?.effectiveGeometry.interfaceOrientation
            let current: UIInterfaceOrientation =
                (liveOrientation?.isLandscape == true) ? liveOrientation! : .landscapeRight
            VideoFullscreenOrientationLease.shared.enterInteractiveImmediately(
                ownerID: self.leaseOwnerID,
                current: current,
                entry: self.entryOrientation,
                scene: self.mountedHostView?.window?.windowScene
            )
        }
    }

    func enterInPlaceZoomFullscreen(surfaceHost: VideoDetailShellSurfaceHost, isPortraitVideo: Bool) {
        guard mode == .inactive,
              let hostView = resolvedHostView()
        else { return }
        guard mountStageAndLoanContent(surfaceHost: surfaceHost, in: hostView) else { return }

        mode = .enteringInPlace(isPortraitVideo: isPortraitVideo)
        surfaceHost.requestPlaybackControlsHideForRotation()
        surfaceHost.setTransitionChromeHidden(true, animated: true, duration: 0.10)
        onImmersiveChanged(true)
        if isPortraitVideo {
            rotationCoordinator.setPortraitFullscreen(true)
        } else {
            rotationCoordinator.setInPlaceFullscreen(true)
        }

        let targetBounds = hostView.bounds
        let targetCenter = CGPoint(x: targetBounds.midX, y: targetBounds.midY)
        let scale = VideoFullscreenTransitionGeometry.scaleFactor(
            inlineBounds: CGRect(origin: .zero, size: savedInlineSize),
            fullscreenBounds: targetBounds,
            videoAspectRatio: surfaceHost.currentVideoAspectRatio,
            videoGravity: surfaceHost.currentVideoGravity
        )

        UIView.performWithoutAnimation {
            stageRootView.frame = targetBounds
            backdropView.frame = targetBounds
            stageClipView.frame = savedInlineFrameInHostView
            stageView.bounds = CGRect(origin: .zero, size: targetBounds.size)
            stageView.center = CGPoint(x: stageClipView.bounds.midX, y: stageClipView.bounds.midY)
            stageView.transform = CGAffineTransform(scaleX: scale, y: scale)
            layoutLoanedContent(in: stageView.bounds)
            stageView.layoutIfNeeded()
        }

        activePropertyAnimator?.stopAnimation(true)
        let animator = UIViewPropertyAnimator(
            duration: UIAccessibility.isReduceMotionEnabled ? 0.01 : 0.36, dampingRatio: 0.90
        ) { [weak self] in
            guard let self else { return }
            self.backdropView.alpha = 1
            self.stageClipView.frame = targetBounds
            self.stageView.center = targetCenter
            self.stageView.transform = .identity
        }
        animator.addCompletion { [weak self, weak animator] position in
            guard let self,
                  position == .end,
                  self.activePropertyAnimator === animator,
                  case .enteringInPlace(let portrait) = self.mode
            else { return }
            self.activePropertyAnimator = nil
            self.mode = .activeInPlace(isPortraitVideo: portrait)
            self.surfaceHost?.setTransitionChromeHidden(false, animated: true, duration: 0.18)
        }
        activePropertyAnimator = animator
        animator.startAnimation()
    }

    func exitFullscreen() {
        switch mode {
        case .activeLandscape, .enteringLandscape:
            isInteractiveDragging = false
            entryWatchdogTask?.cancel()
            entryWatchdogTask = nil
            mode = .exitingLandscape
            surfaceHost?.requestPlaybackControlsHideForRotation()
            surfaceHost?.setTransitionChromeHidden(true, animated: true, duration: 0.10)
            let scene = mountedHostView?.window?.windowScene
            VideoFullscreenOrientationLease.shared.setOrientationLocked(false, in: scene)
            let forcesPortrait = requiresPortraitExit
            let target = VideoFullscreenOrientationLease.shared.beginRestoringExitOrientation(
                ownerID: leaseOwnerID,
                fallbackEntry: forcesPortrait ? .portrait : entryOrientation,
                fallbackScene: scene,
                forcesPortrait: forcesPortrait
            ) { [weak self] in
                self?.handleExitOrientationRejected()
            }
            let currentOrientation = scene?.effectiveGeometry.interfaceOrientation
            if Self.shouldAnimateDirectExitToInline(
                currentOrientation: currentOrientation,
                targetOrientation: target,
                requiresPortraitExit: forcesPortrait
            ) {
                animateDirectExitToInline()
            } else if target == nil {
                handleExitOrientationRejected()
            } else {
                scheduleExitWatchdog(didEscalateLock: false)
            }
        case .activeInPlace(let isPortraitVideo):
            isInteractiveDragging = false
            mode = .exitingInPlace
            animateInPlaceExitToInline(wasPortraitVideo: isPortraitVideo)
        case .enteringInPlace(let isPortraitVideo):
            isInteractiveDragging = false
            activePropertyAnimator?.stopAnimation(true)
            activePropertyAnimator = nil
            mode = .exitingInPlace
            animateInPlaceExitToInline(wasPortraitVideo: isPortraitVideo)
        case .exitingLandscape, .exitingInPlace, .inactive:
            break
        }
    }

    func handleSurfaceHostDismantled(_ host: VideoDetailShellSurfaceHost) {
        guard surfaceHost === host, mode != .inactive else { return }
        forceAbortAndRestore()
    }

    func handleViewWillTransition(
        to size: CGSize,
        with coordinator: UIViewControllerTransitionCoordinator
    ) {
        isInteractiveDragging = false
        entryWatchdogTask?.cancel()
        entryWatchdogTask = nil
        exitWatchdogTask?.cancel()
        exitWatchdogTask = nil
        activePropertyAnimator?.stopAnimation(true)
        activePropertyAnimator = nil

        switch mode {
        case .enteringLandscape:
            guard size.width > size.height else {
                scheduleEntryWatchdog()
                return
            }
            animateRotationTransition(to: size, isEntering: true, with: coordinator) { [weak self] in
                guard let self else { return }
                VideoFullscreenOrientationLease.shared.beginInteractiveRotation(ownerID: self.leaseOwnerID)
            }
        case .exitingLandscape:
            if size.width > size.height {
                coordinator.animate(alongsideTransition: { [weak self] _ in
                    guard let self else { return }
                    let targetBounds = CGRect(origin: .zero, size: size)
                    self.stageRootView.frame = targetBounds
                    self.backdropView.frame = targetBounds
                    self.stageClipView.transform = .identity
                    self.stageClipView.frame = targetBounds
                    self.stageView.transform = .identity
                    self.stageView.frame = targetBounds
                    self.layoutLoanedContent(in: targetBounds)
                    self.stageView.layoutIfNeeded()
                }, completion: { [weak self] _ in
                    guard let self, self.mode == .exitingLandscape else { return }
                    let forcesPortrait = self.requiresPortraitExit
                    _ = VideoFullscreenOrientationLease.shared.beginRestoringExitOrientation(
                        ownerID: self.leaseOwnerID,
                        fallbackEntry: forcesPortrait ? .portrait : self.entryOrientation,
                        fallbackScene: self.mountedHostView?.window?.windowScene,
                        forcesPortrait: forcesPortrait
                    ) { [weak self] in
                        self?.handleExitOrientationRejected()
                    }
                    self.scheduleExitWatchdog(didEscalateLock: false)
                })
            } else {
                animateRotationTransition(to: size, isEntering: false, with: coordinator)
            }
        case .activeLandscape:
            surfaceHost?.requestPlaybackControlsHideForRotation()
            if size.width > size.height {
                coordinator.animate(alongsideTransition: { [weak self] _ in
                    guard let self else { return }
                    let targetBounds = CGRect(origin: .zero, size: size)
                    self.stageRootView.frame = targetBounds
                    self.backdropView.frame = targetBounds
                    self.stageClipView.transform = .identity
                    self.stageClipView.frame = targetBounds
                    self.stageView.transform = .identity
                    self.stageView.frame = targetBounds
                    self.layoutLoanedContent(in: targetBounds)
                    self.stageView.layoutIfNeeded()
                })
            } else if !PlayerFullscreenScreenLockPolicy.allowsAutoOrientationExit(
                isLocked: surfaceHost?.isScreenLocked == true
            ) {
                if let scene = mountedHostView?.window?.windowScene {
                    VideoFullscreenOrientationLease.shared.enforceActiveOrientationIfNeeded(in: scene)
                }
            } else {
                mode = .exitingLandscape
                surfaceHost?.setTransitionChromeHidden(true, animated: true, duration: 0.10)
                animateRotationTransition(to: size, isEntering: false, with: coordinator)
            }
        case .activeInPlace, .enteringInPlace, .exitingInPlace, .inactive:
            break
        }
    }

    func forceAbortAndRestore() {
        entryWatchdogTask?.cancel()
        entryWatchdogTask = nil
        exitWatchdogTask?.cancel()
        exitWatchdogTask = nil
        activePropertyAnimator?.stopAnimation(true)
        activePropertyAnimator = nil
        isInteractiveDragging = false
        VideoFullscreenOrientationLease.shared.setOrientationLocked(false, in: mountedHostView?.window?.windowScene)
        VideoFullscreenOrientationLease.shared.release(ownerID: leaseOwnerID)

        if let surfaceHost {
            surfaceHost.reclaimContentContainerFromFullscreenStage()
            surfaceHost.setTransitionChromeHidden(false, animated: false)
        }
        stageClipView.transform = .identity
        stageClipView.layer.cornerRadius = 0
        stageView.transform = .identity
        stageRootView.removeFromSuperview()
        mountedHostView = nil
        surfaceHost = nil
        mode = .inactive
        onImmersiveChanged(false)
        if !keepsPortraitFullscreenAfterExit() { rotationCoordinator.setPortraitFullscreen(false) }
        rotationCoordinator.setInPlaceFullscreen(false)
    }

    private func resolvedHostView() -> UIView? {
        bridgeController?.navigationController?.view ?? bridgeController?.view
    }

    private func mountStageAndLoanContent(surfaceHost: VideoDetailShellSurfaceHost, in hostView: UIView) -> Bool {
        // The loaned container holds child view controllers (the controls overlay's UIHostingController and, when
        // installed, the native AVPlayerViewController) that stay parented to the detail controller while the stage
        // sits in the navigation controller's view. UIKit validates that containment whenever a subtree enters a
        // window and raises UIViewControllerHierarchyInconsistency on a mismatch, so mounting may only move the
        // container between superviews of the same window.
        guard let hostWindow = hostView.window,
              surfaceHost.window === hostWindow,
              let loaned = loanContentContainer(from: surfaceHost, inside: hostWindow)
        else { return false }
        self.surfaceHost = surfaceHost
        self.mountedHostView = hostView
        savedInlineFrameInHostView = surfaceHost.convert(surfaceHost.bounds, to: hostView)
        savedInlineSize = surfaceHost.bounds.size

        let keepsPortraitFeedBackdrop = keepsPortraitFullscreenAfterExit()
        let initialCenter = VideoFullscreenTransitionGeometry.portraitInlineVideoCenter(
            in: CGRect(origin: .zero, size: savedInlineFrameInHostView.size),
            aspectRatio: surfaceHost.currentVideoAspectRatio,
            appliesPortraitFeedLift: keepsPortraitFeedBackdrop
        )

        UIView.performWithoutAnimation {
            // Content stranded by an earlier session must not ride into the window along with the stage.
            for leftover in stageView.subviews where leftover !== loaned {
                leftover.removeFromSuperview()
            }
            stageRootView.frame = hostView.bounds
            backdropView.frame = stageRootView.bounds
            backdropView.alpha = keepsPortraitFeedBackdrop ? 1 : 0
            stageClipView.transform = .identity
            stageClipView.layer.cornerRadius = 0
            stageClipView.frame = savedInlineFrameInHostView
            stageView.transform = .identity
            stageView.bounds = stageClipView.bounds
            stageView.center = initialCenter
            if stageRootView.superview !== hostView {
                hostView.addSubview(stageRootView)
            }
            if loaned.superview !== stageView {
                stageView.addSubview(loaned)
            }
            loaned.frame = stageView.bounds
            loaned.layoutIfNeeded()
        }
        return true
    }

    /// Loans the surface host's content container. When an earlier stage session left the container outside
    /// `window`, it is first returned to its inline home so that it re-enters the window under its own parent
    /// controller instead of under the stage.
    private func loanContentContainer(
        from surfaceHost: VideoDetailShellSurfaceHost,
        inside window: UIWindow
    ) -> UIView? {
        guard let loaned = surfaceHost.loanContentContainerForFullscreenStage() else { return nil }
        guard loaned.window !== window else { return loaned }
        surfaceHost.reclaimContentContainerFromFullscreenStage()
        guard let reloaned = surfaceHost.loanContentContainerForFullscreenStage(), reloaned.window === window else {
            surfaceHost.reclaimContentContainerFromFullscreenStage()
            return nil
        }
        return reloaned
    }

    private func layoutLoanedContent(in bounds: CGRect) {
        for subview in stageView.subviews {
            subview.transform = .identity
            subview.frame = bounds
            subview.layoutIfNeeded()
        }
    }

    // The transition size belongs to the detail controller, but the stage lives in
    // the navigation view. Its bounds can settle after the rotation completion.
    func reconcileLandscapeLayoutIfNeeded() {
        guard mode == .activeLandscape, !isInteractiveDragging, activePropertyAnimator == nil,
            stageClipView.transform.isIdentity, let host = mountedHostView,
            host.bounds.width > host.bounds.height, host.bounds.height > 1 else { return }
        let canvas = CGRect(origin: .zero, size: host.bounds.size)
        guard stageRootView.frame != host.bounds || backdropView.frame != canvas ||
            stageClipView.frame != canvas || !stageView.transform.isIdentity || stageView.frame != canvas ||
            stageView.subviews.contains(where: { !$0.transform.isIdentity || $0.frame != canvas })
        else { return }
        settleLandscapeLayout(in: host.bounds)
    }

    private func settleLandscapeLayout(in hostBounds: CGRect) {
        UIView.performWithoutAnimation {
            stageRootView.frame = hostBounds
            let canvas = stageRootView.bounds
            backdropView.frame = canvas
            backdropView.alpha = 1
            stageClipView.transform = .identity
            stageClipView.layer.cornerRadius = 0
            stageClipView.frame = canvas
            stageView.transform = .identity
            stageView.frame = stageClipView.bounds
            layoutLoanedContent(in: stageView.bounds)
            stageView.layoutIfNeeded()
            surfaceHost?.refreshLayoutImmediately()
        }
    }

    private func animateDirectIntoLandscape(in hostView: UIView, surfaceHost: VideoDetailShellSurfaceHost) {
        onImmersiveChanged(true)
        let targetBounds = hostView.bounds
        let targetCenter = CGPoint(x: targetBounds.midX, y: targetBounds.midY)
        let scale = VideoFullscreenTransitionGeometry.scaleFactor(
            inlineBounds: CGRect(origin: .zero, size: savedInlineSize),
            fullscreenBounds: targetBounds,
            videoAspectRatio: surfaceHost.currentVideoAspectRatio,
            videoGravity: surfaceHost.currentVideoGravity
        )

        let initialCenter = VideoFullscreenTransitionGeometry.portraitInlineVideoCenter(
            in: stageClipView.bounds,
            aspectRatio: surfaceHost.currentVideoAspectRatio,
            appliesPortraitFeedLift: keepsPortraitFullscreenAfterExit()
        )
        UIView.performWithoutAnimation {
            stageView.bounds = CGRect(origin: .zero, size: targetBounds.size)
            stageView.center = initialCenter
            stageView.transform = CGAffineTransform(scaleX: scale, y: scale)
            layoutLoanedContent(in: stageView.bounds)
            stageView.layoutIfNeeded()
        }

        let animator = UIViewPropertyAnimator(
            duration: UIAccessibility.isReduceMotionEnabled ? 0.01 : 0.34, dampingRatio: 0.90
        ) { [weak self] in
            guard let self else { return }
            self.backdropView.alpha = 1
            self.stageClipView.frame = targetBounds
            self.stageView.center = targetCenter
            self.stageView.transform = .identity
        }
        animator.addCompletion { [weak self, weak animator] position in
            guard let self,
                  position == .end,
                  self.activePropertyAnimator === animator,
                  self.mode == .enteringLandscape
            else { return }
            self.activePropertyAnimator = nil
            self.mode = .activeLandscape
            self.reconcileLandscapeLayoutIfNeeded()
            self.surfaceHost?.setTransitionChromeHidden(false, animated: true, duration: 0.18)
        }
        activePropertyAnimator = animator
        animator.startAnimation()
    }

    private func animateRotationTransition(
        to size: CGSize,
        isEntering: Bool,
        with coordinator: UIViewControllerTransitionCoordinator,
        onEntered: (@MainActor () -> Void)? = nil
    ) {
        guard let surfaceHost, let hostView = mountedHostView else {
            forceAbortAndRestore()
            return
        }
        let targetBounds = CGRect(origin: .zero, size: size)
        if isEntering {
            rotationCoordinator.beginSystemTransition(toLandscape: true)
            onImmersiveChanged(true)
            let scale = VideoFullscreenTransitionGeometry.scaleFactor(
                inlineBounds: CGRect(origin: .zero, size: savedInlineSize),
                fullscreenBounds: targetBounds,
                videoAspectRatio: surfaceHost.currentVideoAspectRatio,
                videoGravity: surfaceHost.currentVideoGravity
            )
            let initialCenter = VideoFullscreenTransitionGeometry.portraitInlineVideoCenter(
                in: stageClipView.bounds,
                aspectRatio: surfaceHost.currentVideoAspectRatio,
                appliesPortraitFeedLift: keepsPortraitFullscreenAfterExit()
            )
            UIView.performWithoutAnimation {
                stageView.bounds = targetBounds
                stageView.center = initialCenter
                stageView.transform = CGAffineTransform(scaleX: scale, y: scale)
                layoutLoanedContent(in: targetBounds)
                stageView.layoutIfNeeded()
            }
            // UIKit can decline to run the alongside block, or complete it after
            // the navigation view has already resized. Keep recovery armed for both entry paths.
            scheduleEntryWatchdog()
            let accepted = coordinator.animate(alongsideTransition: { [weak self] _ in
                guard let self, self.mode == .enteringLandscape else { return }
                self.stageRootView.frame = targetBounds
                self.backdropView.frame = targetBounds
                self.backdropView.alpha = 1
                self.stageClipView.frame = targetBounds
                self.stageView.center = CGPoint(x: targetBounds.midX, y: targetBounds.midY)
                self.stageView.transform = .identity
            }, completion: { [weak self] context in
                guard let self, self.mode == .enteringLandscape else { return }
                self.entryWatchdogTask?.cancel()
                self.entryWatchdogTask = nil
                let orientation = self.mountedHostView?.window?.windowScene?.effectiveGeometry.interfaceOrientation
                    ?? (context.isCancelled ? .portrait : .landscapeRight)
                _ = self.rotationCoordinator.finishSystemTransition(
                    toLandscape: !context.isCancelled,
                    currentOrientation: orientation
                )
                if context.isCancelled {
                    self.forceAbortAndRestore()
                    return
                }
                guard self.mode == .enteringLandscape else { return }
                let bounds = self.mountedHostView?.bounds ?? targetBounds
                self.settleLandscapeLayout(in: bounds.width > bounds.height && bounds.height > 1 ? bounds : targetBounds)
                self.mode = .activeLandscape
                onEntered?()
                self.surfaceHost?.setTransitionChromeHidden(false, animated: true, duration: 0.18)
            })
            if !accepted, mode == .enteringLandscape {
                settleLandscapeLayout(in: targetBounds)
            }
        } else {
            rotationCoordinator.beginSystemTransition(toLandscape: false)
            onImmersiveChanged(false)
            let targetInlineRect: CGRect
            if abs(savedInlineFrameInHostView.width - size.width) <= 2,
               savedInlineFrameInHostView.height > 1
            {
                targetInlineRect = savedInlineFrameInHostView
            } else {
                targetInlineRect = expectedPortraitInlineFrameProvider(size, hostView)
            }
            let scale = VideoFullscreenTransitionGeometry.scaleFactor(
                inlineBounds: CGRect(origin: .zero, size: targetInlineRect.size),
                fullscreenBounds: stageView.bounds,
                videoAspectRatio: surfaceHost.currentVideoAspectRatio,
                videoGravity: surfaceHost.currentVideoGravity
            )
            let keepsPortraitFeed = keepsPortraitFullscreenAfterExit()
            let targetInlineCenter = VideoFullscreenTransitionGeometry.portraitInlineVideoCenter(
                in: CGRect(origin: .zero, size: targetInlineRect.size),
                aspectRatio: surfaceHost.currentVideoAspectRatio,
                appliesPortraitFeedLift: keepsPortraitFeed
            )
            coordinator.animate(alongsideTransition: { [weak self] _ in
                guard let self else { return }
                self.stageRootView.frame = targetBounds
                self.backdropView.frame = targetBounds
                self.backdropView.alpha = keepsPortraitFeed ? 1 : 0
                self.stageClipView.transform = .identity
                self.stageClipView.layer.cornerRadius = 0
                self.stageClipView.frame = targetInlineRect
                self.stageView.center = targetInlineCenter
                self.stageView.transform = CGAffineTransform(scaleX: scale, y: scale)
            }, completion: { [weak self] context in
                guard let self else { return }
                let orientation = self.mountedHostView?.window?.windowScene?.effectiveGeometry.interfaceOrientation
                    ?? (context.isCancelled ? .landscapeRight : .portrait)
                _ = self.rotationCoordinator.finishSystemTransition(
                    toLandscape: context.isCancelled,
                    currentOrientation: orientation
                )
                if context.isCancelled {
                    self.mode = .activeLandscape
                    self.onImmersiveChanged(true)
                    self.surfaceHost?.setTransitionChromeHidden(false, animated: true, duration: 0.16)
                    return
                }
                guard self.mode == .exitingLandscape else { return }
                VideoFullscreenOrientationLease.shared.finishRestoringExitOrientation(ownerID: self.leaseOwnerID)
                if self.keepsPortraitFullscreenAfterExit() {
                    self.rotationCoordinator.reconcileStableState(isLandscape: false, isPortraitFullscreen: true)
                }
                self.completeExitToInline()
            })
        }
    }

    private func animateDirectExitToInline() {
        guard let surfaceHost, let hostView = mountedHostView else {
            forceAbortAndRestore()
            return
        }
        onImmersiveChanged(false)
        let targetInlineRect = savedInlineFrameInHostView.width > 1
            ? savedInlineFrameInHostView
            : expectedPortraitInlineFrameProvider(hostView.bounds.size, hostView)
        let scale = VideoFullscreenTransitionGeometry.scaleFactor(
            inlineBounds: CGRect(origin: .zero, size: targetInlineRect.size),
            fullscreenBounds: stageView.bounds,
            videoAspectRatio: surfaceHost.currentVideoAspectRatio,
            videoGravity: surfaceHost.currentVideoGravity
        )

        let keepsPortraitFeed = keepsPortraitFullscreenAfterExit()
        let targetInlineCenter = VideoFullscreenTransitionGeometry.portraitInlineVideoCenter(
            in: CGRect(origin: .zero, size: targetInlineRect.size),
            aspectRatio: surfaceHost.currentVideoAspectRatio,
            appliesPortraitFeedLift: keepsPortraitFeed
        )

        activePropertyAnimator?.stopAnimation(true)
        let animator = UIViewPropertyAnimator(
            duration: UIAccessibility.isReduceMotionEnabled ? 0.01 : 0.34, dampingRatio: 0.92
        ) { [weak self] in
            guard let self else { return }
            self.backdropView.alpha = keepsPortraitFeed ? 1 : 0
            self.stageClipView.transform = .identity
            self.stageClipView.layer.cornerRadius = 0
            self.stageClipView.frame = targetInlineRect
            self.stageView.center = targetInlineCenter
            self.stageView.transform = CGAffineTransform(scaleX: scale, y: scale)
        }
        animator.addCompletion { [weak self, weak animator] position in
            guard let self,
                  position == .end,
                  self.activePropertyAnimator === animator,
                  self.mode == .exitingLandscape
            else { return }
            self.activePropertyAnimator = nil
            VideoFullscreenOrientationLease.shared.finishRestoringExitOrientation(ownerID: self.leaseOwnerID)
            self.rotationCoordinator.reconcileStableState(isLandscape: false,
                isPortraitFullscreen: keepsPortraitFullscreenAfterExit())
            self.completeExitToInline()
        }
        activePropertyAnimator = animator
        animator.startAnimation()
    }

    private func animateInPlaceExitToInline(wasPortraitVideo: Bool) {
        guard let surfaceHost, let hostView = mountedHostView else {
            forceAbortAndRestore()
            return
        }
        surfaceHost.requestPlaybackControlsHideForRotation()
        surfaceHost.setTransitionChromeHidden(true, animated: true, duration: 0.10)
        onImmersiveChanged(false)
        let targetInlineRect = savedInlineFrameInHostView.width > 1
            ? savedInlineFrameInHostView
            : expectedPortraitInlineFrameProvider(hostView.bounds.size, hostView)
        let scale = VideoFullscreenTransitionGeometry.scaleFactor(
            inlineBounds: CGRect(origin: .zero, size: targetInlineRect.size),
            fullscreenBounds: stageView.bounds,
            videoAspectRatio: surfaceHost.currentVideoAspectRatio,
            videoGravity: surfaceHost.currentVideoGravity
        )

        activePropertyAnimator?.stopAnimation(true)
        let animator = UIViewPropertyAnimator(
            duration: UIAccessibility.isReduceMotionEnabled ? 0.01 : 0.34, dampingRatio: 0.92
        ) { [weak self] in
            guard let self else { return }
            self.backdropView.alpha = 0
            self.stageClipView.transform = .identity
            self.stageClipView.layer.cornerRadius = 0
            self.stageClipView.frame = targetInlineRect
            self.stageView.center = CGPoint(x: targetInlineRect.width / 2, y: targetInlineRect.height / 2)
            self.stageView.transform = CGAffineTransform(scaleX: scale, y: scale)
        }
        animator.addCompletion { [weak self, weak animator] position in
            guard let self,
                  position == .end,
                  self.activePropertyAnimator === animator,
                  self.mode == .exitingInPlace
            else { return }
            self.activePropertyAnimator = nil
            if wasPortraitVideo {
                self.rotationCoordinator.setPortraitFullscreen(false)
            } else {
                self.rotationCoordinator.setInPlaceFullscreen(false)
            }
            self.completeExitToInline()
        }
        activePropertyAnimator = animator
        animator.startAnimation()
    }

    private func completeExitToInline() {
        isInteractiveDragging = false
        entryWatchdogTask?.cancel()
        entryWatchdogTask = nil
        exitWatchdogTask?.cancel()
        exitWatchdogTask = nil
        if keepsPortraitFullscreenAfterExit() {
            rotationCoordinator.reconcileStableState(isLandscape: false, isPortraitFullscreen: true)
        }
        surfaceHost?.reclaimContentContainerFromFullscreenStage()
        surfaceHost?.setTransitionChromeHidden(false, animated: true, duration: 0.16)
        stageClipView.transform = .identity
        stageClipView.layer.cornerRadius = 0
        stageView.transform = .identity
        stageRootView.removeFromSuperview()
        mountedHostView = nil
        surfaceHost = nil
        mode = .inactive
        onImmersiveChanged(false)
    }

    private func handleExitOrientationRejected() {
        exitWatchdogTask?.cancel()
        exitWatchdogTask = nil
        guard mode == .exitingLandscape else { return }
        let scene = mountedHostView?.window?.windowScene
        let current = scene?.effectiveGeometry.interfaceOrientation
        if current?.isPortrait == true || (!requiresPortraitExit && current != nil) {
            VideoFullscreenOrientationLease.shared.finishRestoringExitOrientation(ownerID: leaseOwnerID)
            rotationCoordinator.reconcileStableState(isLandscape: false,
                isPortraitFullscreen: keepsPortraitFullscreenAfterExit())
            completeExitToInline()
            return
        }
        let activeOrientation: UIInterfaceOrientation =
            (current?.isLandscape == true) ? current! : .landscapeRight
        VideoFullscreenOrientationLease.shared.enterInteractiveImmediately(
            ownerID: leaseOwnerID,
            current: activeOrientation,
            entry: requiresPortraitExit ? .portrait : entryOrientation,
            scene: scene
        )
        UIView.animate(
            withDuration: 0.24,
            delay: 0,
            options: [.beginFromCurrentState, .allowUserInteraction]
        ) { [weak self] in
            guard let self else { return }
            self.stageClipView.transform = .identity
            self.stageClipView.layer.cornerRadius = 0
            self.backdropView.alpha = 1
        }
        mode = .activeLandscape
        surfaceHost?.setTransitionChromeHidden(false, animated: true, duration: 0.16)
    }

    private func rollbackFailedEntry() {
        guard mode == .enteringLandscape else { return }
        forceAbortAndRestore()
    }

    private func scheduleEntryWatchdog() {
        entryWatchdogTask?.cancel()
        entryWatchdogTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled, let self, self.mode == .enteringLandscape else { return }
            if let hostView = self.mountedHostView,
               hostView.window?.windowScene?.effectiveGeometry.interfaceOrientation.isLandscape == true
            {
                self.settleLandscapeLayout(in: hostView.bounds)
                self.rotationCoordinator.reconcileStableState(isLandscape: true, isPortraitFullscreen: false)
                VideoFullscreenOrientationLease.shared.beginInteractiveRotation(ownerID: self.leaseOwnerID)
                self.onImmersiveChanged(true)
                self.mode = .activeLandscape
                self.surfaceHost?.setTransitionChromeHidden(false, animated: true, duration: 0.18)
                return
            }
            self.rollbackFailedEntry()
        }
    }

    private func scheduleExitWatchdog(didEscalateLock: Bool = false) {
        exitWatchdogTask?.cancel()
        exitWatchdogTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: didEscalateLock ? .seconds(0.9) : .seconds(1.2))
            guard !Task.isCancelled, let self, self.mode == .exitingLandscape else { return }
            let scene = self.mountedHostView?.window?.windowScene
            let current = scene?.effectiveGeometry.interfaceOrientation
            if current?.isPortrait == true || !self.requiresPortraitExit {
                VideoFullscreenOrientationLease.shared.finishRestoringExitOrientation(ownerID: self.leaseOwnerID)
                self.rotationCoordinator.reconcileStableState(isLandscape: false,
                    isPortraitFullscreen: keepsPortraitFullscreenAfterExit())
                self.completeExitToInline()
                return
            }
            if !didEscalateLock {
                _ = VideoFullscreenOrientationLease.shared.beginRestoringExitOrientation(
                    ownerID: self.leaseOwnerID,
                    fallbackEntry: .portrait,
                    fallbackScene: scene,
                    forcesPortrait: true,
                    locksSupportedOrientations: true
                ) { [weak self] in
                    self?.handleExitOrientationRejected()
                }
                self.scheduleExitWatchdog(didEscalateLock: true)
            } else {
                self.handleExitOrientationRejected()
            }
        }
    }

    // MARK: - Interactive Swipe-Down Dismiss

    @objc private func handleDismissPan(_ gesture: UIPanGestureRecognizer) {
        let translation = gesture.translation(in: stageRootView)
        let velocity = gesture.velocity(in: stageRootView)

        switch gesture.state {
        case .began:
            guard mode == .activeLandscape || mode == .activeInPlace(isPortraitVideo: true)
                    || mode == .activeInPlace(isPortraitVideo: false)
            else { return }
            isInteractiveDragging = true
            interactiveDragIsLandscape = mode == .activeLandscape
            surfaceHost?.setTransitionChromeHidden(true, animated: true, duration: 0.10)
        case .changed:
            guard isInteractiveDragging else { return }
            let metrics = VideoFullscreenTransitionGeometry.interactiveDragState(
                translation: CGSize(width: translation.x, height: translation.y),
                velocity: velocity,
                containerSize: stageRootView.bounds.size,
                isLandscape: interactiveDragIsLandscape
            )
            stageClipView.layer.cornerRadius = metrics.cornerRadius
            backdropView.alpha = metrics.backdropAlpha
            stageClipView.transform = CGAffineTransform(translationX: metrics.offset.x, y: metrics.offset.y)
                .scaledBy(x: metrics.scale, y: metrics.scale)
        case .ended, .cancelled, .failed:
            guard isInteractiveDragging else { return }
            isInteractiveDragging = false
            let shouldCommit = gesture.state == .ended
                && VideoFullscreenInteractiveDragMetrics.shouldCommit(
                    translationY: translation.y,
                    velocityY: velocity.y
                )
            if shouldCommit {
                exitFullscreen()
            } else {
                UIView.animate(
                    withDuration: UIAccessibility.isReduceMotionEnabled ? 0.01 : 0.30,
                    delay: 0,
                    usingSpringWithDamping: UIAccessibility.isReduceMotionEnabled ? 1.0 : 0.86,
                    initialSpringVelocity: UIAccessibility.isReduceMotionEnabled ? 0 : 0.4,
                    options: [.allowUserInteraction]
                ) { [weak self] in
                    guard let self else { return }
                    self.stageClipView.transform = .identity
                    self.stageClipView.layer.cornerRadius = 0
                    self.backdropView.alpha = 1
                } completion: { [weak self] _ in
                    self?.surfaceHost?.setTransitionChromeHidden(false, animated: true, duration: 0.16)
                }
            }
        default:
            break
        }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard gestureRecognizer === dismissPanGesture else { return true }
        guard PlayerFullscreenScreenLockPolicy.allowsFullscreenInteractiveDismiss(
            isLocked: surfaceHost?.isScreenLocked == true
        ) else { return false }
        var cursor = touch.view
        while let current = cursor, current !== stageRootView {
            if current is UIControl || current is UIScrollView {
                return false
            }
            cursor = current.superview
        }
        interactiveStartLocation = touch.location(in: stageRootView)
        return true
    }

    private var effectiveStageSafeAreaInsets: UIEdgeInsets {
        let windowSafe = stageRootView.window?.safeAreaInsets ?? .zero
        return UIEdgeInsets(
            top: max(stageRootView.safeAreaInsets.top, windowSafe.top),
            left: max(stageRootView.safeAreaInsets.left, windowSafe.left),
            bottom: max(stageRootView.safeAreaInsets.bottom, windowSafe.bottom),
            right: max(stageRootView.safeAreaInsets.right, windowSafe.right)
        )
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === dismissPanGesture else { return true }
        guard PlayerFullscreenScreenLockPolicy.allowsFullscreenInteractiveDismiss(
            isLocked: surfaceHost?.isScreenLocked == true
        ) else { return false }
        guard mode == .activeLandscape || mode == .activeInPlace(isPortraitVideo: true)
                || mode == .activeInPlace(isPortraitVideo: false)
        else { return false }
        let velocity = dismissPanGesture.velocity(in: stageRootView)
        return VideoFullscreenTransitionGeometry.shouldBeginInteractiveDismiss(
            startLocation: interactiveStartLocation,
            velocity: velocity,
            bounds: stageRootView.bounds,
            safeAreaInsets: effectiveStageSafeAreaInsets,
            threeZoneEnabled: libraryStore.playerThreeZoneVerticalGestureEnabled
        )
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        guard gestureRecognizer === dismissPanGesture else { return false }
        guard PlayerFullscreenScreenLockPolicy.allowsFullscreenInteractiveDismiss(
            isLocked: surfaceHost?.isScreenLocked == true
        ) else { return false }
        guard otherGestureRecognizer is UIPanGestureRecognizer,
              !(otherGestureRecognizer.view is UIScrollView)
        else { return false }
        let velocity = dismissPanGesture.velocity(in: stageRootView)
        return VideoFullscreenTransitionGeometry.shouldBeginInteractiveDismiss(
            startLocation: interactiveStartLocation,
            velocity: velocity,
            bounds: stageRootView.bounds,
            safeAreaInsets: effectiveStageSafeAreaInsets,
            threeZoneEnabled: libraryStore.playerThreeZoneVerticalGestureEnabled
        )
    }
}
