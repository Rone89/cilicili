import AVFoundation
import AVKit
import Combine
import Foundation
import OSLog
import QuartzCore
import UIKit

@MainActor final class AVPlayerLayoutCoordinator {
    static let shared = AVPlayerLayoutCoordinator()
    private init() {}
    func apply(playerLayer: AVPlayerLayer?, in containerView: UIView?, gravity: AVLayerVideoGravity) {
        guard let playerLayer, let containerView else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.videoGravity = gravity
        playerLayer.frame = containerView.bounds
        playerLayer.position = CGPoint(x: containerView.bounds.midX, y: containerView.bounds.midY)
        playerLayer.setNeedsLayout()
        playerLayer.setNeedsDisplay()
        playerLayer.layoutIfNeeded()
        CATransaction.commit()
    }
    func apply(playerController: AVPlayerViewController, in containerView: UIView, gravity: AVLayerVideoGravity) {
        apply(playerController: playerController, bounds: containerView.bounds, gravity: gravity)
    }
    func apply(playerController: AVPlayerViewController, bounds: CGRect, gravity: AVLayerVideoGravity) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        UIView.performWithoutAnimation {
            playerController.videoGravity = gravity
            playerController.view.frame = bounds
            playerController.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            playerController.view.setNeedsLayout()
        }
        CATransaction.commit()
    }
    func transition(
        to _: CGSize, coordinator: UIViewControllerTransitionCoordinator, layout: @escaping @MainActor () -> Void) {
        layout()
        coordinator.animate(alongsideTransition: { _ in Task { @MainActor in layout() } },
            completion: { _ in Task { @MainActor in layout() } })
    }
}

@MainActor final class ActivePlaybackCoordinator {
    static let shared = ActivePlaybackCoordinator()
    private weak var activePlayer: PlayerStateViewModel?
    private var registeredPlayers: [ObjectIdentifier: WeakPlayerReference] = [:]
    private var activeGeneration = UUID()
    private init() {}
    func register(_ player: PlayerStateViewModel) {
        cleanupRegisteredPlayers()
        registeredPlayers[ObjectIdentifier(player)] = WeakPlayerReference(player)
    }
    func unregister(_ player: PlayerStateViewModel) {
        registeredPlayers[ObjectIdentifier(player)] = nil
        if activePlayer === player {
            activePlayer = nil
            activeGeneration = UUID()
            AppIdleTimerCoordinator.shared.syncPlayback(activePlayer: nil)
        }
        cleanupRegisteredPlayers()
    }
    @discardableResult func activate(_ player: PlayerStateViewModel) -> UUID {
        register(player)
        if let activePlayer, activePlayer !== player { activePlayer.pauseForNavigation() }
        activePlayer = player
        activeGeneration = UUID()
        AppIdleTimerCoordinator.shared.syncPlayback(activePlayer: player)
        return activeGeneration
    }
    func deactivate(_ player: PlayerStateViewModel) {
        guard activePlayer === player else { return }
        activePlayer = nil
        activeGeneration = UUID()
        AppIdleTimerCoordinator.shared.syncPlayback(activePlayer: nil)
    }
    func stopActivePlayback() {
        let players = registeredPlayersIncludingActive()
        activePlayer = nil
        activeGeneration = UUID()
        AppIdleTimerCoordinator.shared.syncPlayback(activePlayer: nil)
        players.forEach { $0.stop(reason: .navigation) }
        cleanupRegisteredPlayers()
    }
    func pauseActivePlaybackForNavigation() { activePlayer?.pauseForNavigation() }
    @discardableResult func pauseActivePlaybackForAppBackground(pausesActivePictureInPicture: Bool = false) -> Bool {
        cleanupRegisteredPlayers()
        return activePlayer?.pauseForAppBackground(pausesActivePictureInPicture: pausesActivePictureInPicture) ?? false
    }
    func restoreActivePlaybackForAppForeground() {
        cleanupRegisteredPlayers()
        activePlayer?.restoreVideoSurfaceForAppForegroundIfNeeded()
    }
    @discardableResult func resumeActivePlaybackAfterCancelledNavigation() -> Bool {
        activePlayer?.restoreAudioAfterCancelledNavigation() ?? false
    }
    func isActive(_ player: PlayerStateViewModel) -> Bool { activePlayer === player }
    func currentActivePlayer() -> PlayerStateViewModel? { activePlayer }
    var activePlayerWindowScene: UIWindowScene? { activePlayer?.surfaceHostWindowScene }
    private func registeredPlayersIncludingActive() -> [PlayerStateViewModel] {
        cleanupRegisteredPlayers()
        var players = registeredPlayers.values.compactMap(\.player)
        if let activePlayer, !players.contains(where: { $0 === activePlayer }) { players.append(activePlayer) }
        return players
    }
    private func cleanupRegisteredPlayers() { registeredPlayers = registeredPlayers.filter { $0.value.player != nil } }
}

private struct WeakPlayerReference {
    weak var player: PlayerStateViewModel?
    init(_ player: PlayerStateViewModel) { self.player = player }
}

nonisolated enum PlaybackIdleTimerPolicy: Sendable {
    static func shouldKeepScreenAwake(
        isAppActive: Bool,
        isActivePlayer: Bool,
        playbackContentMode: PlayerPlaybackContentMode,
        isPlaying: Bool,
        isTerminated: Bool,
        hasPlaybackFailure: Bool,
        isExternalPlaybackActive: Bool,
        isPictureInPictureActive: Bool
    ) -> Bool {
        isAppActive && isActivePlayer && playbackContentMode != .audioOnly
            && isPlaying && !isTerminated && !hasPlaybackFailure
            && !isExternalPlaybackActive && !isPictureInPictureActive
    }
}

@MainActor final class AppIdleTimerCoordinator {
    static let shared = AppIdleTimerCoordinator()
    static let playbackActiveReason = "playback.active"
    static let danmakuDiagnosticsReason = "diagnostics.danmaku"
    static let recoveryDiagnosticsReason = "diagnostics.recovery"

    private let setIdleTimerDisabledHandler: @MainActor (Bool) -> Void
    private let isAppActiveProvider: @MainActor () -> Bool
    private let activePlayerProvider: @MainActor () -> PlayerStateViewModel?
    private let isActivePlayerCheck: @MainActor (PlayerStateViewModel) -> Bool
    private var activeReasons: Set<String> = []
    private(set) var isIdleTimerDisabled = false
    private var isAppActiveOverride: Bool?
    private nonisolated(unsafe) var lifecycleObservers: [NSObjectProtocol] = []

    init(
        setIdleTimerDisabled: @escaping @MainActor (Bool) -> Void = { UIApplication.shared.isIdleTimerDisabled = $0 },
        isAppActiveProvider: @escaping @MainActor () -> Bool = { UIApplication.shared.applicationState == .active },
        activePlayerProvider: @escaping @MainActor () -> PlayerStateViewModel? = {
            ActivePlaybackCoordinator.shared.currentActivePlayer()
        },
        isActivePlayerCheck: @escaping @MainActor (PlayerStateViewModel) -> Bool = {
            ActivePlaybackCoordinator.shared.isActive($0)
        },
        observesAppLifecycle: Bool = true
    ) {
        self.setIdleTimerDisabledHandler = setIdleTimerDisabled
        self.isAppActiveProvider = isAppActiveProvider
        self.activePlayerProvider = activePlayerProvider
        self.isActivePlayerCheck = isActivePlayerCheck
        guard observesAppLifecycle else { return }
        let center = NotificationCenter.default
        lifecycleObservers = [
            (UIApplication.didBecomeActiveNotification, true),
            (UIApplication.willResignActiveNotification, false),
            (UIApplication.didEnterBackgroundNotification, false),
        ].map { name, active in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.handleAppLifecycleChange(isActive: active)
                }
            }
        }
    }

    deinit {
        for observer in lifecycleObservers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    var currentIsAppActive: Bool {
        isAppActiveOverride ?? isAppActiveProvider()
    }

    func setReason(_ reason: String, active: Bool) {
        if active {
            activeReasons.insert(reason)
        } else {
            activeReasons.remove(reason)
        }
        applyIdleTimerStateIfNeeded()
    }

    func hasReason(_ reason: String) -> Bool {
        activeReasons.contains(reason)
    }

    func syncPlayback(activePlayer: PlayerStateViewModel?) {
        guard let player = activePlayer, isActivePlayerCheck(player) else {
            setReason(Self.playbackActiveReason, active: false)
            return
        }
        let shouldKeepAwake = PlaybackIdleTimerPolicy.shouldKeepScreenAwake(
            isAppActive: currentIsAppActive,
            isActivePlayer: true,
            playbackContentMode: player.playbackContentMode,
            isPlaying: player.isPlaying,
            isTerminated: player.isTerminated,
            hasPlaybackFailure: player.errorMessage != nil,
            isExternalPlaybackActive: player.isExternalPlaybackActive,
            isPictureInPictureActive: player.isPictureInPictureActive
        )
        setReason(Self.playbackActiveReason, active: shouldKeepAwake)
    }

    func setAppActiveForTesting(_ active: Bool) {
        handleAppLifecycleChange(isActive: active)
    }

    private func handleAppLifecycleChange(isActive: Bool) {
        isAppActiveOverride = isActive
        syncPlayback(activePlayer: activePlayerProvider())
    }

    private func applyIdleTimerStateIfNeeded() {
        let shouldDisable = !activeReasons.isEmpty
        guard isIdleTimerDisabled != shouldDisable else { return }
        isIdleTimerDisabled = shouldDisable
        setIdleTimerDisabledHandler(shouldDisable)
    }
}

enum PlayerStopReason { case navigation, replacedByAnotherPlayer, deallocated }

enum PlaybackSessionPhase: Equatable { case idle, preparing, buffering, playing, paused, failed }

struct PlaybackSessionSnapshot: Equatable {
    var playerID: ObjectIdentifier?
    var phase: PlaybackSessionPhase
    var isSeekable, hasPresentedPlayback, isPictureInPictureActive: Bool
    static let idle = PlaybackSessionSnapshot(
        playerID: nil, phase: .idle, isSeekable: false, hasPresentedPlayback: false, isPictureInPictureActive: false)
}

@MainActor final class PlaybackSession: ObservableObject {
    @Published private(set) var activePlayer: PlayerStateViewModel?
    @Published private(set) var snapshot = PlaybackSessionSnapshot.idle
    private var stateCancellable: AnyCancellable?
    func replaceActivePlayer(with player: PlayerStateViewModel?) {
        if let activePlayer, let player, activePlayer === player { return }
        guard activePlayer != nil || player != nil else { return }
        stateCancellable = nil
        activePlayer = player
        guard let player else {
            publish(.idle)
            return }
        publish(Self.makeSnapshot(player: player, isPreparing: player.isPreparing, isPlaying: player.isPlaying,
                isBuffering: player.isBuffering, errorMessage: player.errorMessage, isSeekable: player.isSeekable,
                hasPresentedPlayback: player.hasPresentedPlayback,
                isPictureInPictureActive: player.isPictureInPictureActive))
        stateCancellable = Publishers.CombineLatest4(
            player.$isPreparing, player.$isPlaying, player.$isBuffering, player.$errorMessage).combineLatest(
            Publishers.CombineLatest3(
                player.$isSeekable, player.$hasPresentedPlayback, player.$isPictureInPictureActive)
        ).map { playback, presentation in
            Self.makeSnapshot(player: player, isPreparing: playback.0, isPlaying: playback.1, isBuffering: playback.2,
                errorMessage: playback.3, isSeekable: presentation.0, hasPresentedPlayback: presentation.1,
                isPictureInPictureActive: presentation.2)
        }.removeDuplicates().sink { [weak self] snapshot in self?.publish(snapshot) }
    }
    func detach() { replaceActivePlayer(with: nil) }
    func play() { activePlayer?.play() }
    func pause() { activePlayer?.pause() }
    @discardableResult func togglePlayback() -> Bool { activePlayer?.togglePlayback() ?? false }
    func seek(to progress: Double) { activePlayer?.seek(to: progress) }
    func stop(reason: PlayerStopReason = .navigation) { activePlayer?.stop(reason: reason) }
    private func publish(_ next: PlaybackSessionSnapshot) {
        if snapshot != next { snapshot = next }
    }
    private static func makeSnapshot(
        player: PlayerStateViewModel, isPreparing: Bool, isPlaying: Bool, isBuffering: Bool, errorMessage: String?,
        isSeekable: Bool, hasPresentedPlayback: Bool, isPictureInPictureActive: Bool) -> PlaybackSessionSnapshot {
        let phase: PlaybackSessionPhase = errorMessage?.isEmpty == false
            ? .failed : isPreparing ? .preparing : isBuffering ? .buffering : (isPlaying ? .playing : .paused)
        return PlaybackSessionSnapshot(playerID: ObjectIdentifier(player), phase: phase, isSeekable: isSeekable,
            hasPresentedPlayback: hasPresentedPlayback, isPictureInPictureActive: isPictureInPictureActive)
    }
}

/// AVAudioSession is process-wide: a new player must wait for the old player's
/// deactivation before activating. Only the blocking system call leaves MainActor.
@MainActor final class PlaybackAudioSession {
    static let shared = PlaybackAudioSession(usesBackgroundActivation: true)
    private static let systemAudioSessionQueue = DispatchQueue(
        label: "cc.bili.playback-audio-session", qos: .userInitiated)
    private let deactivateOperation: @Sendable () -> Bool
    private let activateOperation: (@MainActor () -> Bool)?
    private let asyncActivateOperation: (@Sendable () -> Bool)?
    private var pendingDeactivation, pendingActivation: Task<Void, Never>?
    private var isSessionActive = false
    private var activeStateRevision: UInt64 = 0
    private nonisolated(unsafe) var notificationObservers: [NSObjectProtocol] = []
    var isDeactivating: Bool { pendingDeactivation != nil }
    private nonisolated static func defaultDeactivate() -> Bool {
        (try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])) != nil
    }
    private nonisolated static func defaultActivate() -> Bool {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .moviePlayback, options: [])
            try session.setActive(true)
            return true
        } catch {
            let nsError = error as NSError
            PlayerMetricsLog.logger.error(
                "audioSession activate failed domain=\(nsError.domain, privacy: .public) code=\(nsError.code, privacy: .public) error=\(error.localizedDescription, privacy: .public)"
            )
            return false
        }
    }
    init(deactivate: @escaping @Sendable () -> Bool = PlaybackAudioSession.defaultDeactivate,
        activate: @escaping @MainActor () -> Bool = { PlaybackAudioSession.defaultActivate() }) {
        deactivateOperation = deactivate
        activateOperation = activate
        asyncActivateOperation = nil
    }
    init(usesBackgroundActivation: Bool,
        deactivate: @escaping @Sendable () -> Bool = PlaybackAudioSession.defaultDeactivate,
        asyncActivate: @escaping @Sendable () -> Bool = PlaybackAudioSession.defaultActivate) {
        deactivateOperation = deactivate
        if usesBackgroundActivation {
            activateOperation = nil
            asyncActivateOperation = asyncActivate
            let center = NotificationCenter.default
            notificationObservers = [AVAudioSession.interruptionNotification,
                AVAudioSession.mediaServicesWereResetNotification, ].map { name in
                center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    Task { @MainActor [weak self] in self?.invalidateActiveState() }
                }
            }
        } else {
            activateOperation = { asyncActivate() }
            asyncActivateOperation = nil
        }
    }
    deinit { for observer in notificationObservers { NotificationCenter.default.removeObserver(observer) } }
    func invalidateActiveState() {
        activeStateRevision &+= 1
        isSessionActive = false
    }
    func prewarmIfNeeded() {
        guard asyncActivateOperation != nil, !isSessionActive, !isDeactivating, pendingActivation == nil else { return }
        activate(when: { true }, completion: { _ in })
    }
    func deactivate(completion: @escaping @MainActor (Double, Bool) -> Void) {
        invalidateActiveState()
        guard pendingDeactivation == nil else { return }
        let operation = deactivateOperation
        pendingDeactivation = Task {
            let result: (Double, Bool) = await withCheckedContinuation { continuation in
                Self.systemAudioSessionQueue.async {
                    let startedAt = CACurrentMediaTime()
                    let succeeded = operation()
                    continuation.resume(returning: ((CACurrentMediaTime() - startedAt) * 1_000, succeeded))
                }
            }
            pendingDeactivation = nil
            completion(result.0, result.1)
        }
    }
    func activate(force: Bool = false, when isCurrent: @escaping @MainActor () -> Bool,
        completion: @escaping @MainActor (Bool) -> Void) {
        if let pendingDeactivation {
            Task {
                await pendingDeactivation.value
                activate(force: force, when: isCurrent, completion: completion)
            }
            return }
        if !force, isSessionActive {
            guard isCurrent() else { return }
            completion(true)
            return }
        if let asyncActivateOperation {
            if let pendingActivation {
                Task {
                    await pendingActivation.value
                    activate(force: force, when: isCurrent, completion: completion)
                }
                return }
            guard isCurrent() else { return }
            let revision = activeStateRevision
            let task = Task {
                let succeeded: Bool = await withCheckedContinuation { continuation in
                    Self.systemAudioSessionQueue.async { continuation.resume(returning: asyncActivateOperation()) }
                }
                pendingActivation = nil
                // A reset or interruption can invalidate this activation before it returns.
                if revision == activeStateRevision, !isDeactivating { isSessionActive = succeeded }
                guard isCurrent() else { return }
                completion(succeeded)
            }
            pendingActivation = task
            return }
        guard isCurrent() else { return }
        let succeeded = activateOperation?() ?? false
        isSessionActive = succeeded
        completion(succeeded)
    }
}
