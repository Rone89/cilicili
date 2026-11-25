import Foundation
import Combine
import UIKit

@MainActor
final class AppDependencies: ObservableObject {
    let sessionStore: SessionStore
    let libraryStore: LibraryStore
    let homeRecommendDiagnosticsStore: HomeRecommendDiagnosticsStore
    let api: BiliAPIClient
    let accountMessageService: AccountMessageService
    let sponsorBlockService: SponsorBlockService
    private let networkMetricsRecorder: BiliNetworkMetricsRecorder
    private var sessionCancellables = Set<AnyCancellable>()
    private var hasScheduledStartupWork = false
    private var hasCompletedStartupMaintenance = false
    private var startupWarmupTask: Task<Void, Never>?
    private var startupMaintenanceTask: Task<Void, Never>?
    private let playbackNetworkRefreshCoordinator = PlaybackNetworkRefreshCoordinator()

    init() {
        let sessionStore = SessionStore()
        let libraryStore = LibraryStore()
        let homeRecommendDiagnosticsStore = HomeRecommendDiagnosticsStore.shared
        let networkMetricsRecorder = BiliNetworkMetricsRecorder()
        self.sessionStore = sessionStore
        self.libraryStore = libraryStore
        self.homeRecommendDiagnosticsStore = homeRecommendDiagnosticsStore
        self.networkMetricsRecorder = networkMetricsRecorder
        StageOneBaselineMetricsStore.shared.beginLaunch()
        let apiSession: URLSession
        #if DEBUG
        if UITestVideoDetailNetworkFixture.isEnabled {
            apiSession = UITestVideoDetailNetworkFixture.makeSession()
        } else {
            apiSession = BiliURLSessionFactory.makeAPISession(delegate: networkMetricsRecorder)
        }
        #else
        apiSession = BiliURLSessionFactory.makeAPISession(delegate: networkMetricsRecorder)
        #endif
        let api = BiliAPIClient(
            session: apiSession,
            sessionStore: sessionStore,
            libraryStore: libraryStore,
            homeRecommendDiagnosticsStore: homeRecommendDiagnosticsStore
        )
        self.api = api
        self.accountMessageService = AccountMessageService(sessionStore: sessionStore, api: api)
        self.sponsorBlockService = SponsorBlockService()
        sessionStore.$playbackCredentialVersion
            .dropFirst()
            .sink { [weak self] _ in
                HomeFeedSnapshotStorage.shared.clear()
                Task {
                    await PlayURLCache.shared.invalidateForLoginStateChange()
                    await VideoPreloadCenter.shared.clearPlayURLCache()
                    await self?.api.resetPlaybackAuthorizationState()
                    await self?.api.resetHomeRecommendState()
                    self?.homeRecommendDiagnosticsStore.reset()
                    HomeRecommendFeedbackCenter.shared.reset()
                }
            }
            .store(in: &sessionCancellables)
        Publishers.CombineLatest(
            sessionStore.$playbackAccountCredentialVersion,
            libraryStore.$multiAccountEnabled
        )
            .removeDuplicates { lhs, rhs in
                lhs.0 == rhs.0 && lhs.1 == rhs.1
            }
            .dropFirst()
            .sink { [weak self] _ in
                Task {
                    await PlayURLCache.shared.invalidateForLoginStateChange()
                    await VideoPreloadCenter.shared.clearPlayURLCache()
                    await self?.api.resetPlaybackAuthorizationState()
                }
            }
            .store(in: &sessionCancellables)
        libraryStore.$playbackStreamSourcePreference
            .removeDuplicates()
            .dropFirst()
            .sink { _ in
                Task {
                    await PlayURLCache.shared.clearMemoryCache()
                    await VideoPreloadCenter.shared.clearPlayURLCache()
                }
            }
            .store(in: &sessionCancellables)
        NotificationCenter.default.publisher(for: .biliPlaybackNetworkClassDidChange)
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handlePlaybackNetworkClassChange()
                }
            }
            .store(in: &sessionCancellables)
        NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)
            .sink { [weak self] _ in
                HomeFeedSnapshotStorage.shared.flushPendingSaves()
                StageOneBaselineMetricsStore.shared.flushPendingSaves()
                HomeRecommendFeedbackCenter.shared.flushPendingSaves()
                self?.homeRecommendDiagnosticsStore.flushPendingSaves()
            }
            .store(in: &sessionCancellables)
        NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleAppDidBecomeActive()
                }
            }
            .store(in: &sessionCancellables)
    }

    deinit {
        startupWarmupTask?.cancel()
        startupMaintenanceTask?.cancel()
    }

    func refreshPlaybackCDNProbeIfNeeded() {
        PlaybackCDNProbeCoordinator.shared.refreshIfNeeded(libraryStore: libraryStore)
    }

    func refreshPlaybackCDNProbeOnAppActivationIfNeeded() {
        PlaybackCDNProbeCoordinator.shared.refreshOnAppActivationIfNeeded(libraryStore: libraryStore)
    }

    func scheduleStartupWorkIfNeeded() {
        guard !hasScheduledStartupWork else { return }
        hasScheduledStartupWork = true
        StageOneBaselineMetricsStore.shared.markStartupWarmupStarted()

        let api = api
        let dynamicFeedIdentityKey = sessionStore.accountCacheIdentityKey(
            for: .dynamicFeed,
            multiAccountEnabled: libraryStore.multiAccountEnabled
        )
        let shouldPrewarmDynamicFeed = sessionStore.isLoggedIn
        startupWarmupTask = Task(priority: .utility) {
            await api.prewarmStartupResources()
            guard !Task.isCancelled else { return }
            if shouldPrewarmDynamicFeed {
                await Self.waitForColdStartForegroundWindowIfNeeded(initialGraceNanoseconds: 250_000_000)
                guard !Task.isCancelled else { return }
                await DynamicFeedWarmCache.shared.prewarm(
                    api: api,
                    identityKey: dynamicFeedIdentityKey
                )
            }
            StageOneBaselineMetricsStore.shared.markStartupWarmupFinished()
        }

        startupMaintenanceTask = Task(priority: .utility) { @MainActor [weak self] in
            await Self.waitForColdStartForegroundWindowIfNeeded(initialGraceNanoseconds: 350_000_000)
            guard !Task.isCancelled, let self else { return }
            await RemoteImageCache.shared.applyAdaptiveBudget()
            await ResourceCacheCenter.enforceConfiguredLimit()
            await Task.detached(priority: .utility) {
                ZoomyTemporaryMediaMaintenance.cleanupTemporaryFiles()
            }.value
            await PlayerDiagnosticsFileWriter.shared.performStartupMaintenance()
            guard !Task.isCancelled else { return }
            self.refreshPlaybackCDNProbeOnAppActivationIfNeeded()
            self.hasCompletedStartupMaintenance = true
        }
    }

    private nonisolated static func waitForColdStartForegroundWindowIfNeeded(
        initialGraceNanoseconds: UInt64
    ) async {
        if initialGraceNanoseconds > 0 {
            try? await Task.sleep(nanoseconds: initialGraceNanoseconds)
        }
        guard !Task.isCancelled else { return }
        let foregroundDelay = await ResourceLoadingForegroundPriorityGate.shared
            .backgroundDelayNanoseconds(for: .home)
        if foregroundDelay > 0 {
            try? await Task.sleep(nanoseconds: foregroundDelay)
        }
    }

    private func handleAppDidBecomeActive() {
        guard hasCompletedStartupMaintenance else {
            scheduleStartupWorkIfNeeded()
            return
        }
        refreshPlaybackCDNProbeOnAppActivationIfNeeded()
    }

    private func handlePlaybackNetworkClassChange() {
        playbackNetworkRefreshCoordinator.submit { [weak self] in
            self?.refreshForPlaybackNetworkClassChange()
        }
    }

    private func refreshForPlaybackNetworkClassChange() {
        StageOneBaselineMetricsStore.shared.recordNetworkRefreshBatch()
        libraryStore.syncPlaybackCDNProbeSnapshotForCurrentContext()
        Task(priority: .utility) { [libraryStore] in
            await RemoteImageCache.shared.refreshNetworkSessionForPathChange()
            BiliPlaybackNetworkSessionPool.shared.refreshForNetworkPathChange()
            PlaybackRangeStreamingSessionCoordinator.refreshForNetworkPathChange()
            PlaybackCDNProbeCoordinator.shared.refreshIfNeeded(libraryStore: libraryStore)
        }
    }

}

@MainActor
final class PlaybackNetworkRefreshCoordinator {
    private let stabilizationDelay: Duration
    private let debouncer = TaskDebouncer()

    init(stabilizationDelay: Duration = .seconds(1)) {
        self.stabilizationDelay = stabilizationDelay
    }

    func submit(refresh: @escaping @MainActor () -> Void) {
        debouncer.schedule(delay: stabilizationDelay) {
            refresh()
        }
    }
}
