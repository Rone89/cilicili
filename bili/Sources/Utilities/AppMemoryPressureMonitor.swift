import Foundation

nonisolated enum AppMemoryPressureLevel: Equatable, Sendable {
    case warning
    case critical
}

nonisolated struct AppMemoryPressureCooldownPolicy: Sendable {
    let minimumWarningInterval: TimeInterval
    private(set) var lastHandledDate: Date?

    init(minimumWarningInterval: TimeInterval = 2.0) {
        self.minimumWarningInterval = minimumWarningInterval
    }

    mutating func shouldHandle(level: AppMemoryPressureLevel, now: Date) -> Bool {
        switch level {
        case .critical:
            lastHandledDate = now
            return true
        case .warning:
            if let lastHandledDate, now.timeIntervalSince(lastHandledDate) < minimumWarningInterval {
                return false
            }
            lastHandledDate = now
            return true
        }
    }
}

final class AppMemoryPressureMonitor: @unchecked Sendable {
    static let shared = AppMemoryPressureMonitor()

    private let lock = NSLock()
    private var source: DispatchSourceMemoryPressure?
    private var cooldownPolicy = AppMemoryPressureCooldownPolicy()

    private init() {}

    func start() {
        lock.lock()
        defer { lock.unlock() }
        guard source == nil else { return }

        let pressureSource = DispatchSource.makeMemoryPressureSource(
            eventMask: [.warning, .critical],
            queue: .global(qos: .utility)
        )
        pressureSource.setEventHandler { [weak self, weak pressureSource] in
            guard let self, let pressureSource else { return }
            let event = pressureSource.data
            let level: AppMemoryPressureLevel = event.contains(.critical) ? .critical : .warning
            self.handleMemoryPressure(level: level)
        }
        source = pressureSource
        pressureSource.resume()
    }

    private func handleMemoryPressure(level: AppMemoryPressureLevel) {
        let shouldProceed: Bool = {
            lock.lock()
            defer { lock.unlock() }
            return cooldownPolicy.shouldHandle(level: level, now: Date())
        }()
        guard shouldProceed else { return }

        Task(priority: .utility) {
            await RemoteImageCache.shared.clearMemoryCache(cancelInFlight: false)
            await PlayURLCache.shared.clearMemoryCache()
            _ = ZoomyTemporaryMediaMaintenance.cleanupTemporaryFiles()
            if level == .critical {
                URLCache.shared.removeAllCachedResponses()
            }
        }
    }
}
