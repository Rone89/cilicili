import Foundation

/// Portrait player behavior of the detail view model (Issue #78). Swiping reuses the in-place content switch
/// that 合集 episodes use, so the page, its player session, danmaku, history and settings stay the same objects.
extension VideoDetailViewModel {
    var isPortraitFeedPresentationActive: Bool { portraitFeed?.isPresentationActive == true }
    /// Late pagination can outlive the visible page. Never let it take focus from a newly opened player.
    func canPreloadPortraitNeighbors(for bvid: String) -> Bool {
        isPortraitFeedPresentationActive && !isExitingVideoDetailRoute && !isPlaybackTerminatedForNavigation
            && !isPlaybackStopPending && isCurrentVideoContext(bvid: bvid)
    }
    var allowsPortraitFeedPaging: Bool {
        isPortraitFeedPresentationActive && playbackContentMode == .video && !isPlaybackInvalidatedForNavigation
            && !isPlaybackTerminatedForNavigation && stablePlayerViewModel?.isFullscreenScreenLocked != true
    }
    /// Switches the page to `video` without leaving it. Only the current video plays, outputs audio and
    /// reports history; every pending request of the previous video is cancelled or ignored on arrival.
    func switchToPortraitFeedVideo(_ video: VideoItem) {
        guard allowsPortraitFeedPaging, !VideoListenQueueBuilder.representsSameVideo(video, detail) else { return }
        playbackCompletionTask?.cancel()
        playbackCompletionTask = nil
        playbackCompletionTaskToken = nil
        cancelSupplementalWork()
        cancelRelatedLoadingTask()
        isAwaitingInitialManualPlayback = !libraryStore.videoDetailAutoplayEnabled
        isAwaitingRelatedVideoReturnPlayback = false
        pendingAutomaticPlaybackIntent = nil
        if playbackOptions.recordsPlaybackHistory { libraryStore.recordSessionWatchedVideo(bvid: video.bvid) }
        let targetCID = Self.portraitPlaybackCID(for: video)
        applySwitchedVideoContent(
            video, targetCID: targetCID, didResolveResume: !playbackOptions.resumesPlaybackHistory,
            reloadsInlineContent: false, setsLoadedState: true)
        portraitFeedNeedsInlineContentReload = true
        beginCloudHistoryResumeFetchIfNeeded()
        let switchedBVID = video.bvid
        if let targetCID {
            startPagePlayURLLoadTask { vm, token in
                vm.pageLoadingToken == token && vm.detail.bvid == switchedBVID && vm.selectedCID == targetCID
            }
            trackBackgroundTask(Task(priority: .utility) { [weak self] in
                guard let self, self.isCurrentVideoContext(bvid: switchedBVID) else { return }
                if self.libraryStore.videoDetailAutoplayEnabled {
                    _ = await self.waitForPlaybackStartupRelease(acceptsFailure: true)
                }
                guard self.isCurrentVideoContext(bvid: switchedBVID) else { return }
                await self.refreshDetailMetadata()
            })
        } else {
            playURLState = .loading
            trackBackgroundTask(Task(priority: .userInitiated) { [weak self] in
                await self?.resolvePortraitFeedPlayback(for: switchedBVID)
            })
        }
        PlayerMetricsLog.record(
            .playbackRecovery, metricsID: video.bvid, title: video.title,
            message: "portraitFeed action=switch target=\(video.bvid)")
    }
    nonisolated static func portraitPlaybackCID(for video: VideoItem) -> Int? {
        if let cid = video.cid, cid > 0 { return cid }
        return video.pages?.first(where: { $0.cid > 0 })?.cid
    }
    /// Resolve missing playback metadata separately. A profile or interaction request must never block the stream.
    private func resolvePortraitFeedPlayback(for bvid: String) async {
        guard isCurrentVideoContext(bvid: bvid), !isPlaybackTerminatedForNavigation else { return }
        do {
            let resolved = try await fetchFullDetail(identity: detailLoadIdentity, priority: .userInitiated)
            guard isCurrentVideoContext(bvid: bvid), !isPlaybackTerminatedForNavigation else { return }
            guard let cid = Self.portraitPlaybackCID(for: resolved) else {
                playURLState = .failed("没有找到视频 CID，无法请求播放地址")
                return
            }
            detail = detail.mergingFilledValues(from: resolved)
            selectedCID = cid
            hasResolvedDetailMetadata = true
            state = .loaded
            syncCommentsRenderStore()
            beginCloudHistoryResumeFetchIfNeeded()
            scheduleUploaderAndInteractionLoadIfNeeded()
            await loadPlayURL()
        } catch {
            guard isCurrentVideoContext(bvid: bvid), !isPlaybackTerminatedForNavigation else { return }
            playURLState = .failed(error.localizedDescription)
        }
    }
    func retryPortraitFeedPlayback() async {
        guard allowsPortraitFeedPaging, !playURLState.isLoading else { return }
        let bvid = detail.bvid
        state = .loaded
        playURLState = .loading
        let retry = Task(priority: .userInitiated) { [weak self] in
            guard let self, self.isCurrentVideoContext(bvid: bvid) else { return }
            if let cid = self.selectedCID, cid > 0 {
                await self.retryPlayURL()
            } else {
                await self.resolvePortraitFeedPlayback(for: bvid)
            }
            if self.isCurrentVideoContext(bvid: bvid) { self.portraitFeed?.preloadNeighbors() }
        }
        trackBackgroundTask(retry)
        await retry.value
    }
    /// The detail player's 竖屏 button applies: a regular video, shown as a regular detail page.
    var canEnterPortraitFeedPresentation: Bool {
        !isPortraitFeedPresentationActive && playbackContentMode == .video
            && HomePortraitPlaybackPolicy.isEligible(detail) && !isPlaybackInvalidatedForNavigation
            && !isPlaybackTerminatedForNavigation
    }
    /// A page that came from the portrait player goes back to it. Any other page starts one with its own video
    /// first and its related videos after it; past those the session loads the whole related list, then
    /// recommendations of its own, so swiping keeps going.
    func enterPortraitFeedPresentation() {
        guard canEnterPortraitFeedPresentation else { return }
        if let portraitFeed {
            portraitFeed.resumePresentation(showing: detail)
            return
        }
        let session = PortraitFeedSession(startVideo: detail, candidates: related, source: nil)
        portraitFeed = session
        session.activate(owner: self)
    }
    /// Like button of the portrait player: same toggle as the detail page, with feedback shown as a toast because
    /// the detail page's interaction message is hidden there.
    func togglePortraitFeedLike() {
        guard !isPlaybackInvalidatedForNavigation, !isMutatingLike, !isMutatingInteraction else { return }
        guard sessionStore.isLoggedIn else {
            transientFeedbackToast = VideoDetailTransientToast(message: "登录后才能点赞")
            return
        }
        let bvid = detail.bvid
        Task { @MainActor [weak self] in
            guard let self, self.detail.bvid == bvid else { return }
            let succeeded = await self.toggleLike()
            guard !succeeded, self.detail.bvid == bvid, let message = self.interactionMessage, !message.isEmpty else {
                return
            }
            self.transientFeedbackToast = VideoDetailTransientToast(message: message)
        }
    }
    /// The portrait player's comment button: the video's comments in a sheet over the playing video, the same sheet
    /// dynamic posts use.
    func showPortraitFeedComments() {
        guard !isPlaybackInvalidatedForNavigation else { return }
        guard let aid = detail.aid, aid > 0, let target = commentTarget else {
            transientFeedbackToast = VideoDetailTransientToast(message: "评论信息加载中，请稍后再试")
            return
        }
        portraitComments.subject = CommentsSheetSubject(
            id: "video:\(target.oid):\(target.type)", commentOID: target.oid, commentType: target.type,
            replyCount: detail.stat?.reply, ownerMID: detail.owner?.mid, ownerName: detail.owner?.name,
            ownerFace: detail.owner?.face, referer: "https://www.bilibili.com/video/\(detail.bvid)")
    }
    /// Follow badge on the portrait player's avatar. It only follows; unfollowing stays on the detail page.
    func followFromPortraitFeed() {
        guard !isPlaybackInvalidatedForNavigation, !isMutatingFollow, !interactionState.isFollowing else { return }
        guard sessionStore.isLoggedIn else {
            transientFeedbackToast = VideoDetailTransientToast(message: "登录后才能关注")
            return
        }
        let bvid = detail.bvid
        Task { @MainActor [weak self] in
            guard let self, self.isCurrentVideoContext(bvid: bvid), !self.isMutatingInteraction,
                !self.interactionState.isFollowing, self.sessionStore.isLoggedIn
            else { return }
            if await self.toggleFollow() {
                Haptics.success()
            } else if self.detail.bvid == bvid, let message = self.interactionMessage, !message.isEmpty {
                self.transientFeedbackToast = VideoDetailTransientToast(message: message)
            }
        }
    }
    /// Collapsing to the regular detail page: paging stops and the inline content skipped while swiping loads.
    func endPortraitFeedPresentation() {
        guard let portraitFeed, portraitFeed.isPresentationActive else { return }
        portraitFeed.endPresentation()
        guard portraitFeedNeedsInlineContentReload, !isPlaybackInvalidatedForNavigation else { return }
        portraitFeedNeedsInlineContentReload = false
        scheduleRelatedLoadIfNeeded()
        beginInitialCommentsLoadIfNeeded(waitForPlaybackStart: false)
    }
}

extension VideoDetailViewModel: PortraitFeedSessionHost {
    func showPortraitFeedNotice(_ message: String) {
        transientFeedbackToast = VideoDetailTransientToast(message: message)
    }
    func portraitFeedWatchedBVIDs() -> Set<String> { libraryStore.watchedVideoBVIDs() }
}
