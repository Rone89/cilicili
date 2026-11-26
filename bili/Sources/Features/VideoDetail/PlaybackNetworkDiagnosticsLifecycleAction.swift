import Foundation

enum PlaybackNetworkDiagnosticsLifecycleAction {
    @MainActor
    static func updatePerformanceContext(
        observer: PlayerPerformanceSessionObserver,
        metricsID: String
    ) {
        observer.updateContext(metricsID: metricsID)
    }
}
