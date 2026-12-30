import Combine
import Foundation
import OSLog
import QuartzCore
import UIKit

struct VideoDetailTransientToast: Equatable {
    let id = UUID()
    let message: String
}

nonisolated struct VideoDetailPlaybackOptions: Equatable, Sendable {
    var recordsPlaybackHistory = true
    var resumesPlaybackHistory = true
    var usesStartupCaches = true
    static let performanceTest = VideoDetailPlaybackOptions(
        recordsPlaybackHistory: false, resumesPlaybackHistory: false, usesStartupCaches: false)
}

enum VideoDetailLoadIdentity: Equatable {
    case bvid(String)
    case aid(Int)
    case pgcEpisode(episodeID: Int, seasonID: Int?)
    var metricsMessage: String {
        switch self {
        case .bvid(let bvid): "bvid=\(bvid)"
        case .aid(let aid): "aid=\(aid)"
        case .pgcEpisode(let episodeID, let seasonID): "ep_id=\(episodeID),season_id=\(seasonID ?? 0)"
        }
    }
}

nonisolated enum VideoDetailLoadTimeoutError: Error, LocalizedError, Sendable {
    case playURL, related
    var errorDescription: String? {
        switch self {
        case .playURL: "获取播放地址超时，请稍后重试"
        case .related: "相关推荐加载超时"
        }
    }
}

nonisolated enum VideoDetailInteractionMutationKind: Equatable, Sendable { case like, coin, favorite, follow, triple }

nonisolated enum VideoDetailPlaybackHistorySelectionPolicy {
    static func preservesManualPage(manuallySelectedCID: Int?, currentCID: Int) -> Bool {
        manuallySelectedCID == currentCID
    }
}

nonisolated struct VideoDetailInteractionMutationConfirmation: Equatable, Sendable {
    let kind: VideoDetailInteractionMutationKind
    let state: VideoInteractionState
    var previousStat: VideoStat? = nil
    var optimisticStat: VideoStat? = nil
    func reconciling(_ refreshedState: VideoInteractionState) -> VideoInteractionState {
        var reconciled = refreshedState
        reconciled.staffFollowingByMID.merge(state.staffFollowingByMID) { _, confirmed in confirmed }
        switch kind {
        case .like: reconciled.isLiked = state.isLiked
        case .coin:
            reconciled.coinCount = max(refreshedState.coinCount, state.coinCount)
            if state.isLiked { reconciled.isLiked = true }
        case .favorite: reconciled.isFavorited = state.isFavorited
        case .follow: reconciled.isFollowing = state.isFollowing
        case .triple:
            if state.isLiked { reconciled.isLiked = true }
            reconciled.coinCount = max(refreshedState.coinCount, state.coinCount)
            if state.isFavorited { reconciled.isFavorited = true }
        }
        return reconciled
    }
    func reconcilingStat(_ refreshedStat: VideoStat?) -> VideoStat? {
        guard let refreshedStat, let previousStat, let optimisticStat else { return refreshedStat }
        let resolvedLike: Int? = {
            guard let refreshed = refreshedStat.like, let prev = previousStat.like, let opt = optimisticStat.like,
                opt != prev, refreshed == prev
            else { return refreshedStat.like }
            return opt
        }()
        let resolvedCoin: Int? = {
            guard let refreshed = refreshedStat.coin, let prev = previousStat.coin, let opt = optimisticStat.coin,
                opt != prev, refreshed == prev
            else { return refreshedStat.coin }
            return opt
        }()
        let resolvedFavorite: Int? = {
            guard let refreshed = refreshedStat.favorite, let prev = previousStat.favorite,
                let opt = optimisticStat.favorite, opt != prev, refreshed == prev
            else { return refreshedStat.favorite }
            return opt
        }()
        return VideoStat(
            view: refreshedStat.view, danmaku: refreshedStat.danmaku, reply: refreshedStat.reply,
            like: resolvedLike, coin: resolvedCoin, favorite: resolvedFavorite)
    }
}

nonisolated struct VideoDetailFavoriteFolderMutationConfirmation: Equatable, Sendable {
    static let defaultTTL: TimeInterval = 8.0
    let aid: Int
    let addedFolderIDs: Set<Int>
    let removedFolderIDs: Set<Int>
    let recordedAt: Date
    var ttl: TimeInterval = defaultTTL

    func isExpired(at now: Date = Date()) -> Bool {
        now.timeIntervalSince(recordedAt) > ttl
    }

    func isSatisfied(by folders: [FavoriteFolder]) -> Bool {
        // A partial response can omit folders. Every returned copy must agree.
        folders.allSatisfy { folder in
            (!addedFolderIDs.contains(folder.id) || folder.isFavorited)
                && (!removedFolderIDs.contains(folder.id) || !folder.isFavorited)
        }
    }

    func applying(to folders: [FavoriteFolder]) -> [FavoriteFolder] {
        folders.map { folder in
            if addedFolderIDs.contains(folder.id) {
                return folder.updatingFavorited(true)
            }
            if removedFolderIDs.contains(folder.id) {
                return folder.updatingFavorited(false)
            }
            return folder
        }
    }
}

nonisolated enum VideoDetailInteractionReliabilityPolicy {
    static func shouldVerifyAmbiguousMutationResult(after error: Error) -> Bool {
        if error is DecodingError { return true }
        if let apiError = error as? BiliAPIError {
            switch apiError {
            case .emptyData, .missingPayload: return true
            case .api(let code, _): return code == -500 || (500...599).contains(code)
            default: return false
            }
        }
        guard let urlError = error as? URLError else { return false }
        switch urlError.code {
        case .timedOut, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .networkConnectionLost,
            .notConnectedToInternet, .cannotLoadFromNetwork, .badServerResponse, .resourceUnavailable:
            return true
        default: return false
        }
    }
}

nonisolated enum VideoDetailPlaybackStartupRelease: Sendable { case firstFrame, failed }

nonisolated struct VideoDetailPlaybackStartupWaiter: Sendable {
    let acceptsFailure: Bool
    let continuation: CheckedContinuation<VideoDetailPlaybackStartupRelease?, Never>
}

extension UIApplication {
    var videoDetailKeyWindow: UIWindow? {
        playbackDetailForegroundKeyWindow
            ?? connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first(
                where: \.isPlaybackDetailPrimaryKeyWindow)
    }
}

@MainActor struct VideoDetailViewModelHolderCleanupActions {
    let viewModel: VideoDetailViewModel
    func makeCleanupPlayback() -> @Sendable () -> Void {
        { [viewModel] in Task { @MainActor [viewModel] in viewModel.stopPlaybackForDeallocation() } }
    }
}

@MainActor final class VideoDetailLaunchPreheater {
    static let shared = VideoDetailLaunchPreheater()
    static let defaultEntryTTL: CFTimeInterval = 4.0

    private struct Entry {
        let key: String
        let viewModel: VideoDetailViewModel
        let expiresAt: CFTimeInterval
        var expiryTask: Task<Void, Never>?
    }

    private let entryTTL: CFTimeInterval
    private var entry: Entry?

    init(entryTTL: CFTimeInterval = VideoDetailLaunchPreheater.defaultEntryTTL) {
        self.entryTTL = entryTTL
    }

    var hasActiveEntry: Bool { entry != nil }

    nonisolated static func launchKey(for video: VideoItem) -> String {
        if !video.bvid.isEmpty { return "bvid:\(video.bvid)" }
        if let ep = video.pgcEpisodeID, ep > 0 { return "pgc:\(ep)" }
        if let aid = video.aid, aid > 0 { return "aid:\(aid)" }
        return "id:\(video.id)"
    }

    @discardableResult
    func preheat(
        seedVideo: VideoItem, api: BiliAPIClient, libraryStore: LibraryStore, sessionStore: SessionStore,
        sponsorBlockService: SponsorBlockService, portraitFeed: PortraitFeedSession? = nil, startsLoad: Bool = true,
        now: CFTimeInterval = CACurrentMediaTime()
    ) -> VideoDetailViewModel {
        let key = Self.launchKey(for: seedVideo)
        if let existing = entry, existing.key == key, now <= existing.expiresAt,
            !existing.viewModel.isPlaybackInvalidatedForNavigation
        {
            VideoDetailViewModelHolder.applyPortraitFeedIfNeeded(
                existing.viewModel, portraitFeed: portraitFeed, seedVideo: seedVideo, libraryStore: libraryStore)
            return existing.viewModel
        }
        clear(reason: "replaced")
        let vm = VideoDetailViewModel(
            seedVideo: seedVideo, api: api, libraryStore: libraryStore, sessionStore: sessionStore,
            sponsorBlockService: sponsorBlockService)
        VideoDetailViewModelHolder.applyPortraitFeedIfNeeded(
            vm, portraitFeed: portraitFeed, seedVideo: seedVideo, libraryStore: libraryStore)
        if startsLoad {
            vm.beginFastStartLaunchSynchronously()
        }
        let ttl = entryTTL
        let expiryTask: Task<Void, Never>? =
            ttl > 0
            ? Task { @MainActor [weak self, weak vm] in
                try? await Task.sleep(nanoseconds: UInt64((ttl * 1_000_000_000).rounded()))
                guard !Task.isCancelled, let self, let current = self.entry, current.viewModel === vm else { return }
                self.clear(reason: "expired")
            }
            : nil
        entry = Entry(key: key, viewModel: vm, expiresAt: now + ttl, expiryTask: expiryTask)
        return vm
    }

    func claim(for seedVideo: VideoItem, now: CFTimeInterval = CACurrentMediaTime()) -> VideoDetailViewModel? {
        guard let current = entry else { return nil }
        if now > current.expiresAt || current.viewModel.isPlaybackInvalidatedForNavigation {
            clear(reason: "expiredOnClaim")
            return nil
        }
        guard current.key == Self.launchKey(for: seedVideo) else { return nil }
        current.expiryTask?.cancel()
        entry = nil
        return current.viewModel
    }

    func clear(reason _: String) {
        guard let current = entry else { return }
        current.expiryTask?.cancel()
        entry = nil
        current.viewModel.markExitingVideoDetailRoute()
        current.viewModel.stopPlaybackForNavigation()
    }
}

@MainActor final class VideoDetailViewModelHolder: ObservableObject {
    @Published var viewModel: VideoDetailViewModel?
    private var cleanupPlayback: (@Sendable () -> Void)?
    init(preheatedViewModel: VideoDetailViewModel? = nil) {
        if let vm = preheatedViewModel {
            viewModel = vm
            VideoDetailPlaybackLocator.currentViewModel = vm
            cleanupPlayback = VideoDetailViewModelHolderCleanupActions(viewModel: vm).makeCleanupPlayback()
        }
    }
    static func applyPortraitFeedIfNeeded(
        _ vm: VideoDetailViewModel, portraitFeed: PortraitFeedSession?, seedVideo: VideoItem,
        libraryStore: LibraryStore
    ) {
        guard let portraitFeed, vm.portraitFeed !== portraitFeed else { return }
        vm.portraitFeed = portraitFeed
        portraitFeed.activate(owner: vm)
        let unifiedLayout = PortraitFeedChromePolicy.usesUnifiedPortraitToolbarLayout(
            isPortraitFeedActive: true, allowsVerticalPaging: portraitFeed.allowsVerticalPaging)
        vm.portraitFeedTopToolbarModel.update(
            isPortraitFeedActive: true,
            isSwipeFeedMode: unifiedLayout,
            showsHomePageSwitcher: PortraitFeedChromePolicy.showsHomePageSwitcher(
                isPortraitFeedActive: true, allowsVerticalPaging: portraitFeed.allowsVerticalPaging),
            isVisible: true,
            interactionCounts: PortraitFeedInteractionCounts(
                enabled: VideoDetailActionStripLayoutPolicy.effectiveShowsActionCounts(
                    settingEnabled: libraryStore.showsVideoDetailActionCounts,
                    userInterfaceIdiom: UIDevice.current.userInterfaceIdiom),
                stat: seedVideo.stat))
    }
    func configure(
        seedVideo: VideoItem, api: BiliAPIClient, libraryStore: LibraryStore, sessionStore: SessionStore,
        sponsorBlockService: SponsorBlockService,
        playbackOptions: VideoDetailPlaybackOptions = VideoDetailPlaybackOptions(),
        portraitFeed: PortraitFeedSession? = nil,
        returnsToPortraitSwipeFeedOnPop: Bool = false,
        initialPortraitDetailResumeTime: TimeInterval? = nil
    ) {
        if let existingVM = viewModel {
            Self.applyPortraitFeedIfNeeded(
                existingVM, portraitFeed: portraitFeed, seedVideo: seedVideo, libraryStore: libraryStore)
            return
        }
        let vm = VideoDetailViewModel(
            seedVideo: seedVideo, api: api, libraryStore: libraryStore, sessionStore: sessionStore,
            sponsorBlockService: sponsorBlockService, playbackOptions: playbackOptions)
        vm.returnsToPortraitSwipeFeedOnPop = returnsToPortraitSwipeFeedOnPop
        if let initialPortraitDetailResumeTime, initialPortraitDetailResumeTime > 0.25 {
            vm.pendingPlaybackHistoryResumeTime = initialPortraitDetailResumeTime
            vm.pendingPlaybackHistoryResumeCID = seedVideo.cid
        }
        if let retainedSession = SystemMiniPlayerCoordinator.shared.claimSessionIfMatching(for: seedVideo) {
            vm.adoptRetainedMiniPlayerSession(retainedSession)
        }
        Self.applyPortraitFeedIfNeeded(
            vm, portraitFeed: portraitFeed, seedVideo: seedVideo, libraryStore: libraryStore)
        viewModel = vm
        VideoDetailPlaybackLocator.currentViewModel = vm
        cleanupPlayback = VideoDetailViewModelHolderCleanupActions(viewModel: vm).makeCleanupPlayback()
    }
    deinit { cleanupPlayback?() }
}

/// The sheet and playback chrome observe the same selection without subscribing to every player update.
@MainActor final class PortraitCommentPresentation: ObservableObject {
    @Published var subject: CommentsSheetSubject?

    func matches(_ candidate: CommentsSheetSubject, target: VideoDetailCommentTarget?) -> Bool {
        guard let target, subject?.id == candidate.id else { return false }
        return candidate.commentOID == target.oid && candidate.commentType == target.type
    }
}

@MainActor final class VideoDetailViewModel: ObservableObject {
    static let danmakuSegmentDuration: TimeInterval = 6 * 60
    static let relatedRecommendationsLimit = 20
    static let minimumExpandedRelatedCount = relatedRecommendationsLimit
    static let qualitySwitchWarmupTimeout: TimeInterval = 1.15
    static let hlsRenditionPrebuildDelayNanoseconds: UInt64 = 850_000_000
    static let hlsRenditionPrebuildStepNanoseconds: UInt64 = 360_000_000
    static let hlsRenditionPrebuildTimeout: TimeInterval = 0.78
    static let playbackTransitionReleaseDelayNanoseconds: UInt64 = 220_000_000
    static let playbackTransitionFadeDurationNanoseconds: UInt64 = 280_000_000
    static let playbackTransitionMaximumRetainNanoseconds: UInt64 = 6_000_000_000
    static let playbackRecoveryReloadAttemptLimit = 2
    static let renderStoreSyncCoalescingDelayNanoseconds: UInt64 = 16_000_000
    @Published var detail: VideoItem {
        didSet {
            if oldValue.bvid != detail.bvid {
                portraitFeed?.synchronizeCurrentVideo(detail)
            }
            if let subject = portraitComments.subject,
                oldValue.bvid != detail.bvid || !portraitComments.matches(subject, target: commentTarget)
            {
                portraitComments.subject = nil
            }
            refreshDetailDisplayMetrics()
            if isPortraitFeedPresentationActive {
                scheduleRenderStoreSync([.description, .playback, .danmaku])
            } else {
                scheduleRenderStoreSync([.description, .playback, .networkDiagnostics, .danmaku])
            }
        }
    }
    @Published var playVariants: [PlayVariant] = [] { didSet { scheduleRenderStoreSync(.playback) } }
    @Published var selectedPlayVariant: PlayVariant? {
        didSet { scheduleRenderStoreSync([.playback, .networkDiagnostics]) }
    }
    let commentsRenderStore = VideoDetailCommentsRenderStore()
    let relatedRenderStore = VideoDetailRelatedRenderStore()
    let interactionRenderStore = VideoDetailInteractionRenderStore()
    let playbackRenderStore = VideoDetailPlaybackRenderStore()
    let commentThreadRenderStore = VideoDetailCommentThreadRenderStore()
    let favoriteFolderRenderStore = VideoDetailFavoriteFolderRenderStore()
    let danmakuSettingsRenderStore = VideoDetailDanmakuSettingsRenderStore()
    let danmakuRenderStore = VideoDetailDanmakuRenderStore()
    let subtitleRenderStore = VideoDetailSubtitleStore()
    let networkDiagnosticsRenderStore = VideoDetailNetworkDiagnosticsRenderStore()
    let descriptionRenderStore = VideoDetailDescriptionRenderStore()
    let playerIdentityRenderStore = VideoDetailPlayerIdentityRenderStore()
    var detailDisplayMetrics = VideoDetailDisplayMetrics()
    var uploaderProfile: UploaderProfile? { didSet { refreshUploaderFanCountText() } }
    var uploaderFanCountText = "粉丝 -" { didSet { scheduleRenderStoreSync(.description) } }
    var didRecordDetailLoadedEvent = false
    var didInferSelectedCIDFromWebPage = false
    var isInitialLoadInFlight = false
    var hasResolvedDetailMetadata = false { didSet { scheduleRenderStoreSync(.description) } }
    var related: [VideoItem] = [] {
        didSet {
            relatedRenderStore.updateRelated(related)
            portraitFeed?.appendRelatedVideosIfNeeded(related, for: detail.bvid)
        }
    }
    var relatedState: LoadingState = .idle { didSet { relatedRenderStore.updateState(relatedState) } }
    var lastRelatedLoadTimedOut = false { didSet { relatedRenderStore.updateTimedOut(lastRelatedLoadTimedOut) } }
    var relatedLoadingTask, relatedRefreshTask, relatedPreloadTask, relatedArtworkPrefetchTask: Task<Void, Never>?
    var relatedLoadingGeneration = 0
    var relatedRefreshGeneration = 0
    var relatedPreloadGeneration = 0
    var relatedArtworkPrefetchGeneration = 0
    var commentListState = VideoDetailCommentListState()
    let replyPreviewHydrator = CommentReplyPreviewHydrator()
    var replyThreads: [Int: [Comment]] = [:] { didSet { scheduleCommentThreadRenderStoreSync() } }
    var replyThreadStates: [Int: LoadingState] = [:] { didSet { scheduleCommentThreadRenderStoreSync() } }
    var replyThreadPages: [Int: Int] = [:]
    var replyThreadOffsets: [Int: String] = [:]
    var replyThreadHasMore: [Int: Bool] = [:] { didSet { scheduleCommentThreadRenderStoreSync() } }
    var replyThreadSorts: [Int: CommentSort] = [:] { didSet { scheduleCommentThreadRenderStoreSync() } }
    var replyThreadFoldCards: [Int: CommentFoldCard] = [:] { didSet { scheduleCommentThreadRenderStoreSync() } }
    var replyThreadLoadingFoldIDs: Set<Int> = [] { didSet { scheduleCommentThreadRenderStoreSync() } }
    var replyThreadLoadTokens: [Int: UUID] = [:]
    var dialogThreads: [String: [Comment]] = [:] { didSet { scheduleCommentThreadRenderStoreSync() } }
    var dialogThreadStates: [String: LoadingState] = [:] { didSet { scheduleCommentThreadRenderStoreSync() } }
    var dialogThreadOffsets: [String: String] = [:]
    var dialogThreadHasMore: [String: Bool] = [:] { didSet { scheduleCommentThreadRenderStoreSync() } }
    var dialogThreadLoadTokens: [String: UUID] = [:]
    var commentThreadStateVersion = 0
    var isBatchingCommentThreadUpdates = false
    var commentThreadSyncScheduled = false
    var deepLinkCommentThreadAnchor: VideoDetailCommentThreadAnchor?
    let commentActionCoordinator = CommentActionCoordinator()
    @Published var selectedCID: Int? { didSet { scheduleRenderStoreSync(.playback) } }
    @Published var state: LoadingState = .idle { didSet { scheduleRenderStoreSync(.playback) } }
    @Published var playURLState: LoadingState = .idle {
        didSet {
            scheduleRenderStoreSync(.playback)
            if playURLState.isLoading {
                beginPlaybackStartupAttempt()
            } else if case .failed = playURLState {
                finishPlaybackStartupWaiters(with: .failed)
            }
        }
    }
    @Published var isSwitchingPlayQuality = false { didSet { scheduleRenderStoreSync(.playback) } }
    @Published var pendingPlayVariantID: String? { didSet { scheduleRenderStoreSync(.playback) } }
    @Published var playbackContentMode: PlayerPlaybackContentMode = .video {
        didSet { scheduleRenderStoreSync([.playback, .networkDiagnostics, .danmaku]) }
    }
    @Published var isSwitchingVideoListenMode = false { didSet { scheduleRenderStoreSync(.playback) } }
    @Published var isShowingSubtitleSelection = false
    @Published var isShowingQualitySelection = false
    @Published var isShowingCastSelection = false
    @Published var repostComposerTarget: BiliRepostTarget?
    @Published var videoListenAudioVariants: [VideoListenAudioVariant] = []
    @Published var selectedVideoListenAudioPreferenceKey: String?
    var automaticVideoListenAudioVariantID: String?
    var failedVideoListenAudioVariantIDs = Set<String>()
    var pendingVideoListenPlaybackIntent, pendingAutomaticPlaybackIntent: Bool?
    var autoPlayRelatedVisitedKeys = Set<String>()
    var playbackCompletionTask: Task<Void, Never>?
    var playbackCompletionTaskToken: UUID?
    @Published var videoListenPgcSeasonInfo: PgcSeasonInfo?
    var videoListenPgcSeasonID: Int?
    @Published var videoListenQueueSession: VideoListenQueueSession
    var videoListenQueueTask, videoListenContentSwitchTask, videoListenSleepTimerTask: Task<Void, Never>?
    var videoListenQueueTaskGeneration = 0
    @Published var videoListenSleepTimerOption: VideoListenSleepTimerOption = .off
    @Published var videoListenSleepTimerDeadline: Date?
    let videoListenPlaybackSessionStore: VideoListenPlaybackSessionStore
    var pendingVideoListenPlaybackSessionState: VideoListenPlaybackSessionState?
    @Published var interactionState = VideoInteractionState() {
        didSet { scheduleRenderStoreSync([.interaction, .description]) }
    }
    @Published var interactionMessage: String? { didSet { scheduleRenderStoreSync(.interaction) } }
    @Published var isMutatingInteraction = false {
        didSet { scheduleRenderStoreSync([.interaction, .favoriteFolder, .description]) }
    }
    var isMutatingLike = false {
        didSet {
            refreshInteractionMutationAggregate()
            scheduleRenderStoreSync(.interaction)
        }
    }
    var isMutatingCoin = false {
        didSet {
            refreshInteractionMutationAggregate()
            scheduleRenderStoreSync(.interaction)
        }
    }
    var isMutatingFavorite = false {
        didSet {
            refreshInteractionMutationAggregate()
            scheduleRenderStoreSync([.interaction, .favoriteFolder])
        }
    }
    var isMutatingFollow = false {
        didSet {
            refreshInteractionMutationAggregate()
            scheduleRenderStoreSync([.interaction, .description])
        }
    }
    var mutatingFollowMIDs: Set<Int> = [] {
        didSet {
            scheduleRenderStoreSync([.interaction, .description])
        }
    }
    var interactionMutationRevision = 0
    @Published var favoriteFolders: [FavoriteFolder] = [] { didSet { scheduleRenderStoreSync(.favoriteFolder) } }
    @Published var favoriteFolderState: LoadingState = .idle { didSet { scheduleRenderStoreSync(.favoriteFolder) } }
    var pendingFavoriteFolderConfirmation: VideoDetailFavoriteFolderMutationConfirmation?
    let playbackSession = PlaybackSession()
    var stablePlayerIdentity: String?
    var stablePlayerErrorCancellable, stablePlayerFirstFrameCancellable: AnyCancellable?
    @Published var stablePlayerViewModel: PlayerStateViewModel? {
        didSet {
            playbackSession.replaceActivePlayer(with: stablePlayerViewModel)
            cleanupStablePlaybackBeforeDeinit = stablePlayerViewModel.map { player in
                { @Sendable in Task { @MainActor [player] in player.stop(reason: .deallocated) } }
            }
            scheduleRenderStoreSync([.networkDiagnostics, .playerIdentity])
        }
    }
    @Published var playbackFallbackMessage: String? {
        didSet { scheduleRenderStoreSync([.interaction, .networkDiagnostics]) }
    }
    @Published var transientFeedbackToast: VideoDetailTransientToast?
    /// Set by the portrait player's comment button; the detail page presents the comment sheet for it (Issue #78).
    let portraitComments = PortraitCommentPresentation()
    var danmakuItems: [DanmakuItem] = []
    var danmakuItemsRevision = 0
    var danmakuMaskInfo: VideoPlayerDanmakuMaskInfo?
    @Published var danmakuState: LoadingState = .idle
    @Published var isDanmakuEnabled = true {
        didSet { scheduleRenderStoreSync([.playback, .danmakuSettings, .danmaku]) }
    }
    @Published var danmakuSettings: DanmakuSettings = .default {
        didSet { scheduleRenderStoreSync([.danmakuSettings, .danmaku]) }
    }
    var danmakuTask, danmakuStartupLoadTask, danmakuPrefetchTask: Task<Void, Never>?
    var danmakuStartupLoadToken: UUID?
    var danmakuLoadGeneration = 0
    var danmakuSegmentTasks: [Int: Task<Void, Never>] = [:]
    var loadedDanmakuSegments = Set<Int>()
    var loadingDanmakuSegments = Set<Int>()
    var danmakuSegmentItems: [Int: [DanmakuItem]] = [:]
    var didFallbackToFullDanmakuLoad = false
    var lastDanmakuScheduleKey: DanmakuScheduleKey?
    var isDanmakuUnderPlaybackLoad = false
    var isDanmakuClosedByOwner = false
    var danmakuDraftsByCID: [Int: String] = [:]
    var lastDanmakuSentAt: Date?
    @Published var detailLoadElapsedMilliseconds: Int? { didSet { scheduleRenderStoreSync(.networkDiagnostics) } }
    @Published var playURLElapsedMilliseconds: Int? { didSet { scheduleRenderStoreSync(.networkDiagnostics) } }
    @Published var relatedElapsedMilliseconds: Int? { didSet { scheduleRenderStoreSync(.networkDiagnostics) } }
    @Published var lastPlayURLSource: String? { didSet { scheduleRenderStoreSync(.networkDiagnostics) } }
    var currentPlayURLData: PlayURLData?
    @Published var resumeDiagnostics: PlaybackResumeDiagnostics = .none {
        didSet { scheduleRenderStoreSync(.networkDiagnostics) }
    }
    let api: BiliAPIClient
    let libraryStore: LibraryStore
    let sessionStore: SessionStore
    let sponsorBlockService: SponsorBlockService
    let playbackOptions: VideoDetailPlaybackOptions
    var backgroundTasks = [UUID: Task<Void, Never>]()
    var pageLoadingTask, detailLoadingTask, playVariantSwitchTask, commentsLoadingTask, commentMediaPrefetchTask: Task<Void, Never>?
    var pageLoadingToken, detailLoadingToken, commentsLoadingToken, playVariantSwitchToken: UUID?
    var startupPlayURLTask: Task<PlayURLData, Error>?
    var startupPlayURLTaskKey: String?
    var startupPlayURLRequestLease: StartupPlayURLRequestLease?
    // One playback load may share or replace multiple network requests.
    struct PlaybackLoad: Sendable {
        let bvid: String
        let generation: Int
    }
    private var playbackLoadGeneration = 0
    var currentPlaybackLoad: PlaybackLoad { PlaybackLoad(bvid: detail.bvid, generation: playbackLoadGeneration) }

    @discardableResult func beginPlaybackLoad() -> PlaybackLoad {
        playbackLoadGeneration &+= 1
        return currentPlaybackLoad
    }

    func isCurrentPlaybackLoad(_ load: PlaybackLoad, cid: Int? = nil, page: Int? = nil) -> Bool {
        load.generation == playbackLoadGeneration && isCurrentPlaybackContext(bvid: load.bvid, cid: cid, page: page)
    }

    var startupPlayURLGeneration = 0
    var cloudHistoryResumeTask: Task<VideoHistoryProgress?, Never>?
    var cloudHistoryResumeTaskAid: Int?
    var hlsRenditionPrebuildTask: Task<Void, Never>?
    var hlsRenditionPrebuildGeneration = 0
    var filterCancellable, sponsorBlockCancellable: AnyCancellable?
    var sponsorBlockTask, sponsorBlockSubtitleFetchTask: Task<Void, Never>?
    var sponsorBlockSegments: [SponsorBlockSegment] = []
    var sponsorBlockRemoteSegments: [SponsorBlockSegment] = []
    var sponsorBlockViewPoints: [VideoViewPoint] = []
    var sponsorBlockLocalSubtitleCues: [VideoSubtitleCue] = []
    var sponsorBlockSubtitleCueCID: Int?
    var sponsorBlockIdentity: String?
    var sponsorBlockGeneration = 0
    var playbackTransitionPlayerViewModel: PlayerStateViewModel? { didSet { scheduleRenderStoreSync(.playerIdentity) } }
    var playbackTransitionSnapshot: PlaybackTransitionSnapshot? { didSet { scheduleRenderStoreSync(.playerIdentity) } }
    var playbackTransitionFallbackCoverURL: URL? { didSet { scheduleRenderStoreSync(.playerIdentity) } }
    var playbackTransitionOpacity = 0.0 { didSet { scheduleRenderStoreSync(.playerIdentity) } }
    var playbackTransitionReleaseTask: Task<Void, Never>?
    var playbackTransitionReleaseGeneration = 0
    var playbackStartupRelease: VideoDetailPlaybackStartupRelease?
    var playbackStartupWaiters: [UUID: VideoDetailPlaybackStartupWaiter] = [:]
    var didSelectPlayVariantManually = false
    var manuallySelectedPlayVariantQuality: Int?
    var failedPlayVariantIDs = Set<String>()
    var playbackRecoveryAttemptCount = 0
    var playbackRecoveryCoordinator = VideoDetailPlaybackRecoveryCoordinator()
    var lastBufferingCDNRefreshCount = 0
    var playbackRecoveryReloadTask, bufferingCDNRefreshTask: Task<Void, Never>?
    var playbackRecoveryReloadGeneration = 0
    var bufferingCDNRefreshGeneration = 0
    var renderStoreSyncTask: Task<Void, Never>?
    var pendingRenderStoreSyncs: VideoDetailRenderStoreSyncMask = []
    var renderStoreSyncGeneration = 0
    var isPlaybackInvalidatedForNavigation = false
    var isPlaybackTerminatedForNavigation = false
    var isPlaybackStopPending = false
    var hasCompletedNavigationExitTransition = false
    var shouldResumePlaybackAfterCancelledNavigation = false
    var pendingNavigationResumeTime: TimeInterval?
    var hasPendingNavigationInterruption = false
    var isExitingVideoDetailRoute = false
    var didTransferToSystemMiniPlayer = false
    var pendingPlaybackHistoryResumeTime: TimeInterval?
    var pendingPlaybackHistoryResumeCID: Int?
    var didResolveCloudHistoryResume = false
    var isAwaitingInitialManualPlayback = false
    var isAwaitingRelatedVideoReturnPlayback = false
    /// Set when the page was opened in the portrait player from the home feed, or entered it from its 竖屏
    /// button (Issue #78).
    var portraitFeed: PortraitFeedSession?
    /// True when this standard video detail page was pushed on top of 「刷视频」 (`PortraitFeedDetailRoute`), so
    /// popping via official swipe-back or bottom-left button returns directly to 「刷视频」.
    var returnsToPortraitSwipeFeedOnPop = false
    var portraitFeedDetailActions: PortraitFeedDetailActions?
    let portraitFeedTopToolbarModel = PortraitFeedTopToolbarModel()
    /// Comments and related videos are not reloaded while swiping; collapsing to the detail page loads them.
    var portraitFeedNeedsInlineContentReload = false
    var portraitFeedStandbyEntry: PortraitFeedStandbyEntry?
    var portraitFeedStandbyTask: Task<Void, Never>?
    var manuallySelectedPageCID: Int?
    var uploaderInteractionTask: Task<Void, Never>?
    var uploaderInteractionLoadIdentity: String?
    var uploaderInteractionLoadGeneration = 0
    var videoTags: [VideoTag] = [] { didSet { scheduleRenderStoreSync(.description) } }
    var tagsLoadingTask: Task<Void, Never>?
    var tagsLoadIdentity: String?
    var tagsLoadGeneration = 0
    var lastUserSeekAt: Date?
    var detailLoadStartTime, playURLLoadStartTime, relatedLoadStartTime: CFTimeInterval?
    var isRouteRemovedFromNavigationStack: (() -> Bool)?
    var playerWindowFrameProvider: (() -> (frame: CGRect?, window: UIWindow?))?
    private var cleanupStablePlaybackBeforeDeinit: (@Sendable () -> Void)?
    let relatedLoadTimeoutNanoseconds: UInt64 = 5_000_000_000
    init(
        seedVideo: VideoItem, api: BiliAPIClient, libraryStore: LibraryStore, sessionStore: SessionStore,
        sponsorBlockService: SponsorBlockService,
        playbackOptions: VideoDetailPlaybackOptions = VideoDetailPlaybackOptions(),
        videoListenPlaybackSessionStore: VideoListenPlaybackSessionStore? = nil
    ) {
        self.detail = seedVideo
        self.selectedCID = seedVideo.historyCID ?? seedVideo.cid ?? seedVideo.pages?.first?.cid
        self.videoListenQueueSession = VideoListenQueueSession(seedVideo: seedVideo)
        self.videoListenPlaybackSessionStore = videoListenPlaybackSessionStore ?? VideoListenPlaybackSessionStore()
        self.api = api
        self.libraryStore = libraryStore
        self.sessionStore = sessionStore
        self.sponsorBlockService = sponsorBlockService
        self.playbackOptions = playbackOptions
        if playbackOptions.resumesPlaybackHistory, let resumeTime = seedVideo.historyResumeTime, resumeTime > 0.25 {
            pendingPlaybackHistoryResumeTime = resumeTime
            pendingPlaybackHistoryResumeCID = seedVideo.historyCID ?? selectedCID
        }
        self.isDanmakuEnabled = libraryStore.danmakuEnabled
        self.danmakuSettings = libraryStore.danmakuSettings
        self.commentListState.selectedSort = libraryStore.defaultCommentSort
        self.isAwaitingInitialManualPlayback = !libraryStore.videoDetailAutoplayEnabled
        refreshDetailDisplayMetrics()
        refreshUploaderFanCountText()
        configureLifecycleBindings()
        syncAllRenderStores()
    }
    deinit {
        videoListenQueueTask?.cancel()
        videoListenContentSwitchTask?.cancel()
        videoListenSleepTimerTask?.cancel()
        playbackCompletionTask?.cancel()
        cleanupStablePlaybackBeforeDeinit?()
        playbackTransitionReleaseTask?.cancel()
        portraitFeedStandbyTask?.cancel()
        if let standbyEntry = portraitFeedStandbyEntry {
            Task { @MainActor [player = standbyEntry.playerViewModel] in player.stop(reason: .deallocated) }
        }
        if let transitionPlayer = playbackTransitionPlayerViewModel {
            Task { @MainActor [transitionPlayer] in transitionPlayer.stop(reason: .deallocated) }
        }
        Task { @MainActor in VideoDetailRotationWindowMask.remove() }
        backgroundTasks.values.forEach { $0.cancel() }
        pageLoadingTask?.cancel()
        detailLoadingTask?.cancel()
        playVariantSwitchTask?.cancel()
        commentsLoadingTask?.cancel()
        startupPlayURLRequestLease?.invalidate()
        startupPlayURLTask?.cancel()
        cloudHistoryResumeTask?.cancel()
        hlsRenditionPrebuildTask?.cancel()
        playbackRecoveryReloadTask?.cancel()
        bufferingCDNRefreshTask?.cancel()
        renderStoreSyncTask?.cancel()
        playbackStartupWaiters.values.forEach { $0.continuation.resume(returning: nil) }
        relatedLoadingTask?.cancel()
        relatedRefreshTask?.cancel()
        relatedPreloadTask?.cancel()
        relatedArtworkPrefetchTask?.cancel()
        uploaderInteractionTask?.cancel()
        tagsLoadingTask?.cancel()
        sponsorBlockTask?.cancel()
        sponsorBlockSubtitleFetchTask?.cancel()
        danmakuTask?.cancel()
        danmakuStartupLoadTask?.cancel()
        danmakuPrefetchTask?.cancel()
        commentMediaPrefetchTask?.cancel()
        danmakuSegmentTasks.values.forEach { $0.cancel() }
        Self.cancelMediaWarmupsPreservingCache()
    }
    nonisolated static func playURLLoadTimeoutNanoseconds(for environment: PlaybackEnvironment = .current) -> UInt64 {
        environment.shouldPreferConservativePlayback ? 8_000_000_000 : 6_500_000_000
    }
    var playURLLoadTimeoutNanoseconds: UInt64 { Self.playURLLoadTimeoutNanoseconds() }
    var hasMoreComments: Bool { !commentsEnd }
    var shouldUseCompactRelatedArtwork: Bool { PlaybackEnvironment.current.shouldPreferConservativePlayback }
    var shouldShowEmptyCommentsState: Bool {
        guard didCompleteInitialCommentLoad, comments.isEmpty, commentState == .loaded else { return false }
        return detail.stat?.reply.map { $0 == 0 && commentsEnd } ?? commentsEnd
    }
    var shouldShowCommentReloadPrompt: Bool {
        didCompleteInitialCommentLoad && comments.isEmpty && commentState == .loaded && !shouldShowEmptyCommentsState
    }
    private func configureLifecycleBindings() {
        let goodsAndMentionFilter = Publishers.CombineLatest4(
            libraryStore.$blocksGoodsComments, libraryStore.$blocksPinnedLotteryComments,
            libraryStore.$blocksAtOnlyComments, libraryStore.$blockedCommentAtLimit)
        let keywordAndBlacklistFilter = Publishers.CombineLatest(
            libraryStore.$blockedCommentKeywords, libraryStore.$blockedCommentAuthorMIDs)
        filterCancellable = Publishers.CombineLatest(goodsAndMentionFilter, keywordAndBlacklistFilter).map {
            left, right in
            BiliCommentFilterPolicy(
                blocksGoodsComments: left.0, blocksPinnedLotteryComments: left.1, blocksAtOnlyComments: left.2,
                blockedAtMentionLimit: left.3, blockedKeywords: right.0, blockedAuthorMIDs: right.1)
        }.removeDuplicates().dropFirst().sink { [weak self] policy in
            guard self?.isPlaybackInvalidatedForNavigation != true else { return }
            self?.refilterLoadedComments(policy: policy)
        }
        let sbCore = Publishers.CombineLatest4(
            libraryStore.$sponsorBlockEnabled, libraryStore.$sponsorBlockDataSourceMode,
            libraryStore.$sponsorBlockServerURL, libraryStore.$sponsorBlockEnabledCategories)
        let sbLocal = Publishers.CombineLatest4(
            libraryStore.$sponsorBlockLocalChaptersEnabled, libraryStore.$sponsorBlockLocalCommentsEnabled,
            libraryStore.$sponsorBlockLocalDanmakuEnabled, libraryStore.$sponsorBlockLocalSubtitlesEnabled)
        sponsorBlockCancellable = Publishers.CombineLatest(sbCore, sbLocal).map { core, local in
            SponsorBlockConfig(
                isEnabled: core.0, dataSourceMode: core.1, customServerURL: core.2, enabledCategories: core.3,
                localChaptersEnabled: local.0, localCommentsEnabled: local.1,
                localDanmakuEnabled: local.2, localSubtitlesEnabled: local.3)
        }.removeDuplicates().dropFirst().sink { [weak self] config in
            guard let self, !self.isPlaybackInvalidatedForNavigation else { return }
            self.stablePlayerViewModel?.setSponsorBlockEnabled(config.isEnabled)
            if config.isEnabled {
                self.scheduleSponsorBlockSegmentsAfterFirstFrame()
            } else {
                self.resetSponsorBlockSegments()
            }
        }
    }
    /// Runs the synchronous fast-start prologue right at `routeOpen` (`t = 0ms`) before `NavigationStack` push
    /// occupies `@MainActor`, dispatching `PlayURL` lookup and `LocalHLSBridge.prebuildRoutePlan` off-MainActor.
    func beginFastStartLaunchSynchronously() {
        guard !isPlaybackInvalidatedForNavigation, !isInitialLoadInFlight, state == .idle else { return }
        if playbackOptions.recordsPlaybackHistory { libraryStore.recordSessionWatchedVideo(bvid: detail.bvid) }
        discardTerminatedStablePlayerIfNeeded()
        if detailLoadStartTime == nil {
            detailLoadStartTime = CACurrentMediaTime()
            detailLoadElapsedMilliseconds = nil
        }
        didRecordDetailLoadedEvent = false
        PlayerMetricsLog.record(.detailLoadStart, metricsID: detail.bvid, title: detail.title)
        schedulePgcPlaybackSigningKeyWarmup()
        if libraryStore.videoDetailAutoplayEnabled,
            ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil
        {
            PlaybackAudioSession.shared.prewarmIfNeeded()
        }
        var fastStartSource = "seed"
        if selectedCID == nil, playbackOptions.usesStartupCaches, !detail.isPGCEpisode, !detail.bvid.isEmpty,
            let cachedDetail = VideoPreloadCenter.shared.peekCachedDetail(for: detail.bvid)
        {
            detail = detail.mergingFilledValues(from: cachedDetail)
            hasResolvedDetailMetadata = true
            syncCommentsRenderStore()
            selectedCID = selectedCID ?? cachedDetail.pages?.first?.cid ?? cachedDetail.cid
            fastStartSource = "cache"
        }
        if activateCurrentDetailForFastStart(source: fastStartSource) {
            beginCloudHistoryResumeFetchIfNeeded()
            scheduleUploaderAndInteractionLoadIfNeeded()
            scheduleTagsLoadIfNeeded()
            scheduleFullDetailLoadIfNeeded(priority: .utility, waitsForFirstFrame: libraryStore.videoDetailAutoplayEnabled)
            beginInitialCommentsLoadIfNeeded(waitForPlaybackStart: true)
            if beginFastStartPlayURLOffMainActorIfEligible() {
                return
            }
            Task(priority: .userInitiated) { [weak self] in await self?.loadPlayURLIfNeeded() }
            return
        }
        if playbackOptions.usesStartupCaches, !detail.isPGCEpisode, !detail.bvid.isEmpty,
            !detail.bvid.hasPrefix("av"), selectedCID == nil
        {
            let bvid = detail.bvid
            let api = self.api
            let preferredQuality = adaptiveStartupPreferredQuality
            let shouldRaceWebPage = canRaceWebPagePlayInfoForMissingCID
            trackBackgroundTask(
                Task.detached(priority: .userInitiated) {
                    async let detailFetch: VideoItem? = try? await VideoPreloadCenter.shared.detail(
                        for: bvid, api: api, priority: .userInitiated)
                    async let webpageFetch: PlayURLData? =
                        shouldRaceWebPage
                        ? await VideoPreloadCenter.shared.webpagePlayInfo(
                            for: bvid, api: api, preferredQuality: preferredQuality, priority: .userInitiated)
                        : nil
                    _ = await (detailFetch, webpageFetch)
                })
        }
        Task(priority: .userInitiated) { [weak self] in await self?.load() }
    }
    func load() async {
        guard !isPlaybackInvalidatedForNavigation else { return }
        if playbackOptions.recordsPlaybackHistory { libraryStore.recordSessionWatchedVideo(bvid: detail.bvid) }
        discardTerminatedStablePlayerIfNeeded()
        if isInitialLoadInFlight || state == .loading { return }
        if state == .loaded {
            await resumeLoadedDetailIfNeeded()
            return
        }
        isInitialLoadInFlight = true
        defer { isInitialLoadInFlight = false }
        if detailLoadStartTime == nil {
            detailLoadStartTime = CACurrentMediaTime()
            detailLoadElapsedMilliseconds = nil
            didRecordDetailLoadedEvent = false
            PlayerMetricsLog.record(.detailLoadStart, metricsID: detail.bvid, title: detail.title)
        }
        schedulePgcPlaybackSigningKeyWarmup()
        if libraryStore.videoDetailAutoplayEnabled,
            ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil
        {
            PlaybackAudioSession.shared.prewarmIfNeeded()
        }
        if activateCurrentDetailForFastStart(source: "seed") {
            await startPlaybackAfterFastStartActivation()
            return
        }
        scheduleDetailAndPlaybackPreloadIfMissingCID(priority: .userInitiated)
        if playbackOptions.usesStartupCaches, detail.isPGCEpisode, let epID = detail.pgcEpisodeID,
            let cachedPGC = await VideoPreloadCenter.shared.cachedPgcResolvedVideo(
                episodeID: epID, seasonID: detail.pgcSeasonID, title: detail.title, cover: detail.pic)
        {
            detail = detail.mergingFilledValues(from: cachedPGC)
            hasResolvedDetailMetadata = true
            syncCommentsRenderStore()
            selectedCID = selectedCID ?? cachedPGC.pages?.first?.cid ?? cachedPGC.cid
            if activateCurrentDetailForFastStart(source: "pgcCache") {
                await startPlaybackAfterFastStartActivation()
                return
            }
        }
        if playbackOptions.usesStartupCaches, !detail.isPGCEpisode,
            let cached = await VideoPreloadCenter.shared.cachedDetail(for: detail.bvid)
        {
            detail = detail.mergingFilledValues(from: cached)
            hasResolvedDetailMetadata = true
            syncCommentsRenderStore()
            selectedCID = selectedCID ?? cached.pages?.first?.cid ?? cached.cid
            if activateCurrentDetailForFastStart(source: "cache") {
                await startPlaybackAfterFastStartActivation()
                return
            }
        }
        if canRaceWebPagePlayInfoForMissingCID {
            await loadMissingCIDDetailOrWebPageFastStart()
            return
        }
        await loadFullDetailAndMetadata(priority: .userInitiated)
    }
    private var canRaceWebPagePlayInfoForMissingCID: Bool {
        playbackOptions.usesStartupCaches && !detail.isPGCEpisode && !detail.bvid.isEmpty
            && !detail.bvid.hasPrefix("av") && selectedCID == nil
            && !detail.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    nonisolated static func acceptableWebPageFastStartCandidate(
        from data: PlayURLData,
        preferredQuality: Int?,
        cdnPreference: PlaybackCDNPreference,
        codecPreference: VideoCodecPreference,
        requiresHardwareDecode: Bool,
        prefersBackupAudioURL: Bool,
        environment: PlaybackEnvironment = .current
    ) -> (data: PlayURLData, inferredCID: Int)? {
        guard let inferredCID = data.inferredCIDFromStreamURLs, inferredCID > 0 else { return nil }
        let variants = data.playVariants(
            cdnPreference: cdnPreference,
            codecPreference: codecPreference,
            requiresHardwareDecode: requiresHardwareDecode,
            prefersBackupAudioURL: prefersBackupAudioURL)
        let playable = variants.filter(\.isPlayable)
        guard !playable.isEmpty else { return nil }
        let effectiveQuality = preferredQuality ?? LibraryStore.defaultPreferredVideoQuality
        if !variants.contains(where: { $0.satisfiesPreferredQuality(effectiveQuality) }) {
            if effectiveQuality > (playable.map(\.quality).max() ?? 0),
                playable.allSatisfy(\.isProgressiveFastStart)
            {
                return nil
            }
            if data.shouldRefetchForPreferredQuality(effectiveQuality) {
                return nil
            }
        }
        guard VideoPlaybackStandbyPool.selectDefaultVariant(
            from: data, preferredQuality: effectiveQuality, cdnPreference: cdnPreference,
            codecPreference: codecPreference, requiresHardwareDecode: requiresHardwareDecode,
            prefersBackupAudioURL: prefersBackupAudioURL, environment: environment) != nil
        else { return nil }
        return (data, inferredCID)
    }
    private func loadMissingCIDDetailOrWebPageFastStart() async {
        guard !isPlaybackInvalidatedForNavigation else { return }
        let detailIdentity = detailLoadIdentity
        let bvid = detail.bvid
        let preferredQuality = adaptiveStartupPreferredQuality
        let targetPreferredQuality = targetPlaybackPreferredQuality
        let cdnPreference = libraryStore.effectivePlaybackCDNPreference
        let codecPreference = libraryStore.videoCodecPreference
        let requiresHardwareDecode = libraryStore.forceHardwareDecodeEnabled
        let prefersBackupAudioURL = libraryStore.prefersBackupAudioURL
        let api = self.api
        if state != .loaded {
            state = .loading
            if detailLoadStartTime == nil {
                detailLoadStartTime = CACurrentMediaTime()
                detailLoadElapsedMilliseconds = nil
            }
        }
        enum MissingCIDStartupOutcome: Sendable {
            case detail(Result<VideoItem, Error>)
            case webpageFastStart(PlayURLData, Int)
            case webpageUnavailable
        }
        let winningOutcome: MissingCIDStartupOutcome = await withTaskGroup(of: MissingCIDStartupOutcome.self) { group in
            group.addTask(priority: .userInitiated) {
                do {
                    let fullDetail = try await VideoPreloadCenter.shared.detail(
                        for: bvid, api: api, priority: .userInitiated)
                    return .detail(.success(fullDetail))
                } catch {
                    return .detail(.failure(error))
                }
            }
            group.addTask(priority: .userInitiated) {
                guard let data = await VideoPreloadCenter.shared.webpagePlayInfo(
                    for: bvid, api: api, preferredQuality: preferredQuality, priority: .userInitiated),
                    let accepted = VideoDetailViewModel.acceptableWebPageFastStartCandidate(
                        from: data, preferredQuality: preferredQuality, cdnPreference: cdnPreference,
                        codecPreference: codecPreference, requiresHardwareDecode: requiresHardwareDecode,
                        prefersBackupAudioURL: prefersBackupAudioURL)
                else {
                    return .webpageUnavailable
                }
                return .webpageFastStart(accepted.data, accepted.inferredCID)
            }
            var deferredDetailError: Error?
            for await outcome in group {
                switch outcome {
                case .webpageFastStart:
                    group.cancelAll()
                    return outcome
                case .detail(.success):
                    group.cancelAll()
                    return outcome
                case .detail(.failure(let error)):
                    if error is CancellationError { continue }
                    deferredDetailError = error
                case .webpageUnavailable:
                    if let deferredDetailError {
                        group.cancelAll()
                        return .detail(.failure(deferredDetailError))
                    }
                    continue
                }
            }
            if let deferredDetailError {
                return .detail(.failure(deferredDetailError))
            }
            return .webpageUnavailable
        }
        guard !Task.isCancelled, !isPlaybackInvalidatedForNavigation, isCurrentDetailLoadIdentity(detailIdentity) else {
            return
        }
        switch winningOutcome {
        case .webpageFastStart(let data, let inferredCID):
            selectedCID = inferredCID
            didInferSelectedCIDFromWebPage = true
            state = .loaded
            detailLoadElapsedMilliseconds = elapsedMilliseconds(since: detailLoadStartTime) ?? 0
            recordDetailLoadedIfNeeded(source: "webpagePlayInfo")
            scheduleRelatedLoadAfterPlaybackStartIfNeeded()
            trackBackgroundTask(
                Task(priority: .utility) {
                    await VideoPreloadCenter.shared.store(
                        data, bvid: bvid, cid: inferredCID, page: nil, preferredQuality: preferredQuality,
                        targetPreferredQuality: targetPreferredQuality, cdnPreference: cdnPreference,
                        warmsMedia: false, mediaWarmupDelay: 0)
                })
            beginCloudHistoryResumeFetchIfNeeded()
            trackBackgroundTask(
                Task(priority: .userInitiated) { [weak self] in
                    await self?.prioritizeCurrentPlaybackForStartup()
                })
            scheduleUploaderAndInteractionLoadIfNeeded()
            scheduleTagsLoadIfNeeded()
            scheduleFullDetailLoadIfNeeded(priority: .utility, waitsForFirstFrame: false)
            beginInitialCommentsLoadIfNeeded(waitForPlaybackStart: true)
            await applyWebPageFastStartPlayURLData(data, cid: inferredCID)
        case .detail(.success(let fullDetail)):
            await applyResolvedFullDetail(fullDetail, isCurrentDetailTask: false)
        case .detail(.failure(let error)):
            if error is CancellationError { return }
            detailLoadElapsedMilliseconds = elapsedMilliseconds(since: detailLoadStartTime)
            if state != .loaded { state = .failed(error.localizedDescription) }
            hasResolvedDetailMetadata = true
        case .webpageUnavailable:
            await loadFullDetailAndMetadata(priority: .userInitiated)
        }
    }
    private func resumeLoadedDetailIfNeeded() async {
        guard !isPlaybackInvalidatedForNavigation else { return }
        beginCloudHistoryResumeFetchIfNeeded()
        scheduleDanmakuLoadIfNeeded()
        scheduleRelatedLoadIfNeeded()
        scheduleUploaderAndInteractionLoadIfNeeded()
        scheduleTagsLoadIfNeeded()
        beginInitialCommentsLoadIfNeeded(waitForPlaybackStart: false)
        if !hasResolvedDetailMetadata { scheduleFullDetailLoadIfNeeded(priority: .utility, waitsForFirstFrame: false) }
        guard stablePlayerViewModel == nil else { return }
        if selectedPlayVariant?.isPlayable == true {
            let resumeTime = pendingNavigationResumeTime
            let shouldResumeOverride: Bool? =
                isAwaitingRelatedVideoReturnPlayback
                ? false
                : (shouldResumePlaybackAfterCancelledNavigation
                    ? true : (hasPendingNavigationInterruption ? false : nil))
            guard !isPlaybackInvalidatedForNavigation else { return }
            updateStablePlayerViewModelIfNeeded(
                resumeTimeOverride: resumeTime, shouldResumePlayback: shouldResumeOverride)
            pendingNavigationResumeTime = nil
            shouldResumePlaybackAfterCancelledNavigation = false
            hasPendingNavigationInterruption = false
        } else {
            await loadPlayURLIfNeeded()
        }
    }
    private func startPlaybackAfterFastStartActivation() async {
        beginCloudHistoryResumeFetchIfNeeded()
        if !playbackOptions.usesStartupCaches {
            trackBackgroundTask(
                Task(priority: .userInitiated) { [weak self] in
                    await self?.prioritizeCurrentPlaybackForStartup()
                })
        }
        scheduleUploaderAndInteractionLoadIfNeeded()
        scheduleTagsLoadIfNeeded()
        scheduleFullDetailLoadIfNeeded(priority: .utility, waitsForFirstFrame: libraryStore.videoDetailAutoplayEnabled)
        beginInitialCommentsLoadIfNeeded(waitForPlaybackStart: true)
        await loadPlayURLIfNeeded()
    }
    @discardableResult func activateCurrentDetailForFastStart(source: String) -> Bool {
        guard !isPlaybackInvalidatedForNavigation else { return false }
        selectedCID = selectedCID ?? detail.pages?.first?.cid ?? detail.cid
        guard !detail.bvid.isEmpty, selectedCID != nil,
            !detail.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return false }
        state = .loaded
        detailLoadElapsedMilliseconds = elapsedMilliseconds(since: detailLoadStartTime) ?? 0
        recordDetailLoadedIfNeeded(source: source)
        scheduleRelatedLoadAfterPlaybackStartIfNeeded()
        return true
    }
    func recordDetailLoadedIfNeeded(source: String) {
        guard !didRecordDetailLoadedEvent else { return }
        didRecordDetailLoadedEvent = true
        PlayerMetricsLog.record(.detailLoaded, metricsID: detail.bvid, title: detail.title, message: source)
    }
    var detailLoadIdentity: VideoDetailLoadIdentity {
        if detail.isPGCEpisode, detail.cid == nil, let episodeID = detail.pgcEpisodeID, episodeID > 0 {
            return .pgcEpisode(episodeID: episodeID, seasonID: detail.pgcSeasonID)
        }
        if detail.bvid.hasPrefix("av"), let aid = detail.aid, aid > 0 { return .aid(aid) }
        if !detail.bvid.isEmpty { return .bvid(detail.bvid) }
        if let aid = detail.aid, aid > 0 { return .aid(aid) }
        return .bvid(detail.bvid)
    }
    func fetchFullDetail(identity: VideoDetailLoadIdentity, priority: TaskPriority) async throws -> VideoItem {
        switch identity {
        case .bvid(let bvid):
            if !playbackOptions.usesStartupCaches {
                return try await api.fetchVideoDetail(bvid: bvid, bypassesCache: true)
            }
            return try await VideoPreloadCenter.shared.detail(for: bvid, api: api, priority: priority)
        case .aid(let aid): return try await api.fetchVideoDetail(aid: aid)
        case .pgcEpisode(let episodeID, let seasonID):
            var season: PgcSeasonInfo
            if playbackOptions.usesStartupCaches {
                season = try await VideoPreloadCenter.shared.pgcSeasonInfo(
                    seasonID: seasonID, epID: episodeID, api: api, priority: priority)
            } else {
                season = try await api.fetchPgcSeasonInfo(
                    seasonID: seasonID, epID: episodeID,
                    priority: priority == .userInitiated ? URLSessionTask.highPriority : URLSessionTask.defaultPriority)
            }
            try Task.checkCancellation()
            if let seasonID { season = season.withFallbackSeasonID(seasonID) }
            let route = PgcSeasonRoute(episodeID: episodeID, seasonID: seasonID, title: detail.title, cover: detail.pic)
            guard let video = route.playbackEpisode(in: season)?.videoItem(in: season) else {
                throw PgcEpisodePlaybackError.unavailable
            }
            return video
        }
    }
    func isCurrentDetailLoadIdentity(_ identity: VideoDetailLoadIdentity) -> Bool { detailLoadIdentity == identity }
    func scheduleFullDetailLoadIfNeeded(priority: TaskPriority = .utility, waitsForFirstFrame: Bool = false) {
        guard !detail.isPGCEpisode, !isPlaybackInvalidatedForNavigation, detailLoadingTask == nil else { return }
        let token = UUID()
        detailLoadingToken = token
        detailLoadingTask = Task(priority: priority) { [weak self] in
            guard let self else { return }
            defer {
                if self.detailLoadingToken == token {
                    self.detailLoadingTask = nil
                    self.detailLoadingToken = nil
                }
            }
            if waitsForFirstFrame {
                guard let release = await self.waitForPlaybackStartupRelease(acceptsFailure: true), !Task.isCancelled,
                    !self.isPlaybackInvalidatedForNavigation
                else { return }
                if case .firstFrame = release {
                    let delayNanoseconds: UInt64 =
                        PlaybackEnvironment.current.shouldPreferConservativePlayback ? 120_000_000 : 60_000_000
                    try? await Task.sleep(nanoseconds: delayNanoseconds)
                    guard !Task.isCancelled, !self.isPlaybackInvalidatedForNavigation else { return }
                }
            }
            await self.loadFullDetailAndMetadata(priority: priority)
        }
    }
    func loadFullDetailAndMetadata(priority: TaskPriority = .userInitiated) async {
        guard !isPlaybackInvalidatedForNavigation else { return }
        let detailIdentity = detailLoadIdentity
        let signpostState = PlayerMetricsLog.beginSignpostedInterval(
            "VideoDetailDetailLoad",
            message: "\(detailIdentity.metricsMessage) priority=\(String(describing: priority))")
        var signpostMessage = "\(detailIdentity.metricsMessage) loading"
        defer {
            PlayerMetricsLog.endSignpostedInterval("VideoDetailDetailLoad", signpostState, message: signpostMessage)
        }
        let isCurrentDetailTask = detailLoadingTask != nil
        if state != .loaded {
            state = .loading
            if detailLoadStartTime == nil {
                detailLoadStartTime = CACurrentMediaTime()
                detailLoadElapsedMilliseconds = nil
            }
        }
        do {
            let fullDetail = try await PlayerMetricsLog.withSignpostedInterval(
                "VideoDetailDetailFetch",
                message: "\(detailIdentity.metricsMessage) priority=\(String(describing: priority))"
            ) { try await fetchFullDetail(identity: detailIdentity, priority: priority) }
            guard !Task.isCancelled, !isPlaybackInvalidatedForNavigation else {
                signpostMessage = "\(detailIdentity.metricsMessage) cancelled"
                return
            }
            guard isCurrentDetailLoadIdentity(detailIdentity) else {
                signpostMessage = "\(detailIdentity.metricsMessage) stale"
                return
            }
            await applyResolvedFullDetail(fullDetail, isCurrentDetailTask: isCurrentDetailTask)
            signpostMessage = "bvid=\(detail.bvid) loaded"
        } catch {
            if Task.isCancelled {
                signpostMessage = "\(detailIdentity.metricsMessage) cancelled"
                return
            }
            if isPlaybackInvalidatedForNavigation {
                signpostMessage = "\(detailIdentity.metricsMessage) invalidated"
                return
            }
            guard isCurrentDetailLoadIdentity(detailIdentity) else {
                signpostMessage = "\(detailIdentity.metricsMessage) stale"
                return
            }
            if isCurrentDetailTask { detailLoadingTask = nil }
            detailLoadElapsedMilliseconds = elapsedMilliseconds(since: detailLoadStartTime)
            if state != .loaded { state = .failed(error.localizedDescription) }
            hasResolvedDetailMetadata = true
            signpostMessage = "\(detailIdentity.metricsMessage) failed \(error.localizedDescription)"
        }
    }
    private func applyResolvedFullDetail(_ fullDetail: VideoItem, isCurrentDetailTask: Bool) async {
        let wasPGCEpisode = detail.isPGCEpisode
        detail = detail.mergingFilledValues(from: fullDetail)
        if detail.isPGCEpisode {
            libraryStore.recordPGCIdentity(
                bvid: detail.bvid, seasonID: detail.pgcSeasonID, episodeID: detail.pgcEpisodeID)
        }
        if !wasPGCEpisode && detail.isPGCEpisode {
            cancelRelatedLoadingTask()
            cancelRelatedRefreshTask()
            related = []
            relatedState = .idle
            lastRelatedLoadTimedOut = false
            if case .failed = playURLState {
                await api.clearCachedPlayURLFailures(bvid: detail.bvid)
                playURLState = .idle
            }
        }
        hasResolvedDetailMetadata = true
        syncCommentsRenderStore()
        let canonicalCID = fullDetail.pages?.first?.cid ?? fullDetail.cid
        if didInferSelectedCIDFromWebPage {
            didInferSelectedCIDFromWebPage = false
            let knownCIDs = Set((fullDetail.pages ?? []).map(\.cid) + [fullDetail.cid].compactMap { $0 })
            if let currentCID = selectedCID, !knownCIDs.isEmpty, !knownCIDs.contains(currentCID),
                let canonicalCID, canonicalCID != currentCID
            {
                selectedCID = canonicalCID
                selectedPlayVariant = nil
                playURLState = .idle
            }
        }
        selectedCID = selectedCID ?? canonicalCID
        if !activateCurrentDetailForFastStart(source: "network") {
            state = .loaded
            detailLoadElapsedMilliseconds = elapsedMilliseconds(since: detailLoadStartTime) ?? 0
            recordDetailLoadedIfNeeded(source: "network")
            scheduleRelatedLoadIfNeeded()
        }
        beginCloudHistoryResumeFetchIfNeeded()
        schedulePlayURLLoadIfNeeded()
        scheduleUploaderAndInteractionLoadIfNeeded()
        scheduleTagsLoadIfNeeded()
        beginInitialCommentsLoadIfNeeded(waitForPlaybackStart: true)
        if isCurrentDetailTask { detailLoadingTask = nil }
    }
    func isCurrentVideoContext(aid: Int? = nil, bvid: String? = nil, ownerMID: Int? = nil) -> Bool {
        guard !Task.isCancelled, !isPlaybackInvalidatedForNavigation else { return false }
        if let aid, detail.aid != aid { return false }
        if let bvid, detail.bvid != bvid { return false }
        if let ownerMID, detail.owner?.mid != ownerMID { return false }
        return true
    }
    func isCurrentPlaybackContext(bvid: String? = nil, cid: Int? = nil, page: Int? = nil) -> Bool {
        guard isCurrentVideoContext(bvid: bvid) else { return false }
        if let cid, selectedCID != cid { return false }
        if let page, selectedPageNumber != page { return false }
        return true
    }
    func trackBackgroundTask(_ task: Task<Void, Never>) {
        let id = UUID()
        backgroundTasks[id] = task
        Task(priority: .utility) { [weak self, task] in
            _ = await task.value
            await MainActor.run { if let self, self.backgroundTasks[id] != nil { self.backgroundTasks[id] = nil } }
        }
    }
    func clearPageLoadingTaskIfCurrent(_ token: UUID) {
        guard pageLoadingToken == token else { return }
        pageLoadingTask = nil
        pageLoadingToken = nil
    }
    func clearCommentsLoadingTaskIfCurrent(_ token: UUID) {
        guard commentsLoadingToken == token else { return }
        commentsLoadingTask = nil
        commentsLoadingToken = nil
    }
    @discardableResult func advanceCommentPageLoadGeneration() -> Int {
        commentPageLoadGeneration += 1
        return commentPageLoadGeneration
    }
    func isCurrentCommentPageLoad(target: VideoDetailCommentTarget, sort: CommentSort, generation: Int) -> Bool {
        commentPageLoadGeneration == generation && selectedCommentSort == sort && isCurrentCommentTarget(target)
    }
    func clearDanmakuStartupLoadTaskIfCurrent(_ token: UUID) {
        guard danmakuStartupLoadToken == token else { return }
        danmakuStartupLoadTask = nil
        danmakuStartupLoadToken = nil
    }
    @discardableResult func advanceStartupPlayURLGeneration() -> Int {
        startupPlayURLGeneration += 1
        return startupPlayURLGeneration
    }
    func cancelBackgroundTasks() {
        backgroundTasks.values.forEach { $0.cancel() }
        backgroundTasks.removeAll()
        danmakuPrefetchTask?.cancel()
        danmakuPrefetchTask = nil
        commentMediaPrefetchTask?.cancel()
        commentMediaPrefetchTask = nil
        cloudHistoryResumeTask?.cancel()
        cloudHistoryResumeTask = nil
        cloudHistoryResumeTaskAid = nil
    }
    func elapsedMilliseconds(since startTime: CFTimeInterval?) -> Int? {
        startTime.map { Int(((CACurrentMediaTime() - $0) * 1000).rounded()) }
    }
    func elapsedMilliseconds(since startTime: CFTimeInterval) -> Int {
        Int(((CACurrentMediaTime() - startTime) * 1000).rounded())
    }
    func formattedMilliseconds(_ value: Int?) -> String { value.map(formatMilliseconds) ?? "n/a" }
    func formatMilliseconds(_ value: Int) -> String {
        value >= 1000 ? String(format: "%.2fs", Double(value) / 1000) : "\(value)ms"
    }
}
