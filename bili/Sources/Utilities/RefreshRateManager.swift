import QuartzCore
import UIKit

@MainActor
final class RefreshRateManager: NSObject {
    static let shared = RefreshRateManager()
    static let isEnabledKey = "cc.bili.display.force120HzScrollingEnabled.v1"
    /// Run only during UIScrollView/ScrollView tracking (drag + deceleration) so
    /// ProMotion can drop smoothly to low/native refresh rates while reading or
    /// watching 24/30/60fps video instead of holding 120Hz continuously.
    static let displayLinkRunLoopMode: RunLoop.Mode = .tracking

    private nonisolated(unsafe) var displayLink: CADisplayLink?
    private(set) var isForce120HzEnabled = false
    private(set) var isPausedForAppLifecycle = false
    private nonisolated(unsafe) var lifecycleObservers: [NSObjectProtocol] = []

    var isDisplayLinkActive: Bool {
        guard let displayLink else { return false }
        return !displayLink.isPaused
    }

    init(observesApplicationLifecycle: Bool = true) {
        super.init()
        if observesApplicationLifecycle {
            installLifecycleObservers()
        }
    }

    deinit {
        displayLink?.invalidate()
        for observer in lifecycleObservers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func restorePersistedPreference() {
        setForce120HzEnabled(
            UserDefaults.standard.bool(forKey: Self.isEnabledKey),
            persists: false
        )
    }

    func setForce120HzEnabled(_ isEnabled: Bool, persists: Bool = true) {
        if persists {
            UserDefaults.standard.set(isEnabled, forKey: Self.isEnabledKey)
        }
        isForce120HzEnabled = isEnabled

        if isEnabled {
            enableForce120Hz()
        } else {
            disableForce120Hz()
        }
    }

    func enableForce120Hz() {
        isForce120HzEnabled = true
        if let displayLink {
            displayLink.isPaused = isPausedForAppLifecycle
            return
        }

        let link = CADisplayLink(target: self, selector: #selector(displayLinkDidFire(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(
            minimum: 120,
            maximum: 120,
            preferred: 120
        )
        link.add(to: .main, forMode: Self.displayLinkRunLoopMode)
        link.isPaused = isPausedForAppLifecycle
        displayLink = link
    }

    func disableForce120Hz() {
        isForce120HzEnabled = false
        displayLink?.invalidate()
        displayLink = nil
    }

    func handleAppWillResignActive() {
        isPausedForAppLifecycle = true
        displayLink?.isPaused = true
    }

    func handleAppDidBecomeActive() {
        isPausedForAppLifecycle = false
        guard isForce120HzEnabled else { return }
        if let displayLink {
            displayLink.isPaused = false
        } else {
            enableForce120Hz()
        }
    }

    private func installLifecycleObservers() {
        let center = NotificationCenter.default
        let resignObserver = center.addObserver(
            forName: UIApplication.willResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleAppWillResignActive()
            }
        }
        let backgroundObserver = center.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleAppWillResignActive()
            }
        }
        let activeObserver = center.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleAppDidBecomeActive()
            }
        }
        lifecycleObservers = [resignObserver, backgroundObserver, activeObserver]
    }

    @objc private func displayLinkDidFire(_: CADisplayLink) {}
}
