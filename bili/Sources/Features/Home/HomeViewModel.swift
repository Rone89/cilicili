import Combine
import Foundation
import SwiftUI
import UIKit

private enum RecommendationUndoRecord {
    case feedback(
        video: VideoItem, metadata: HomeRecommendationFeedbackMetadata, kind: RecommendationFeedbackKind,
        reason: RecommendationFeedbackReason, appliedSoftFilter: RecommendationFeedbackSoftFilterTarget?,
        removedFeedEntries: [(index: Int, video: VideoItem)], removedRetainedEntries: [(index: Int, video: VideoItem)],
        markerBeforeFeedRemoval: Int?, markerBeforeRetainedRemoval: Int?, accountIdentity: String)
    case fallbackDislike(
        video: VideoItem, aid: Int, feedIndex: Int?, retainedIndex: Int?, markerBeforeFeedRemoval: Int?,
        markerBeforeRetainedRemoval: Int?, accountIdentity: String)
    case localHide(
        video: VideoItem, feedIndex: Int?, retainedIndex: Int?, markerBeforeFeedRemoval: Int?,
        markerBeforeRetainedRemoval: Int?, accountIdentity: String)
    case blockUP(
        owner: VideoOwner, synchronizedRemoteBlock: Bool, expectedAccountMID: Int?,
        removedFeedEntries: [(index: Int, video: VideoItem)], removedRetainedEntries: [(index: Int, video: VideoItem)],
        markerBeforeFeedRemoval: Int?, markerBeforeRetainedRemoval: Int?)
}

@MainActor final class HomeViewModel: ObservableObject {
    @Published private(set) var videos: [VideoItem] = []
    private(set) var videoCells: [HomeVideoCellModel] = []
    private(set) var feedMutationRevision: Int = 0
    @Published private(set) var lastSeenMarkerIndex: Int?
    @Published var state: LoadingState = .loading
    @Published var mode: HomeFeedMode = .recommend
    @Published var isRefreshing = false
    @Published var isUserRefreshing = false
    @Published private(set) var isBackgroundColdStartRefreshing = false
    @Published private(set) var pendingColdStartFreshVideos: [VideoItem] = []
    @Published var recommendationFeedbackNotice: HomeRecommendationFeedbackNotice?
    @Published private(set) var loadMoreErrorMessage: String?
    @Published private(set) var canUndoRecommendationFeedback = false
    @Published private(set) var isSubmittingRecommendationFeedback = false
    static let userRefreshRecommendationCount = 10
    nonisolated static let paginationPrefetchWindow = FeedPaginationWindow(6)
    private static let metadataHydrationLookaheadBehind = 2
    private static let metadataHydrationLookaheadAhead = 12
    private static let maxMetadataHydrationAttemptsPerVideo = 2
    var isDisplayingColdStartSnapshot = false
    var hasUserScrolledDuringColdStartRefresh = false
    var hiddenRecommendationIDs = Set<String>()
    var softHiddenUploaderMIDs = Set<Int64>()
    var softHiddenRegionIDs = Set<Int>()
    let libraryStore: LibraryStore
    let sessionStore: SessionStore
    var requestRevision = 0
    private(set) var loadAdmission = FeedLoadAdmission()
    var lastUserRefreshDate: Date?
    var modeSwitchRefreshPending = false
    var retainedRecommendVideos = [VideoItem]()
    var retainedRecommendLastSeenMarkerIndex: Int?
    let pageCoordinator: HomeFeedPageCoordinator
    let snapshotCoordinator: HomeFeedSnapshotCoordinator
    let mediaPreloadCoordinator: HomeFeedMediaPreloadCoordinator
    var cellStore = HomeFeedCellStore()
    private(set) var recommendMetadataHydrationTasks: [UUID: Task<Void, Never>] = [:]
    private var recommendMetadataHydratingIDs = Set<String>()
    private var recommendMetadataHydrationAttemptCounts: [String: Int] = [:]
    private var recommendContextCancellable: AnyCancellable?
    private var recommendationFilterCancellable: AnyCancellable?
    private var negativeFeedbackRevisionCancellable: AnyCancellable?
    private struct RecommendContextKey: Equatable {
        let guestModeEnabled: Bool
        let feedSource: HomeRecommendFeedSourcePreference
        let sessdata: String?
        let accessKey: String?
        let multiAccountEnabled: Bool
        let recommendAccountCredentialVersion: Int
    }
    private var activeRecommendationUndo: RecommendationUndoRecord?
    init(
        api: BiliAPIClient, libraryStore: LibraryStore, sessionStore: SessionStore,
        initialMode: HomeFeedMode = .recommend,
        snapshotStorage: any HomeFeedSnapshotStoring = HomeFeedSnapshotStorage.shared
    ) {
        self.libraryStore = libraryStore
        self.sessionStore = sessionStore
        pageCoordinator = HomeFeedPageCoordinator(api: api, libraryStore: libraryStore)
        snapshotCoordinator = HomeFeedSnapshotCoordinator(
            libraryStore: libraryStore, sessionStore: sessionStore, storage: snapshotStorage)
        mediaPreloadCoordinator = HomeFeedMediaPreloadCoordinator(api: api, libraryStore: libraryStore)
        mode = initialMode
        reloadPersistedNegativeFeedbackState()
        let primaryContext = Publishers.CombineLatest4(
            libraryStore.$guestModeEnabled,
            libraryStore.$homeRecommendFeedSourcePreference,
            sessionStore.$sessdata,
            sessionStore.$accessKey)
        let accountContext = Publishers.CombineLatest(
            libraryStore.$multiAccountEnabled,
            sessionStore.$recommendAccountCredentialVersion)
        recommendContextCancellable = primaryContext
            .combineLatest(accountContext)
            .map { primary, account in
                RecommendContextKey(
                    guestModeEnabled: primary.0,
                    feedSource: primary.1,
                    sessdata: primary.2,
                    accessKey: primary.3,
                    multiAccountEnabled: account.0,
                    recommendAccountCredentialVersion: account.1)
            }
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in
                guard let self else { return }
                Task { await self.reloadForRecommendContextChange() }
            }
        negativeFeedbackRevisionCancellable = libraryStore.homeNegativeFeedbackRevisionPublisher.dropFirst().sink {
            [weak self] _ in
            guard let self else { return }
            self.reloadPersistedNegativeFeedbackState()
        }
        recommendationFilterCancellable = libraryStore.$blockedHomeRecommendationUPMIDs.dropFirst().sink {
            [weak self] blocked in
            guard let self else { return }
            self.retainedRecommendLastSeenMarkerIndex = self.retainedRecommendLastSeenMarkerIndex.map { index in
                HomeRecommendationFeedbackPolicy.filtered(
                    Array(self.retainedRecommendVideos.prefix(index)), blockedMIDs: blocked
                ).count
            }
            self.retainedRecommendVideos = HomeRecommendationFeedbackPolicy.filtered(
                self.retainedRecommendVideos, blockedMIDs: blocked)
            if !self.pendingColdStartFreshVideos.isEmpty {
                self.pendingColdStartFreshVideos = HomeRecommendationFeedbackPolicy.filtered(
                    self.pendingColdStartFreshVideos, blockedMIDs: blocked)
            }
            if self.mode == .recommend {
                self.pruneRecommendationFeed {
                    HomeRecommendationFeedbackPolicy.filtered([$0], blockedMIDs: blocked).isEmpty
                }
            }
        }
    }
    deinit { recommendMetadataHydrationTasks.values.forEach { $0.cancel() } }
    var canSubmitRecommendationFeedback: Bool {
        guard !libraryStore.guestModeEnabled else { return false }
        let account = sessionStore.credentialSnapshot(
            for: .recommend, multiAccountEnabled: libraryStore.multiAccountEnabled)
        return account.accessKey?.isEmpty == false
    }
    var currentRecommendAccountIdentity: String {
        sessionStore.recommendCacheIdentityKey(
            guestModeEnabled: libraryStore.guestModeEnabled,
            multiAccountEnabled: libraryStore.multiAccountEnabled)
    }
    var canSynchronizeRecommendationBlock: Bool {
        let account = sessionStore.credentialSnapshot(for: .main, multiAccountEnabled: libraryStore.multiAccountEnabled)
        return (account.isLoggedIn && account.csrfToken?.isEmpty == false) || account.accessKey?.isEmpty == false
    }
    var pendingColdStartFreshCount: Int { pendingColdStartFreshVideos.count }
    func updateFeed(_ incomingVideos: [VideoItem]) {
        let newVideos = filteredIncomingVideos(incomingVideos, for: mode)
        videoCells = cellStore.update(with: newVideos)
        feedMutationRevision &+= 1
        videos = newVideos
        if !newVideos.isEmpty { StageOneBaselineMetricsStore.shared.markHomeFirstData() }
    }
    func filteredIncomingVideos(_ incomingVideos: [VideoItem], for targetMode: HomeFeedMode) -> [VideoItem] {
        guard targetMode == .recommend else { return incomingVideos }
        return HomeRecommendationFeedbackPolicy.filtered(
            incomingVideos, blockedMIDs: libraryStore.blockedHomeRecommendationUPMIDs,
            softHiddenUPMIDs: softHiddenUploaderMIDs, softHiddenRegionIDs: softHiddenRegionIDs
        ).filter { !hiddenRecommendationIDs.contains($0.id) }
    }
    private func reloadPersistedNegativeFeedbackState() {
        let identity = currentRecommendAccountIdentity
        hiddenRecommendationIDs = libraryStore.hiddenHomeRecommendationIDs(for: identity)
        let soft = libraryStore.softHiddenHomeRecommendationFilters(for: identity)
        softHiddenUploaderMIDs = soft.uploaderMIDs
        softHiddenRegionIDs = soft.regionIDs
    }
    func updateLastSeenMarkerIndex(_ index: Int?) {
        lastSeenMarkerIndex = (index != nil && index! > 0 && index! < videos.count) ? index : nil
    }
    private func recordGuestExposureIfNeeded(_ items: [VideoItem]) {
        if pageCoordinator.usesGuestRecommendDiversity(for: mode) {
            HomeGuestRecommendState.recordExposure(Array(items.prefix(80)))
        }
    }
    func loadInitial() async {
        guard videos.isEmpty else { return }
        let requestedMode = mode
        let token = loadAdmission.supersedeAndAdmit(.initial)
        requestRevision = token.generation
        var loadSucceeded = false
        cancelRecommendMetadataHydrationTasks()
        clearColdStartPendingState()
        loadMoreErrorMessage = nil
        updateLastSeenMarkerIndex(nil)
        updateFeed([])
        pageCoordinator.resetCursor(for: requestedMode)
        setBackgroundColdStartRefreshing(true)
        isRefreshing = true
        state = .loading
        defer {
            loadAdmission.finish(token, succeeded: loadSucceeded)
            if loadAdmission.isCurrent(token) {
                setBackgroundColdStartRefreshing(false)
                isRefreshing = false
            }
        }
        await ResourceLoadingForegroundPriorityGate.shared.beginFirstScreenPriorityWindow(for: .home)
        guard loadAdmission.isCurrent(token), mode == requestedMode, !Task.isCancelled else { return }
        do {
            let refreshed = try await pageCoordinator.fetchFreshPage(
                for: requestedMode, replacing: [], minimumFreshCount: nil, maximumFreshCount: nil)
            guard loadAdmission.isCurrent(token), mode == requestedMode, !Task.isCancelled else { return }
            let filteredFresh = filteredIncomingVideos(refreshed, for: requestedMode)
            guard !filteredFresh.isEmpty else {
                state = .failed("暂无内容")
                return
            }
            clearColdStartPendingState()
            replaceVideos(filteredFresh, previousVideos: [], preservingExistingRecommendations: false)
            snapshotCoordinator.save(videos: videos, mode: requestedMode, lastSeenMarkerIndex: lastSeenMarkerIndex)
            state = .loaded
            loadSucceeded = true
        } catch {
            guard loadAdmission.isCurrent(token), mode == requestedMode, !Task.isCancelled else { return }
            state = .failed(error.localizedDescription)
        }
    }
    func refresh(
        resetCursor shouldResetCursor: Bool = false,
        preservingExistingRecommendations shouldPreserveExistingRecommendations: Bool = false
    ) async {
        let preservesExisting = shouldPreserveExistingRecommendations && mode == .recommend
        let previousVideos = videos
        let previousMarker = lastSeenMarkerIndex
        let previousIDs = previousVideos.map(\.id)
        let token = loadAdmission.supersedeAndAdmit(.refresh)
        requestRevision = token.generation
        var refreshSucceeded = false
        cancelRecommendMetadataHydrationTasks()
        clearColdStartPendingState()
        loadMoreErrorMessage = nil
        isRefreshing = true
        state = .loading
        defer {
            loadAdmission.finish(token, succeeded: refreshSucceeded)
            if loadAdmission.isCurrent(token) { isRefreshing = false }
        }
        if shouldResetCursor {
            pageCoordinator.resetCursor(for: mode)
        } else {
            pageCoordinator.advanceRefreshCursor(for: mode)
        }
        do {
            let refreshLimit = preservesExisting ? Self.userRefreshRecommendationCount : nil
            let refreshed = try await pageCoordinator.fetchFreshPage(
                for: mode, replacing: previousIDs, minimumFreshCount: refreshLimit, maximumFreshCount: refreshLimit)
            guard loadAdmission.isCurrent(token) else { return }
            guard !refreshed.isEmpty else {
                if previousVideos.isEmpty { await restoreCachedVideosIfAvailable() }
                guard loadAdmission.isCurrent(token), !Task.isCancelled else { return }
                state = videos.isEmpty ? .failed("暂无内容") : .loaded
                refreshSucceeded = !videos.isEmpty
                return
            }
            replaceVideos(
                refreshed, previousVideos: previousVideos, preservingExistingRecommendations: preservesExisting)
            snapshotCoordinator.save(videos: videos, mode: mode, lastSeenMarkerIndex: lastSeenMarkerIndex)
            state = .loaded
            refreshSucceeded = true
        } catch {
            guard loadAdmission.isCurrent(token) else { return }
            if preservesExisting, !previousVideos.isEmpty {
                updateFeed(previousVideos)
                updateLastSeenMarkerIndex(previousMarker)
                state = .loaded
                return
            }
            if videos.isEmpty { await restoreCachedVideosIfAvailable() }
            guard loadAdmission.isCurrent(token), !Task.isCancelled else { return }
            state = videos.isEmpty ? .failed(error.localizedDescription) : .loaded
        }
    }
    func refreshFromUserPull() async {
        let isModeSwitch = modeSwitchRefreshPending
        modeSwitchRefreshPending = false
        guard isModeSwitch || !isRefreshing else { return }
        if !isModeSwitch {
            let now = Date()
            if let lastUserRefreshDate, now.timeIntervalSince(lastUserRefreshDate) < 0.35 { return }
            lastUserRefreshDate = now
        }
        isUserRefreshing = true
        defer { isUserRefreshing = false }
        if isModeSwitch {
            await refresh(resetCursor: true)
        } else {
            await refresh(preservingExistingRecommendations: true)
        }
    }
    func switchMode(_ newMode: HomeFeedMode, using nativeRefreshAction: RefreshAction? = nil) async {
        guard mode != newMode else { return }
        requestRevision = loadAdmission.supersede()
        let revision = requestRevision
        cancelRecommendMetadataHydrationTasks()
        clearColdStartPendingState()
        loadMoreErrorMessage = nil
        let previousMode = mode
        if previousMode == .recommend, !videos.isEmpty {
            retainedRecommendVideos = videos
            retainedRecommendLastSeenMarkerIndex = lastSeenMarkerIndex
        }
        mode = newMode
        updateLastSeenMarkerIndex(nil)
        updateFeed([])
        if newMode == .recommend, !retainedRecommendVideos.isEmpty {
            updateFeed(retainedRecommendVideos)
            updateLastSeenMarkerIndex(retainedRecommendLastSeenMarkerIndex)
            state = .loaded
        } else {
            state = .loading
            await restoreCachedVideosIfAvailable()
        }
        guard revision == requestRevision, mode == newMode, !Task.isCancelled else { return }
        guard newMode.requiresRefreshAfterSwitch(from: previousMode, restoredContent: !videos.isEmpty) else {
            modeSwitchRefreshPending = false
            isRefreshing = false
            isUserRefreshing = false
            return
        }
        guard !Task.isCancelled else { return }
        if let nativeRefreshAction {
            modeSwitchRefreshPending = true
            defer { modeSwitchRefreshPending = false }
            await nativeRefreshAction()
            return
        }
        await refresh(resetCursor: true)
    }
    func reloadForRecommendContextChange() async {
        reloadPersistedNegativeFeedbackState()
        retainedRecommendVideos.removeAll()
        retainedRecommendLastSeenMarkerIndex = nil
        guard mode == .recommend else { return }
        updateLastSeenMarkerIndex(nil)
        updateFeed([])
        requestRevision = loadAdmission.supersede()
        let revision = requestRevision
        cancelRecommendMetadataHydrationTasks()
        clearColdStartPendingState()
        loadMoreErrorMessage = nil
        state = .loading
        guard revision == requestRevision, !Task.isCancelled else { return }
        await refresh(resetCursor: true)
    }
    func loadMoreIfNeeded(current video: VideoItem?) async {
        guard let video, !state.isLoading, !isRefreshing, Self.paginationPrefetchWindow.contains(video, in: videos)
        else { return }
        await performLoadMore()
    }
    func retryLoadMore() async {
        guard !state.isLoading, !isRefreshing, !videos.isEmpty else { return }
        await performLoadMore()
    }
    private func performLoadMore() async {
        let cursor = "\(mode.rawValue):\(videos.count):\(videos.last?.id ?? "empty")"
        guard let token = loadAdmission.admit(.loadMore(cursor: cursor)) else { return }
        var loadSucceeded = false
        defer { loadAdmission.finish(token, succeeded: loadSucceeded) }
        loadMoreErrorMessage = nil
        state = .loading
        pageCoordinator.advanceCursor(for: mode)
        do {
            let moreVideos = try await pageCoordinator.fetchCurrentPage(for: mode, existingIDs: Set(videos.map(\.id)))
            guard loadAdmission.isCurrent(token) else { return }
            appendUnique(moreVideos)
            loadMoreErrorMessage = nil
            state = .loaded
            loadSucceeded = true
        } catch {
            guard loadAdmission.isCurrent(token) else { return }
            pageCoordinator.rollbackCursor(for: mode)
            if videos.isEmpty {
                state = .failed(error.localizedDescription)
            } else {
                loadMoreErrorMessage = error.localizedDescription
                state = .loaded
            }
        }
    }
    func replaceVideos(
        _ newVideos: [VideoItem], previousVideos: [VideoItem],
        preservingExistingRecommendations shouldPreserveExistingRecommendations: Bool = false
    ) {
        let mergedFeed = HomeFeedMergePolicy.refreshedFeed(
            fresh: newVideos, previousVideos: previousVideos, mode: mode,
            preservesExistingRecommendations: shouldPreserveExistingRecommendations,
            usesNativeReplacement: pageCoordinator.usesNativeAppRecommendSource(for: mode))
        updateFeed(mergedFeed.videos)
        updateLastSeenMarkerIndex(mergedFeed.lastSeenMarkerIndex)
        recordGuestExposureIfNeeded(mergedFeed.videos)
        Task { await ResourceLoadingForegroundPriorityGate.shared.beginFirstScreenPriorityWindow(for: .home) }
        mediaPreloadCoordinator.scheduleImagePrefetch(for: mergedFeed.videos)
        mediaPreloadCoordinator.schedulePlaybackPreload(for: newVideos, initialDelay: 0.75)
        scheduleRecommendMetadataHydration(for: mergedFeed.videos, revision: requestRevision)
    }
    func appendUnique(_ more: [VideoItem]) {
        let unique = HomeFeedMergePolicy.uniqueAppendVideos(more, to: videos)
        guard !unique.isEmpty else { return }
        updateFeed(videos + unique)
        recordGuestExposureIfNeeded(unique)
        updateLastSeenMarkerIndex(lastSeenMarkerIndex)
        snapshotCoordinator.save(videos: videos, mode: mode, lastSeenMarkerIndex: lastSeenMarkerIndex)
        mediaPreloadCoordinator.scheduleImagePrefetch(for: Array(unique.prefix(8)))
        mediaPreloadCoordinator.schedulePlaybackPreload(for: unique, initialDelay: 1.2)
        scheduleRecommendMetadataHydration(for: unique, revision: requestRevision)
    }
    func restoreCachedVideosIfAvailable() async {
        guard videos.isEmpty else { return }
        let requestedMode = mode
        let revision = requestRevision
        guard let snapshot = await snapshotCoordinator.load(mode: requestedMode), !Task.isCancelled,
            revision == requestRevision, mode == requestedMode, videos.isEmpty, !snapshot.videos.isEmpty
        else {
            if videos.isEmpty {
                StartupAccelerationMetricsStore.shared.recordSnapshot(.miss, surface: .home)
            }
            return
        }
        StartupAccelerationMetricsStore.shared.recordSnapshot(.hit, surface: .home)
        updateFeed(snapshot.videos)
        updateLastSeenMarkerIndex(snapshot.lastSeenMarkerIndex)
        state = .loaded
        Task { await ResourceLoadingForegroundPriorityGate.shared.beginFirstScreenPriorityWindow(for: .home) }
        mediaPreloadCoordinator.scheduleImagePrefetch(for: Array(snapshot.videos.prefix(8)))
        mediaPreloadCoordinator.schedulePlaybackPreload(for: Array(snapshot.videos.prefix(2)), initialDelay: 0.2)
        scheduleRecommendMetadataHydration(for: snapshot.videos, revision: revision)
    }
    func performRecommendationFeedback(
        video: VideoItem, kind: RecommendationFeedbackKind, reason: RecommendationFeedbackReason
    ) async {
        guard mode == .recommend, !isSubmittingRecommendationFeedback, let metadata = video.recommendationFeedback
        else { return }
        clearRecommendationUndo()
        isSubmittingRecommendationFeedback = true
        defer { isSubmittingRecommendationFeedback = false }
        let accountIdentity = currentRecommendAccountIdentity
        let markerBeforeFeed = lastSeenMarkerIndex
        let markerBeforeRetained = retainedRecommendLastSeenMarkerIndex
        do {
            try await pageCoordinator.api.submitRecommendationFeedback(metadata: metadata, kind: kind, reason: reason)
            guard accountIdentity == currentRecommendAccountIdentity else { return }
            let softTarget = HomeRecommendationFeedbackPolicy.softFilterTarget(
                for: reason, video: video, metadata: metadata)
            var appliedSoftFilter: RecommendationFeedbackSoftFilterTarget?
            if let softTarget {
                switch softTarget {
                case .uploader(let mid, let name):
                    if libraryStore.softHideHomeRecommendationUploader(mid: mid, name: name, for: accountIdentity) {
                        appliedSoftFilter = softTarget
                    }
                    softHiddenUploaderMIDs.insert(mid)
                case .region(let rid, let name):
                    if libraryStore.softHideHomeRecommendationRegion(rid: rid, name: name, for: accountIdentity) {
                        appliedSoftFilter = softTarget
                    }
                    softHiddenRegionIDs.insert(rid)
                }
            }
            let shouldRemove: (VideoItem) -> Bool = { candidate in
                if candidate.id == video.id { return true }
                guard let softTarget else { return false }
                switch softTarget {
                case .uploader(let mid, _):
                    return HomeRecommendationFeedbackPolicy.resolvedUploaderMID(for: candidate) == mid
                case .region(let rid, _):
                    return candidate.recommendationFeedback?.rid == rid
                }
            }
            let removedFeed = videos.enumerated().compactMap { shouldRemove($0.element) ? ($0.offset, $0.element) : nil }
            let removedRetained = retainedRecommendVideos.enumerated().compactMap {
                shouldRemove($0.element) ? ($0.offset, $0.element) : nil
            }
            hiddenRecommendationIDs.insert(video.id)
            libraryStore.hideHomeRecommendation(id: video.id, for: accountIdentity)
            if !pendingColdStartFreshVideos.isEmpty { pendingColdStartFreshVideos.removeAll(where: shouldRemove) }
            retainedRecommendLastSeenMarkerIndex = retainedRecommendLastSeenMarkerIndex.map { index in
                retainedRecommendVideos.prefix(index).filter { !shouldRemove($0) }.count
            }
            retainedRecommendVideos.removeAll(where: shouldRemove)
            if mode == .recommend { pruneRecommendationFeed(where: shouldRemove) }
            activeRecommendationUndo = .feedback(
                video: video, metadata: metadata, kind: kind, reason: reason, appliedSoftFilter: appliedSoftFilter,
                removedFeedEntries: removedFeed, removedRetainedEntries: removedRetained,
                markerBeforeFeedRemoval: markerBeforeFeed, markerBeforeRetainedRemoval: markerBeforeRetained,
                accountIdentity: accountIdentity)
            canUndoRecommendationFeedback = true
            let defaultToast: String =
                switch softTarget {
                case .uploader: "已提交反馈，近期将减少该 UP 推荐"
                case .region: "已提交反馈，近期将减少该分区推荐"
                case nil: "已提交推荐反馈"
                }
            recommendationFeedbackNotice = .success(reason.toast?.isEmpty == false ? reason.toast! : defaultToast)
        } catch {
            clearRecommendationUndo()
            recommendationFeedbackNotice = .failure("推荐反馈失败：\(error.localizedDescription)")
        }
    }
    func performFallbackVideoDislike(video: VideoItem) async {
        guard mode == .recommend, !isSubmittingRecommendationFeedback, let aid = video.aid, aid > 0 else { return }
        clearRecommendationUndo()
        isSubmittingRecommendationFeedback = true
        defer { isSubmittingRecommendationFeedback = false }
        let accountIdentity = currentRecommendAccountIdentity
        let feedIndex = videos.firstIndex { $0.id == video.id }
        let retainedIndex = retainedRecommendVideos.firstIndex { $0.id == video.id }
        let markerBeforeFeed = lastSeenMarkerIndex
        let markerBeforeRetained = retainedRecommendLastSeenMarkerIndex
        do {
            try await pageCoordinator.api.submitVideoDislike(aid: aid, cancel: false)
            guard accountIdentity == currentRecommendAccountIdentity else { return }
            hiddenRecommendationIDs.insert(video.id)
            libraryStore.hideHomeRecommendation(id: video.id, for: accountIdentity)
            if !pendingColdStartFreshVideos.isEmpty { pendingColdStartFreshVideos.removeAll { $0.id == video.id } }
            retainedRecommendLastSeenMarkerIndex = retainedRecommendLastSeenMarkerIndex.map { index in
                retainedRecommendVideos.prefix(index).filter { $0.id != video.id }.count
            }
            retainedRecommendVideos.removeAll { $0.id == video.id }
            if mode == .recommend { pruneRecommendationFeed { $0.id == video.id } }
            activeRecommendationUndo = .fallbackDislike(
                video: video, aid: aid, feedIndex: feedIndex, retainedIndex: retainedIndex,
                markerBeforeFeedRemoval: markerBeforeFeed, markerBeforeRetainedRemoval: markerBeforeRetained,
                accountIdentity: accountIdentity)
            canUndoRecommendationFeedback = true
            recommendationFeedbackNotice = .success("已点踩并减少类似推荐")
        } catch {
            clearRecommendationUndo()
            recommendationFeedbackNotice = .failure("推荐点踩失败：\(error.localizedDescription)")
        }
    }
    func hideRecommendationLocally(video: VideoItem) {
        guard mode == .recommend, !isSubmittingRecommendationFeedback else { return }
        clearRecommendationUndo()
        let accountIdentity = currentRecommendAccountIdentity
        let feedIndex = videos.firstIndex { $0.id == video.id }
        let retainedIndex = retainedRecommendVideos.firstIndex { $0.id == video.id }
        let markerBeforeFeed = lastSeenMarkerIndex
        let markerBeforeRetained = retainedRecommendLastSeenMarkerIndex
        hiddenRecommendationIDs.insert(video.id)
        libraryStore.hideHomeRecommendation(id: video.id, for: accountIdentity)
        if !pendingColdStartFreshVideos.isEmpty { pendingColdStartFreshVideos.removeAll { $0.id == video.id } }
        retainedRecommendLastSeenMarkerIndex = retainedRecommendLastSeenMarkerIndex.map { index in
            retainedRecommendVideos.prefix(index).filter { $0.id != video.id }.count
        }
        retainedRecommendVideos.removeAll { $0.id == video.id }
        if mode == .recommend { pruneRecommendationFeed { $0.id == video.id } }
        activeRecommendationUndo = .localHide(
            video: video, feedIndex: feedIndex, retainedIndex: retainedIndex,
            markerBeforeFeedRemoval: markerBeforeFeed, markerBeforeRetainedRemoval: markerBeforeRetained,
            accountIdentity: accountIdentity)
        canUndoRecommendationFeedback = true
        let recommendAccount = sessionStore.credentialSnapshot(
            for: .recommend, multiAccountEnabled: libraryStore.multiAccountEnabled)
        let needsAppLoginHint =
            recommendAccount.isLoggedIn && !libraryStore.guestModeEnabled && (recommendAccount.accessKey?.isEmpty != false)
        recommendationFeedbackNotice = .success(
            needsAppLoginHint ? "已在本机隐藏（同步 B 站推荐反馈需短信/扫码登录）" : "已在本机隐藏该推荐")
    }
    func blockRecommendationUP(_ owner: VideoOwner, synchronize: Bool) async {
        guard mode == .recommend, owner.mid > 0, !isSubmittingRecommendationFeedback else { return }
        clearRecommendationUndo()
        isSubmittingRecommendationFeedback = true
        defer { isSubmittingRecommendationFeedback = false }
        let removedFeed = videos.enumerated().compactMap {
            $0.element.owner?.mid == owner.mid ? ($0.offset, $0.element) : nil
        }
        let removedRetained = retainedRecommendVideos.enumerated().compactMap {
            $0.element.owner?.mid == owner.mid ? ($0.offset, $0.element) : nil
        }
        let markerBeforeFeed = lastSeenMarkerIndex
        let markerBeforeRetained = retainedRecommendLastSeenMarkerIndex
        let expectedMID =
            synchronize
            ? sessionStore.credentialSnapshot(for: .main, multiAccountEnabled: libraryStore.multiAccountEnabled)
                .accountMID : nil
        do {
            if synchronize { try await pageCoordinator.api.blockUploader(mid: owner.mid) }
            libraryStore.blockHomeRecommendationUP(mid: Int64(owner.mid), name: owner.name)
            if !synchronize || expectedMID != nil {
                activeRecommendationUndo = .blockUP(
                    owner: owner, synchronizedRemoteBlock: synchronize, expectedAccountMID: expectedMID,
                    removedFeedEntries: removedFeed, removedRetainedEntries: removedRetained,
                    markerBeforeFeedRemoval: markerBeforeFeed, markerBeforeRetainedRemoval: markerBeforeRetained)
                canUndoRecommendationFeedback = true
            }
            recommendationFeedbackNotice = .success(synchronize ? "已拉黑并屏蔽该 UP 的推荐" : "已在本机屏蔽该 UP 的推荐")
        } catch {
            clearRecommendationUndo()
            recommendationFeedbackNotice = .failure("拉黑失败：\(error.localizedDescription)")
        }
    }
    func undoLastRecommendationFeedback() async {
        guard !isSubmittingRecommendationFeedback, let undo = activeRecommendationUndo else { return }
        isSubmittingRecommendationFeedback = true
        defer { isSubmittingRecommendationFeedback = false }
        switch undo {
        case .feedback(
            let video, let metadata, let kind, let reason, let appliedSoftFilter, let removedFeed, let removedRetained,
            let markerBeforeFeed, let markerBeforeRetained, let accountIdentity):
            do {
                try await pageCoordinator.api.submitRecommendationFeedback(
                    metadata: metadata, kind: kind, reason: reason, cancel: true)
                if let appliedSoftFilter {
                    switch appliedSoftFilter {
                    case .uploader(let mid, _):
                        libraryStore.removeSoftHiddenHomeRecommendationUploader(mid: mid, for: accountIdentity)
                    case .region(let rid, _):
                        libraryStore.removeSoftHiddenHomeRecommendationRegion(rid: rid, for: accountIdentity)
                    }
                }
                libraryStore.unhideHomeRecommendation(id: video.id, for: accountIdentity)
                guard accountIdentity == currentRecommendAccountIdentity else {
                    clearRecommendationFeedbackNotice()
                    return
                }
                reloadPersistedNegativeFeedbackState()
                for entry in removedRetained.sorted(by: { $0.index < $1.index }) {
                    restoreVideo(
                        entry.video, at: entry.index,
                        shiftsMarker: markerBeforeRetained.map { entry.index < $0 } ?? false,
                        in: &retainedRecommendVideos, markerIndex: &retainedRecommendLastSeenMarkerIndex)
                }
                if mode == .recommend {
                    var restored = videos
                    var marker = lastSeenMarkerIndex
                    for entry in removedFeed.sorted(by: { $0.index < $1.index }) {
                        restoreVideo(
                            entry.video, at: entry.index,
                            shiftsMarker: markerBeforeFeed.map { entry.index < $0 } ?? false,
                            in: &restored, markerIndex: &marker)
                    }
                    updateFeed(restored)
                    updateLastSeenMarkerIndex(marker)
                }
                clearRecommendationFeedbackNotice()
            } catch {
                clearRecommendationUndo()
                recommendationFeedbackNotice = .failure("撤销失败：\(error.localizedDescription)")
            }
        case .fallbackDislike(
            let video, let aid, let feedIndex, let retainedIndex, let markerBeforeFeed, let markerBeforeRetained,
            let accountIdentity):
            do {
                try await pageCoordinator.api.submitVideoDislike(aid: aid, cancel: true)
                libraryStore.unhideHomeRecommendation(id: video.id, for: accountIdentity)
                guard accountIdentity == currentRecommendAccountIdentity else {
                    clearRecommendationFeedbackNotice()
                    return
                }
                hiddenRecommendationIDs.remove(video.id)
                restoreVideo(
                    video, at: retainedIndex,
                    shiftsMarker: retainedIndex.map { idx in markerBeforeRetained.map { idx < $0 } ?? false } ?? false,
                    in: &retainedRecommendVideos, markerIndex: &retainedRecommendLastSeenMarkerIndex)
                if mode == .recommend {
                    var restored = videos
                    var marker = lastSeenMarkerIndex
                    restoreVideo(
                        video, at: feedIndex,
                        shiftsMarker: feedIndex.map { idx in markerBeforeFeed.map { idx < $0 } ?? false } ?? false,
                        in: &restored, markerIndex: &marker)
                    updateFeed(restored)
                    updateLastSeenMarkerIndex(marker)
                }
                clearRecommendationFeedbackNotice()
            } catch {
                clearRecommendationUndo()
                recommendationFeedbackNotice = .failure("撤销失败：\(error.localizedDescription)")
            }
        case .localHide(
            let video, let feedIndex, let retainedIndex, let markerBeforeFeed, let markerBeforeRetained,
            let accountIdentity):
            libraryStore.unhideHomeRecommendation(id: video.id, for: accountIdentity)
            guard accountIdentity == currentRecommendAccountIdentity else {
                clearRecommendationFeedbackNotice()
                return
            }
            hiddenRecommendationIDs.remove(video.id)
            restoreVideo(
                video, at: retainedIndex,
                shiftsMarker: retainedIndex.map { idx in markerBeforeRetained.map { idx < $0 } ?? false } ?? false,
                in: &retainedRecommendVideos, markerIndex: &retainedRecommendLastSeenMarkerIndex)
            if mode == .recommend {
                var restored = videos
                var marker = lastSeenMarkerIndex
                restoreVideo(
                    video, at: feedIndex,
                    shiftsMarker: feedIndex.map { idx in markerBeforeFeed.map { idx < $0 } ?? false } ?? false,
                    in: &restored, markerIndex: &marker)
                updateFeed(restored)
                updateLastSeenMarkerIndex(marker)
            }
            clearRecommendationFeedbackNotice()
        case .blockUP(
            let owner, let synchronizedRemote, let expectedMID, let removedFeed, let removedRetained,
            let markerBeforeFeed, let markerBeforeRetained):
            do {
                if synchronizedRemote {
                    guard let expectedMID else { return }
                    try await pageCoordinator.api.unblockUploader(mid: owner.mid, expectedAccountMID: expectedMID)
                }
                libraryStore.unblockHomeRecommendationUP(mid: Int64(owner.mid))
                for entry in removedRetained.sorted(by: { $0.index < $1.index }) {
                    restoreVideo(
                        entry.video, at: entry.index,
                        shiftsMarker: markerBeforeRetained.map { entry.index < $0 } ?? false,
                        in: &retainedRecommendVideos, markerIndex: &retainedRecommendLastSeenMarkerIndex)
                }
                if mode == .recommend {
                    var restored = videos
                    var marker = lastSeenMarkerIndex
                    for entry in removedFeed.sorted(by: { $0.index < $1.index }) {
                        restoreVideo(
                            entry.video, at: entry.index,
                            shiftsMarker: markerBeforeFeed.map { entry.index < $0 } ?? false, in: &restored,
                            markerIndex: &marker)
                    }
                    updateFeed(restored)
                    updateLastSeenMarkerIndex(marker)
                }
                clearRecommendationFeedbackNotice()
            } catch {
                clearRecommendationUndo()
                recommendationFeedbackNotice = .failure("撤销失败：\(error.localizedDescription)")
            }
        }
    }
    func clearRecommendationFeedbackNotice() {
        recommendationFeedbackNotice = nil
        clearRecommendationUndo()
    }
    func presentTransientSuccessNotice(_ message: String) {
        clearRecommendationUndo()
        recommendationFeedbackNotice = .success(message)
    }
    func addVideoToWatchLater(_ video: VideoItem) async {
        guard let aid = video.aid, aid > 0 else {
            clearRecommendationUndo()
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            recommendationFeedbackNotice = .failure("当前视频暂不支持稍后再看")
            return
        }
        do {
            let context = try await pageCoordinator.api.libraryManagementContext(purpose: .historyRead)
            try await pageCoordinator.api.setWatchLater(aid: aid, added: true, context: context)
            clearRecommendationUndo()
            Haptics.success()
            recommendationFeedbackNotice = .success("已添加到稍后再看")
        } catch {
            clearRecommendationUndo()
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            recommendationFeedbackNotice = .failure("添加到稍后再看失败：\(error.localizedDescription)")
        }
    }
    private func clearRecommendationUndo() {
        activeRecommendationUndo = nil
        canUndoRecommendationFeedback = false
    }
    private func restoreVideo(
        _ video: VideoItem, at preferredIndex: Int?, shiftsMarker: Bool, in list: inout [VideoItem],
        markerIndex: inout Int?
    ) {
        guard !list.contains(where: { $0.id == video.id }) else { return }
        list.insert(video, at: min(max(preferredIndex ?? list.count, 0), list.count))
        if shiftsMarker, let marker = markerIndex { markerIndex = marker + 1 }
    }
    func pruneRecommendationFeed(where shouldRemove: (VideoItem) -> Bool) {
        guard mode == .recommend else { return }
        let marker = lastSeenMarkerIndex.map { index in videos.prefix(index).filter { !shouldRemove($0) }.count }
        updateFeed(videos.filter { !shouldRemove($0) })
        updateLastSeenMarkerIndex(marker)
    }
    func markColdStartScrollInteractionIfNeeded() {
        if isBackgroundColdStartRefreshing, isDisplayingColdStartSnapshot, !hasUserScrolledDuringColdStartRefresh {
            hasUserScrolledDuringColdStartRefresh = true
        }
    }
    func setBackgroundColdStartRefreshing(_ isRefreshing: Bool) { isBackgroundColdStartRefreshing = isRefreshing }
    func stagePendingColdStartFreshVideos(_ videos: [VideoItem]) { pendingColdStartFreshVideos = videos }
    func clearColdStartPendingState() {
        if !pendingColdStartFreshVideos.isEmpty { pendingColdStartFreshVideos = [] }
        isDisplayingColdStartSnapshot = false
        hasUserScrolledDuringColdStartRefresh = false
    }
    func applyPendingColdStartFreshVideos() {
        let fresh = filteredIncomingVideos(pendingColdStartFreshVideos, for: mode)
        clearColdStartPendingState()
        guard !fresh.isEmpty else { return }
        let previousVideos = videos
        replaceVideos(fresh, previousVideos: previousVideos, preservingExistingRecommendations: mode == .recommend)
        snapshotCoordinator.save(videos: videos, mode: mode, lastSeenMarkerIndex: lastSeenMarkerIndex)
        state = .loaded
    }
    func recordRecommendExposure(_ video: VideoItem, index: Int) {
        if mode == .recommend {
            HomeRecommendFeedbackCenter.shared.recordExposure(
                video: video, index: index, source: libraryStore.homeRecommendFeedSourcePreference)
        }
    }
    func updateImagePrefetchProfile(_ profile: HomeFeedCoverPrefetchProfile) {
        mediaPreloadCoordinator.updateImagePrefetchProfile(profile)
        mediaPreloadCoordinator.scheduleImagePrefetch(for: videos)
    }
    func scheduleImageLookahead(visibleIndex: Int) {
        mediaPreloadCoordinator.scheduleImageLookahead(for: videos, visibleIndex: visibleIndex)
        scheduleRecommendMetadataLookahead(visibleIndex: visibleIndex)
    }
    func scheduleRecommendMetadataLookahead(visibleIndex: Int) {
        guard mode == .recommend, pageCoordinator.usesNativeAppRecommendSource(for: mode), !videos.isEmpty else {
            return
        }
        let start = max(0, visibleIndex - Self.metadataHydrationLookaheadBehind)
        let end = min(videos.count, visibleIndex + Self.metadataHydrationLookaheadAhead)
        guard start < end else { return }
        scheduleRecommendMetadataHydration(for: Array(videos[start..<end]), revision: requestRevision)
    }
    func recordRecommendClick(_ video: VideoItem) {
        if mode == .recommend {
            HomeRecommendFeedbackCenter.shared.recordClick(
                video: video, source: libraryStore.homeRecommendFeedSourcePreference)
        }
    }
    func cancelRecommendMetadataHydrationTasks() {
        recommendMetadataHydrationTasks.values.forEach { $0.cancel() }
        recommendMetadataHydrationTasks.removeAll()
        recommendMetadataHydratingIDs.removeAll()
        recommendMetadataHydrationAttemptCounts.removeAll()
    }
    func scheduleRecommendMetadataHydration(for candidates: [VideoItem], revision: Int) {
        guard mode == .recommend, pageCoordinator.usesNativeAppRecommendSource(for: mode) else { return }
        let policy = AppRecommendHydrationPolicy.resolve(
            isConservativeNetwork: PlaybackEnvironment.current.shouldPreferConservativePlayback)
        guard policy.candidateLimit > 0 else { return }
        var seenIDs = Set<String>()
        var batchCandidates = [VideoItem]()
        batchCandidates.reserveCapacity(min(candidates.count, policy.candidateLimit))
        for video in candidates {
            guard video.aid != nil, video.pubdate == nil else { continue }
            guard seenIDs.insert(video.id).inserted else { continue }
            guard !recommendMetadataHydratingIDs.contains(video.id) else { continue }
            guard (recommendMetadataHydrationAttemptCounts[video.id] ?? 0) < Self.maxMetadataHydrationAttemptsPerVideo
            else { continue }
            batchCandidates.append(video)
            if batchCandidates.count >= policy.candidateLimit { break }
        }
        guard !batchCandidates.isEmpty else { return }
        let batchIDs = batchCandidates.map(\.id)
        for id in batchIDs { recommendMetadataHydratingIDs.insert(id) }
        let taskKey = UUID()
        let api = pageCoordinator.api
        recommendMetadataHydrationTasks[taskKey] = Task(priority: .medium) { @MainActor [weak self] in
            defer {
                self?.finishRecommendMetadataHydration(
                    taskKey: taskKey, batchIDs: batchIDs, completed: !Task.isCancelled)
            }
            guard !Task.isCancelled else { return }
            let foregroundDelay = await ResourceLoadingForegroundPriorityGate.shared.backgroundDelayNanoseconds(
                for: .home)
            if foregroundDelay > 0 { try? await Task.sleep(nanoseconds: foregroundDelay) }
            guard !Task.isCancelled else { return }
            // Every successful detail is emitted in a batch before the request returns.
            // Track what actually changed so an idempotent final merge cannot hide updates.
            var changedIDs = Set<String>()
            let apply: @MainActor @Sendable ([VideoItem]) -> Void = { [weak self] batch in
                guard let self, !Task.isCancelled, self.recommendMetadataHydrationTasks[taskKey] != nil else { return }
                let changed = self.mergeHydratedVideosIfNeeded(batch, revision: revision)
                changedIDs.formUnion(changed.map(\.id))
            }
            _ = await api.hydrateRecommendMetadataIfNeeded(batchCandidates, policy: policy) { batch in
                await apply(batch)
            }
            guard let self, !Task.isCancelled, self.recommendMetadataHydrationTasks[taskKey] != nil,
                revision == self.requestRevision, self.mode == .recommend,
                self.pageCoordinator.usesNativeAppRecommendSource(for: self.mode), !changedIDs.isEmpty
            else { return }
            let changed = self.videos.lazy.filter { changedIDs.contains($0.id) }
            guard !changed.isEmpty else { return }
            self.snapshotCoordinator.save(
                videos: self.videos, mode: self.mode, lastSeenMarkerIndex: self.lastSeenMarkerIndex)
            self.mediaPreloadCoordinator.scheduleImagePrefetch(for: Array(changed.prefix(8)))
        }
    }
    private func finishRecommendMetadataHydration(taskKey: UUID, batchIDs: [String], completed: Bool) {
        // A cancelled batch may finish after a replacement has reserved the same videos.
        guard recommendMetadataHydrationTasks.removeValue(forKey: taskKey) != nil else { return }
        for id in batchIDs {
            recommendMetadataHydratingIDs.remove(id)
            if completed { recommendMetadataHydrationAttemptCounts[id, default: 0] += 1 }
        }
    }
    @discardableResult private func mergeHydratedVideosIfNeeded(_ hydratedVideos: [VideoItem], revision: Int)
        -> [VideoItem]
    {
        guard revision == requestRevision, mode == .recommend, pageCoordinator.usesNativeAppRecommendSource(for: mode),
            !hydratedVideos.isEmpty
        else { return [] }
        let hydratedByID = Dictionary(hydratedVideos.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let hydratedByAID = Dictionary(
            hydratedVideos.compactMap { v in v.aid.map { ($0, v) } }, uniquingKeysWith: { first, _ in first })
        var didChange = false
        var changed = [VideoItem]()
        let mergedVideos = videos.map { video -> VideoItem in
            guard let hydrated = hydratedByID[video.id] ?? video.aid.flatMap({ hydratedByAID[$0] }) else {
                return video
            }
            let merged = video.mergingFilledValues(from: hydrated)
            if merged != video {
                didChange = true
                changed.append(merged)
            }
            return merged
        }
        guard didChange else { return [] }
        updateFeed(mergedVideos)
        return changed
    }
}
