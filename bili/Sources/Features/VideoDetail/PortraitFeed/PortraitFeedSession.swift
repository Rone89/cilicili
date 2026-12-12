import Combine
import CoreGraphics
import Foundation
import UIKit

/// A list that feeds the portrait player (Issue #78). The home recommend feed is the only source today.
@MainActor protocol PortraitFeedSource: AnyObject {
    /// Already filtered and de-duplicated by the source, in display order.
    var portraitFeedVideos: [VideoItem] { get }
    var portraitFeedLoadMoreErrorMessage: String? { get }
    func loadMorePortraitFeed() async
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
@MainActor final class PortraitFeedSession: ObservableObject {
    @Published private(set) var items: [VideoItem]
    @Published private(set) var currentIndex: Int
    /// True while the detail page shows the portrait player. Collapsing to the regular detail ends it for good.
    @Published private(set) var isPresentationActive = true
    @Published private(set) var isLoadingMore = false
    private weak var source: (any PortraitFeedSource)?
    private let relatedAnchorBVID: String?
    weak var pagingPresenter: (any PortraitFeedPagingPresenting)?
    private(set) weak var owner: VideoDetailViewModel?
    private var loadMoreTask: Task<Void, Never>?
    private var neighborPreloadTask: Task<Void, Never>?
    private var isPagingGestureActive = false
    private var isPagingAnimationInFlight = false
    private var lastEndOfFeedNoticeAt: Date?
    init(startVideo: VideoItem, candidates: [VideoItem], source: (any PortraitFeedSource)?) {
        let initial = PortraitFeedPagingPolicy.initialItems(start: startVideo, candidates: candidates)
        items = initial.items
        currentIndex = initial.index
        self.source = source
        relatedAnchorBVID = source == nil && initial.items.count == 1 ? startVideo.bvid : nil
    }
    deinit {
        loadMoreTask?.cancel()
        neighborPreloadTask?.cancel()
    }
    var currentVideo: VideoItem? { items.indices.contains(currentIndex) ? items[currentIndex] : nil }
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
        preloadNeighbors()
        loadMoreIfNeeded()
    }
    /// Re-enters the portrait player from the regular detail page (its fullscreen button). The video on screen
    /// becomes the current item; one the page switched to in the meantime (合集, auto-play) joins the list after it.
    func resumePresentation(showing video: VideoItem) {
        guard !isPresentationActive else { return }
        alignCurrentIndex(with: video)
        isPresentationActive = true
        preloadNeighbors()
        loadMoreIfNeeded()
    }
    /// Autoplay and episode selection can change the detail page without a paging gesture.
    func synchronizeCurrentVideo(_ video: VideoItem) {
        guard isPresentationActive, currentVideo?.bvid != video.bvid,
            HomePortraitPlaybackPolicy.isEligible(video)
        else { return }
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
        loadMoreTask?.cancel()
        loadMoreTask = nil
        isLoadingMore = false
        neighborPreloadTask?.cancel()
        neighborPreloadTask = nil
    }
    // MARK: - Paging gesture

    /// Called when a vertical swipe starts in the middle zone. Returns false to leave the swipe unhandled.
    func beginPagingGesture() -> Bool {
        guard isPresentationActive, !isPagingAnimationInFlight, owner?.allowsPortraitFeedPaging == true,
            let pagingPresenter
        else { return false }
        isPagingGestureActive = true
        pagingPresenter.portraitFeedPagingDidBegin(previous: neighbor(.previous), next: neighbor(.next))
        return true
    }
    /// Pages without a drag (VoiceOver actions).
    func page(_ direction: PortraitFeedDirection) {
        guard isPresentationActive, !isPagingGestureActive, !isPagingAnimationInFlight,
            owner?.allowsPortraitFeedPaging == true, let pagingPresenter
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
            owner?.allowsPortraitFeedPaging == true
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
            !cancelled && isPresentationActive && owner?.allowsPortraitFeedPaging == true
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
        guard isPresentationActive, let owner, owner.allowsPortraitFeedPaging, items.indices.contains(index),
            items[index].bvid == video.bvid
        else {
            pagingPresenter?.portraitFeedPagingDidSettle(switchedTo: nil)
            return
        }
        currentIndex = index
        owner.switchToPortraitFeedVideo(video)
        pagingPresenter?.portraitFeedPagingDidSettle(switchedTo: video)
        preloadNeighbors()
        loadMoreIfNeeded()
    }
    private func handleSwipePastEnd() {
        let previousError = source?.portraitFeedLoadMoreErrorMessage
        loadMoreIfNeeded(force: true)
        let now = Date()
        if let lastEndOfFeedNoticeAt, now.timeIntervalSince(lastEndOfFeedNoticeAt) < 2 { return }
        lastEndOfFeedNoticeAt = now
        let message: String
        if source == nil {
            message = "已经是最后一个视频了"
        } else if let previousError, !previousError.isEmpty {
            message = "正在重试加载推荐"
        } else {
            message = "正在加载更多推荐"
        }
        owner?.transientFeedbackToast = VideoDetailTransientToast(message: message)
    }
    // MARK: - Pagination

    func loadMoreIfNeeded(force: Bool = false) {
        guard isPresentationActive, loadMoreTask == nil, let source else { return }
        guard force || PortraitFeedPagingPolicy.needsLoadMore(currentIndex: currentIndex, count: items.count) else {
            return
        }
        isLoadingMore = true
        loadMoreTask = Task { [weak self, source] in
            await source.loadMorePortraitFeed()
            guard let self, !Task.isCancelled else { return }
            self.mergeSourceVideos()
            self.isLoadingMore = false
            self.loadMoreTask = nil
            if self.neighbor(.next) == nil, let error = source.portraitFeedLoadMoreErrorMessage, !error.isEmpty {
                self.owner?.transientFeedbackToast = VideoDetailTransientToast(message: "加载失败，上滑重试")
            }
        }
    }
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
