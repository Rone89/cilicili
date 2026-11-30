import Combine
import Foundation

@MainActor
final class PlayerPerformanceSessionObserver: ObservableObject {
    @Published private(set) var session: PlayerPerformanceSession?

    private let store: PlayerPerformanceStore
    private let refreshDelayNanoseconds: UInt64
    private var metricsID: String?
    private var pendingRefreshTask: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()

    init(
        metricsID: String?,
        refreshDelayNanoseconds: UInt64 = 120_000_000
    ) {
        let store = PlayerPerformanceStore.shared
        self.metricsID = metricsID?.isEmpty == false ? metricsID : nil
        self.refreshDelayNanoseconds = refreshDelayNanoseconds
        self.store = store
        refreshNow()

        store.updates
            .filter { [weak self] update in
                guard let metricsID = self?.metricsID else { return true }
                return update.metricsID == nil || update.metricsID == metricsID
            }
            .sink { [weak self] _ in
                self?.scheduleRefresh()
            }
            .store(in: &cancellables)
    }

    func updateContext(metricsID: String?) {
        let normalizedMetricsID = metricsID?.isEmpty == false ? metricsID : nil
        guard normalizedMetricsID != self.metricsID else {
            return
        }

        self.metricsID = normalizedMetricsID
        refreshNow()
    }

    private func scheduleRefresh() {
        guard pendingRefreshTask == nil else { return }
        pendingRefreshTask = Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: self.refreshDelayNanoseconds)
            guard !Task.isCancelled else { return }
            self.pendingRefreshTask = nil
            self.refreshNow()
        }
    }

    private func refreshNow() {
        let nextSession: PlayerPerformanceSession?
        if let metricsID {
            nextSession = store.session(for: metricsID)
        } else {
            nextSession = store.mostRecentSession()
        }
        if session != nextSession {
            session = nextSession
        }
    }

    deinit {
        pendingRefreshTask?.cancel()
    }
}
