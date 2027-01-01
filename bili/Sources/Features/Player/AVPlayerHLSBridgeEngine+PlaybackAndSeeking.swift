import AVFoundation
import AVKit
import CoreImage
import Foundation
import OSLog
import QuartzCore
import SwiftUI
import UIKit
import os

extension AVPlayerHLSBridgeEngine {
    func play() {
        guard !isStopped, let item = player.currentItem else { return }
        #if DEBUG
            debugAudioPhase = "play"
            defer { debugAudioPhase = "other" }
        #endif
        let measuresResumeCommand = didReportFirstFrame && !wantsPlayback
        let playCommandStartedAt = CACurrentMediaTime()
        var audioSessionFinishedAt = playCommandStartedAt
        defer {
            if measuresResumeCommand, let source {
                let finishedAt = CACurrentMediaTime()
                let audioMilliseconds = (audioSessionFinishedAt - playCommandStartedAt) * 1_000
                let postAudioMilliseconds = (finishedAt - audioSessionFinishedAt) * 1_000
                let totalMilliseconds = (finishedAt - playCommandStartedAt) * 1_000
                PlayerMetricsLog.record(.playbackRecovery, metricsID: source.metricsID, title: source.title,
                    message: "stage=resumePlayCommand" + " audioSession=\(String(format: "%.0f", audioMilliseconds))ms"
                        + " postAudio=\(String(format: "%.0f", postAudioMilliseconds))ms"
                        + " total=\(String(format: "%.0f", totalMilliseconds))ms")
            }
        }
        shouldPrerollPausedRecoveryAfterSeek = false
        let alreadyPlayingForeground =
            wantsPlayback && !isAwaitingAudioSessionActivation && !audioSession.isDeactivating
            && item.status == .readyToPlay && (player.rate > 0 || player.timeControlStatus == .playing)
            && !measuresResumeCommand
        wantsPlayback = true
        lastExplicitPauseAt = nil
        advancePlaybackCommandGeneration()
        hasObservedActivePlaybackForCurrentIntent = player.rate > 0 || player.timeControlStatus == .playing
        if alreadyPlayingForeground {
            applyTargetAudioState()
            if abs(player.rate - currentRate) > 0.001 { player.rate = currentRate }
            let currentTime = displayTime(fromPlayerTime: player.currentTime().seconds)
            onLoadingProgressChange?(0.98)
            publishPlaybackState(.playing)
            reportFirstFrameIfPossible(currentTime: currentTime)
            return
        }
        configureAudioSession()
        audioSessionFinishedAt = CACurrentMediaTime()
        applyTargetAudioState()
        guard !isAwaitingAudioSessionActivation else {
            publishPlaybackState(.buffering)
            return }
        guard item.status == .readyToPlay else {
            if let source {
                item.canUseNetworkResourcesForLiveStreamingWhilePaused = isDirectLiveHLS
                item.preferredForwardBufferDuration = preferredForwardBufferDuration(for: source)
            }
            if item.status == .unknown { beginPlayback() }
            onLoadingProgressChange?(0.72)
            publishPlaybackState(.buffering)
            return }
        if let source {
            item.canUseNetworkResourcesForLiveStreamingWhilePaused = isDirectLiveHLS
            if isStartupFastStartActive {
                item.preferredForwardBufferDuration = preferredForwardBufferDuration(for: source)
            } else { applyRateAwareBuffering() }
        }
        beginPlayback()
        scheduleTerminalStallWatchdog(reason: "play")
        let currentTime = displayTime(fromPlayerTime: player.currentTime().seconds)
        if player.rate > 0 || player.timeControlStatus == .playing {
            onLoadingProgressChange?(0.98)
            publishPlaybackState(.playing)
        } else {
            onLoadingProgressChange?(0.86)
            publishPlaybackState(.buffering)
        }
        reportFirstFrameIfPossible(currentTime: currentTime)
    }
    func resetActivePlaybackIntentState() {
        invalidateAudioSessionActivation()
        shouldPrerollPausedRecoveryAfterSeek = false
        videoSurfaceSuspendedAt = nil
        wantsPlayback = false
        hasObservedActivePlaybackForCurrentIntent = false
        cancelTerminalStallWatchdog()
    }
    func cancelNavigationItemBuffering() {
        guard let item = player.currentItem else { return }
        item.cancelPendingSeeks()
        item.canUseNetworkResourcesForLiveStreamingWhilePaused = false
        item.preferredForwardBufferDuration = 0.001
    }
    func pause() { pause(deactivatesAudioSession: true, notifiesStateChange: true) }
    func pauseForUserScrub() { pause(deactivatesAudioSession: false, notifiesStateChange: false) }
    func pause(deactivatesAudioSession: Bool, notifiesStateChange: Bool) {
        guard !isStopped else { return }
        PlaybackHitchMonitor.shared.stop(owner: self)
        resetActivePlaybackIntentState()
        lastExplicitPauseAt = CACurrentMediaTime()
        advancePlaybackCommandGeneration()
        player.rate = 0
        player.pause()
        if deactivatesAudioSession { deactivateAudioSessionIfPossible() }
        if notifiesStateChange { publishPlaybackState(.paused) } else { lastPlaybackState = .paused }
    }
    func pauseForAppBackground() {
        #if DEBUG
            debugRecoveryEvent("sessionEnded", fields: ["reason": "appBackground"])
        #endif
        guard !isStopped else { return }
        resetActivePlaybackIntentState()
        lastExplicitPauseAt = CACurrentMediaTime()
        advancePlaybackCommandGeneration()
        player.rate = 0
        player.pause()
        player.cancelPendingPrerolls()
        deactivateAudioSessionIfPossible()
        publishPlaybackState(.paused)
    }
    func pauseForNavigation() {
        #if DEBUG
            debugRecoveryEvent("sessionEnded", fields: ["reason": "itemOrSessionTransition"])
        #endif
        guard !isStopped else { return }
        resetActivePlaybackIntentState()
        lastExplicitPauseAt = CACurrentMediaTime()
        advancePlaybackCommandGeneration()
        player.rate = 0
        player.pause()
        cancelNavigationItemBuffering()
        player.cancelPendingPrerolls()
        publishPlaybackState(.paused)
    }
    func suspendForNavigation() {
        #if DEBUG
            debugRecoveryEvent("sessionEnded", fields: ["reason": "itemOrSessionTransition"])
        #endif
        guard !isStopped else { return }
        resetActivePlaybackIntentState()
        lastExplicitPauseAt = CACurrentMediaTime()
        advancePlaybackCommandGeneration()
        silencePlayerImmediately()
        cancelNavigationItemBuffering()
        publishPlaybackState(.paused)
    }
    func stop() {
        #if DEBUG
            debugRecoveryEvent("sessionEnded", fields: ["reason": "itemOrSessionTransition"])
        #endif
        PlaybackHitchMonitor.shared.stop(owner: self)
        PlaybackHitchMonitor.shared.setNetworkSnapshotProvider(nil)
        playbackGeneration &+= 1
        isStopped = true
        lastExplicitPauseAt = nil
        advancePlaybackCommandGeneration()
        isVideoSurfaceSuspendedForBackgroundPlayback = false
        resetActivePlaybackIntentState()
        pendingSurfaceDetachTask?.cancel()
        pendingSurfaceDetachTask = nil
        isPlaybackFailureRecoveryInProgress = false
        tearDownCurrentItemForReplacement()
        source = nil
        removePlayerLayer()
        releaseNativePlaybackController()
        contentOverlay = nil
        layerReadyForDisplayObserver = nil
        deactivateAudioSessionIfPossible()
        publishPlaybackState(.idle)
    }
    func setPlaybackRate(_ rate: Double) {
        let normalizedRate = max(Float(rate), 0.1)
        guard abs(currentRate - normalizedRate) > 0.001 else { return }
        currentRate = normalizedRate
        player.defaultRate = normalizedRate
        applyRateAwareBuffering()
        applyRateAwareAudioPitchAlgorithm()
        if player.rate > 0 { player.rate = currentRate }
        syncProxyPlaybackTransferState()
    }
    func setTemporaryPlaybackRate(_ rate: Double) {
        let normalizedRate = max(Float(rate), 0.1)
        guard abs(currentRate - normalizedRate) > 0.001 else { return }
        currentRate = normalizedRate
        player.defaultRate = normalizedRate
        if player.rate > 0 { player.rate = normalizedRate }
        syncProxyPlaybackTransferState()
    }
    func setPreferredPeakBitRate(_ bitRate: Double?) {
        guard !isDirectLiveHLS else { return }
        manualPreferredPeakBitRate = bitRate
        if let bitRate, let item = player.currentItem {
            item.preferredPeakBitRate = bitRate
        } else if let item = player.currentItem, let source {
            configureStartupBuffering(for: item, source: source)
            applyRateAwareBuffering()
        }
    }
    func setVolume(_ volume: Float) {
        targetVolume = min(max(volume, 0), 1)
        applyTargetAudioState()
    }
    func setMuted(_ isMuted: Bool) {
        targetMuted = isMuted
        applyTargetAudioState()
    }
    func setTemporaryAudioSuppressed(_ isSuppressed: Bool) {
        isTemporaryAudioSuppressed = isSuppressed
        if isSuppressed {
            player.isMuted = true
            player.volume = 0
        } else { applyTargetAudioState() }
    }
    func performTrackedSeek(
        playerTarget: TimeInterval, displayTarget: TimeInterval, toleranceBefore: CMTime, toleranceAfter: CMTime,
        warmsTarget: Bool) -> TimeInterval {
        let seekPlaybackGeneration = playbackGeneration
        let generation = beginSeekTransaction(targetDisplayTime: displayTarget)
        if wantsPlayback || isPerformingSeek { publishPlaybackState(.buffering) }
        if warmsTarget { warmSeekTargetIfNeeded(displayTarget) }
        player.currentItem?.cancelPendingSeeks()
        player.seek(to: CMTime(seconds: playerTarget, preferredTimescale: 600), toleranceBefore: toleranceBefore,
            toleranceAfter: toleranceAfter) { [weak self] finished in
            Task { @MainActor [weak self] in
                guard let self, self.isCurrentPlaybackGeneration(seekPlaybackGeneration) else { return }
                self.finishSeekTransaction(generation: generation, finished: finished, shouldResume: self.wantsPlayback)
            }
        }
        return displayTarget
    }
    func seek(toTime time: TimeInterval) -> TimeInterval? {
        guard !isStopped, player.currentItem != nil else { return nil }
        let target = playerTime(fromDisplayTime: max(time, 0))
        return performTrackedSeek(
            playerTarget: target, displayTarget: displayTime(fromPlayerTime: target), toleranceBefore: .zero,
            toleranceAfter: .zero, warmsTarget: true)
    }
    func seekToLiveEdge() -> TimeInterval? {
        guard !isStopped, let item = player.currentItem, let range = item.seekableTimeRanges.last?.timeRangeValue else {
            return nil
        }
        let start = range.start.seconds
        let duration = range.duration.seconds
        guard start.isFinite, duration.isFinite, duration > 0 else { return nil }
        let playerTarget = max(start + duration - 1.0, start)
        return performTrackedSeek(playerTarget: playerTarget, displayTarget: displayTime(fromPlayerTime: playerTarget),
            toleranceBefore: CMTime(seconds: 0.5, preferredTimescale: 600), toleranceAfter: .zero, warmsTarget: false)
    }
    func seek(toProgress progress: Double, duration: TimeInterval?) -> TimeInterval? {
        guard !isStopped, player.currentItem != nil else { return nil }
        let resolvedDuration = resolvedDuration(durationHint: duration)
        guard resolvedDuration > 0 else { return nil }
        let displayTarget = alignedInteractiveSeekTime(min(max(progress, 0), 1) * resolvedDuration)
        return performTrackedSeek(
            playerTarget: playerTime(fromDisplayTime: displayTarget), displayTarget: displayTarget,
            toleranceBefore: Self.interactiveSeekTolerance, toleranceAfter: Self.interactiveSeekTolerance,
            warmsTarget: true)
    }
    func seek(by interval: TimeInterval, from currentTime: TimeInterval, duration: TimeInterval?) -> TimeInterval? {
        guard !isStopped, player.currentItem != nil else { return nil }
        let resolvedDuration = resolvedDuration(durationHint: duration)
        let target = resolvedDuration > 0
            ? min(max(currentTime + interval, 0), resolvedDuration) : max(currentTime + interval, 0)
        let displayTarget = alignedInteractiveSeekTime(displayTime(fromPlayerTime: playerTime(fromDisplayTime: target)))
        return performTrackedSeek(
            playerTarget: playerTime(fromDisplayTime: displayTarget), displayTarget: displayTarget,
            toleranceBefore: Self.interactiveSeekTolerance, toleranceAfter: Self.interactiveSeekTolerance,
            warmsTarget: true)
    }
    func scrubLivePreview(toProgress progress: Double, duration: TimeInterval?) {
        guard !isStopped, player.currentItem != nil else { return }
        let resolvedDuration = resolvedDuration(durationHint: duration)
        guard resolvedDuration > 0 else { return }
        let displayTarget = min(max(progress, 0), 1) * resolvedDuration
        pendingLiveScrubSeekDisplayTime = displayTarget
        guard !isLiveScrubSeekInFlight else { return }
        dispatchNextLiveScrubSeek()
    }
    func isTimeBuffered(_ time: TimeInterval) -> Bool {
        guard !isStopped, time.isFinite, time >= 0, let item = player.currentItem else { return false }
        let targetPlayerTime = playerTime(fromDisplayTime: time)
        let tolerance: TimeInterval = 0.4
        return item.loadedTimeRanges.contains { value in
            let range = value.timeRangeValue
            let start = range.start.seconds
            let end = start + range.duration.seconds
            guard start.isFinite, end.isFinite else { return false }
            return targetPlayerTime >= start - tolerance && targetPlayerTime <= end - 0.1
        }
    }
    var currentBufferAheadSeconds: TimeInterval {
        guard !isStopped, let item = player.currentItem else { return 0 }
        return bufferAhead(for: item)
    }
    func dispatchNextLiveScrubSeek() {
        guard !isStopped, player.currentItem != nil, let displayTarget = pendingLiveScrubSeekDisplayTime else { return }
        pendingLiveScrubSeekDisplayTime = nil
        isLiveScrubSeekInFlight = true
        liveScrubSeekGeneration &+= 1
        let scrubGeneration = liveScrubSeekGeneration
        let seekPlaybackGeneration = playbackGeneration
        let targetPlayerTime = CMTime(seconds: playerTime(fromDisplayTime: displayTarget), preferredTimescale: 600)
        player.currentItem?.cancelPendingSeeks()
        player.seek(to: targetPlayerTime, toleranceBefore: .positiveInfinity, toleranceAfter: .positiveInfinity) {
            [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isCurrentPlaybackGeneration(seekPlaybackGeneration),
                    self.liveScrubSeekGeneration == scrubGeneration else { return }
                self.isLiveScrubSeekInFlight = false
                if self.pendingLiveScrubSeekDisplayTime != nil { self.dispatchNextLiveScrubSeek() }
            }
        }
    }
    func cancelLiveScrubPreview() {
        liveScrubSeekGeneration &+= 1
        isLiveScrubSeekInFlight = false
        pendingLiveScrubSeekDisplayTime = nil
    }
    func seekAfterUserScrub(toProgress progress: Double, duration: TimeInterval?) async -> TimeInterval? {
        guard !isStopped, player.currentItem != nil else { return nil }
        cancelLiveScrubPreview()
        let resolvedDuration = resolvedDuration(durationHint: duration)
        guard resolvedDuration > 0 else { return nil }
        let requestedDisplayTarget = min(max(progress, 0), 1) * resolvedDuration
        let displayTarget = alignedInteractiveSeekTime(requestedDisplayTarget)
        let target = playerTime(fromDisplayTime: displayTarget)
        let targetTime = CMTime(seconds: target, preferredTimescale: 600)
        let seekTolerance =
            playerViewController == nil ? Self.interactiveSeekTolerance : Self.nativeInteractiveSeekTolerance
        #if DEBUG
            let recoveryID = debugRecoveryTraceID
            debugRecoveryTarget = displayTarget
            debugRecoverySeekCompleted = false
            debugRecoveryEvent("seekAligned",
                fields: ["rawTarget": String(requestedDisplayTarget), "alignedTarget": String(displayTarget),
                    "toleranceBefore": String(seekTolerance.seconds), "toleranceAfter": String(seekTolerance.seconds),])
            hlsBridge?.debugAttachRecovery(traceID: recoveryID, target: displayTarget)
        #endif
        wantsPlayback = false
        let seekPlaybackGeneration = playbackGeneration
        let generation = beginSeekTransaction(targetDisplayTime: displayTarget)
        publishPlaybackState(.buffering)
        warmSeekTargetIfNeeded(displayTarget)
        player.currentItem?.cancelPendingSeeks()
        #if DEBUG
            RecoveryTraceStore.shared.event(recoveryID, "seekCall")
        #endif
        let finished = await withCheckedContinuation { continuation in
            player.seek(to: targetTime, toleranceBefore: seekTolerance, toleranceAfter: seekTolerance) { finished in
                #if DEBUG
                    RecoveryTraceStore.shared.event(
                        recoveryID, "seekCompletion", fields: ["finished": String(finished)])
                #endif
                continuation.resume(returning: finished)
            }
        }
        guard isCurrentPlaybackGeneration(seekPlaybackGeneration), seekGeneration == generation else { return nil }
        #if DEBUG
            if debugRecoveryTraceID == recoveryID {
                debugRecoverySeekCompleted = finished
                if finished { debugStartRecoveryFrameObservation() }
            }
        #endif
        let landedDisplayTime: TimeInterval
        if playerViewController != nil, finished {
            let actual = displayTime(fromPlayerTime: player.currentTime().seconds)
            landedDisplayTime = (actual.isFinite && actual >= 0) ? actual : displayTarget
        } else { landedDisplayTime = displayTarget }
        finishSeekTransaction(generation: generation, finished: finished, shouldResume: false)
        return finished ? landedDisplayTime : nil
    }
    func pictureInPictureContentSource() -> AVPictureInPictureController.ContentSource? {
        guard let playerLayer else { return nil }
        return AVPictureInPictureController.ContentSource(playerLayer: playerLayer)
    }
    func togglePictureInPicture() {}
    func invalidatePictureInPicturePlaybackState() {}
    func beginPlayback() {
        guard !isStopped, player.currentItem != nil else { return }
        startPlaybackImmediately()
    }
    nonisolated static func usesImmediatePlaybackStart(
        isDirectLiveHLS: Bool, isLiveStream: Bool, isStartupFastStartActive: Bool
    ) -> Bool {
        if isDirectLiveHLS {
            return LiveHLSFastStartPolicy.usesImmediatePlayback(
                isDirectLiveHLS: true, isLiveStream: isLiveStream, isStartupFastStartActive: isStartupFastStartActive)
        }
        return isStartupFastStartActive
    }
    nonisolated static func shouldApplyAutomaticPeakBitRateCap(usesLocalHLSBridge: Bool) -> Bool {
        !usesLocalHLSBridge
    }
    func startPlaybackImmediately() {
        guard !isStopped, player.currentItem != nil else { return }
        guard !isAwaitingAudioSessionActivation, !audioSession.isDeactivating else { return }
        if let source, !source.isLiveStream, source.playbackContentMode == .video {
            PlaybackHitchMonitor.shared.start(owner: self, metricsID: source.metricsID, quality: source.videoStream?.id,
                dynamicRange: source.dynamicRange)
        }
        applyTargetAudioState()
        #if DEBUG
            if debugRecoveryTraceID != nil, debugRecoveryPlayAt == nil {
                debugRecoveryPlayAt = CACurrentMediaTime()
                RecoveryTraceStore.shared.event(debugRecoveryTraceID, "playCalled", at: debugRecoveryPlayAt!)
                debugStartRecoveryFrameObservation()
            }
        #endif
        player.defaultRate = currentRate
        if Self.usesImmediatePlaybackStart(
            isDirectLiveHLS: isDirectLiveHLS, isLiveStream: source?.isLiveStream == true,
            isStartupFastStartActive: isStartupFastStartActive)
        {
            player.playImmediately(atRate: currentRate)
        } else if player.rate > 0 {
            if abs(player.rate - currentRate) > 0.001 { player.rate = currentRate }
        } else {
            player.play()
        }
        #if DEBUG
            debugObserveRecoveryStatus(
                player.timeControlStatus, reason: player.reasonForWaitingToPlay?.rawValue, at: CACurrentMediaTime())
        #endif
    }
    func applyTargetAudioState() {
        guard !isTemporaryAudioSuppressed else {
            player.volume = 0
            player.isMuted = true
            return }
        player.volume = targetVolume
        player.isMuted = targetMuted
    }
    func silencePlayerImmediately() {
        shouldPrerollPausedRecoveryAfterSeek = false
        player.isMuted = true
        player.volume = 0
        player.rate = 0
        player.pause()
        player.cancelPendingPrerolls()
    }
    func tearDownCurrentItemForReplacement() {
        #if DEBUG
            debugRecoveryEvent("sessionEnded", fields: ["reason": "itemOrSessionTransition"])
        #endif
        let oldItem = player.currentItem
        let oldBridge = hlsBridge
        let oldLiveProxy = liveHLSProxy
        silencePlayerImmediately()
        oldItem?.cancelPendingSeeks()
        oldItem?.asset.cancelLoading()
        if let videoOutput { oldItem?.remove(videoOutput) }
        itemReadinessTimeoutTask?.cancel()
        itemReadinessTimeoutTask = nil
        cancelFrameSeedTasks()
        videoOutput = nil
        lastVideoFrameImage = nil
        removeCurrentItemObservers()
        removePeriodicTimeObserver()
        if oldItem != nil { player.replaceCurrentItem(with: nil) }
        oldBridge?.stop()
        oldLiveProxy?.stop()
        playerItem = nil
        hlsBridge = nil
        liveHLSProxy = nil
        currentItemCreatedAt = nil
        didLogCurrentItemReady = false
        mediaTimeOffset = 0
        retainedAssets = []
        isDirectLiveHLS = false
        didSeekDirectLiveHLS = false
        pendingExternalDirectStreamResumeTime = nil
        didReportFirstFrame = false
        cancelLiveScrubPreview()
        isPerformingSeek = false
        seekGeneration &+= 1
        resetSeekProtectionAndWatchdogs()
        isStartupFastStartActive = false
        didPromoteFromStandbyPrewarm = false
        manualPreferredPeakBitRate = nil
        lastRecordedAccessLogStallCount = 0
    }
}
