import AVFoundation
import QuartzCore

/// AVAudioSession is process-wide: a new player must wait for the old player's
/// deactivation before activating. Only the blocking system call leaves MainActor.
@MainActor
final class PlaybackAudioSession {
    static let shared = PlaybackAudioSession(usesBackgroundActivation: true)

    private static let systemAudioSessionQueue = DispatchQueue(
        label: "cc.bili.playback-audio-session",
        qos: .userInitiated
    )

    private let deactivateOperation: @Sendable () -> Bool
    private let activateOperation: (@MainActor () -> Bool)?
    private let asyncActivateOperation: (@Sendable () -> Bool)?
    private var pendingDeactivation: Task<Void, Never>?
    private var pendingActivation: Task<Void, Never>?
    private var isSessionActive = false
    private nonisolated(unsafe) var notificationObservers: [NSObjectProtocol] = []

    var isDeactivating: Bool { pendingDeactivation != nil }
    var isActivating: Bool { pendingActivation != nil }

    init(
        deactivate: @escaping @Sendable () -> Bool = {
            do {
                try AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
                return true
            } catch { return false }
        },
        activate: @escaping @MainActor () -> Bool = {
            do {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playback, mode: .moviePlayback, options: [])
                try session.setActive(true)
                return true
            } catch { return false }
        }
    ) {
        deactivateOperation = deactivate
        activateOperation = activate
        asyncActivateOperation = nil
    }

    init(
        usesBackgroundActivation: Bool,
        deactivate: @escaping @Sendable () -> Bool = {
            do {
                try AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
                return true
            } catch { return false }
        },
        asyncActivate: @escaping @Sendable () -> Bool = {
            do {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playback, mode: .moviePlayback, options: [])
                try session.setActive(true)
                return true
            } catch { return false }
        }
    ) {
        deactivateOperation = deactivate
        if usesBackgroundActivation {
            activateOperation = nil
            asyncActivateOperation = asyncActivate
            let center = NotificationCenter.default
            let interruptionObserver = center.addObserver(
                forName: AVAudioSession.interruptionNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.invalidateActiveState()
                }
            }
            let resetObserver = center.addObserver(
                forName: AVAudioSession.mediaServicesWereResetNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.invalidateActiveState()
                }
            }
            notificationObservers = [interruptionObserver, resetObserver]
        } else {
            activateOperation = { asyncActivate() }
            asyncActivateOperation = nil
        }
    }

    deinit {
        for observer in notificationObservers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func invalidateActiveState() {
        isSessionActive = false
    }

    func prewarmIfNeeded() {
        guard asyncActivateOperation != nil,
              !isSessionActive,
              !isDeactivating,
              pendingActivation == nil
        else { return }
        activate(when: { true }, completion: { _ in })
    }

    func deactivate(completion: @escaping @MainActor (Double, Bool) -> Void) {
        // An already-running deactivation serves another pause too. Do not queue
        // a second old pause that could run after a newer playback activation.
        isSessionActive = false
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

    func activate(
        force: Bool = false,
        when isCurrent: @escaping @MainActor () -> Bool,
        completion: @escaping @MainActor (Bool) -> Void
    ) {
        if let pendingDeactivation {
            Task {
                await pendingDeactivation.value
                // Recheck both ownership and any newer deactivation after the wait.
                activate(force: force, when: isCurrent, completion: completion)
            }
            return
        }
        if !force, isSessionActive {
            guard isCurrent() else { return }
            completion(true)
            return
        }
        if let asyncActivateOperation {
            if let pendingActivation {
                Task {
                    await pendingActivation.value
                    activate(force: force, when: isCurrent, completion: completion)
                }
                return
            }
            guard isCurrent() else { return }
            let task = Task {
                let succeeded: Bool = await withCheckedContinuation { continuation in
                    Self.systemAudioSessionQueue.async {
                        continuation.resume(returning: asyncActivateOperation())
                    }
                }
                pendingActivation = nil
                if !isDeactivating {
                    isSessionActive = succeeded
                }
                guard isCurrent() else { return }
                completion(succeeded)
            }
            pendingActivation = task
            return
        }
        guard isCurrent() else { return }
        let succeeded = activateOperation?() ?? false
        isSessionActive = succeeded
        completion(succeeded)
    }
}
