import Combine
import Foundation
import UIKit

@MainActor final class AppDependencies: ObservableObject {
    let sessionStore: SessionStore
    let libraryStore: LibraryStore
    let homeRecommendDiagnosticsStore: HomeRecommendDiagnosticsStore
    let api: BiliAPIClient
    let accountMessageService: AccountMessageService
    let sponsorBlockService: SponsorBlockService
    let appUpdateStore: AppUpdateStore
    private let networkMetricsRecorder: BiliNetworkMetricsRecorder
    private var sessionCancellables = Set<AnyCancellable>()
    private var hasScheduledStartupWork = false
    private var hasCompletedStartupMaintenance = false
    private var earlyHomeRecommendPrefetchTask, networkPreconnectTask, startupWarmupTask, startupMaintenanceTask: Task<Void, Never>?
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
            apiSession =
                UITestVideoDetailNetworkFixture.isEnabled
                ? UITestVideoDetailNetworkFixture.makeSession()
                : BiliURLSessionFactory.makeAPISession(delegate: networkMetricsRecorder)
        #else
            apiSession = BiliURLSessionFactory.makeAPISession(delegate: networkMetricsRecorder)
        #endif
        let api = BiliAPIClient(
            session: apiSession, sessionStore: sessionStore, libraryStore: libraryStore,
            homeRecommendDiagnosticsStore: homeRecommendDiagnosticsStore)
        self.api = api
        self.accountMessageService = AccountMessageService(sessionStore: sessionStore, api: api)
        self.sponsorBlockService = SponsorBlockService.shared
        self.appUpdateStore = AppUpdateStore()
        sessionStore.$playbackCredentialVersion.dropFirst().sink { [weak self] _ in
            HomeFeedSnapshotStorage.shared.clear()
            Task {
                await PlayURLCache.shared.invalidateForLoginStateChange()
                await VideoPreloadCenter.shared.clearPlayURLCache()
                await self?.api.resetPlaybackAuthorizationState()
                await self?.api.resetHomeRecommendState()
                self?.homeRecommendDiagnosticsStore.reset()
                HomeRecommendFeedbackCenter.shared.reset()
                if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
                    await self?.api.ensureRiskControlSessionReady(force: false)
                }
            }
        }.store(in: &sessionCancellables)
        Publishers.CombineLatest(sessionStore.$playbackAccountCredentialVersion, libraryStore.$multiAccountEnabled)
            .removeDuplicates { $0.0 == $1.0 && $0.1 == $1.1 }.dropFirst().sink { [weak self] _ in
                Task {
                    await PlayURLCache.shared.invalidateForLoginStateChange()
                    await VideoPreloadCenter.shared.clearPlayURLCache()
                    await self?.api.resetPlaybackAuthorizationState()
                }
            }.store(in: &sessionCancellables)
        libraryStore.$playbackStreamSourcePreference.removeDuplicates().dropFirst().sink { _ in
            Task {
                await PlayURLCache.shared.clearMemoryCache()
                await VideoPreloadCenter.shared.clearPlayURLCache()
            }
        }.store(in: &sessionCancellables)
        libraryStore.$anonymous1080PEnabled.removeDuplicates().dropFirst().sink { [weak self] _ in
            VideoPlaybackStandbyPool.shared.clear(reason: "anonymous1080PChanged")
            Task {
                await PlayURLCache.shared.clearMemoryCache()
                await VideoPreloadCenter.shared.clearPlayURLCache()
                await self?.api.resetPlaybackAuthorizationState()
            }
        }.store(in: &sessionCancellables)
        NotificationCenter.default.publisher(for: .biliPlaybackNetworkClassDidChange).sink { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.playbackNetworkRefreshCoordinator.submit { [weak self] in
                    self?.refreshForPlaybackNetworkClassChange()
                }
            }
        }.store(in: &sessionCancellables)
        NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification).sink { [weak self] _ in
            HomeFeedSnapshotStorage.shared.flushPendingSaves()
            self?.libraryStore.flushPendingPersistenceForBackground()
            StageOneBaselineMetricsStore.shared.flushPendingSaves()
            HomeRecommendFeedbackCenter.shared.flushPendingSaves()
            self?.homeRecommendDiagnosticsStore.flushPendingSaves()
            PlayerPerformanceStore.shared.flushPendingPersistenceForBackground()
            VideoPlaybackStandbyPool.shared.clear(reason: "background")
            VideoDetailLaunchPreheater.shared.clear(reason: "background")
            LiveRoomPreloadCenter.shared.reset()
            LocalHLSBridge.handleAppDidEnterBackground()
            StabilityDiagnosticsCoordinator.shared.handleDidEnterBackground()
            Task(priority: .utility) {
                await PlayerDiagnosticsFileWriter.shared.flushNow()
                await LocalHLSBridge.flushSourcePreferencesForBackground()
            }
        }.store(in: &sessionCancellables)
        NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification).sink { _ in
            LocalHLSBridge.handleAppWillEnterForeground()
            StabilityDiagnosticsCoordinator.shared.handleWillEnterForeground()
        }.store(in: &sessionCancellables)
        NotificationCenter.default.publisher(for: UIApplication.willTerminateNotification).sink { _ in
            StabilityDiagnosticsCoordinator.shared.handleWillTerminate()
        }.store(in: &sessionCancellables)
        NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange).sink { _ in
            Task(priority: .utility) { await RemoteImageCache.shared.applyAdaptiveBudget() }
        }.store(in: &sessionCancellables)
        NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification).sink { _ in
            Task(priority: .utility) { await RemoteImageCache.shared.applyAdaptiveBudget() }
        }.store(in: &sessionCancellables)
        NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification).sink { _ in
            StabilityDiagnosticsCoordinator.shared.handleMemoryWarning()
            VideoPlaybackStandbyPool.shared.clear(reason: "memoryWarning")
            VideoDetailLaunchPreheater.shared.clear(reason: "memoryWarning")
            LiveRoomPreloadCenter.shared.reset()
            RemoteImageDisplayMemoryCache.shared.clear()
            BiliEmoteMemoryCache.clear()
            Task(priority: .utility) {
                await ResourceCacheCenter.evictMemoryCachesForPressure()
            }
        }.store(in: &sessionCancellables)
        NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification).sink { [weak self] _ in
            Task { @MainActor [weak self] in self?.handleAppDidBecomeActive() }
        }.store(in: &sessionCancellables)
        #if DEBUG
            let hasUITestFixture = UITestFixtureScenario.current != nil
        #else
            let hasUITestFixture = false
        #endif
        if !hasUITestFixture,
            Self.shouldRunEarlyHomeRecommendPrefetch(
                feedSource: libraryStore.homeRecommendFeedSourcePreference,
                guestModeEnabled: libraryStore.guestModeEnabled)
        {
            earlyHomeRecommendPrefetchTask = Task(priority: .userInitiated) { await api.prewarmInitialRecommendFeed() }
        }
        if !hasUITestFixture,
            ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil
        {
            let feedSource = libraryStore.homeRecommendFeedSourcePreference
            LocalHLSBridge.prewarmSharedProxyListener()
            networkPreconnectTask = Task(priority: .userInitiated) {
                async let imageWarm: Void = RemoteImageCache.shared.preconnectImageHost()
                async let apiWarm: Void = api.preconnectCoreHosts(feedSource: feedSource)
                async let mediaWarm: Void = LocalHLSBridge.preconnectPreferredMediaHosts()
                _ = await (imageWarm, apiWarm, mediaWarm)
            }
        }
    }
    deinit {
        earlyHomeRecommendPrefetchTask?.cancel()
        networkPreconnectTask?.cancel()
        startupWarmupTask?.cancel()
        startupMaintenanceTask?.cancel()
    }
    nonisolated static func needsImmediateWBIWarmup(for feedSource: HomeRecommendFeedSourcePreference) -> Bool {
        feedSource.usesWebWBIRecommendEndpoint
    }
    nonisolated static func shouldRunEarlyHomeRecommendPrefetch(
        feedSource: HomeRecommendFeedSourcePreference, guestModeEnabled: Bool,
        arguments: [String] = ProcessInfo.processInfo.arguments,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Bool {
        if environment["XCTestConfigurationFilePath"] != nil { return false }
        if ["--start-detail", "--start-live-room", "--start-uploader-mid", "--ui-test-fixture"].contains(
            where: arguments.contains)
        {
            return false
        }
        if let tabIndex = arguments.firstIndex(of: "--start-tab"),
            arguments.indices.contains(arguments.index(after: tabIndex))
        {
            let value = arguments[arguments.index(after: tabIndex)].trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            if !value.isEmpty && value != "home" { return false }
        }
        return !(feedSource.usesWebWBIRecommendEndpoint && guestModeEnabled)
    }
    func refreshPlaybackCDNProbeOnAppActivationIfNeeded() {
        PlaybackCDNProbeCoordinator.shared.refreshOnAppActivationIfNeeded(libraryStore: libraryStore)
    }
    func scheduleStartupWorkIfNeeded() {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil, !hasScheduledStartupWork else {
            return
        }
        hasScheduledStartupWork = true
        StageOneBaselineMetricsStore.shared.markStartupWarmupStarted()
        let api = api
        let dynamicFeedIdentityKey = sessionStore.accountCacheIdentityKey(
            for: .dynamicFeed, multiAccountEnabled: libraryStore.multiAccountEnabled)
        let shouldPrewarmDynamicFeed = sessionStore.isLoggedIn
        let needsImmediateWBIWarmup = Self.needsImmediateWBIWarmup(for: libraryStore.homeRecommendFeedSourcePreference)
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
                await DynamicFeedWarmCache.shared.prewarm(api: api, identityKey: dynamicFeedIdentityKey)
            }
            StageOneBaselineMetricsStore.shared.markStartupWarmupFinished()
        }
        startupMaintenanceTask = Task(priority: .utility) { @MainActor [weak self] in
            await Self.waitForColdStartForegroundWindowIfNeeded(initialGraceNanoseconds: 350_000_000)
            guard !Task.isCancelled, let self else { return }
            PlaybackURLPreferenceStore.shared.prewarmAsync()
            _ = await Task.detached(priority: .utility) { await HLSSourcePreferenceCache.shared.prewarm() }.value
            await RemoteImageCache.shared.applyAdaptiveBudget()
            await RemoteImageCache.shared.cleanupLegacyImageURLCacheIfNeeded()
            await ResourceCacheCenter.enforceConfiguredLimit()
            _ = await Task.detached(priority: .utility) { ZoomyTemporaryMediaMaintenance.cleanupTemporaryFiles() }.value
            await PlayerDiagnosticsFileWriter.shared.performStartupMaintenance()
            guard !Task.isCancelled else { return }
            self.refreshPlaybackCDNProbeOnAppActivationIfNeeded()
            self.hasCompletedStartupMaintenance = true
            await self.appUpdateStore.checkForUpdatesIfNeededOnLaunch()
        }
    }
    private nonisolated static func waitForColdStartForegroundWindowIfNeeded(initialGraceNanoseconds: UInt64) async {
        if initialGraceNanoseconds > 0 { try? await Task.sleep(nanoseconds: initialGraceNanoseconds) }
        guard !Task.isCancelled else { return }
        let foregroundDelay = await ResourceLoadingForegroundPriorityGate.shared.backgroundDelayNanoseconds(for: .home)
        if foregroundDelay > 0 { try? await Task.sleep(nanoseconds: foregroundDelay) }
    }
    private func handleAppDidBecomeActive() {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        if hasCompletedStartupMaintenance {
            refreshPlaybackCDNProbeOnAppActivationIfNeeded()
            let api = api
            let feedSource = libraryStore.homeRecommendFeedSourcePreference
            Task(priority: .utility) {
                async let imageWarm: Void = RemoteImageCache.shared.preconnectImageHost()
                async let apiWarm: Void = api.preconnectCoreHosts(feedSource: feedSource)
                async let mediaWarm: Void = LocalHLSBridge.preconnectPreferredMediaHosts()
                _ = await (imageWarm, apiWarm, mediaWarm)
            }
        } else {
            scheduleStartupWorkIfNeeded()
        }
    }
    private func refreshForPlaybackNetworkClassChange() {
        StageOneBaselineMetricsStore.shared.recordNetworkRefreshBatch()
        libraryStore.syncPlaybackCDNProbeSnapshotForCurrentContext()
        let api = api
        let feedSource = libraryStore.homeRecommendFeedSourcePreference
        Task(priority: .utility) { [libraryStore] in
            await RemoteImageCache.shared.refreshNetworkSessionForPathChange()
            BiliPlaybackNetworkSessionPool.shared.refreshForNetworkPathChange()
            PlaybackRangeStreamingSessionCoordinator.refreshForNetworkPathChange()
            LocalHLSBridge.markSharedProxyNeedsLivenessProbe()
            PlaybackCDNProbeCoordinator.shared.refreshIfNeeded(libraryStore: libraryStore)
            guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
            await BiliNetworkPreconnectCoordinator.shared.reset()
            async let imageWarm: Void = RemoteImageCache.shared.preconnectImageHost(force: true)
            async let apiWarm: Void = api.preconnectCoreHosts(feedSource: feedSource, force: true)
            async let mediaWarm: Void = LocalHLSBridge.preconnectPreferredMediaHosts(force: true)
            _ = await (imageWarm, apiWarm, mediaWarm)
        }
    }
}

@MainActor final class PlaybackNetworkRefreshCoordinator {
    private let stabilizationDelay: Duration
    private let debouncer = TaskDebouncer()
    init(stabilizationDelay: Duration = .seconds(1)) { self.stabilizationDelay = stabilizationDelay }
    func submit(refresh: @escaping @MainActor () -> Void) {
        debouncer.schedule(delay: stabilizationDelay) { refresh() }
    }
}
