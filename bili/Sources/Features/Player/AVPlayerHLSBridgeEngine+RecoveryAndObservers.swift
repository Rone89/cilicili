import AVFoundation
import AVKit
import CoreImage
import CryptoKit
import Darwin
import Network
import OSLog
import SwiftUI
import UIKit

extension AVPlayerHLSBridgeEngine {
    func prepareFailureReason(for error: Error, source: PlayerStreamSource) -> HLSBridgeFailureReason {
        if error is CancellationError {
            return HLSBridgeFailureReason(
                layer: .local, category: .cancelled, statusCode: nil, urlHost: sourceFailureHost(source),
                rangeDescription: nil, underlyingDescription: error.localizedDescription)
        }
        if let failure = error as? HLSBridgeRemoteFailure { return failure.reason }
        if let streamError = error as? HLSRangeStreamError { return HLSBridgeRemoteFailure.reason(for: streamError) }
        if let urlError = error as? URLError {
            return HLSBridgeFailureReason(
                layer: .remoteRange, category: HLSBridgeRemoteFailure.reason(for: urlError).category, statusCode: nil,
                urlHost: sourceFailureHost(source), rangeDescription: nil,
                underlyingDescription: urlError.localizedDescription)
        }
        let category: HLSBridgeRemoteFailureCategory
        if let engineError = error as? PlayerEngineError {
            switch engineError {
            case .missingVideoURL, .missingAudioURL: category = .invalidResponse
            case .unsupportedMedia: category = .hardwareDecodeRejected
            }
        } else { category = HLSBridgeRemoteFailure.reason(for: error).category }
        return HLSBridgeFailureReason(
            layer: .local, category: category, statusCode: nil, urlHost: sourceFailureHost(source),
            rangeDescription: nil, underlyingDescription: error.localizedDescription)
    }
    private func sourceFailureHost(_ source: PlayerStreamSource) -> String? {
        let sourceURL = source.playbackContentMode == .audioOnly ? source.audioURL : source.videoURL
        return sourceURL?.host?.lowercased()
    }
    func isLikelyLocalProxyFailure(item: AVPlayerItem?) -> Bool {
        guard let hlsBridge else { return false }
        if hlsBridge.recentRemoteFailureReason() != nil { return false }
        if hlsBridge.requestCountSnapshot().total == 0 { return true }
        if let error = item?.error as NSError? {
            let errorCodes = [NSURLErrorCannotConnectToHost, NSURLErrorNetworkConnectionLost]
            let isLoopbackErrorURI = item?.errorLog()?.events.last?.uri?.contains("127.0.0.1") == true
            if isLoopbackErrorURI {
                if error.domain == NSURLErrorDomain && errorCodes.contains(error.code) { return true }
                if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError,
                    underlying.domain == NSURLErrorDomain && errorCodes.contains(underlying.code)
                {
                    return true
                }
            }
        }
        return false
    }
    private func shouldAttemptSameSourceRecovery(item: AVPlayerItem, errorMessage: String?) -> Bool {
        if isLikelyLocalProxyFailure(item: item) { return true }
        if let lastPlaybackFailureReason, !lastPlaybackFailureReason.allowsSameSourceRecovery { return false }
        if let statusCode = item.errorLog()?.events.last?.errorStatusCode,
            !HLSBridgeRemoteFailure.allowsSameSourceRecovery(forHTTPStatus: statusCode)
        { return false }
        if let errorMessage, !HLSBridgeRemoteFailure.allowsSameSourceRecovery(forPlaybackMessage: errorMessage) {
            return false
        }
        return true
    }
    func recoverFromPlaybackFailureIfPossible(item: AVPlayerItem, errorMessage: String?, reason: String) async
        -> Bool {
        guard !isPlaybackFailureRecoveryInProgress else {
            PlayerMetricsLog.record(.network, metricsID: source?.metricsID ?? "-", title: source?.title,
                message: "hlsRecover=alreadyInProgress reason=\(reason)")
            return true
        }
        guard isCurrentPlayerItem(item), let source else { return false }
        let recoveryGeneration = playbackGeneration
        guard source.audioURL != nil || hlsBridge != nil else { return false }
        let isLocalProxyFailure = isLikelyLocalProxyFailure(item: item)
        guard shouldAttemptSameSourceRecovery(item: item, errorMessage: errorMessage) else {
            if !isLocalProxyFailure {
                await recordPlaybackFailureAvoidance(source: source, reason: reason, errorMessage: errorMessage)
            }
            guard isCurrentPlayerItem(item), recoveryGeneration == playbackGeneration else { return true }
            PlayerMetricsLog.record(.network, metricsID: source.metricsID, title: source.title,
                message: "hlsRecover=skip reason=\(reason) error=\(errorMessage ?? "-")")
            return false
        }
        let recoveryKey = playbackFailureRecoveryKey(for: source)
        let attempt = playbackFailureRecoveryAttempts[recoveryKey] ?? 0
        guard attempt < 2 else { return false }
        playbackFailureRecoveryAttempts[recoveryKey] = attempt + 1
        isPlaybackFailureRecoveryInProgress = true
        defer { isPlaybackFailureRecoveryInProgress = false }
        let restoreTime = snapshot(durationHint: source.durationHint).currentTime
            ?? displayTime(fromPlayerTime: player.currentTime().seconds)
        let recoverySource = source.withResumeTime(max(restoreTime, 0))
        let shouldResume = wantsPlayback || player.rate > 0
        let restoreRate = currentRate
        publishPlaybackState(.buffering)
        onLoadingProgressChange?(0.16)
        if isLocalProxyFailure {
            await LocalHLSBridge.resetSharedProxyListener(reason: "player-\(reason)")
        } else {
            await recordPlaybackFailureAvoidance(source: source, reason: reason, errorMessage: errorMessage)
        }
        guard isCurrentPlayerItem(item), recoveryGeneration == playbackGeneration else { return true }
        PlayerMetricsLog.record(.network, metricsID: source.metricsID, title: source.title, message:
                "hlsRecover reason=\(reason) localProxy=\(isLocalProxyFailure) attempt=\(attempt + 1) time=\(String(format: "%.2fs", max(restoreTime, 0)))"
        )
        let preparedRecoveryGeneration = recoveryGeneration &+ 1
        do {
            try await prepare(source: recoverySource)
            guard !Task.isCancelled, !isStopped, playbackGeneration == preparedRecoveryGeneration else { return true }
            setPlaybackRate(Double(restoreRate))
            if restoreTime > 0.35 { _ = seek(toTime: restoreTime) }
            if shouldResume { play() } else { pause() }
            PlayerMetricsLog.record(.network, metricsID: source.metricsID, title: source.title,
                message: "hlsRecover=ok attempt=\(attempt + 1)")
            return true
        } catch {
            guard !Task.isCancelled, !isStopped, playbackGeneration == preparedRecoveryGeneration else { return true }
            PlayerMetricsLog.logger.error(
                "hlsRecoverFailed attempt=\(attempt + 1, privacy: .public) error=\(error.localizedDescription, privacy: .public)"
            )
            PlayerMetricsLog.record(.network, metricsID: source.metricsID, title: source.title,
                message: "hlsRecover=failed attempt=\(attempt + 1) \(error.localizedDescription)")
            return false
        }
    }
    private func recordPlaybackFailureAvoidance(source: PlayerStreamSource, reason: String, errorMessage: String?) async
    {
        let networkClass = PlaybackEnvironment.current.networkClass
        var seenHosts = Set<String>()
        var hosts = [String]()
        for url in [source.videoURL, source.audioURL] {
            guard let url, let rawHost = URLComponents(url: url, resolvingAgainstBaseURL: false)?.host else { continue }
            let host = rawHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !host.isEmpty, seenHosts.insert(host).inserted else { continue }
            hosts.append(host)
        }
        let messageReason = ["player-\(reason)", errorMessage?.isEmpty == false ? "error" : nil].compactMap { $0 }
            .joined(separator: "-")
        for host in hosts {
            await HLSSourcePreferenceCache.shared.recordSessionAvoidance(
                host: host, reason: messageReason, metricsID: source.metricsID, title: source.title,
                networkClass: networkClass)
        }
    }
    func playbackFailureRecoveryKey(for source: PlayerStreamSource) -> String {
        [source.metricsID, source.videoURL?.absoluteString ?? "-", source.audioURL?.absoluteString ?? "-"].joined(
            separator: "|")
    }
    func recordAccessLogEntry(for item: AVPlayerItem) {
        guard let source, let event = item.accessLog()?.events.last else { return }
        let observedKbps = Int((event.observedBitrate / 1_000).rounded())
        let indicatedKbps = Int((event.indicatedBitrate / 1_000).rounded())
        let transferMilliseconds = Int((event.transferDuration * 1_000).rounded())
        let startupMilliseconds = Int((event.startupTime * 1_000).rounded())
        let server = event.serverAddress ?? "-"
        let stallDelta = max(event.numberOfStalls - lastRecordedAccessLogStallCount, 0)
        lastRecordedAccessLogStallCount = max(lastRecordedAccessLogStallCount, event.numberOfStalls)
        let feedbackHost = recordPlaybackURLFeedback(
            source: source, observedKilobitsPerSecond: observedKbps, transferMilliseconds: transferMilliseconds,
            bytes: event.numberOfBytesTransferred, stallDelta: stallDelta)
        let message = ["observedKbps=\(max(observedKbps, 0))", "indicatedKbps=\(max(indicatedKbps, 0))",
            "stalls=\(event.numberOfStalls)", "stallDelta=\(stallDelta)", "transfer=\(max(transferMilliseconds, 0))ms",
            "startup=\(max(startupMilliseconds, 0))ms", "bytes=\(event.numberOfBytesTransferred)",
            "requests=\(event.numberOfMediaRequests)", "host=\(feedbackHost ?? "-")", "server=\(server)",
        ].joined(separator: " ")
        PlayerMetricsLog.record(.accessLog, metricsID: source.metricsID, title: source.title, message: message)
    }
    private func recordPlaybackURLFeedback(
        source: PlayerStreamSource, observedKilobitsPerSecond: Int, transferMilliseconds: Int, bytes: Int64,
        stallDelta: Int) -> String? {
        let networkClass = PlaybackEnvironment.current.networkClass
        guard observedKilobitsPerSecond > 0 || bytes > 0 || stallDelta > 0 else { return nil }
        guard let videoURL = source.videoURL ?? source.audioURL else { return nil }
        PlaybackURLPreferenceStore.shared.recordPlaybackFeedback(
            url: videoURL, observedKilobitsPerSecond: max(observedKilobitsPerSecond, 0),
            transferMilliseconds: max(transferMilliseconds, 0), bytes: max(bytes, 0), stallCount: stallDelta,
            networkClass: networkClass)
        if stallDelta > 0, let audioURL = source.audioURL, audioURL.host?.lowercased() != videoURL.host?.lowercased() {
            PlaybackURLPreferenceStore.shared.recordPlaybackFeedback(
                url: audioURL, observedKilobitsPerSecond: 0, transferMilliseconds: max(transferMilliseconds, 0),
                bytes: 0, stallCount: stallDelta, networkClass: networkClass)
        }
        if stallDelta > 0 {
            let videoHost = videoURL.host
            let audioHost = source.audioURL?.host
            Task {
                await HLSSourcePreferenceCache.shared.recordSessionAvoidance(
                    host: videoHost, reason: "accesslog-stall-\(stallDelta)", metricsID: source.metricsID,
                    title: source.title, networkClass: networkClass)
                if audioHost?.lowercased() != videoHost?.lowercased() {
                    await HLSSourcePreferenceCache.shared.recordSessionAvoidance(
                        host: audioHost, reason: "accesslog-stall-\(stallDelta)", metricsID: source.metricsID,
                        title: source.title, networkClass: networkClass)
                }
            }
        }
        return videoURL.host
    }
    func observeLayerReadyForDisplay(_ layer: AVPlayerLayer) {
        layerReadyForDisplayObserver = layer.observe(\.isReadyForDisplay, options: [.new]) { [weak self] layer, _ in
            guard layer.isReadyForDisplay else { return }
            let layerIdentity = ObjectIdentifier(layer)
            Task { @MainActor [weak self] in
                guard let self, !self.isStopped, self.isCurrentPlayerLayer(layerIdentity),
                    self.player.currentItem === self.playerItem else { return }
                self.reportFirstFrameIfPossible()
            }
        }
    }
    func observeControllerReadyForDisplay(_ controller: AVPlayerViewController) {
        guard controllerReadyForDisplayObserver == nil else { return }
        controllerReadyForDisplayObserver = controller.observe(\.isReadyForDisplay, options: [.new]) {
            [weak self] controller, _ in
            let controllerIdentity = ObjectIdentifier(controller)
            Task { @MainActor [weak self, weak controller] in
                guard let self, controller?.isReadyForDisplay == true, !self.isStopped,
                    self.isCurrentPlayerViewController(controllerIdentity), self.player.currentItem === self.playerItem
                else { return }
                self.reportFirstFrameIfPossible()
            }
        }
    }
    func ensurePeriodicTimeObserver() {
        guard periodicTimeObserver == nil else { return }
        periodicTimeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { [weak self] time in
            let seconds = time.seconds
            MainActor.assumeIsolated {
                guard let self, !self.isStopped, self.player.currentItem === self.playerItem else { return }
                self.reportFirstFrameIfPossible(currentTime: self.displayTime(fromPlayerTime: seconds))
            }
        }
    }
    func removePeriodicTimeObserver() {
        guard let periodicTimeObserver else { return }
        player.removeTimeObserver(periodicTimeObserver)
        self.periodicTimeObserver = nil
    }
    func removeCurrentItemObservers() {
        itemObservers.removeAll()
        itemNotificationObservers.forEach { NotificationCenter.default.removeObserver($0) }
        itemNotificationObservers.removeAll()
    }
    func beginSeekTransaction(targetDisplayTime: TimeInterval?) -> Int {
        seekGeneration &+= 1
        isPerformingSeek = true
        if let targetDisplayTime, targetDisplayTime.isFinite, targetDisplayTime >= 0 {
            seekProtectionTargetTime = targetDisplayTime
        } else { seekProtectionTargetTime = nil }
        idleVideoOutputDetachTask?.cancel()
        idleVideoOutputDetachTask = nil
        if let item = player.currentItem { ensureVideoOutputAttached(to: item) }
        if let item = player.currentItem, let source {
            applySeekProtection(to: item, source: source, shouldRecordMetric: true)
        }
        onLoadingProgressChange?(0.12)
        syncProxyPlaybackTransferState(bufferAheadOverride: 0)
        return seekGeneration
    }
    func finishSeekTransaction(generation: Int, finished: Bool, shouldResume: Bool) {
        guard !isStopped else { return }
        guard generation == seekGeneration else { return }
        isPerformingSeek = false
        if finished { lastSeekFinishedAt = CACurrentMediaTime() }
        if let item = player.currentItem { updateLoadingProgress(for: item) } else { syncProxyPlaybackTransferState() }
        guard finished else {
            shouldPrerollPausedRecoveryAfterSeek = false
            releaseSeekProtection(reason: "cancelled")
            return }
        guard shouldResume else {
            releaseSeekProtection(reason: "paused")
            startPausedRecoveryPrerollIfNeeded()
            return }
        shouldPrerollPausedRecoveryAfterSeek = false
        scheduleSeekProtectionRelease(generation: generation)
        beginPlayback()
        if let item = player.currentItem { maybeReleaseSeekProtectionIfReady(for: item, reason: "finish") }
    }
    func startPausedRecoveryPrerollIfNeeded() {
        guard shouldPrerollPausedRecoveryAfterSeek else { return }
        shouldPrerollPausedRecoveryAfterSeek = false
        guard !isStopped, !wantsPlayback, let item = playerItem, player.currentItem === item else { return }
        let generation = playbackGeneration
        let startedAt = CACurrentMediaTime()
        player.preroll(atRate: max(currentRate, 1)) { [weak self, weak item] finished in
            Task { @MainActor [weak self, weak item] in
                guard let self, let item, finished, !self.wantsPlayback, self.isCurrentPlaybackGeneration(generation),
                    self.isCurrentPlayerItem(item) else { return }
                self.onLoadingProgressChange?(0.92)
                self.publishPlaybackState(.ready)
                self.recoverSurface()
                self.deactivateAudioSessionIfPossible()
                guard let source = self.source else { return }
                self.recordPrepareStage(source: source, stage: "paused-recovery-preroll", startedAt: startedAt)
            }
        }
    }
    var shouldReportRenderedVideoTimeForSeekRecovery: Bool {
        guard source?.playbackContentMode != .audioOnly else { return false }
        if isPerformingSeek || isSeekProtectionActive || viewModel?.isUserSeeking == true { return true }
        guard let lastSeekFinishedAt else { return false }
        return CACurrentMediaTime() - lastSeekFinishedAt <= 1.2
    }
    func applySeekProtection(to item: AVPlayerItem, source: PlayerStreamSource, shouldRecordMetric: Bool) {
        guard !isDirectLiveHLS else { return }
        let wasActive = isSeekProtectionActive
        isSeekProtectionActive = true
        seekProtectionAppliedAt = CACurrentMediaTime()
        #if DEBUG
            debugSeekProtectionTraceID = debugRecoveryTraceID
            debugRecoveryEvent("seekProtectOn", fields: [:])
        #endif
        seekProtectionReleaseTask?.cancel()
        seekProtectionReleaseTask = nil
        let environment = PlaybackEnvironment.current
        let currentBuffer = preferredForwardBufferDuration(for: source, environment: environment)
        let protectedBuffer = min(max(currentBuffer, 3.0), 6.0)
        item.preferredForwardBufferDuration = protectedBuffer
        if !wasActive { automaticallyWaitsBeforeSeekProtection = player.automaticallyWaitsToMinimizeStalling }
        player.automaticallyWaitsToMinimizeStalling = NativePlaybackControlsExperiment.stored()
        if manualPreferredPeakBitRate == nil,
            Self.shouldApplyAutomaticPeakBitRateCap(usesLocalHLSBridge: hlsBridge != nil),
            let bandwidth = source.videoStream?.bandwidth, bandwidth > 0
        {
            let multiplier: Double = currentRate >= 1.75 ? 0.9 : 1.0
            item.preferredPeakBitRate = Double(bandwidth) * multiplier
        }
        guard shouldRecordMetric, !wasActive else { return }
        PlayerMetricsLog.record(.network, metricsID: source.metricsID, title: source.title, message:
                "seekProtect=on buffer=\(String(format: "%.1f", protectedBuffer))s peak=\(Int(item.preferredPeakBitRate.rounded()))"
        )
    }
    private func scheduleSeekProtectionRelease(generation: Int) {
        seekProtectionReleaseTask?.cancel()
        seekProtectionReleaseTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: Self.seekProtectionReleaseDelayNanoseconds)
            guard let self, !Task.isCancelled, !self.isStopped, generation == self.seekGeneration else { return }
            self.releaseSeekProtection(reason: "timeout")
        }
    }
    private func releaseSeekProtection(reason: String) {
        guard isSeekProtectionActive else { return }
        #if DEBUG
            RecoveryTraceStore.shared.event(debugSeekProtectionTraceID, "seekProtectOff", fields: ["reason": reason])
            debugSeekProtectionTraceID = nil
        #endif
        isSeekProtectionActive = false
        seekProtectionReleaseTask?.cancel()
        seekProtectionReleaseTask = nil
        let elapsedMilliseconds = seekProtectionAppliedAt.map {
            Int(PlayerMetricsLog.elapsedMilliseconds(since: $0).rounded())
        }
        seekProtectionTargetTime = nil
        seekProtectionAppliedAt = nil
        if let automaticallyWaitsBeforeSeekProtection {
            player.automaticallyWaitsToMinimizeStalling = automaticallyWaitsBeforeSeekProtection
            self.automaticallyWaitsBeforeSeekProtection = nil
        } else { player.automaticallyWaitsToMinimizeStalling = !isStartupFastStartActive && !isDirectLiveHLS }
        guard let item = player.currentItem, let source else { return }
        configureStartupBuffering(for: item, source: source)
        applyRateAwareBuffering()
        scheduleIdleVideoOutputDetach(afterNanoseconds: 1_350_000_000, reason: "seekRecoveryEnded")
        PlayerMetricsLog.record(.network, metricsID: source.metricsID, title: source.title, message:
                "seekProtect=off reason=\(reason) elapsed=\(elapsedMilliseconds.map { "\($0)ms" } ?? "-") buffer=\(String(format: "%.1f", item.preferredForwardBufferDuration))s peak=\(Int(item.preferredPeakBitRate.rounded()))"
        )
    }
    func scheduleTerminalStallWatchdog(reason: String) {
        guard terminalStallTask == nil, wantsPlayback, !isPerformingSeek, !isSeekProtectionActive, player.rate == 0,
            player.timeControlStatus == .waitingToPlayAtSpecifiedRate, let item = player.currentItem,
            isCurrentPlayerItem(item), item.status == .readyToPlay, !item.isPlaybackLikelyToKeepUp else { return }
        terminalStallGeneration &+= 1
        let stallGeneration = terminalStallGeneration
        let generation = playbackGeneration
        let startedAt = CACurrentMediaTime()
        terminalStallTask = Task { @MainActor [weak self, weak item] in
            try? await Task.sleep(nanoseconds: Self.terminalStallDelayNanoseconds)
            guard let self else { return }
            defer { if self.terminalStallGeneration == stallGeneration { self.terminalStallTask = nil } }
            guard let item, !Task.isCancelled, self.terminalStallGeneration == stallGeneration,
                self.shouldTreatPlaybackAsTerminallyStalled(item: item, generation: generation) else { return }
            await self.handleTerminalPlaybackStall(item: item, reason: reason, startedAt: startedAt)
        }
    }
    func cancelTerminalStallWatchdog() {
        terminalStallGeneration &+= 1
        terminalStallTask?.cancel()
        terminalStallTask = nil
    }
    private func shouldTreatPlaybackAsTerminallyStalled(item: AVPlayerItem, generation: Int) -> Bool {
        guard isCurrentPlaybackGeneration(generation), isCurrentPlayerItem(item), wantsPlayback, !isPerformingSeek,
            !isSeekProtectionActive, player.rate == 0, player.timeControlStatus == .waitingToPlayAtSpecifiedRate,
            item.status == .readyToPlay, !item.isPlaybackLikelyToKeepUp else { return false }
        return bufferAhead(for: item) < 0.45
    }
    private func handleTerminalPlaybackStall(item: AVPlayerItem, reason: String, startedAt: CFTimeInterval) async {
        guard isCurrentPlayerItem(item), let source else { return }
        let elapsedMilliseconds = Int(PlayerMetricsLog.elapsedMilliseconds(since: startedAt).rounded())
        let message = "播放长时间无进展"
        lastPlaybackFailureReason = HLSBridgeFailureReason(
            layer: .avPlayerItem, category: .terminalStall, statusCode: nil,
            urlHost: source.videoURL?.host?.lowercased(), rangeDescription: nil, underlyingDescription: message)
        PlayerMetricsLog.logger.error(
            "avPlayerTerminalStall reason=\(reason, privacy: .public) elapsedMs=\(elapsedMilliseconds, privacy: .public) id=\(source.metricsID, privacy: .public)"
        )
        PlayerMetricsLog.record(.network, metricsID: source.metricsID, title: source.title, message:
                "terminalStall reason=\(reason) elapsed=\(elapsedMilliseconds)ms buffer=\(String(format: "%.2fs", bufferAhead(for: item)))"
        )
        if await recoverFromPlaybackFailureIfPossible(
            item: item, errorMessage: message, reason: "terminalStall-\(reason)")
        { return }
        guard isCurrentPlayerItem(item) else { return }
        publishPlaybackState(.failed(message))
    }
    func handleLoadedTimeRangesChanged(for item: AVPlayerItem) {
        updateLoadingProgress(for: item)
        if wantsPlayback, player.timeControlStatus == .waitingToPlayAtSpecifiedRate, !item.isPlaybackLikelyToKeepUp {
            scheduleTerminalStallWatchdog(reason: "buffer-waiting")
        } else if player.rate > 0 || item.isPlaybackLikelyToKeepUp { cancelTerminalStallWatchdog() }
        maybeReleaseSeekProtectionIfReady(for: item, reason: "buffer")
    }
    func maybeReleaseSeekProtectionIfReady(for item: AVPlayerItem? = nil, reason: String) {
        guard isSeekProtectionActive, !isPerformingSeek else { return }
        let resolvedItem = item ?? player.currentItem
        guard let resolvedItem, player.currentItem === resolvedItem else { return }
        if player.timeControlStatus == .playing {
            releaseSeekProtection(reason: reason)
            return }
        if resolvedItem.isPlaybackLikelyToKeepUp {
            releaseSeekProtection(reason: reason)
            return }
        guard let targetTime = seekProtectionTargetTime else { return }
        let coverage = seekProtectionBufferCoverage(for: resolvedItem, around: targetTime)
        guard coverage >= 0.62 else { return }
        releaseSeekProtection(reason: "\(reason)-coverage\(Int((coverage * 100).rounded()))")
    }
    private func seekProtectionBufferCoverage(for item: AVPlayerItem, around targetTime: TimeInterval) -> Double {
        PlayerPlaybackSnapshot(currentTime: nil, duration: nil, isPlaying: player.rate > 0, isSeekable: true,
            bufferedRanges: bufferedRanges(for: item)
        ).bufferedCoverageProgress(around: targetTime, preroll: 0.25, forward: 1.45)
    }
    private func updateLoadingProgress(for item: AVPlayerItem) {
        guard player.currentItem === item else { return }
        let bufferAhead = bufferAhead(for: item)
        let targetBuffer = max(item.preferredForwardBufferDuration, 1)
        let progress = min(max(bufferAhead / targetBuffer, item.isPlaybackBufferEmpty ? 0 : 0.12), 1)
        onLoadingProgressChange?(progress)
        syncProxyPlaybackTransferState(bufferAheadOverride: bufferAhead)
    }
    func syncProxyPlaybackTransferState(bufferAheadOverride: TimeInterval? = nil) {
        guard let hlsBridge else { return }
        let ahead: TimeInterval
        if let bufferAheadOverride {
            ahead = bufferAheadOverride
        } else if let item = player.currentItem {
            ahead = bufferAhead(for: item)
        } else {
            ahead = 0
        }
        let effectiveRate = Double(max(currentRate, player.rate, 0.5))
        hlsBridge.updatePlaybackTransferState(
            bufferAheadSeconds: ahead, playbackRate: effectiveRate, isSeeking: isPerformingSeek)
    }
    func bufferAhead(for item: AVPlayerItem) -> TimeInterval {
        guard player.currentItem === item else { return 0 }
        let currentSeconds = player.currentTime().seconds
        guard currentSeconds.isFinite, currentSeconds >= 0 else { return 0 }
        let ranges = item.loadedTimeRanges.map(\.timeRangeValue).compactMap {
            range -> (start: TimeInterval, end: TimeInterval)? in
            let start = range.start.seconds
            let end = range.end.seconds
            guard start.isFinite, end.isFinite, end > start else { return nil }
            return (start, end)
        }.sorted { lhs, rhs in
            if lhs.start == rhs.start { return lhs.end < rhs.end }
            return lhs.start < rhs.start
        }
        guard !ranges.isEmpty else { return 0 }
        let tolerance = Self.loadedRangeContinuityTolerance
        guard let containingIndex = ranges.firstIndex(where: { range in
                range.start - tolerance <= currentSeconds && currentSeconds <= range.end + tolerance
            }) else { return 0 }
        var bufferedEnd = max(ranges[containingIndex].end, currentSeconds)
        for range in ranges[(containingIndex + 1)...] {
            guard range.start <= bufferedEnd + tolerance else { break }
            bufferedEnd = max(bufferedEnd, range.end)
        }
        return max(bufferedEnd - currentSeconds, 0)
    }
    func bufferedRanges(for item: AVPlayerItem) -> [PlayerBufferedRange] {
        item.loadedTimeRanges.map(\.timeRangeValue).compactMap { range -> PlayerBufferedRange? in
            let start = displayTime(fromPlayerTime: range.start.seconds)
            let end = displayTime(fromPlayerTime: range.end.seconds)
            guard start.isFinite, end.isFinite, end > start else { return nil }
            return PlayerBufferedRange(start: max(start, 0), end: max(end, 0))
        }
    }
    func handleTimeControlStatus(_ status: AVPlayer.TimeControlStatus) {
        guard !isStopped, player.currentItem != nil else { return }
        switch status {
        case .paused: handlePausedTimeControlStatus(itemStatus: player.currentItem?.status)
        case .waitingToPlayAtSpecifiedRate: if wantsPlayback || isPerformingSeek {
                publishPlaybackState(.buffering)
                scheduleTerminalStallWatchdog(reason: "timeControl-waiting")
            }
        case .playing: guard player.timeControlStatus == .playing, player.rate > 0 else { return }
            if isWithinExplicitPauseKVOGrace {
                player.rate = 0
                player.pause()
                return
            }
            hasObservedActivePlaybackForCurrentIntent = true
            cancelTerminalStallWatchdog()
            updatePlaybackIntent(true)
            publishPlaybackState(.playing)
            reportFirstFrameIfPossible()
            maybeReleaseSeekProtectionIfReady(reason: "playing")
        @unknown default: break
        }
    }
    func handlePausedTimeControlStatus(itemStatus: AVPlayerItem.Status?) {
        if wantsPlayback, isWithinBackgroundSurfaceSuspendGrace, itemStatus == .readyToPlay {
            PlayerMetricsLog.logger.info("avPlayerBackgroundSurfaceSuspend ignoring transient pause")
            beginPlayback()
            publishPlaybackState(.buffering)
            return
        }
        if Self.shouldTreatExternalPauseAsPausedIntent(
            wantsPlayback: wantsPlayback, hasObservedActivePlayback: hasObservedActivePlaybackForCurrentIntent,
            isPerformingSeek: isPerformingSeek, isAwaitingAudioSessionActivation: isAwaitingAudioSessionActivation,
            isAudioSessionDeactivating: audioSession.isDeactivating, lastPlaybackState: lastPlaybackState,
            itemStatus: itemStatus) {
            hasObservedActivePlaybackForCurrentIntent = false
            cancelTerminalStallWatchdog()
            updatePlaybackIntent(false)
            publishPlaybackState(.paused)
            return }
        if isPerformingSeek || wantsPlayback {
            publishPlaybackState(.buffering)
        } else {
            cancelTerminalStallWatchdog()
            updatePlaybackIntent(false)
            publishPlaybackState(.paused)
        }
    }
    nonisolated static func shouldTreatExternalPauseAsPausedIntent(
        wantsPlayback: Bool, hasObservedActivePlayback: Bool, isPerformingSeek: Bool,
        isAwaitingAudioSessionActivation: Bool, isAudioSessionDeactivating: Bool,
        lastPlaybackState: PlayerEnginePlaybackState, itemStatus: AVPlayerItem.Status?) -> Bool {
        wantsPlayback && hasObservedActivePlayback && !isPerformingSeek && !isAwaitingAudioSessionActivation
            && !isAudioSessionDeactivating && lastPlaybackState != .ended && itemStatus == .readyToPlay
    }
    func updatePlaybackIntent(_ wantsPlayback: Bool) {
        guard self.wantsPlayback != wantsPlayback else { return }
        self.wantsPlayback = wantsPlayback
        onPlaybackIntentChange?(wantsPlayback)
    }
    func reportFirstFrameIfPossible(currentTime: TimeInterval? = nil) {
        guard !isStopped, let item = player.currentItem else { return }
        guard !didReportFirstFrame else { return }
        if source?.playbackContentMode == .audioOnly {
            guard item.status == .readyToPlay, player.rate > 0 || player.timeControlStatus == .playing else { return }
            didReportFirstFrame = true
            hlsBridge?.endStartupMediaHedge()
            cancelTerminalStallWatchdog()
            cancelFirstFrameWatchdog()
            removePeriodicTimeObserver()
            let resolvedTime = currentTime ?? displayTime(fromPlayerTime: player.currentTime().seconds)
            onFirstFrame?(resolvedTime.isFinite ? max(resolvedTime, 0) : 0)
            restoreSteadyStateBufferingAfterFirstFrame()
            return }
        let isBaseLayerReady = playerViewController?.isReadyForDisplay == true || playerLayer?.isReadyForDisplay == true
        // A layer can retain `isReadyForDisplay == true` across a long lock or an
        // item replacement even while it has no fresh drawable. Pair it with a
        // new video-output frame so first-frame and recovery state cannot expose
        // a black AVPlayerLayer prematurely.
        let hasFreshBaseVideoFrame =
            sampledRenderedVideoTime(cachesFrameImage: true, prefersAsyncFrameCache: true) != nil
        guard isBaseLayerReady && hasFreshBaseVideoFrame else {
            if isBaseLayerReady && !hasFreshBaseVideoFrame {
                startShortFirstFrameProbeIfNeeded()
            }
            return
        }
        didReportFirstFrame = true
        hlsBridge?.endStartupMediaHedge()
        cancelFirstFrameProbe()
        cancelTerminalStallWatchdog()
        cancelFirstFrameWatchdog()
        removePeriodicTimeObserver()
        if let currentItemCreatedAt, hlsBridge != nil {
            let requests = hlsBridge?.requestCountSnapshot() ?? (total: 0, manifests: 0)
            PlayerMetricsLog.logger.info(
                "[DASH-HLS] firstFrame elapsedMs=\(PlayerMetricsLog.elapsedMilliseconds(since: currentItemCreatedAt), format: .fixed(precision: 1), privacy: .public) localhostTotal=\(requests.total, privacy: .public) localhostManifests=\(requests.manifests, privacy: .public)"
            )
        }
        if asyncFirstFrameSeedTask == nil, lastVideoFrameImage == nil {
            scheduleRecoveryFrameCacheSeed()
        } else if asyncFirstFrameSeedTask == nil {
            didAttemptInitialRecoveryFrameSeed = true
            detachVideoOutputIfIdle(reason: "firstFrameReady")
        }
        let resolvedTime = currentTime ?? displayTime(fromPlayerTime: player.currentTime().seconds)
        onFirstFrame?(resolvedTime.isFinite ? max(resolvedTime, 0) : 0)
        restoreSteadyStateBufferingAfterFirstFrame()
    }
    private static let firstFrameProbeIntervalNanoseconds: UInt64 = 25_000_000
    private static let firstFrameProbeMaxWindowSeconds: TimeInterval = 0.30

    private func startShortFirstFrameProbeIfNeeded() {
        guard firstFrameProbeTask == nil, !didReportFirstFrame, !isStopped,
            let item = playerItem, player.currentItem === item else { return }
        let generation = playbackGeneration
        let startedAt = CACurrentMediaTime()
        firstFrameProbeTask = Task { @MainActor [weak self, weak item] in
            defer {
                if let self, self.isCurrentPlaybackGeneration(generation) {
                    self.firstFrameProbeTask = nil
                }
            }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: Self.firstFrameProbeIntervalNanoseconds)
                guard let self, !Task.isCancelled, !self.isStopped, !self.didReportFirstFrame,
                    self.isCurrentPlaybackGeneration(generation),
                    let item, self.playerItem === item, self.player.currentItem === item
                else { return }
                self.reportFirstFrameIfPossible()
                if self.didReportFirstFrame || CACurrentMediaTime() - startedAt >= Self.firstFrameProbeMaxWindowSeconds {
                    return
                }
            }
        }
    }

    func cancelFirstFrameProbe() {
        firstFrameProbeTask?.cancel()
        firstFrameProbeTask = nil
    }

    private func scheduleRecoveryFrameCacheSeed() {
        guard lastVideoFrameImage == nil else {
            recoveryFrameCacheTask?.cancel()
            recoveryFrameCacheTask = nil
            didAttemptInitialRecoveryFrameSeed = true
            detachVideoOutputIfIdle(reason: "recoverySeedAlreadyCached")
            return }
        recoveryFrameCacheTask?.cancel()
        let generation = playbackGeneration
        let item = playerItem
        recoveryFrameCacheTask = Task { @MainActor [weak self, weak item] in
            // The output may not be readable in the same run loop as the layer's
            // first drawable. A few short retries provide a frame for lock-screen
            // recovery without synchronously running CIContext.createCGImage on @MainActor.
            for delay: UInt64 in [40_000_000, 140_000_000, 420_000_000, 900_000_000] {
                try? await Task.sleep(nanoseconds: delay)
                guard let self, !Task.isCancelled, self.isCurrentPlaybackGeneration(generation),
                    self.playerItem === item, self.player.currentItem === item else { return }
                if self.lastVideoFrameImage != nil {
                    self.recoveryFrameCacheTask = nil
                    self.didAttemptInitialRecoveryFrameSeed = true
                    self.detachVideoOutputIfIdle(reason: "recoverySeedCached")
                    return }
                if self.asyncFirstFrameSeedTask != nil { continue }
                _ = self.seedRecoveryFrameImageAsynchronouslyFromCurrentVideoOutput()
            }
            guard let self, self.isCurrentPlaybackGeneration(generation) else { return }
            self.recoveryFrameCacheTask = nil
            self.didAttemptInitialRecoveryFrameSeed = true
            self.detachVideoOutputIfIdle(reason: "recoverySeedExhausted")
        }
    }
    func scheduleFirstFrameWatchdogIfNeeded(reason: String) {
        guard firstFrameWatchdogTask == nil, !didReportFirstFrame, wantsPlayback, source?.dynamicRange.isHDR == true,
            let item = player.currentItem, isCurrentPlayerItem(item) else { return }
        firstFrameWatchdogGeneration &+= 1
        let generation = playbackGeneration
        let watchdogGeneration = firstFrameWatchdogGeneration
        let startedAt = CACurrentMediaTime()
        firstFrameWatchdogTask = Task { @MainActor [weak self, weak item] in
            try? await Task.sleep(nanoseconds: Self.hdrFirstFrameTimeoutNanoseconds)
            guard let self else { return }
            defer { if self.firstFrameWatchdogGeneration == watchdogGeneration { self.firstFrameWatchdogTask = nil } }
            guard let item, !Task.isCancelled, !self.didReportFirstFrame, self.wantsPlayback,
                self.isCurrentPlaybackGeneration(generation), self.isCurrentPlayerItem(item),
                self.source?.dynamicRange.isHDR == true else { return }
            await self.handleHDRFirstFrameTimeout(item: item, reason: reason, startedAt: startedAt)
        }
    }
    func cancelFirstFrameWatchdog() {
        cancelFirstFrameProbe()
        firstFrameWatchdogGeneration &+= 1
        firstFrameWatchdogTask?.cancel()
        firstFrameWatchdogTask = nil
    }
    private func handleHDRFirstFrameTimeout(item: AVPlayerItem, reason: String, startedAt: CFTimeInterval) async {
        guard isCurrentPlayerItem(item), let source else { return }
        let elapsedMilliseconds = Int(PlayerMetricsLog.elapsedMilliseconds(since: startedAt).rounded())
        let dynamicRangeTitle = source.dynamicRange == .dolbyVision ? "杜比视界" : "HDR"
        let message = "\(dynamicRangeTitle) 首帧超时"
        lastPlaybackFailureReason = HLSBridgeFailureReason(
            layer: .avPlayerItem, category: .decoderFailed, statusCode: nil,
            urlHost: source.videoURL?.host?.lowercased(), rangeDescription: nil, underlyingDescription: message)
        PlayerMetricsLog.logger.error(
            "avPlayerHDRFirstFrameTimeout dynamicRange=\(source.dynamicRange.rawValue, privacy: .public) reason=\(reason, privacy: .public) elapsedMs=\(elapsedMilliseconds, privacy: .public) id=\(source.metricsID, privacy: .public)"
        )
        PlayerMetricsLog.record(.network, metricsID: source.metricsID, title: source.title, message:
                "hdrFirstFrameTimeout dynamicRange=\(source.dynamicRange.rawValue) reason=\(reason) elapsed=\(elapsedMilliseconds)ms status=\(item.status.rawValue) keepUp=\(item.isPlaybackLikelyToKeepUp) buffer=\(String(format: "%.2fs", bufferAhead(for: item)))"
        )
        if await recoverFromPlaybackFailureIfPossible(item: item, errorMessage: message, reason: "hdrFirstFrameTimeout")
        { return }
        publishPlaybackState(.failed(message))
    }
    private func restoreSteadyStateBufferingAfterFirstFrame() {
        didPromoteFromStandbyPrewarm = false
        guard isStartupFastStartActive else { return }
        isStartupFastStartActive = false
        // Live startup can play immediately. Once a frame is visible, AVPlayer
        // must retain playback intent and resume on its own if the buffer runs out.
        player.automaticallyWaitsToMinimizeStalling = true
        guard !isSeekProtectionActive, let item = player.currentItem, let source = self.source else { return }
        configureStartupBuffering(for: item, source: source)
        applyRateAwareBuffering()
        scheduleIdleVideoOutputDetach(afterNanoseconds: 1_350_000_000, reason: "seekRecoveryEnded")
        PlayerMetricsLog.record(.startupBreakdown, metricsID: source.metricsID, title: source.title, message:
                "bridge=steadyBuffer buffer=\(String(format: "%.2fs", item.preferredForwardBufferDuration)) waits=\(player.automaticallyWaitsToMinimizeStalling)"
        )
    }
    func publishPlaybackState(_ state: PlayerEnginePlaybackState) {
        switch state {
        case .buffering, .playing: scheduleFirstFrameWatchdogIfNeeded(reason: "state")
        default: break
        }
        guard state != lastPlaybackState else { return }
        lastPlaybackState = state
        onPlaybackStateChange?(state)
    }
    func resolvedDuration(durationHint: TimeInterval?) -> TimeInterval {
        let itemDuration = player.currentItem?.duration.seconds ?? 0
        if mediaTimeOffset > 0 {
            if let durationHint, durationHint > 0 { return durationHint }
            if let sourceDurationHint = source?.durationHint, sourceDurationHint > 0 { return sourceDurationHint }
            if itemDuration.isFinite, itemDuration > mediaTimeOffset { return itemDuration - mediaTimeOffset }
        }
        if itemDuration.isFinite, itemDuration > 0 { return itemDuration }
        return durationHint ?? source?.durationHint ?? 0
    }
    func alignedInteractiveSeekTime(_ displayTime: TimeInterval) -> TimeInterval {
        guard displayTime.isFinite, displayTime > 0 else { return 0 }
        guard let alignedTime = hlsBridge?.alignedSeekTime(near: displayTime), alignedTime.isFinite, alignedTime >= 0
        else { return displayTime }
        return alignedTime
    }
    func warmSeekTargetIfNeeded(_ displayTime: TimeInterval) {
        guard displayTime.isFinite, displayTime >= 0 else { return }
        guard let hlsBridge else { return }
        let metricsID = source?.metricsID
        #if DEBUG
            let recoveryTraceID = debugRecoveryTraceID
            RecoveryTraceStore.shared.event(recoveryTraceID, "seekWarmStarted", fields: ["target": String(displayTime)])
        #else
            let recoveryTraceID: String? = nil
        #endif
        seekWarmups.update(hlsBridge.seekTargets(around: displayTime)) { target in
            await hlsBridge.warmSeekTarget(target, around: displayTime, metricsID: metricsID,
                recoveryTraceID: recoveryTraceID)
        }
    }
    #if DEBUG
        func debugBeginRecoveryTrace(type: String, at: Double, fields: [String: String]) {
            guard !isStopped, player.currentItem != nil, source?.isLiveStream != true,
                source?.playbackContentMode != .audioOnly else { return }
            debugRecoveryEvent("superseded", fields: [:])
            debugRecoveryType = type
            debugRecoveryStartedAt = at
            debugRecoveryBaseline = displayTime(fromPlayerTime: player.currentTime().seconds)
            debugRecoveryTarget = nil
            debugRecoverySeekCompleted = false
            debugRecoveryPlayAt = nil
            debugRecoveryFrameObserved = false
            debugRecoveryUIRevealed = false
            debugRecoveryVideoObservation = RecoveryVideoObservation()
            debugRecoveryWorkTimings.removeAll(keepingCapacity: true)
            let environment = PlaybackEnvironment.current
            let flags = NetworkPathSnapshot.shared.recoveryDiagnosticsFlags
            var context = fields
            context["networkClass"] = String(describing: environment.networkClass)
            context["isConstrained"] = flags.map { String($0.isConstrained) } ?? "-"
            context["isExpensive"] = flags.map { String($0.isExpensive) } ?? "-"
            context["lowPowerMode"] = String(environment.isLowPowerModeEnabled)
            context["currentTime"] = String(debugRecoveryBaseline)
            context["frameObservation"] = "videoOutput+surfaceReady"
            if let item = player.currentItem {
                let coverage = RecoveryTraceDiagnostics.bufferCoverage(currentTime: player.currentTime().seconds,
                    ranges: item.loadedTimeRanges.map { value in
                        let range = value.timeRangeValue
                        return .init(start: range.start.seconds, duration: range.duration.seconds)
                    })
                context["bufferAheadAtResume"] = String(coverage.ahead)
                context["bufferCoveredAtResume"] = String(coverage.covered)
            }
            debugRecoveryTraceID = RecoveryTraceStore.shared.start(
                type: type, metricsID: source?.metricsID, at: at, fields: context)
            hlsBridge?.debugAttachRecovery(traceID: debugRecoveryTraceID, target: nil)
        }
        func debugRecoveryEvent(_ name: String, fields: [String: String] = [:]) {
            guard let id = debugRecoveryTraceID else { return }
            if debugRecoveryType == "userSeek", ["uiReveal", "sessionEnded", "superseded"].contains(name) {
                debugRecordRecoveryVideoObservationSummary(traceID: id, boundary: name)
            }
            RecoveryTraceStore.shared.event(id, name, fields: fields)
            if name == "uiReveal" { debugRecoveryUIRevealed = true }
            if name == "sessionEnded" || name == "superseded" || (name == "uiReveal" && debugRecoveryFrameObserved) {
                debugRecoveryFrameTask?.cancel()
                debugRecoveryFrameTask = nil
                hlsBridge?.debugDetachRecovery(traceID: id)
                debugRecoveryTraceID = nil
            }
        }
        func debugObserveRecoveryStatus(_ status: AVPlayer.TimeControlStatus, reason: String?, at: Double) {
            guard let id = debugRecoveryTraceID, at >= debugRecoveryStartedAt else { return }
            let event = status == .playing ? "playing" : status == .waitingToPlayAtSpecifiedRate ? "waiting" : "paused"
            // Discard queued status callbacks from before the trace's playback command.
            if event == "playing", debugRecoveryPlayAt.map({ at < $0 }) ?? true { return }
            RecoveryTraceStore.shared.event(id, event, at: at, fields: ["reason": reason ?? "-"])
            RecoveryTraceStore.shared.event(id, "waitingReason", at: at, fields: ["reason": reason ?? "-"])
        }
        func debugStartRecoveryFrameObservation() {
            guard let id = debugRecoveryTraceID, !debugRecoveryFrameObserved, debugRecoveryFrameTask == nil else {
                return }
            debugRecoveryFrameTask = Task { @MainActor [weak self] in
                // Short-lived DEBUG sampling uses the existing output; no image conversion or rendering changes.
                for _ in 0..<900 {
                    guard !Task.isCancelled, self?.debugPollRecoveryFrame(traceID: id) == true else { return }
                    try? await Task.sleep(nanoseconds: 16_666_667)
                }
                self?.debugRecoveryEvent("frameObservationTimeout", fields: [:])
                self?.debugRecoveryEvent("sessionEnded", fields: ["reason": "frameObservationTimeout"])
            }
        }
        func debugObserveRecoveryVideoSample(_ frameTime: Double?, origin: RecoveryVideoObservation.Origin) {
            guard let id = debugRecoveryTraceID, debugRecoveryType == "userSeek", debugRecoverySeekCompleted,
                debugRecoveryPlayAt != nil else { return }
            let surfaceReady = playerViewController?.isReadyForDisplay == true || playerLayer?.isReadyForDisplay == true
            let qualifies = frameTime.map {
                    surfaceReady && RecoveryTraceDiagnostics.isRecoveryFrame(
                            type: debugRecoveryType, frameTime: $0, baseline: debugRecoveryBaseline,
                            target: debugRecoveryTarget, seekCompleted: true, playCalled: true)
                } ?? false
            let at = CACurrentMediaTime()
            if let event = debugRecoveryVideoObservation.observe(
                frameTime: frameTime, qualifies: qualifies, origin: origin, at: at) {
                let status = player.timeControlStatus
                let statusLabel =
                    status == .playing ? "playing" : status == .waitingToPlayAtSpecifiedRate ? "waiting" : "paused"
                RecoveryTraceStore.shared.event(id, event, at: at,
                    fields: ["origin": origin.rawValue, "frameTime": frameTime.map { String($0) } ?? "-",
                        "timeControlStatus": statusLabel,
                        "waitingReason": player.reasonForWaitingToPlay?.rawValue ?? "-", "targetWindowSeconds": "0.75",
                        "observation": "videoOutputTimestampNotDisplayPresentation", ])
            }
        }
        func debugRecordRecoveryWork(_ prefix: String, startedAt: Double?) {
            guard debugRecoveryTraceID != nil, let startedAt else { return }
            debugRecoveryWorkTimings[prefix, default: RecoveryWorkTiming()].record(
                startedAt: startedAt, completedAt: CACurrentMediaTime())
        }
        private func debugRecordRecoveryVideoObservationSummary(traceID: String, boundary: String) {
            var fields = debugRecoveryVideoObservation.fields
            for prefix in ["snapshotCopy", "renderedTimeCopy", "frameImageCopy", "debugPollCopy", "frameImageConvert",
                "blackFrameCheck", "surfaceSnapshot", ] {
                fields.merge((debugRecoveryWorkTimings[prefix] ?? RecoveryWorkTiming()).fields(prefix: prefix)) {
                    _, new in new
                }
            }
            fields["workTimingScope"] = "activeRecoveryTraceExistingReads"
            fields["uiRevealMeaning"] = "seekStateClearedNotDisplayPresentation"
            fields["boundary"] = boundary
            RecoveryTraceStore.shared.event(traceID, "videoObservationSummary", fields: fields)
        }
        private func debugPollRecoveryFrame(traceID: String) -> Bool {
            guard debugRecoveryTraceID == traceID, !isStopped, !debugRecoveryFrameObserved, let output = videoOutput,
                player.currentItem === playerItem else { return false }
            let itemTime = output.itemTime(forHostTime: CACurrentMediaTime())
            guard output.hasNewPixelBuffer(forItemTime: itemTime) else {
                debugObserveRecoveryVideoSample(nil, origin: .debugPoll)
                return true
            }
            var displayTime = CMTime.invalid
            let copyStartedAt = CACurrentMediaTime()
            let hasPixelBuffer = output.copyPixelBuffer(forItemTime: itemTime, itemTimeForDisplay: &displayTime) != nil
            debugRecordRecoveryWork("debugPollCopy", startedAt: copyStartedAt)
            debugObserveRecoveryVideoSample(
                hasPixelBuffer && displayTime.isValid ? self.displayTime(fromPlayerTime: displayTime.seconds) : nil,
                origin: .debugPoll)
            guard hasPixelBuffer, displayTime.isValid, displayTime.seconds.isFinite else { return true }
            let frameTime = self.displayTime(fromPlayerTime: displayTime.seconds)
            guard playerViewController?.isReadyForDisplay == true || playerLayer?.isReadyForDisplay == true else {
                return true
            }
            guard RecoveryTraceDiagnostics.isRecoveryFrame(
                    type: debugRecoveryType, frameTime: frameTime, baseline: debugRecoveryBaseline,
                    target: debugRecoveryTarget, seekCompleted: debugRecoverySeekCompleted,
                    playCalled: debugRecoveryPlayAt != nil) else { return true }
            // A cached frame at the old playhead is not evidence of moving/target video.
            guard abs(frameTime - debugRecoveryBaseline) > 0.001 else { return true }
            debugRecoveryFrameObserved = true
            if debugRecoveryType == "manualResume" {
                debugRecordRecoveryVideoObservationSummary(traceID: traceID, boundary: "firstNewFrame")
            }
            RecoveryTraceStore.shared.event(
                traceID, debugRecoveryType == "manualResume" ? "firstNewFrame" : "firstTargetFrame",
                fields: ["frameTime": String(frameTime), "observation": "videoOutput+surfaceReady"])
            debugRecoveryFrameTask = nil
            if debugRecoveryType == "manualResume" || debugRecoveryUIRevealed {
                if debugRecoveryType == "userSeek", debugRecoveryUIRevealed {
                    debugRecordRecoveryVideoObservationSummary(traceID: traceID, boundary: "firstFrameAfterUI")
                }
                hlsBridge?.debugDetachRecovery(traceID: traceID)
                debugRecoveryTraceID = nil
            }
            return false
        }
    #endif
    func playerTime(fromDisplayTime time: TimeInterval) -> TimeInterval {
        guard mediaTimeOffset > 0 else { return time }
        return max(time, 0) + mediaTimeOffset
    }
    func displayTime(fromPlayerTime time: TimeInterval) -> TimeInterval {
        guard time.isFinite, time >= 0 else { return time }
        guard mediaTimeOffset > 0 else { return time }
        return max(time - mediaTimeOffset, 0)
    }
    static func makePreparedItem(
        url: URL, options: [String: Any]? = nil, bridge: LocalHLSBridge? = nil,
        liveProxy: LiveHLSLocalPrefetchProxy? = nil, isDirectLiveHLS: Bool = false,
        source: PlayerStreamSource, traceAsset: String, traceTrack: String, appliesDolbyVision: Bool
    ) -> PreparedPlayerItem {
        let asset = AVURLAsset(url: url, options: options)
        let item = AVPlayerItem(asset: asset)
        #if DEBUG
            PlayerMetricsLog.recordStartupTraceEvent(metricsID: source.metricsID, event: "playerItemCreated",
                fields: ["asset": traceAsset, "track": traceTrack])
        #endif
        if appliesDolbyVision { applyDolbyVisionMetadataPolicy(to: item, source: source) }
        item.preferredForwardBufferDuration =
            isDirectLiveHLS ? 0.5 : PlaybackEnvironment.current.startupForwardBufferDuration
        return PreparedPlayerItem(
            item: item, bridge: bridge, liveProxy: liveProxy, assets: [asset], isDirectLiveHLS: isDirectLiveHLS)
    }
    private static func makeDirectOrProxiedLiveItem(
        url: URL, headers: [String: String], source: PlayerStreamSource, traceTrack: String, appliesDolbyVision: Bool
    ) async -> PreparedPlayerItem {
        let isDirectLiveHLS = source.durationHint == nil
            && (url.isLikelyHLSManifest || (source.isLiveStream && source.isLiveHLS))
        if isDirectLiveHLS,
            LiveHLSLocalPrefetchPolicy.shouldUsePrefetchProxy(
                url: url, isLiveStream: source.isLiveStream, isLiveHLS: source.isLiveHLS,
                formatName: source.liveHLSFormat, environment: .current)
        {
            do {
                let proxy = try LiveHLSLocalPrefetchProxy(
                    primaryURL: url, fallbackURLs: source.liveFallbackURLs, headers: headers,
                    metricsID: source.metricsID, warmStartup: source.liveWarmStartup)
                let localPlaylistURL = try await proxy.start()
                PlayerMetricsLog.logger.info(
                    "[LiveHLSProxy] started id=\(source.metricsID, privacy: .public) host=\(url.host ?? "-", privacy: .public) fallbacks=\(source.liveFallbackURLs.count, privacy: .public)"
                )
                return makePreparedItem(
                    url: localPlaylistURL, options: nil, liveProxy: proxy, isDirectLiveHLS: true, source: source,
                    traceAsset: "liveHLSProxy", traceTrack: traceTrack, appliesDolbyVision: appliesDolbyVision)
            } catch {
                PlayerMetricsLog.logger.error(
                    "[LiveHLSProxy] fallbackDirect id=\(source.metricsID, privacy: .public) error=\(error.localizedDescription, privacy: .public)"
                )
            }
        }
        let directOptions: [String: Any]? = headers.isEmpty ? nil : ["AVURLAssetHTTPHeaderFieldsKey": headers]
        return makePreparedItem(
            url: url, options: directOptions, isDirectLiveHLS: isDirectLiveHLS, source: source,
            traceAsset: isDirectLiveHLS ? "directLiveHLS" : "direct", traceTrack: traceTrack,
            appliesDolbyVision: appliesDolbyVision)
    }
    static func makePlayerItem(source: PlayerStreamSource, onRemoteFailure: HLSRemoteFailureHandler? = nil)
        async throws -> PreparedPlayerItem {
        try enforceHardwareDecodingCompatibility(for: source)
        let headers = source.httpHeaders
        if source.playbackContentMode == .audioOnly {
            guard let audioURL = source.audioURL else { throw BiliHLSManifestBuilderError.missingAudioURL }
            if source.audioStream?.segmentBase?.indexByteRange != nil {
                let manifest = try await BiliHLSManifestBuilder.make(
                    source: source, shouldValidateHardwareDecoding: true, includesAlternateVideoRenditions: false,
                    onRemoteFailure: onRemoteFailure)
                return makePreparedItem(
                    url: manifest.masterPlaylistURL, bridge: manifest.bridge, source: source, traceAsset: "localHLS",
                    traceTrack: "audio", appliesDolbyVision: false)
            }
            return await makeDirectOrProxiedLiveItem(
                url: audioURL, headers: headers, source: source, traceTrack: "audio", appliesDolbyVision: false)
        }
        guard let videoURL = source.videoURL else { throw PlayerEngineError.missingVideoURL }
        if source.audioURL != nil {
            guard let videoStream = source.videoStream, let audioStream = source.audioStream,
                videoStream.segmentBase?.indexByteRange != nil, audioStream.segmentBase?.indexByteRange != nil
            else { throw PlayerEngineError.unsupportedMedia }
            do {
                let manifest = try await BiliHLSManifestBuilder.make(
                    source: source, shouldValidateHardwareDecoding: true, onRemoteFailure: onRemoteFailure)
                guard let bridge = manifest.bridge else { throw PlayerEngineError.unsupportedMedia }
                return makePreparedItem(
                    url: manifest.masterPlaylistURL, bridge: bridge, source: source, traceAsset: "localHLS",
                    traceTrack: "audioVideo", appliesDolbyVision: true)
            } catch {
                PlayerMetricsLog.logger.error(
                    "avPlayerLocalHLSBridgeRejected reason=\(error.localizedDescription, privacy: .public)")
                throw error
            }
        }
        return await makeDirectOrProxiedLiveItem(
            url: videoURL, headers: headers, source: source, traceTrack: "video", appliesDolbyVision: true)
    }
    nonisolated static func applyDolbyVisionMetadataPolicy(to item: AVPlayerItem, source: PlayerStreamSource) {
        guard source.dynamicRange == .dolbyVision else { return }
        if #available(iOS 14.1, *) { item.appliesPerFrameHDRDisplayMetadata = false }
    }
    nonisolated static func enforceHardwareDecodingCompatibility(for source: PlayerStreamSource) throws {
        if source.playbackContentMode == .video {
            if let videoStream = source.videoStream {
                guard videoStream.isHardwareDecodingCompatibleVideo else {
                    PlayerMetricsLog.logger.error(
                        "hardwareDecodeRejected media=video codec=\(videoStream.codecs ?? "-", privacy: .public) codecid=\(videoStream.codecid ?? -1, privacy: .public)"
                    )
                    throw PlayerEngineError.unsupportedMedia
                }
            } else if source.audioURL != nil {
                PlayerMetricsLog.logger.error("hardwareDecodeRejected media=video codec=missing")
                throw PlayerEngineError.unsupportedMedia
            }
        }
        if let audioStream = source.audioStream, !audioStream.isHardwareDecodingCompatibleAudio {
            PlayerMetricsLog.logger.error(
                "hardwareDecodeRejected media=audio codec=\(audioStream.codecs ?? "-", privacy: .public) codecid=\(audioStream.codecid ?? -1, privacy: .public)"
            )
            throw PlayerEngineError.unsupportedMedia
        }
    }
}

struct PreparedPlayerItem {
    let item: AVPlayerItem
    let bridge: LocalHLSBridge?
    var liveProxy: LiveHLSLocalPrefetchProxy? = nil
    let assets: [AVAsset]
    let isDirectLiveHLS: Bool
    let createdAt: CFTimeInterval = CACurrentMediaTime()
}

extension URL {
    fileprivate var isLikelyHLSManifest: Bool {
        pathExtension.localizedCaseInsensitiveCompare("m3u8") == .orderedSame
            || absoluteString.range(of: ".m3u8", options: .caseInsensitive) != nil
    }
}


// Audio and video may cross segment boundaries at different times. Keep the lease
// for each unchanged track so the range cache never loses its last consumer mid-seek.
@MainActor final class HLSSeekWarmups {
    private var tasks: [HLSSeekTarget: Task<Void, Never>] = [:]

    deinit { for task in tasks.values { task.cancel() } }

    func cancelAll() {
        for task in tasks.values { task.cancel() }
        tasks.removeAll()
    }

    func update(_ targets: [HLSSeekTarget], load: @escaping @Sendable (HLSSeekTarget) async -> Void) {
        for key in tasks.keys where !targets.contains(key) {
            tasks.removeValue(forKey: key)?.cancel()
        }
        for target in targets where tasks[target] == nil {
            tasks[target] = Task(priority: .userInitiated) { [weak self] in
                guard !Task.isCancelled else { return }
                await load(target)
                // A later seek may have returned to this key while cancellation was in flight.
                guard !Task.isCancelled else { return }
                self?.tasks[target] = nil
            }
        }
    }
}
