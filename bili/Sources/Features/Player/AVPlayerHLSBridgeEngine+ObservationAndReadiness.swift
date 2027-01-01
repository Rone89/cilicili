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
    func isCurrentPlaybackGeneration(_ generation: Int) -> Bool {
        !isStopped && generation == playbackGeneration
    }
    func isCurrentPlayerItem(_ item: AVPlayerItem) -> Bool {
        !isStopped && player.currentItem === item && playerItem === item
    }
    func scheduleItemReadinessTimeout(for item: AVPlayerItem, generation: Int) {
        itemReadinessTimeoutTask?.cancel()
        itemReadinessTimeoutTask = Task { @MainActor [weak self, weak item] in
            try? await Task.sleep(nanoseconds: Self.itemReadinessTimeoutNanoseconds)
            guard let self, let item, !Task.isCancelled, self.isCurrentPlaybackGeneration(generation),
                self.isCurrentPlayerItem(item), item.status == .unknown else { return }
            let message = PrepareReadinessError.timedOut.localizedDescription
            self.lastPlaybackFailureReason = HLSBridgeFailureReason(
                layer: .avPlayerItem, category: .timeout, statusCode: nil,
                urlHost: self.source?.videoURL?.host?.lowercased(), rangeDescription: nil,
                underlyingDescription: message)
            if self.isLikelyLocalProxyFailure(item: item),
                await self.recoverFromPlaybackFailureIfPossible(
                    item: item, errorMessage: message, reason: "readinessTimeout")
            {
                return
            }
            self.publishPlaybackState(.failed(message))
        }
    }
    func handleHLSRemoteFailure(_ reason: HLSBridgeFailureReason, generation: Int) {
        guard isCurrentPlaybackGeneration(generation), !isStopped, reason.shouldFailPlaybackImmediately else { return }
        lastPlaybackFailureReason = reason
        itemReadinessTimeoutTask?.cancel()
        itemReadinessTimeoutTask = nil
        cancelTerminalStallWatchdog()
        publishPlaybackState(.failed(reason.playbackMessage))
    }
    func handleCurrentItemReadyToPlay(_ item: AVPlayerItem) {
        guard isCurrentPlayerItem(item) else { return }
        #if DEBUG
            if let metricsID = source?.metricsID {
                PlayerMetricsLog.recordStartupTraceEvent(
                    metricsID: metricsID, event: "readyToPlay", fields: ["status": "ready"])
            }
        #endif
        if !didLogCurrentItemReady, let currentItemCreatedAt, hlsBridge != nil {
            didLogCurrentItemReady = true
            let requests = hlsBridge?.requestCountSnapshot() ?? (total: 0, manifests: 0)
            PlayerMetricsLog.logger.info(
                "[DASH-HLS] itemReady elapsedMs=\(PlayerMetricsLog.elapsedMilliseconds(since: currentItemCreatedAt), format: .fixed(precision: 1), privacy: .public) localhostTotal=\(requests.total, privacy: .public) localhostManifests=\(requests.manifests, privacy: .public)"
            )
        }
        itemReadinessTimeoutTask?.cancel()
        itemReadinessTimeoutTask = nil
        scheduleFirstFrameWatchdogIfNeeded(reason: "item-ready")
        seekDirectLiveHLSToLiveEdgeIfNeeded(item)
        if let pendingResume = pendingExternalDirectStreamResumeTime {
            pendingExternalDirectStreamResumeTime = nil
            if pendingResume > 1 {
                _ = seek(toTime: pendingResume)
            }
        }
        if wantsPlayback || player.rate > 0 || player.timeControlStatus == .waitingToPlayAtSpecifiedRate {
            if player.rate > 0 || player.timeControlStatus == .playing {
                publishPlaybackState(.playing)
                reportFirstFrameIfPossible()
                maybeReleaseSeekProtectionIfReady(for: item, reason: "item-ready")
            } else {
                if wantsPlayback { beginPlayback() }
                publishPlaybackState(.buffering)
                scheduleTerminalStallWatchdog(reason: "item-ready-waiting")
            }
        } else {
            publishPlaybackState(.ready)
            if isStandbyPrewarmMode && !wantsPlayback && !isStopped {
                player.preroll(atRate: 1.0) { _ in }
            }
        }
    }
    func isCurrentPlayerLayer(_ identity: ObjectIdentifier) -> Bool {
        guard let playerLayer else { return false }
        return ObjectIdentifier(playerLayer) == identity
    }
    func isCurrentPlayerViewController(_ identity: ObjectIdentifier) -> Bool {
        guard let playerViewController else { return false }
        return ObjectIdentifier(playerViewController) == identity
    }
    func discardPreparedPlayerItem(_ prepared: PreparedPlayerItem) {
        prepared.bridge?.stop()
        prepared.liveProxy?.stop()
        prepared.item.cancelPendingSeeks()
        prepared.item.asset.cancelLoading()
        prepared.assets.forEach { $0.cancelLoading() }
    }
    func seekDirectLiveHLSToLiveEdgeIfNeeded(_ item: AVPlayerItem) {
        guard isCurrentPlayerItem(item) else { return }
        guard isDirectLiveHLS, !didSeekDirectLiveHLS else { return }
        if LiveHLSFastStartPolicy.defersInitialLiveEdgeSeek(streamFormat: source?.liveHLSFormat) {
            didSeekDirectLiveHLS = true
            if let source {
                PlayerMetricsLog.record(.startupBreakdown, metricsID: source.metricsID, title: source.title,
                    message: "directLiveHLSInitialEdgeSeek=deferred format=\(source.liveHLSFormat ?? "-")")
            }
            return }
        guard let range = item.seekableTimeRanges.last?.timeRangeValue else { return }
        let start = range.start.seconds
        let duration = range.duration.seconds
        guard start.isFinite, duration.isFinite, duration > 0 else { return }
        didSeekDirectLiveHLS = true
        let liveEdge = max(start + duration - 1.0, start)
        PlayerMetricsLog.logger.info(
            "directLiveHLSSeekToEdge start=\(start, format: .fixed(precision: 2), privacy: .public) duration=\(duration, format: .fixed(precision: 2), privacy: .public) target=\(liveEdge, format: .fixed(precision: 2), privacy: .public)"
        )
        player.seek(to: CMTime(seconds: liveEdge, preferredTimescale: 600),
            toleranceBefore: CMTime(seconds: 0.5, preferredTimescale: 600), toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.wantsPlayback, self.isCurrentPlayerItem(item) else { return }
                self.beginPlayback()
            }
        }
    }
    func observePlayerState() {
        playerObservers = [player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] player, _ in
                let status = player.timeControlStatus
                let observedCommandGeneration = self?.playbackCommandGenerationLock.withLock { $0 }
                #if DEBUG
                    let observedAt = CACurrentMediaTime()
                    let reason = player.reasonForWaitingToPlay?.rawValue
                #endif
                Task { @MainActor [weak self] in
                    guard let self, !self.isStopped, player.currentItem === self.playerItem else { return }
                    if let observedCommandGeneration,
                        self.playbackCommandGenerationLock.withLock({ $0 }) != observedCommandGeneration
                    {
                        return
                    }
                    #if DEBUG
                        self.debugObserveRecoveryStatus(status, reason: reason, at: observedAt)
                    #endif
                    // A newer pause/play can run before this actor hop. Use
                    // the current state, not the KVO event's obsolete snapshot.
                    self.handleTimeControlStatus(player.timeControlStatus)
                }
            }, player.observe(\.rate, options: [.new]) { [weak self] player, _ in
                let observedCommandGeneration = self?.playbackCommandGenerationLock.withLock { $0 }
                Task { @MainActor [weak self] in
                    guard let self, !self.isStopped, player.currentItem === self.playerItem else { return }
                    if let observedCommandGeneration,
                        self.playbackCommandGenerationLock.withLock({ $0 }) != observedCommandGeneration
                    {
                        return
                    }
                    let rate = player.rate
                    let itemStatus = player.currentItem?.status
                    let timeControlStatus = player.timeControlStatus
                    let currentSeconds = player.currentTime().seconds
                    if rate > 0 {
                        if self.isWithinExplicitPauseKVOGrace {
                            player.rate = 0
                            player.pause()
                            return
                        }
                        self.hasObservedActivePlaybackForCurrentIntent = true
                        self.cancelTerminalStallWatchdog()
                        self.updatePlaybackIntent(true)
                        self.publishPlaybackState(.playing)
                        self.reportFirstFrameIfPossible(currentTime: self.displayTime(fromPlayerTime: currentSeconds))
                        self.maybeReleaseSeekProtectionIfReady(reason: "rate")
                    } else if timeControlStatus == .paused, itemStatus == .readyToPlay {
                        self.handlePausedTimeControlStatus(itemStatus: itemStatus)
                    } else if self.wantsPlayback, itemStatus == .readyToPlay,
                        timeControlStatus == .waitingToPlayAtSpecifiedRate {
                        self.publishPlaybackState(.buffering)
                        self.scheduleTerminalStallWatchdog(reason: "rate-waiting")
                    }
                }
            }, player.observe(\.isExternalPlaybackActive, options: [.initial, .new]) { [weak self] player, _ in
                Task { @MainActor [weak self] in
                    guard let self, !self.isStopped else { return }
                    self.onExternalPlaybackActiveChange?(player.isExternalPlaybackActive)
                }
            }, ]
        #if DEBUG
            playerObservers.append(player.observe(\.reasonForWaitingToPlay, options: [.new]) { [weak self] player, _ in
                    let observedAt = CACurrentMediaTime()
                    let reason = player.reasonForWaitingToPlay?.rawValue
                    let status = player.timeControlStatus
                    Task { @MainActor [weak self] in
                        self?.debugObserveRecoveryStatus(status, reason: reason, at: observedAt)
                    }
                })
        #endif
    }
    func observeCurrentItem(_ item: AVPlayerItem) {
        itemObservers = [item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
                let status = item.status
                let rawErrorMessage = item.error?.localizedDescription
                Task { @MainActor [weak self] in
                    guard let self, self.isCurrentPlayerItem(item) else { return }
                    switch status {
                    case .readyToPlay: self.handleCurrentItemReadyToPlay(item)
                    case .failed: self.itemReadinessTimeoutTask?.cancel()
                        self.itemReadinessTimeoutTask = nil
                        self.cancelTerminalStallWatchdog()
                        self.logPlayerItemFailure(item)
                        self.lastPlaybackFailureReason = self.playbackFailureReason(
                            for: item, fallback: rawErrorMessage)
                        let errorMessage = self.normalizedPlaybackFailureMessage(for: item, fallback: rawErrorMessage)
                        if await self.recoverFromPlaybackFailureIfPossible(
                            item: item, errorMessage: errorMessage, reason: "status")
                        { return }
                        self.publishPlaybackState(.failed(errorMessage))
                    case .unknown: break
                    @unknown default: break
                    }
                }
            }, item.observe(\.isPlaybackLikelyToKeepUp, options: [.new]) { [weak self] item, _ in
                let isPlaybackLikelyToKeepUp = item.isPlaybackLikelyToKeepUp
                Task { @MainActor [weak self] in
                    guard let self, self.wantsPlayback, self.isCurrentPlayerItem(item) else { return }
                    if isPlaybackLikelyToKeepUp {
                        self.cancelTerminalStallWatchdog()
                        self.beginPlayback()
                        self.publishPlaybackState(.playing)
                        self.maybeReleaseSeekProtectionIfReady(for: item, reason: "keepup")
                    } else {
                        self.publishPlaybackState(.buffering)
                        self.scheduleTerminalStallWatchdog(reason: "keepup-false")
                    }
                }
            }, item.observe(\.loadedTimeRanges, options: [.initial, .new]) { [weak self] item, _ in
                Task { @MainActor [weak self] in
                    guard let self, self.isCurrentPlayerItem(item) else { return }
                    self.handleLoadedTimeRangesChanged(for: item)
                }
            }, item.observe(\.isPlaybackBufferEmpty, options: [.new]) { [weak self] item, _ in
                let isPlaybackBufferEmpty = item.isPlaybackBufferEmpty
                Task { @MainActor [weak self] in
                    guard let self, self.wantsPlayback, isPlaybackBufferEmpty, self.isCurrentPlayerItem(item) else {
                        return }
                    self.publishPlaybackState(.buffering)
                    self.scheduleTerminalStallWatchdog(reason: "buffer-empty")
                }
            }, item.observe(\.seekableTimeRanges, options: [.new]) { [weak self] item, _ in
                Task { @MainActor [weak self] in
                    guard let self, self.isCurrentPlayerItem(item) else { return }
                    self.seekDirectLiveHLSToLiveEdgeIfNeeded(item)
                }
            }, ]
        func observeNotification(
            _ name: Notification.Name, handler: @escaping @MainActor (AVPlayerHLSBridgeEngine, String?) async -> Void
        ) {
            itemNotificationObservers.append(
                NotificationCenter.default.addObserver(forName: name, object: item, queue: .main) {
                    [weak self] notification in
                    let failure = notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
                    let message = failure?.localizedDescription
                    Task { @MainActor [weak self] in
                        guard let self, self.isCurrentPlayerItem(item) else { return }
                        await handler(self, message)
                    }
                })
        }
        observeNotification(.AVPlayerItemDidPlayToEndTime) { engine, _ in
            engine.cancelTerminalStallWatchdog()
            engine.wantsPlayback = false
            engine.hasObservedActivePlaybackForCurrentIntent = false
            engine.publishPlaybackState(.ended)
        }
        observeNotification(.AVPlayerItemFailedToPlayToEndTime) { engine, rawErrorMessage in
            engine.cancelTerminalStallWatchdog()
            engine.logPlayerItemFailure(item)
            engine.lastPlaybackFailureReason = engine.playbackFailureReason(for: item, fallback: rawErrorMessage)
            let errorMessage = engine.normalizedPlaybackFailureMessage(for: item, fallback: rawErrorMessage)
            if await engine.recoverFromPlaybackFailureIfPossible(
                item: item, errorMessage: errorMessage, reason: "failedToEnd")
            { return }
            engine.publishPlaybackState(.failed(errorMessage))
        }
        observeNotification(.AVPlayerItemPlaybackStalled) { engine, _ in
            guard engine.wantsPlayback else { return }
            engine.publishPlaybackState(.buffering)
            engine.scheduleTerminalStallWatchdog(reason: "playback-stalled")
        }
        observeNotification(.AVPlayerItemNewAccessLogEntry) { engine, _ in
            engine.recordAccessLogEntry(for: item)
        }
    }
    func logPlayerItemFailure(_ item: AVPlayerItem) {
        let event = item.errorLog()?.events.last
        PlayerMetricsLog.logger.error(
            "playerItemFailed error=\(item.error?.localizedDescription ?? "-", privacy: .public) status=\(event?.errorStatusCode ?? 0, privacy: .public) domain=\(event?.errorDomain ?? "-", privacy: .public) comment=\(event?.errorComment ?? "-", privacy: .public) uri=\(event?.uri ?? "-", privacy: .private)"
        )
    }
    func normalizedPlaybackFailureMessage(for item: AVPlayerItem, fallback: String?) -> String? {
        if let reason = hlsBridge?.recentRemoteFailureReason() { return reason.playbackMessage }
        if let statusCode = item.errorLog()?.events.last?.errorStatusCode,
            let message = HLSBridgeRemoteFailure.playbackMessage(forHTTPStatus: statusCode)
        { return message }
        guard let fallback, !fallback.isEmpty else { return nil }
        return fallback
    }
    func playbackFailureReason(for item: AVPlayerItem, fallback: String?) -> HLSBridgeFailureReason? {
        if let reason = hlsBridge?.recentRemoteFailureReason() { return reason }
        if let statusCode = item.errorLog()?.events.last?.errorStatusCode {
            return HLSBridgeRemoteFailure.reason(forHTTPStatus: statusCode)
        }
        if let error = item.error { return HLSBridgeRemoteFailure.reason(for: error) }
        guard let fallback, !fallback.isEmpty else { return nil }
        return HLSBridgeFailureReason(
            layer: .avPlayerItem, category: .unknown, statusCode: nil, urlHost: nil, rangeDescription: nil,
            underlyingDescription: fallback)
    }
}
