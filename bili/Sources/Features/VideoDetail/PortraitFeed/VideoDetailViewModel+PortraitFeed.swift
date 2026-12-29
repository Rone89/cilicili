import Foundation
import UIKit

/// 播完自动切到下一条 (Issue #78): what a natural end of the current video does in the portrait player.
nonisolated enum PortraitFeedAutoAdvancePolicy {
    enum Decision: Equatable, Sendable {
        /// The setting is off or the portrait player is not on screen: the playback order applies as before.
        case keepPlaybackOrder
        /// Page to the next video of the portrait feed instead of the playback order.
        case advance
        /// Neither pages nor runs the playback order (in the background, or after a drag to the end).
        case stayAtEnd
    }
    /// A seek this close before the end means the user's drag, not the video, reached the end.
    static let recentUserSeekInterval: TimeInterval = 1.5
    static func decision(
        isEnabled: Bool, isPresentationActive: Bool, isApplicationActive: Bool, isPortraitPlayerOnScreen: Bool,
        isUserSeeking: Bool, secondsSinceUserSeek: TimeInterval?
    ) -> Decision {
        guard isEnabled, isPresentationActive else { return .keepPlaybackOrder }
        guard isApplicationActive else { return .stayAtEnd }
        guard isPortraitPlayerOnScreen else { return .keepPlaybackOrder }
        if isUserSeeking { return .stayAtEnd }
        if let secondsSinceUserSeek, secondsSinceUserSeek >= 0, secondsSinceUserSeek < recentUserSeekInterval {
            return .stayAtEnd
        }
        return .advance
    }
}

@MainActor struct PortraitFeedStandbyEntry {
    let bvid: String
    let cid: Int
    let playURLData: PlayURLData
    let playVariants: [PlayVariant]
    let selectedVariant: PlayVariant
    let playerViewModel: PlayerStateViewModel
}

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
        isPortraitFeedPresentationActive && portraitFeed?.allowsVerticalPaging == true
            && playbackContentMode == .video && !isPlaybackInvalidatedForNavigation
            && !isPlaybackTerminatedForNavigation && stablePlayerViewModel?.isFullscreenScreenLocked != true
    }
    func clearPortraitFeedStandby() {
        portraitFeedStandbyTask?.cancel()
        portraitFeedStandbyTask = nil
        portraitFeed?.pagingPresenter?.portraitFeedUpdateStandbyPreview(for: nil, player: nil)
        if let entry = portraitFeedStandbyEntry {
            portraitFeedStandbyEntry = nil
            entry.playerViewModel.stop(reason: .replacedByAnotherPlayer)
        }
    }
    private func consumePortraitFeedStandby(for bvid: String, cid: Int) -> PortraitFeedStandbyEntry? {
        guard let entry = portraitFeedStandbyEntry, entry.bvid == bvid, entry.cid == cid,
            !entry.playerViewModel.isTerminated, !entry.playerViewModel.didFailStandbyPrewarm
        else {
            clearPortraitFeedStandby()
            return nil
        }
        portraitFeedStandbyTask?.cancel()
        portraitFeedStandbyTask = nil
        portraitFeedStandbyEntry = nil
        return entry
    }
    func preparePortraitFeedCommit(to video: VideoItem) {
        guard allowsPortraitFeedPaging, video.bvid != detail.bvid else { return }
        let api = self.api
        let preferredQuality = libraryStore.effectivePreferredVideoQuality
        let cdnPreference = libraryStore.effectivePlaybackCDNPreference
        let hasStandby =
            portraitFeedStandbyEntry?.bvid == video.bvid
            && portraitFeedStandbyEntry?.playerViewModel.didFailStandbyPrewarm == false
        Task(priority: .userInitiated) {
            await VideoPreloadCenter.shared.prioritizePlayback(for: video)
            guard !hasStandby else { return }
            await VideoPreloadCenter.shared.preloadPlayInfo(
                video, api: api, preferredQuality: preferredQuality, cdnPreference: cdnPreference,
                priority: .userInitiated, warmsMedia: true, mediaWarmupMode: .full, mediaWarmupDelay: 0,
                preloadSource: "portraitFeedCommit")
        }
    }
    func preparePortraitFeedStandby(for nextVideo: VideoItem) {
        let nextCID = Self.portraitPlaybackCID(for: nextVideo)
        guard PortraitFeedStandbyPolicy.shouldPrewarmStandby(
            allowsVerticalPaging: portraitFeed?.allowsVerticalPaging == true,
            isPresentationActive: isPortraitFeedPresentationActive,
            isAudioOnly: playbackContentMode == .audioOnly,
            isConservativeNetwork: PlaybackEnvironment.current.shouldPreferConservativePlayback,
            isLowPowerModeEnabled: ProcessInfo.processInfo.isLowPowerModeEnabled,
            currentBVID: detail.bvid, nextBVID: nextVideo.bvid, nextCID: nextCID),
            let nextCID
        else { return }
        if let existing = portraitFeedStandbyEntry, existing.bvid == nextVideo.bvid, existing.cid == nextCID,
            !existing.playerViewModel.didFailStandbyPrewarm, !existing.playerViewModel.isTerminated
        {
            portraitFeed?.pagingPresenter?.portraitFeedUpdateStandbyPreview(
                for: nextVideo, player: existing.playerViewModel.standbyPreviewAVPlayer)
            return
        }
        clearPortraitFeedStandby()
        let targetBVID = nextVideo.bvid
        let preferredQuality = adaptiveStartupPreferredQuality
        let cookieHeader = sessionStore.cookieHeader()
        let cdnPreference = libraryStore.effectivePlaybackCDNPreference
        portraitFeedStandbyTask = Task(priority: .utility) { [weak self] in
            guard let self else { return }
            guard let data = await VideoPreloadCenter.shared.cachedOrPendingPlayURL(
                for: targetBVID, cid: nextCID, page: nil, waitsForPending: true,
                preferredQuality: preferredQuality, maximumPendingWait: 2_500_000_000)
            else { return }
            guard !Task.isCancelled, self.allowsPortraitFeedPaging,
                self.portraitFeed?.neighbor(.next)?.bvid == targetBVID, self.detail.bvid != targetBVID
            else { return }
            let variants = self.playVariants(from: data)
            guard let variant = self.preferredDefaultVariant(in: variants, preferredQuality: preferredQuality),
                variant.isPlayable
            else { return }
            #if DEBUG
                let fixtureEngine: PlayerRenderingEngine? =
                    UITestVideoDetailNetworkFixture.isEnabled ? UITestPlayerRenderingEngine() : nil
            #else
                let fixtureEngine: PlayerRenderingEngine? = nil
            #endif
            let standbyPlayer = PlayerStateViewModel(
                videoURL: variant.videoURL, audioURL: variant.audioURL,
                videoStream: variant.videoStream, audioStream: variant.audioStream,
                alternateVideoRenditions: [], title: nextVideo.title,
                authorName: nextVideo.owner?.name, referer: "https://www.bilibili.com/video/\(targetBVID)",
                durationHint: nextVideo.duration.map(TimeInterval.init), resumeTime: 0,
                startupResumePolicy: .deferred, dynamicRange: variant.dynamicRange,
                cdnPreference: cdnPreference, metricsID: targetBVID,
                httpHeaders: BiliHLSManifestBuilder.httpHeaders(
                    referer: "https://www.bilibili.com/video/\(targetBVID)", cookieHeader: cookieHeader),
                artworkURL: nextVideo.portraitFeedCoverURL, playbackContentMode: .video, engine: fixtureEngine)
            standbyPlayer.prepareForStandbyPrewarm()
            self.portraitFeedStandbyEntry = PortraitFeedStandbyEntry(
                bvid: targetBVID, cid: nextCID, playURLData: data, playVariants: variants,
                selectedVariant: variant, playerViewModel: standbyPlayer)
            self.portraitFeed?.pagingPresenter?.portraitFeedUpdateStandbyPreview(
                for: nextVideo, player: standbyPlayer.standbyPreviewAVPlayer)
        }
    }
    /// Switches the page to `video` without leaving it. Only the current video plays, outputs audio and
    /// reports history; every pending request of the previous video is cancelled or ignored on arrival.
    /// `startsPlayback` is 播完自动切到下一条: the next video plays although the one before has stopped at its end.
    func switchToPortraitFeedVideo(_ video: VideoItem, startsPlayback: Bool = false) {
        guard allowsPortraitFeedPaging, !VideoListenQueueBuilder.representsSameVideo(video, detail) else { return }
        playbackCompletionTask?.cancel()
        playbackCompletionTask = nil
        playbackCompletionTaskToken = nil
        cancelSupplementalWork()
        cancelRelatedLoadingTask()
        isAwaitingInitialManualPlayback = !startsPlayback && !libraryStore.videoDetailAutoplayEnabled
        isAwaitingRelatedVideoReturnPlayback = false
        pendingAutomaticPlaybackIntent = startsPlayback ? true : nil
        if playbackOptions.recordsPlaybackHistory { libraryStore.recordSessionWatchedVideo(bvid: video.bvid) }
        let previousPlaybackRate = stablePlayerViewModel?.playbackRate ?? .x10
        let targetCID = Self.portraitPlaybackCID(for: video)
        let standbyHit = targetCID.flatMap { consumePortraitFeedStandby(for: video.bvid, cid: $0) }
        applySwitchedVideoContent(
            video, targetCID: targetCID, didResolveResume: !playbackOptions.resumesPlaybackHistory,
            reloadsInlineContent: false, setsLoadedState: true)
        portraitFeedNeedsInlineContentReload = true
        if portraitFeed?.activeStreamSource != .story {
            beginCloudHistoryResumeFetchIfNeeded()
        }
        let switchedBVID = video.bvid
        if let targetCID {
            if let standby = standbyHit {
                currentPlayURLData = standby.playURLData
                playVariants = standby.playVariants
                selectedPlayVariant = standby.selectedVariant
                playURLState = .loaded
                lastPlayURLSource = "portraitStandby"
                stablePlayerIdentity = playerIdentity(for: standby.selectedVariant)
                stablePlayerErrorCancellable = nil
                stablePlayerFirstFrameCancellable = nil
                configureStablePlayerStartupCallbacks(standby.playerViewModel)
                let shouldAutoplay = startsPlayback || libraryStore.videoDetailAutoplayEnabled
                standby.playerViewModel.setInitialManualPlaybackPrompt(
                    isAwaitingInitialManualPlayback && !shouldAutoplay)
                standby.playerViewModel.setRelatedVideoReturnPlaybackPrompt(false)
                stablePlayerViewModel = standby.playerViewModel
                syncPlayerIdentityRenderStore()
                observePlaybackErrors(standby.playerViewModel, variant: standby.selectedVariant)
                observeFirstFrameMetrics(
                    standby.playerViewModel, variant: standby.selectedVariant,
                    resumeCandidate: PlaybackResumeCandidate(
                        time: 0, sourceTitle: "视频流预解码", reason: "Standby 接管", cid: targetCID))
                applySponsorBlockSegmentsToPlayer()
                scheduleSponsorBlockSegmentsAfterFirstFrame()
                standby.playerViewModel.promoteFromStandbyPrewarm(
                    shouldAutoplay: shouldAutoplay, playbackRate: previousPlaybackRate)
                scheduleDanmakuLoadIfNeeded()
            } else {
                startPagePlayURLLoadTask { vm, token in
                    vm.pageLoadingToken == token && vm.detail.bvid == switchedBVID && vm.selectedCID == targetCID
                }
            }
            trackBackgroundTask(Task(priority: .utility) { [weak self] in
                guard let self, self.isCurrentVideoContext(bvid: switchedBVID) else { return }
                // Rapid multi-swipes cancel intermediate auxiliary requests before hitting network.
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled, self.isCurrentVideoContext(bvid: switchedBVID) else { return }
                if self.libraryStore.videoDetailAutoplayEnabled {
                    _ = await self.waitForPlaybackStartupRelease(acceptsFailure: true)
                }
                guard !Task.isCancelled, self.isCurrentVideoContext(bvid: switchedBVID) else { return }
                if Self.hasCompletePortraitFeedMetadata(video) {
                    await self.loadInteractionState(aid: video.aid, bvid: switchedBVID)
                    if self.detail.isCoAuthored {
                        await self.loadStaffFollowRelations(for: self.detail.effectiveStaffMembers, bvid: switchedBVID, aid: video.aid)
                    } else if Self.shouldProbeCoAuthoredDetail(for: video) {
                        if let resolved = try? await self.api.fetchVideoDetail(bvid: switchedBVID),
                            !Task.isCancelled, self.isCurrentVideoContext(bvid: switchedBVID),
                            resolved.isCoAuthored
                        {
                            self.detail = self.detail.mergingFilledValues(from: resolved)
                            await self.loadStaffFollowRelations(
                                for: self.detail.effectiveStaffMembers, bvid: switchedBVID, aid: self.detail.aid)
                        }
                    }
                } else {
                    await self.refreshDetailMetadata()
                }
            })
        } else {
            playURLState = .loading
            trackBackgroundTask(Task(priority: .userInitiated) { [weak self] in
                await self?.resolvePortraitFeedPlayback(for: switchedBVID)
            })
        }
        PlayerMetricsLog.record(
            .playbackRecovery, metricsID: video.bvid, title: video.title,
            message:
                "portraitFeed action=switch target=\(video.bvid) auto=\(startsPlayback ? 1 : 0) standby=\(standbyHit != nil ? 1 : 0)")
    }
    nonisolated static func portraitPlaybackCID(for video: VideoItem) -> Int? {
        if let cid = video.cid, cid > 0 { return cid }
        return video.pages?.first(where: { $0.cid > 0 })?.cid
    }
    /// Only probe `fetchVideoDetail` for co-author staff when the feed item explicitly left `staff == nil`
    /// (e.g. `rights.is_cooperation == 1` without embedded staff). Normal single-author items set `staff = []`.
    nonisolated static func shouldProbeCoAuthoredDetail(for video: VideoItem) -> Bool {
        !video.isCoAuthored && video.staff == nil && !video.bvid.isEmpty
    }
    /// Official Story feed items already include `aid`, `cid`, `owner`, `stat`, and `dimension`, so swiping
    /// can skip `fetchVideoDetail` (avoiding a second full-tree `detail` overwrite) and only load interaction state.
    nonisolated static func hasCompletePortraitFeedMetadata(_ video: VideoItem) -> Bool {
        guard portraitPlaybackCID(for: video) != nil,
            let aid = video.aid, aid > 0,
            let owner = video.owner, owner.mid > 0, owner.name.trimmedNil != nil,
            video.stat?.like != nil,
            video.dimension?.aspectRatio != nil
        else { return false }
        return true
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
    /// A page that came from the portrait player goes back to it. Any other detail page opens single-video portrait
    /// playback (vertical swipe paging is exclusive to the home 「竖屏刷视频」 mode).
    func enterPortraitFeedPresentation() {
        guard canEnterPortraitFeedPresentation else { return }
        if let portraitFeed {
            portraitFeed.resumePresentation(showing: detail)
            return
        }
        let session = PortraitFeedSession(
            startVideo: detail, candidates: [detail], source: nil, allowsVerticalPaging: false)
        portraitFeed = session
        session.activate(owner: self)
    }
    /// Toggles vertical-only filtering inside 「竖屏刷视频」 mode, persisting preference and updating the live queue.
    func setPortraitFeedVerticalOnly(_ enabled: Bool) {
        libraryStore.setPortraitFeedVerticalOnlyEnabled(enabled)
        clearPortraitFeedStandby()
        portraitFeed?.setVerticalOnlyFilter(enabled)
        transientFeedbackToast = VideoDetailTransientToast(
            message: enabled ? "已开启：仅刷竖屏视频" : "已切换：全部推荐视频")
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
    /// Follow button on the portrait player's uploader row: toggles between following and unfollowing.
    func followFromPortraitFeed(mid targetMID: Int? = nil) {
        let resolvedMID = targetMID ?? detail.owner?.mid ?? 0
        guard !isPlaybackInvalidatedForNavigation, resolvedMID > 0, !mutatingFollowMIDs.contains(resolvedMID) else {
            return
        }
        guard sessionStore.isLoggedIn else {
            transientFeedbackToast = VideoDetailTransientToast(message: "登录后才能关注")
            return
        }
        let bvid = detail.bvid
        let primaryOwnerMID = detail.owner?.mid
        let isPrimaryOwner = (resolvedMID == primaryOwnerMID)
        let wasFollowing = interactionState.isFollowing(mid: resolvedMID, primaryOwnerMID: primaryOwnerMID)
        Task { @MainActor [weak self] in
            guard let self, self.isCurrentVideoContext(bvid: bvid), self.sessionStore.isLoggedIn else { return }
            if isPrimaryOwner, self.isMutatingInteraction { return }
            if await self.toggleFollow(mid: resolvedMID) {
                if !wasFollowing { Haptics.success() } else { Haptics.light() }
            } else if self.detail.bvid == bvid, let message = self.interactionMessage, !message.isEmpty {
                self.transientFeedbackToast = VideoDetailTransientToast(message: message)
            }
        }
    }
    /// 播完自动切到下一条: on a natural end in the portrait player, page to the next video instead of running the
    /// playback order. Returns true when the portrait feed handled the end, so the order never runs as well.
    func handlePortraitFeedPlaybackEndIfNeeded() -> Bool {
        guard let portraitFeed, portraitFeed.allowsVerticalPaging else { return false }
        let player = stablePlayerViewModel
        let window = UIApplication.shared.playbackDetailForegroundKeyWindow
        let isPortraitPlayerOnScreen: Bool = {
            guard let window else { return false }
            if window.bounds.height > window.bounds.width { return true }
            let idiom = window.traitCollection.userInterfaceIdiom
            return idiom == .pad
                || AdaptiveLayoutPolicy.isDuoUnfoldedInnerDisplay(
                    containerSize: window.bounds.size, userInterfaceIdiom: idiom)
        }()
        let decision = PortraitFeedAutoAdvancePolicy.decision(
            isEnabled: libraryStore.portraitFeedAutoAdvanceEnabled,
            isPresentationActive: portraitFeed.isPresentationActive,
            isApplicationActive: UIApplication.shared.applicationState == .active,
            isPortraitPlayerOnScreen: isPortraitPlayerOnScreen,
            isUserSeeking: player?.isUserSeeking == true,
            secondsSinceUserSeek: player?.lastUserSeekAt.map { Date().timeIntervalSince($0) })
        switch decision {
        case .keepPlaybackOrder: return false
        case .stayAtEnd:
            PlayerMetricsLog.record(
                .playbackRecovery, metricsID: detail.bvid, title: detail.title,
                message: "portraitFeed action=autoAdvanceHeld")
            return true
        case .advance:
            PlayerMetricsLog.record(
                .playbackRecovery, metricsID: detail.bvid, title: detail.title,
                message: "portraitFeed action=autoAdvance")
            portraitFeed.advanceAfterPlaybackEnded(bvid: detail.bvid)
            return true
        }
    }
    /// Collapsing to the regular detail page: paging stops and the inline content skipped while swiping loads.
    func endPortraitFeedPresentation() {
        clearPortraitFeedStandby()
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
    /// A next page that arrives late only advances while the ended video is still shown, still at its end, the
    /// app is in front and the setting is still on. Replaying, leaving or swiping cancels it.
    func canFinishPortraitFeedAutoAdvance(from bvid: String) -> Bool {
        libraryStore.portraitFeedAutoAdvanceEnabled && isPortraitFeedPresentationActive
            && portraitFeed?.allowsVerticalPaging == true
            && isCurrentVideoContext(bvid: bvid) && !isPlaybackInvalidatedForNavigation
            && !isPlaybackTerminatedForNavigation && stablePlayerViewModel?.playbackPhase == .ended
            && UIApplication.shared.applicationState == .active
    }
}
