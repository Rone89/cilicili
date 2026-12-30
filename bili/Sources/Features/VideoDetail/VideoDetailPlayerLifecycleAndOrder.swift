import Foundation
import UIKit

@MainActor final class RelatedVideoSuspendedPlaybackRegistry {
    static let shared = RelatedVideoSuspendedPlaybackRegistry()
    private struct WeakEntry {
        let id: ObjectIdentifier
        weak var viewModel: VideoDetailViewModel?
    }
    private let maxSuspendedCount = 1
    private var entries: [WeakEntry] = []
    func registerSuspended(_ viewModel: VideoDetailViewModel) {
        let targetID = ObjectIdentifier(viewModel)
        entries.removeAll { $0.viewModel == nil || $0.id == targetID }
        entries.append(WeakEntry(id: targetID, viewModel: viewModel))
        while entries.count > maxSuspendedCount {
            entries.removeFirst().viewModel?.evictSuspendedPlayerForDeepNavigationStack()
        }
    }
    func unregister(_ viewModel: VideoDetailViewModel) {
        let targetID = ObjectIdentifier(viewModel)
        entries.removeAll { $0.viewModel == nil || $0.id == targetID }
    }
    func reset() { entries.removeAll() }
}

enum VideoPlaybackOrder: String, CaseIterable, Identifiable, Sendable {
    case pause, listOrder, singleCycle, listCycle, autoPlayRelated
    var id: String { rawValue }
    var title: String {
        switch self {
        case .pause: "播完暂停"
        case .listOrder: "顺序播放"
        case .singleCycle: "单个循环"
        case .listCycle: "列表循环"
        case .autoPlayRelated: "自动连播"
        }
    }
    var subtitle: String {
        switch self {
        case .pause: "当前视频播完后停在结尾"
        case .listOrder: "依次播放分 P、合集或番剧下一集，到末尾停止"
        case .singleCycle: "当前分 P 或视频播完后从头重复播放"
        case .listCycle: "播完当前列表后从第一集循环，单视频则循环当前"
        case .autoPlayRelated: "依次播完分 P 与合集后，自动连播相关推荐视频"
        }
    }
    var systemImage: String {
        switch self {
        case .pause: "pause.circle"
        case .listOrder: "list.number"
        case .singleCycle: "repeat.1"
        case .listCycle: "repeat"
        case .autoPlayRelated: "play.square.stack"
        }
    }
}

enum VideoPlaybackCompletionAction: Equatable {
    case pause, replayCurrent
    case selectPage(VideoPage)
    case selectUgcSeasonEpisode(VideoItem)
    case selectPgcEpisode(VideoItem)
    case selectRelatedVideo(VideoItem)
}

enum VideoPlaybackCompletionResolver {
    static func resolve(
        order: VideoPlaybackOrder, detail: VideoItem, selectedCID: Int?, pgcSeasonInfo: PgcSeasonInfo?,
        relatedVideos: [VideoItem], visitedRelatedKeys: Set<String> = []
    ) -> VideoPlaybackCompletionAction {
        switch order {
        case .pause: return .pause
        case .singleCycle: return .replayCurrent
        case .listOrder, .listCycle, .autoPlayRelated: break
        }
        if detail.isPGCEpisode {
            return resolvePgcEpisode(
                order: order, detail: detail, selectedCID: selectedCID, pgcSeasonInfo: pgcSeasonInfo)
        }
        return resolveUgcVideo(
            order: order, detail: detail, selectedCID: selectedCID, relatedVideos: relatedVideos,
            visitedRelatedKeys: visitedRelatedKeys)
    }
    private static func resolvePgcEpisode(
        order: VideoPlaybackOrder, detail: VideoItem, selectedCID: Int?, pgcSeasonInfo: PgcSeasonInfo?
    ) -> VideoPlaybackCompletionAction {
        let fallback: VideoPlaybackCompletionAction = order == .listCycle ? .replayCurrent : .pause
        guard let season = pgcSeasonInfo else { return fallback }
        let playable = season.allPlayableEpisodes
        guard !playable.isEmpty else { return fallback }
        let effectiveCID = selectedCID ?? detail.cid
        let currentEpisodeID = detail.pgcEpisodeID
        guard
            let currentIndex = playable.firstIndex(where: { episode in
                if let currentEpisodeID, episode.epID == currentEpisodeID || episode.idValue == currentEpisodeID {
                    return true
                }
                if let effectiveCID, episode.cid == effectiveCID { return true }
                if let bvid = episode.bvid?.trimmingCharacters(in: .whitespacesAndNewlines), !bvid.isEmpty,
                    bvid.caseInsensitiveCompare(detail.bvid) == .orderedSame
                {
                    return true
                }
                return false
            })
        else { return fallback }
        let nextIndex = currentIndex + 1
        if playable.indices.contains(nextIndex), let nextVideo = playable[nextIndex].videoItem(in: season) {
            return .selectPgcEpisode(nextVideo)
        }
        guard order == .listCycle else { return .pause }
        if playable.count == 1 { return .replayCurrent }
        if let firstVideo = playable.first?.videoItem(in: season) {
            return VideoListenQueueBuilder.representsSameVideo(firstVideo, detail)
                ? .replayCurrent : .selectPgcEpisode(firstVideo)
        }
        return .replayCurrent
    }
    private static func resolveUgcVideo(
        order: VideoPlaybackOrder, detail: VideoItem, selectedCID: Int?, relatedVideos: [VideoItem],
        visitedRelatedKeys: Set<String>
    ) -> VideoPlaybackCompletionAction {
        let pages = detail.pages ?? []
        let effectiveCID = selectedCID ?? detail.cid ?? pages.first?.cid
        if pages.count > 1, let effectiveCID, let currentPageIndex = pages.firstIndex(where: { $0.cid == effectiveCID })
        {
            let nextPageIndex = currentPageIndex + 1
            if pages.indices.contains(nextPageIndex) { return .selectPage(pages[nextPageIndex]) }
        }
        if let season = detail.ugcSeason {
            let seasonVideos = (season.sections ?? []).flatMap { $0.episodes ?? [] }.compactMap {
                $0.videoItem(in: season)
            }
            if !seasonVideos.isEmpty,
                let currentEpisodeIndex = seasonVideos.firstIndex(where: {
                    VideoListenQueueBuilder.representsSameVideo($0, detail)
                })
            {
                let nextEpisodeIndex = currentEpisodeIndex + 1
                if seasonVideos.indices.contains(nextEpisodeIndex) {
                    return .selectUgcSeasonEpisode(seasonVideos[nextEpisodeIndex])
                }
                if order == .listCycle {
                    if seasonVideos.count == 1 {
                        if pages.count > 1, let firstPage = pages.first, firstPage.cid != effectiveCID {
                            return .selectPage(firstPage)
                        }
                        return .replayCurrent
                    }
                    return .selectUgcSeasonEpisode(seasonVideos[0])
                }
                return order == .autoPlayRelated
                    ? nextRelatedAction(
                        detail: detail, relatedVideos: relatedVideos, visitedRelatedKeys: visitedRelatedKeys) : .pause
            }
        }
        switch order {
        case .listCycle:
            if pages.count > 1, let firstPage = pages.first, firstPage.cid != effectiveCID {
                return .selectPage(firstPage)
            }
            return .replayCurrent
        case .autoPlayRelated:
            return nextRelatedAction(
                detail: detail, relatedVideos: relatedVideos, visitedRelatedKeys: visitedRelatedKeys)
        case .listOrder, .pause, .singleCycle: return .pause
        }
    }
    private static func nextRelatedAction(
        detail: VideoItem, relatedVideos: [VideoItem], visitedRelatedKeys: Set<String>
    ) -> VideoPlaybackCompletionAction {
        relatedVideos.first { video in
            let key = VideoListenQueueBuilder.contentKey(for: video)
            return !key.isEmpty && !VideoListenQueueBuilder.representsSameVideo(video, detail)
                && !visitedRelatedKeys.contains(key)
        }.map(VideoPlaybackCompletionAction.selectRelatedVideo) ?? .pause
    }
}

extension VideoDetailViewModel {
    func updateStablePlayerViewModelIfNeeded(
        resumeTimeOverride: TimeInterval? = nil, shouldResumePlayback: Bool? = nil,
        playbackRateOverride: BiliPlaybackRate? = nil, preservesPreviousPlayerUntilFirstFrame: Bool = false,
        usesSeamlessPlaybackHandoff: Bool = false
    ) {
        guard !isPlaybackInvalidatedForNavigation else { return }
        guard let variant = selectedPlayVariant, variant.isPlayable else {
            finishPlaybackStartupWaiters(with: nil)
            stopAndClearStablePlayer()
            return
        }
        normalizeVideoListenMode(for: variant)
        let identity = playerIdentity(for: variant)
        if stablePlayerIdentity == identity {
            if let resumeTimeOverride {
                updateResumeDiagnostics(
                    source: resumeSourceTitle(for: "stableIdentityResume"), targetTime: resumeTimeOverride,
                    cid: selectedCID, status: "同一播放器，准备应用", reason: "播放器身份未变化")
                applyResumeTimeToCurrentPlayerIfPossible(
                    resumeTimeOverride, reason: "stableIdentityResume", shouldResumePlayback: shouldResumePlayback,
                    playbackRateOverride: playbackRateOverride)
            }
            return
        }
        let previousPlayer = stablePlayerViewModel
        let playbackHandoffSource = usesSeamlessPlaybackHandoff ? previousPlayer : nil
        let resumeCandidate = playbackResumeCandidate(
            resumeTimeOverride: resumeTimeOverride, localResumeTime: currentPlaybackResumeTime())
        let resumeTime = resumeCandidate.time
        let shouldAutoplay = shouldResumePlayback ?? currentPlaybackIntent()
        let playbackRate = playbackRateOverride ?? previousPlayer?.playbackRate ?? .x10
        if preservesPreviousPlayerUntilFirstFrame {
            beginPlaybackTransition(from: previousPlayer, keepsPlaybackActive: playbackHandoffSource != nil)
        } else {
            previousPlayer?.stop(reason: .replacedByAnotherPlayer)
            clearPlaybackTransitionPlayer()
        }
        let previousPlayerIdentity = stablePlayerIdentity
        stablePlayerIdentity = identity
        stablePlayerErrorCancellable = nil
        stablePlayerFirstFrameCancellable = nil
        let signpostState = PlayerMetricsLog.beginSignpostedInterval(
            "PlayerCreate", message: "bvid=\(detail.bvid) cid=\(selectedCID ?? 0) q=\(variant.quality)")
        var signpostMessage = "bvid=\(detail.bvid) creating"
        defer { PlayerMetricsLog.endSignpostedInterval("PlayerCreate", signpostState, message: signpostMessage) }
        recordHLSVideoVariantPlan(startupVariant: variant, alternateVideoRenditions: [])
        let isSameVideoRebuild =
            previousPlayer != nil && selectedCID.map { previousPlayerIdentity?.hasPrefix("\($0)-") == true } == true
        let adoptedStandbyPlayer: PlayerStateViewModel? = {
            if isSameVideoRebuild { return nil }
            guard playbackContentMode == .video, resumeTime <= 0.25, playbackHandoffSource == nil,
                !preservesPreviousPlayerUntilFirstFrame, let cid = selectedCID
            else {
                VideoPlaybackStandbyPool.shared.clearIfHolding(
                    bvid: detail.bvid, cid: selectedCID, reason: "incompatibleAdoption")
                return nil
            }
            return VideoPlaybackStandbyPool.shared.consume(
                bvid: detail.bvid, cid: cid, variant: variant,
                cdnPreference: libraryStore.effectivePlaybackCDNPreference)
        }()
        let playerViewModel = adoptedStandbyPlayer ?? makeStablePlayerViewModel(
            variant: variant, alternateVideoRenditions: [], resumeTime: resumeTime)
        guard !isPlaybackInvalidatedForNavigation else {
            playerViewModel.stop(reason: .navigation)
            return
        }
        installStablePlayerViewModel(
            playerViewModel, variant: variant, resumeCandidate: resumeCandidate, resumeTime: resumeTime,
            playbackRate: playbackRate, shouldAutoplay: shouldAutoplay, playbackHandoffSource: playbackHandoffSource,
            adoptedFromStandby: adoptedStandbyPlayer != nil)
        signpostMessage = "bvid=\(detail.bvid) ready autoplay=\(shouldAutoplay) standby=\(adoptedStandbyPlayer != nil)"
    }
    func installStablePlayerViewModel(
        _ playerViewModel: PlayerStateViewModel, variant: PlayVariant, resumeCandidate: PlaybackResumeCandidate,
        resumeTime: TimeInterval, playbackRate: BiliPlaybackRate, shouldAutoplay: Bool,
        playbackHandoffSource: PlayerStateViewModel?, adoptedFromStandby: Bool = false
    ) {
        guard !isPlaybackInvalidatedForNavigation else {
            playerViewModel.stop(reason: .navigation)
            return
        }
        configureStablePlayerStartupCallbacks(playerViewModel)
        playerViewModel.setPlaybackRate(playbackRate)
        playerViewModel.setPlaybackIntent(shouldAutoplay)
        playerViewModel.setInitialManualPlaybackPrompt(isAwaitingInitialManualPlayback && !shouldAutoplay)
        playerViewModel.setRelatedVideoReturnPlaybackPrompt(isAwaitingRelatedVideoReturnPlayback && !shouldAutoplay)
        stablePlayerViewModel = playerViewModel
        pendingAutomaticPlaybackIntent = nil
        pendingVideoListenPlaybackIntent = nil
        persistVideoListenPlaybackSession(wantsPlayback: shouldAutoplay)
        syncPlayerIdentityRenderStore()
        updateResumeDiagnostics(
            source: resumeCandidate.sourceTitle, targetTime: resumeTime > 0.25 ? resumeTime : nil,
            cid: resumeCandidate.cid, status: resumeTime > 0.25 ? "创建播放器，等待首轮 seek" : "从头播放",
            reason: resumeCandidate.reason)
        let cdnPreference = libraryStore.effectivePlaybackCDNPreference
        StabilityDiagnosticsCoordinator.shared.updateActiveRoute(
            "视频 \(detail.bvid.isEmpty ? "id\(detail.aid ?? 0)" : detail.bvid) q\(variant.quality)")
        PlayerMetricsLog.record(
            .playerCreated, metricsID: detail.bvid, title: detail.title,
            message: "\(variant.title) · CDN \(cdnPreference.title)\(adoptedFromStandby ? " · standby=hit" : "")")
        if let host = variant.videoURL?.host ?? variant.audioURL?.host {
            PlayerMetricsLog.record(
                .network, metricsID: detail.bvid, title: detail.title,
                message: "host=\(host) cdn=\(cdnPreference.rawValue) quality=\(variant.quality)")
        }
        observePlaybackErrors(playerViewModel, variant: variant)
        observeFirstFrameMetrics(playerViewModel, variant: variant, resumeCandidate: resumeCandidate)
        applySponsorBlockSegmentsToPlayer()
        scheduleSponsorBlockSegmentsAfterFirstFrame()
        if adoptedFromStandby {
            playerViewModel.promoteFromStandbyPrewarm(shouldAutoplay: shouldAutoplay, playbackRate: playbackRate)
        } else if shouldAutoplay {
            if let playbackHandoffSource {
                playerViewModel.startSeamlessPlaybackHandoff(from: playbackHandoffSource)
            } else {
                playerViewModel.play()
            }
        }
    }
    private func makeStablePlayerViewModel(
        variant: PlayVariant, alternateVideoRenditions: [PlayerVideoRenditionSource], resumeTime: TimeInterval
    ) -> PlayerStateViewModel {
        let isAudioOnly = playbackContentMode == .audioOnly
        let listenAudioVariant = isAudioOnly ? resolvedVideoListenAudioVariant : nil
        let playbackTitle: String = {
            guard isAudioOnly, (detail.pages?.count ?? 0) > 1,
                let part = selectedPage?.part?.trimmingCharacters(in: .whitespacesAndNewlines), !part.isEmpty
            else { return detail.title }
            return part
        }()
        #if DEBUG
            let fixtureEngine: PlayerRenderingEngine? =
                UITestVideoDetailNetworkFixture.isEnabled ? UITestPlayerRenderingEngine() : nil
        #else
            let fixtureEngine: PlayerRenderingEngine? = nil
        #endif
        return PlayerStateViewModel(
            videoURL: isAudioOnly ? nil : variant.videoURL, audioURL: listenAudioVariant?.url ?? variant.audioURL,
            videoStream: isAudioOnly ? nil : variant.videoStream,
            audioStream: listenAudioVariant?.stream ?? variant.audioStream,
            alternateVideoRenditions: isAudioOnly ? [] : alternateVideoRenditions, title: playbackTitle,
            authorName: detail.owner?.name, referer: "https://www.bilibili.com/video/\(detail.bvid)",
            durationHint: resumeDurationHint(for: selectedCID), resumeTime: resumeTime,
            startupResumePolicy: resumeTime > 0.25 ? .immediate : .deferred,
            dynamicRange: isAudioOnly ? .sdr : variant.dynamicRange,
            cdnPreference: libraryStore.effectivePlaybackCDNPreference, metricsID: detail.bvid,
            httpHeaders: BiliHLSManifestBuilder.httpHeaders(
                referer: "https://www.bilibili.com/video/\(detail.bvid)", cookieHeader: sessionStore.cookieHeader()),
            artworkURL: playbackTransitionCoverURL(), playbackContentMode: playbackContentMode, engine: fixtureEngine)
    }
    func configureStablePlayerStartupCallbacks(_ playerViewModel: PlayerStateViewModel) {
        playerViewModel.setBackgroundPlaybackEnabled(libraryStore.backgroundPlaybackEnabled)
        playerViewModel.setResumesPlaybackOnAppReturnEnabled(libraryStore.resumesPlaybackOnAppReturnEnabled)
        playerViewModel.setAutomaticPictureInPictureFromInlineAllowed(libraryStore.pictureInPictureEnabled)
        playerViewModel.setPictureInPictureEnabled(
            libraryStore.allowsPictureInPictureController && !playerViewModel.isAudioOnlyPlayback)
        playerViewModel.onExplicitPlaybackStartRequested = { [weak self, weak playerViewModel] in
            guard let self, let playerViewModel, self.stablePlayerViewModel === playerViewModel else { return }
            self.isAwaitingInitialManualPlayback = false
            self.isAwaitingRelatedVideoReturnPlayback = false
        }
        playerViewModel.resolveAirPlayDirectStream = { [weak self] preferredQuality in
            guard let self,
                  let cid = self.selectedCID ?? self.detail.cid,
                  cid > 0
            else {
                throw BiliAPIError.emptyPlayURL
            }
            return try await self.api.fetchCastPlayURL(
                bvid: self.detail.bvid,
                aid: self.detail.aid,
                cid: cid,
                pgcEpisodeID: self.detail.pgcEpisodeID,
                title: self.detail.title,
                preferredQuality: preferredQuality ?? self.selectedPlayVariant?.quality,
                cdnPreference: self.libraryStore.effectivePlaybackCDNPreference
            )
        }
        playerViewModel.restoreUserInterfaceForPictureInPictureStop = { [weak self, weak playerViewModel] in
            guard let self, let playerViewModel, self.stablePlayerViewModel === playerViewModel else { return false }
            guard !self.canActivatePlaybackAfterNavigation else { return true }
            return await PictureInPictureRestoreCoordinator.shared.restorePlaybackUI(for: self.detail)
        }
        playerViewModel.onPlaybackFailureWithReason = { [weak self, weak playerViewModel] message, reason in
            guard let self, let playerViewModel, self.stablePlayerViewModel === playerViewModel,
                let variant = self.selectedPlayVariant
            else { return }
            self.finishPlaybackStartupWaiters(with: .failed)
            if self.restoreCompatibleVideoListenAudioAfterFailure(message) { return }
            if self.restoreVideoAfterVideoListenFailure(message) { return }
            self.handlePlaybackError(
                message ?? PlayerEngineError.unsupportedMedia.localizedDescription, reason: reason, for: variant)
        }
        playerViewModel.onBufferingPressure = { [weak self, weak playerViewModel] count in
            guard let self, let playerViewModel, self.stablePlayerViewModel === playerViewModel else { return }
            self.handleBufferingPressure(count)
        }
        playerViewModel.onFirstFramePresented = { [weak self, weak playerViewModel] in
            guard let self, let playerViewModel, self.stablePlayerViewModel === playerViewModel else { return }
            self.isSwitchingVideoListenMode = false
            self.finishPlaybackStartupWaiters(with: .firstFrame)
            if let msg = self.playbackFallbackMessage,
                msg.hasPrefix("当前线路播放失败") || msg.hasPrefix("杜比视界当前不可播放") || msg.hasPrefix("HDR 当前不可播放")
            {
                self.playbackFallbackMessage = nil
            }
            self.releasePlaybackTransitionPlayer(after: Self.playbackTransitionReleaseDelayNanoseconds)
            self.updateVideoListenRemoteNavigationAvailability(for: playerViewModel)
            self.scheduleVideoListenContinuationPreload()
        }
        playerViewModel.onPlaybackEnded = { [weak self, weak playerViewModel] in
            guard let self, let playerViewModel, self.stablePlayerViewModel === playerViewModel else { return }
            self.handlePlaybackEnded()
        }
        playerViewModel.onNextTrackRequested = { [weak self, weak playerViewModel] in
            guard let self, let playerViewModel, self.stablePlayerViewModel === playerViewModel else { return }
            self.advanceVideoListenPlayback(direction: .next, reason: .systemControl)
        }
        playerViewModel.onPreviousTrackRequested = { [weak self, weak playerViewModel] in
            guard let self, let playerViewModel, self.stablePlayerViewModel === playerViewModel else { return }
            if playerViewModel.currentTime > 5 {
                playerViewModel.seek(to: 0)
                playerViewModel.play()
                return
            }
            self.advanceVideoListenPlayback(direction: .previous, reason: .systemControl)
        }
        updateVideoListenRemoteNavigationAvailability(for: playerViewModel)
    }
    func adoptRetainedMiniPlayerSession(_ session: SystemMiniPlayerCoordinator.RetainedSession) {
        let playerViewModel = session.playerViewModel
        detail = session.video
        selectedCID = session.selectedCID
        playVariants = session.playVariants
        selectedPlayVariant = session.selectedPlayVariant
        currentPlayURLData = session.currentPlayURLData
        if let data = session.currentPlayURLData { applyVideoListenAudioVariants(from: data) }
        isDanmakuEnabled = session.isDanmakuEnabled
        hasResolvedDetailMetadata = session.hasResolvedDetailMetadata
        stablePlayerIdentity = session.stablePlayerIdentity
        isAwaitingInitialManualPlayback = false
        isAwaitingRelatedVideoReturnPlayback = false
        state = .loaded
        playURLState = .loaded
        configureStablePlayerStartupCallbacks(playerViewModel)
        playerViewModel.setAutomaticPictureInPictureFromInlineAllowed(libraryStore.pictureInPictureEnabled)
        playerViewModel.setPictureInPictureEnabled(libraryStore.allowsPictureInPictureController)
        playerViewModel.beginSurfaceMigrationHold()
        stablePlayerViewModel = playerViewModel
        syncCommentsRenderStore()
        syncPlayerIdentityRenderStore()
        if let variant = session.selectedPlayVariant { observePlaybackErrors(playerViewModel, variant: variant) }
        applySponsorBlockSegmentsToPlayer()
        scheduleSponsorBlockSegmentsAfterFirstFrame()
        if !session.isRestoringUserInterface {
            Task { @MainActor [weak playerViewModel] in
                await Task.yield()
                playerViewModel?.stopPictureInPictureIfNeeded()
            }
        }
    }
    func beginPlaybackTransition(from player: PlayerStateViewModel?, keepsPlaybackActive: Bool = false) {
        guard !isPlaybackInvalidatedForNavigation else {
            clearPlaybackTransitionPlayer()
            return
        }
        guard let player, player.hasPresentedPlayback, !player.isTerminated else {
            if playbackTransitionPlayerViewModel == nil { clearPlaybackTransitionPlayer() }
            return
        }
        if let transitionPlayer = playbackTransitionPlayerViewModel, transitionPlayer !== player {
            clearPlaybackTransitionPlayer()
        } else {
            cancelPlaybackTransitionReleaseTask()
        }
        let snapshot = player.makePlaybackTransitionSnapshot()
        let fallbackCoverURL = isPortraitFeedPresentationActive ? nil : playbackTransitionCoverURL()
        if !keepsPlaybackActive { player.prepareForVisualPlaybackTransition() }
        playbackTransitionPlayerViewModel = player
        playbackTransitionSnapshot = snapshot
        playbackTransitionFallbackCoverURL = fallbackCoverURL
        playbackTransitionOpacity = (snapshot != nil || fallbackCoverURL != nil) ? 1 : 0
        releasePlaybackTransitionPlayer(after: Self.playbackTransitionMaximumRetainNanoseconds)
    }
    func clearPlaybackTransitionPlayer() {
        cancelPlaybackTransitionReleaseTask()
        let transitionPlayer = playbackTransitionPlayerViewModel
        playbackTransitionPlayerViewModel = nil
        playbackTransitionSnapshot = nil
        playbackTransitionFallbackCoverURL = nil
        playbackTransitionOpacity = 0
        VideoDetailRotationWindowMask.remove()
        if let transitionPlayer, stablePlayerViewModel !== transitionPlayer {
            transitionPlayer.stop(reason: .replacedByAnotherPlayer)
        }
    }
    func playbackTransitionCoverURL() -> URL? {
        guard let cover = detail.pic?.normalizedBiliURL() else { return nil }
        let width = PlaybackEnvironment.current.shouldPreferConservativePlayback ? 480 : 720
        let height = Int((Double(width) * 9.0 / 16.0).rounded())
        return URL(string: cover.biliCoverThumbnailURL(width: width, height: height)) ?? URL(string: cover)
    }
    func releasePlaybackTransitionPlayer(after delay: UInt64, fadeDuration: UInt64? = nil) {
        guard !isPlaybackInvalidatedForNavigation, let transitionPlayer = playbackTransitionPlayerViewModel else {
            return
        }
        cancelPlaybackTransitionReleaseTask(advancesGeneration: false)
        playbackTransitionReleaseGeneration += 1
        let releaseGeneration = playbackTransitionReleaseGeneration
        let resolvedFade = fadeDuration ?? Self.playbackTransitionFadeDurationNanoseconds
        playbackTransitionReleaseTask = Task { @MainActor [weak self, weak transitionPlayer] in
            try? await Task.sleep(nanoseconds: delay)
            guard let self, !Task.isCancelled, !self.isPlaybackInvalidatedForNavigation, let transitionPlayer,
                self.playbackTransitionReleaseGeneration == releaseGeneration,
                self.playbackTransitionPlayerViewModel === transitionPlayer
            else { return }
            self.playbackTransitionOpacity = 0
            VideoDetailRotationWindowMask.release(after: 0, fadeDuration: resolvedFade)
            try? await Task.sleep(nanoseconds: resolvedFade)
            guard !Task.isCancelled, !self.isPlaybackInvalidatedForNavigation,
                self.playbackTransitionReleaseGeneration == releaseGeneration,
                self.playbackTransitionPlayerViewModel === transitionPlayer
            else { return }
            self.playbackTransitionReleaseTask = nil
            self.playbackTransitionPlayerViewModel = nil
            self.playbackTransitionSnapshot = nil
            self.playbackTransitionFallbackCoverURL = nil
            self.playbackTransitionOpacity = 0
            VideoDetailRotationWindowMask.remove()
            if self.stablePlayerViewModel !== transitionPlayer {
                transitionPlayer.stop(reason: .replacedByAnotherPlayer)
            }
        }
    }
    func cancelPlaybackTransitionReleaseTask(advancesGeneration: Bool = true) {
        playbackTransitionReleaseTask?.cancel()
        playbackTransitionReleaseTask = nil
        if advancesGeneration { playbackTransitionReleaseGeneration += 1 }
    }
    func cancelSupplementalWork() {
        cancelBackgroundTasks()
        pageLoadingTask?.cancel()
        pageLoadingTask = nil
        pageLoadingToken = nil
        detailLoadingTask?.cancel()
        detailLoadingTask = nil
        detailLoadingToken = nil
        cancelStartupPlayURLTask()
        cancelHLSRenditionPrebuildTask()
        cancelPlayVariantSwitchTask()
        cancelRelatedPreloadTask()
        cancelRelatedArtworkPrefetchTask()
        cancelRelatedRefreshTask()
        cancelUploaderInteractionTask()
        uploaderInteractionLoadIdentity = nil
        cancelTagsLoadTask()
        tagsLoadIdentity = nil
        finishPlaybackStartupWaiters(with: nil)
    }
    nonisolated static func cancelMediaWarmupsPreservingCache() {
        Task(priority: .utility) { await VideoPreloadCenter.shared.cancelMediaWarmups(clearCache: false) }
    }
    @discardableResult func discardTerminatedStablePlayerIfNeeded() -> Bool {
        guard stablePlayerViewModel?.isTerminated == true else { return false }
        finishPlaybackStartupWaiters(with: nil)
        stopAndClearStablePlayer(stopsActivePlayer: false)
        return true
    }
    func cancelRelatedLoad() {
        cancelRelatedLoadingTask()
        cancelRelatedRefreshTask()
        cancelRelatedArtworkPrefetchTask()
        if related.isEmpty, relatedState.isLoading { relatedState = .idle }
    }
    var canActivatePlaybackAfterNavigation: Bool {
        !isPlaybackTerminatedForNavigation && !isPlaybackInvalidatedForNavigation
    }
    func markRelatedVideoNavigation() { isAwaitingRelatedVideoReturnPlayback = true }
    func markExitingVideoDetailRoute() { isExitingVideoDetailRoute = true }
    func clearExitingVideoDetailRoute() {
        isExitingVideoDetailRoute = false
        hasCompletedNavigationExitTransition = false
    }
    func resumePlaybackAfterCoveredNavigationIfNeeded() async {
        guard isPlaybackInvalidatedForNavigation || isPlaybackTerminatedForNavigation else { return }
        RelatedVideoSuspendedPlaybackRegistry.shared.unregister(self)
        isPlaybackStopPending = false
        hasCompletedNavigationExitTransition = false
        isPlaybackInvalidatedForNavigation = false
        isPlaybackTerminatedForNavigation = false
        isAwaitingRelatedVideoReturnPlayback = false
        if let player = stablePlayerViewModel {
            player.setRelatedVideoReturnPlaybackPrompt(false)
            _ = player.restoreAudioAfterCancelledNavigation()
            shouldResumePlaybackAfterCancelledNavigation = false
            pendingNavigationResumeTime = nil
            hasPendingNavigationInterruption = false
            return
        }
        await load()
    }
    @discardableResult func handoffToSystemMiniPlayerIfEligible(
        preferredFrameInWindow: CGRect? = nil, preferredWindow: UIWindow? = nil
    ) -> Bool {
        guard !isPlaybackInvalidatedForNavigation, !didTransferToSystemMiniPlayer else { return false }
        if !isExitingVideoDetailRoute, isRouteRemovedFromNavigationStack?() == true { isExitingVideoDetailRoute = true }
        guard isExitingVideoDetailRoute, !isAwaitingRelatedVideoReturnPlayback,
            libraryStore.autoPictureInPictureOnExitEnabled, playbackOptions != .performanceTest,
            playbackContentMode == .video, let playerViewModel = stablePlayerViewModel,
            SystemMiniPlayerCoordinator.shared.canStartMiniPlayer(for: playerViewModel)
        else { return false }
        let providedGeometry =
            (preferredFrameInWindow == nil || preferredWindow == nil) ? playerWindowFrameProvider?() : nil
        let outgoingSnapshot = playerViewModel.makePlaybackTransitionSnapshot()
        let session = SystemMiniPlayerCoordinator.RetainedSession(
            video: detail, selectedCID: selectedCID, playVariants: playVariants,
            selectedPlayVariant: selectedPlayVariant, currentPlayURLData: currentPlayURLData,
            isDanmakuEnabled: isDanmakuEnabled, hasResolvedDetailMetadata: hasResolvedDetailMetadata,
            stablePlayerIdentity: stablePlayerIdentity, playerViewModel: playerViewModel,
            recordsPlaybackHistory: playbackOptions.recordsPlaybackHistory, api: api, libraryStore: libraryStore)
        guard
            SystemMiniPlayerCoordinator.shared.beginMiniPlayer(
                with: session, preferredFrameInWindow: preferredFrameInWindow ?? providedGeometry?.frame,
                preferredWindow: preferredWindow ?? providedGeometry?.window)
        else { return false }
        didTransferToSystemMiniPlayer = true
        isPlaybackInvalidatedForNavigation = true
        isPlaybackTerminatedForNavigation = true
        isPlaybackStopPending = false
        clearPlaybackTransitionPlayer()
        if let outgoingSnapshot {
            playbackTransitionSnapshot = outgoingSnapshot
            playbackTransitionFallbackCoverURL = playbackTransitionCoverURL()
            playbackTransitionOpacity = 1
        }
        stopAndClearStablePlayer(stopsActivePlayer: false, clearsTransition: false)
        cancelPlaybackWorkForNavigation()
        resetPlaybackRecoveryStateForNavigation()
        return true
    }
    func stopPlaybackForNavigation() {
        guard !isPlaybackInvalidatedForNavigation else { return }
        if handoffToSystemMiniPlayerIfEligible() { return }
        let resumeTime = currentPlaybackResumeTime()
        let suspendedState = stablePlayerViewModel?.pendingNavigationResumeState()
        let bestResumeTime = max(resumeTime, suspendedState?.resumeTime ?? 0)
        pendingNavigationResumeTime = bestResumeTime > 0.25 ? bestResumeTime : nil
        shouldResumePlaybackAfterCancelledNavigation = suspendedState?.shouldResumePlayback ?? currentPlaybackIntent()
        videoListenPlaybackSessionStore.removeState(for: detail)
        pendingVideoListenPlaybackSessionState = nil
        hasPendingNavigationInterruption = true
        if playbackOptions.recordsPlaybackHistory {
            Self.flushPlaybackHistoryProgress(
                video: detail, cid: selectedCID ?? detail.cid, resumeTime: resumeTime, libraryStore: libraryStore,
                api: api)
        }
        isPlaybackTerminatedForNavigation = true
        isPlaybackInvalidatedForNavigation = true
        let exitingBVID = detail.bvid
        if !exitingBVID.isEmpty {
            StabilityDiagnosticsCoordinator.shared.recordBreadcrumb(category: "player", message: "离开视频 \(exitingBVID)")
            Task { await VideoPreloadCenter.shared.releasePlaybackPriority(for: exitingBVID) }
        }
        if isAwaitingRelatedVideoReturnPlayback {
            stablePlayerViewModel?.stopPictureInPictureIfNeeded()
            stablePlayerViewModel?.pauseForNavigation()
            RelatedVideoSuspendedPlaybackRegistry.shared.registerSuspended(self)
            return
        }
        RelatedVideoSuspendedPlaybackRegistry.shared.unregister(self)
        stablePlayerViewModel?.pauseForNavigation()
        isPlaybackStopPending = true
        if hasCompletedNavigationExitTransition { finishPlaybackStopAfterNavigationTransition() }
    }
    static func flushPlaybackHistoryProgress(
        video: VideoItem, cid: Int?, resumeTime: TimeInterval, libraryStore: LibraryStore, api: BiliAPIClient
    ) {
        guard !libraryStore.incognitoModeEnabled, resumeTime.isFinite,
            resumeTime >= TimeInterval(libraryStore.playbackHistorySyncThresholdSeconds)
        else { return }
        let duration = video.duration.map(TimeInterval.init)
        libraryStore.recordPlaybackProgress(video: video, cid: cid, progress: resumeTime, duration: duration)
        Task {
            try? await api.reportVideoHistory(
                aid: video.aid, cid: cid, progress: resumeTime, duration: duration, bvid: video.bvid,
                pgcSeasonID: video.pgcSeasonID, pgcEpisodeID: video.pgcEpisodeID)
        }
    }
    func finishPlaybackStopAfterNavigationTransition() {
        RelatedVideoSuspendedPlaybackRegistry.shared.unregister(self)
        guard isPlaybackStopPending else {
            guard !isAwaitingRelatedVideoReturnPlayback, !didTransferToSystemMiniPlayer else { return }
            hasCompletedNavigationExitTransition = true
            if isExitingVideoDetailRoute {
                if !isPlaybackInvalidatedForNavigation {
                    stopPlaybackForNavigation()
                } else if stablePlayerViewModel != nil {
                    stopAndClearStablePlayer()
                }
            }
            return
        }
        isPlaybackStopPending = false
        hasCompletedNavigationExitTransition = false
        cancelPlaybackWorkForNavigation()
        currentPlayURLData = nil
        clearVideoListenAudioVariants()
        selectedPlayVariant = nil
        if state.isLoading { state = .idle }
        finishPlaybackStartupWaiters(with: nil)
        playURLState = .idle
        stopAndClearStablePlayer()
        resetPlaybackRecoveryStateForNavigation()
    }
    func evictSuspendedPlayerForDeepNavigationStack() {
        guard isAwaitingRelatedVideoReturnPlayback, !didTransferToSystemMiniPlayer else { return }
        if pendingNavigationResumeTime == nil {
            let resumeTime = currentPlaybackResumeTime()
            if resumeTime > 0.25 { pendingNavigationResumeTime = resumeTime }
        }
        stopAndClearStablePlayer()
        resetDanmakuLoad(clearItems: true, clearMask: false)
        clearCommentThreadLoads()
        clearCommentThreadCaches()
        cancelRelatedPreloadTask()
        cancelRelatedArtworkPrefetchTask()
        cancelSponsorBlockTask()
        sponsorBlockLocalSubtitleCues = []
        sponsorBlockSubtitleCueCID = nil
    }
    func stopPlaybackForDeallocation() {
        RelatedVideoSuspendedPlaybackRegistry.shared.unregister(self)
        guard !didTransferToSystemMiniPlayer else { return }
        isAwaitingRelatedVideoReturnPlayback = false
        if !isPlaybackInvalidatedForNavigation { stopPlaybackForNavigation() }
        isPlaybackStopPending = true
        finishPlaybackStopAfterNavigationTransition()
    }
    func stopAndClearStablePlayer(stopsActivePlayer: Bool = true, clearsTransition: Bool = true) {
        if stopsActivePlayer { stablePlayerViewModel?.stop() }
        stablePlayerViewModel = nil
        if clearsTransition { clearPlaybackTransitionPlayer() }
        stablePlayerIdentity = nil
        stablePlayerErrorCancellable = nil
        stablePlayerFirstFrameCancellable = nil
        syncPlayerIdentityRenderStore()
    }
    private func cancelPlaybackWorkForNavigation() {
        cancelVideoListenQueueTasks(resetSession: false)
        cancelSupplementalWork()
        Self.cancelMediaWarmupsPreservingCache()
        cancelRelatedLoad()
        cancelCommentsLoadingTask()
        clearCommentThreadLoads()
        resetDanmakuLoad(clearItems: true, clearMask: true)
        detailLoadingTask?.cancel()
        detailLoadingTask = nil
        detailLoadingToken = nil
        cancelSponsorBlockTask()
        sponsorBlockSegments = []
        sponsorBlockRemoteSegments = []
        sponsorBlockViewPoints = []
        sponsorBlockLocalSubtitleCues = []
        sponsorBlockSubtitleCueCID = nil
        sponsorBlockIdentity = nil
        renderStoreSyncTask?.cancel()
        renderStoreSyncTask = nil
        pendingRenderStoreSyncs = []
        renderStoreSyncGeneration += 1
    }
    private func resetPlaybackRecoveryStateForNavigation() {
        pendingVideoListenPlaybackIntent = nil
        cancelVideoListenSleepTimer()
        playbackFallbackMessage = nil
        clearManualPlayVariantSelection()
        failedPlayVariantIDs.removeAll()
        playbackRecoveryAttemptCount = 0
        playbackRecoveryCoordinator.reset()
        lastBufferingCDNRefreshCount = 0
        cancelPlaybackRecoveryReloadTask()
        cancelBufferingCDNRefreshTask()
        lastUserSeekAt = nil
        resumeDiagnostics = .none
    }
    func handlePlaybackEnded() {
        guard !isPlaybackInvalidatedForNavigation, !isPlaybackTerminatedForNavigation else { return }
        if playbackContentMode == .audioOnly {
            handleVideoListenPlaybackEnded()
        } else {
            handleStandardVideoPlaybackEnded()
        }
    }
    func handleStandardVideoPlaybackEnded() {
        guard playbackContentMode == .video, !isPlaybackInvalidatedForNavigation, !isPlaybackTerminatedForNavigation
        else { return }
        recordAutoPlayVisitedKey(for: detail)
        if videoListenSleepTimerOption == .endOfCurrent {
            cancelVideoListenSleepTimer()
            stablePlayerViewModel?.pause()
            PlayerMetricsLog.record(
                .playbackRecovery, metricsID: detail.bvid, title: detail.title,
                message: "sleepTimer action=pauseAtEndOfCurrent mode=video")
            return
        }
        // 播完自动切到下一条 replaces the playback order in the portrait player; never both.
        if handlePortraitFeedPlaybackEndIfNeeded() { return }
        let order = libraryStore.videoPlaybackOrder
        switch order {
        case .pause: return
        case .singleCycle:
            replayCurrentVideoFromBeginning()
            return
        case .listOrder, .listCycle, .autoPlayRelated: break
        }
        let (sourceBVID, sourceCID) = (detail.bvid, selectedCID)
        let cachedSeason =
            (detail.isPGCEpisode && videoListenPgcSeasonID == detail.pgcSeasonID) ? videoListenPgcSeasonInfo : nil
        let needsPgcSeasonLoad = detail.isPGCEpisode && cachedSeason == nil
        let currentAction = VideoPlaybackCompletionResolver.resolve(
            order: order, detail: detail, selectedCID: selectedCID, pgcSeasonInfo: cachedSeason, relatedVideos: related,
            visitedRelatedKeys: autoPlayRelatedVisitedKeys)
        let needsRelatedLoad =
            order == .autoPlayRelated && !detail.isPGCEpisode && currentAction == .pause && related.isEmpty
            && relatedState == .idle
        if !needsPgcSeasonLoad && !needsRelatedLoad {
            performStandardPlaybackCompletionAction(currentAction)
            return
        }
        playbackCompletionTask?.cancel()
        let token = UUID()
        playbackCompletionTaskToken = token
        playbackCompletionTask = Task(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            defer {
                if self.playbackCompletionTaskToken == token {
                    self.playbackCompletionTask = nil
                    self.playbackCompletionTaskToken = nil
                }
            }
            let pgcSeason = needsPgcSeasonLoad ? await self.resolvedPgcSeasonInfoIfNeeded() : cachedSeason
            if needsRelatedLoad { await self.loadRelated(forceRefresh: false) }
            guard !Task.isCancelled, self.playbackCompletionTaskToken == token, self.playbackContentMode == .video,
                !self.isPlaybackInvalidatedForNavigation, !self.isPlaybackTerminatedForNavigation,
                self.isCurrentPlaybackContext(bvid: sourceBVID, cid: sourceCID)
            else { return }
            self.performStandardPlaybackCompletionAction(
                VideoPlaybackCompletionResolver.resolve(
                    order: self.libraryStore.videoPlaybackOrder, detail: self.detail, selectedCID: self.selectedCID,
                    pgcSeasonInfo: pgcSeason, relatedVideos: self.related,
                    visitedRelatedKeys: self.autoPlayRelatedVisitedKeys))
        }
    }
    private func recordAutoPlayVisitedKey(for video: VideoItem) {
        let key = VideoListenQueueBuilder.contentKey(for: video)
        if !key.isEmpty { autoPlayRelatedVisitedKeys.insert(key) }
    }
    private func replayCurrentVideoFromBeginning() {
        isAwaitingInitialManualPlayback = false
        isAwaitingRelatedVideoReturnPlayback = false
        stablePlayerViewModel?.seek(to: 0)
        stablePlayerViewModel?.play()
        PlayerMetricsLog.record(
            .playbackRecovery, metricsID: detail.bvid, title: detail.title,
            message: "playbackOrder action=replayCurrent order=\(libraryStore.videoPlaybackOrder.rawValue)")
    }
    private func performStandardPlaybackCompletionAction(_ action: VideoPlaybackCompletionAction) {
        let orderRaw = libraryStore.videoPlaybackOrder.rawValue
        switch action {
        case .pause: return
        case .replayCurrent: replayCurrentVideoFromBeginning()
        case .selectPage(let page):
            prepareAutomaticCompletionAdvance(
                logAction: "selectPage target=p\(page.page ?? 0) order=\(orderRaw)", visitedVideo: nil)
            selectPage(page, cancelsCompletionTask: false)
        case .selectUgcSeasonEpisode(let video):
            prepareAutomaticCompletionAdvance(
                logAction: "selectUgcSeason target=\(video.bvid) order=\(orderRaw)", visitedVideo: video)
            selectUgcSeasonEpisode(video, startsFromBeginning: true)
        case .selectPgcEpisode(let video):
            prepareAutomaticCompletionAdvance(
                logAction: "selectPgcEpisode target=ep\(video.pgcEpisodeID ?? 0) order=\(orderRaw)", visitedVideo: video
            )
            selectPgcEpisode(video, startsFromBeginning: true)
        case .selectRelatedVideo(let video): selectRelatedVideoInPlace(video)
        }
    }
    private func prepareAutomaticCompletionAdvance(logAction: String, visitedVideo: VideoItem?) {
        isAwaitingInitialManualPlayback = false
        isAwaitingRelatedVideoReturnPlayback = false
        pendingAutomaticPlaybackIntent = true
        if let visitedVideo { recordAutoPlayVisitedKey(for: visitedVideo) }
        PlayerMetricsLog.record(
            .playbackRecovery, metricsID: detail.bvid, title: detail.title, message: "playbackOrder action=\(logAction)"
        )
    }
    func selectRelatedVideoInPlace(_ video: VideoItem) {
        guard playbackContentMode == .video, !isPlaybackInvalidatedForNavigation, !isPlaybackTerminatedForNavigation,
            !VideoListenQueueBuilder.representsSameVideo(video, detail)
        else { return }
        let (sourceBVID, sourceCID, identity) = (detail.bvid, selectedCID, videoLoadIdentity(for: video))
        recordAutoPlayVisitedKey(for: video)
        playbackCompletionTask?.cancel()
        let token = UUID()
        playbackCompletionTaskToken = token
        playbackCompletionTask = Task(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            defer {
                if self.playbackCompletionTaskToken == token {
                    self.playbackCompletionTask = nil
                    self.playbackCompletionTaskToken = nil
                }
            }
            do {
                let fullDetail = try await self.fetchFullDetail(identity: identity, priority: .userInitiated)
                guard !Task.isCancelled, self.playbackCompletionTaskToken == token, self.playbackContentMode == .video,
                    !self.isPlaybackInvalidatedForNavigation, !self.isPlaybackTerminatedForNavigation,
                    self.isCurrentPlaybackContext(bvid: sourceBVID, cid: sourceCID)
                else { return }
                self.applyRelatedVideoInPlaceSwitch(fullDetail)
            } catch {
                guard !Task.isCancelled else { return }
                PlayerMetricsLog.record(
                    .network, metricsID: self.detail.bvid, title: self.detail.title,
                    message:
                        "playbackOrder relatedSwitchFailure target=\(video.bvid) error=\(error.localizedDescription)")
            }
        }
    }
    private func applyRelatedVideoInPlaceSwitch(_ video: VideoItem) {
        guard playbackContentMode == .video, !isPlaybackInvalidatedForNavigation, !isPlaybackTerminatedForNavigation
        else { return }
        saveCurrentPlaybackProgressBeforeContentSwitch()
        isPlaybackInvalidatedForNavigation = false
        cancelBackgroundTasks()
        recordAutoPlayVisitedKey(for: video)
        if playbackOptions.recordsPlaybackHistory { libraryStore.recordSessionWatchedVideo(bvid: video.bvid) }
        let previousTagsIdentity = currentTagsLoadIdentity
        detail = video
        selectedCID = video.pages?.first?.cid ?? video.cid
        let tagsIdentityChanged = previousTagsIdentity != currentTagsLoadIdentity
        if tagsIdentityChanged {
            cancelTagsLoadTask()
            tagsLoadIdentity = nil
            videoTags = []
        }
        hasResolvedDetailMetadata = true
        manuallySelectedPageCID = nil
        didResolveCloudHistoryResume = true
        pendingPlaybackHistoryResumeTime = nil
        pendingPlaybackHistoryResumeCID = nil
        resumeDiagnostics = .none
        isAwaitingInitialManualPlayback = false
        isAwaitingRelatedVideoReturnPlayback = false
        pendingAutomaticPlaybackIntent = true
        resetPlaybackStateForSelectedPage()
        resetInlineStateForContentSwitch()
        state = .loaded
        syncCommentsRenderStore()
        syncRelatedRenderStore()
        scheduleRelatedLoadIfNeeded()
        scheduleUploaderAndInteractionLoadIfNeeded()
        if tagsIdentityChanged || tagsLoadIdentity == nil {
            scheduleTagsLoadIfNeeded()
        }
        beginInitialCommentsLoadIfNeeded(waitForPlaybackStart: false)
        PlayerMetricsLog.record(
            .playbackRecovery, metricsID: video.bvid, title: video.title,
            message: "playbackOrder action=selectRelated target=\(video.bvid)")
        pageLoadingTask?.cancel()
        let token = UUID()
        pageLoadingToken = token
        let (targetBVID, targetCID) = (video.bvid, selectedCID)
        pageLoadingTask = Task(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            defer { self.clearPageLoadingTaskIfCurrent(token) }
            guard !Task.isCancelled, !self.isPlaybackInvalidatedForNavigation, self.pageLoadingToken == token,
                self.detail.bvid == targetBVID, self.selectedCID == targetCID
            else { return }
            await self.loadPlayURL()
        }
    }
    func resolvedPgcSeasonInfoIfNeeded() async -> PgcSeasonInfo? {
        let (seasonID, episodeID) = (detail.pgcSeasonID, detail.pgcEpisodeID)
        if let cached = videoListenPgcSeasonInfo, videoListenPgcSeasonID == seasonID { return cached }
        guard seasonID != nil || episodeID != nil else { return nil }
        do {
            let season = try await api.fetchPgcSeasonInfo(seasonID: seasonID, epID: episodeID)
            guard !Task.isCancelled, detail.pgcSeasonID == seasonID else { return nil }
            videoListenPgcSeasonInfo = season
            videoListenPgcSeasonID = seasonID
            if playbackContentMode == .audioOnly { updateVideoListenRemoteNavigationAvailability() }
            return season
        } catch {
            PlayerMetricsLog.record(
                .network, metricsID: detail.bvid, title: detail.title,
                message: "pgcSeasonLoad failure=\(error.localizedDescription)")
            return nil
        }
    }
    func scheduleSponsorBlockSegmentsAfterFirstFrame() {
        guard !isPlaybackInvalidatedForNavigation else { return }
        let config = libraryStore.sponsorBlockConfig
        guard config.isEnabled, let cid = selectedCID else {
            resetSponsorBlockSegments()
            return
        }
        let bvid = detail.bvid
        let identity =
            "\(bvid)-\(cid)-\(config.dataSourceMode.rawValue)-\(config.resolvedServerURL.absoluteString)-\(config.sortedEnabledCategoryRawValues.joined(separator: ","))"
        if sponsorBlockIdentity == identity {
            recomputeAndApplySponsorBlockSegments(preservesSkippedIDs: true)
            return
        }
        cancelSponsorBlockTask(advancesGeneration: false)
        sponsorBlockGeneration += 1
        let generation = sponsorBlockGeneration
        sponsorBlockTask = Task(priority: .utility) { [weak self] in
            guard let self else { return }
            defer { if self.sponsorBlockGeneration == generation { self.sponsorBlockTask = nil } }
            let isStillCurrent = {
                !Task.isCancelled && !self.isPlaybackInvalidatedForNavigation
                    && self.sponsorBlockGeneration == generation && self.selectedCID == cid
                    && "\(self.detail.bvid)-\(cid)" == "\(bvid)-\(cid)"
            }
            guard isStillCurrent(), await self.waitForFirstFrameOrFailure(), isStillCurrent() else { return }
            if config.dataSourceMode != .remoteOnly {
                self.recomputeAndApplySponsorBlockSegments(preservesSkippedIDs: true)
            }
            if config.dataSourceMode == .localOnly {
                self.sponsorBlockIdentity = identity
                self.sponsorBlockRemoteSegments = []
                self.recomputeAndApplySponsorBlockSegments(preservesSkippedIDs: true)
            } else {
                let remoteDelay: UInt64 =
                    PlaybackEnvironment.current.shouldPreferConservativePlayback ? 300_000_000 : 150_000_000
                try? await Task.sleep(nanoseconds: remoteDelay)
                guard isStillCurrent() else { return }
                do {
                    let remote = try await self.sponsorBlockService.fetchSkipSegments(
                        bvid: bvid, cid: cid, categories: config.sortedEnabledCategoryRawValues,
                        serverURL: config.resolvedServerURL)
                    guard isStillCurrent() else { return }
                    self.sponsorBlockIdentity = identity
                    self.sponsorBlockRemoteSegments = remote
                    self.recomputeAndApplySponsorBlockSegments(preservesSkippedIDs: true)
                } catch {
                    guard isStillCurrent() else { return }
                    self.sponsorBlockIdentity = nil
                    self.sponsorBlockRemoteSegments = []
                    self.recomputeAndApplySponsorBlockSegments(preservesSkippedIDs: true)
                }
            }
            if config.dataSourceMode != .remoteOnly && config.localSubtitlesEnabled
                && self.sponsorBlockRemoteSegments.isEmpty
            {
                self.scheduleLocalSponsorSubtitleFetchIfNeeded(cid: cid)
            }
        }
    }
    func resetSponsorBlockSegments() {
        cancelSponsorBlockTask()
        sponsorBlockSegments = []
        sponsorBlockRemoteSegments = []
        sponsorBlockViewPoints = []
        sponsorBlockLocalSubtitleCues = []
        sponsorBlockSubtitleCueCID = nil
        sponsorBlockIdentity = nil
        stablePlayerViewModel?.setSponsorBlockSegments([], isEnabled: false)
    }
    func applySponsorBlockSegmentsToPlayer(preservesSkippedIDs: Bool = false) {
        guard !isPlaybackInvalidatedForNavigation else { return }
        stablePlayerViewModel?.setSponsorBlockSegments(
            sponsorBlockSegments, isEnabled: libraryStore.sponsorBlockEnabled,
            preservesSkippedIDs: preservesSkippedIDs
        ) { [sponsorBlockService] event in
            guard event.segment.source == .remote else { return }
            await sponsorBlockService.reportViewed(
                uuid: event.segment.uuid, serverBaseURL: event.segment.remoteServerBaseURL)
        }
    }
    func cancelSponsorBlockTask(advancesGeneration: Bool = true) {
        sponsorBlockTask?.cancel()
        sponsorBlockTask = nil
        sponsorBlockSubtitleFetchTask?.cancel()
        sponsorBlockSubtitleFetchTask = nil
        if advancesGeneration { sponsorBlockGeneration += 1 }
    }
    func updateSponsorBlockViewPoints(_ viewPoints: [VideoViewPoint], forCID cid: Int) {
        guard selectedCID == cid else { return }
        sponsorBlockViewPoints = viewPoints
        refreshLocalSponsorBlockSegmentsIfNeeded()
    }
    func refreshLocalSponsorBlockSegmentsIfNeeded() {
        guard !isPlaybackInvalidatedForNavigation else { return }
        let config = libraryStore.sponsorBlockConfig
        guard config.isEnabled, config.dataSourceMode != .remoteOnly else { return }
        recomputeAndApplySponsorBlockSegments(preservesSkippedIDs: true)
    }
    func recomputeAndApplySponsorBlockSegments(preservesSkippedIDs: Bool) {
        let config = libraryStore.sponsorBlockConfig
        guard config.isEnabled else {
            if !sponsorBlockSegments.isEmpty {
                sponsorBlockSegments = []
                applySponsorBlockSegmentsToPlayer(preservesSkippedIDs: false)
            }
            return
        }
        let remote = (config.dataSourceMode == .localOnly) ? [] : sponsorBlockRemoteSegments
        let local: [SponsorBlockSegment]
        if config.dataSourceMode == .remoteOnly {
            local = []
        } else {
            let subtitleCues = subtitleRenderStore.primaryLoadedCuesForSponsorBlock
                ?? (sponsorBlockSubtitleCueCID == selectedCID ? sponsorBlockLocalSubtitleCues : [])
            let durationSec = Double(resolvedCommentTimestampDurationSeconds ?? detail.duration ?? 0)
            let input = LocalSponsorDetectionInput(
                viewPoints: sponsorBlockViewPoints, comments: comments, subtitleCues: subtitleCues,
                danmakuItems: danmakuItems, videoDurationSeconds: durationSec,
                enableChapters: config.localChaptersEnabled, enableComments: config.localCommentsEnabled,
                enableSubtitles: config.localSubtitlesEnabled, enableDanmaku: config.localDanmakuEnabled)
            local = LocalSponsorBlockDetector.detect(input: input)
        }
        let merged = LocalSponsorBlockDetector.mergeSegments(
            remote: remote, local: local, enabledCategories: config.enabledCategories)
        guard merged != sponsorBlockSegments || !preservesSkippedIDs else { return }
        sponsorBlockSegments = merged
        applySponsorBlockSegmentsToPlayer(preservesSkippedIDs: preservesSkippedIDs)
    }
    func scheduleLocalSponsorSubtitleFetchIfNeeded(cid: Int) {
        guard !isPlaybackInvalidatedForNavigation, selectedCID == cid else { return }
        let config = libraryStore.sponsorBlockConfig
        guard config.isEnabled, config.dataSourceMode != .remoteOnly, config.localSubtitlesEnabled else { return }
        guard sponsorBlockSubtitleCueCID != cid, subtitleRenderStore.primaryLoadedCuesForSponsorBlock == nil else { return }
        guard let track = subtitleRenderStore.tracks.first(where: { !$0.lan.hasPrefix("ai-") && ($0.subtitleURLV2 != nil || $0.subtitleURL != nil) })
            ?? subtitleRenderStore.tracks.first(where: { $0.subtitleURLV2 != nil || $0.subtitleURL != nil })
        else { return }
        let urlCandidates = [track.subtitleURLV2, track.subtitleURL].compactMap { $0 }.filter { !$0.isEmpty }
        guard !urlCandidates.isEmpty else { return }
        sponsorBlockSubtitleFetchTask?.cancel()
        sponsorBlockSubtitleFetchTask = Task(priority: .utility) { [weak self] in
            guard let self else { return }
            for rawURL in urlCandidates {
                guard !Task.isCancelled, !self.isPlaybackInvalidatedForNavigation, self.selectedCID == cid else { return }
                if let cues = try? await self.api.fetchVideoSubtitleCues(subtitleURL: rawURL), !cues.isEmpty {
                    guard !Task.isCancelled, !self.isPlaybackInvalidatedForNavigation, self.selectedCID == cid
                    else { return }
                    self.sponsorBlockSubtitleCueCID = cid
                    self.sponsorBlockLocalSubtitleCues = cues
                    self.refreshLocalSponsorBlockSegmentsIfNeeded()
                    return
                }
            }
        }
    }
}
