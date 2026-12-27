import Combine
import Foundation

nonisolated enum VideoDetailFormalPerformancePolicy {
    static let navigationTraceDetail = "group=formal transition=1 freeze=1 deferred=1"
}

@MainActor final class VideoDetailContentUpdateGate: ObservableObject {
    @Published private(set) var revision = 0
    private var isDeferred = false
    private var hasPendingUpdate = false
    private var isDeliveryScheduled = false
    private var deliveryGeneration = 0
    func receiveUpdate() {
        if isDeferred {
            hasPendingUpdate = true
            return
        }
        guard !isDeliveryScheduled else { return }
        isDeliveryScheduled = true
        deliveryGeneration &+= 1
        let generation = deliveryGeneration
        DispatchQueue.main.async { [weak self] in
            guard let self, self.deliveryGeneration == generation else { return }
            self.isDeliveryScheduled = false
            if self.isDeferred { self.hasPendingUpdate = true } else { self.revision &+= 1 }
        }
    }
    func setUpdatesDeferred(_ deferred: Bool) {
        guard isDeferred != deferred else { return }
        isDeferred = deferred
        if deferred, isDeliveryScheduled {
            deliveryGeneration &+= 1
            isDeliveryScheduled = false
            hasPendingUpdate = true
        }
        guard !deferred, hasPendingUpdate else { return }
        hasPendingUpdate = false
        revision &+= 1
    }
}

struct VideoDetailDeferredValue<Value> {
    private var isDeferred = false
    private var pendingValue: Value?
    var pendingOrNil: Value? { pendingValue }
    mutating func submit(_ value: Value, current: Value, isEquivalent: (Value, Value) -> Bool) -> Value? {
        let latest = pendingValue ?? current
        guard !isEquivalent(value, latest) else { return nil }
        guard isDeferred else { return value }
        pendingValue = value
        return nil
    }
    mutating func setDeferred(_ deferred: Bool) -> Value? {
        guard isDeferred != deferred else { return nil }
        isDeferred = deferred
        guard !deferred else { return nil }
        defer { pendingValue = nil }
        return pendingValue
    }
}

struct VideoDetailInteractionRenderSnapshot: Equatable {
    var interactionState = VideoInteractionState()
    var interactionMessage: String?
    var isMutatingInteraction = false
    var isMutatingLike = false
    var isMutatingCoin = false
    var isMutatingFavorite = false
    var isMutatingFollow = false
    var mutatingFollowMIDs: Set<Int> = []
    var playbackFallbackMessage: String?
}

@MainActor final class VideoDetailInteractionRenderStore: ObservableObject {
    @Published private var snapshot = VideoDetailInteractionRenderSnapshot()
    private var deferredSnapshot = VideoDetailDeferredValue<VideoDetailInteractionRenderSnapshot>()
    var interactionState: VideoInteractionState { snapshot.interactionState }
    var interactionMessage: String? { snapshot.interactionMessage }
    var isMutatingInteraction: Bool { snapshot.isMutatingInteraction }
    var isMutatingLike: Bool { snapshot.isMutatingLike }
    var isMutatingCoin: Bool { snapshot.isMutatingCoin }
    var isMutatingFavorite: Bool { snapshot.isMutatingFavorite }
    var isMutatingFollow: Bool { snapshot.isMutatingFollow }
    var mutatingFollowMIDs: Set<Int> { snapshot.mutatingFollowMIDs }
    var playbackFallbackMessage: String? { snapshot.playbackFallbackMessage }
    var snapshotPublisher: AnyPublisher<VideoDetailInteractionRenderSnapshot, Never> {
        $snapshot.eraseToAnyPublisher()
    }
    func update(
        interactionState: VideoInteractionState, interactionMessage: String?, isMutatingInteraction: Bool,
        isMutatingLike: Bool, isMutatingCoin: Bool, isMutatingFavorite: Bool, isMutatingFollow: Bool,
        mutatingFollowMIDs: Set<Int> = [],
        playbackFallbackMessage: String?
    ) {
        let next = VideoDetailInteractionRenderSnapshot(
            interactionState: interactionState, interactionMessage: interactionMessage,
            isMutatingInteraction: isMutatingInteraction, isMutatingLike: isMutatingLike,
            isMutatingCoin: isMutatingCoin, isMutatingFavorite: isMutatingFavorite, isMutatingFollow: isMutatingFollow,
            mutatingFollowMIDs: mutatingFollowMIDs,
            playbackFallbackMessage: playbackFallbackMessage)
        if let submitted = deferredSnapshot.submit(next, current: snapshot, isEquivalent: ==) { snapshot = submitted }
    }
    func setUpdatesDeferred(_ deferred: Bool) {
        if let pending = deferredSnapshot.setDeferred(deferred), pending != snapshot { snapshot = pending }
    }
}

struct VideoDetailFavoriteFolderRenderSnapshot: Equatable {
    var favoriteFolders: [FavoriteFolder] = []
    var favoriteFolderState: LoadingState = .idle
    var isMutatingInteraction = false
    init() {}
    init(viewModel: VideoDetailViewModel) {
        favoriteFolders = viewModel.favoriteFolders
        favoriteFolderState = viewModel.favoriteFolderState
        isMutatingInteraction = viewModel.isMutatingFavorite
    }
}

struct VideoDetailDisplayMetrics: Equatable {
    var publishDateText = "-"
    var publishDateSubtitleText: String?
    var likeTitle = "-"
    var coinTitle = "-"
    var favoriteTitle = "-"
    var canFavorite = false
    init() {}
    init(video: VideoItem) {
        publishDateText = BiliFormatters.publishDate(video.pubdate)
        publishDateSubtitleText = publishDateText == "-" ? nil : "投稿于 \(publishDateText)"
        likeTitle = BiliFormatters.compactCount(video.stat?.like)
        coinTitle = BiliFormatters.compactCount(video.stat?.coin)
        favoriteTitle = BiliFormatters.compactCount(video.stat?.favorite)
        canFavorite = video.aid != nil
    }
}

struct VideoDetailPlayerIdentityRenderSnapshot: Equatable {
    var playerViewModel: PlayerStateViewModel?
    var transitionSnapshot: PlaybackTransitionSnapshot?
    var transitionFallbackCoverURL: URL?
    var transitionPlayerOpacity = 0.0
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.playerViewModel === rhs.playerViewModel && lhs.transitionSnapshot?.image === rhs.transitionSnapshot?.image
            && (lhs.transitionSnapshot == nil) == (rhs.transitionSnapshot == nil)
            && lhs.transitionFallbackCoverURL == rhs.transitionFallbackCoverURL
            && abs(lhs.transitionPlayerOpacity - rhs.transitionPlayerOpacity) < 0.001
    }
}

@MainActor final class VideoDetailPlayerIdentityRenderStore: ObservableObject {
    @Published private var snapshot = VideoDetailPlayerIdentityRenderSnapshot()
    var playerViewModel: PlayerStateViewModel? { snapshot.playerViewModel }
    var transitionSnapshot: PlaybackTransitionSnapshot? { snapshot.transitionSnapshot }
    var transitionFallbackCoverURL: URL? { snapshot.transitionFallbackCoverURL }
    var transitionPlayerOpacity: Double { snapshot.transitionPlayerOpacity }
    var snapshotPublisher: AnyPublisher<VideoDetailPlayerIdentityRenderSnapshot, Never> {
        $snapshot.eraseToAnyPublisher()
    }
    private(set) var revision = 0
    func update(_ next: VideoDetailPlayerIdentityRenderSnapshot) {
        guard next != snapshot else { return }
        snapshot = next
        revision &+= 1
    }
}

struct VideoDetailPlayerPlaceholderRenderSnapshot: Equatable {
    var playURLState: LoadingState = .idle
    var selectedPlayVariant: PlayVariant?
    var isDetailLoading = false
    var isDetailLoaded = false
    var failedMessage: String?
    init() {}
    init(playback: VideoDetailPlaybackRenderSnapshot) {
        playURLState = playback.playURLState
        selectedPlayVariant = playback.selectedPlayVariant
        isDetailLoading = playback.isDetailLoading
        isDetailLoaded = playback.isDetailLoaded
        failedMessage = playback.failedMessage
    }
}

@MainActor final class VideoDetailPlayerPlaceholderRenderStore: ObservableObject {
    @Published private var snapshot = VideoDetailPlayerPlaceholderRenderSnapshot()
    var playURLState: LoadingState { snapshot.playURLState }
    var selectedPlayVariant: PlayVariant? { snapshot.selectedPlayVariant }
    var isDetailLoading: Bool { snapshot.isDetailLoading }
    var isDetailLoaded: Bool { snapshot.isDetailLoaded }
    var failedMessage: String? { snapshot.failedMessage }
    var snapshotPublisher: AnyPublisher<VideoDetailPlayerPlaceholderRenderSnapshot, Never> {
        $snapshot.eraseToAnyPublisher()
    }
    func update(_ next: VideoDetailPlayerPlaceholderRenderSnapshot) { if next != snapshot { snapshot = next } }
}

struct VideoDetailQualityControlRenderSnapshot: Equatable {
    var qualityInlineButtonTitle = "清晰度"
    var qualityAccessoryButtonTitle = "清晰度"
    var qualityButtonSystemImage = "slider.horizontal.3"
    var qualityMenuItems: [VideoDetailPlaybackQualityMenuItem] = []
    var isSwitchingPlayQuality = false
    init() {}
    init(playback: VideoDetailPlaybackRenderSnapshot) {
        qualityInlineButtonTitle = playback.qualityInlineButtonTitle
        qualityAccessoryButtonTitle = playback.qualityAccessoryButtonTitle
        qualityButtonSystemImage = playback.qualityButtonSystemImage
        qualityMenuItems = playback.qualityMenuItems
        isSwitchingPlayQuality = playback.isSwitchingPlayQuality
    }
}

@MainActor final class VideoDetailQualityControlRenderStore: ObservableObject {
    @Published private var snapshot = VideoDetailQualityControlRenderSnapshot()
    var qualityInlineButtonTitle: String { snapshot.qualityInlineButtonTitle }
    var qualityAccessoryButtonTitle: String { snapshot.qualityAccessoryButtonTitle }
    var qualityButtonSystemImage: String { snapshot.qualityButtonSystemImage }
    var qualityMenuItems: [VideoDetailPlaybackQualityMenuItem] { snapshot.qualityMenuItems }
    var isSwitchingPlayQuality: Bool { snapshot.isSwitchingPlayQuality }
    var hasQualityMenu: Bool { !snapshot.qualityMenuItems.isEmpty }
    func update(_ next: VideoDetailQualityControlRenderSnapshot) { if next != snapshot { snapshot = next } }
}

struct VideoDetailPlaybackRenderSnapshot: Equatable {
    var historyVideo: VideoItem?
    var historyCID: Int?
    var duration: TimeInterval?
    var pages: [VideoPage] = []
    var coverDisplay: VideoCardDisplayModel?
    var selectedCID: Int?
    var playURLState: LoadingState = .idle
    var selectedPlayVariant: PlayVariant?
    var isDetailLoading = false
    var isDetailLoaded = false
    var failedMessage: String?
    var isDanmakuEnabled = true
    var qualityInlineButtonTitle = "清晰度"
    var qualityAccessoryButtonTitle = "清晰度"
    var qualityButtonSystemImage = "slider.horizontal.3"
    var qualityMenuItems: [VideoDetailPlaybackQualityMenuItem] = []
    var isSwitchingPlayQuality = false
    init(
        historyVideo: VideoItem? = nil, historyCID: Int? = nil, duration: TimeInterval? = nil, pages: [VideoPage] = [],
        coverDisplay: VideoCardDisplayModel? = nil, selectedCID: Int? = nil, playURLState: LoadingState = .idle,
        selectedPlayVariant: PlayVariant? = nil, isDetailLoading: Bool = false, isDetailLoaded: Bool = false,
        failedMessage: String? = nil, isDanmakuEnabled: Bool = true, qualityInlineButtonTitle: String = "清晰度",
        qualityAccessoryButtonTitle: String = "清晰度", qualityButtonSystemImage: String = "slider.horizontal.3",
        qualityMenuItems: [VideoDetailPlaybackQualityMenuItem] = [], isSwitchingPlayQuality: Bool = false
    ) {
        self.historyVideo = historyVideo
        self.historyCID = historyCID
        self.duration = duration
        self.pages = pages
        self.coverDisplay = coverDisplay
        self.selectedCID = selectedCID
        self.playURLState = playURLState
        self.selectedPlayVariant = selectedPlayVariant
        self.isDetailLoading = isDetailLoading
        self.isDetailLoaded = isDetailLoaded
        self.failedMessage = failedMessage
        self.isDanmakuEnabled = isDanmakuEnabled
        self.qualityInlineButtonTitle = qualityInlineButtonTitle
        self.qualityAccessoryButtonTitle = qualityAccessoryButtonTitle
        self.qualityButtonSystemImage = qualityButtonSystemImage
        self.qualityMenuItems = qualityMenuItems
        self.isSwitchingPlayQuality = isSwitchingPlayQuality
    }
    init(viewModel: VideoDetailViewModel) {
        let selected = viewModel.selectedPlayVariant
        let failed: String? = if case .failed(let msg) = viewModel.state { msg } else { nil }
        self.init(
            historyVideo: viewModel.playbackOptions.recordsPlaybackHistory ? viewModel.detail : nil,
            historyCID: viewModel.playbackOptions.recordsPlaybackHistory ? viewModel.selectedCID : nil,
            duration: viewModel.detail.duration.map(TimeInterval.init), pages: viewModel.detail.pages ?? [],
            coverDisplay: VideoCardDisplayModel(video: viewModel.detail), selectedCID: viewModel.selectedCID,
            playURLState: viewModel.playURLState, selectedPlayVariant: selected,
            isDetailLoading: viewModel.state.isLoading, isDetailLoaded: viewModel.state == .loaded,
            failedMessage: failed, isDanmakuEnabled: viewModel.isDanmakuEnabled,
            qualityInlineButtonTitle: VideoDetailPlaybackQualityMenuBuilder.inlineQualityButtonTitle(
                selectedPlayVariant: selected),
            qualityAccessoryButtonTitle: VideoDetailPlaybackQualityMenuBuilder.accessoryQualityButtonTitle(
                selectedPlayVariant: selected, isSwitchingPlayQuality: viewModel.isSwitchingPlayQuality),
            qualityButtonSystemImage: viewModel.isSwitchingPlayQuality
                ? "arrow.triangle.2.circlepath" : "slider.horizontal.3",
            qualityMenuItems: VideoDetailPlaybackQualityMenuBuilder.makeQualityMenuItems(
                playVariants: viewModel.playVariants, selectedPlayVariant: selected,
                pendingPlayVariantID: viewModel.pendingPlayVariantID,
                isSwitchingPlayQuality: viewModel.isSwitchingPlayQuality),
            isSwitchingPlayQuality: viewModel.isSwitchingPlayQuality)
    }
}

@MainActor final class VideoDetailPlaybackRenderStore: ObservableObject {
    @Published private var snapshot = VideoDetailPlaybackRenderSnapshot()
    private var deferredSnapshot = VideoDetailDeferredValue<VideoDetailPlaybackRenderSnapshot>()
    let qualityControlStore = VideoDetailQualityControlRenderStore()
    let placeholderStore = VideoDetailPlayerPlaceholderRenderStore()
    let pageSelectorStore = VideoDetailPageSelectorRenderStore()
    var historyVideo: VideoItem? { snapshot.historyVideo }
    var historyCID: Int? { snapshot.historyCID }
    var duration: TimeInterval? { snapshot.duration }
    var playURLState: LoadingState { snapshot.playURLState }
    var selectedPlayVariant: PlayVariant? { snapshot.selectedPlayVariant }
    var isDanmakuEnabled: Bool { snapshot.isDanmakuEnabled }
    var qualityInlineButtonTitle: String { snapshot.qualityInlineButtonTitle }
    var qualityAccessoryButtonTitle: String { snapshot.qualityAccessoryButtonTitle }
    var qualityButtonSystemImage: String { snapshot.qualityButtonSystemImage }
    var qualityMenuItems: [VideoDetailPlaybackQualityMenuItem] { snapshot.qualityMenuItems }
    var isSwitchingPlayQuality: Bool { snapshot.isSwitchingPlayQuality }
    var hasQualityMenu: Bool { !snapshot.qualityMenuItems.isEmpty }
    func update(_ next: VideoDetailPlaybackRenderSnapshot) {
        if let submitted = deferredSnapshot.submit(next, current: snapshot, isEquivalent: ==) { setSnapshot(submitted) }
    }
    func setUpdatesDeferred(_ deferred: Bool) {
        if let pending = deferredSnapshot.setDeferred(deferred) { setSnapshot(pending) }
    }
    private func setSnapshot(_ next: VideoDetailPlaybackRenderSnapshot) {
        guard next != snapshot else { return }
        snapshot = next
        qualityControlStore.update(VideoDetailQualityControlRenderSnapshot(playback: next))
        placeholderStore.update(VideoDetailPlayerPlaceholderRenderSnapshot(playback: next))
        pageSelectorStore.update(VideoDetailPageSelectorRenderSnapshot(playback: next))
    }
}

struct VideoDetailRenderStoreSyncMask: OptionSet {
    let rawValue: Int
    static let interaction = VideoDetailRenderStoreSyncMask(rawValue: 1 << 0)
    static let playback = VideoDetailRenderStoreSyncMask(rawValue: 1 << 1)
    static let favoriteFolder = VideoDetailRenderStoreSyncMask(rawValue: 1 << 2)
    static let danmakuSettings = VideoDetailRenderStoreSyncMask(rawValue: 1 << 3)
    static let networkDiagnostics = VideoDetailRenderStoreSyncMask(rawValue: 1 << 4)
    static let description = VideoDetailRenderStoreSyncMask(rawValue: 1 << 5)
    static let playerIdentity = VideoDetailRenderStoreSyncMask(rawValue: 1 << 6)
    static let danmaku = VideoDetailRenderStoreSyncMask(rawValue: 1 << 7)
}

extension VideoDetailViewModel {
    func setContentRenderUpdatesDeferred(_ deferred: Bool) {
        commentsRenderStore.setUpdatesDeferred(deferred)
        relatedRenderStore.setUpdatesDeferred(deferred)
        interactionRenderStore.setUpdatesDeferred(deferred)
        descriptionRenderStore.setUpdatesDeferred(deferred)
        playbackRenderStore.pageSelectorStore.setUpdatesDeferred(deferred)
    }
    func setPlaybackRenderUpdatesDeferred(_ deferred: Bool) { playbackRenderStore.setUpdatesDeferred(deferred) }
    func syncAllRenderStores() {
        syncCommentsRenderStore()
        syncRelatedRenderStore()
        syncInteractionRenderStore()
        syncPlaybackRenderStore()
        syncCommentThreadRenderStore()
        syncFavoriteFolderRenderStore()
        syncDanmakuSettingsRenderStore()
        syncDanmakuRenderStore()
        syncNetworkDiagnosticsRenderStore()
        syncDescriptionRenderStore()
        syncPlayerIdentityRenderStore()
    }
    func syncCommentsRenderStore() {
        commentsRenderStore.update(
            detail: detail, comments: comments, state: commentState, loadMoreState: commentLoadMoreState,
            selectedSort: selectedCommentSort, didCompleteInitialLoad: didCompleteInitialCommentLoad,
            hasMoreComments: hasMoreComments, foldCard: commentFoldCard,
            isLoadingFoldedComments: isLoadingFoldedComments,
            inputDisable: commentListState.subjectControl?.inputDisable ?? false,
            inputDisableText: commentListState.subjectControl?.rootText)
    }
    func refreshDetailDisplayMetrics() { detailDisplayMetrics = VideoDetailDisplayMetrics(video: detail) }
    func refreshUploaderFanCountText() {
        let fanCount = uploaderProfile?.follower ?? uploaderProfile?.card?.fans
        uploaderFanCountText = "粉丝 \(BiliFormatters.compactCount(fanCount))"
    }
    func syncCommentThreadRenderStore() {
        commentThreadRenderStore.update(
            replyThreads: replyThreads, replyThreadStates: replyThreadStates, replyThreadHasMore: replyThreadHasMore,
            replyThreadSorts: replyThreadSorts, replyThreadFoldCards: replyThreadFoldCards,
            replyThreadLoadingFoldIDs: replyThreadLoadingFoldIDs, dialogThreads: dialogThreads,
            dialogThreadStates: dialogThreadStates, dialogThreadHasMore: dialogThreadHasMore)
    }
    func syncDanmakuRenderStore() { danmakuRenderStore.update(VideoDetailDanmakuRenderSnapshot(viewModel: self)) }
    func syncRelatedRenderStore() {
        relatedRenderStore.update(related: related, state: relatedState, lastLoadTimedOut: lastRelatedLoadTimedOut)
    }
    func syncInteractionRenderStore() {
        interactionRenderStore.update(
            interactionState: interactionState, interactionMessage: interactionMessage,
            isMutatingInteraction: isMutatingInteraction, isMutatingLike: isMutatingLike,
            isMutatingCoin: isMutatingCoin, isMutatingFavorite: isMutatingFavorite, isMutatingFollow: isMutatingFollow,
            mutatingFollowMIDs: mutatingFollowMIDs,
            playbackFallbackMessage: playbackFallbackMessage)
    }
    func syncPlaybackRenderStore() { playbackRenderStore.update(VideoDetailPlaybackRenderSnapshot(viewModel: self)) }
    func syncFavoriteFolderRenderStore() {
        favoriteFolderRenderStore.update(VideoDetailFavoriteFolderRenderSnapshot(viewModel: self))
    }
    func syncDanmakuSettingsRenderStore() {
        danmakuSettingsRenderStore.update(VideoDetailDanmakuSettingsRenderSnapshot(viewModel: self))
    }
    func syncNetworkDiagnosticsRenderStore() {
        networkDiagnosticsRenderStore.update(VideoDetailNetworkDiagnosticsRenderSnapshot(viewModel: self))
    }
    func syncDescriptionRenderStore() {
        descriptionRenderStore.update(VideoDetailDescriptionRenderSnapshot(viewModel: self))
    }
    func syncPlayerIdentityRenderStore() {
        playerIdentityRenderStore.update(
            VideoDetailPlayerIdentityRenderSnapshot(
                playerViewModel: stablePlayerViewModel, transitionSnapshot: playbackTransitionSnapshot,
                transitionFallbackCoverURL: playbackTransitionFallbackCoverURL,
                transitionPlayerOpacity: playbackTransitionOpacity))
    }
    func scheduleRenderStoreSync(_ syncs: VideoDetailRenderStoreSyncMask) {
        guard !syncs.isEmpty else { return }
        pendingRenderStoreSyncs.formUnion(syncs)
        guard renderStoreSyncTask == nil else { return }
        renderStoreSyncGeneration += 1
        let syncGeneration = renderStoreSyncGeneration
        renderStoreSyncTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: Self.renderStoreSyncCoalescingDelayNanoseconds)
            guard let self, !Task.isCancelled, self.renderStoreSyncGeneration == syncGeneration else { return }
            let pending = self.pendingRenderStoreSyncs
            self.pendingRenderStoreSyncs = []
            self.renderStoreSyncTask = nil
            if pending.contains(.interaction) { self.syncInteractionRenderStore() }
            if pending.contains(.playback) { self.syncPlaybackRenderStore() }
            if pending.contains(.favoriteFolder) { self.syncFavoriteFolderRenderStore() }
            if pending.contains(.danmakuSettings) { self.syncDanmakuSettingsRenderStore() }
            if pending.contains(.networkDiagnostics) { self.syncNetworkDiagnosticsRenderStore() }
            if pending.contains(.description) { self.syncDescriptionRenderStore() }
            if pending.contains(.playerIdentity) { self.syncPlayerIdentityRenderStore() }
            if pending.contains(.danmaku) { self.syncDanmakuRenderStore() }
        }
    }
}
