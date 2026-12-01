import Foundation

extension VideoDetailViewModel {
    func handlePlaybackEnded() {
        guard !isPlaybackInvalidatedForNavigation,
              !isPlaybackTerminatedForNavigation
        else { return }

        if playbackContentMode == .audioOnly {
            handleVideoListenPlaybackEnded()
        } else {
            handleStandardVideoPlaybackEnded()
        }
    }

    func handleStandardVideoPlaybackEnded() {
        guard playbackContentMode == .video,
              !isPlaybackInvalidatedForNavigation,
              !isPlaybackTerminatedForNavigation
        else { return }

        recordAutoPlayVisitedKey(for: detail)

        if videoListenSleepTimerOption == .endOfCurrent {
            cancelVideoListenSleepTimer()
            stablePlayerViewModel?.pause()
            PlayerMetricsLog.record(
                .playbackRecovery,
                metricsID: detail.bvid,
                title: detail.title,
                message: "sleepTimer action=pauseAtEndOfCurrent mode=video"
            )
            return
        }

        let order = libraryStore.videoPlaybackOrder
        switch order {
        case .pause:
            return
        case .singleCycle:
            replayCurrentVideoFromBeginning()
            return
        case .listOrder, .listCycle, .autoPlayRelated:
            break
        }

        let sourceBVID = detail.bvid
        let sourceCID = selectedCID
        let needsPgcSeasonLoad = detail.isPGCEpisode
            && (videoListenPgcSeasonInfo == nil || videoListenPgcSeasonID != detail.pgcSeasonID)
        let currentAction = VideoPlaybackCompletionResolver.resolve(
            order: order,
            detail: detail,
            selectedCID: selectedCID,
            pgcSeasonInfo: cachedPgcSeasonInfoForCurrentVideo,
            relatedVideos: related,
            visitedRelatedKeys: autoPlayRelatedVisitedKeys
        )
        let needsRelatedLoad = order == .autoPlayRelated
            && !detail.isPGCEpisode
            && currentAction == .pause
            && related.isEmpty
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

            let pgcSeason: PgcSeasonInfo?
            if needsPgcSeasonLoad {
                pgcSeason = await self.resolvedPgcSeasonInfoIfNeeded()
            } else {
                pgcSeason = self.cachedPgcSeasonInfoForCurrentVideo
            }

            if needsRelatedLoad {
                await self.loadRelated(forceRefresh: false)
            }

            guard !Task.isCancelled,
                  self.playbackCompletionTaskToken == token,
                  self.playbackContentMode == .video,
                  !self.isPlaybackInvalidatedForNavigation,
                  !self.isPlaybackTerminatedForNavigation,
                  self.isCurrentPlaybackContext(bvid: sourceBVID, cid: sourceCID)
            else { return }

            let resolvedAction = VideoPlaybackCompletionResolver.resolve(
                order: self.libraryStore.videoPlaybackOrder,
                detail: self.detail,
                selectedCID: self.selectedCID,
                pgcSeasonInfo: pgcSeason,
                relatedVideos: self.related,
                visitedRelatedKeys: self.autoPlayRelatedVisitedKeys
            )
            self.performStandardPlaybackCompletionAction(resolvedAction)
        }
    }

    private var cachedPgcSeasonInfoForCurrentVideo: PgcSeasonInfo? {
        guard detail.isPGCEpisode,
              let cached = videoListenPgcSeasonInfo,
              videoListenPgcSeasonID == detail.pgcSeasonID
        else { return nil }
        return cached
    }

    private func recordAutoPlayVisitedKey(for video: VideoItem) {
        let key = VideoListenQueueBuilder.contentKey(for: video)
        guard !key.isEmpty else { return }
        autoPlayRelatedVisitedKeys.insert(key)
    }

    private func replayCurrentVideoFromBeginning() {
        isAwaitingInitialManualPlayback = false
        isAwaitingRelatedVideoReturnPlayback = false
        stablePlayerViewModel?.seek(to: 0)
        stablePlayerViewModel?.play()
        PlayerMetricsLog.record(
            .playbackRecovery,
            metricsID: detail.bvid,
            title: detail.title,
            message: "playbackOrder action=replayCurrent order=\(libraryStore.videoPlaybackOrder.rawValue)"
        )
    }

    private func performStandardPlaybackCompletionAction(
        _ action: VideoPlaybackCompletionAction
    ) {
        switch action {
        case .pause:
            return
        case .replayCurrent:
            replayCurrentVideoFromBeginning()
        case let .selectPage(page):
            isAwaitingInitialManualPlayback = false
            isAwaitingRelatedVideoReturnPlayback = false
            pendingAutomaticPlaybackIntent = true
            PlayerMetricsLog.record(
                .playbackRecovery,
                metricsID: detail.bvid,
                title: detail.title,
                message: "playbackOrder action=selectPage target=p\(page.page ?? 0) order=\(libraryStore.videoPlaybackOrder.rawValue)"
            )
            selectPage(page, cancelsCompletionTask: false)
        case let .selectUgcSeasonEpisode(video):
            isAwaitingInitialManualPlayback = false
            isAwaitingRelatedVideoReturnPlayback = false
            pendingAutomaticPlaybackIntent = true
            recordAutoPlayVisitedKey(for: video)
            PlayerMetricsLog.record(
                .playbackRecovery,
                metricsID: detail.bvid,
                title: detail.title,
                message: "playbackOrder action=selectUgcSeason target=\(video.bvid) order=\(libraryStore.videoPlaybackOrder.rawValue)"
            )
            selectUgcSeasonEpisode(video, startsFromBeginning: true)
        case let .selectPgcEpisode(video):
            isAwaitingInitialManualPlayback = false
            isAwaitingRelatedVideoReturnPlayback = false
            pendingAutomaticPlaybackIntent = true
            recordAutoPlayVisitedKey(for: video)
            PlayerMetricsLog.record(
                .playbackRecovery,
                metricsID: detail.bvid,
                title: detail.title,
                message: "playbackOrder action=selectPgcEpisode target=ep\(video.pgcEpisodeID ?? 0) order=\(libraryStore.videoPlaybackOrder.rawValue)"
            )
            selectPgcEpisode(video, startsFromBeginning: true)
        case let .selectRelatedVideo(video):
            selectRelatedVideoInPlace(video)
        }
    }

    func selectRelatedVideoInPlace(_ video: VideoItem) {
        guard playbackContentMode == .video,
              !isPlaybackInvalidatedForNavigation,
              !isPlaybackTerminatedForNavigation,
              !VideoListenQueueBuilder.representsSameVideo(video, detail)
        else { return }

        let sourceBVID = detail.bvid
        let sourceCID = selectedCID
        let identity = standardVideoLoadIdentity(for: video)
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
                let fullDetail = try await self.fetchFullDetail(
                    identity: identity,
                    priority: .userInitiated
                )
                guard !Task.isCancelled,
                      self.playbackCompletionTaskToken == token,
                      self.playbackContentMode == .video,
                      !self.isPlaybackInvalidatedForNavigation,
                      !self.isPlaybackTerminatedForNavigation,
                      self.isCurrentPlaybackContext(bvid: sourceBVID, cid: sourceCID)
                else { return }
                self.applyRelatedVideoInPlaceSwitch(fullDetail)
            } catch {
                guard !Task.isCancelled else { return }
                PlayerMetricsLog.record(
                    .network,
                    metricsID: self.detail.bvid,
                    title: self.detail.title,
                    message: "playbackOrder relatedSwitchFailure target=\(video.bvid) error=\(error.localizedDescription)"
                )
            }
        }
    }

    private func applyRelatedVideoInPlaceSwitch(_ video: VideoItem) {
        guard playbackContentMode == .video,
              !isPlaybackInvalidatedForNavigation,
              !isPlaybackTerminatedForNavigation
        else { return }

        saveCurrentPlaybackProgressBeforeContentSwitch()
        isPlaybackInvalidatedForNavigation = false
        cancelBackgroundTasks()
        recordAutoPlayVisitedKey(for: video)
        if playbackOptions.recordsPlaybackHistory {
            libraryStore.recordSessionWatchedVideo(bvid: video.bvid)
        }

        detail = video
        selectedCID = video.pages?.first?.cid ?? video.cid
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
        beginInitialCommentsLoadIfNeeded(waitForPlaybackStart: false)

        PlayerMetricsLog.record(
            .playbackRecovery,
            metricsID: video.bvid,
            title: video.title,
            message: "playbackOrder action=selectRelated target=\(video.bvid)"
        )

        pageLoadingTask?.cancel()
        let token = UUID()
        pageLoadingToken = token
        let targetBVID = video.bvid
        let targetCID = selectedCID
        pageLoadingTask = Task(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            defer {
                self.clearPageLoadingTaskIfCurrent(token)
            }
            guard !Task.isCancelled,
                  !self.isPlaybackInvalidatedForNavigation,
                  self.pageLoadingToken == token,
                  self.detail.bvid == targetBVID,
                  self.selectedCID == targetCID
            else { return }
            await self.loadPlayURL()
        }
    }

    private func standardVideoLoadIdentity(for video: VideoItem) -> VideoDetailLoadIdentity {
        if video.bvid.hasPrefix("av"), let aid = video.aid, aid > 0 {
            return .aid(aid)
        }
        let bvid = video.bvid.trimmingCharacters(in: .whitespacesAndNewlines)
        if !bvid.isEmpty {
            return .bvid(bvid)
        }
        if let aid = video.aid, aid > 0 {
            return .aid(aid)
        }
        return .bvid(video.bvid)
    }

    func resolvedPgcSeasonInfoIfNeeded() async -> PgcSeasonInfo? {
        let seasonID = detail.pgcSeasonID
        let episodeID = detail.pgcEpisodeID
        if let cached = videoListenPgcSeasonInfo,
           videoListenPgcSeasonID == seasonID {
            return cached
        }
        guard seasonID != nil || episodeID != nil else { return nil }
        do {
            let season = try await api.fetchPgcSeasonInfo(seasonID: seasonID, epID: episodeID)
            guard !Task.isCancelled,
                  detail.pgcSeasonID == seasonID
            else { return nil }
            videoListenPgcSeasonInfo = season
            videoListenPgcSeasonID = seasonID
            if playbackContentMode == .audioOnly {
                updateVideoListenRemoteNavigationAvailability()
            }
            return season
        } catch {
            PlayerMetricsLog.record(
                .network,
                metricsID: detail.bvid,
                title: detail.title,
                message: "pgcSeasonLoad failure=\(error.localizedDescription)"
            )
            return nil
        }
    }
}
