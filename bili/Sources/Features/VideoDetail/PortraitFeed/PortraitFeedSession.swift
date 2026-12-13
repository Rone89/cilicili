import Combine
import CoreGraphics
import Foundation
import UIKit

/// The list the portrait player was opened from: the home recommend feed (Issue #78). The portrait player only
/// reads it and never pages it, so the home feed's order, cursor and preloads stay as they were.
@MainActor protocol PortraitFeedSource: AnyObject {
    /// Already filtered and de-duplicated by the source, in display order.
    var portraitFeedVideos: [VideoItem] { get }
}

/// One request's worth of videos for the part of the portrait feed after the opening list.
nonisolated enum PortraitFeedPage: Equatable, Sendable {
    /// Already filtered by the user's rules, in display order. It can be empty or repeat videos the feed has.
    case videos([VideoItem])
    /// The provider has nothing more; the next provider takes over.
    case exhausted
}

/// Supplies the videos after the opening list: the related list of a detail page's video, then a recommendation
/// stream of the portrait player's own. A provider throws on a network or API error.
@MainActor protocol PortraitFeedPageProvider: AnyObject {
    func nextPortraitFeedPage(excluding knownBVIDs: Set<String>) async throws -> PortraitFeedPage
}

/// What the portrait feed needs from the detail page that shows it.
@MainActor protocol PortraitFeedSessionHost: AnyObject {
    var allowsPortraitFeedPaging: Bool { get }
    /// Switches the page to `video` in place. `startsPlayback` plays it although the previous video had ended.
    func switchToPortraitFeedVideo(_ video: VideoItem, startsPlayback: Bool)
    func showPortraitFeedNotice(_ message: String)
    /// Watched videos are left out of new pages.
    func portraitFeedWatchedBVIDs() -> Set<String>
    /// The video that ended is still on screen and still at its end, so a delayed automatic advance may run.
    func canFinishPortraitFeedAutoAdvance(from bvid: String) -> Bool
}

nonisolated enum PortraitFeedLoadPolicy {
    /// Requests one load may make while pages come back empty, repeated or already watched.
    static let maximumRequestsPerLoad = 3
    /// Loads in a row that found nothing new before automatic loading waits for a swipe past the end.
    static let maximumAutomaticEmptyLoads = 2
    /// After a failed load automatic loading waits this long; a swipe past the end retries at once.
    static let failureBackoff: TimeInterval = 8
    /// Shortest gap between two loads started by swiping past the end.
    static let manualRetryInterval: TimeInterval = 1
}

nonisolated enum PortraitFeedDirection: Equatable, Sendable {
    /// Swipe up: the next video slides in from below.
    case next
    /// Swipe down: the previous video slides in from above.
    case previous
    var offset: Int { self == .next ? 1 : -1 }
}

/// Draws the paging transition. The player surface host adopts it while the portrait feed is active.
@MainActor protocol PortraitFeedPagingPresenting: AnyObject {
    var portraitFeedPagingContainerHeight: CGFloat { get }
    func portraitFeedPagingDidBegin(previous: VideoItem?, next: VideoItem?)
    func portraitFeedPagingUpdate(offset: CGFloat, direction: PortraitFeedDirection?, neighbor: VideoItem?)
    /// Animates to the neighbor when `direction` is set, otherwise back to rest; then calls `completion`.
    /// After a committed page the neighbor's cover stays on top of the player until `DidSettle`.
    func portraitFeedPagingFinish(
        direction: PortraitFeedDirection?, neighbor: VideoItem?, velocity: CGFloat,
        completion: @escaping @MainActor () -> Void)
    /// `video` is nil when a committed page could not switch; the presenter then drops the cover.
    func portraitFeedPagingDidSettle(switchedTo video: VideoItem?)
}

nonisolated enum PortraitFeedPagingPolicy {
    static let commitDistanceFraction: CGFloat = 0.18
    static let commitVelocity: CGFloat = 700
    static let rubberBandFactor: CGFloat = 0.25
    /// Load the next page while this many videos are still ahead.
    static let loadMoreLookahead = 3
    static func direction(forTranslation translationY: CGFloat) -> PortraitFeedDirection? {
        if translationY < 0 { return .next }
        if translationY > 0 { return .previous }
        return nil
    }
    static func displayedOffset(translationY: CGFloat, hasNeighbor: Bool) -> CGFloat {
        hasNeighbor ? translationY : translationY * rubberBandFactor
    }
    /// Distance or a flick in the drag direction commits; a flick back against it always cancels.
    static func shouldCommit(translationY: CGFloat, velocityY: CGFloat, containerHeight: CGFloat, hasNeighbor: Bool)
        -> Bool
    {
        guard hasNeighbor, containerHeight > 0, translationY != 0 else { return false }
        let threshold = containerHeight * commitDistanceFraction
        if translationY < 0 {
            if velocityY > commitVelocity { return false }
            return -translationY >= threshold || velocityY <= -commitVelocity
        }
        if velocityY < -commitVelocity { return false }
        return translationY >= threshold || velocityY >= commitVelocity
    }
    static func needsLoadMore(currentIndex: Int, count: Int) -> Bool {
        count - 1 - currentIndex < loadMoreLookahead
    }
    /// Keeps the source order, drops videos the portrait player does not handle and repeated BV ids.
    static func eligibleItems(_ videos: [VideoItem]) -> [VideoItem] {
        var seen = Set<String>()
        return videos.filter { HomePortraitPlaybackPolicy.isEligible($0) && seen.insert($0.bvid).inserted }
    }
    /// Starts at the tapped video. Videos above it stay reachable by swiping down.
    static func initialItems(start: VideoItem, candidates: [VideoItem]) -> (items: [VideoItem], index: Int) {
        let items = eligibleItems(candidates)
        if let index = items.firstIndex(where: { $0.bvid == start.bvid }) {
            var resolved = items
            resolved[index] = start
            return (resolved, index)
        }
        return ([start] + items.filter { $0.bvid != start.bvid }, 0)
    }
    /// New videos of a continuation page in page order: eligible, not in the feed yet and not watched. A page of
    /// only repeated or watched videos yields nothing, so the next page is requested instead.
    static func freshItems(_ page: [VideoItem], knownBVIDs: Set<String>, watchedBVIDs: Set<String>) -> [VideoItem] {
        var seen = knownBVIDs
        return eligibleItems(page).filter { !watchedBVIDs.contains($0.bvid) && seen.insert($0.bvid).inserted }
    }
    /// Videos the source gained after `existing.last`. When the source was replaced (a refresh, an account
    /// change), every new eligible video is appended instead, so the current position never jumps.
    static func appendedItems(existing: [VideoItem], sourceVideos: [VideoItem]) -> [VideoItem] {
        let eligible = eligibleItems(sourceVideos)
        var seen = Set(existing.map(\.bvid))
        let tail: ArraySlice<VideoItem>
        if let lastBVID = existing.last?.bvid, let lastIndex = eligible.lastIndex(where: { $0.bvid == lastBVID }) {
            tail = eligible[eligible.index(after: lastIndex)...]
        } else {
            tail = eligible[...]
        }
        return tail.filter { seen.insert($0.bvid).inserted }
    }
}

/// State of one portrait-feed visit: the list, the current index and whether the portrait player is still shown.
/// The detail page's view model owns it; swiping switches that view model to another video in place.
///
/// The list starts with the videos the player was opened from (the home feed, or a detail page's video and its
/// related videos). Near its end, `providers` add more: the start video's whole related list, then a
/// recommendation stream with its own cursor, so swiping never runs out and the home feed is never paged.
@MainActor final class PortraitFeedSession: ObservableObject {
    @Published private(set) var items: [VideoItem]
    @Published private(set) var currentIndex: Int
    /// True while the detail page shows the portrait player. Collapsing to the regular detail ends it for good.
    @Published private(set) var isPresentationActive = true
    @Published private(set) var isLoadingMore = false
    /// The last load's error, cleared by a load that adds videos. The current video always stays.
    @Published private(set) var loadMoreErrorMessage: String?
    private weak var source: (any PortraitFeedSource)?
    private let opensFromSourceList: Bool
    private let startBVID: String
    private let relatedAnchorBVID: String?
    weak var pagingPresenter: (any PortraitFeedPagingPresenting)?
    private(set) weak var owner: VideoDetailViewModel?
    weak var host: (any PortraitFeedSessionHost)?
    /// Nil until the detail page activates the session, which then builds the default providers.
    private var providers: [any PortraitFeedPageProvider]?
    private var providerIndex = 0
    private var loadMoreTask: Task<Void, Never>?
    /// Bumped when a load is abandoned, so its late result is dropped.
    private var loadGeneration = 0
    private var automaticEmptyLoads = 0
    private var lastFailureAt: Date?
    private var lastManualLoadAt: Date?
    /// The video whose natural end waits for the next page (播完自动切到下一条).
    private(set) var pendingAutoAdvanceBVID: String?
    /// The video an automatic advance is paging to; it starts playing once switched.
    private var autoAdvanceTargetBVID: String?
    private var neighborPreloadTask: Task<Void, Never>?
    private var isPagingGestureActive = false
    private var isPagingAnimationInFlight = false
    private var lastEndOfFeedNoticeAt: Date?
    var clock: () -> Date = { Date() }
    init(
        startVideo: VideoItem, candidates: [VideoItem], source: (any PortraitFeedSource)?,
        providers: [any PortraitFeedPageProvider]? = nil
    ) {
        let initial = PortraitFeedPagingPolicy.initialItems(start: startVideo, candidates: candidates)
        items = initial.items
        currentIndex = initial.index
        self.source = source
        opensFromSourceList = source != nil
        startBVID = startVideo.bvid
        relatedAnchorBVID = source == nil && initial.items.count == 1 ? startVideo.bvid : nil
        self.providers = providers
    }
    deinit {
        loadMoreTask?.cancel()
        neighborPreloadTask?.cancel()
    }
    var currentVideo: VideoItem? { items.indices.contains(currentIndex) ? items[currentIndex] : nil }
    /// False only when every provider has run dry, which the recommendation stream never does.
    var canLoadMore: Bool { providers.map { providerIndex < $0.count } ?? false }
    func neighbor(_ direction: PortraitFeedDirection) -> VideoItem? {
        video(atOffset: direction.offset)
    }
    func video(atOffset offset: Int) -> VideoItem? {
        let index = currentIndex + offset
        return items.indices.contains(index) ? items[index] : nil
    }
    /// Starts the background work for the first video once the detail page owns the session.
    func activate(owner: VideoDetailViewModel) {
        self.owner = owner
        host = owner
        if providers == nil {
            providers = Self.defaultProviders(
                startBVID: startBVID, opensFromSourceList: opensFromSourceList, api: owner.api,
                libraryStore: owner.libraryStore)
        }
        preloadNeighbors()
        loadMoreIfNeeded()
    }
    /// A detail page's video continues with its related list, then recommendations. The home feed continues
    /// with recommendations of the portrait player's own.
    static func defaultProviders(
        startBVID: String, opensFromSourceList: Bool, api: BiliAPIClient, libraryStore: LibraryStore
    ) -> [any PortraitFeedPageProvider] {
        var providers: [any PortraitFeedPageProvider] = []
        if !opensFromSourceList {
            providers.append(PortraitFeedRelatedProvider(anchorBVID: startBVID, api: api, libraryStore: libraryStore))
        }
        providers.append(PortraitFeedRecommendProvider(api: api, libraryStore: libraryStore))
        return providers
    }
    /// Re-enters the portrait player from the regular detail page (its fullscreen button). The video on screen
    /// becomes the current item; one the page switched to in the meantime (合集, auto-play) joins the list after it.
    func resumePresentation(showing video: VideoItem) {
        guard !isPresentationActive else { return }
        alignCurrentIndex(with: video)
        isPresentationActive = true
        automaticEmptyLoads = 0
        lastFailureAt = nil
        preloadNeighbors()
        loadMoreIfNeeded()
    }
    /// Autoplay and episode selection can change the detail page without a paging gesture.
    func synchronizeCurrentVideo(_ video: VideoItem) {
        guard isPresentationActive, currentVideo?.bvid != video.bvid,
            HomePortraitPlaybackPolicy.isEligible(video)
        else { return }
        pendingAutoAdvanceBVID = nil
        alignCurrentIndex(with: video)
        preloadNeighbors()
        loadMoreIfNeeded()
    }
    private func alignCurrentIndex(with video: VideoItem) {
        if let index = items.firstIndex(where: { $0.bvid == video.bvid }) {
            currentIndex = index
        } else if HomePortraitPlaybackPolicy.isEligible(video) {
            let insertionIndex = min(currentIndex + 1, items.count)
            items.insert(video, at: insertionIndex)
            currentIndex = insertionIndex
        }
    }
    /// The related list can arrive after the user has already opened the portrait player.
    func appendRelatedVideosIfNeeded(_ videos: [VideoItem], for bvid: String) {
        guard relatedAnchorBVID == bvid, currentVideo?.bvid == bvid, items.count == 1 else { return }
        let additions = PortraitFeedPagingPolicy.eligibleItems(videos).filter { $0.bvid != bvid }
        guard !additions.isEmpty else { return }
        items.append(contentsOf: additions)
        preloadNeighbors()
    }
    /// Ends the portrait presentation: the page becomes a regular detail page and paging stops.
    func endPresentation() {
        guard isPresentationActive else { return }
        isPresentationActive = false
        isPagingGestureActive = false
        pendingAutoAdvanceBVID = nil
        autoAdvanceTargetBVID = nil
        cancelLoad()
        neighborPreloadTask?.cancel()
        neighborPreloadTask = nil
    }
    // MARK: - Paging gesture

    /// Called when a vertical swipe starts in the middle zone. Returns false to leave the swipe unhandled.
    func beginPagingGesture() -> Bool {
        guard isPresentationActive, !isPagingAnimationInFlight, host?.allowsPortraitFeedPaging == true,
            let pagingPresenter
        else { return false }
        pendingAutoAdvanceBVID = nil
        isPagingGestureActive = true
        pagingPresenter.portraitFeedPagingDidBegin(previous: neighbor(.previous), next: neighbor(.next))
        return true
    }
    /// Pages without a drag (VoiceOver actions, 播完自动切到下一条).
    func page(_ direction: PortraitFeedDirection) {
        guard isPresentationActive, !isPagingGestureActive, !isPagingAnimationInFlight,
            host?.allowsPortraitFeedPaging == true, let pagingPresenter
        else { return }
        guard let target = neighbor(direction) else {
            if direction == .next { handleSwipePastEnd() }
            return
        }
        isPagingAnimationInFlight = true
        pagingPresenter.portraitFeedPagingDidBegin(previous: neighbor(.previous), next: neighbor(.next))
        pagingPresenter.portraitFeedPagingFinish(direction: direction, neighbor: target, velocity: 0) { [weak self] in
            guard let self else { return }
            self.isPagingAnimationInFlight = false
            self.commit(direction, to: target)
        }
    }
    /// A failed first load has no mounted player surface to animate.
    func pageWithoutPlayer(_ direction: PortraitFeedDirection) {
        guard isPresentationActive, !isPagingGestureActive, !isPagingAnimationInFlight,
            host?.allowsPortraitFeedPaging == true
        else { return }
        guard let target = neighbor(direction) else {
            if direction == .next { handleSwipePastEnd() }
            return
        }
        commit(direction, to: target)
    }
    func updatePagingGesture(translationY: CGFloat) {
        guard isPagingGestureActive, let pagingPresenter else { return }
        let direction = PortraitFeedPagingPolicy.direction(forTranslation: translationY)
        let neighbor = direction.flatMap { self.neighbor($0) }
        pagingPresenter.portraitFeedPagingUpdate(
            offset: PortraitFeedPagingPolicy.displayedOffset(translationY: translationY, hasNeighbor: neighbor != nil),
            direction: direction, neighbor: neighbor)
    }
    func endPagingGesture(translationY: CGFloat, velocityY: CGFloat, cancelled: Bool) {
        guard isPagingGestureActive else { return }
        isPagingGestureActive = false
        guard let pagingPresenter else { return }
        let direction = PortraitFeedPagingPolicy.direction(forTranslation: translationY)
        let neighbor = direction.flatMap { self.neighbor($0) }
        let commits =
            !cancelled && isPresentationActive && host?.allowsPortraitFeedPaging == true
            && PortraitFeedPagingPolicy.shouldCommit(
                translationY: translationY, velocityY: velocityY,
                containerHeight: pagingPresenter.portraitFeedPagingContainerHeight, hasNeighbor: neighbor != nil)
        if !cancelled, direction == .next, neighbor == nil { handleSwipePastEnd() }
        let committedDirection = commits ? direction : nil
        let committedVideo = commits ? neighbor : nil
        isPagingAnimationInFlight = true
        pagingPresenter.portraitFeedPagingFinish(
            direction: committedDirection, neighbor: committedVideo, velocity: velocityY
        ) { [weak self] in
            guard let self else { return }
            self.isPagingAnimationInFlight = false
            if let committedDirection, let committedVideo { self.commit(committedDirection, to: committedVideo) }
        }
    }
    private func commit(_ direction: PortraitFeedDirection, to video: VideoItem) {
        let index = currentIndex + direction.offset
        guard isPresentationActive, let host, host.allowsPortraitFeedPaging, items.indices.contains(index),
            items[index].bvid == video.bvid
        else {
            autoAdvanceTargetBVID = nil
            pagingPresenter?.portraitFeedPagingDidSettle(switchedTo: nil)
            return
        }
        let startsPlayback = autoAdvanceTargetBVID == video.bvid
        autoAdvanceTargetBVID = nil
        pendingAutoAdvanceBVID = nil
        currentIndex = index
        host.switchToPortraitFeedVideo(video, startsPlayback: startsPlayback)
        pagingPresenter?.portraitFeedPagingDidSettle(switchedTo: video)
        preloadNeighbors()
        loadMoreIfNeeded()
    }
    private func handleSwipePastEnd() {
        let canLoad = canLoadMore
        let hadError = loadMoreErrorMessage != nil
        loadMoreIfNeeded(force: true)
        let now = clock()
        if let lastEndOfFeedNoticeAt, now.timeIntervalSince(lastEndOfFeedNoticeAt) < 2 { return }
        lastEndOfFeedNoticeAt = now
        let message: String
        if !canLoad {
            message = "已经是最后一个视频了"
        } else if hadError {
            message = "正在重试加载推荐"
        } else {
            message = "正在加载更多推荐"
        }
        host?.showPortraitFeedNotice(message)
    }
    // MARK: - 播完自动切到下一条

    /// The current video ended on its own with 播完自动切到下一条 on. Pages to the next video, or waits for the
    /// next page and pages once it arrives. Does nothing while the user is already swiping.
    func advanceAfterPlaybackEnded(bvid: String) {
        guard isPresentationActive, currentVideo?.bvid == bvid, !isPagingGestureActive, !isPagingAnimationInFlight
        else { return }
        if neighbor(.next) != nil {
            pendingAutoAdvanceBVID = nil
            pageToNextAutomatically()
            return
        }
        pendingAutoAdvanceBVID = bvid
        mergeSourceVideos()
        if neighbor(.next) != nil {
            finishPendingAutoAdvanceIfNeeded()
            return
        }
        startLoad(isManual: true, at: clock())
        guard isLoadingMore else {
            pendingAutoAdvanceBVID = nil
            host?.showPortraitFeedNotice("已经是最后一个视频了")
            return
        }
        host?.showPortraitFeedNotice("正在加载下一个视频")
    }
    private func pageToNextAutomatically() {
        autoAdvanceTargetBVID = neighbor(.next)?.bvid
        if pagingPresenter != nil {
            page(.next)
        } else {
            pageWithoutPlayer(.next)
        }
        // A page that did not start (the player is leaving, a lock) must not make a later swipe autoplay.
        if !isPagingAnimationInFlight { autoAdvanceTargetBVID = nil }
    }
    private func finishPendingAutoAdvanceIfNeeded() {
        guard let bvid = pendingAutoAdvanceBVID else { return }
        pendingAutoAdvanceBVID = nil
        guard isPresentationActive, currentVideo?.bvid == bvid, neighbor(.next) != nil, !isPagingGestureActive,
            !isPagingAnimationInFlight, host?.canFinishPortraitFeedAutoAdvance(from: bvid) == true
        else { return }
        pageToNextAutomatically()
    }
    // MARK: - Pagination

    /// Keeps a few videos ahead of the current one. `force` is a swipe past the end: it retries at once, after a
    /// failure or after empty pages, at most once a second.
    func loadMoreIfNeeded(force: Bool = false) {
        guard isPresentationActive else { return }
        mergeSourceVideos()
        let now = clock()
        if force {
            if let lastManualLoadAt, now.timeIntervalSince(lastManualLoadAt) < PortraitFeedLoadPolicy.manualRetryInterval
            {
                return
            }
        } else {
            guard PortraitFeedPagingPolicy.needsLoadMore(currentIndex: currentIndex, count: items.count),
                automaticEmptyLoads < PortraitFeedLoadPolicy.maximumAutomaticEmptyLoads,
                lastFailureAt.map({ now.timeIntervalSince($0) >= PortraitFeedLoadPolicy.failureBackoff }) ?? true
            else { return }
        }
        startLoad(isManual: force, at: now)
    }
    private func startLoad(isManual: Bool, at now: Date) {
        guard isPresentationActive, loadMoreTask == nil, canLoadMore else { return }
        if isManual {
            lastManualLoadAt = now
            automaticEmptyLoads = 0
        }
        isLoadingMore = true
        loadGeneration += 1
        let generation = loadGeneration
        let watchedBVIDs = host?.portraitFeedWatchedBVIDs() ?? []
        loadMoreTask = Task { [weak self] in
            guard let self else { return }
            let outcome = await self.fetchNextBatch(watchedBVIDs: watchedBVIDs)
            guard generation == self.loadGeneration, !Task.isCancelled else { return }
            self.finishLoad(outcome)
        }
    }
    private func cancelLoad() {
        loadGeneration += 1
        loadMoreTask?.cancel()
        loadMoreTask = nil
        isLoadingMore = false
    }
    private enum LoadOutcome {
        case appended([VideoItem])
        case empty
        case failed(String)
        case cancelled
    }
    /// Asks the providers in order until one returns videos the feed does not have. Bounded by
    /// `maximumRequestsPerLoad`, so empty or repeated pages never turn into an endless request loop.
    private func fetchNextBatch(watchedBVIDs: Set<String>) async -> LoadOutcome {
        var requests = 0
        var lastError: Error?
        while requests < PortraitFeedLoadPolicy.maximumRequestsPerLoad, let providers,
            providerIndex < providers.count
        {
            let provider = providers[providerIndex]
            let isLastProvider = providerIndex == providers.count - 1
            let page: PortraitFeedPage
            do {
                page = try await provider.nextPortraitFeedPage(excluding: Set(items.map(\.bvid)))
            } catch {
                // Only this load being abandoned is a cancellation. A request cancelled elsewhere is a failure, so
                // a user waiting at the end hears about it and can retry.
                if Task.isCancelled { return .cancelled }
                lastError = error
                requests += 1
                // An earlier provider (the related list) gives way to the recommendation stream.
                if isLastProvider { break }
                providerIndex += 1
                continue
            }
            if Task.isCancelled || !isPresentationActive { return .cancelled }
            switch page {
            case .exhausted:
                providerIndex += 1
            case .videos(let videos):
                requests += 1
                let fresh = PortraitFeedPagingPolicy.freshItems(
                    videos, knownBVIDs: Set(items.map(\.bvid)), watchedBVIDs: watchedBVIDs)
                if !fresh.isEmpty { return .appended(fresh) }
            }
        }
        if let lastError { return .failed(lastError.localizedDescription) }
        return .empty
    }
    private func finishLoad(_ outcome: LoadOutcome) {
        loadMoreTask = nil
        isLoadingMore = false
        switch outcome {
        case .cancelled:
            pendingAutoAdvanceBVID = nil
        case .appended(let videos):
            automaticEmptyLoads = 0
            lastFailureAt = nil
            loadMoreErrorMessage = nil
            let hadNext = neighbor(.next) != nil
            items.append(contentsOf: videos)
            if !hadNext { preloadNeighbors() }
            finishPendingAutoAdvanceIfNeeded()
            loadMoreIfNeeded()
        case .empty:
            automaticEmptyLoads += 1
            reportNoNextVideo("暂时没有更多推荐，稍后上滑重试")
        case .failed(let message):
            lastFailureAt = clock()
            loadMoreErrorMessage = message
            reportNoNextVideo("加载失败，上滑重试")
        }
    }
    /// Only a user waiting at the end hears about a load that added nothing; the current video stays.
    private func reportNoNextVideo(_ message: String) {
        pendingAutoAdvanceBVID = nil
        guard neighbor(.next) == nil else { return }
        host?.showPortraitFeedNotice(message)
    }
    /// Adds videos the home feed gained on its own (a page it loaded or a refresh), without paging it.
    private func mergeSourceVideos() {
        guard let source else { return }
        let appended = PortraitFeedPagingPolicy.appendedItems(existing: items, sourceVideos: source.portraitFeedVideos)
        guard !appended.isEmpty else { return }
        let hadNext = neighbor(.next) != nil
        items.append(contentsOf: appended)
        if !hadNext { preloadNeighbors() }
    }
    // MARK: - Preload

    /// Give the current video its first frame before using the same focused-playback exception as related
    /// prefetch. Ordinary utility requests for other videos are rejected during the five-second focus window.
    func preloadNeighbors() {
        guard isPresentationActive, let owner, let current = currentVideo else { return }
        let api = owner.api
        let preferredQuality = owner.libraryStore.effectivePreferredVideoQuality
        let cdnPreference = owner.libraryStore.effectivePlaybackCDNPreference
        let next = neighbor(.next)
        let previous = neighbor(.previous)
        let coverURLs = [next, previous, video(atOffset: 2)].compactMap { $0?.portraitFeedCoverURL }
        neighborPreloadTask?.cancel()
        neighborPreloadTask = Task(priority: .utility) { [weak owner] in
            guard owner?.canPreloadPortraitNeighbors(for: current.bvid) == true else { return }
            await VideoPreloadCenter.shared.prioritizePlayback(for: current)
            guard !Task.isCancelled, await owner?.waitForFirstFrameOrFailure() == true,
                owner?.canPreloadPortraitNeighbors(for: current.bvid) == true
            else { return }
            let warmsPlayback = !PlaybackEnvironment.current.shouldPreferConservativePlayback
            if warmsPlayback, let next {
                await VideoPreloadCenter.shared.preloadPlayInfo(
                    next, api: api, preferredQuality: preferredQuality, cdnPreference: cdnPreference,
                    priority: .userInitiated, warmsMedia: true, mediaWarmupMode: .full, mediaWarmupDelay: 1.2,
                    preloadSource: "portraitFeed")
            }
            guard owner?.canPreloadPortraitNeighbors(for: current.bvid) == true else { return }
            if warmsPlayback, let previous {
                await VideoPreloadCenter.shared.preloadPlayInfo(
                    previous, api: api, preferredQuality: preferredQuality, cdnPreference: cdnPreference,
                    priority: .userInitiated, warmsMedia: false, preloadSource: "portraitFeed")
            }
            guard !coverURLs.isEmpty, owner?.canPreloadPortraitNeighbors(for: current.bvid) == true else { return }
            await RemoteImageCache.shared.prefetch(
                coverURLs, targetPixelSize: PortraitFeedCoverImage.targetPixelSize, maximumConcurrentLoads: 2)
        }
    }
}

/// The start video's whole related list, once (the detail page shows only six of it). It reuses the related cache
/// and request the detail page started, and the related-video filters.
@MainActor final class PortraitFeedRelatedProvider: PortraitFeedPageProvider {
    private let anchorBVID: String
    private let api: BiliAPIClient
    private let libraryStore: LibraryStore
    private var didDeliver = false
    init(anchorBVID: String, api: BiliAPIClient, libraryStore: LibraryStore) {
        self.anchorBVID = anchorBVID
        self.api = api
        self.libraryStore = libraryStore
    }
    func nextPortraitFeedPage(excluding knownBVIDs: Set<String>) async throws -> PortraitFeedPage {
        guard !didDeliver else { return .exhausted }
        let related = try await VideoPreloadCenter.shared.relatedVideos(
            for: anchorBVID, api: api, priority: .userInitiated)
        // An abandoned load (collapsing to the detail page) drops this page, so it is offered again next time,
        // from the related cache, instead of being skipped.
        try Task.checkCancellation()
        didDeliver = true
        let unblocked = HomeRecommendationFeedbackPolicy.filtered(
            related, blockedMIDs: libraryStore.blockedHomeRecommendationUPMIDs)
        return .videos(
            VideoDetailRelatedSelectionPolicy.selectRecommendations(
                from: unblocked, currentBVID: anchorBVID, watchedBVIDs: [],
                filterConfiguration: libraryStore.videoRecommendationFilterConfiguration, limit: unblocked.count))
    }
}

/// The portrait player's own recommendation stream. It follows the home feed's request rules (feed source, guest
/// mode, blocked uploaders, recommendation filters) with a cursor of its own, so the home feed's order, cursor and
/// prewarmed page are never touched.
@MainActor final class PortraitFeedRecommendProvider: PortraitFeedPageProvider {
    private let coordinator: HomeFeedPageCoordinator
    private var hasLoadedFirstPage = false
    init(api: BiliAPIClient, libraryStore: LibraryStore) {
        coordinator = HomeFeedPageCoordinator(api: api, libraryStore: libraryStore, recommendCursorScope: .portraitFeed)
    }
    func nextPortraitFeedPage(excluding knownBVIDs: Set<String>) async throws -> PortraitFeedPage {
        let advancesCursor = hasLoadedFirstPage
        if advancesCursor {
            coordinator.advanceCursor(for: .recommend)
        } else {
            coordinator.resetCursor(for: .recommend)
        }
        do {
            let page = try await coordinator.fetchCurrentPage(for: .recommend, existingIDs: knownBVIDs)
            hasLoadedFirstPage = true
            return .videos(page)
        } catch {
            if advancesCursor { coordinator.rollbackCursor(for: .recommend) }
            throw error
        }
    }
}

nonisolated enum PortraitFeedCoverImage {
    static let targetPixelSize = 1080
}

extension VideoItem {
    nonisolated var portraitFeedCoverURL: URL? {
        guard let picture = pic?.normalizedBiliURL(), !picture.isEmpty else { return nil }
        return URL(string: picture)
    }
}

/// Detail-page actions the portrait player uses, provided by the page's rotation bridge.
struct PortraitFeedDetailActions {
    let showCoinPicker: () -> Void
    let showFavoriteFolders: () -> Void
    /// Tapping the uploader's avatar opens their space.
    let openUploaderSpace: (VideoOwner) -> Void
    /// The detail player's 竖屏 button: enters the portrait player, or goes back to it.
    let enterPortraitFeed: () -> Void
}

/// Navigation route for a detail page opened in the portrait player. Hashing by session keeps the page alive
/// while swiping changes the video it shows.
struct PortraitFeedRoute: Hashable {
    let startVideo: VideoItem
    let session: PortraitFeedSession
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.session === rhs.session }
    func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(session)) }
}
