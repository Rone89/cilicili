import AVFoundation
import Foundation
import OSLog
import QuartzCore
import SwiftUI
import UIKit

extension PlayerStateViewModel {
    func play() {
        guard !isTerminated else { return }
        syncPictureInPictureState()
        #if DEBUG
            if let pauseStartedAt = debugManualPauseStartedAt, !isPlaybackStoppedForAppBackground, !isUserSeeking,
                hasPresentedPlayback, engine.hasMedia, allowsPlaybackInCurrentApplicationState {
                engine.debugBeginRecoveryTrace(
                    type: "manualResume", at: CACurrentMediaTime(), fields: ["pauseStartedAt": String(pauseStartedAt)])
            }
            debugManualPauseStartedAt = nil
        #endif
        guard allowsPlaybackInCurrentApplicationState else {
            _ = pauseForAppBackground()
            return }
        let isRestartingStoppedBackgroundPlayback = isPlaybackStoppedForAppBackground
        let stoppedBackgroundResumeTime: TimeInterval? = isRestartingStoppedBackgroundPlayback
            ? max(appBackgroundPlaybackRestoreTime ?? engine.snapshot(durationHint: durationHint).currentTime
                    ?? currentTime, 0) : nil
        if isRestartingStoppedBackgroundPlayback { _ = prepareStoppedPlaybackAfterAppBackgroundIfNeeded() }
        shouldResumePlaybackAfterAppBackground = false
        appBackgroundPlaybackRestoreTime = nil
        isPlaybackStoppedForAppBackground = false
        didPrepareStoppedAppBackgroundPlayback = false
        if !isRestartingStoppedBackgroundPlayback { cancelAppBackgroundSurfaceRecovery() }
        cancelAppBackgroundResumeRecovery()
        if showsExplicitPlaybackStartControl {
            isAwaitingInitialManualPlayback = false
            isAwaitingRelatedVideoReturnPlayback = false
            onExplicitPlaybackStartRequested?()
        }
        restoreAudioAfterCancelledNavigation()
        ActivePlaybackCoordinator.shared.activate(self)
        wantsAutoplay = true
        errorMessage = nil
        diagnosticsStore.setLastFailureReason(nil)
        if continuesPlaybackInBackground { prewarmNowPlayingArtworkIfNeeded() }
        syncRemotePlaybackControls()
        let hasPlayableSource =
            playbackContentMode == .audioOnly ? streamSource.audioURL != nil : streamSource.videoURL != nil
        guard hasPlayableSource else {
            recordPlaybackFailure(message: (playbackContentMode == .audioOnly
                    ? PlayerEngineError.missingAudioURL : PlayerEngineError.missingVideoURL).localizedDescription,
                reason: nil)
            isPreparing = false
            syncRemotePlaybackControls()
            return }
        if !engine.hasMedia {
            prepareMediaAndPlay()
            return }
        if mediaPreparationTask != nil {
            isPreparing = true
            isBuffering = hasPresentedPlayback
            playbackPhase = hasPresentedPlayback ? .buffering : .preparing
            return }
        startPausedSeekRecoveryForPlaybackIfNeeded()
        startPreparedPlayback()
        if let stoppedBackgroundResumeTime {
            scheduleStoppedAppBackgroundResumeRecovery(from: stoppedBackgroundResumeTime)
        }
    }
    func resumePlaybackAfterUserSeek() {
        guard !isTerminated else { return }
        guard canActivatePlayback() else { return }
        wantsAutoplay = true
        errorMessage = nil
        guard engine.hasMedia else {
            play()
            return }
        resumePreparedPlaybackAfterSeek()
    }
    @discardableResult func applyStartupResumeTime(_ time: TimeInterval, reason: String) -> Bool {
        guard !isTerminated, time > 0.25 else { return false }
        PlayerMetricsLog.signpostEvent(
            "PlayerStartupResume", message: "request reason=\(reason) target=\(String(format: "%.2f", time))")
        cancelStartupResumeRecoveryTracking()
        pendingStartupResume = PendingStartupResume(time: time, reason: reason)
        didApplyResumeTime = true
        cancelStartupResumeRetryTask()
        let didApply = applyPendingStartupResumeIfPossible()
        if !didApply { schedulePendingStartupResumeRetry() }
        PlayerMetricsLog.record(.resumeDecision, metricsID: metricsID, title: title, message:
                "player \(didApply ? "applied" : "queued") reason=\(reason) target=\(String(format: "%.2fs", time))")
        return didApply
    }
    private func schedulePendingStartupResumeRetry() {
        cancelStartupResumeRetryTask()
        let retryGeneration = advanceStartupResumeRetryGeneration()
        startupResumeRetryTask = Task { @MainActor [weak self] in
            let retryDelays: [UInt64] = [90_000_000, 180_000_000, 320_000_000, 520_000_000, 850_000_000, 1_300_000_000]
            for delay in retryDelays {
                try? await Task.sleep(nanoseconds: delay)
                guard let self, !Task.isCancelled, !self.isTerminated,
                    self.startupResumeRetryGeneration == retryGeneration, self.canActivatePlayback() else { return }
                if self.applyPendingStartupResumeIfPossible() {
                    self.clearStartupResumeRetryTaskIfCurrent(retryGeneration)
                    return }
            }
            self?.clearStartupResumeRetryTaskIfCurrent(retryGeneration)
        }
    }
    var recoveryTestRunner: PlaybackRecoveryTestRunner {
        if let recoveryTestRunnerStorage { return recoveryTestRunnerStorage }
        let runner = PlaybackRecoveryTestRunner(driver: PlayerRecoveryTestDriver(player: self, metricsID: metricsID))
        recoveryTestRunnerStorage = runner
        return runner
    }
    func recoveryTestObservation() -> PlaybackRecoveryTestObservation {
        let snapshot = engine.recoveryBufferSnapshot()
        let environment = PlaybackEnvironment.current
        let issue: String?
        if isTerminated {
            issue = "播放器已退出"
        } else if !ActivePlaybackCoordinator.shared.isActive(self) {
            issue = "当前播放器已切换"
        } else if UIApplication.shared.applicationState != .active {
            issue = "App未处于前台"
        } else if isPictureInPictureActive {
            issue = "请先退出画中画"
        } else if isLiveStream || playbackContentMode != .video {
            issue = "仅支持普通视频播放测试"
        } else if errorMessage != nil {
            issue = "播放器报告播放失败"
        } else { issue = nil }
        let identity = [streamSource.videoURL?.absoluteString ?? "-", streamSource.audioURL?.absoluteString ?? "-",
            String(playbackRate.rawValue), engineDiagnostics.codec ?? "-", engineDiagnostics.resolution ?? "-",
        ].joined(separator: "|")
        return PlaybackRecoveryTestObservation(
            available: !isTerminated && engine.hasMedia && hasPresentedPlayback && canSeek,
            currentTime: snapshot?.currentTime ?? currentTime,
            duration: duration ?? durationHint ?? snapshot?.duration ?? 0, isPlaying: snapshot?.isPlaying ?? isPlaying,
            wantsPlayback: wantsAutoplay, isSeeking: isUserSeeking, isBuffering: isBuffering,
            audioDeactivationPending: PlaybackAudioSession.shared.isDeactivating, issue: issue,
            sourceIdentity: identity, networkClass: String(describing: environment.networkClass))
    }
    private func recoveryBaseline(
        snapshot: PlayerPlaybackSnapshot?, targetTime: TimeInterval?, mode: String, sampleID: String = UUID().uuidString
    ) -> PlaybackRecoveryBaseline {
        PlaybackRecoveryBaseline(
            sampleID: sampleID, build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "-",
            mode: mode, networkClass: String(describing: PlaybackEnvironment.current.networkClass),
            targetTime: targetTime,
            ranges: snapshot?.bufferObservationAvailable == true ? snapshot?.bufferedRanges : nil)
    }
    private func recordManualResumePlayRequest() {
        guard var timing = manualResumeRecoveryTiming, let pauseToPlay = timing.beginPlay(at: CACurrentMediaTime())
        else { return }
        let snapshot = engine.recoveryBufferSnapshot()
        timing.baselineContext = recoveryBaseline(
                snapshot: snapshot, targetTime: snapshot?.currentTime, mode: "manualResume", sampleID: timing.sampleID
            ).diagnosticText
        manualResumeRecoveryTiming = timing
        recordManualResumeRecovery("stage=playRequested pauseToPlay=\(String(format: "%.0f", pauseToPlay))ms")
        guard timing.canObserveAdvancingFrame else { return }
        startManualResumeFrameObservation()
    }
    private func startManualResumeFrameObservation() {
        manualResumeFrameObservationTask?.cancel()
        // Observe only this manual resume. The regular 1.2 s UI refresh is too
        // coarse for this metric; do not change its cadence or playback policy.
        manualResumeFrameObservationTask = Task { @MainActor [weak self] in
            let startedAt = CACurrentMediaTime()
            var previousSampleAt = startedAt
            var maximumSampleGap: Double = 0
            for _ in 0..<100 {
                try? await Task.sleep(nanoseconds: 50_000_000)
                guard !Task.isCancelled, let self, !self.isTerminated, let timing = self.manualResumeRecoveryTiming,
                    timing.playRequestedAt != nil else { return }
                let now = CACurrentMediaTime()
                let sampleGap = (now - previousSampleAt) * 1_000
                previousSampleAt = now
                maximumSampleGap = max(maximumSampleGap, sampleGap)
                guard now - startedAt < 5 else { break }
                guard timing.transportPlayingAt != nil else { continue }
                self.recordManualResumeFreshFrame(
                    self.engine.currentRenderedVideoTime(), at: CACurrentMediaTime(), sampleGap: sampleGap,
                    maximumSampleGap: maximumSampleGap)
            }
            guard !Task.isCancelled, let self, self.manualResumeRecoveryTiming?.playRequestedAt != nil else { return }
            self.recordManualResumeRecovery("stage=frameObservationTimeout budget=5000ms sampleInterval=50ms")
            self.manualResumeRecoveryTiming = nil
        }
    }
    func recordManualResumeTransportPlaying(at now: CFTimeInterval) {
        guard var timing = manualResumeRecoveryTiming, let result = timing.observeTransportPlaying(at: now) else {
            return }
        recordManualResumeRecovery(
            "stage=transportPlaying pauseToPlay=\(String(format: "%.0f", result.pauseToPlayMilliseconds))ms"
                + " playToTransport=\(String(format: "%.0f", result.playToTransportMilliseconds))ms")
        manualResumeRecoveryTiming = timing.canObserveAdvancingFrame ? timing : nil
    }
    private func recordManualResumeFreshFrame(
        _ frameTime: TimeInterval?, at now: CFTimeInterval, sampleGap: Double, maximumSampleGap: Double) {
        guard let timing = manualResumeRecoveryTiming, let result = timing.observeFreshFrame(frameTime, at: now) else {
            return }
        recordManualResumeRecovery(
            "stage=firstAdvancingFrame pauseToFrame=\(String(format: "%.0f", result.pauseToFrameMilliseconds))ms"
                + " playToFrame=\(String(format: "%.0f", result.playToFrameMilliseconds))ms"
                + " frameTime=\(String(format: "%.3f", frameTime ?? 0))"
                + " sampleInterval=50ms sampleGap=\(String(format: "%.0f", sampleGap))ms"
                + " maxSampleGap=\(String(format: "%.0f", maximumSampleGap))ms")
        manualResumeRecoveryTiming = nil
    }
    private func recordManualResumeRecovery(_ message: String) {
        let context = manualResumeRecoveryTiming.map { $0.baselineContext ?? "sampleID=\($0.sampleID)" }
        PlayerMetricsLog.record(.manualResumeRecovery, metricsID: metricsID, title: title,
            message: [message, context].compactMap { $0 }.joined(separator: " "))
    }
    var manualPauseAudioDeactivationSampleID: String? {
        guard let timing = manualResumeRecoveryTiming, timing.playRequestedAt == nil else { return nil }
        return timing.sampleID
    }
    func recordManualPauseAudioDeactivation(milliseconds: Double, succeeded: Bool, sampleID: String? = nil) {
        guard milliseconds.isFinite, milliseconds >= 0, let sampleID = sampleID ?? manualPauseAudioDeactivationSampleID
        else { return }
        PlayerMetricsLog.record(.manualResumeRecovery, metricsID: metricsID, title: title, message:
                "stage=audioSessionDeactivation audioDeactivationMs=\(String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), milliseconds)) succeeded=\(succeeded) sampleID=\(sampleID)"
        )
    }
    func pause() {
        if !isTerminated, hasPresentedPlayback, engine.hasMedia, !isUserSeeking, wantsAutoplay || isPlaying {
            let pausedAt = CACurrentMediaTime()
            let baselineFrameTime = engine.currentRenderedVideoTime()
            manualResumeRecoveryTiming = ManualResumeRecoveryTiming(
                pausedAt: pausedAt, baselineRenderedVideoTime: baselineFrameTime)
            let baseline = baselineFrameTime.map { String(format: "%.3f", $0) } ?? "-"
            recordManualResumeRecovery("stage=paused baselineFrame=\(baseline)")
        } else { manualResumeRecoveryTiming = nil }
        #if DEBUG
            if !isTerminated, hasPresentedPlayback, engine.hasMedia, !isUserSeeking, wantsAutoplay || isPlaying {
                debugManualPauseStartedAt = CACurrentMediaTime()
            }
            engine.debugRecoveryEvent("sessionEnded", fields: ["reason": "pause"])
        #endif
        cancelSeamlessPlaybackHandoffForExplicitPause()
        if audioInterruptionState.isActive {
            audioInterruptionState.cancelAutomaticResume()
            recordAudioSessionEvent("interruption=userPause action=cancelAutoResume")
        }
        isPlaybackStoppedForAppBackground = false
        didPrepareStoppedAppBackgroundPlayback = false
        pause(retainingAppBackgroundResumeIntent: false)
    }
    private func cancelSeamlessPlaybackHandoffForExplicitPause() {
        guard let source = seamlessPlaybackHandoffSource else { return }
        seamlessPlaybackHandoffSource = nil
        source.pause()
        ActivePlaybackCoordinator.shared.activate(self)
        engine.setTemporaryAudioSuppressed(false)
    }
    func pause(retainingAppBackgroundResumeIntent: Bool, usesAppBackgroundPause: Bool = false,
        preservesAppBackgroundSurfaceRecovery: Bool = false) {
        guard !isTerminated else { return }
        if !retainingAppBackgroundResumeIntent {
            shouldResumePlaybackAfterAppBackground = false
            if !preservesAppBackgroundSurfaceRecovery {
                appBackgroundPlaybackRestoreTime = nil
                cancelAppBackgroundSurfaceRecovery()
            }
        }
        cancelAppBackgroundResumeRecovery()
        cancelScrubSeekTasks(resetUserSeeking: true)
        wantsAutoplay = false
        cancelActivePlaybackTracking()
        if retainingAppBackgroundResumeIntent || usesAppBackgroundPause {
            engine.pauseForAppBackground()
        } else { engine.pause() }
        isPlaying = false
        isBuffering = false
        playbackPhase = .paused
        invalidatePictureInPicturePlaybackState()
        syncRemotePlaybackControls()
        syncAppIdleTimer()
        rescheduleTimeObserverIfNeeded()
    }
    func pauseForNavigation() {
        recoveryTestRunnerStorage?.cancel(reason: "播放页面离开或播放器停止", pausePlayback: false)
        manualResumeRecoveryTiming = nil
        #if DEBUG
            debugManualPauseStartedAt = nil
            engine.debugRecoveryEvent("sessionEnded", fields: ["reason": "systemTransition"])
        #endif
        guard !isTerminated else { return }
        hasPublishedNowPlayingInCurrentBackgroundSession = false
        isPlaybackStoppedForAppBackground = false
        didPrepareStoppedAppBackgroundPlayback = false
        shouldResumePlaybackAfterAppBackground = false
        appBackgroundPlaybackRestoreTime = nil
        cancelAppBackgroundSurfaceRecovery()
        cancelAppBackgroundResumeRecovery()
        silenceAudioForNavigationIfNeeded()
        cancelScrubSeekTasks(resetUserSeeking: true)
        mediaPreparationTask?.cancel()
        mediaPreparationTask = nil
        mediaPreparationGeneration &+= 1
        wantsAutoplay = false
        cancelActivePlaybackTracking()
        engine.suspendForNavigation()
        isPlaying = false
        isBuffering = false
        playbackPhase = .paused
        invalidatePictureInPicturePlaybackState()
        syncRemotePlaybackControls()
        rescheduleTimeObserverIfNeeded()
    }
    func pendingNavigationResumeState() -> (resumeTime: TimeInterval, shouldResumePlayback: Bool)? {
        guard let navigationAudioSuspension else { return nil }
        return (navigationAudioSuspension.resumeTime, navigationAudioSuspension.shouldResumePlayback)
    }
    func prepareForVisualPlaybackTransition() {
        guard !isTerminated else { return }
        hasPublishedNowPlayingInCurrentBackgroundSession = false
        shouldResumePlaybackAfterAppBackground = false
        appBackgroundPlaybackRestoreTime = nil
        cancelAppBackgroundSurfaceRecovery()
        silenceAudioForNavigationIfNeeded()
        cancelScrubSeekTasks(resetUserSeeking: true)
        ActivePlaybackCoordinator.shared.deactivate(self)
        PlayerRemoteControlSession.shared.clearIfCurrent(self)
        wantsAutoplay = false
        cancelActivePlaybackTracking()
        isPreparing = false
        isBuffering = false
        if engine.hasMedia {
            let snapshot = engine.snapshot(durationHint: durationHint)
            isPlaying = snapshot.isPlaying
            playbackPhase = snapshot.isPlaying ? .playing : .paused
        } else {
            isPlaying = false
            playbackPhase = .idle
        }
        invalidatePictureInPicturePlaybackState()
        rescheduleTimeObserverIfNeeded()
    }
    @discardableResult func restoreAudioAfterCancelledNavigation() -> Bool {
        guard !isTerminated, let navigationAudioSuspension else { return false }
        self.navigationAudioSuspension = nil
        guard surfaceView != nil else { return false }
        ActivePlaybackCoordinator.shared.activate(self)
        engine.setVolume(navigationAudioSuspension.volume)
        engine.setMuted(navigationAudioSuspension.isMuted)
        if navigationAudioSuspension.resumeTime > 0.25 {
            applyStartupResumeTime(navigationAudioSuspension.resumeTime, reason: "cancelledNavigation")
        }
        if navigationAudioSuspension.shouldResumePlayback {
            wantsAutoplay = true
            if engine.hasMedia, canActivatePlayback() { resumePreparedPlaybackAfterSeek() }
        }
        return true
    }
    func setPlaybackIntent(_ shouldAutoplay: Bool) {
        guard !isTerminated else { return }
        if !shouldAutoplay, audioInterruptionState.isActive {
            audioInterruptionState.cancelAutomaticResume()
            recordAudioSessionEvent("interruption=explicitPauseIntent action=cancelAutoResume")
        }
        wantsAutoplay = shouldAutoplay
        if !shouldAutoplay {
            cancelScrubSeekTasks(resetUserSeeking: true)
            cancelActivePlaybackTracking()
            isPlaying = false
            isBuffering = false
            playbackPhase = engine.hasMedia ? .paused : .idle
            syncRemotePlaybackControls()
            rescheduleTimeObserverIfNeeded()
        }
    }
    func setInitialManualPlaybackPrompt(_ isAwaitingManualPlayback: Bool) {
        guard !isTerminated else { return }
        isAwaitingInitialManualPlayback = isAwaitingManualPlayback
    }
    func setRelatedVideoReturnPlaybackPrompt(_ isAwaitingPlayback: Bool) {
        guard !isTerminated else { return }
        isAwaitingRelatedVideoReturnPlayback = isAwaitingPlayback
    }
    var showsExplicitPlaybackStartControl: Bool {
        isAwaitingInitialManualPlayback || isAwaitingRelatedVideoReturnPlayback
    }
    func suspendForNavigation() {
        recoveryTestRunnerStorage?.cancel(reason: "播放页面离开或播放器停止", pausePlayback: false)
        #if DEBUG
            debugManualPauseStartedAt = nil
            engine.debugRecoveryEvent("sessionEnded", fields: ["reason": "systemTransition"])
        #endif
        guard !isTerminated else { return }
        cancelPreparationAndStartupTasks()
        pauseForNavigation()
    }
    func stop(reason: PlayerStopReason = .navigation) {
        setFullscreenScreenLocked(false)
        recoveryTestRunnerStorage?.cancel(reason: "播放页面离开或播放器停止", pausePlayback: false)
        manualResumeRecoveryTiming = nil
        #if DEBUG
            debugManualPauseStartedAt = nil
            engine.debugRecoveryEvent("sessionEnded", fields: ["reason": "systemTransition"])
        #endif
        guard !isStopping else { return }
        if isTerminated {
            ActivePlaybackCoordinator.shared.deactivate(self)
            return }
        isStopping = true
        isTerminated = true
        isPlaybackStoppedForAppBackground = false
        didPrepareStoppedAppBackgroundPlayback = false
        shouldResumePlaybackAfterAppBackground = false
        appBackgroundPlaybackRestoreTime = nil
        cancelAppBackgroundSurfaceRecovery()
        engineCallbackGeneration &+= 1
        mediaPreparationGeneration &+= 1
        cancelAppBackgroundResumeRecovery()
        cancelScrubSeekTasks(resetUserSeeking: true)
        cancelPreparationAndStartupTasks()
        cancelActivePlaybackTracking()
        cancelStartupResumeRetryTask()
        cancelPictureInPictureStartRetryTask()
        pictureInPictureInlineRecoveryTask?.cancel()
        pictureInPictureInlineRecoveryTask = nil
        audioSessionCancellables.removeAll()
        appLifecycleCancellables.removeAll()
        hasPublishedNowPlayingInCurrentBackgroundSession = false
        airPlayRouteCancellable = nil
        airPlayDirectSwitchTask?.cancel()
        airPlayDirectSwitchTask = nil
        airPlayDirectStreamURL = nil
        airPlayStore.setIsSwitchingAirPlayDirectStream(false)
        airPlayStore.setIsUsingAirPlayDirectStream(false)
        airPlayStore.setAirPlayDirectStreamErrorMessage(nil)
        airPlayStore.setAirPlayDirectStreamQuality(nil)
        airPlayStore.setAirPlayDirectStreamQualityTitle(nil)
        airPlayStore.setAirPlayAvailableQualities([])
        isExternalPlaybackActivePublished = false
        airPlayStore.setSuppressesAutomaticAirPlayExternalPlayback(false)
        resolveAirPlayDirectStream = nil
        audioInterruptionState.reset()
        sponsorBlockSkipReportTasks.values.forEach { $0.cancel() }
        sponsorBlockSkipReportTasks.removeAll()
        sponsorBlockNoticeDismissTask?.cancel()
        sponsorBlockNoticeDismissTask = nil
        recentSponsorBlockSkipNotice = nil
        navigationAudioSuspension = nil
        seamlessPlaybackHandoffSource = nil
        timeObserver?.invalidate()
        timeObserver = nil
        wantsAutoplay = false
        onPlaybackFailure = nil
        onPlaybackFailureWithReason = nil
        onBufferingPressure = nil
        onFirstFramePresented = nil
        onPictureInPictureDidStart = nil
        onPictureInPictureDidStop = nil
        onPictureInPictureFailedToStart = nil
        onSponsorBlockSegmentSkipped = nil
        engine.onPlaybackStateChange = nil
        engine.onPlaybackIntentChange = nil
        engine.onLoadingProgressChange = nil
        engine.onFirstFrame = nil
        engine.onExternalPlaybackActiveChange = nil
        engine.stop()
        engine.setViewModel(nil)
        ActivePlaybackCoordinator.shared.unregister(self)
        isPlaying = false
        isPreparing = false
        isBuffering = false
        errorMessage = nil
        loadingProgressStore.setLoadingProgress(0)
        hasPresentedPlayback = false
        isPlaybackSurfaceReady = false
        isCurrentPlaybackSurfaceReadyForDisplay = false
        currentTime = 0
        playbackClock.reset()
        playbackPhase = .idle
        PlayerRemoteControlSession.shared.clearIfCurrent(self)
        diagnosticsStore.setRecoveryAttemptCount(0)
        lastBufferingPressureNotificationCount = 0
        forcedPlaybackTimeGuard = nil
        lastSeekBufferReadyMetricID = nil
        clearPendingUserSeekRevealTarget()
        didRecordFirstFrameEvent = false
        pendingEngineFirstFrameTime = nil
        invalidatePictureInPicturePlaybackState()
        syncAppIdleTimer()
        isStopping = false
    }
    private func cancelScrubSeekTasks(resetUserSeeking: Bool) {
        scrubSeekGeneration &+= 1
        scrubSeekTask?.cancel()
        scrubSeekTask = nil
        cancelLiveScrubPreview()
        if resetUserSeeking, isUserSeeking {
            isUserSeeking = false
            shouldResumePlaybackAfterUserScrub = false
            clearPendingUserSeekRevealTarget()
            engine.setTemporaryAudioSuppressed(false)
        }
        clearActiveUserScrubInteraction()
    }
    func cancelLiveScrubPreview() {
        liveScrubPreviewGeneration &+= 1
        liveScrubPreviewTask?.cancel()
        liveScrubPreviewTask = nil
    }
    func updateLiveScrubPreview(toProgress progress: Double, horizontalVelocity: CGFloat = 0) {
        guard !isTerminated, isUserSeeking, usesNativePlaybackSurfaceController, engine.hasMedia else { return }
        let clampedProgress = min(max(progress, 0), 1)
        let resolvedDuration =
            duration ?? durationHint ?? playbackClock.duration ?? engine.snapshot(durationHint: durationHint).duration
            ?? 0
        guard resolvedDuration > 0 else { return }
        let targetTime = clampedProgress * resolvedDuration
        liveScrubPreviewGeneration &+= 1
        let generation = liveScrubPreviewGeneration
        // Only scrub buffered keyframes live so AVPlayer renders from memory/cache
        // without spawning unbuffered Range HTTP requests that compete with finger-lift commit.
        guard engine.isTimeBuffered(targetTime) else {
            liveScrubPreviewTask?.cancel()
            liveScrubPreviewTask = nil
            return }
        let now = CACurrentMediaTime()
        if now - lastLiveScrubDispatchedAt >= 0.075 {
            liveScrubPreviewTask?.cancel()
            liveScrubPreviewTask = nil
            lastLiveScrubDispatchedAt = now
            engine.scrubLivePreview(toProgress: clampedProgress, duration: resolvedDuration)
            return }
        liveScrubPreviewTask?.cancel()
        liveScrubPreviewTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 75_000_000)
            guard let self, !Task.isCancelled, !self.isTerminated, self.isUserSeeking,
                self.liveScrubPreviewGeneration == generation, self.engine.isTimeBuffered(targetTime) else { return }
            self.liveScrubPreviewTask = nil
            self.lastLiveScrubDispatchedAt = CACurrentMediaTime()
            self.engine.scrubLivePreview(toProgress: clampedProgress, duration: resolvedDuration)
        }
    }
    private func clearActiveUserScrubInteraction() {
        activeUserScrubSource = nil
        activeUserScrubStartedAt = nil
    }
    private func recordScrubInteraction(source: PlayerScrubInteractionSource, result: String, progress: Double? = nil,
        elapsedMilliseconds: Double? = nil) {
        var parts = ["scrub", "source=\(source.rawValue)", "result=\(result)"]
        if let progress { parts.append("progress=\(String(format: "%.3f", min(max(progress, 0), 1)))") }
        if let elapsedMilliseconds { parts.append("elapsed=\(String(format: "%.0fms", elapsedMilliseconds))") }
        PlayerMetricsLog.record(.seek, metricsID: metricsID, title: title, message: parts.joined(separator: " "))
    }
    @discardableResult func togglePlayback() -> Bool {
        guard !isTerminated else { return false }
        let snapshot = engine.snapshot(durationHint: durationHint)
        let shouldPause = wantsAutoplay || isPlaying || (snapshot.isPlaying && playbackPhase != .paused)
        if shouldPause {
            pause()
            return false
        } else {
            playFromUserInteraction()
            return wantsAutoplay && errorMessage == nil
        }
    }
    func playFromUserInteraction() {
        guard !isTerminated else { return }
        recordManualResumePlayRequest()
        play()
    }
    func retryPlaybackFromError() {
        guard !isTerminated else { return }
        ActivePlaybackCoordinator.shared.activate(self)
        diagnosticsStore.setRecoveryAttemptCount(0)
        wantsAutoplay = true
        errorMessage = nil
        diagnosticsStore.setLastFailureReason(nil)
        if engine.hasMedia {
            isBuffering = hasPresentedPlayback
            isPreparing = !hasPresentedPlayback
            playbackPhase = hasPresentedPlayback ? .recovering : .preparing
            rebuildMediaAfterPlaybackInterruption()
        } else {
            playFromUserInteraction()
        }
    }
    @discardableResult func jumpToLiveEdge() -> Bool {
        guard !isTerminated, isLiveStream else { return false }
        guard engine.hasMedia else {
            play()
            return false
        }
        restoreAudioAfterCancelledNavigation()
        ActivePlaybackCoordinator.shared.activate(self)
        wantsAutoplay = true
        errorMessage = nil
        diagnosticsStore.setLastFailureReason(nil)
        engine.play()
        guard let time = engine.seekToLiveEdge() else {
            refreshPlaybackState()
            return false
        }
        updatePlaybackTime(time, force: true, countsAsNaturalPlayback: false)
        PlayerMetricsLog.record(
            .seek, metricsID: metricsID, title: title, message: "liveEdge target=\(String(format: "%.2fs", time))")
        invalidatePictureInPicturePlaybackState()
        syncRemotePlaybackControls()
        rescheduleTimeObserverIfNeeded(force: true)
        return true
    }
    func seek(to progress: Double) {
        guard !isTerminated else { return }
        guard engine.hasMedia else { return }
        markUserSeekIntent()
        let signpostState = PlayerMetricsLog.beginSignpostedInterval(
            "PlayerSeek", message: "mode=tap target=\(String(format: "%.3f", progress))")
        let userSeekStart = CACurrentMediaTime()
        let baselineSnapshot = engine.recoveryBufferSnapshot()
        let baselineDuration = duration ?? durationHint ?? baselineSnapshot?.duration ?? 0
        let recoveryBaselineContext = recoveryBaseline(snapshot: baselineSnapshot,
            targetTime: baselineDuration > 0 ? min(max(progress, 0), 1) * baselineDuration : nil,
            mode: wantsAutoplay || isPlaying || baselineSnapshot?.isPlaying == true ? "seekPlaying" : "seekPaused"
        ).diagnosticText
        var signpostMessage = "mode=tap pending"
        defer { PlayerMetricsLog.endSignpostedInterval("PlayerSeek", signpostState, message: signpostMessage) }
        if let time = engine.seek(toProgress: progress, duration: duration) {
            updatePlaybackTime(time, force: true, countsAsNaturalPlayback: false)
            beginSeekRecoveryTracking(
                reason: "tap", targetTime: time, targetProgress: progress, startedAt: userSeekStart,
                engineElapsedMilliseconds: nil, baselineContext: recoveryBaselineContext)
            self.recordSeekTransition(reason: "tap", targetTime: time, targetProgress: progress,
                totalElapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: userSeekStart),
                engineElapsedMilliseconds: nil, baselineContext: recoveryBaselineContext)
            signpostMessage =
                "mode=tap target=\(String(format: "%.3f", progress)) applied=\(String(format: "%.2f", time))"
        } else { signpostMessage = "mode=tap target=\(String(format: "%.3f", progress)) skipped" }
        invalidatePictureInPicturePlaybackState()
    }
    func seekAfterSliderCommit(to progress: Double) {
        guard !isTerminated else { return }
        guard engine.hasMedia else { return }
        cancelLiveScrubPreview()
        markUserSeekIntent()
        cancelSeekRecoveryTracking()
        cancelDeferredBufferingIndicator()
        playbackRecoveryWatchdogTask?.cancel()
        playbackRecoveryWatchdogTask = nil
        let initialSnapshot = engine.snapshot(durationHint: durationHint)
        let shouldResumeAfterSeek =
            shouldResumePlaybackAfterUserScrub || wantsAutoplay || isPlaying || initialSnapshot.isPlaying
        shouldResumePlaybackAfterUserScrub = shouldResumeAfterSeek
        wantsAutoplay = false
        scrubSeekGeneration &+= 1
        let generation = scrubSeekGeneration
        let targetProgress = min(max(progress, 0), 1)
        let resolvedDuration = duration ?? durationHint ?? playbackClock.duration ?? initialSnapshot.duration ?? 0
        let optimisticTargetTime = resolvedDuration > 0 ? targetProgress * resolvedDuration : nil
        let recoveryBaselineContext = recoveryBaseline(snapshot: initialSnapshot, targetTime: optimisticTargetTime,
            mode: shouldResumeAfterSeek ? "seekPlaying" : "seekPaused").diagnosticText
        let userSeekStart = CACurrentMediaTime()
        #if DEBUG
            debugManualPauseStartedAt = nil
            engine.debugBeginRecoveryTrace(type: "userSeek", at: userSeekStart,
                fields: ["rawTarget": optimisticTargetTime.map { String($0) } ?? "-",
                    "wasPlayingBeforeSeek": String(shouldResumeAfterSeek), ])
        #endif
        let scrubSource = activeUserScrubSource
        let scrubElapsed = activeUserScrubStartedAt.map { PlayerMetricsLog.elapsedMilliseconds(since: $0) }
        clearActiveUserScrubInteraction()
        if let scrubSource {
            recordScrubInteraction(
                source: scrubSource, result: "commit", progress: targetProgress, elapsedMilliseconds: scrubElapsed)
        }
        let signpostState = PlayerMetricsLog.beginSignpostedInterval(
            "PlayerSeek", message: "mode=slider target=\(String(format: "%.3f", targetProgress))")
        isUserSeeking = true
        isPreparing = false
        isBuffering = true
        loadingProgressStore.setLoadingProgress(hasPresentedPlayback ? max(loadingProgress, 0.22) : max(loadingProgress, 0.78))
        playbackPhase = .seeking
        engine.setTemporaryAudioSuppressed(true)
        isPlaying = false
        if let optimisticTargetTime {
            setPendingUserSeekRevealTarget(optimisticTargetTime)
            _ = updatePlaybackTime(optimisticTargetTime, force: true, countsAsNaturalPlayback: false)
        }
        engine.pauseForUserScrub()
        rescheduleTimeObserverIfNeeded(force: true)
        scheduleCommittedScrubSeekTask(
            isSliderCommit: true, targetProgress: targetProgress, resolvedDuration: resolvedDuration,
            optimisticTargetTime: optimisticTargetTime, shouldResumeAfterSeek: shouldResumeAfterSeek,
            recoveryBaselineContext: recoveryBaselineContext, userSeekStart: userSeekStart, generation: generation,
            signpostState: signpostState)
        invalidatePictureInPicturePlaybackState()
    }
    private func scheduleCommittedScrubSeekTask(
        isSliderCommit: Bool, targetProgress: Double, resolvedDuration: TimeInterval,
        optimisticTargetTime: TimeInterval?, shouldResumeAfterSeek: Bool, recoveryBaselineContext: String,
        userSeekStart: CFTimeInterval, generation: Int, signpostState: OSSignpostIntervalState) {
        let mode = isSliderCommit ? "slider" : "scrub"
        scrubSeekTask?.cancel()
        scrubSeekTask = Task(priority: .userInitiated) { @MainActor [weak self] in
            guard let self else {
                PlayerMetricsLog.endSignpostedInterval("PlayerSeek", signpostState, message: "mode=\(mode) cancelled")
                return }
            var signpostMessage = "mode=\(mode) waiting"
            defer {
                if self.scrubSeekGeneration == generation {
                    self.scrubSeekTask = nil
                    self.rescheduleTimeObserverIfNeeded(force: true)
                }
                PlayerMetricsLog.endSignpostedInterval("PlayerSeek", signpostState, message: signpostMessage)
            }
            if !isSliderCommit, !self.usesNativePlaybackSurfaceController {
                try? await Task.sleep(nanoseconds: self.seekCoalescingDelayNanoseconds)
                guard !Task.isCancelled, !self.isTerminated, self.scrubSeekGeneration == generation else {
                    signpostMessage = "mode=\(mode) cancelled"
                    return }
            }
            let engineSeekStart = CACurrentMediaTime()
            let seekDuration = resolvedDuration > 0 ? resolvedDuration : self.duration
            var appliedTime = await self.engine.seekAfterUserScrub(toProgress: targetProgress, duration: seekDuration)
            var seekReason = isSliderCommit
                ? (shouldResumeAfterSeek ? "slider-engine-resume" : "slider-engine") : "scrub-engine"
            guard !Task.isCancelled, !self.isTerminated, self.scrubSeekGeneration == generation else {
                signpostMessage = "mode=\(mode) cancelled"
                return }
            if appliedTime == nil,
                let fallbackTarget = optimisticTargetTime ?? (self.currentTime > 0 ? self.currentTime : nil) {
                appliedTime = self.engine.seek(toTime: fallbackTarget)
                if appliedTime != nil { seekReason = "\(mode)-fallback" }
            }
            let totalElapsed = PlayerMetricsLog.elapsedMilliseconds(since: userSeekStart)
            let engineElapsed = PlayerMetricsLog.elapsedMilliseconds(since: engineSeekStart)
            guard !Task.isCancelled, !self.isTerminated, self.scrubSeekGeneration == generation else {
                signpostMessage = "mode=\(mode) cancelled"
                return }
            if isSliderCommit, appliedTime == nil {
                signpostMessage = "mode=slider target=\(String(format: "%.3f", targetProgress)) skipped"
                self.isUserSeeking = false
                self.isBuffering = false
                self.shouldResumePlaybackAfterUserScrub = false
                self.clearPendingUserSeekRevealTarget()
                self.refreshPlaybackState()
                self.engine.setTemporaryAudioSuppressed(false)
                return }
            if let appliedTime {
                if !self.usesNativePlaybackSurfaceController { self.setPendingUserSeekRevealTarget(appliedTime) }
                self.updatePlaybackTime(appliedTime, force: true, countsAsNaturalPlayback: false)
                if shouldResumeAfterSeek {
                    self.beginSeekRecoveryTracking(
                        reason: seekReason, targetTime: appliedTime, targetProgress: targetProgress,
                        startedAt: userSeekStart, engineElapsedMilliseconds: engineElapsed,
                        baselineContext: recoveryBaselineContext)
                }
            }
            self.recordSeekTransition(reason: seekReason, targetTime: appliedTime, targetProgress: targetProgress,
                totalElapsedMilliseconds: totalElapsed, engineElapsedMilliseconds: engineElapsed,
                baselineContext: recoveryBaselineContext)
            signpostMessage =
                "mode=\(mode) target=\(String(format: "%.3f", targetProgress)) applied=\(String(format: "%.2f", appliedTime ?? 0)) total=\(String(format: "%.1f", totalElapsed))ms engine=\(String(format: "%.1f", engineElapsed))ms reason=\(seekReason)"
            if !isSliderCommit {
                self.playbackRecoveryWatchdogTask?.cancel()
                self.playbackRecoveryWatchdogTask = nil
            }
            self.finishCommittedUserSeek(
                shouldResumeAfterSeek: shouldResumeAfterSeek, clearPendingReveal: isSliderCommit,
                seekReason: seekReason, appliedTime: appliedTime, targetProgress: targetProgress,
                startedAt: userSeekStart, engineElapsedMilliseconds: engineElapsed,
                baselineContext: recoveryBaselineContext)
        }
    }
    private func finishCommittedUserSeek(
        shouldResumeAfterSeek: Bool, clearPendingReveal: Bool, seekReason: String, appliedTime: TimeInterval?,
        targetProgress: Double, startedAt: CFTimeInterval, engineElapsedMilliseconds: Double, baselineContext: String) {
        isPreparing = false
        if shouldResumeAfterSeek {
            if usesNativePlaybackSurfaceController {
                isUserSeeking = false
                isBuffering = false
                clearPendingUserSeekRevealTarget()
                engine.setTemporaryAudioSuppressed(false)
            } else {
                isBuffering = true
                loadingProgressStore.setLoadingProgress(max(loadingProgress, 0.86))
                playbackPhase = .seeking
            }
            shouldResumePlaybackAfterUserScrub = false
            resumePlaybackAfterUserSeek()
        } else {
            #if DEBUG
                if clearPendingReveal {
                    engine.debugRecoveryEvent("uiReveal", fields: ["reason": "pausedSeekOverlayRemoved"])
                }
            #endif
            if isUserSeeking { isUserSeeking = false }
            isBuffering = false
            if clearPendingReveal { shouldResumePlaybackAfterUserScrub = false }
            wantsAutoplay = false
            isPlaying = false
            playbackPhase = .paused
            clearPendingUserSeekRevealTarget()
            refreshPlaybackState()
            if let appliedTime {
                pendingPausedSeekRecoveryMetric = PendingSeekRecoveryMetric(
                    reason: seekReason, targetTime: appliedTime, targetProgress: targetProgress, startedAt: startedAt,
                    engineElapsedMilliseconds: engineElapsedMilliseconds, baselineContext: baselineContext)
            }
            engine.setTemporaryAudioSuppressed(false)
        }
    }
    func seekAfterUserScrub(to progress: Double) {
        guard !isTerminated, engine.hasMedia else { return }
        markUserSeekIntent()
        cancelSeekRecoveryTracking()
        let initialSnapshot = engine.snapshot(durationHint: durationHint)
        let shouldResumeAfterSeek =
            shouldResumePlaybackAfterUserScrub || wantsAutoplay || isPlaying || initialSnapshot.isPlaying
        shouldResumePlaybackAfterUserScrub = shouldResumeAfterSeek
        wantsAutoplay = false
        scrubSeekGeneration &+= 1
        let generation = scrubSeekGeneration
        let targetProgress = min(max(progress, 0), 1)
        let userSeekStart = CACurrentMediaTime()
        let resolvedDuration =
            duration ?? durationHint ?? playbackClock.duration ?? engine.snapshot(durationHint: durationHint).duration
            ?? 0
        let optimisticTargetTime = resolvedDuration > 0 ? targetProgress * resolvedDuration : nil
        let recoveryBaselineContext = recoveryBaseline(snapshot: initialSnapshot, targetTime: optimisticTargetTime,
            mode: shouldResumeAfterSeek ? "seekPlaying" : "seekPaused").diagnosticText
        let signpostState = PlayerMetricsLog.beginSignpostedInterval(
            "PlayerSeek", message: "mode=scrub target=\(String(format: "%.3f", targetProgress))")
        isUserSeeking = true
        isBuffering = true
        loadingProgressStore.setLoadingProgress(hasPresentedPlayback ? 0.22 : max(loadingProgress, 0.78))
        playbackPhase = .seeking
        engine.pauseForUserScrub()
        engine.setTemporaryAudioSuppressed(true)
        rescheduleTimeObserverIfNeeded(force: true)
        scheduleCommittedScrubSeekTask(
            isSliderCommit: false, targetProgress: targetProgress, resolvedDuration: resolvedDuration,
            optimisticTargetTime: optimisticTargetTime, shouldResumeAfterSeek: shouldResumeAfterSeek,
            recoveryBaselineContext: recoveryBaselineContext, userSeekStart: userSeekStart, generation: generation,
            signpostState: signpostState)
    }
    func beginUserScrubInteraction(source: PlayerScrubInteractionSource = .nativeProgress) {
        #if DEBUG
            debugManualPauseStartedAt = nil
        #endif
        guard !isTerminated else { return }
        cancelUserSeekRevealDeadline(reason: "newScrub")
        guard engine.hasMedia else { return }
        markUserSeekIntent()
        guard hasPresentedPlayback else { return }
        // A new drag can arrive while an earlier commit is still seeking. Its
        // temporary pause is not a new user pause; retain the original intent.
        let continuingSeekWantsPlayback = isUserSeeking && shouldResumePlaybackAfterUserScrub
        shouldResumePlaybackAfterUserScrub =
            continuingSeekWantsPlayback || wantsAutoplay || isPlaying || playbackPhase == .playing
        if activeUserScrubSource == nil {
            activeUserScrubSource = source
            activeUserScrubStartedAt = CACurrentMediaTime()
            recordScrubInteraction(source: source, result: "begin", progress: playbackClock.progress)
        }
        wantsAutoplay = false
        if !isUserSeeking { isUserSeeking = true }
        isPlaying = false
        isBuffering = true
        loadingProgressStore.setLoadingProgress(max(loadingProgress, 0.22))
        playbackPhase = .seeking
        engine.pauseForUserScrub()
        engine.setTemporaryAudioSuppressed(true)
    }
    var shouldHoldSeekSnapshotAtInteractionStart: Bool { activeUserScrubSource == .pinnedProgress }
    func cancelUserScrubInteraction() {
        guard !isTerminated else { return }
        guard isUserSeeking else {
            clearActiveUserScrubInteraction()
            shouldResumePlaybackAfterUserScrub = false
            return }
        let shouldResume = shouldResumePlaybackAfterUserScrub
        let scrubSource = activeUserScrubSource
        let scrubElapsed = activeUserScrubStartedAt.map { PlayerMetricsLog.elapsedMilliseconds(since: $0) }
        cancelScrubSeekTasks(resetUserSeeking: false)
        cancelDeferredBufferingIndicator()
        cancelSeekRecoveryTracking()
        playbackRecoveryWatchdogTask?.cancel()
        playbackRecoveryWatchdogTask = nil
        isUserSeeking = false
        isBuffering = false
        shouldResumePlaybackAfterUserScrub = false
        clearActiveUserScrubInteraction()
        engine.setTemporaryAudioSuppressed(false)
        if let scrubSource {
            recordScrubInteraction(source: scrubSource, result: "cancel", elapsedMilliseconds: scrubElapsed)
        }
        if shouldResume {
            resumePlaybackAfterUserSeek()
        } else {
            wantsAutoplay = false
            isPlaying = false
            playbackPhase = .paused
            refreshPlaybackState()
            invalidatePictureInPicturePlaybackState()
        }
        syncRemotePlaybackControls()
        rescheduleTimeObserverIfNeeded(force: true)
    }
    func seek(by interval: TimeInterval) {
        guard !isTerminated else { return }
        guard engine.hasMedia else { return }
        markUserSeekIntent()
        let signpostState = PlayerMetricsLog.beginSignpostedInterval(
            "PlayerSeek", message: "mode=step delta=\(String(format: "%.2f", interval))")
        let userSeekStart = CACurrentMediaTime()
        let baselineSnapshot = engine.recoveryBufferSnapshot()
        let baselineDuration = duration ?? durationHint ?? baselineSnapshot?.duration
        let requestedTarget = currentTime + interval
        let recoveryBaselineContext = recoveryBaseline(snapshot: baselineSnapshot, targetTime: requestedTarget.isFinite
                ? max(0, min(requestedTarget, baselineDuration ?? requestedTarget)) : nil,
            mode: wantsAutoplay || isPlaying || baselineSnapshot?.isPlaying == true ? "seekPlaying" : "seekPaused"
        ).diagnosticText
        var signpostMessage = "mode=step pending"
        defer { PlayerMetricsLog.endSignpostedInterval("PlayerSeek", signpostState, message: signpostMessage) }
        if let time = engine.seek(by: interval, from: currentTime, duration: duration ?? durationHint) {
            updatePlaybackTime(time, force: true, countsAsNaturalPlayback: false)
            let reason = interval < 0 ? "step-back" : "step-forward"
            beginSeekRecoveryTracking(reason: reason, targetTime: time, targetProgress: nil, startedAt: userSeekStart,
                engineElapsedMilliseconds: nil, baselineContext: recoveryBaselineContext)
            recordSeekTransition(reason: reason, targetTime: time, targetProgress: nil,
                totalElapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: userSeekStart),
                engineElapsedMilliseconds: nil, baselineContext: recoveryBaselineContext)
            signpostMessage =
                "mode=step delta=\(String(format: "%.2f", interval)) applied=\(String(format: "%.2f", time))"
        } else { signpostMessage = "mode=step delta=\(String(format: "%.2f", interval)) skipped" }
        invalidatePictureInPicturePlaybackState()
    }
    func setPlaybackRate(_ rate: BiliPlaybackRate) {
        guard !isTerminated else { return }
        guard playbackRate != rate else { return }
        playbackRate = rate
        engine.setPlaybackRate(rate.rawValue)
        syncRemotePlaybackControls()
        rescheduleTimeObserverIfNeeded()
        invalidatePictureInPicturePlaybackState()
    }
    func setTemporaryPlaybackRate(_ rate: BiliPlaybackRate) {
        guard !isTerminated else { return }
        engine.setTemporaryPlaybackRate(rate.rawValue)
        if playbackRate != rate { playbackRate = rate }
    }
    func setTemporaryPlaybackRate(_ rawRate: Double) {
        guard !isTerminated else { return }
        engine.setTemporaryPlaybackRate(rawRate)
        if let matched = BiliPlaybackRate(rawValue: rawRate), playbackRate != matched { playbackRate = matched }
    }
    func recordSpeedBoostMetric(_ message: String) {
        PlayerMetricsLog.signpostEvent("PlayerSpeedBoost", message: message)
        PlayerMetricsLog.record(.speedBoost, metricsID: metricsID, title: title, message: message)
    }
    func setVolume(_ value: Float) {
        guard !isTerminated else { return }
        let normalizedVolume = min(max(value, 0), 1)
        volume = normalizedVolume
        engine.setVolume(normalizedVolume)
        if normalizedVolume > 0, isMuted {
            isMuted = false
            engine.setMuted(false)
        }
        invalidatePictureInPicturePlaybackState()
    }
    func setMuted(_ muted: Bool) {
        guard !isTerminated else { return }
        isMuted = muted
        engine.setMuted(muted)
        invalidatePictureInPicturePlaybackState()
    }
    private func silenceAudioForNavigationIfNeeded() {
        if navigationAudioSuspension == nil {
            let snapshot = engine.snapshot(durationHint: durationHint)
            let resumeTime = max(snapshot.currentTime ?? 0, currentTime)
            navigationAudioSuspension = NavigationAudioSuspension(volume: engine.volume, isMuted: engine.isMuted,
                resumeTime: resumeTime.isFinite ? max(resumeTime, 0) : 0,
                shouldResumePlayback: wantsAutoplay || isPlaying || snapshot.isPlaying)
        }
        engine.setTemporaryAudioSuppressed(true)
    }
    private func performTrackedStartupResumeSeek(
        seekTarget: TimeInterval, reportedTarget: TimeInterval, reason: String, logsInfo: Bool) -> String? {
        let seekStart = CACurrentMediaTime()
        guard let time = engine.seek(toTime: seekTarget) else { return nil }
        let seekElapsed = PlayerMetricsLog.elapsedMilliseconds(since: seekStart)
        updatePlaybackTime(time, force: true, countsAsNaturalPlayback: false)
        beginStartupResumeRecoveryTracking(
            reason: reason, targetTime: reportedTarget, appliedTime: time, startedAt: seekStart,
            engineElapsedMilliseconds: seekElapsed)
        if logsInfo {
            PlayerMetricsLog.logger.info(
                "startupResumeSeek id=\(self.metricsID, privacy: .public) reason=\(reason, privacy: .public) target=\(reportedTarget, format: .fixed(precision: 2), privacy: .public) applied=\(time, format: .fixed(precision: 2), privacy: .public) engineMs=\(seekElapsed, format: .fixed(precision: 1), privacy: .public)"
            )
        }
        PlayerMetricsLog.record(.resumeDecision, metricsID: metricsID, title: title, message:
                "player applied reason=\(reason) target=\(String(format: "%.2fs", reportedTarget)) applied=\(String(format: "%.2fs", time)) engine=\(String(format: "%.0fms", seekElapsed))"
        )
        return "reason=\(reason) applied=\(String(format: "%.2f", time)) engine=\(String(format: "%.1f", seekElapsed))ms"
    }
    @discardableResult func applyPendingStartupResumeIfPossible() -> Bool {
        guard let pendingResume = pendingStartupResume, engine.hasMedia, canActivatePlayback() else { return false }
        let signpostState = PlayerMetricsLog.beginSignpostedInterval("PlayerStartupResume",
            message: "reason=\(pendingResume.reason) target=\(String(format: "%.2f", pendingResume.time))")
        var signpostMessage = "reason=\(pendingResume.reason) pending"
        defer { PlayerMetricsLog.endSignpostedInterval("PlayerStartupResume", signpostState, message: signpostMessage) }
        let currentPlaybackTime = max(engine.snapshot(durationHint: durationHint).currentTime ?? 0, currentTime)
        guard pendingResume.time > currentPlaybackTime + forcedPlaybackTimeGuardTolerance
                || currentPlaybackTime <= forcedPlaybackTimeGuardTolerance else {
            PlayerMetricsLog.record(.resumeDecision, metricsID: metricsID, title: title, message:
                    "player skipped reason=\(pendingResume.reason) target=\(String(format: "%.2fs", pendingResume.time)) current=\(String(format: "%.2fs", currentPlaybackTime))"
            )
            self.pendingStartupResume = nil
            signpostMessage =
                "reason=\(pendingResume.reason) skipped current=\(String(format: "%.2f", currentPlaybackTime))"
            return false
        }
        guard let appliedSignpost = performTrackedStartupResumeSeek(
                seekTarget: pendingResume.time, reportedTarget: pendingResume.time, reason: pendingResume.reason,
                logsInfo: true) else {
            signpostMessage = "reason=\(pendingResume.reason) failed no-seek"
            return false
        }
        self.pendingStartupResume = nil
        signpostMessage = appliedSignpost
        if wantsAutoplay {
            resumePreparedPlaybackAfterSeek()
        } else {
            refreshPlaybackState()
            invalidatePictureInPicturePlaybackState()
        }
        return true
    }
    private func resumePreparedPlaybackAfterSeek() {
        guard !isTerminated else { return }
        guard engine.hasMedia else { return }
        guard canActivatePlayback() else { return }
        wantsAutoplay = true
        isPreparing = false
        isPlaying = true
        if hasPresentedPlayback {
            playbackPhase = isBuffering ? .buffering : .playing
        } else {
            isBuffering = true
            loadingProgressStore.setLoadingProgress(max(loadingProgress, 0.78))
            playbackPhase = .waitingForFirstFrame
        }
        engine.recoverSurfaceForSeekResume()
        refreshSurfaceLayout()
        engine.play()
        engine.setPlaybackRate(playbackRate.rawValue)
        refreshPlaybackState()
        invalidatePictureInPicturePlaybackState()
        if !hasPresentedPlayback {
            schedulePlaybackRecoveryWatchdog(reason: .firstFrame)
        } else if isBuffering { schedulePlaybackRecoveryWatchdog(reason: .stall) }
    }
    private func cancelStartupResumeCorrectionAfterUserSeek() {
        deferredStartupResumeTask?.cancel()
        deferredStartupResumeTask = nil
        cancelStartupResumeRetryTask()
        cancelStartupResumeRecoveryTracking()
        if resumeTime > 0.25 { didApplyResumeTime = true }
    }
    private func beginStartupResumeRecoveryTracking(
        reason: String, targetTime: TimeInterval, appliedTime: TimeInterval, startedAt: CFTimeInterval,
        engineElapsedMilliseconds: Double?) {
        guard targetTime > 0.25 else { return }
        cancelStartupResumeRecoveryTracking()
        let metric = PendingStartupResumeRecoveryMetric(
            reason: reason, targetTime: targetTime, appliedTime: appliedTime, startedAt: startedAt,
            engineElapsedMilliseconds: engineElapsedMilliseconds)
        pendingResumeRecoveryMetric = metric
        let baselineSurfaceGeneration = surfaceAttachmentGeneration
        resumeRecoveryWatchdogTask = Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: self.resumeRecoveryWatchdogDelayNanoseconds)
            guard !Task.isCancelled, !self.isTerminated, let pending = self.pendingResumeRecoveryMetric,
                pending.id == metric.id, self.hasCurrentSurface(generation: baselineSurfaceGeneration) else { return }
            let snapshot = self.engine.snapshot(durationHint: self.durationHint)
            if let snapshotTime = snapshot.currentTime, snapshot.isPlaying || self.hasPresentedPlayback,
                self.isStartupResumeRecoveryMatch(currentTime: snapshotTime, pending: pending) {
                self.finishStartupResumeRecoveryMetric(
                    pending, recovered: true, currentTime: snapshotTime, source: "watchdog")
                return }
            self.finishStartupResumeRecoveryMetric(
                pending, recovered: false, currentTime: snapshot.currentTime ?? self.currentTime, source: "watchdog")
        }
    }
    func recordStartupResumeRecoveryIfNeeded(currentTime: TimeInterval, source: String) {
        guard let pending = pendingResumeRecoveryMetric else { return }
        guard isStartupResumeRecoveryMatch(currentTime: currentTime, pending: pending) else { return }
        finishStartupResumeRecoveryMetric(pending, recovered: true, currentTime: currentTime, source: source)
    }
    private func finishStartupResumeRecoveryMetric(
        _ pending: PendingStartupResumeRecoveryMetric, recovered: Bool, currentTime: TimeInterval, source: String) {
        guard pendingResumeRecoveryMetric?.id == pending.id else { return }
        resumeRecoveryWatchdogTask?.cancel()
        resumeRecoveryWatchdogTask = nil
        pendingResumeRecoveryMetric = nil
        PlayerMetricsLog.record(.resumeRecovery, metricsID: metricsID, title: title,
            message: startupResumeRecoveryMessage(
                reason: pending.reason, targetTime: pending.targetTime, appliedTime: pending.appliedTime,
                elapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: pending.startedAt),
                engineElapsedMilliseconds: pending.engineElapsedMilliseconds, currentTime: currentTime,
                recovered: recovered, source: source))
    }
    private func startupResumeRecoveryMessage(
        reason: String, targetTime: TimeInterval, appliedTime: TimeInterval, elapsedMilliseconds: Double,
        engineElapsedMilliseconds: Double?, currentTime: TimeInterval, recovered: Bool, source: String) -> String {
        var parts = [reason, "recovered=\(recovered)"]
        parts.append("target=\(String(format: "%.2fs", targetTime))")
        parts.append("applied=\(String(format: "%.2fs", appliedTime))")
        parts.append("current=\(String(format: "%.2fs", currentTime))")
        parts.append("total=\(String(format: "%.0fms", elapsedMilliseconds))")
        if let engineElapsedMilliseconds {
            parts.append("engine=\(String(format: "%.0fms", engineElapsedMilliseconds))")
        }
        parts.append("source=\(source)")
        return parts.joined(separator: " ")
    }
    private func isStartupResumeRecoveryMatch(currentTime: TimeInterval, pending: PendingStartupResumeRecoveryMetric)
        -> Bool {
        let targetTime = pending.targetTime
        let toleranceBefore = max(0.9, min(targetTime * 0.03, 1.8))
        let toleranceAfter = max(4.0, min(targetTime * 0.12, 10.0))
        return currentTime >= max(targetTime - toleranceBefore, 0) && currentTime <= targetTime + toleranceAfter
    }
    func cancelStartupResumeRecoveryTracking() {
        resumeRecoveryWatchdogTask?.cancel()
        resumeRecoveryWatchdogTask = nil
        pendingResumeRecoveryMetric = nil
    }
    func applyResumeTimeIfNeeded() {
        guard !didApplyResumeTime, resumeTime > 0.25 else { return }
        didApplyResumeTime = true
        let milliseconds = Int32(min(resumeTime * 1000, Double(Int32.max)))
        let generation = mediaPreparationGeneration
        let baselineSurfaceGeneration = surfaceAttachmentGeneration
        let signpostState = PlayerMetricsLog.beginSignpostedInterval(
            "PlayerStartupResume", message: "reason=deferredStartup target=\(String(format: "%.2f", resumeTime))")
        deferredStartupResumeTask?.cancel()
        deferredStartupResumeTask = Task { @MainActor [weak self] in
            guard let self else {
                PlayerMetricsLog.endSignpostedInterval(
                    "PlayerStartupResume", signpostState, message: "reason=deferredStartup cancelled")
                return }
            var signpostMessage = "reason=deferredStartup waiting"
            defer {
                if self.mediaPreparationGeneration == generation { self.deferredStartupResumeTask = nil }
                PlayerMetricsLog.endSignpostedInterval("PlayerStartupResume", signpostState, message: signpostMessage)
            }
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard !Task.isCancelled, !self.isTerminated, self.mediaPreparationGeneration == generation,
                self.hasCurrentSurface(generation: baselineSurfaceGeneration),
                ActivePlaybackCoordinator.shared.isActive(self) else {
                signpostMessage = "reason=deferredStartup cancelled"
                return }
            signpostMessage = self.performTrackedStartupResumeSeek(
                    seekTarget: TimeInterval(milliseconds) / 1000, reportedTarget: self.resumeTime,
                    reason: "deferredStartup", logsInfo: false) ?? "reason=deferredStartup failed no-seek"
            if self.wantsAutoplay, self.canActivatePlayback(generation: baselineSurfaceGeneration) {
                self.engine.play()
                self.engine.setPlaybackRate(self.playbackRate.rawValue)
            }
        }
    }
    func applyImmediateResumeTimeIfNeeded() {
        guard !didApplyResumeTime, resumeTime > 0.25 else { return }
        didApplyResumeTime = true
        seekToStartupResumeTime(reason: "prepareReturned")
        scheduleImmediateResumeCorrectionIfNeeded()
    }
    func scheduleImmediateResumeCorrectionIfNeeded() {
        guard startupResumePolicy == .immediate, resumeTime > 0.25, lastUserSeekAt == nil else { return }
        cancelStartupResumeRetryTask()
        let targetTime = resumeTime
        let retryGeneration = advanceStartupResumeRetryGeneration()
        startupResumeRetryTask = Task { @MainActor [weak self] in
            for delay: UInt64 in [90_000_000, 180_000_000, 320_000_000, 520_000_000, 850_000_000] {
                try? await Task.sleep(nanoseconds: delay)
                guard let self, !Task.isCancelled, !self.isTerminated,
                    self.startupResumeRetryGeneration == retryGeneration, self.canActivatePlayback() else { return }
                let currentPlaybackTime = max(
                    self.engine.snapshot(durationHint: self.durationHint).currentTime ?? 0, self.currentTime)
                if self.hasReachedStartupResumeTarget(currentPlaybackTime, targetTime: targetTime) {
                    self.recordStartupResumeRecoveryIfNeeded(currentTime: currentPlaybackTime, source: "retry")
                    PlayerMetricsLog.record(.resumeDecision, metricsID: self.metricsID, title: self.title, message:
                            "player verified reason=retry target=\(String(format: "%.2fs", targetTime)) current=\(String(format: "%.2fs", currentPlaybackTime))"
                    )
                    self.clearStartupResumeRetryTaskIfCurrent(retryGeneration)
                    return }
                self.seekToStartupResumeTime(reason: "retry")
                if self.wantsAutoplay, self.canActivatePlayback() {
                    self.engine.play()
                    self.engine.setPlaybackRate(self.playbackRate.rawValue)
                }
            }
            self?.clearStartupResumeRetryTaskIfCurrent(retryGeneration)
        }
    }
    @discardableResult private func seekToStartupResumeTime(reason: String) -> Bool {
        guard resumeTime > 0.25, engine.hasMedia, canActivatePlayback() else { return false }
        let currentPlaybackTime = max(engine.snapshot(durationHint: durationHint).currentTime ?? 0, currentTime)
        guard !hasReachedStartupResumeTarget(currentPlaybackTime, targetTime: resumeTime) else {
            PlayerMetricsLog.record(.resumeDecision, metricsID: metricsID, title: title, message:
                    "player skipped reason=\(reason) target=\(String(format: "%.2fs", resumeTime)) current=\(String(format: "%.2fs", currentPlaybackTime))"
            )
            return false
        }
        let signpostState = PlayerMetricsLog.beginSignpostedInterval(
            "PlayerStartupResume", message: "reason=\(reason) target=\(String(format: "%.2f", resumeTime))")
        var signpostMessage = "reason=\(reason) pending"
        defer { PlayerMetricsLog.endSignpostedInterval("PlayerStartupResume", signpostState, message: signpostMessage) }
        guard let appliedSignpost = performTrackedStartupResumeSeek(
                seekTarget: resumeTime, reportedTarget: resumeTime, reason: reason, logsInfo: true) else {
            signpostMessage = "reason=\(reason) failed no-seek"
            return false
        }
        signpostMessage = appliedSignpost
        return true
    }
    private func hasReachedStartupResumeTarget(_ currentPlaybackTime: TimeInterval, targetTime: TimeInterval) -> Bool {
        currentPlaybackTime.isFinite
            && currentPlaybackTime >= max(targetTime - startupResumeVerificationToleranceBefore, 0)
    }
    func installForcedPlaybackTimeGuard(for time: TimeInterval) {
        guard time > forcedPlaybackTimeGuardTolerance else {
            forcedPlaybackTimeGuard = nil
            return }
        forcedPlaybackTimeGuard = ForcedPlaybackTimeGuard(
            targetTime: time, expiresAt: CACurrentMediaTime() + forcedPlaybackTimeGuardDuration)
    }
    func shouldIgnoreStalePlaybackTimeAfterForcedSeek(_ time: TimeInterval) -> Bool {
        guard let guardState = forcedPlaybackTimeGuard else { return false }
        guard CACurrentMediaTime() <= guardState.expiresAt else {
            forcedPlaybackTimeGuard = nil
            return false
        }
        let lowerBound = forcedPlaybackGuardLowerBound(for: guardState.targetTime)
        let upperBound = forcedPlaybackGuardUpperBound(for: guardState.targetTime)
        if isForcedPlaybackTimeSettled(time, for: guardState.targetTime) {
            forcedPlaybackTimeGuard = nil
            return false
        }
        guard currentTime >= lowerBound, currentTime <= upperBound else { return false }
        guard time < lowerBound || time > upperBound else { return false }
        PlayerMetricsLog.logger.info(
            "ignoredStalePlaybackTimeAfterSeek id=\(self.metricsID, privacy: .public) target=\(guardState.targetTime, format: .fixed(precision: 2), privacy: .public) current=\(self.currentTime, format: .fixed(precision: 2), privacy: .public) candidate=\(time, format: .fixed(precision: 2), privacy: .public)"
        )
        return true
    }
    func clearForcedPlaybackTimeGuardIfSatisfied(by time: TimeInterval) {
        guard let guardState = forcedPlaybackTimeGuard else { return }
        if isForcedPlaybackTimeSettled(time, for: guardState.targetTime) || CACurrentMediaTime() > guardState.expiresAt
        { forcedPlaybackTimeGuard = nil }
    }
    private func isForcedPlaybackTimeSettled(_ time: TimeInterval, for targetTime: TimeInterval) -> Bool {
        let lowerBound = forcedPlaybackGuardLowerBound(for: targetTime)
        let upperBound = forcedPlaybackGuardUpperBound(for: targetTime)
        if let displayDuration, targetTime >= max(displayDuration - 0.35, 0) {
            return time >= lowerBound && time <= upperBound
        }
        return time >= targetTime + forcedPlaybackTimeSettleAdvance && time <= upperBound
    }
    private func forcedPlaybackGuardLowerBound(for targetTime: TimeInterval) -> TimeInterval {
        max(targetTime - forcedPlaybackTimeRollbackTolerance, 0)
    }
    private func forcedPlaybackGuardUpperBound(for targetTime: TimeInterval) -> TimeInterval {
        targetTime + forcedPlaybackTimeForwardJumpTolerance
    }
    func shouldIgnoreStartupPlaybackTimeOutlier(_ time: TimeInterval) -> Bool {
        guard resumeTime < 10, !didApplyResumeTime, currentTime < 2, time - currentTime > 8,
            PlayerMetricsLog.elapsedMilliseconds(since: metricsStartTime) < 15_000,
            ignoredStartupPlaybackTimeOutliers < 24 else { return false }
        ignoredStartupPlaybackTimeOutliers += 1
        PlayerMetricsLog.logger.info(
            "ignoredStartupPlaybackTimeOutlier id=\(self.metricsID, privacy: .public) current=\(self.currentTime, format: .fixed(precision: 2), privacy: .public) candidate=\(time, format: .fixed(precision: 2), privacy: .public)"
        )
        return true
    }
    @discardableResult func clearUserSeekOverlayAfterPlaybackStartsIfNeeded(snapshot: PlayerPlaybackSnapshot)
        -> Bool {
        guard isUserSeeking, wantsAutoplay, snapshot.isPlaying, !shouldResumePlaybackAfterUserScrub else {
            cancelUserSeekRevealDeadline(reason: "playbackGate")
            #if DEBUG
                if isUserSeeking {
                    debugSeekRevealFields = [
                        "wantsAutoplay": String(wantsAutoplay), "snapshotPlayingFromRate": String(snapshot.isPlaying),
                        "resumeAfterScrubPending": String(shouldResumePlaybackAfterUserScrub), ]
                    debugRecordSeekRevealDecision("blocked", reason: "playbackGate")
                }
            #endif
            return !isUserSeeking
        }
        if pendingUserSeekRevealTargetTime != nil {
            guard hasSettledPendingUserSeekReveal(snapshot: snapshot) else { return false }
        } else if let pending = pendingSeekRecoveryMetric {
            guard isSeekRecoveryFrameReadyForReveal(pending: pending, snapshot: snapshot) else { return false }
        }
        if let pending = pendingSeekRecoveryMetric {
            finishSeekRecoveryMetric(pending, recovered: true,
                currentTime: snapshot.renderedVideoTime ?? snapshot.currentTime ?? pending.targetTime ?? currentTime,
                source: "seekReveal")
        }
        #if DEBUG
            engine.debugRecoveryEvent("uiRevealTiming", fields: debugSeekRevealTiming.fields)
            engine.debugRecoveryEvent("uiReveal",
                fields: ["reason": "overlayRemoved", "observation": "seekStateClearedNotDisplayPresentation"])
        #endif
        isUserSeeking = false
        isBuffering = false
        shouldResumePlaybackAfterUserScrub = false
        clearPendingUserSeekRevealTarget()
        playbackRecoveryWatchdogTask?.cancel()
        playbackRecoveryWatchdogTask = nil
        return true
    }
    func finishUserSeekVisualReveal() {
        guard !isTerminated, !isUserSeeking else { return }
        engine.setTemporaryAudioSuppressed(false)
    }
    private func markUserSeekIntent() {
        pendingPausedSeekRecoveryMetric = nil
        manualResumeRecoveryTiming = nil
        lastUserSeekAt = Date()
        cancelStartupResumeCorrectionAfterUserSeek()
    }
    private func startPausedSeekRecoveryForPlaybackIfNeeded() {
        guard engine.hasMedia, let paused = pendingPausedSeekRecoveryMetric else { return }
        pendingPausedSeekRecoveryMetric = nil
        // Paused time is not stalled playback. Start a full recovery budget only
        // when playback is actually requested, retaining the target/frame guards.
        beginSeekRecoveryTracking(reason: "\(paused.reason)-paused-resume", targetTime: paused.targetTime,
            targetProgress: paused.targetProgress, startedAt: CACurrentMediaTime(), engineElapsedMilliseconds: nil,
            baselineContext: paused.baselineContext)
    }
    private func beginSeekRecoveryTracking(
        reason: String, targetTime: TimeInterval?, targetProgress: Double?, startedAt: CFTimeInterval,
        engineElapsedMilliseconds: Double?, baselineContext: String? = nil) {
        guard wantsAutoplay || isPlaying || isUserSeeking else { return }
        seekRecoveryWatchdogTask?.cancel()
        let metric = PendingSeekRecoveryMetric(
            reason: reason, targetTime: targetTime, targetProgress: targetProgress, startedAt: startedAt,
            engineElapsedMilliseconds: engineElapsedMilliseconds, baselineContext: baselineContext)
        pendingSeekRecoveryMetric = metric
        lastSeekBufferReadyMetricID = nil
        let baselineSurfaceGeneration = surfaceAttachmentGeneration
        seekRecoveryWatchdogTask = Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: self.seekRecoveryWatchdogDelayNanoseconds)
            guard !Task.isCancelled, !self.isTerminated, let pending = self.pendingSeekRecoveryMetric,
                pending.id == metric.id, self.hasCurrentSurface(generation: baselineSurfaceGeneration) else { return }
            let snapshot = self.engine.snapshot(durationHint: self.durationHint)
            if let snapshotTime = snapshot.currentTime, snapshot.isPlaying,
                self.hasVerifiedSeekRecoveryForPlayback(pending: pending, snapshot: snapshot, currentTime: snapshotTime)
            {
                self.finishSeekRecoveryMetric(
                    pending, recovered: true, currentTime: snapshot.renderedVideoTime ?? snapshotTime,
                    source: "watchdog")
                return }
            if self.retryStalledSeekIfNeeded(
                pending: pending, snapshot: snapshot, baselineSurfaceGeneration: baselineSurfaceGeneration)
            { return }
            if self.rebuildStalledSeekIfNeeded(
                pending: pending, snapshot: snapshot, baselineSurfaceGeneration: baselineSurfaceGeneration)
            { return }
            self.finishSeekRecoveryMetric(
                pending, recovered: false, currentTime: snapshot.currentTime ?? self.currentTime, source: "watchdog")
        }
    }
    private func recordSeekTransition(
        reason: String, targetTime: TimeInterval?, targetProgress: Double?, totalElapsedMilliseconds: Double,
        engineElapsedMilliseconds: Double?, baselineContext: String? = nil) {
        PlayerMetricsLog.record(.seek, metricsID: metricsID, title: title,
            message: seekTransitionMessage(reason: reason, targetTime: targetTime, targetProgress: targetProgress,
                totalElapsedMilliseconds: totalElapsedMilliseconds,
                engineElapsedMilliseconds: engineElapsedMilliseconds, baselineContext: baselineContext))
    }
    func recordSeekRecoveryIfNeeded(currentTime: TimeInterval, source: String) {
        guard let pending = pendingSeekRecoveryMetric else { return }
        let snapshot = engine.snapshot(durationHint: durationHint)
        guard hasVerifiedSeekRecoveryForPlayback(pending: pending, snapshot: snapshot, currentTime: currentTime) else {
            return }
        finishSeekRecoveryMetric(
            pending, recovered: true, currentTime: snapshot.renderedVideoTime ?? currentTime, source: source)
    }
    private func hasVerifiedSeekRecoveryForPlayback(
        pending: PendingSeekRecoveryMetric, snapshot: PlayerPlaybackSnapshot, currentTime: TimeInterval) -> Bool {
        guard isSeekRecoveryMatch(currentTime: currentTime, pending: pending) else { return false }
        if hasStableSeekRecoveryFrameForReveal(pending: pending, snapshot: snapshot) { return true }
        guard usesNativePlaybackSurfaceController, snapshot.isPlaying else { return false }
        guard let targetTime = pending.targetTime else { return true }
        if currentTime > targetTime + 0.15 { return true }
        if let resolvedDuration = snapshot.duration ?? duration ?? durationHint,
            targetTime >= max(resolvedDuration - 0.35, 0), currentTime >= max(targetTime - 0.08, 0)
        { return true }
        return false
    }
    private func finishSeekRecoveryMetric(
        _ pending: PendingSeekRecoveryMetric, recovered: Bool, currentTime: TimeInterval, source: String) {
        guard pendingSeekRecoveryMetric?.id == pending.id else { return }
        seekRecoveryWatchdogTask?.cancel()
        seekRecoveryWatchdogTask = nil
        pendingSeekRecoveryMetric = nil
        lastSeekBufferReadyMetricID = nil
        PlayerMetricsLog.record(.seekRecovery, metricsID: metricsID, title: title, message: seekRecoveryMessage(
                reason: pending.reason, targetTime: pending.targetTime, targetProgress: pending.targetProgress,
                elapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: pending.startedAt),
                engineElapsedMilliseconds: pending.engineElapsedMilliseconds, currentTime: currentTime,
                recovered: recovered, source: source, baselineContext: pending.baselineContext))
    }
    private func retryStalledSeekIfNeeded(
        pending: PendingSeekRecoveryMetric, snapshot: PlayerPlaybackSnapshot, baselineSurfaceGeneration: Int) -> Bool {
        guard !pending.reason.contains("-recovery"), wantsAutoplay, errorMessage == nil, engine.hasMedia,
            hasCurrentSurface(generation: baselineSurfaceGeneration),
            canActivatePlayback(generation: baselineSurfaceGeneration) else { return false }
        let recoveryStart = CACurrentMediaTime()
        let resolvedTargetTime = pending.targetTime ?? snapshot.currentTime ?? (currentTime > 0 ? currentTime : nil)
        playbackPhase = .recovering
        isPreparing = false
        isBuffering = true
        loadingProgressStore.setLoadingProgress(max(loadingProgress, 0.28))
        engine.recoverSurface()
        refreshSurfaceLayout()
        var appliedTargetTime = resolvedTargetTime
        if let resolvedTargetTime, let seekTime = engine.seek(toTime: resolvedTargetTime) {
            appliedTargetTime = seekTime
            _ = updatePlaybackTime(seekTime, force: true, countsAsNaturalPlayback: false)
        }
        engine.play()
        engine.setPlaybackRate(playbackRate.rawValue)
        schedulePlaybackRecoveryWatchdog(reason: .stall)
        let recoveryReason = "\(pending.reason)-recovery"
        let recoveryElapsedMilliseconds = PlayerMetricsLog.elapsedMilliseconds(since: recoveryStart)
        recordSeekTransition(
            reason: recoveryReason, targetTime: appliedTargetTime, targetProgress: pending.targetProgress,
            totalElapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: pending.startedAt),
            engineElapsedMilliseconds: recoveryElapsedMilliseconds, baselineContext: pending.baselineContext)
        beginSeekRecoveryTracking(
            reason: recoveryReason, targetTime: appliedTargetTime, targetProgress: pending.targetProgress,
            startedAt: recoveryStart, engineElapsedMilliseconds: recoveryElapsedMilliseconds,
            baselineContext: pending.baselineContext)
        return true
    }
    private func rebuildStalledSeekIfNeeded(
        pending: PendingSeekRecoveryMetric, snapshot: PlayerPlaybackSnapshot, baselineSurfaceGeneration: Int) -> Bool {
        guard pending.reason.contains("-recovery"), !pending.reason.contains("-rebuild"), wantsAutoplay,
            errorMessage == nil, mediaPreparationTask == nil, hasCurrentSurface(generation: baselineSurfaceGeneration),
            canActivatePlayback(generation: baselineSurfaceGeneration), ActivePlaybackCoordinator.shared.isActive(self)
        else { return false }
        let rebuildStart = CACurrentMediaTime()
        let resolvedTargetTime = pending.targetTime ?? snapshot.currentTime ?? (currentTime > 0 ? currentTime : nil)
        let preparationSource = seekRecoveryPreparationSource(targetTime: resolvedTargetTime)
        playbackPhase = .recovering
        isPreparing = true
        isBuffering = true
        loadingProgressStore.setLoadingProgress(max(loadingProgress, 0.18))
        pendingEngineFirstFrameTime = nil
        if let resolvedTargetTime {
            _ = updatePlaybackTime(resolvedTargetTime, force: true, countsAsNaturalPlayback: false)
        }
        PlayerMetricsLog.record(.playbackRecovery, metricsID: metricsID, title: title, message:
                "stage=mediaRebuild status=started reason=\(pending.reason) target=\(String(format: "%.2fs", resolvedTargetTime ?? currentTime))"
        )
        mediaPreparationGeneration &+= 1
        let preparationGeneration = mediaPreparationGeneration
        startStartupMediaWarmup(for: preparationSource)
        mediaPreparationTask = Task(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            do {
                try await self.engine.prepare(source: preparationSource)
                guard !Task.isCancelled, !self.isTerminated, preparationGeneration == self.mediaPreparationGeneration,
                    self.hasCurrentSurface(generation: baselineSurfaceGeneration),
                    ActivePlaybackCoordinator.shared.isActive(self) else {
                    self.clearMediaPreparationTaskIfCurrent(preparationGeneration)
                    return }
                self.clearMediaPreparationTaskIfCurrent(preparationGeneration)
                var appliedTargetTime = resolvedTargetTime
                if let resolvedTargetTime, let seekTime = self.engine.seek(toTime: resolvedTargetTime) {
                    appliedTargetTime = seekTime
                    self.updatePlaybackTime(seekTime, force: true, countsAsNaturalPlayback: false)
                }
                let rebuildReason = "\(pending.reason)-rebuild"
                let rebuildElapsedMilliseconds = PlayerMetricsLog.elapsedMilliseconds(since: rebuildStart)
                self.recordSeekTransition(
                    reason: rebuildReason, targetTime: appliedTargetTime, targetProgress: pending.targetProgress,
                    totalElapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: pending.startedAt),
                    engineElapsedMilliseconds: rebuildElapsedMilliseconds, baselineContext: pending.baselineContext)
                self.beginSeekRecoveryTracking(
                    reason: rebuildReason, targetTime: appliedTargetTime, targetProgress: pending.targetProgress,
                    startedAt: rebuildStart, engineElapsedMilliseconds: rebuildElapsedMilliseconds,
                    baselineContext: pending.baselineContext)
                if self.wantsAutoplay {
                    self.startPreparedPlayback()
                } else {
                    self.isPreparing = false
                    self.refreshPlaybackState()
                }
            } catch {
                guard !Task.isCancelled, !self.isTerminated, preparationGeneration == self.mediaPreparationGeneration,
                    self.hasCurrentSurface(generation: baselineSurfaceGeneration),
                    ActivePlaybackCoordinator.shared.isActive(self) else {
                    self.clearMediaPreparationTaskIfCurrent(preparationGeneration)
                    return }
                self.clearMediaPreparationTaskIfCurrent(preparationGeneration)
                self.finishSeekRecoveryMetric(pending, recovered: false,
                    currentTime: resolvedTargetTime ?? snapshot.currentTime ?? self.currentTime, source: "rebuild")
                self.recordPlaybackFailure(message: error.localizedDescription, reason: self.engine.lastFailureReason)
                self.isPreparing = false
                self.onPlaybackFailureWithReason?(self.errorMessage, self.lastFailureReason)
                self.onPlaybackFailure?(self.errorMessage)
            }
        }
        return true
    }
    private func formatSeekMetricMessage(
        header: [String], targetTime: TimeInterval?, targetProgress: Double?, currentTime: TimeInterval? = nil,
        totalMilliseconds: Double, engineMilliseconds: Double?, source: String? = nil, baselineContext: String? = nil
    ) -> String {
        var parts = header
        if let targetProgress { parts.append("progress=\(String(format: "%.3f", targetProgress))") }
        if let targetTime { parts.append("target=\(String(format: "%.2fs", targetTime))") }
        if let currentTime { parts.append("current=\(String(format: "%.2fs", currentTime))") }
        parts.append("total=\(String(format: "%.0fms", totalMilliseconds))")
        if let engineMilliseconds { parts.append("engine=\(String(format: "%.0fms", engineMilliseconds))") }
        if let source { parts.append("source=\(source)") }
        if let baselineContext { parts.append(baselineContext) }
        return parts.joined(separator: " ")
    }
    private func seekTransitionMessage(
        reason: String, targetTime: TimeInterval?, targetProgress: Double?, totalElapsedMilliseconds: Double,
        engineElapsedMilliseconds: Double?, baselineContext: String? = nil) -> String {
        formatSeekMetricMessage(header: [reason], targetTime: targetTime, targetProgress: targetProgress,
            totalMilliseconds: totalElapsedMilliseconds, engineMilliseconds: engineElapsedMilliseconds,
            baselineContext: baselineContext)
    }
    private func seekRecoveryMessage(
        reason: String, targetTime: TimeInterval?, targetProgress: Double?, elapsedMilliseconds: Double,
        engineElapsedMilliseconds: Double?, currentTime: TimeInterval, recovered: Bool, source: String,
        baselineContext: String? = nil) -> String {
        formatSeekMetricMessage(
            header: [reason, "recovered=\(recovered)"], targetTime: targetTime, targetProgress: targetProgress,
            currentTime: currentTime, totalMilliseconds: elapsedMilliseconds,
            engineMilliseconds: engineElapsedMilliseconds, source: source, baselineContext: baselineContext)
    }
    func isSeekRecoveryMatch(currentTime: TimeInterval, pending: PendingSeekRecoveryMetric) -> Bool {
        guard let targetTime = pending.targetTime else { return currentTime > max(self.currentTime, 0) + 0.2 }
        let toleranceBefore = max(0.9, min(targetTime * 0.03, 2.0))
        let toleranceAfter = max(4.5, min(targetTime * 0.12, 12.0))
        return currentTime >= max(targetTime - toleranceBefore, 0) && currentTime <= targetTime + toleranceAfter
    }
    func cancelSeekRecoveryTracking() {
        pendingPausedSeekRecoveryMetric = nil
        seekRecoveryWatchdogTask?.cancel()
        seekRecoveryWatchdogTask = nil
        pendingSeekRecoveryMetric = nil
        lastSeekBufferReadyMetricID = nil
        clearPendingUserSeekRevealTarget()
    }
    private func setPendingUserSeekRevealTarget(_ targetTime: TimeInterval) {
        cancelUserSeekRevealDeadline(reason: "targetChanged")
        guard targetTime.isFinite, targetTime >= 0 else {
            clearPendingUserSeekRevealTarget()
            return }
        #if DEBUG
            debugSeekRevealState = RecoveryRevealDiagnosticState()
            debugSeekRevealFields = [:]
            debugSeekRevealTiming = RecoveryRevealTiming()
        #endif
        pendingUserSeekRevealTargetTime = targetTime
        pendingUserSeekRevealSettling.reset()
        pendingUserSeekRevealStartedAt = CACurrentMediaTime()
    }
    #if DEBUG
        private func debugRecordSeekRevealDecision(_ decision: String, reason: String) {
            if let fields = debugSeekRevealState.transition(
                decision: decision, reason: reason, at: CACurrentMediaTime(), fields: debugSeekRevealFields)
            { engine.debugRecoveryEvent("uiRevealDecision", fields: fields) }
        }
    #endif
    private func clearPendingUserSeekRevealTarget() {
        cancelUserSeekRevealDeadline(reason: "targetCleared")
        pendingUserSeekRevealTargetTime = nil
        pendingUserSeekRevealSettling.reset()
        pendingUserSeekRevealStartedAt = nil
    }
    func cancelUserSeekRevealDeadline(reason: String) {
        #if DEBUG
            if pendingUserSeekRevealDeadline != nil {
                engine.debugRecoveryEvent("uiRevealDeadlineCancelled", fields: ["reason": reason])
            }
        #endif
        userSeekRevealDeadlineTask?.cancel()
        userSeekRevealDeadlineTask = nil
        pendingUserSeekRevealDeadline = nil
    }
    private func scheduleUserSeekRevealDeadlineIfNeeded() {
        guard isUserSeeking, wantsAutoplay, !shouldResumePlaybackAfterUserScrub,
            let target = pendingUserSeekRevealTargetTime, let readySince = pendingUserSeekRevealSettling.readySince,
            let deadline = UserSeekRevealDeadline(
                targetTime: target, readySince: readySince, settleDelay: userSeekRevealSettleDelay,
                seekGeneration: scrubSeekGeneration, surfaceGeneration: surfaceAttachmentGeneration),
            deadline.remainingDelay(at: CACurrentMediaTime()) != nil else {
            cancelUserSeekRevealDeadline(reason: "windowUnavailableOrElapsed")
            return }
        guard deadline != pendingUserSeekRevealDeadline else { return }
        cancelUserSeekRevealDeadline(reason: "windowChanged")
        pendingUserSeekRevealDeadline = deadline
        let callbackGeneration = engineCallbackGeneration
        #if DEBUG
            engine.debugRecoveryEvent("uiRevealDeadlineScheduled", fields: ["deadlineAt": String(deadline.deadline)])
        #endif
        userSeekRevealDeadlineTask = Task { @MainActor [weak self] in
            // Recalculate when the task starts so queueing does not extend the window.
            if let delay = deadline.remainingDelay(at: CACurrentMediaTime()) {
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            }
            guard !Task.isCancelled, let self, self.pendingUserSeekRevealDeadline == deadline else { return }
            self.userSeekRevealDeadlineTask = nil
            self.pendingUserSeekRevealDeadline = nil
            guard !self.isTerminated, self.isUserSeeking, self.wantsAutoplay, !self.shouldResumePlaybackAfterUserScrub,
                self.engineCallbackGeneration == callbackGeneration,
                self.hasCurrentSurface(generation: deadline.surfaceGeneration), deadline.matches(
                    targetTime: self.pendingUserSeekRevealTargetTime,
                    readySince: self.pendingUserSeekRevealSettling.readySince, seekGeneration: self.scrubSeekGeneration,
                    surfaceGeneration: self.surfaceAttachmentGeneration) else { return }
            #if DEBUG
                self.engine.debugRecoveryEvent(
                    "uiRevealDeadlineCheck", fields: ["deadlineAt": String(deadline.deadline)])
            #endif
            // Take a fresh snapshot through the existing path. Reaching the deadline
            // is only a reason to check; it never authorizes reveal by itself.
            self.refreshPlaybackState()
        }
    }
    func userSeekRevealMetric(targetTime: TimeInterval) -> PendingSeekRecoveryMetric {
        PendingSeekRecoveryMetric(
            reason: "user-seek-reveal", targetTime: targetTime, targetProgress: nil, startedAt: CACurrentMediaTime(),
            engineElapsedMilliseconds: nil)
    }
    private func hasSettledPendingUserSeekReveal(snapshot: PlayerPlaybackSnapshot) -> Bool {
        guard let targetTime = pendingUserSeekRevealTargetTime else { return true }
        let now = CACurrentMediaTime()
        #if DEBUG
            var diagnosticSettled = false
            defer {
                debugSeekRevealTiming.recordEvaluation(startedAt: now, completedAt: CACurrentMediaTime(),
                    readySince: pendingUserSeekRevealSettling.readySince, settleDelay: userSeekRevealSettleDelay,
                    settled: diagnosticSettled)
            }
            debugSeekRevealFields = [
                "targetTime": String(targetTime), "currentTime": snapshot.currentTime.map { String($0) } ?? "-",
                "renderedVideoTime": snapshot.renderedVideoTime.map { String($0) } ?? "-",
                "requiresRenderedVideoTime": String(snapshot.requiresRenderedVideoTimeForRecovery),
                "snapshotPlayingFromRate": String(snapshot.isPlaying),
                "revealElapsedMs": pendingUserSeekRevealStartedAt.map { String((now - $0) * 1_000) } ?? "-",
                "readySince": pendingUserSeekRevealSettling.readySince.map { String($0) } ?? "-",
                "settleMs": String(userSeekRevealSettleDelay * 1_000), ]
        #endif
        if let startedAt = pendingUserSeekRevealStartedAt, now - startedAt >= userSeekRevealMaximumWait {
            #if DEBUG
                debugRecordSeekRevealDecision("timeoutFallback", reason: "maximumWait")
            #endif
            return true
        }
        let pending = userSeekRevealMetric(targetTime: targetTime)
        let targetFrameReady = isSeekRecoveryFrameReadyForReveal(pending: pending, snapshot: snapshot)
        let previousReadySince = pendingUserSeekRevealSettling.readySince
        let isNearEnd = (snapshot.duration ?? duration ?? durationHint).map { targetTime >= max($0 - 0.35, 0) } ?? false
        let requiresAdvancingVideo =
            playbackContentMode == .video && snapshot.requiresRenderedVideoTimeForRecovery && !isNearEnd
        let continuingVerifiedProgression = !targetFrameReady && requiresAdvancingVideo
            && pendingUserSeekRevealSettling.canContinueAdvancingFrame(
                renderedVideoTime: snapshot.renderedVideoTime, currentTime: snapshot.currentTime,
                isPlaying: snapshot.isPlaying, playbackRate: playbackRate.rawValue, at: now)
        let frameReady = targetFrameReady || continuingVerifiedProgression
        let missingSampleCanContinue = !frameReady
            && UserSeekRevealSettling.canContinueMissingSample(renderedVideoTime: snapshot.renderedVideoTime,
                requiresRenderedVideoTime: snapshot.requiresRenderedVideoTimeForRecovery, isPlaying: snapshot.isPlaying,
                currentTime: snapshot.currentTime, playbackTimeNearTarget: snapshot.currentTime.map {
                    isSeekRevealTimeNearTarget($0, targetTime: targetTime, snapshot: snapshot)
                } == true)
        let settled = pendingUserSeekRevealSettling.observe(
            frameReady: frameReady, renderedVideoTime: snapshot.renderedVideoTime,
            missingSampleCanContinue: missingSampleCanContinue, requiresAdvancingVideo: requiresAdvancingVideo, at: now,
            settleDelay: userSeekRevealSettleDelay)
        if settled {
            cancelUserSeekRevealDeadline(reason: "windowSettled")
        } else { scheduleUserSeekRevealDeadlineIfNeeded() }
        #if DEBUG
            diagnosticSettled = settled
            debugSeekRevealFields["hasAdvancingRenderedFrames"] = String(
                pendingUserSeekRevealSettling.hasAdvancingRenderedFrames)
            debugSeekRevealFields["continuedVerifiedProgression"] = String(continuingVerifiedProgression)
            if let readySince = pendingUserSeekRevealSettling.readySince {
                debugSeekRevealFields.removeValue(forKey: "blockingReason")
                debugSeekRevealFields["stableElapsedMs"] = String((now - readySince) * 1_000)
                debugSeekRevealFields["preservedMissingSample"] = String(!frameReady)
                debugRecordSeekRevealDecision(
                    settled ? "ready" : previousReadySince == nil ? "settleStarted" : "settling",
                    reason: continuingVerifiedProgression
                        ? "verifiedForwardProgression" : frameReady ? "frameEligible" : "verifiedFrameSampleGap")
            } else {
                debugSeekRevealFields["settleWasReset"] = String(previousReadySince != nil)
                debugRecordSeekRevealDecision("blocked",
                    reason: requiresAdvancingVideo && !pendingUserSeekRevealSettling.hasAdvancingRenderedFrames
                        && (frameReady || missingSampleCanContinue) ? "awaitingAdvancingTargetFrame"
                        : debugSeekRevealFields["blockingReason"] ?? "frameReadinessRejected")
            }
        #endif
        return settled
    }
    @discardableResult private func advanceStartupResumeRetryGeneration() -> Int {
        startupResumeRetryGeneration &+= 1
        return startupResumeRetryGeneration
    }
    func cancelStartupResumeRetryTask() {
        startupResumeRetryTask?.cancel()
        startupResumeRetryTask = nil
        advanceStartupResumeRetryGeneration()
    }
    private func clearStartupResumeRetryTaskIfCurrent(_ generation: Int) {
        guard startupResumeRetryGeneration == generation else { return }
        startupResumeRetryTask = nil
    }
    func hasSeekRecoveryPausedTargetFrameForReveal(
        pending: PendingSeekRecoveryMetric, snapshot: PlayerPlaybackSnapshot) -> Bool {
        guard !snapshot.isPlaying, let targetTime = pending.targetTime, let playbackTime = snapshot.currentTime,
            playbackTime.isFinite, isSeekRecoveryMatch(currentTime: playbackTime, pending: pending),
            hasVisibleSeekRecoveryFrame(pending: pending, snapshot: snapshot) else { return false }
        let lowerBound = max(targetTime, 0)
        let resolvedDuration = snapshot.duration ?? duration ?? durationHint
        if let resolvedDuration, targetTime >= max(resolvedDuration - 0.35, 0) {
            return playbackTime >= max(targetTime - 0.08, 0)
        }
        return playbackTime >= lowerBound && playbackTime <= targetTime + 0.5
    }
    private func hasStableSeekRecoveryFrameForReveal(
        pending: PendingSeekRecoveryMetric, snapshot: PlayerPlaybackSnapshot) -> Bool {
        guard hasVisibleSeekRecoveryFrame(pending: pending, snapshot: snapshot) else { return false }
        guard let targetTime = pending.targetTime else { return true }
        let revealTime = snapshot.renderedVideoTime ?? snapshot.currentTime
        guard let revealTime, revealTime.isFinite else { return false }
        let resolvedDuration = snapshot.duration ?? duration ?? durationHint
        if let resolvedDuration, targetTime >= max(resolvedDuration - 0.35, 0) {
            return revealTime >= max(targetTime - 0.08, 0)
        }
        return isSeekRevealTimeNearTarget(revealTime, targetTime: targetTime, snapshot: snapshot)
    }
    func isSeekRecoveryFrameReadyForReveal(pending: PendingSeekRecoveryMetric, snapshot: PlayerPlaybackSnapshot)
        -> Bool {
        if hasStableSeekRecoveryFrameForReveal(pending: pending, snapshot: snapshot) { return true }
        guard snapshot.isPlaying, let targetTime = pending.targetTime else {
            #if DEBUG
                if !snapshot.isPlaying { debugSeekRevealFields["blockingReason"] = "snapshotNotPlaying" }
            #endif
            return false
        }
        if let renderedVideoTime = snapshot.renderedVideoTime, renderedVideoTime.isFinite {
            return isSeekRevealTimeNearTarget(renderedVideoTime, targetTime: targetTime, snapshot: snapshot)
        }
        guard !snapshot.requiresRenderedVideoTimeForRecovery, let playbackTime = snapshot.currentTime,
            playbackTime.isFinite else {
            #if DEBUG
                debugSeekRevealFields["blockingReason"] = "renderedVideoTimeMissing"
            #endif
            return false
        }
        return isSeekRevealTimeNearTarget(playbackTime, targetTime: targetTime, snapshot: snapshot)
    }
    private func isSeekRevealTimeNearTarget(
        _ time: TimeInterval, targetTime: TimeInterval, snapshot: PlayerPlaybackSnapshot) -> Bool {
        let resolvedDuration = snapshot.duration ?? duration ?? durationHint
        let isNearEnd = resolvedDuration.map { targetTime >= max($0 - 0.35, 0) } ?? false
        let toleranceBefore: TimeInterval = isNearEnd ? 0.12 : 0.5
        let toleranceAfter: TimeInterval = isNearEnd ? 0.75 : 0.5
        #if DEBUG
            debugSeekRevealFields["evaluatedFrameTime"] = String(time)
            debugSeekRevealFields["windowStart"] = String(max(targetTime - toleranceBefore, 0))
            debugSeekRevealFields["windowEnd"] = String(targetTime + toleranceAfter)
            if !(time >= max(targetTime - toleranceBefore, 0) && time <= targetTime + toleranceAfter) {
                debugSeekRevealFields["blockingReason"] = "outsideRevealWindow"
            }
        #endif
        return time >= max(targetTime - toleranceBefore, 0) && time <= targetTime + toleranceAfter
    }
}

struct ForcedPlaybackTimeGuard {
    let targetTime: TimeInterval
    let expiresAt: CFTimeInterval
}

struct PendingStartupResume {
    let time: TimeInterval
    let reason: String
}

struct PendingStartupResumeRecoveryMetric {
    let id = UUID()
    let reason: String
    let targetTime, appliedTime: TimeInterval
    let startedAt: CFTimeInterval
    let engineElapsedMilliseconds: Double?
}

struct PendingSeekRecoveryMetric {
    let id = UUID()
    let reason: String
    let targetTime: TimeInterval?
    let targetProgress: Double?
    let startedAt: CFTimeInterval
    let engineElapsedMilliseconds: Double?
    var baselineContext: String? = nil
}
