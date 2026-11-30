import Foundation
import Combine

@MainActor
final class HomeViewModel: ObservableObject {
    @Published private(set) var videos: [VideoItem] = []
    private(set) var videoCells: [HomeVideoCellModel] = []
    @Published private(set) var lastSeenMarkerIndex: Int?
    @Published var state: LoadingState = .loading
    @Published var mode: HomeFeedMode = .recommend
    @Published var isRefreshing = false
    @Published var isUserRefreshing = false
    @Published private(set) var isBackgroundColdStartRefreshing = false
    @Published private(set) var pendingColdStartFreshVideos: [VideoItem] = []
    @Published var recommendationFeedbackNotice: HomeRecommendationFeedbackNotice?
    @Published private(set) var canUndoRecommendationFeedback = false
    @Published private(set) var isSubmittingRecommendationFeedback = false
    var isDisplayingColdStartSnapshot = false
    var hasUserScrolledDuringColdStartRefresh = false
    var hiddenRecommendationIDs = Set<String>()
    private var recommendationFilterCancellable: AnyCancellable?
    private var activeRecommendationUndo: RecommendationUndoRecord?

    static let userRefreshRecommendationCount = 10
    let libraryStore: LibraryStore
    let sessionStore: SessionStore
    var requestRevision = 0
    var lastUserRefreshDate: Date?
    var modeSwitchRefreshPending = false
    var retainedRecommendVideos = [VideoItem]()
    var retainedRecommendLastSeenMarkerIndex: Int?
    private var recommendContextCancellable: AnyCancellable?
    let pageCoordinator: HomeFeedPageCoordinator
    let snapshotCoordinator: HomeFeedSnapshotCoordinator
    let mediaPreloadCoordinator: HomeFeedMediaPreloadCoordinator
    let exposureRecorder: HomeFeedExposureRecorder
    var cellStore = HomeFeedCellStore()
    var recommendMetadataHydrationTasks: [String: Task<Void, Never>] = [:]

    init(
        api: BiliAPIClient,
        libraryStore: LibraryStore,
        sessionStore: SessionStore,
        initialMode: HomeFeedMode = .recommend,
        snapshotStorage: any HomeFeedSnapshotStoring = HomeFeedSnapshotStorage.shared
    ) {
        self.libraryStore = libraryStore
        self.sessionStore = sessionStore
        pageCoordinator = HomeFeedPageCoordinator(
            api: api,
            libraryStore: libraryStore
        )
        snapshotCoordinator = HomeFeedSnapshotCoordinator(
            libraryStore: libraryStore,
            sessionStore: sessionStore,
            storage: snapshotStorage
        )
        mediaPreloadCoordinator = HomeFeedMediaPreloadCoordinator(
            api: api,
            libraryStore: libraryStore
        )
        exposureRecorder = HomeFeedExposureRecorder(pageCoordinator: pageCoordinator)
        mode = initialMode
        recommendContextCancellable = Publishers.CombineLatest4(
            libraryStore.$guestModeEnabled,
            libraryStore.$homeRecommendFeedSourcePreference,
            sessionStore.$sessdata,
            sessionStore.$accessKey
        )
            .removeDuplicates { lhs, rhs in
                lhs.0 == rhs.0 && lhs.1 == rhs.1 && lhs.2 == rhs.2 && lhs.3 == rhs.3
            }
            .dropFirst()
            .sink { [weak self] _ in
                guard let self else { return }
                Task { await self.reloadForRecommendContextChange() }
            }
        recommendationFilterCancellable = libraryStore.$blockedHomeRecommendationUPMIDs
        .dropFirst()
        .sink { [weak self] blocked in
            guard let self else { return }
            self.retainedRecommendLastSeenMarkerIndex = self.retainedRecommendLastSeenMarkerIndex.map { index in
                HomeRecommendationFeedbackPolicy.filtered(
                    Array(self.retainedRecommendVideos.prefix(index)), blockedMIDs: blocked
                ).count
            }
            self.retainedRecommendVideos = HomeRecommendationFeedbackPolicy.filtered(
                self.retainedRecommendVideos, blockedMIDs: blocked
            )
            if !self.pendingColdStartFreshVideos.isEmpty {
                self.pendingColdStartFreshVideos = HomeRecommendationFeedbackPolicy.filtered(
                    self.pendingColdStartFreshVideos, blockedMIDs: blocked
                )
            }
            guard self.mode == .recommend else { return }
            self.pruneRecommendationFeed {
                HomeRecommendationFeedbackPolicy.filtered([$0], blockedMIDs: blocked).isEmpty
            }
        }

    }

    deinit {
        recommendMetadataHydrationTasks.values.forEach { $0.cancel() }
    }

    func updateFeed(_ incomingVideos: [VideoItem]) {
        let newVideos: [VideoItem]
        if mode == .recommend {
            newVideos = HomeRecommendationFeedbackPolicy.filtered(
                incomingVideos, blockedMIDs: libraryStore.blockedHomeRecommendationUPMIDs
            ).filter { !hiddenRecommendationIDs.contains($0.id) }
        } else {
            newVideos = incomingVideos
        }
        videoCells = cellStore.update(with: newVideos)
        videos = newVideos
        if !newVideos.isEmpty {
            StageOneBaselineMetricsStore.shared.markHomeFirstData()
        }
    }

    func performRecommendationFeedback(
        video: VideoItem, kind: RecommendationFeedbackKind, reason: RecommendationFeedbackReason
    ) async {
        guard mode == .recommend,
              !isSubmittingRecommendationFeedback, let metadata = video.recommendationFeedback
        else { return }
        clearRecommendationUndo()
        isSubmittingRecommendationFeedback = true
        defer { isSubmittingRecommendationFeedback = false }
        let accountIdentity = sessionStore.recommendCacheIdentityKey(guestModeEnabled: libraryStore.guestModeEnabled)
        let feedIndex = videos.firstIndex { $0.id == video.id }
        let retainedIndex = retainedRecommendVideos.firstIndex { $0.id == video.id }
        let markerBeforeFeedRemoval = lastSeenMarkerIndex
        let markerBeforeRetainedRemoval = retainedRecommendLastSeenMarkerIndex
        do {
            try await pageCoordinator.api.submitRecommendationFeedback(metadata: metadata, kind: kind, reason: reason)
            guard accountIdentity == sessionStore.recommendCacheIdentityKey(guestModeEnabled: libraryStore.guestModeEnabled) else { return }
            hiddenRecommendationIDs.insert(video.id)
            if !pendingColdStartFreshVideos.isEmpty {
                pendingColdStartFreshVideos.removeAll { $0.id == video.id }
            }
            retainedRecommendLastSeenMarkerIndex = retainedRecommendLastSeenMarkerIndex.map { index in
                retainedRecommendVideos.prefix(index).filter { $0.id != video.id }.count
            }
            retainedRecommendVideos.removeAll { $0.id == video.id }
            if mode == .recommend { pruneRecommendationFeed { $0.id == video.id } }
            activeRecommendationUndo = .feedback(
                video: video,
                metadata: metadata,
                kind: kind,
                reason: reason,
                feedIndex: feedIndex,
                retainedIndex: retainedIndex,
                markerBeforeFeedRemoval: markerBeforeFeedRemoval,
                markerBeforeRetainedRemoval: markerBeforeRetainedRemoval,
                accountIdentity: accountIdentity
            )
            canUndoRecommendationFeedback = true
            recommendationFeedbackNotice = .success(reason.toast?.isEmpty == false ? reason.toast! : "已提交推荐反馈")
        } catch {
            clearRecommendationUndo()
            recommendationFeedbackNotice = .failure("推荐反馈失败：\(error.localizedDescription)")
        }
    }

    func blockRecommendationUP(_ owner: VideoOwner, synchronize: Bool) async {
        guard mode == .recommend, owner.mid > 0,
              !isSubmittingRecommendationFeedback else { return }
        clearRecommendationUndo()
        isSubmittingRecommendationFeedback = true
        defer { isSubmittingRecommendationFeedback = false }
        let removedFeedEntries = videos.enumerated().compactMap {
            $0.element.owner?.mid == owner.mid ? ($0.offset, $0.element) : nil
        }
        let removedRetainedEntries = retainedRecommendVideos.enumerated().compactMap {
            $0.element.owner?.mid == owner.mid ? ($0.offset, $0.element) : nil
        }
        let markerBeforeFeedRemoval = lastSeenMarkerIndex
        let markerBeforeRetainedRemoval = retainedRecommendLastSeenMarkerIndex
        let expectedAccountMID = synchronize
            ? sessionStore.credentialSnapshot(
                for: .main,
                multiAccountEnabled: libraryStore.multiAccountEnabled
            ).accountMID
            : nil
        do {
            if synchronize { try await pageCoordinator.api.blockUploader(mid: owner.mid) }
            libraryStore.blockHomeRecommendationUP(mid: Int64(owner.mid), name: owner.name)
            // The publisher prunes current/retained recommendation rows immediately.
            if !synchronize || expectedAccountMID != nil {
                activeRecommendationUndo = .blockUP(
                    owner: owner,
                    synchronizedRemoteBlock: synchronize,
                    expectedAccountMID: expectedAccountMID,
                    removedFeedEntries: removedFeedEntries,
                    removedRetainedEntries: removedRetainedEntries,
                    markerBeforeFeedRemoval: markerBeforeFeedRemoval,
                    markerBeforeRetainedRemoval: markerBeforeRetainedRemoval
                )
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
            let video,
            let metadata,
            let kind,
            let reason,
            let feedIndex,
            let retainedIndex,
            let markerBeforeFeedRemoval,
            let markerBeforeRetainedRemoval,
            let accountIdentity
        ):
            do {
                try await pageCoordinator.api.submitRecommendationFeedback(
                    metadata: metadata,
                    kind: kind,
                    reason: reason,
                    cancel: true
                )
                guard accountIdentity == sessionStore.recommendCacheIdentityKey(guestModeEnabled: libraryStore.guestModeEnabled) else {
                    clearRecommendationFeedbackNotice()
                    return
                }
                hiddenRecommendationIDs.remove(video.id)
                restoreVideo(
                    video,
                    at: retainedIndex,
                    shiftsMarker: retainedIndex.map { index in
                        markerBeforeRetainedRemoval.map { index < $0 } ?? false
                    } ?? false,
                    in: &retainedRecommendVideos,
                    markerIndex: &retainedRecommendLastSeenMarkerIndex
                )
                if mode == .recommend {
                    var restoredVideos = videos
                    var marker = lastSeenMarkerIndex
                    restoreVideo(
                        video,
                        at: feedIndex,
                        shiftsMarker: feedIndex.map { index in
                            markerBeforeFeedRemoval.map { index < $0 } ?? false
                        } ?? false,
                        in: &restoredVideos,
                        markerIndex: &marker
                    )
                    updateFeed(restoredVideos)
                    updateLastSeenMarkerIndex(marker)
                }
                clearRecommendationFeedbackNotice()
            } catch {
                clearRecommendationUndo()
                recommendationFeedbackNotice = .failure("撤销失败：\(error.localizedDescription)")
            }
        case .blockUP(
            let owner,
            let synchronizedRemoteBlock,
            let expectedAccountMID,
            let removedFeedEntries,
            let removedRetainedEntries,
            let markerBeforeFeedRemoval,
            let markerBeforeRetainedRemoval
        ):
            do {
                if synchronizedRemoteBlock {
                    guard let expectedAccountMID else { return }
                    try await pageCoordinator.api.unblockUploader(
                        mid: owner.mid,
                        expectedAccountMID: expectedAccountMID
                    )
                }
                libraryStore.unblockHomeRecommendationUP(mid: Int64(owner.mid))
                for entry in removedRetainedEntries.sorted(by: { $0.index < $1.index }) {
                    restoreVideo(
                        entry.video,
                        at: entry.index,
                        shiftsMarker: markerBeforeRetainedRemoval.map { entry.index < $0 } ?? false,
                        in: &retainedRecommendVideos,
                        markerIndex: &retainedRecommendLastSeenMarkerIndex
                    )
                }
                if mode == .recommend {
                    var restoredVideos = videos
                    var marker = lastSeenMarkerIndex
                    for entry in removedFeedEntries.sorted(by: { $0.index < $1.index }) {
                        restoreVideo(
                            entry.video,
                            at: entry.index,
                            shiftsMarker: markerBeforeFeedRemoval.map { entry.index < $0 } ?? false,
                            in: &restoredVideos,
                            markerIndex: &marker
                        )
                    }
                    updateFeed(restoredVideos)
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

    private func clearRecommendationUndo() {
        activeRecommendationUndo = nil
        canUndoRecommendationFeedback = false
    }

    private func restoreVideo(
        _ video: VideoItem,
        at preferredIndex: Int?,
        shiftsMarker: Bool,
        in list: inout [VideoItem],
        markerIndex: inout Int?
    ) {
        guard !list.contains(where: { $0.id == video.id }) else { return }
        let insertionIndex = min(max(preferredIndex ?? list.count, 0), list.count)
        list.insert(video, at: insertionIndex)
        if shiftsMarker, let marker = markerIndex {
            markerIndex = marker + 1
        }
    }

    func pruneRecommendationFeed(where shouldRemove: (VideoItem) -> Bool) {
        guard mode == .recommend else { return }
        let marker = lastSeenMarkerIndex.map { index in videos.prefix(index).filter { !shouldRemove($0) }.count }
        updateFeed(videos.filter { !shouldRemove($0) })
        updateLastSeenMarkerIndex(marker)
    }

    var canSubmitRecommendationFeedback: Bool {
        !libraryStore.guestModeEnabled && sessionStore.accessKey?.isEmpty == false
    }

    var pendingColdStartFreshCount: Int {
        pendingColdStartFreshVideos.count
    }

    func filteredIncomingVideos(_ incomingVideos: [VideoItem], for targetMode: HomeFeedMode) -> [VideoItem] {
        guard targetMode == .recommend else { return incomingVideos }
        return HomeRecommendationFeedbackPolicy.filtered(
            incomingVideos,
            blockedMIDs: libraryStore.blockedHomeRecommendationUPMIDs
        ).filter { !hiddenRecommendationIDs.contains($0.id) }
    }

    func markColdStartScrollInteractionIfNeeded() {
        guard isBackgroundColdStartRefreshing,
              isDisplayingColdStartSnapshot,
              !hasUserScrolledDuringColdStartRefresh
        else { return }
        hasUserScrolledDuringColdStartRefresh = true
    }

    func setBackgroundColdStartRefreshing(_ isRefreshing: Bool) {
        isBackgroundColdStartRefreshing = isRefreshing
    }

    func stagePendingColdStartFreshVideos(_ videos: [VideoItem]) {
        pendingColdStartFreshVideos = videos
    }

    func clearColdStartPendingState() {
        if !pendingColdStartFreshVideos.isEmpty {
            pendingColdStartFreshVideos = []
        }
        isDisplayingColdStartSnapshot = false
        hasUserScrolledDuringColdStartRefresh = false
    }

    func applyPendingColdStartFreshVideos() {
        let fresh = filteredIncomingVideos(pendingColdStartFreshVideos, for: mode)
        clearColdStartPendingState()
        guard !fresh.isEmpty else { return }
        let previousVideos = videos
        replaceVideos(
            fresh,
            previousVideos: previousVideos,
            preservingExistingRecommendations: mode == .recommend
        )
        snapshotCoordinator.save(
            videos: videos,
            mode: mode,
            lastSeenMarkerIndex: lastSeenMarkerIndex
        )
        state = .loaded
    }

    var canSynchronizeRecommendationBlock: Bool {
        let account = sessionStore.credentialSnapshot(for: .main, multiAccountEnabled: libraryStore.multiAccountEnabled)
        return (account.isLoggedIn && account.csrfToken?.isEmpty == false) || account.accessKey?.isEmpty == false
    }

    func updateLastSeenMarkerIndex(_ index: Int?) {
        guard let index, index > 0, index < videos.count else {
            lastSeenMarkerIndex = nil
            return
        }
        lastSeenMarkerIndex = index
    }

    func recordRecommendExposure(_ video: VideoItem, index: Int) {
        guard mode == .recommend else { return }
        HomeRecommendFeedbackCenter.shared.recordExposure(
            video: video,
            index: index,
            source: libraryStore.homeRecommendFeedSourcePreference
        )
    }

    func updateImagePrefetchProfile(_ profile: HomeFeedCoverPrefetchProfile) {
        mediaPreloadCoordinator.updateImagePrefetchProfile(profile)
        mediaPreloadCoordinator.scheduleImagePrefetch(for: videos)
    }

    func scheduleImageLookahead(visibleIndex: Int) {
        mediaPreloadCoordinator.scheduleImageLookahead(for: videos, visibleIndex: visibleIndex)
    }

    func recordRecommendClick(_ video: VideoItem) {
        guard mode == .recommend else { return }
        HomeRecommendFeedbackCenter.shared.recordClick(
            video: video,
            source: libraryStore.homeRecommendFeedSourcePreference
        )
    }

}

private enum RecommendationUndoRecord {
    case feedback(
        video: VideoItem,
        metadata: HomeRecommendationFeedbackMetadata,
        kind: RecommendationFeedbackKind,
        reason: RecommendationFeedbackReason,
        feedIndex: Int?,
        retainedIndex: Int?,
        markerBeforeFeedRemoval: Int?,
        markerBeforeRetainedRemoval: Int?,
        accountIdentity: String
    )
    case blockUP(
        owner: VideoOwner,
        synchronizedRemoteBlock: Bool,
        expectedAccountMID: Int?,
        removedFeedEntries: [(index: Int, video: VideoItem)],
        removedRetainedEntries: [(index: Int, video: VideoItem)],
        markerBeforeFeedRemoval: Int?,
        markerBeforeRetainedRemoval: Int?
    )
}
