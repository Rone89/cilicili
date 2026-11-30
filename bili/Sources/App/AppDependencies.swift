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
    private var earlyHomeRecommendPrefetchTask: Task<Void, Never>?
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
        beginEarlyHomeRecommendPrefetchIfEligible()
    }

    deinit {
        earlyHomeRecommendPrefetchTask?.cancel()
        startupWarmupTask?.cancel()
        startupMaintenanceTask?.cancel()
    }

    nonisolated static func needsImmediateWBIWarmup(
        for feedSource: HomeRecommendFeedSourcePreference
    ) -> Bool {
        feedSource == .web
    }

    nonisolated static func shouldRunEarlyHomeRecommendPrefetch(
        feedSource: HomeRecommendFeedSourcePreference,
        guestModeEnabled: Bool,
        arguments: [String] = ProcessInfo.processInfo.arguments,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Bool {
        if environment["XCTestConfigurationFilePath"] != nil {
            return false
        }
        if arguments.contains("--start-detail")
            || arguments.contains("--start-live-room")
            || arguments.contains("--start-uploader-mid")
            || arguments.contains("--ui-test-fixture")
        {
            return false
        }
        if let tabIndex = arguments.firstIndex(of: "--start-tab"),
           arguments.indices.contains(arguments.index(after: tabIndex)) {
            let value = arguments[arguments.index(after: tabIndex)]
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            if !value.isEmpty && value != "home" {
                return false
            }
        }
        if feedSource == .web && guestModeEnabled {
            return false
        }
        return true
    }

    private func beginEarlyHomeRecommendPrefetchIfEligible() {
        guard UITestFixtureScenario.current == nil,
              Self.shouldRunEarlyHomeRecommendPrefetch(
                  feedSource: libraryStore.homeRecommendFeedSourcePreference,
                  guestModeEnabled: libraryStore.guestModeEnabled
              )
        else { return }
        let api = api
        earlyHomeRecommendPrefetchTask = Task(priority: .userInitiated) {
            await api.prewarmInitialRecommendFeed()
        }
    }

    func refreshPlaybackCDNProbeIfNeeded() {
        PlaybackCDNProbeCoordinator.shared.refreshIfNeeded(libraryStore: libraryStore)
    }

    func refreshPlaybackCDNProbeOnAppActivationIfNeeded() {
        PlaybackCDNProbeCoordinator.shared.refreshOnAppActivationIfNeeded(libraryStore: libraryStore)
    }

    func scheduleStartupWorkIfNeeded() {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        guard !hasScheduledStartupWork else { return }
        hasScheduledStartupWork = true
        StageOneBaselineMetricsStore.shared.markStartupWarmupStarted()

        let api = api
        let dynamicFeedIdentityKey = sessionStore.accountCacheIdentityKey(
            for: .dynamicFeed,
            multiAccountEnabled: libraryStore.multiAccountEnabled
        )
        let shouldPrewarmDynamicFeed = sessionStore.isLoggedIn
        let needsImmediateWBIWarmup = Self.needsImmediateWBIWarmup(
            for: libraryStore.homeRecommendFeedSourcePreference
        )
        startupWarmupTask = Task(priority: .utility) {
            if needsImmediateWBIWarmup {
                await api.prewarmStartupResources()
                guard !Task.isCancelled else { return }
            }
            await Self.waitForColdStartForegroundWindowIfNeeded(initialGraceNanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            if !needsImmediateWBIWarmup {
                await api.prewarmStartupResources()
                guard !Task.isCancelled else { return }
            }
            if shouldPrewarmDynamicFeed {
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
            _ = await Task.detached(priority: .utility) {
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
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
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
