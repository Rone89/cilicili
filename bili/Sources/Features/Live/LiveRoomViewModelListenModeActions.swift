import Foundation

@MainActor
extension LiveRoomViewModel {
    func cancelLiveListenModeResetOnNavigation() {
        liveListenModeSwitchTask?.cancel()
        liveListenModeSwitchTask = nil
        isLiveListenModeEnabled = false
        isSwitchingLiveListenMode = false
        cachedVideoStreamCandidates = []
        needsAdoptedSessionRefresh = false
    }

    func toggleLiveListenMode() {
        setLiveListenModeEnabled(!isLiveListenModeEnabled)
    }

    func setLiveListenModeEnabled(_ isEnabled: Bool) {
        guard isLiveListenModeEnabled != isEnabled else { return }

        liveListenModeSwitchTask?.cancel()
        liveListenModeSwitchTask = nil
        isLiveListenModeEnabled = isEnabled

        if isEnabled {
            onRequestExitFullscreenForListenMode?()
        } else if playerViewModel != nil {
            playerViewModel?.setBackgroundPlaybackEnabled(libraryStore.backgroundPlaybackEnabled)
        }

        let switchGeneration = advanceLoadGenerationForListenMode()
        isSwitchingLiveListenMode = true

        liveListenModeSwitchTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.isCurrentLoad(switchGeneration) {
                    self.isSwitchingLiveListenMode = false
                    self.liveListenModeSwitchTask = nil
                }
            }

            if isEnabled {
                await switchToLiveListenAudioStream(generation: switchGeneration)
            } else {
                await switchToLiveVideoStream(generation: switchGeneration)
            }
        }
    }

    func refreshMetadataAndStreamsForAdoptedSession() {
        let roomID = roomID
        guard roomID > 0 else { return }
        let generation = currentLoadGeneration

        startAdoptedSessionMetadataRefresh(roomID: roomID, generation: generation)
        resumeLiveDanmakuIfNeeded()

        Task { @MainActor [weak self] in
            guard let self else { return }
            let qualityRequest = selectedQualityQN == LiveStreamQuality.defaultPreferredQN ? nil : selectedQualityQN
            guard let fetched = try? await api.fetchLiveStreamInfo(roomID: roomID, quality: qualityRequest),
                  !Task.isCancelled,
                  isCurrentLoad(generation)
            else { return }

            let headers = await api.livePlaybackHTTPHeaders(roomID: roomID)
            guard !Task.isCancelled, isCurrentLoad(generation) else { return }

            streamHTTPHeaders = headers
            streamCandidates = fetched.candidates
            availableQualities = fetched.playableQualities
            if let matchedQuality = fetched.candidates.first(where: { $0.currentQN != nil })?.currentQN {
                selectedQualityQN = matchedQuality
            } else if let highestQuality = fetched.playableQualities.first?.qn {
                selectedQualityQN = highestQuality
            }
            let currentURL = playerViewModel?.videoStreamURL ?? playerViewModel?.audioStreamURL
            if let currentURL,
               let matchedIndex = streamCandidates.firstIndex(where: { $0.url == currentURL }) {
                currentCandidateIndex = matchedIndex
            } else {
                currentCandidateIndex = 0
            }
            updateStreamMenuItems()
            updateQualityMenuItems()
        }
    }

    private func switchToLiveListenAudioStream(generation: Int) async {
        let roomID = roomID
        let wantsAudioPlayback = playerViewModel?.wantsAutoplay != false

        if cachedVideoStreamCandidates.isEmpty,
           streamCandidates.contains(where: { !$0.source.contains("only_audio") }) {
            cachedVideoStreamCandidates = streamCandidates
        }

        let currentFallbackCandidate = resolvedFallbackLiveCandidate(preferringHLS: true)
        var targetCandidate: LiveStreamURLCandidate?
        let qualityRequest = selectedQualityQN == LiveStreamQuality.defaultPreferredQN ? nil : selectedQualityQN

        if let audioResult = try? await api.fetchLiveStreamInfo(
            roomID: roomID,
            quality: qualityRequest,
            onlyAudio: true
        ), !Task.isCancelled, isCurrentLoad(generation) {
            if let hlsAudio = audioResult.candidates.first(where: \.isLikelyHLS) {
                targetCandidate = hlsAudio
            }
        }

        if targetCandidate == nil {
            targetCandidate = currentFallbackCandidate
        }

        if targetCandidate == nil,
           let fetchedVideo = try? await api.fetchLiveStreamInfo(
               roomID: roomID,
               quality: qualityRequest,
               onlyAudio: false
           ),
           !Task.isCancelled,
           isCurrentLoad(generation) {
            cachedVideoStreamCandidates = fetchedVideo.candidates
            streamCandidates = fetchedVideo.candidates
            availableQualities = fetchedVideo.playableQualities
            updateStreamMenuItems()
            updateQualityMenuItems()
            targetCandidate = fetchedVideo.candidates.first(where: \.isLikelyHLS) ?? fetchedVideo.candidates.first
        }

        guard !Task.isCancelled,
              isCurrentLoad(generation),
              isLiveListenModeEnabled,
              let candidate = targetCandidate
        else { return }

        await installSwitchedLiveStreamCandidate(
            candidate,
            roomID: roomID,
            generation: generation,
            wantsPlayback: wantsAudioPlayback,
            forcesBackgroundPlayback: true
        )
    }

    private func switchToLiveVideoStream(generation: Int) async {
        let roomID = roomID
        let wantsVideoPlayback = playerViewModel?.wantsAutoplay != false
        let qualityRequest = selectedQualityQN == LiveStreamQuality.defaultPreferredQN ? nil : selectedQualityQN

        var videoCandidates = cachedVideoStreamCandidates
        var qualities = availableQualities

        if let fetched = try? await api.fetchLiveStreamInfo(
            roomID: roomID,
            quality: qualityRequest,
            onlyAudio: false
        ), !Task.isCancelled, isCurrentLoad(generation), !fetched.candidates.isEmpty {
            videoCandidates = fetched.candidates
            qualities = fetched.playableQualities
            cachedVideoStreamCandidates = fetched.candidates
        }

        if videoCandidates.isEmpty {
            videoCandidates = streamCandidates
        }

        guard !Task.isCancelled,
              isCurrentLoad(generation),
              !isLiveListenModeEnabled,
              let candidate = videoCandidates.first(where: \.isLikelyHLS) ?? videoCandidates.first
        else { return }

        streamCandidates = videoCandidates
        availableQualities = qualities
        currentCandidateIndex = videoCandidates.firstIndex(of: candidate) ?? 0
        updateStreamMenuItems()
        updateQualityMenuItems()

        await installSwitchedLiveStreamCandidate(
            candidate,
            roomID: roomID,
            generation: generation,
            wantsPlayback: wantsVideoPlayback,
            forcesBackgroundPlayback: false
        )
    }

    private func installSwitchedLiveStreamCandidate(
        _ candidate: LiveStreamURLCandidate,
        roomID: Int,
        generation: Int,
        wantsPlayback: Bool,
        forcesBackgroundPlayback: Bool
    ) async {
        if streamHTTPHeaders.isEmpty {
            let headers = await api.livePlaybackHTTPHeaders(roomID: roomID)
            guard !Task.isCancelled, isCurrentLoad(generation) else { return }
            streamHTTPHeaders = headers
        }

        installPlayer(
            for: candidate,
            generation: generation,
            allowSlowStartupRouteSwitch: false
        )
        if forcesBackgroundPlayback {
            playerViewModel?.setBackgroundPlaybackEnabled(true)
        }
        state = .loaded
        if wantsPlayback {
            playerViewModel?.play()
        }
    }

    private func resolvedFallbackLiveCandidate(preferringHLS: Bool) -> LiveStreamURLCandidate? {
        if preferringHLS {
            if let hls = streamCandidates.first(where: \.isLikelyHLS) {
                return hls
            }
            if streamCandidates.indices.contains(currentCandidateIndex),
               streamCandidates[currentCandidateIndex].isLikelyHLS {
                return streamCandidates[currentCandidateIndex]
            }
        }
        if streamCandidates.indices.contains(currentCandidateIndex) {
            return streamCandidates[currentCandidateIndex]
        }
        if let first = streamCandidates.first {
            return first
        }
        if let activeURL = playerViewModel?.videoStreamURL ?? playerViewModel?.audioStreamURL {
            return LiveStreamURLCandidate(
                url: activeURL,
                protocolName: "hls",
                formatName: playerViewModel?.liveHLSStreamFormat,
                codecName: nil,
                currentQN: selectedQualityQN,
                qualityTitle: currentQualityTitle,
                source: "active"
            )
        }
        return nil
    }
}
