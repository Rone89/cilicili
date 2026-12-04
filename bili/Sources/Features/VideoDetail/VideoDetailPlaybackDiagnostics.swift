import Foundation

struct VideoDetailRotationDiagnosticRecord: Codable, Equatable, Sendable {
    let target: String
    var sequence = 0
    var durationMilliseconds, systemTransitionDurationMilliseconds, blackFrameDurationMilliseconds: Double?
    var blackFrameMeasurementStatus: String?
    var firstPlaybackLatencyMilliseconds, firstFrameLatencyMilliseconds: Double?
    var firstCorrectSurfaceGeometryMilliseconds, firstOverlayGeometryMilliseconds: Double?
    var danmakuCanvasConfiguredMilliseconds: Double?
    var playerViewModelIdentity, avPlayerIdentity, avPlayerItemIdentity, surfaceIdentity, actualOrientation: String?
    var playerIdentityChangeCount = 0
    var playerItemIdentityChangeCount = 0
    var surfaceIdentityChangeCount = 0
    var surfaceAttachCount = 0
    var surfaceDetachCount = 0
    var playbackState = "unknown"
    var isBuffering = false
    var recoveryReason: String?
}

#if DEBUG
    import Combine
    import OSLog
    import QuartzCore

    enum VideoDetailPlaybackDiagnosticSurfaceEvent {
        case attached(surfaceID: ObjectIdentifier, playerID: ObjectIdentifier?, playerItemID: ObjectIdentifier?)
        case detached(surfaceID: ObjectIdentifier, playerID: ObjectIdentifier?, playerItemID: ObjectIdentifier?)
    }

    enum VideoDetailPlaybackDiagnosticLayoutEvent {
        case surfaceGeometry(surfaceID: ObjectIdentifier)
        case overlayGeometry
        case danmakuCanvasConfigured
    }

    @MainActor final class VideoDetailPlaybackDiagnostics {
        private var cancellables = Set<AnyCancellable>()
        private weak var observedPlayer: PlayerStateViewModel?
        private var blackFrameProbeTask: Task<Void, Never>?
        private var blackFrameProbeStartedAt, pageStartedAt, firstPlaybackAt, firstFrameAt: CFTimeInterval?
        private var rotationStartedAt, systemTransitionEndedAt: CFTimeInterval?
        private var rotationSequence = 0
        private var rotationSignpostState: OSSignpostIntervalState?
        private var lastSignpostedPlaybackState: String?
        private var lastPlayerID, lastPlayerItemID, lastSurfaceID: ObjectIdentifier?
        private var hasLoggedPageSummary = false
        private var activeRotationRecord: VideoDetailRotationDiagnosticRecord?
        private(set) var completedRotationRecords: [VideoDetailRotationDiagnosticRecord] = []
        func begin(metricsID: String, title: String?) {
            guard pageStartedAt == nil else { return }
            pageStartedAt = CACurrentMediaTime()
            record("videoDetail.begin metricsID=\(metricsID) title=\(title.map(PlayerMetricsLog.shortTitle) ?? "-")")
        }
        func observe(player: PlayerStateViewModel?) {
            guard observedPlayer !== player else {
                sampleIdentities(from: player)
                return
            }
            observedPlayer?.onVideoDetailPlaybackDiagnosticSurfaceEvent = nil
            observedPlayer?.onVideoDetailPlaybackDiagnosticLayoutEvent = nil
            cancellables.removeAll()
            observedPlayer = player
            lastSignpostedPlaybackState = nil
            guard let player else {
                record("videoDetail.player detached")
                return
            }
            player.onVideoDetailPlaybackDiagnosticSurfaceEvent = { [weak self] in self?.receiveSurfaceEvent($0) }
            player.onVideoDetailPlaybackDiagnosticLayoutEvent = { [weak self] in self?.recordLayoutEvent($0) }
            sampleIdentities(from: player)
            record("videoDetail.playerObserved viewModel=\(identifier(ObjectIdentifier(player)))")
            bind(player.$isPlaying, on: player) { diag, p, isPlaying in
                if isPlaying { diag.markFirstPlaybackIfNeeded() }
                diag.record(
                    "videoDetail.playbackState isPlaying=\(isPlaying) viewModel=\(diag.identifier(p.debugPlayerIdentity))"
                )
            }
            bind(player.$playbackPhase, on: player) { diag, p, phase in
                diag.record(
                    "videoDetail.playbackPhase=\(String(describing: phase)) viewModel=\(diag.identifier(p.debugPlayerIdentity))"
                )
            }
            bind(player.$isBuffering, on: player) { diag, p, isBuffering in
                diag.record("videoDetail.buffering=\(isBuffering) viewModel=\(diag.identifier(p.debugPlayerIdentity))")
            }
            bind(player.$hasPresentedPlayback, on: player) { diag, p, presented in
                if presented { diag.markFirstFrameIfNeeded() }
                diag.record(
                    "videoDetail.firstFramePresented=\(presented) viewModel=\(diag.identifier(p.debugPlayerIdentity))")
            }
            bind(player.$isCurrentPlaybackSurfaceReadyForDisplay, on: player) { diag, p, isReady in
                diag.record("videoDetail.surfaceReady=\(isReady) viewModel=\(diag.identifier(p.debugPlayerIdentity))")
                if isReady { diag.finishBlackFrameProbeIfPossible(for: p) }
            }
            if player.isPlaying { markFirstPlaybackIfNeeded() }
            if player.hasPresentedPlayback { markFirstFrameIfNeeded() }
        }
        private func bind<P: Publisher>(
            _ publisher: P, on player: PlayerStateViewModel,
            handler: @escaping (VideoDetailPlaybackDiagnostics, PlayerStateViewModel, P.Output) -> Void
        ) where P.Output: Equatable, P.Failure == Never {
            publisher.removeDuplicates().sink { [weak self, weak player] value in
                guard let self, let player else { return }
                self.sampleIdentities(from: player)
                self.updateRecordPlaybackState(for: player)
                handler(self, player, value)
            }.store(in: &cancellables)
        }
        func markRotationStarted(toLandscape: Bool) {
            let startedAt = CACurrentMediaTime()
            if let rotationStartedAt {
                finishPendingBlackFrameProbe()
                finishRotationRecord(
                    duration: startedAt - rotationStartedAt, recoveryReason: "superseded", fallbackTarget: "recovered")
            }
            rotationStartedAt = startedAt
            systemTransitionEndedAt = nil
            rotationSequence &+= 1
            cancelBlackFrameProbe()
            let target = toLandscape ? "landscape" : "portrait"
            var initial = makeBaseRotationRecord(target: target)
            initial.sequence = rotationSequence
            activeRotationRecord = initial
            rotationSignpostState = PlayerMetricsLog.beginSignpostedInterval(
                "VideoDetailRotation", message: "target=\(target)")
            lastSignpostedPlaybackState = nil
            PlayerMetricsLog.signpostEvent("VideoDetailRotationStart", message: "target=\(target)")
            record("videoDetail.rotationStart target=\(target) \(identitySummary)")
            guard let player = observedPlayer else {
                activeRotationRecord?.blackFrameMeasurementStatus = "unavailableNoPlayer"
                record("videoDetail.blackFrameDuration=unavailable reason=noPlayer")
                return
            }
            guard let hasUsableVideoFrame = player.debugHasUsableVideoFrame else {
                activeRotationRecord?.blackFrameMeasurementStatus = "unavailableNoFrameSnapshot"
                record("videoDetail.blackFrameDuration=unavailable reason=noFrameSnapshot \(identitySummary)")
                return
            }
            guard !hasUsableVideoFrame else {
                activeRotationRecord?.blackFrameMeasurementStatus = "unavailableFrameUsableAtStart"
                record("videoDetail.blackFrameDuration=unavailable reason=frameUsableAtStart \(identitySummary)")
                return
            }
            activeRotationRecord?.blackFrameMeasurementStatus = "monitoringFromBlackFrameAtStart"
            let blackFrameStartedAt = CACurrentMediaTime()
            blackFrameProbeStartedAt = blackFrameStartedAt
            PlayerMetricsLog.signpostEvent("VideoDetailBlackFrameStart")
            blackFrameProbeTask = Task { @MainActor [weak self, weak player] in
                for _ in 0..<180 {
                    guard !Task.isCancelled else { return }
                    try? await Task.sleep(nanoseconds: 16_000_000)
                    guard let self, let player, !Task.isCancelled else { return }
                    if player.debugHasUsableVideoFrame == true {
                        self.finishBlackFrameRecord(duration: CACurrentMediaTime() - blackFrameStartedAt)
                        self.cancelBlackFrameProbe()
                        return
                    }
                }
                guard let self, !Task.isCancelled else { return }
                self.finishBlackFrameRecord(duration: nil)
                self.cancelBlackFrameProbe()
            }
        }
        func markSystemTransitionEnded() {
            guard let rotationStartedAt, systemTransitionEndedAt == nil else { return }
            let endedAt = CACurrentMediaTime()
            systemTransitionEndedAt = endedAt
            activeRotationRecord?.systemTransitionDurationMilliseconds = elapsedMilliseconds(
                from: rotationStartedAt, to: endedAt)
        }
        func markRotationFinished(toLandscape: Bool, actualOrientation: String?) {
            let target = toLandscape ? "landscape" : "portrait"
            guard let startedAt = rotationStartedAt else {
                record("videoDetail.rotationFinished target=\(target) duration=unavailable")
                return
            }
            activeRotationRecord?.actualOrientation = actualOrientation
            finishPendingBlackFrameProbe()
            finishRotationRecord(
                duration: CACurrentMediaTime() - startedAt, recoveryReason: nil, fallbackTarget: target)
            rotationStartedAt = nil
            systemTransitionEndedAt = nil
        }
        func markRotationRecovered(reason: String) {
            guard let startedAt = rotationStartedAt else {
                record("videoDetail.rotationRecovered reason=\(reason) duration=unavailable")
                return
            }
            finishPendingBlackFrameProbe()
            finishRotationRecord(
                duration: CACurrentMediaTime() - startedAt, recoveryReason: reason, fallbackTarget: "recovered")
            rotationStartedAt = nil
            systemTransitionEndedAt = nil
        }
        func markPageDisappeared() {
            guard !hasLoggedPageSummary else { return }
            hasLoggedPageSummary = true
            observedPlayer?.onVideoDetailPlaybackDiagnosticSurfaceEvent = nil
            observedPlayer?.onVideoDetailPlaybackDiagnosticLayoutEvent = nil
            if let rotationStartedAt {
                finishPendingBlackFrameProbe()
                finishRotationRecord(
                    duration: CACurrentMediaTime() - rotationStartedAt, recoveryReason: "pageDisappeared",
                    fallbackTarget: "recovered")
                self.rotationStartedAt = nil
                systemTransitionEndedAt = nil
            } else {
                cancelBlackFrameProbe()
            }
            record(
                "videoDetail.end firstPlayback=\(elapsed(from: pageStartedAt, to: firstPlaybackAt)) firstFrame=\(elapsed(from: pageStartedAt, to: firstFrameAt)) \(identitySummary)"
            )
            cancellables.removeAll()
        }
        func recordSurfaceEventForTesting(_ event: VideoDetailPlaybackDiagnosticSurfaceEvent) {
            receiveSurfaceEvent(event)
        }
        func recordLayoutEventForTesting(_ event: VideoDetailPlaybackDiagnosticLayoutEvent) { recordLayoutEvent(event) }
        private func recordLayoutEvent(_ event: VideoDetailPlaybackDiagnosticLayoutEvent) {
            switch event {
            case .surfaceGeometry(let surfaceID):
                recordMilestone(
                    \.firstCorrectSurfaceGeometryMilliseconds, name: "rotationSurfaceGeometryReady",
                    surfaceID: surfaceID)
            case .overlayGeometry:
                recordMilestone(
                    \.firstOverlayGeometryMilliseconds, name: "rotationOverlayGeometryReady", surfaceID: nil)
            case .danmakuCanvasConfigured:
                recordMilestone(
                    \.danmakuCanvasConfiguredMilliseconds, name: "rotationDanmakuCanvasConfigured", surfaceID: nil)
            }
        }
        private func recordMilestone(
            _ keyPath: WritableKeyPath<VideoDetailRotationDiagnosticRecord, Double?>, name: String,
            surfaceID: ObjectIdentifier?
        ) {
            guard let rotationStartedAt, let active = activeRotationRecord, active[keyPath: keyPath] == nil else {
                return
            }
            let ms = elapsedMilliseconds(from: rotationStartedAt, to: CACurrentMediaTime())
            activeRotationRecord?[keyPath: keyPath] = ms
            if let surfaceID { updateRecordIdentities(playerID: nil, playerItemID: nil, surfaceID: surfaceID) }
            let latency = ms.map { String(format: "%.1fms", max($0, 0)) } ?? "unavailable"
            record("videoDetail.\(name) latency=\(latency) sequence=\(active.sequence)")
        }
        private func receiveSurfaceEvent(_ event: VideoDetailPlaybackDiagnosticSurfaceEvent) {
            let (isAttach, surfaceID, playerID, playerItemID):
                (Bool, ObjectIdentifier, ObjectIdentifier?, ObjectIdentifier?) =
                    switch event {
                    case .attached(let s, let p, let i): (true, s, p, i)
                    case .detached(let s, let p, let i): (false, s, p, i)
                    }
            lastSurfaceID = surfaceID
            if isAttach {
                activeRotationRecord?.surfaceAttachCount += 1
                PlayerMetricsLog.signpostEvent("VideoDetailSurfaceAttach")
            } else {
                activeRotationRecord?.surfaceDetachCount += 1
                PlayerMetricsLog.signpostEvent("VideoDetailSurfaceDetach")
            }
            updateRecordIdentities(playerID: playerID, playerItemID: playerItemID, surfaceID: surfaceID)
            let tag = isAttach ? "surfaceAttach" : "surfaceDetach"
            record(
                "videoDetail.\(tag) surface=\(identifier(surfaceID)) player=\(identifier(playerID)) item=\(identifier(playerItemID))"
            )
        }
        private func sampleIdentities(from player: PlayerStateViewModel?) {
            guard let player else { return }
            let playerID = player.debugAVPlayerIdentity
            let playerItemID = player.debugAVPlayerItemIdentity
            guard playerID != lastPlayerID || playerItemID != lastPlayerItemID else { return }
            lastPlayerID = playerID
            lastPlayerItemID = playerItemID
            updateRecordIdentities(playerID: playerID, playerItemID: playerItemID, surfaceID: nil)
            record(
                "videoDetail.identity viewModel=\(identifier(player.debugPlayerIdentity)) player=\(identifier(playerID)) item=\(identifier(playerItemID))"
            )
        }
        private func markFirstPlaybackIfNeeded() {
            guard firstPlaybackAt == nil else { return }
            firstPlaybackAt = CACurrentMediaTime()
            PlayerMetricsLog.signpostEvent("VideoDetailFirstPlayback")
            activeRotationRecord?.firstPlaybackLatencyMilliseconds = elapsedMilliseconds(
                from: pageStartedAt, to: firstPlaybackAt)
            record(
                "videoDetail.firstPlaybackLatency=\(elapsed(from: pageStartedAt, to: firstPlaybackAt)) \(identitySummary)"
            )
        }
        private func markFirstFrameIfNeeded() {
            guard firstFrameAt == nil else { return }
            firstFrameAt = CACurrentMediaTime()
            PlayerMetricsLog.signpostEvent("VideoDetailFirstFrame")
            activeRotationRecord?.firstFrameLatencyMilliseconds = elapsedMilliseconds(
                from: pageStartedAt, to: firstFrameAt)
            record("videoDetail.firstFrameLatency=\(elapsed(from: pageStartedAt, to: firstFrameAt)) \(identitySummary)")
        }
        private func cancelBlackFrameProbe() {
            blackFrameProbeTask?.cancel()
            blackFrameProbeTask = nil
            blackFrameProbeStartedAt = nil
        }
        private func finishBlackFrameProbeIfPossible(for player: PlayerStateViewModel) {
            guard player.debugHasUsableVideoFrame == true else { return }
            if let blackFrameProbeStartedAt {
                finishBlackFrameRecord(duration: CACurrentMediaTime() - blackFrameProbeStartedAt)
            }
            cancelBlackFrameProbe()
        }
        private func finishBlackFrameRecord(duration: CFTimeInterval?) {
            activeRotationRecord?.blackFrameDurationMilliseconds = duration.map { max($0, 0) * 1000 }
            activeRotationRecord?.blackFrameMeasurementStatus = duration == nil ? "unresolved" : "observed"
            PlayerMetricsLog.signpostEvent("VideoDetailBlackFrameEnd")
            let text = duration.map { String(format: "%.1fms", max($0, 0) * 1000) } ?? "unresolved"
            record("videoDetail.blackFrameDuration=\(text) \(identitySummary)")
        }
        private func finishPendingBlackFrameProbe() {
            guard blackFrameProbeTask != nil else { return }
            finishBlackFrameRecord(duration: nil)
            cancelBlackFrameProbe()
        }
        private func updateRecordIdentities(
            playerID: ObjectIdentifier?, playerItemID: ObjectIdentifier?, surfaceID: ObjectIdentifier?
        ) {
            guard activeRotationRecord != nil else { return }
            activeRotationRecord?.playerViewModelIdentity = optionalIdentifier(
                observedPlayer.map(ObjectIdentifier.init))
            applyIdentity(
                playerID, fallback: lastPlayerID, idPath: \.avPlayerIdentity, countPath: \.playerIdentityChangeCount)
            applyIdentity(
                playerItemID, fallback: lastPlayerItemID, idPath: \.avPlayerItemIdentity,
                countPath: \.playerItemIdentityChangeCount)
            applyIdentity(
                surfaceID, fallback: lastSurfaceID, idPath: \.surfaceIdentity, countPath: \.surfaceIdentityChangeCount)
            if let player = observedPlayer {
                activeRotationRecord?.playbackState = player.isPlaying ? "playing" : "paused"
                activeRotationRecord?.isBuffering = player.isBuffering
            }
        }
        private func applyIdentity(
            _ newID: ObjectIdentifier?, fallback: ObjectIdentifier?,
            idPath: WritableKeyPath<VideoDetailRotationDiagnosticRecord, String?>,
            countPath: WritableKeyPath<VideoDetailRotationDiagnosticRecord, Int>
        ) {
            if let newID {
                let identity = optionalIdentifier(newID)
                if let previous = activeRotationRecord?[keyPath: idPath], previous != identity {
                    activeRotationRecord?[keyPath: countPath] += 1
                }
                activeRotationRecord?[keyPath: idPath] = identity
            } else if activeRotationRecord?[keyPath: idPath] == nil {
                activeRotationRecord?[keyPath: idPath] = optionalIdentifier(fallback)
            }
        }
        private func updateRecordPlaybackState(for player: PlayerStateViewModel) {
            let playbackState = player.isPlaying ? "playing" : "paused"
            activeRotationRecord?.playbackState = playbackState
            activeRotationRecord?.isBuffering = player.isBuffering
            let signpostState = "\(playbackState)|buffering=\(player.isBuffering)"
            guard lastSignpostedPlaybackState != signpostState else { return }
            lastSignpostedPlaybackState = signpostState
            PlayerMetricsLog.signpostEvent("VideoDetailPlaybackState")
        }
        private func makeBaseRotationRecord(target: String) -> VideoDetailRotationDiagnosticRecord {
            VideoDetailRotationDiagnosticRecord(
                target: target, durationMilliseconds: nil, blackFrameDurationMilliseconds: nil,
                firstPlaybackLatencyMilliseconds: elapsedMilliseconds(from: pageStartedAt, to: firstPlaybackAt),
                firstFrameLatencyMilliseconds: elapsedMilliseconds(from: pageStartedAt, to: firstFrameAt),
                playerViewModelIdentity: optionalIdentifier(observedPlayer.map(ObjectIdentifier.init)),
                avPlayerIdentity: optionalIdentifier(lastPlayerID),
                avPlayerItemIdentity: optionalIdentifier(lastPlayerItemID),
                surfaceIdentity: optionalIdentifier(lastSurfaceID),
                playbackState: observedPlayer.map { $0.isPlaying ? "playing" : "paused" } ?? "unknown",
                isBuffering: observedPlayer?.isBuffering ?? false)
        }
        private func finishRotationRecord(duration: CFTimeInterval, recoveryReason: String?, fallbackTarget: String) {
            var record = activeRotationRecord ?? makeBaseRotationRecord(target: fallbackTarget)
            updateRecordIdentities(playerID: lastPlayerID, playerItemID: lastPlayerItemID, surfaceID: nil)
            if let activeRotationRecord { record = activeRotationRecord }
            record.durationMilliseconds = max(duration, 0) * 1000
            record.systemTransitionDurationMilliseconds =
                activeRotationRecord?.systemTransitionDurationMilliseconds
                ?? elapsedMilliseconds(from: rotationStartedAt, to: systemTransitionEndedAt)
            record.recoveryReason = recoveryReason
            if let player = observedPlayer {
                record.playbackState = player.isPlaying ? "playing" : "paused"
                record.isBuffering = player.isBuffering
            }
            completedRotationRecords.append(record)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            if let data = try? encoder.encode(record), let payload = String(data: data, encoding: .utf8) {
                self.record("videoDetail.rotationRecord \(payload)")
            }
            if let rotationSignpostState {
                PlayerMetricsLog.endSignpostedInterval(
                    "VideoDetailRotation", rotationSignpostState, message: record.recoveryReason ?? "completed")
                self.rotationSignpostState = nil
            }
            PlayerMetricsLog.signpostEvent("VideoDetailRotationEnd")
            activeRotationRecord = nil
        }
        private var identitySummary: String {
            "player=\(identifier(lastPlayerID)) item=\(identifier(lastPlayerItemID))"
        }
        private func record(_ message: String) { PlayerMetricsLog.diagnostic(message) }
        private func identifier(_ id: ObjectIdentifier?) -> String { id.map { String(describing: $0) } ?? "nil" }
        private func optionalIdentifier(_ id: ObjectIdentifier?) -> String? { id.map { String(describing: $0) } }
        private func elapsed(from start: CFTimeInterval?, to end: CFTimeInterval?) -> String {
            elapsedMilliseconds(from: start, to: end).map { String(format: "%.1fms", $0) } ?? "unavailable"
        }
        private func elapsedMilliseconds(from start: CFTimeInterval?, to end: CFTimeInterval?) -> Double? {
            guard let start, let end else { return nil }
            return max(end - start, 0) * 1000
        }
    }
#else
    @MainActor final class VideoDetailPlaybackDiagnostics {
        func begin(metricsID _: String, title _: String?) {}
        func observe(player _: PlayerStateViewModel?) {}
        func markRotationStarted(toLandscape _: Bool) {}
        func markSystemTransitionEnded() {}
        func markRotationFinished(toLandscape _: Bool, actualOrientation _: String?) {}
        func markRotationRecovered(reason _: String) {}
        func markPageDisappeared() {}
    }
#endif
