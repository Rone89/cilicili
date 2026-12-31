import AVFoundation
import AVKit
import CoreImage
import CryptoKit
import Darwin
import Network
import OSLog
import SwiftUI
import UIKit
import os

nonisolated enum LocalHLSSessionPathRouter {
    static func baseURL(port: UInt16, sessionID: String) -> URL? {
        URL(string: "http://127.0.0.1:\(port)/s/\(sessionID)")
    }

    static func split(path: String) -> (sessionID: String, relativePath: String)? {
        guard path.hasPrefix("/s/") else { return nil }
        let remainder = path.dropFirst(3)
        guard let slashIndex = remainder.firstIndex(of: "/") else { return nil }
        let sessionID = String(remainder[..<slashIndex])
        guard !sessionID.isEmpty else { return nil }
        let relativePath = String(remainder[slashIndex...])
        return (sessionID, relativePath)
    }
}

nonisolated enum HLSStartupFirstSegmentPrefetchPolicy {
    struct Target: Equatable, Sendable {
        let urls: [URL]
        let range: HTTPByteRange
        let isVideo: Bool
    }

    static func fetchStrategy(
        sourceURLCount: Int, environment: PlaybackEnvironment = .current
    ) -> HLSByteRangeFetchStrategy {
        (sourceURLCount > 1 && !environment.shouldPreferConservativePlayback) ? .fastFallback : .sequential
    }

    static func maxPrefetchBytes(isVideo: Bool, environment: PlaybackEnvironment = .current) -> Int64 {
        if isVideo {
            return 512 * 1024
        }
        return environment.shouldPreferConservativePlayback ? 256 * 1024 : 512 * 1024
    }

    static func shouldPrefetchFirstSegment(
        range: HTTPByteRange, isVideo: Bool, environment: PlaybackEnvironment = .current
    ) -> Bool {
        range.length > 0 && range.length <= maxPrefetchBytes(isVideo: isVideo, environment: environment)
    }

    static func targets(for plan: HLSBridgeRoutePlan, environment: PlaybackEnvironment = .current) -> [Target] {
        var result: [Target] = []
        if let firstAudio = plan.audioRendition.references.first,
            shouldPrefetchFirstSegment(range: firstAudio.range, isVideo: false, environment: environment)
        {
            let urls = ([plan.audioRendition.sourceURL] + plan.audioRendition.fallbackSourceURLs).removingDuplicates()
            if !urls.isEmpty {
                result.append(Target(urls: urls, range: firstAudio.range, isVideo: false))
            }
        }
        if let primaryVideo = plan.videoRenditions.first,
            let firstVideo = primaryVideo.references.first,
            shouldPrefetchFirstSegment(range: firstVideo.range, isVideo: true, environment: environment)
        {
            let urls = ([primaryVideo.sourceURL] + primaryVideo.fallbackSourceURLs).removingDuplicates()
            if !urls.isEmpty {
                result.append(Target(urls: urls, range: firstVideo.range, isVideo: true))
            }
        }
        return result
    }
}

struct LocalHLSBridge: Sendable {
    let masterPlaylistURL: URL
    let mediaTimeOffset, videoClockDelay: TimeInterval
    let videoVariantCount: Int
    let videoVariantQualities: [Int]
    let videoVariantDetails: [String]
    let routePlanCacheState, serverCacheState: String
    private let seekPlanner: HLSBridgeSeekPlanner?
    private let server: LocalHLSProxyServer
    private let startupPrefetchTask: Task<Void, Never>?
    #if DEBUG
        nonisolated func debugAttachRecovery(traceID: String?, target: Double?) {
            guard let traceID else { return }
            var targets: [RecoveryRangeScope.Identity] = []
            if let target, let seekPlanner {
                for (track, map) in [("video", seekPlanner.video), ("audio", Optional(seekPlanner.audio))] {
                    if let map, let url = map.sourceURLs.first,
                        let range = map.warmRanges(around: target).dropFirst().first
                    { targets.append(RecoveryRangeScope.identity(url: url, track: track, range: range)) }
                }
            }
            server.recoveryScope.attach(traceID: traceID, targets: targets)
        }
        nonisolated func debugDetachRecovery(traceID: String?) { server.recoveryScope.detach(traceID: traceID) }
    #endif
    nonisolated func updateMetricsID(_ metricsID: String?) { server.updateMetricsID(metricsID) }
    nonisolated func updateRemoteFailureHandler(_ handler: HLSRemoteFailureHandler?) {
        server.updateRemoteFailureHandler(handler)
    }
    nonisolated func updateHeaders(_ headers: [String: String]) { server.updateHeaders(headers) }
    nonisolated func recentRemoteFailureReason() -> HLSBridgeFailureReason? { server.recentRemoteFailureReason() }
    nonisolated func requestCountSnapshot() -> (total: Int, manifests: Int) { server.requestCountSnapshot() }
    nonisolated func endStartupMediaHedge() { server.endStartupMediaHedge() }
    nonisolated func updatePlaybackTransferState(bufferAheadSeconds: Double, playbackRate: Double, isSeeking: Bool) {
        server.updatePlaybackTransferState(
            bufferAheadSeconds: bufferAheadSeconds, playbackRate: playbackRate, isSeeking: isSeeking)
    }
    nonisolated func remoteDownloadSnapshot() -> (bytes: Int, active: Int, peak: Int) {
        let snapshot = server.downloadStats.snapshot()
        return (snapshot.bytes, snapshot.active, snapshot.peak)
    }
    nonisolated func withCacheDiagnostics(routePlanState: String, serverState: String) -> LocalHLSBridge {
        LocalHLSBridge(
            masterPlaylistURL: masterPlaylistURL, mediaTimeOffset: mediaTimeOffset, videoClockDelay: videoClockDelay,
            videoVariantCount: videoVariantCount, videoVariantQualities: videoVariantQualities,
            videoVariantDetails: videoVariantDetails, routePlanCacheState: routePlanState,
            serverCacheState: serverState, seekPlanner: seekPlanner, server: server,
            startupPrefetchTask: startupPrefetchTask)
    }
    nonisolated func stop() {
        startupPrefetchTask?.cancel()
        server.stop()
    }
    nonisolated func alignedSeekTime(near playbackTime: TimeInterval) -> TimeInterval? {
        seekPlanner?.alignedSeekTime(near: playbackTime)
    }
    nonisolated func seekTargets(around playbackTime: TimeInterval) -> [HLSSeekTarget] {
        guard let seekPlanner else { return [] }
        let session = ObjectIdentifier(server)
        var targets = [HLSSeekTarget]()
        if let video = seekPlanner.video {
            targets.append(HLSSeekTarget(session: session, isVideo: true, ranges: video.warmRanges(around: playbackTime)))
        }
        targets.append(HLSSeekTarget(session: session, isVideo: false,
            ranges: seekPlanner.audio.warmRanges(around: playbackTime)))
        return targets
    }
    nonisolated func warmSeekTarget(
        _ target: HLSSeekTarget, around playbackTime: TimeInterval, metricsID: String?, recoveryTraceID: String?
    ) async {
        guard let seekPlanner, target.session == ObjectIdentifier(server) else { return }
        #if DEBUG
            let scope = server.recoveryScope
        #else
            let scope: RecoveryRangeScope? = nil
        #endif
        await seekPlanner.warm(target, around: playbackTime, metricsID: metricsID, recoveryScope: scope,
            recoveryTraceID: recoveryTraceID)
    }
    nonisolated static func prewarmSharedProxyListener() {
        LocalHLSSharedListenerHub.shared.prewarm()
    }
    nonisolated static func handleAppDidEnterBackground() {
        LocalHLSSharedListenerHub.shared.handleAppDidEnterBackground()
        Task(priority: .utility) {
            await LocalHLSBridgeInstanceCache.shared.removeAll()
        }
    }
    nonisolated static func handleAppWillEnterForeground() {
        LocalHLSSharedListenerHub.shared.handleAppWillEnterForeground()
        Task(priority: .utility) {
            await LocalHLSBridgeInstanceCache.shared.removeAll()
        }
    }
    nonisolated static func markSharedProxyNeedsLivenessProbe() {
        LocalHLSSharedListenerHub.shared.markNeedsLivenessProbe()
    }
    nonisolated static func resetSharedProxyListener(reason: String) async {
        await LocalHLSSharedListenerHub.shared.resetListenerAndWait(reason: reason)
        await LocalHLSBridgeInstanceCache.shared.removeAll()
    }
    nonisolated static func isLoopbackPortAcceptingConnections(_ port: UInt16) -> Bool {
        LocalHLSSharedListenerHub.isLoopbackPortAcceptingConnections(port)
    }
    nonisolated static func sharedProxyListenerSnapshot() -> (port: UInt16?, sessionCount: Int, needsProbe: Bool) {
        LocalHLSSharedListenerHub.shared.debugSnapshot()
    }
    nonisolated static func ensureSharedProxyListeningPort() async throws -> UInt16 {
        try await LocalHLSSharedListenerHub.shared.ensureListeningPort()
    }
    nonisolated static func preconnectPreferredMediaHosts(force: Bool = false) async {
        let origins = await HLSSourcePreferenceCache.shared.topPreferredHostOrigins(limit: 2)
        guard !origins.isEmpty else { return }
        let lease = BiliPlaybackNetworkSessionPool.shared.playbackDataSessionLease()
        _ = await BiliNetworkPreconnectCoordinator.shared.preconnect(
            urls: origins, using: lease.session, assumesHTTP3: true, force: force)
    }
    nonisolated static func make(
        videoTrack: HLSBridgeTrack, audioTrack: HLSBridgeTrack, durationHint: TimeInterval?, headers: [String: String],
        metricsID: String? = nil, onRemoteFailure: HLSRemoteFailureHandler? = nil, storesBridgeForReuse: Bool = false
    ) async throws -> LocalHLSBridge {
        try await make(videoTracks: [videoTrack], audioTrack: audioTrack, durationHint: durationHint, headers: headers,
            metricsID: metricsID, onRemoteFailure: onRemoteFailure, storesBridgeForReuse: storesBridgeForReuse)
    }
    nonisolated static func make(videoTracks: [HLSBridgeTrack], audioTrack: HLSBridgeTrack, durationHint: TimeInterval?,
        headers: [String: String], metricsID: String? = nil, onRemoteFailure: HLSRemoteFailureHandler? = nil,
        storesBridgeForReuse: Bool = false) async throws -> LocalHLSBridge {
        guard let primaryVideoTrack = videoTracks.first else { throw PlayerEngineError.missingVideoURL }
        let start = CACurrentMediaTime()
        PlayerMetricsLog.logger.info(
            "hlsBridgeMakeStart videoQ=\(primaryVideoTrack.stream?.id ?? -1, privacy: .public) videoVariants=\(videoTracks.count, privacy: .public) audioBandwidth=\(audioTrack.stream?.bandwidth ?? 0, privacy: .public)"
        )
        await recordManifestStage(metricsID: metricsID, "plannedVideo=\(qualitySummary(for: videoTracks))")
        #if DEBUG
            await recordManifestStage(metricsID: metricsID, "manifestBuildStart")
        #endif
        let (plan, planState) = try await routePlan(
            videoTracks: videoTracks, audioTrack: audioTrack, durationHint: durationHint, headers: headers,
            metricsID: metricsID)
        #if DEBUG
            await recordManifestStage(metricsID: metricsID, "routePlanReady state=\(planState)")
        #endif
        let cacheKey = bridgeCacheKey(videoTracks: videoTracks, audioTrack: audioTrack, headers: headers)
        let bridgeResult: (bridge: LocalHLSBridge, state: LocalHLSBridgeInstanceCache.State)
        if let cacheKey {
            bridgeResult = try await LocalHLSBridgeInstanceCache.shared.cachedOrBuild(
                for: cacheKey, storesForReuse: storesBridgeForReuse
            ) { try await build(from: plan, headers: headers, metricsID: metricsID, onRemoteFailure: onRemoteFailure) }
        } else {
            bridgeResult = (
                try await build(from: plan, headers: headers, metricsID: metricsID, onRemoteFailure: onRemoteFailure),
                .miss)
        }
        let bridge = bridgeResult.bridge.withCacheDiagnostics(
            routePlanState: planState, serverState: bridgeResult.state.rawValue)
        bridge.updateMetricsID(metricsID)
        bridge.updateHeaders(headers)
        bridge.updateRemoteFailureHandler(onRemoteFailure)
        let elapsedMilliseconds = PlayerMetricsLog.elapsedMilliseconds(since: start)
        #if DEBUG
            await recordManifestStage(
                metricsID: metricsID, "bridgeRoutesReady routePlan=\(planState) server=\(bridgeResult.state.rawValue)")
        #endif
        PlayerMetricsLog.logger.info(
            "hlsBridgeMakeReady routePlan=\(planState, privacy: .public) server=\(bridgeResult.state.rawValue, privacy: .public) elapsedMs=\(elapsedMilliseconds, format: .fixed(precision: 1), privacy: .public)"
        )
        #if DEBUG
            await recordManifestStage(metricsID: metricsID,
                "manifestBuildComplete bridge=\(planState) server=\(bridgeResult.state.rawValue) total=\(formatMilliseconds(elapsedMilliseconds))"
            )
        #endif
        return bridge
    }
    @discardableResult nonisolated static func prebuildBridge(
        videoTracks: [HLSBridgeTrack], audioTrack: HLSBridgeTrack, durationHint: TimeInterval?,
        headers: [String: String], metricsID: String? = nil, waitsForDemuxWarmup _: Bool = true) async -> Bool {
        do {
            _ = try await make(
                videoTracks: videoTracks, audioTrack: audioTrack, durationHint: durationHint, headers: headers,
                metricsID: metricsID, storesBridgeForReuse: true)
            return true
        } catch {
            PlayerMetricsLog.logger.info(
                "hlsBridgePrebuildFailed error=\(error.localizedDescription, privacy: .public)")
            return false
        }
    }
    nonisolated static func makeAudioOnly(
        audioTrack: HLSBridgeTrack, durationHint: TimeInterval?, headers: [String: String], metricsID: String? = nil,
        onRemoteFailure: HLSRemoteFailureHandler? = nil) async throws -> LocalHLSBridge {
        let start = CACurrentMediaTime()
        let rendition = try await makeRendition(
            for: audioTrack, durationHint: durationHint, headers: headers, metricsID: metricsID)
        let server = try LocalHLSProxyServer.make(
            headers: headers, metricsID: metricsID, onRemoteFailure: onRemoteFailure)
        let renderedPlaylists = try await server.start { baseURL in
            renderAudioOnlyPlaylists(rendition: rendition, baseURL: baseURL)
        }
        let elapsedMilliseconds = PlayerMetricsLog.elapsedMilliseconds(since: start)
        PlayerMetricsLog.logger.info(
            "audioOnlyHLSReady elapsedMs=\(elapsedMilliseconds, format: .fixed(precision: 1), privacy: .public) routes=\(renderedPlaylists.totalRouteCount, privacy: .public) codec=\(rendition.codec, privacy: .public)"
        )
        await recordManifestStage(metricsID: metricsID,
            "audioOnly=ready \(formatMilliseconds(elapsedMilliseconds)) refs=\(rendition.references.count)")
        return LocalHLSBridge(
            masterPlaylistURL: renderedPlaylists.masterPlaylistURL, mediaTimeOffset: 0, videoClockDelay: 0,
            videoVariantCount: 0, videoVariantQualities: [], videoVariantDetails: [], routePlanCacheState: "audioOnly",
            serverCacheState: "miss", seekPlanner: HLSBridgeSeekPlanner(
                video: nil, audio: rendition.seekMap(includeExtraSegment: false), headers: headers), server: server,
            startupPrefetchTask: nil)
    }
    @discardableResult nonisolated static func prebuildRoutePlan(
        videoTrack: HLSBridgeTrack, audioTrack: HLSBridgeTrack, durationHint: TimeInterval?, headers: [String: String],
        metricsID: String? = nil, priority: TaskPriority = .utility) async -> Bool {
        await prebuildRoutePlan(
            videoTracks: [videoTrack], audioTrack: audioTrack, durationHint: durationHint, headers: headers,
            metricsID: metricsID, priority: priority)
    }
    @discardableResult nonisolated static func prebuildRoutePlan(
        videoTracks: [HLSBridgeTrack], audioTrack: HLSBridgeTrack, durationHint: TimeInterval?,
        headers: [String: String], metricsID: String? = nil, priority: TaskPriority = .utility) async -> Bool {
        guard let primaryVideoTrack = videoTracks.first else { return false }
        guard let cacheKey = bridgeCacheKey(videoTracks: videoTracks, audioTrack: audioTrack, headers: headers) else {
            return false
        }
        LocalHLSSharedListenerHub.shared.prewarm()
        let start = CACurrentMediaTime()
        do {
            let state = try await HLSBridgeRoutePlanCache.shared.prebuild(for: cacheKey, priority: priority) {
                try await makeRoutePlan(
                    videoTracks: videoTracks, audioTrack: audioTrack, durationHint: durationHint, headers: headers,
                    metricsID: metricsID)
            }
            let elapsedMilliseconds = PlayerMetricsLog.elapsedMilliseconds(since: start)
            PlayerMetricsLog.logger.info(
                "hlsBridgeRoutePlanPrebuild state=\(state.rawValue, privacy: .public) videoQ=\(primaryVideoTrack.stream?.id ?? -1, privacy: .public) elapsedMs=\(elapsedMilliseconds, format: .fixed(precision: 1), privacy: .public)"
            )
            await recordManifestStage(
                metricsID: metricsID, "routePrebuild=\(state.rawValue) \(formatMilliseconds(elapsedMilliseconds))")
            return state != .skippedPending
        } catch {
            PlayerMetricsLog.logger.info(
                "hlsBridgeRoutePlanPrebuildFailed videoQ=\(primaryVideoTrack.stream?.id ?? -1, privacy: .public) error=\(error.localizedDescription, privacy: .public)"
            )
            return false
        }
    }
    private nonisolated static func routePlan(
        videoTracks: [HLSBridgeTrack], audioTrack: HLSBridgeTrack, durationHint: TimeInterval?,
        headers: [String: String], metricsID: String?) async throws -> (HLSBridgeRoutePlan, String) {
        guard let cacheKey = bridgeCacheKey(videoTracks: videoTracks, audioTrack: audioTrack, headers: headers) else {
            let plan = try await makeRoutePlan(
                videoTracks: videoTracks, audioTrack: audioTrack, durationHint: durationHint, headers: headers,
                metricsID: metricsID)
            return (plan, "uncached")
        }
        let result = try await HLSBridgeRoutePlanCache.shared.cachedOrBuild(for: cacheKey) {
            try await makeRoutePlan(
                videoTracks: videoTracks, audioTrack: audioTrack, durationHint: durationHint, headers: headers,
                metricsID: metricsID)
        }
        return (result.plan.rebindingSources(videoTracks: videoTracks, audioTrack: audioTrack), result.state.rawValue)
    }
    private nonisolated static func makeRoutePlan(
        videoTracks: [HLSBridgeTrack], audioTrack: HLSBridgeTrack, durationHint: TimeInterval?,
        headers: [String: String], metricsID: String?) async throws -> HLSBridgeRoutePlan {
        guard !videoTracks.isEmpty else { throw PlayerEngineError.missingVideoURL }
        let start = CACurrentMediaTime()
        PlayerMetricsLog.logger.info(
            "hlsBridgeRoutePlanBuildStart videoVariants=\(videoTracks.count, privacy: .public)")
        async let audioRenditionTask = makeRendition(
            for: audioTrack, durationHint: durationHint, headers: headers, metricsID: metricsID)
        let videoRenditions = try await makeVideoRenditions(
            for: videoTracks, durationHint: durationHint, headers: headers, metricsID: metricsID)
        let audioRendition = try await audioRenditionTask
        let renditionMilliseconds = PlayerMetricsLog.elapsedMilliseconds(since: start)
        PlayerMetricsLog.logger.info(
            "hlsBridgeRenditionsReady elapsedMs=\(renditionMilliseconds, format: .fixed(precision: 1), privacy: .public) videoVariants=\(videoRenditions.count, privacy: .public) videoRefs=\(videoRenditions.first?.references.count ?? 0, privacy: .public) audioRefs=\(audioRendition.references.count, privacy: .public)"
        )
        await recordManifestStage(metricsID: metricsID,
            "renditions=\(formatMilliseconds(renditionMilliseconds)) video=\(qualitySummary(for: videoRenditions)) videoRefs=\(videoRenditions.first?.references.count ?? 0) audioRefs=\(audioRendition.references.count)"
        )
        return HLSBridgeRoutePlan(videoRenditions: videoRenditions, audioRendition: audioRendition,
            masterPlaylistVersion: masterPlaylistVersion(for: videoRenditions))
    }
    private nonisolated static func makeVideoRenditions(
        for tracks: [HLSBridgeTrack], durationHint: TimeInterval?, headers: [String: String], metricsID: String?
    ) async throws -> [HLSRendition] {
        guard let primaryTrack = tracks.first else { return [] }
        let primaryRendition = try await makeRendition(
            for: primaryTrack, durationHint: durationHint, headers: headers, metricsID: metricsID)
        let alternateTracks = Array(tracks.dropFirst())
        guard !alternateTracks.isEmpty else { return [primaryRendition] }
        let waitBudget = optionalVideoRenditionPostPrimaryWaitNanoseconds
        guard waitBudget > 0 else {
            await recordManifestStage(metricsID: metricsID, "alternateVideo=deferred")
            return [primaryRendition]
        }
        let alternateTask = Task(priority: .utility) {
            await makeOptionalVideoRenditions(
                for: alternateTracks, durationHint: durationHint, headers: headers, metricsID: metricsID)
        }
        defer { alternateTask.cancel() }
        let alternateRenditions = await optionalVideoRenditions(from: alternateTask, waitBudget: waitBudget)
        return [primaryRendition] + alternateRenditions
    }
    private nonisolated static func optionalVideoRenditions(from task: Task<[HLSRendition], Never>, waitBudget: UInt64)
        async -> [HLSRendition] {
        guard waitBudget > 0 else { return [] }
        let timeoutTask = Task(priority: .utility) { () -> [HLSRendition] in
            try? await Task.sleep(nanoseconds: waitBudget)
            return []
        }
        defer { timeoutTask.cancel() }
        return await withTaskGroup(of: [HLSRendition].self, returning: [HLSRendition].self) { group in
            group.addTask { await task.value }
            group.addTask { await timeoutTask.value }
            let renditions = await group.next() ?? []
            group.cancelAll()
            return renditions
        }
    }
    nonisolated static func prewarmSharedProxyListenerForTesting() async throws {
        _ = try await LocalHLSSharedListenerHub.shared.ensureListeningPort()
    }
    nonisolated static func makeSynchronouslyIfCached(
        videoTracks: [HLSBridgeTrack], audioTrack: HLSBridgeTrack, headers: [String: String],
        metricsID: String? = nil, onRemoteFailure: HLSRemoteFailureHandler? = nil
    ) -> LocalHLSBridge? {
        guard let primaryTrack = videoTracks.first else { return nil }
        let resolvedPlan: HLSBridgeRoutePlan? = {
            if let cacheKey = bridgeCacheKey(videoTracks: videoTracks, audioTrack: audioTrack, headers: headers),
                let hit = HLSBridgeRoutePlanCache.shared.peek(for: cacheKey)
            {
                return hit
            }
            if videoTracks.count > 1,
                let primaryKey = bridgeCacheKey(videoTracks: [primaryTrack], audioTrack: audioTrack, headers: headers)
            {
                return HLSBridgeRoutePlanCache.shared.peek(for: primaryKey)
            }
            return nil
        }()
        guard let rawPlan = resolvedPlan else { return nil }
        let plan = rawPlan.rebindingSources(videoTracks: videoTracks, audioTrack: audioTrack)
        guard let videoRendition = plan.videoRenditions.first,
            let server = try? LocalHLSProxyServer.make(
                headers: headers, metricsID: metricsID, onRemoteFailure: onRemoteFailure),
            let renderedPlaylists = server.startSynchronouslyIfReady(renderPlaylists: { baseURL in
                renderPlaylists(from: plan, baseURL: baseURL)
            })
        else { return nil }
        let videoRenditions = plan.videoRenditions
        let audioRendition = plan.audioRendition
        let startupPrefetchTask = startFirstSegmentSpeculativePrefetch(for: plan, headers: headers, metricsID: metricsID)
        Task.detached(priority: .userInitiated) {
            await startStreamingFirstSegmentSpeculativePrefetch(
                for: plan, server: server, headers: headers, metricsID: metricsID)
        }
        return LocalHLSBridge(
            masterPlaylistURL: renderedPlaylists.masterPlaylistURL, mediaTimeOffset: 0, videoClockDelay: 0,
            videoVariantCount: videoRenditions.count, videoVariantQualities: videoRenditions.compactMap(\.quality),
            videoVariantDetails: videoRenditions.map(\.diagnosticSummary), routePlanCacheState: "syncHit",
            serverCacheState: "syncReady",
            seekPlanner: HLSBridgeSeekPlanner(
                video: videoRendition.seekMap(includeExtraSegment: true),
                audio: audioRendition.seekMap(includeExtraSegment: false), headers: headers),
            server: server, startupPrefetchTask: startupPrefetchTask)
    }
    private nonisolated static func build(from plan: HLSBridgeRoutePlan, headers: [String: String], metricsID: String?,
        onRemoteFailure: HLSRemoteFailureHandler?) async throws -> LocalHLSBridge {
        guard let videoRendition = plan.videoRenditions.first else { throw PlayerEngineError.missingVideoURL }
        let start = CACurrentMediaTime()
        let videoRenditions = plan.videoRenditions
        let audioRendition = plan.audioRendition
        let server = try LocalHLSProxyServer.make(
            headers: headers, metricsID: metricsID, onRemoteFailure: onRemoteFailure)
        let renderedPlaylists = try await server.start { baseURL in renderPlaylists(from: plan, baseURL: baseURL) }
        let masterPlaylistURL = renderedPlaylists.masterPlaylistURL
        let totalRouteCount = renderedPlaylists.totalRouteCount
        let serverMilliseconds = PlayerMetricsLog.elapsedMilliseconds(since: start)
        PlayerMetricsLog.logger.info(
            "hlsBridgeServerReady elapsedMs=\(serverMilliseconds, format: .fixed(precision: 1), privacy: .public) dynamicRange=\(videoRendition.dynamicRange.rawValue, privacy: .public) codec=\(videoRendition.codec, privacy: .public) version=\(plan.masterPlaylistVersion, privacy: .public) variants=\(videoRenditions.count, privacy: .public) routes=\(totalRouteCount, privacy: .public)"
        )
        let dolbyVisionManifestSummary = videoRenditions.filter { $0.dynamicRange == .dolbyVision }.map { rendition in
            "q\(rendition.quality ?? -1) source=\(rendition.codec) hls=\(rendition.hlsAdvertisedCodec) range=\(rendition.hlsVideoRangeValue ?? "-")"
        }.joined(separator: ";")
        if !dolbyVisionManifestSummary.isEmpty {
            PlayerMetricsLog.logger.info("hlsBridgeDolbyVisionManifest \(dolbyVisionManifestSummary, privacy: .public)")
        }
        let hdrManifestSummary = videoRenditions.filter { $0.dynamicRange.isHDR }.map { rendition in
            "q\(rendition.quality ?? -1) range=\(rendition.hlsVideoRangeValue ?? "-") color=\(rendition.videoColorInformation?.diagnosticSummary ?? "-") codec=\(rendition.hlsAdvertisedCodec)"
        }.joined(separator: ";")
        await recordManifestStage(metricsID: metricsID,
            "server=\(formatMilliseconds(serverMilliseconds)) routes=\(totalRouteCount) variants=\(videoRenditions.count) codec=\(videoRendition.codec) version=\(plan.masterPlaylistVersion)\(hdrManifestSummary.isEmpty ? "" : " hdr=\(hdrManifestSummary)")"
        )
        let originalMediaTimeOffset =
            [videoRendition.mediaTimeOffset, audioRendition.mediaTimeOffset].filter { $0.isFinite && $0 > 0 }.min() ?? 0
        let originalVideoClockDelay = normalizedVideoClockDelay(
            audioStart: audioRendition.mediaTimeOffset, videoStart: videoRendition.mediaTimeOffset)
        if abs(originalVideoClockDelay) > 0.001 || originalMediaTimeOffset > 0.001 {
            PlayerMetricsLog.logger.info(
                "hlsBridgeTimelineNormalize audioStart=\(audioRendition.mediaTimeOffset, format: .fixed(precision: 3), privacy: .public) videoStart=\(videoRendition.mediaTimeOffset, format: .fixed(precision: 3), privacy: .public) originalVideoDelay=\(originalVideoClockDelay, format: .fixed(precision: 3), privacy: .public)"
            )
        }
        let startupPrefetchTask = startFirstSegmentSpeculativePrefetch(for: plan, headers: headers, metricsID: metricsID)
        await startStreamingFirstSegmentSpeculativePrefetch(
            for: plan, server: server, headers: headers, metricsID: metricsID)
        return LocalHLSBridge(masterPlaylistURL: masterPlaylistURL, mediaTimeOffset: 0, videoClockDelay: 0,
            videoVariantCount: videoRenditions.count, videoVariantQualities: videoRenditions.compactMap(\.quality),
            videoVariantDetails: videoRenditions.map(\.diagnosticSummary), routePlanCacheState: "-",
            serverCacheState: "-", seekPlanner: HLSBridgeSeekPlanner(
                video: videoRendition.seekMap(includeExtraSegment: true),
                audio: audioRendition.seekMap(includeExtraSegment: false), headers: headers), server: server,
            startupPrefetchTask: startupPrefetchTask)
    }
    #if DEBUG
        nonisolated static func makeForTesting(
            from plan: HLSBridgeRoutePlan, headers: [String: String] = [:], metricsID: String? = nil,
            onRemoteFailure: HLSRemoteFailureHandler? = nil) async throws -> LocalHLSBridge {
            try await build(from: plan, headers: headers, metricsID: metricsID, onRemoteFailure: onRemoteFailure)
        }
    #endif
    nonisolated static func renderPlaylists(from plan: HLSBridgeRoutePlan, baseURL: URL) -> HLSBridgeRenderedPlaylists {
        let audioRendition = plan.audioRendition
        let audioPlaylistURL = baseURL.appendingPathComponent("audio.m3u8")
        let masterPlaylistURL = baseURL.appendingPathComponent("master.m3u8")
        let audioPlaylist = audioRendition.playlist(baseURL: baseURL, routePrefix: "audio")
        let videoPlaylistEntries = plan.videoRenditions.enumerated().map { index, rendition in
            let routePrefix = videoRoutePrefix(for: index)
            let playlistURL = baseURL.appendingPathComponent("\(routePrefix).m3u8")
            return """
                #EXT-X-STREAM-INF:BANDWIDTH=\(rendition.bandwidth),CODECS="\(rendition.hlsAdvertisedCodec),\(audioRendition.codec)",AUDIO="audio"\(rendition.hlsResolutionAttribute)\(rendition.hlsFrameRateAttribute)\(rendition.hlsVideoRangeAttribute)
                \(playlistURL.absoluteString)
                """
        }.joined(separator: "\n")
        let masterPlaylist = """
            #EXTM3U
            #EXT-X-VERSION:\(plan.masterPlaylistVersion)
            #EXT-X-INDEPENDENT-SEGMENTS
            #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="audio",NAME="audio",DEFAULT=YES,AUTOSELECT=YES,URI="\(audioPlaylistURL.absoluteString)"
            \(videoPlaylistEntries)
            """
        var routes: [String: HLSProxyRoute] = [
            "/master.m3u8": .data(Data(masterPlaylist.utf8), contentType: "application/vnd.apple.mpegurl"),
            "/audio.m3u8": .data(Data(audioPlaylist.utf8), contentType: "application/vnd.apple.mpegurl"), ]
        var dynamicSegmentTracks: [String: HLSDynamicSegmentTrack] = [:]
        dynamicSegmentTracks.reserveCapacity(plan.videoRenditions.count + 1)
        for (index, rendition) in plan.videoRenditions.enumerated() {
            let routePrefix = videoRoutePrefix(for: index)
            let playlist = rendition.playlist(baseURL: baseURL, routePrefix: routePrefix)
            routes["/\(routePrefix).m3u8"] = .data(Data(playlist.utf8), contentType: "application/vnd.apple.mpegurl")
            rendition.registerStaticAndDynamicRoutes(
                routePrefix: routePrefix, into: &routes, dynamicTracks: &dynamicSegmentTracks)
        }
        audioRendition.registerStaticAndDynamicRoutes(
            routePrefix: "audio", into: &routes, dynamicTracks: &dynamicSegmentTracks)
        return HLSBridgeRenderedPlaylists(
            masterPlaylistURL: masterPlaylistURL, routes: routes, dynamicSegmentTracks: dynamicSegmentTracks)
    }
    nonisolated static func renderAudioOnlyPlaylists(rendition: HLSRendition, baseURL: URL)
        -> HLSBridgeRenderedPlaylists {
        let audioPlaylistURL = baseURL.appendingPathComponent("audio.m3u8")
        let masterPlaylistURL = baseURL.appendingPathComponent("master.m3u8")
        let masterPlaylist = """
            #EXTM3U
            #EXT-X-VERSION:7
            #EXT-X-INDEPENDENT-SEGMENTS
            #EXT-X-STREAM-INF:BANDWIDTH=\(rendition.bandwidth),CODECS="\(rendition.codec)"
            \(audioPlaylistURL.absoluteString)
            """
        var routes: [String: HLSProxyRoute] = [
            "/master.m3u8": .data(Data(masterPlaylist.utf8), contentType: "application/vnd.apple.mpegurl"),
            "/audio.m3u8": .data(Data(rendition.playlist(baseURL: baseURL, routePrefix: "audio").utf8),
                contentType: "application/vnd.apple.mpegurl"), ]
        var dynamicSegmentTracks: [String: HLSDynamicSegmentTrack] = [:]
        rendition.registerStaticAndDynamicRoutes(
            routePrefix: "audio", into: &routes, dynamicTracks: &dynamicSegmentTracks)
        return HLSBridgeRenderedPlaylists(
            masterPlaylistURL: masterPlaylistURL, routes: routes, dynamicSegmentTracks: dynamicSegmentTracks)
    }
    private nonisolated static func normalizedVideoClockDelay(audioStart: TimeInterval, videoStart: TimeInterval)
        -> TimeInterval {
        guard audioStart.isFinite, videoStart.isFinite else { return 0 }
        let delay = audioStart - videoStart
        guard delay.isFinite, abs(delay) <= 60 else { return 0 }
        return abs(delay) < 0.001 ? 0 : delay
    }
    private nonisolated static func videoRoutePrefix(for index: Int) -> String {
        index == 0 ? "video" : "video-\(index)"
    }
    private nonisolated static func qualitySummary(for tracks: [HLSBridgeTrack]) -> String {
        let qualities = tracks.compactMap { $0.stream?.id }
        guard !qualities.isEmpty else { return "-" }
        return qualities.map { "q\($0)" }.joined(separator: "/")
    }
    private nonisolated static func qualitySummary(for renditions: [HLSRendition]) -> String {
        let qualities = renditions.compactMap(\.quality)
        guard !qualities.isEmpty else { return "-" }
        return qualities.map { "q\($0)" }.joined(separator: "/")
    }
    private nonisolated static func masterPlaylistVersion(for videoRenditions: [HLSRendition]) -> Int {
        if videoRenditions.contains(where: { !$0.hlsVideoRangeAttribute.isEmpty }) { return 8 }
        return 7
    }
    private nonisolated static func recordManifestStage(
        metricsID: String?, _ message: String, at timestamp: CFTimeInterval? = nil) async {
        guard let metricsID, !metricsID.isEmpty else { return }
        #if DEBUG
            let eventTime = timestamp ?? CACurrentMediaTime()
            let timestampedMessage = "\(message) monoMs=\(String(format: "%.3f", eventTime * 1_000))"
            let stageEvent = RelatedPrefetchDiagnostics.stageEvent(from: message)
            Task { @MainActor in
                let didRecordTraceEvent = PlayerMetricsLog.recordStartupTraceEvent(
                    metricsID: metricsID, event: stageEvent.name, fields: stageEvent.fields, kind: .manifestStage,
                    at: eventTime)
                if !didRecordTraceEvent {
                    PlayerMetricsLog.record(.manifestStage, metricsID: metricsID, message: timestampedMessage)
                }
            }
        #else
            await PlayerMetricsLog.record(.manifestStage, metricsID: metricsID, message: message)
        #endif
    }
    private nonisolated static func makeOptionalVideoRenditions(
        for tracks: [HLSBridgeTrack], durationHint: TimeInterval?, headers: [String: String], metricsID: String?
    ) async -> [HLSRendition] {
        guard !tracks.isEmpty else { return [] }
        let budget = optionalVideoRenditionBudgetNanoseconds
        let results = await withTaskGroup(of: (Int, HLSRendition)?.self, returning: [(Int, HLSRendition)].self) {
            group in
            for (index, track) in tracks.enumerated() {
                group.addTask {
                    await makeOptionalVideoRendition(
                        for: track, index: index, durationHint: durationHint, headers: headers, metricsID: metricsID,
                        budget: budget)
                }
            }
            var renditions = [(Int, HLSRendition)]()
            for await result in group { if let result { renditions.append(result) } }
            return renditions
        }
        let renditions = results.sorted { $0.0 < $1.0 }.map(\.1)
        if renditions.count < tracks.count {
            await recordManifestStage(metricsID: metricsID, "alternateVideo=\(renditions.count)/\(tracks.count)")
        }
        return renditions
    }
    private nonisolated static func makeOptionalVideoRendition(
        for track: HLSBridgeTrack, index: Int, durationHint: TimeInterval?, headers: [String: String],
        metricsID: String?, budget: UInt64) async -> (Int, HLSRendition)? {
        let buildTask = Task(priority: .utility) { () -> HLSRendition? in
            guard !Task.isCancelled else { return nil }
            do {
                return try await makeRendition(
                    for: track, durationHint: durationHint, headers: headers, metricsID: metricsID)
            } catch {
                PlayerMetricsLog.logger.info(
                    "hlsBridgeAlternateVideoSkipped q=\(track.stream?.id ?? -1, privacy: .public) error=\(error.localizedDescription, privacy: .public)"
                )
                return nil
            }
        }
        let timeoutTask = Task(priority: .utility) { () -> HLSRendition? in
            try? await Task.sleep(nanoseconds: budget)
            return nil
        }
        let rendition = await withTaskGroup(of: HLSRendition?.self, returning: HLSRendition?.self) { group in
            group.addTask { await buildTask.value }
            group.addTask { await timeoutTask.value }
            let firstResult = await group.next() ?? nil
            group.cancelAll()
            buildTask.cancel()
            timeoutTask.cancel()
            return firstResult
        }
        guard let rendition else {
            PlayerMetricsLog.logger.info(
                "hlsBridgeAlternateVideoTimedOut q=\(track.stream?.id ?? -1, privacy: .public)")
            return nil
        }
        return (index, rendition)
    }
    private nonisolated static var optionalVideoRenditionBudgetNanoseconds: UInt64 {
        switch PlaybackEnvironment.current.networkClass {
        case .wifi: return 260_000_000
        case .unknown: return 180_000_000
        case .cellular, .constrained: return 120_000_000
        }
    }
    private nonisolated static var optionalVideoRenditionPostPrimaryWaitNanoseconds: UInt64 {
        guard !AVPlayerStartupPathOptimizationExperiment.stored() else { return 0 }
        switch PlaybackEnvironment.current.networkClass {
        case .wifi: return 220_000_000
        case .unknown: return 160_000_000
        case .cellular, .constrained: return 100_000_000
        }
    }
    private nonisolated static func formatMilliseconds(_ value: Double) -> String {
        let rounded = Int(value.rounded())
        if rounded >= 1000 { return String(format: "%.2fs", Double(rounded) / 1000) }
        return "\(rounded)ms"
    }
    private nonisolated static func startFirstSegmentSpeculativePrefetch(
        for plan: HLSBridgeRoutePlan, headers: [String: String], metricsID: String?
    ) -> Task<Void, Never>? {
        let targets = HLSStartupFirstSegmentPrefetchPolicy.targets(for: plan)
        guard !targets.isEmpty else { return nil }
        return Task.detached(priority: .userInitiated) {
            await withTaskGroup(of: Void.self) { group in
                for target in targets {
                    group.addTask {
                        guard !Task.isCancelled, let primaryURL = target.urls.first else { return }
                        if await VideoRangeCache.shared.data(url: primaryURL, range: target.range) != nil {
                            return
                        }
                        do {
                            let policy = HLSRemoteByteRangeRequestPolicy.bootstrapFetchPolicy(
                                urlCount: target.urls.count, environment: PlaybackEnvironment.current)
                            _ = try await HLSRequestPriorityScheduler.shared.withPermit(
                                priority: .urgent, isAudio: !target.isVideo, deadlineSeconds: 4.0
                            ) {
                                try await fetchByteRange(
                                    target.range, from: target.urls, headers: headers, policy: policy)
                            }
                            await recordManifestStage(
                                metricsID: metricsID,
                                "\(target.isVideo ? "video" : "audio")Seg0Prefetch=ready bytes=\(target.range.length)")
                        } catch {}
                    }
                }
            }
        }
    }
    private nonisolated static func startStreamingFirstSegmentSpeculativePrefetch(
        for plan: HLSBridgeRoutePlan, server: LocalHLSProxyServer, headers: [String: String], metricsID: String?
    ) async {
        let environment = PlaybackEnvironment.current
        guard let primaryVideo = plan.videoRenditions.first,
            let firstVideo = primaryVideo.references.first,
            HLSStartupStreamingPrefetchPolicy.shouldPrefetchStreamingFirstSegment(
                range: firstVideo.range, isVideo: true, environment: environment)
        else { return }
        let canonicalURLs = ([primaryVideo.sourceURL] + primaryVideo.fallbackSourceURLs).removingDuplicates()
        guard let primaryURL = canonicalURLs.first else { return }
        if HLSParallelChunkPolicy.plan(
            range: firstVideo.range,
            sourceURLCount: canonicalURLs.count,
            trackBitrateBps: primaryVideo.bandwidth,
            paceState: HLSTransferPaceMeter.shared.snapshot(),
            snapshot: server.playbackTransferSnapshot(),
            environment: environment,
            isAudio: false
        ) != nil {
            return
        }
        if await VideoRangeCache.shared.data(url: primaryURL, range: firstVideo.range) != nil {
            return
        }
        let preferredURLs = await HLSSourcePreferenceCache.shared.preferredURLs(
            for: canonicalURLs, networkClass: environment.networkClass)
        let selectedURL = preferredURLs.first ?? primaryURL
        let prefetch = HLSStartupPrefetchedStream(
            sourceURL: selectedURL,
            range: firstVideo.range,
            headers: headers,
            unclaimedExpiryNanoseconds: HLSStartupStreamingPrefetchPolicy.unclaimedExpiryNanoseconds(
                environment: environment))
        server.installStartupStreamingPrefetch(prefetch)
        await recordManifestStage(
            metricsID: metricsID,
            "videoSeg0StreamPrefetch=started bytes=\(firstVideo.range.length) host=\(selectedURL.host ?? "-")")
    }
    nonisolated static func startupWarmRanges(
        initialization: HTTPByteRange,
        references: [SIDXParser.Reference],
        isVideo: Bool = true,
        environment: PlaybackEnvironment = .current
    ) -> [HTTPByteRange] {
        var ranges = [initialization]
        if let first = references.first,
            HLSStartupFirstSegmentPrefetchPolicy.shouldPrefetchFirstSegment(
                range: first.range, isVideo: isVideo, environment: environment)
        {
            ranges.append(first.range)
        }
        return ranges
    }
    private nonisolated static func warmRanges(
        _ ranges: [HTTPByteRange], from urls: [URL], headers: [String: String], strategy: HLSByteRangeFetchStrategy,
        delayStepNanoseconds: UInt64 = 180_000_000,
        nonInitializationStoragePolicy: VideoRangeCacheStoragePolicy = .memoryAndDisk
    ) async {
        await withTaskGroup(of: Void.self) { group in
            for (index, range) in ranges.enumerated() {
                let policy: VideoRangeCacheStoragePolicy = index == 0 ? .memoryAndDisk : nonInitializationStoragePolicy
                group.addTask {
                    if index > 0 { try? await Task.sleep(nanoseconds: UInt64(index) * delayStepNanoseconds) }
                    await warmRange(range, from: urls, headers: headers, strategy: strategy, storagePolicy: policy)
                }
            }
        }
    }
    private nonisolated static func warmRange(
        _ range: HTTPByteRange?, from urls: [URL], headers: [String: String], strategy: HLSByteRangeFetchStrategy,
        storagePolicy: VideoRangeCacheStoragePolicy = .memoryAndDisk
    ) async {
        guard let range else { return }
        _ = try? await HLSRequestPriorityScheduler.shared.withPermit(
            priority: .prefetch, isAudio: false, deadlineSeconds: .infinity
        ) {
            try await fetchByteRange(
                range, from: urls, headers: headers, strategy: strategy, storagePolicy: storagePolicy)
        }
    }
    private nonisolated static func makeRendition(
        for track: HLSBridgeTrack, durationHint: TimeInterval?, headers: [String: String], metricsID: String?
    ) async throws -> HLSRendition {
        guard let segmentBase = track.stream?.segmentBase, let initialization = segmentBase.initializationByteRange,
            let indexRange = segmentBase.indexByteRange else { throw PlayerEngineError.unsupportedMedia }
        let start = CACurrentMediaTime()
        let mediaType = track.mediaType.logLabel
        PlayerMetricsLog.logger.info(
            "hlsBridgeRenditionStart media=\(mediaType, privacy: .public) quality=\(track.stream?.id ?? -1, privacy: .public) index=\(indexRange.start, privacy: .public)-\(indexRange.endInclusive, privacy: .public)"
        )
        let renditionResult = try await HLSRenditionCache.shared.cachedOrBuild(
            for: renditionCacheKey(for: track, initialization: initialization, indexRange: indexRange)) {
            let fetchStart = CACurrentMediaTime()
            let sourceURLs = [track.url] + track.fallbackURLs
            #if DEBUG
                @Sendable func bootstrapSuffix(_ kind: String) -> String { kind == "initialization" ? "Init" : "Index" }
                let onBootstrapRequestStart: @Sendable (String, HTTPByteRange) async -> Void = { kind, range in
                    await Self.recordManifestStage(metricsID: metricsID,
                        "\(mediaType)\(bootstrapSuffix(kind))RangeRequestStart range=\(range.start)-\(range.endInclusive) bytes=\(range.length) rangeKind=\(kind) initRange=\(initialization.start)-\(initialization.endInclusive) indexRange=\(indexRange.start)-\(indexRange.endInclusive) cdn=\(RelatedPrefetchDiagnostics.cdnHostLabel(track.url.host))"
                    )
                }
                let onBootstrapFirstByte: @Sendable (String, URL, Int, Double, CFTimeInterval) async -> Void = {
                    kind, url, byteCount, elapsedMilliseconds, timestamp in
                    await Self.recordManifestStage(metricsID: metricsID,
                        "\(mediaType)\(bootstrapSuffix(kind))RangeFirstByte rangeKind=\(kind) source=network cdn=\(RelatedPrefetchDiagnostics.cdnHostLabel(url.host)) firstByteCount=\(byteCount) ttfbMs=\(formatMilliseconds(elapsedMilliseconds))",
                        at: timestamp)
                }
                let onBootstrapComplete:
                    @Sendable (String, VideoRangeCacheFetchSource, URL, Int, Double) async -> Void = {
                        kind, source, url, bytes, elapsedMilliseconds in
                        let sourceLabel = source == .remote ? "network" : (source == .cache ? "memoryCache" : "joined")
                        await Self.recordManifestStage(metricsID: metricsID,
                            "\(mediaType)\(bootstrapSuffix(kind))RangeComplete rangeKind=\(kind) source=\(sourceLabel) cdn=\(RelatedPrefetchDiagnostics.cdnHostLabel(url.host)) bytes=\(bytes) elapsedMs=\(formatMilliseconds(elapsedMilliseconds))"
                        )
                    }
            #else
                let onBootstrapRequestStart: (@Sendable (String, HTTPByteRange) async -> Void)? = nil
                let onBootstrapFirstByte: (@Sendable (String, URL, Int, Double, CFTimeInterval) async -> Void)? = nil
                let onBootstrapComplete:
                    (@Sendable (String, VideoRangeCacheFetchSource, URL, Int, Double) async -> Void)? = nil
            #endif
            let bootstrapPayload = try await fetchRenditionBootstrapPayload(
                initialization: initialization, indexRange: indexRange, from: sourceURLs, headers: headers,
                onRequestStart: onBootstrapRequestStart, onFirstByte: onBootstrapFirstByte,
                onComplete: onBootstrapComplete)
            let initializationData = try await resolvedInitializationData(
                bootstrapPayload.initializationData, for: track, initialization: initialization, from: sourceURLs,
                headers: headers, onRequestStart: onBootstrapRequestStart, onFirstByte: onBootstrapFirstByte,
                onComplete: onBootstrapComplete)
            let bootstrapMilliseconds = PlayerMetricsLog.elapsedMilliseconds(since: fetchStart)
            await recordManifestStage(metricsID: metricsID,
                "\(mediaType)Boot=\(bootstrapPayload.mode) \(formatMilliseconds(PlayerMetricsLog.elapsedMilliseconds(since: fetchStart)))"
            )
            #if DEBUG
                await recordManifestStage(metricsID: metricsID,
                    "sidxFetch media=\(mediaType) mode=\(bootstrapPayload.mode) indexBytes=\(bootstrapPayload.indexData.count) initBytes=\(initializationData?.count ?? 0) elapsedMs=\(formatMilliseconds(bootstrapMilliseconds))"
                )
            #endif
            PlayerMetricsLog.logger.info(
                "hlsBridgeIndexFetched media=\(mediaType, privacy: .public) mode=\(bootstrapPayload.mode, privacy: .public) bytes=\(bootstrapPayload.indexData.count, privacy: .public) initBytes=\(initializationData?.count ?? 0, privacy: .public) elapsedMs=\(PlayerMetricsLog.elapsedMilliseconds(since: fetchStart), format: .fixed(precision: 1), privacy: .public)"
            )
            let parseStart = CACurrentMediaTime()
            #if DEBUG
                await recordManifestStage(
                    metricsID: metricsID, "\(mediaType)SIDXParseStart bytes=\(bootstrapPayload.indexData.count)")
            #endif
            let references = try await SIDXParser.resolveReferences(
                from: bootstrapPayload.indexData, indexRange: indexRange) { window in
                    try await fetchByteRange(window, from: sourceURLs, headers: headers, strategy: .fastFallback)
                }
            let parseMilliseconds = PlayerMetricsLog.elapsedMilliseconds(since: parseStart)
            #if DEBUG
                await recordManifestStage(metricsID: metricsID,
                    "sidxParse media=\(mediaType) refs=\(references.count) elapsedMs=\(formatMilliseconds(parseMilliseconds))"
                )
            #endif
            guard !references.isEmpty else { throw PlayerEngineError.unsupportedMedia }
            let timelineStart = CACurrentMediaTime()
            let resolvedTimelineOffset = await startupTimelineOffset(
                for: track, references: references, headers: headers, metricsID: metricsID)
            let timelineMilliseconds = PlayerMetricsLog.elapsedMilliseconds(since: timelineStart)
            let indexPreparationMilliseconds = PlayerMetricsLog.elapsedMilliseconds(since: parseStart)
            let mapStart = CACurrentMediaTime()
            #if DEBUG
                await recordManifestStage(metricsID: metricsID, "\(mediaType)SegmentMapStart refs=\(references.count)")
            #endif
            let rendition = try makeRendition(
                for: track, initialization: initialization, initializationData: initializationData,
                references: references, durationHint: durationHint, timelineOffsetOverride: resolvedTimelineOffset)
            #if DEBUG
                await recordManifestStage(metricsID: metricsID,
                    "segmentMap media=\(mediaType) refs=\(references.count) elapsedMs=\(formatMilliseconds(PlayerMetricsLog.elapsedMilliseconds(since: mapStart))) timelineMs=\(formatMilliseconds(timelineMilliseconds))"
                )
            #endif
            PlayerMetricsLog.logger.info(
                "hlsBridgeIndexParsed media=\(mediaType, privacy: .public) refs=\(references.count, privacy: .public) elapsedMs=\(indexPreparationMilliseconds, format: .fixed(precision: 1), privacy: .public)"
            )
            return rendition
        }
        let rendition = renditionResult.rendition.rebindingSources(url: track.url, fallbackURLs: track.fallbackURLs)
        let elapsedMilliseconds = PlayerMetricsLog.elapsedMilliseconds(since: start)
        await recordManifestStage(metricsID: metricsID,
            "\(mediaType)RenditionReady cache=\(renditionResult.state.rawValue) refs=\(rendition.references.count) elapsedMs=\(formatMilliseconds(elapsedMilliseconds))"
        )
        PlayerMetricsLog.logger.info(
            "hlsBridgeRenditionReady media=\(mediaType, privacy: .public) state=\(renditionResult.state.rawValue, privacy: .public) elapsedMs=\(elapsedMilliseconds, format: .fixed(precision: 1), privacy: .public)"
        )
        await recordManifestStage(metricsID: metricsID,
            "\(mediaType)=\(renditionResult.state.rawValue) \(formatMilliseconds(elapsedMilliseconds)) refs=\(rendition.references.count)"
        )
        return rendition
    }
    private struct HLSRenditionBootstrapPayload: Sendable {
        let initializationData: Data?
        let indexData: Data
        let mode: String
    }
    private nonisolated static func fetchRenditionBootstrapPayload(
        initialization: HTTPByteRange, indexRange: HTTPByteRange, from urls: [URL], headers: [String: String],
        onRequestStart: (@Sendable (String, HTTPByteRange) async -> Void)? = nil,
        onFirstByte: (@Sendable (String, URL, Int, Double, CFTimeInterval) async -> Void)? = nil,
        onComplete: (@Sendable (String, VideoRangeCacheFetchSource, URL, Int, Double) async -> Void)? = nil
    ) async throws -> HLSRenditionBootstrapPayload {
        let strategy = bootstrapFetchStrategy(urlCount: urls.count)
        if let combinedRange = combinedBootstrapRange(initialization: initialization, indexRange: indexRange) {
            do {
                await onRequestStart?("combinedInitAndIndex", combinedRange)
                let combinedData = try await fetchByteRange(
                    combinedRange, from: urls, headers: headers, policy: strategy,
                    onFirstByte: onFirstByte.map { callback in
                        { @Sendable url, count, ttfb, at in
                            await callback("combinedInitAndIndex", url, count, ttfb, at)
                        }
                    }, onComplete: { source, url, count, elapsed in
                        await onComplete?("combinedInitAndIndex", source, url, count, elapsed)
                    })
                if let initializationData = dataSlice(for: initialization, in: combinedData, baseRange: combinedRange),
                    let indexData = dataSlice(for: indexRange, in: combinedData, baseRange: combinedRange) {
                    return HLSRenditionBootstrapPayload(initializationData: initializationData, indexData: indexData,
                        mode: "\(strategy.fetchStrategy.logLabel)+init")
                }
            } catch {
                PlayerMetricsLog.logger.info(
                    "hlsBridgeBootstrapCombinedFallback range=\(combinedRange.start, privacy: .public)-\(combinedRange.endInclusive, privacy: .public) error=\(error.localizedDescription, privacy: .public)"
                )
            }
        }
        await onRequestStart?("indexOnly", indexRange)
        let indexData = try await fetchByteRange(indexRange, from: urls, headers: headers, policy: strategy,
            onFirstByte: onFirstByte.map { callback in
                { @Sendable url, count, ttfb, at in await callback("indexOnly", url, count, ttfb, at) }
            },
            onComplete: { source, url, count, elapsed in await onComplete?("indexOnly", source, url, count, elapsed) })
        return HLSRenditionBootstrapPayload(
            initializationData: nil, indexData: indexData, mode: strategy.fetchStrategy.logLabel)
    }
    nonisolated static func allowsCellularStartupTailRescue(environment: PlaybackEnvironment) -> Bool {
        environment.networkClass == .cellular
            && !environment.isLowPowerModeEnabled
            && !environment.isThermallyConstrained
    }
    nonisolated static func startupHedgeDelayNanoseconds(
        for environment: PlaybackEnvironment = .current
    ) -> UInt64 {
        LocalHLSProxyServer.startupHedgeDelayNanoseconds(for: environment)
    }
    nonisolated static func shouldHedgeStartupRange(
        path: String, sourceURLCount: Int, environment: PlaybackEnvironment, startupMediaHedgeActive: Bool
    ) -> Bool {
        LocalHLSProxyServer.shouldHedgeStartupRange(
            path: path, sourceURLCount: sourceURLCount, environment: environment,
            startupMediaHedgeActive: startupMediaHedgeActive)
    }
    nonisolated static func shouldSessionAvoidSlowStartupHost(
        path: String, elapsedMilliseconds: Double, bytes: Int, sourceURLCount: Int, environment: PlaybackEnvironment
    ) -> Bool {
        LocalHLSProxyServer.shouldSessionAvoidSlowStartupHost(
            path: path, elapsedMilliseconds: elapsedMilliseconds, bytes: bytes,
            sourceURLCount: sourceURLCount, environment: environment)
    }
    nonisolated static func bootstrapCombinedLimits(
        environment: PlaybackEnvironment = .current
    ) -> (maxRangeBytes: Int64, maxGapBytes: Int64) {
        if !environment.shouldPreferConservativePlayback {
            return (maxWiFiBootstrapCombinedRangeBytes, maxWiFiBootstrapCombinedGapBytes)
        }
        if allowsCellularStartupTailRescue(environment: environment) {
            return (maxCellularBootstrapCombinedRangeBytes, maxCellularBootstrapCombinedGapBytes)
        }
        return (maxBootstrapCombinedRangeBytes, maxBootstrapCombinedGapBytes)
    }
    nonisolated static func combinedBootstrapRange(
        initialization: HTTPByteRange, indexRange: HTTPByteRange, environment: PlaybackEnvironment = .current
    ) -> HTTPByteRange? {
        guard initialization.length > 0, indexRange.length > 0 else { return nil }
        let lowerBound = min(initialization.start, indexRange.start)
        let upperBound = max(initialization.endInclusive, indexRange.endInclusive)
        guard upperBound >= lowerBound else { return nil }
        let gap: Int64
        if initialization.endInclusive < indexRange.start {
            gap = indexRange.start - initialization.endInclusive - 1
        } else if indexRange.endInclusive < initialization.start {
            gap = initialization.start - indexRange.endInclusive - 1
        } else { gap = 0 }
        let combinedLength = upperBound - lowerBound + 1
        let limits = bootstrapCombinedLimits(environment: environment)
        guard gap <= limits.maxGapBytes, combinedLength <= limits.maxRangeBytes else { return nil }
        return HTTPByteRange(start: lowerBound, endInclusive: upperBound)
    }
    private nonisolated static func dataSlice(for range: HTTPByteRange, in data: Data, baseRange: HTTPByteRange)
        -> Data? {
        guard range.start >= baseRange.start, range.endInclusive <= baseRange.endInclusive,
            let lowerBound = Int(exactly: range.start - baseRange.start), let length = Int(exactly: range.length),
            length > 0, lowerBound >= 0, lowerBound + length <= data.count else { return nil }
        return data.subdata(in: lowerBound..<(lowerBound + length))
    }
    private nonisolated static func bootstrapFetchStrategy(urlCount: Int) -> HLSBootstrapFetchPolicy {
        HLSRemoteByteRangeRequestPolicy.bootstrapFetchPolicy(
            urlCount: urlCount, environment: PlaybackEnvironment.current)
    }
    private nonisolated static let maxBootstrapCombinedRangeBytes: Int64 = 256 * 1024
    private nonisolated static let maxBootstrapCombinedGapBytes: Int64 = 32 * 1024
    private nonisolated static let maxCellularBootstrapCombinedRangeBytes: Int64 = 384 * 1024
    private nonisolated static let maxCellularBootstrapCombinedGapBytes: Int64 = 48 * 1024
    private nonisolated static let maxWiFiBootstrapCombinedRangeBytes: Int64 = 512 * 1024
    private nonisolated static let maxWiFiBootstrapCombinedGapBytes: Int64 = 64 * 1024
    fileprivate nonisolated static func fetchByteRange(_ range: HTTPByteRange, from url: URL, headers: [String: String])
        async throws -> Data {
        try await VideoRangeCache.shared.cachedOrFetch(url: url, range: range) {
            try await fetchRemoteByteRangeWithRetry(range, from: url, headers: headers, policy: .default(for: range))
        }
    }
    fileprivate nonisolated static func fetchByteRange(
        _ range: HTTPByteRange, from urls: [URL], headers: [String: String],
        strategy: HLSByteRangeFetchStrategy = .sequential,
        storagePolicy: VideoRangeCacheStoragePolicy = .memoryAndDisk,
        onFirstByte: (@Sendable (URL, Int, Double, CFTimeInterval) async -> Void)? = nil,
        onComplete: (@Sendable (VideoRangeCacheFetchSource, URL, Int, Double) async -> Void)? = nil
    ) async throws -> Data {
        try await fetchByteRange(range, from: urls, headers: headers,
            policy: HLSBootstrapFetchPolicy(fetchStrategy: strategy, remoteRequestPolicy: .default(for: range)),
            storagePolicy: storagePolicy, onFirstByte: onFirstByte, onComplete: onComplete)
    }
    nonisolated static func fetchByteRange(
        _ range: HTTPByteRange, from urls: [URL], headers: [String: String], policy: HLSBootstrapFetchPolicy,
        storagePolicy: VideoRangeCacheStoragePolicy = .memoryAndDisk,
        onFirstByte: (@Sendable (URL, Int, Double, CFTimeInterval) async -> Void)? = nil,
        onComplete: (@Sendable (VideoRangeCacheFetchSource, URL, Int, Double) async -> Void)? = nil
    ) async throws -> Data {
        let canonicalSourceURLs = urls.removingDuplicates()
        guard let primaryURL = canonicalSourceURLs.first else { throw PlayerEngineError.unsupportedMedia }
        let networkClass = PlaybackEnvironment.current.networkClass
        let sourceURLs = await HLSSourcePreferenceCache.shared.preferredURLs(
            for: canonicalSourceURLs, networkClass: networkClass)
        guard policy.fetchStrategy.isFastFallback, sourceURLs.count > 1 else {
            return try await fetchByteRangeSequential(range, from: sourceURLs, primaryURL: primaryURL, headers: headers,
                remoteRequestPolicy: policy.remoteRequestPolicy, networkClass: networkClass,
                storagePolicy: storagePolicy, onFirstByte: onFirstByte, onComplete: onComplete)
        }
        return try await fetchByteRangeFastFallback(range, from: sourceURLs, primaryURL: primaryURL, headers: headers,
            remoteRequestPolicy: policy.remoteRequestPolicy, networkClass: networkClass, storagePolicy: storagePolicy,
            onFirstByte: onFirstByte, onComplete: onComplete)
    }
    private nonisolated static func fetchByteRangeSequential(
        _ range: HTTPByteRange, from sourceURLs: [URL], primaryURL: URL, headers: [String: String],
        remoteRequestPolicy: HLSRemoteByteRangeRequestPolicy, networkClass: PlaybackEnvironment.NetworkClass,
        storagePolicy: VideoRangeCacheStoragePolicy,
        onFirstByte: (@Sendable (URL, Int, Double, CFTimeInterval) async -> Void)?,
        onComplete: (@Sendable (VideoRangeCacheFetchSource, URL, Int, Double) async -> Void)?) async throws -> Data {
        guard !sourceURLs.isEmpty else { throw PlayerEngineError.unsupportedMedia }
        var lastError: Error?
        for (index, url) in sourceURLs.enumerated() {
            try Task.checkCancellation()
            let fetchStart = CACurrentMediaTime()
            do {
                let cacheResult = try await VideoRangeCache.shared.cachedOrFetchWithSource(
                    url: url, range: range, storagePolicy: storagePolicy
                ) {
                    try await fetchRemoteByteRangeWithRetry(
                        range, from: url, headers: headers, policy: remoteRequestPolicy, onFirstByte: onFirstByte)
                }
                let data = cacheResult.data
                await onComplete?(
                    cacheResult.source, url, data.count, PlayerMetricsLog.elapsedMilliseconds(since: fetchStart))
                if cacheResult.source == .remote {
                    await HLSSourcePreferenceCache.shared.recordResult(url: url, for: sourceURLs,
                        elapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: fetchStart),
                        bytes: Int64(data.count), succeeded: true, networkClass: networkClass)
                }
                if index > 0 {
                    if cacheResult.source == .remote {
                        await HLSSourcePreferenceCache.shared.recordPreferredURL(
                            url, for: sourceURLs, networkClass: networkClass)
                    }
                    await VideoRangeCache.shared.store(
                        data, url: primaryURL, range: range, storagePolicy: storagePolicy)
                    PlayerMetricsLog.logger.info(
                        "hlsBridgeByteRangeFallbackSuccess fallbackIndex=\(index, privacy: .public) range=\(range.start, privacy: .public)-\(range.endInclusive, privacy: .public)"
                    )
                }
                return data
            } catch {
                await HLSSourcePreferenceCache.shared.recordFailure(url: url, for: sourceURLs,
                    elapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: fetchStart), error: error,
                    networkClass: networkClass)
                lastError = error
                guard index < sourceURLs.count - 1, !Task.isCancelled else { break }
                PlayerMetricsLog.logger.info(
                    "hlsBridgeByteRangeFallbackSwitch fallbackIndex=\(index + 1, privacy: .public) range=\(range.start, privacy: .public)-\(range.endInclusive, privacy: .public) error=\(error.localizedDescription, privacy: .public)"
                )
            }
        }
        throw lastError ?? PlayerEngineError.unsupportedMedia
    }
    private nonisolated static func fetchByteRangeFastFallback(
        _ range: HTTPByteRange, from sourceURLs: [URL], primaryURL: URL, headers: [String: String],
        remoteRequestPolicy: HLSRemoteByteRangeRequestPolicy, networkClass: PlaybackEnvironment.NetworkClass,
        storagePolicy: VideoRangeCacheStoragePolicy,
        onFirstByte: (@Sendable (URL, Int, Double, CFTimeInterval) async -> Void)?,
        onComplete: (@Sendable (VideoRangeCacheFetchSource, URL, Int, Double) async -> Void)?) async throws -> Data {
        let fallbackStart = CACurrentMediaTime()
        let result: Result<(index: Int, data: Data, source: VideoRangeCacheFetchSource), Error> = await withTaskGroup(
            of: Result<(index: Int, data: Data, source: VideoRangeCacheFetchSource), Error>.self) { group in
            for (index, url) in sourceURLs.enumerated() {
                group.addTask(priority: .userInitiated) {
                    var fetchStart = CACurrentMediaTime()
                    do {
                        if index > 0 {
                            let delay = remoteRequestPolicy.fastFallbackDelayNanoseconds(forSourceIndex: index)
                            try await Task.sleep(nanoseconds: delay)
                        }
                        // CDN scoring measures request work, excluding fallback scheduling delay.
                        fetchStart = CACurrentMediaTime()
                        let cacheResult = try await VideoRangeCache.shared.cachedOrFetchWithSource(
                            url: url, range: range, storagePolicy: storagePolicy) {
                            try await fetchRemoteByteRangeWithRetry(
                                range, from: url, headers: headers, policy: remoteRequestPolicy,
                                onFirstByte: onFirstByte)
                        }
                        let data = cacheResult.data
                        if cacheResult.source == .remote {
                            await HLSSourcePreferenceCache.shared.recordResult(url: url, for: sourceURLs,
                                elapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: fetchStart),
                                bytes: Int64(data.count), succeeded: true, networkClass: networkClass)
                        }
                        #if DEBUG
                            RecoveryRangeTaskContext.current?.record("rangeCandidateReady", url: url, range: range,
                                fields: ["candidateIndex": String(index), "source": cacheResult.source == .cache
                                        ? "cache" : cacheResult.source == .pending ? "joined" : "network", ])
                        #endif
                        return .success((index, data, cacheResult.source))
                    } catch {
                        #if DEBUG
                            RecoveryRangeTaskContext.current?.record("rangeCandidateFailed", url: url, range: range,
                                fields: ["candidateIndex": String(index), "cancelled": String(
                                        error is CancellationError || (error as? URLError)?.code == .cancelled), ])
                        #endif
                        await HLSSourcePreferenceCache.shared.recordFailure(url: url, for: sourceURLs,
                            elapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: fetchStart), error: error,
                            networkClass: networkClass)
                        return .failure(error)
                    }
                }
            }
            var lastError: Error?
            for await result in group {
                switch result {
                case .success(let payload):
                    #if DEBUG
                        RecoveryRangeTaskContext.current?.record(
                            "rangeFallbackWinner", url: sourceURLs[safe: payload.index], range: range,
                            fields: ["candidateIndex": String(payload.index)])
                    #endif
                    group.cancelAll()
                    return Result<(index: Int, data: Data, source: VideoRangeCacheFetchSource), Error>.success(payload)
                case .failure(let error): lastError = error
                }
            }
            return .failure(lastError ?? PlayerEngineError.unsupportedMedia)
        }
        #if DEBUG
            RecoveryRangeTaskContext.current?.record("rangeFallbackGroupExited")
        #endif
        switch result {
        case .success(let payload): if let url = sourceURLs[safe: payload.index] {
                await onComplete?(
                    payload.source, url, payload.data.count, PlayerMetricsLog.elapsedMilliseconds(since: fallbackStart))
            }
            if payload.source == .remote, let preferredURL = sourceURLs[safe: payload.index] {
                await HLSSourcePreferenceCache.shared.recordPreferredURL(
                    preferredURL, for: sourceURLs, networkClass: networkClass)
            }
            if payload.index > 0 {
                await VideoRangeCache.shared.store(
                    payload.data, url: primaryURL, range: range, storagePolicy: storagePolicy)
                PlayerMetricsLog.logger.info(
                    "hlsBridgeByteRangeFastFallbackSuccess fallbackIndex=\(payload.index, privacy: .public) range=\(range.start, privacy: .public)-\(range.endInclusive, privacy: .public)"
                )
            }
            return payload.data
        case .failure(let error): throw error
        }
    }
    private nonisolated static func fetchRemoteByteRangeWithRetry(
        _ range: HTTPByteRange, from url: URL, headers: [String: String], policy: HLSRemoteByteRangeRequestPolicy,
        onFirstByte: (@Sendable (URL, Int, Double, CFTimeInterval) async -> Void)? = nil) async throws -> Data {
        var lastError: Error?
        for attempt in 0..<policy.attempts {
            do {
                return try await fetchRemoteByteRange(
                    range, from: url, headers: headers, timeoutInterval: policy.timeoutInterval(for: range),
                    onFirstByte: onFirstByte)
            } catch {
                lastError = error
                guard attempt < policy.attempts - 1, !Task.isCancelled else { break }
                PlayerMetricsLog.logger.info(
                    "hlsBridgeByteRangeRetry attempt=\(attempt + 1, privacy: .public) range=\(range.start, privacy: .public)-\(range.endInclusive, privacy: .public) error=\(error.localizedDescription, privacy: .public)"
                )
                try? await Task.sleep(nanoseconds: policy.retryDelayNanoseconds)
            }
        }
        throw lastError ?? PlayerEngineError.unsupportedMedia
    }
    fileprivate nonisolated static func fetchRemoteByteRange(
        _ range: HTTPByteRange, from url: URL, headers: [String: String]) async throws -> Data {
        try await fetchRemoteByteRange(range, from: url, headers: headers,
            timeoutInterval: HLSRemoteByteRangeRequestPolicy.default(for: range).timeoutInterval(for: range))
    }
    fileprivate nonisolated static func fetchRemoteByteRange(
        _ range: HTTPByteRange, from url: URL, headers: [String: String], timeoutInterval: TimeInterval,
        onFirstByte: (@Sendable (URL, Int, Double, CFTimeInterval) async -> Void)? = nil) async throws -> Data {
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.timeoutInterval = timeoutInterval
        request.networkServiceType = .video
        headers.forEach { request.setValue($0.value, forHTTPHeaderField: $0.key) }
        request.setValue("bytes=\(range.start)-\(range.endInclusive)", forHTTPHeaderField: "Range")
        let data: Data
        let response: URLResponse
        do {
            let lease = BiliPlaybackNetworkSessionPool.shared.playbackDataSessionLease()
            defer { withExtendedLifetime(lease) {} }
            let session = lease.session
            if let onFirstByte, range.length <= 16 * 1024 {
                // This buffered helper primarily fetches small SIDX/init ranges.
                // Keep byte-wise diagnostics bounded so larger media responses
                // retain the normal `data(for:)` path and its transfer behavior.
                let requestStart = CACurrentMediaTime()
                let (bytes, receivedResponse) = try await session.bytes(for: request)
                response = receivedResponse
                var collected = Data()
                collected.reserveCapacity(Int(range.length))
                var didReportFirstByte = false
                for try await byte in bytes {
                    if !didReportFirstByte {
                        didReportFirstByte = true
                        let firstByteAt = CACurrentMediaTime()
                        await onFirstByte(url, 1, max((firstByteAt - requestStart) * 1_000, 0), firstByteAt)
                    }
                    collected.append(byte)
                }
                data = collected
            } else { (data, response) = try await session.data(for: request) }
        } catch let error as URLError { throw HLSBridgeRemoteFailure.urlSession(error, url: url, range: range) } catch {
            throw error
        }
        do { try HLSRemoteRangeResponseValidator.validate(response, requestedRange: range, url: url) } catch {
            if let httpResponse = response as? HTTPURLResponse {
                PlayerMetricsLog.logger.error(
                    "hlsBridgeByteRangeHTTPError status=\(httpResponse.statusCode, privacy: .public) range=\(range.start, privacy: .public)-\(range.endInclusive, privacy: .public) url=\(url.absoluteString, privacy: .private)"
                )
            }
            throw error
        }
        guard !data.isEmpty else {
            PlayerMetricsLog.logger.error(
                "hlsBridgeByteRangeEmptyResponse range=\(range.start, privacy: .public)-\(range.endInclusive, privacy: .public) url=\(url.absoluteString, privacy: .private)"
            )
            throw HLSBridgeRemoteFailure.emptyResponse(url: url, range: range)
        }
        return data
    }
    @discardableResult nonisolated static func warmup(
        videoTrack: HLSBridgeTrack, audioTrack: HLSBridgeTrack?, headers: [String: String],
        around playbackTime: TimeInterval? = nil, taskPriority: TaskPriority = .utility) async -> Bool {
        await warmup(videoTracks: [videoTrack], audioTrack: audioTrack, headers: headers, around: playbackTime,
            taskPriority: taskPriority)
    }
    nonisolated static func warmStartupPackets(
        videoTrack: HLSBridgeTrack, audioTrack: HLSBridgeTrack, headers: [String: String]
    ) async -> HLSStartupPacketWarmupResult {
        async let videoReady = warmup(track: videoTrack, headers: headers)
        async let audioReady = warmup(track: audioTrack, headers: headers)
        let result = await (videoReady, audioReady)
        return HLSStartupPacketWarmupResult(videoReady: result.0, audioReady: result.1)
    }
    @discardableResult nonisolated static func warmup(
        videoTracks: [HLSBridgeTrack], audioTrack: HLSBridgeTrack?, headers: [String: String],
        around playbackTime: TimeInterval? = nil, taskPriority: TaskPriority = .utility) async -> Bool {
        let tracks = videoTracks + [audioTrack].compactMap { $0 }
        guard !tracks.isEmpty else { return false }
        return await withTaskGroup(of: Bool.self, returning: Bool.self) { group in
            for track in tracks {
                group.addTask(priority: taskPriority) {
                    await warmup(track: track, headers: headers, around: playbackTime)
                }
            }
            var didWarm = false
            for await result in group where result { didWarm = true }
            return didWarm
        }
    }
    nonisolated static func clearWarmupCache(for mediaURLs: Set<String> = []) async {
        guard !mediaURLs.isEmpty else {
            await HLSBridgeRoutePlanCache.shared.removeAll()
            await LocalHLSBridgeInstanceCache.shared.removeAll()
            await HLSRenditionCache.shared.removeAll()
            return }
        await HLSBridgeRoutePlanCache.shared.removeAll(containingAny: mediaURLs)
        await LocalHLSBridgeInstanceCache.shared.removeAll(containingAny: mediaURLs)
        await HLSRenditionCache.shared.removeAll(containingAny: mediaURLs)
    }
    nonisolated static func sourceDiagnostics(for urls: [URL]) async -> [HLSBridgeSourceDiagnosticsSnapshot] {
        await HLSSourcePreferenceCache.shared.diagnostics(for: urls)
    }
    nonisolated static func flushSourcePreferencesForBackground() async {
        await HLSSourcePreferenceCache.shared.flushPendingPersist()
    }
    private nonisolated static func warmup(
        track: HLSBridgeTrack, headers: [String: String], around playbackTime: TimeInterval? = nil) async -> Bool {
        guard let segmentBase = track.stream?.segmentBase, let initialization = segmentBase.initializationByteRange,
            let indexRange = segmentBase.indexByteRange else { return false }
        do {
            let sourceURLs = [track.url] + track.fallbackURLs
            let renditionResult = try await HLSRenditionCache.shared.cachedOrBuild(
                for: renditionCacheKey(for: track, initialization: initialization, indexRange: indexRange)) {
                let bootstrapPayload = try await fetchRenditionBootstrapPayload(
                    initialization: initialization, indexRange: indexRange, from: sourceURLs, headers: headers)
                let initializationData = try await resolvedInitializationData(
                    bootstrapPayload.initializationData, for: track, initialization: initialization, from: sourceURLs,
                    headers: headers)
                let references = try await SIDXParser.resolveReferences(
                    from: bootstrapPayload.indexData, indexRange: indexRange) { window in
                        try await fetchByteRange(window, from: sourceURLs, headers: headers, strategy: .fastFallback)
                    }
                guard !references.isEmpty else { throw PlayerEngineError.unsupportedMedia }
                let resolvedTimelineOffset = await startupTimelineOffset(
                    for: track, references: references, headers: headers, metricsID: nil)
                return try makeRendition(
                    for: track, initialization: initialization, initializationData: initializationData,
                    references: references, durationHint: nil, timelineOffsetOverride: resolvedTimelineOffset)
            }
            let strategy = bootstrapFetchStrategy(urlCount: sourceURLs.count)
            let isResumeWarmup = playbackTime.map { $0.isFinite && $0 > 0 } ?? false
            await warmRanges(warmRanges(
                    initialization: initialization, references: renditionResult.rendition.references,
                    mediaTimeOffset: renditionResult.rendition.mediaTimeOffset,
                    isVideo: track.mediaType.isVideo,
                    includeExtraVideoSegment: track.mediaType.isVideo, around: playbackTime), from: sourceURLs,
                headers: headers, strategy: strategy.fetchStrategy, delayStepNanoseconds: 0,
                nonInitializationStoragePolicy: isResumeWarmup ? .memoryOnly : .memoryAndDisk)
            return true
        } catch { return false }
    }
    private nonisolated static func warmRanges(
        initialization: HTTPByteRange, references: [SIDXParser.Reference], mediaTimeOffset: TimeInterval,
        isVideo: Bool, includeExtraVideoSegment: Bool, around playbackTime: TimeInterval?) -> [HTTPByteRange] {
        guard let playbackTime, playbackTime.isFinite, playbackTime > 0 else {
            return startupWarmRanges(initialization: initialization, references: references, isVideo: isVideo)
        }
        guard !references.isEmpty else { return [initialization] }
        let targetTime = max(0, playbackTime + mediaTimeOffset)
        let startIndex = references.lastIndex { reference in reference.startTime <= targetTime } ?? 0
        let segmentCount = includeExtraVideoSegment ? 3 : 2
        let endIndex = min(references.count, startIndex + segmentCount)
        return [initialization] + references[startIndex..<endIndex].map(\.range)
    }
    private nonisolated static func makeRendition(
        for track: HLSBridgeTrack, initialization: HTTPByteRange, initializationData: Data?,
        references: [SIDXParser.Reference], durationHint: TimeInterval?,
        timelineOffsetOverride: HLSRenditionTimelineOffset?) throws -> HLSRendition {
        let timelineOffset = timelineOffsetOverride
            ?? HLSRenditionTimelineOffset(baseMediaDecodeTimeTicks: references.first?.startTimeTicks ?? 0)
        let mediaTimeOffsetTicks = timelineOffset.baseMediaDecodeTimeTicks
        let timescale = references.first?.timescale ?? 0
        let mediaTimeOffset = timescale > 0
            ? TimeInterval(mediaTimeOffsetTicks) / TimeInterval(timescale) : references.first?.startTime ?? 0
        let dolbyVisionConfiguration = dolbyVisionConfiguration(for: track, initializationData: initializationData)
        let streamCodec = normalizedCodec(track.stream?.codecs, mediaType: track.mediaType)
        let usesHEVCCompatibleHLS = track.dynamicRange == .dolbyVision && dolbyVisionConfiguration == nil
            ? false : usesHEVCCompatibleHLS(for: track, codec: streamCodec)
        let hevcInitializationNormalization = dolbyVisionConfiguration == nil && usesHEVCCompatibleHLS
            ? DolbyVisionCodecConfiguration.normalizedHEVCInitializationDataForHLS(
                initializationData, dynamicRange: track.dynamicRange) : nil
        let initializationNormalization =
            dolbyVisionConfiguration?.normalizedInitializationDataForHLS(initializationData)
            ?? hevcInitializationNormalization
        let normalizedInitializationData = initializationNormalization?.data ?? initializationData
        let videoColorInformation = track.mediaType.isVideo ? DolbyVisionCodecConfiguration.videoColorInformation(
                from: normalizedInitializationData ?? initializationData) : nil
        let hlsBaseLayerCodec = initializationNormalization?.hlsBaseLayerCodec
            ?? (usesHEVCCompatibleHLS ? DolbyVisionCodecConfiguration.hlsCompatibleHEVCCodec(
                    from: streamCodec, initializationData: initializationData) : nil)
        let rendition = HLSRendition(
            sourceURL: track.url, fallbackSourceURLs: track.fallbackURLs, mediaType: track.mediaType,
            quality: track.stream?.id, initialization: initialization, initializationData: normalizedInitializationData,
            references: references, targetDuration: max(references.map(\.duration).max() ?? durationHint ?? 1, 1),
            bandwidth: max(track.stream?.bandwidth ?? 0, 128_000), codec: streamCodec, mediaTimeOffset: mediaTimeOffset,
            baseMediaDecodeTimeOffsetTicks: timelineOffset.baseMediaDecodeTimeTicks, dynamicRange: track.dynamicRange,
            dolbyVisionConfiguration: dolbyVisionConfiguration, videoColorInformation: videoColorInformation,
            hlsBaseLayerCodec: hlsBaseLayerCodec, dimensions: track.stream?.hlsDimensions,
            frameRate: DASHStream.numericFrameRate(from: track.stream?.frameRate))
        if let dolbyVisionConfiguration {
            PlayerMetricsLog.logger.info(
                "hlsBridgeDolbyVisionConfigured q=\(track.stream?.id ?? -1, privacy: .public) sourceCodec=\(rendition.codec, privacy: .public) baseCodec=\(rendition.hlsCompatibleBaseLayerCodec, privacy: .public) box=\(dolbyVisionConfiguration.boxType, privacy: .public) profile=\(dolbyVisionConfiguration.profile, privacy: .public) level=\(dolbyVisionConfiguration.level, privacy: .public) compatibility=\(dolbyVisionConfiguration.baseLayerSignalCompatibilityID, privacy: .public) color=\(videoColorInformation?.diagnosticSummary ?? "-", privacy: .public) sampleEntry=\(initializationNormalization?.originalSampleEntryType ?? "-", privacy: .public) hlsSampleEntry=\(initializationNormalization?.hlsSampleEntryType ?? "-", privacy: .public) initRewrite=\(initializationNormalization?.didRewriteSampleEntry == true, privacy: .public) hlsCodec=\(rendition.hlsAdvertisedCodec, privacy: .public) videoRange=\(rendition.hlsVideoRangeValue ?? "-", privacy: .public)"
            )
        } else if usesHEVCCompatibleHLS {
            PlayerMetricsLog.logger.info(
                "hlsBridgeHEVCConfigured q=\(track.stream?.id ?? -1, privacy: .public) dynamicRange=\(track.dynamicRange.rawValue, privacy: .public) color=\(videoColorInformation?.diagnosticSummary ?? "-", privacy: .public) sourceCodec=\(rendition.codec, privacy: .public) hlsCodec=\(rendition.hlsAdvertisedCodec, privacy: .public) videoRange=\(rendition.hlsVideoRangeValue ?? "-", privacy: .public) sampleEntry=\(initializationNormalization?.originalSampleEntryType ?? "-", privacy: .public) hlsSampleEntry=\(initializationNormalization?.hlsSampleEntryType ?? "-", privacy: .public) initRewrite=\(initializationNormalization?.didRewriteSampleEntry == true, privacy: .public)"
            )
        }
        return rendition
    }
    private nonisolated static func resolvedInitializationData(
        _ existingData: Data?, for track: HLSBridgeTrack, initialization: HTTPByteRange, from sourceURLs: [URL],
        headers: [String: String], onRequestStart: (@Sendable (String, HTTPByteRange) async -> Void)? = nil,
        onFirstByte: (@Sendable (String, URL, Int, Double, CFTimeInterval) async -> Void)? = nil,
        onComplete: (@Sendable (String, VideoRangeCacheFetchSource, URL, Int, Double) async -> Void)? = nil
    ) async throws -> Data? {
        guard existingData == nil, track.mediaType.isVideo, track.dynamicRange.isHDR else { return existingData }
        await onRequestStart?("initialization", initialization)
        return try await fetchByteRange(initialization, from: sourceURLs, headers: headers,
            policy: bootstrapFetchStrategy(urlCount: sourceURLs.count),
            onFirstByte: onFirstByte.map { callback in
                { @Sendable url, count, ttfb, at in await callback("initialization", url, count, ttfb, at) }
            },
            onComplete: { source, url, count, elapsed in
                await onComplete?("initialization", source, url, count, elapsed)
            })
    }
    private nonisolated static func dolbyVisionConfiguration(for track: HLSBridgeTrack, initializationData: Data?)
        -> DolbyVisionCodecConfiguration? {
        guard track.mediaType.isVideo, track.dynamicRange == .dolbyVision else { return nil }
        guard let configuration = DolbyVisionCodecConfiguration.parse(from: initializationData) else {
            PlayerMetricsLog.logger.info(
                "hlsBridgeDolbyVisionFallback reason=missingConfiguration codec=\(track.stream?.codecs ?? "-", privacy: .public) q=\(track.stream?.id ?? -1, privacy: .public)"
            )
            return nil
        }
        return configuration
    }
    private nonisolated static func usesHEVCCompatibleHLS(for track: HLSBridgeTrack, codec: String) -> Bool {
        guard track.mediaType.isVideo else { return false }
        let lowercasedCodec = codec.lowercased()
        return track.dynamicRange.isHDR || track.stream?.isHEVCVideoCodec == true || lowercasedCodec.contains("hvc1")
            || lowercasedCodec.contains("hev1") || lowercasedCodec.contains("dvh1") || lowercasedCodec.contains("dvhe")
    }
    private nonisolated static func startupTimelineOffset(
        for track: HLSBridgeTrack, references: [SIDXParser.Reference], headers _: [String: String], metricsID: String?
    ) async -> HLSRenditionTimelineOffset? {
        guard let firstReference = references.first else { return nil }
        await recordManifestStage(metricsID: metricsID, "\(track.mediaType.logLabel)Probe=sidx")
        return HLSRenditionTimelineOffset(baseMediaDecodeTimeTicks: firstReference.startTimeTicks)
    }
    private nonisolated static func renditionCacheKey(
        for track: HLSBridgeTrack, initialization: HTTPByteRange, indexRange: HTTPByteRange) -> String {
        let mediaType = switch track.mediaType {
            case .audio: "audio"
            case .video: "video"
            }
        return ["timeline-v24-canonical-media-identity", mediaType, track.canonicalMediaCacheIdentity,
            "\(initialization.start)-\(initialization.endInclusive)", "\(indexRange.start)-\(indexRange.endInclusive)",
            "\(track.stream?.bandwidth ?? 0)", track.stream?.codecs ?? "", track.dynamicRange.rawValue,
        ].joined(separator: "|")
    }
    private nonisolated static func bridgeTrackCacheKey(for track: HLSBridgeTrack) -> String? {
        guard let segmentBase = track.stream?.segmentBase, let initialization = segmentBase.initializationByteRange,
            let indexRange = segmentBase.indexByteRange else { return nil }
        let mediaType = switch track.mediaType {
            case .audio: "audio"
            case .video: "video"
            }
        let stableMediaIdentity: String = {
            if let rawBase = track.stream?.baseURL, let baseURL = URL(string: rawBase) {
                return VideoRangeCache.canonicalMediaIdentity(for: baseURL)
            }
            return track.canonicalMediaCacheIdentity
        }()
        return ["route-track-v3-canonical", mediaType, stableMediaIdentity,
            "\(initialization.start)-\(initialization.endInclusive)", "\(indexRange.start)-\(indexRange.endInclusive)",
            "\(track.stream?.bandwidth ?? 0)", track.stream?.codecs ?? "", track.dynamicRange.rawValue,
        ].joined(separator: "|")
    }
    private nonisolated static func bridgeCacheKey(
        videoTracks: [HLSBridgeTrack], audioTrack: HLSBridgeTrack, headers: [String: String]) -> String? {
        let videoKeys = videoTracks.compactMap(bridgeTrackCacheKey(for:))
        guard videoKeys.count == videoTracks.count, let audioKey = bridgeTrackCacheKey(for: audioTrack) else {
            return nil
        }
        let headerKey = headerCacheKey(headers)
        return ["route-plan-v8-media-identity", videoKeys.joined(separator: "@@"), audioKey, headerKey].joined(
            separator: "||")
    }
    private nonisolated static func headerCacheKey(_ headers: [String: String]) -> String {
        guard !headers.isEmpty else { return "-" }
        return headers.filter { key, _ in key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() != "cookie" }
            .map { key, value in
                let normalizedKey = key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                return "\(normalizedKey)=sha256:\(sha256Hex(value))"
            }.sorted().joined(separator: "&")
    }
    private nonisolated static func sha256Hex(_ value: String) -> String {
        BiliFastHexEncoder.sha256LowercaseHex(value)
    }
    private nonisolated static func normalizedCodec(_ codec: String?, mediaType: HLSBridgeTrack.MediaType) -> String {
        guard let codec, !codec.isEmpty else {
            switch mediaType {
            case .audio: return "mp4a.40.2"
            case .video: return "hvc1.1.6.L120.B0"
            }
        }
        return codec
    }
    nonisolated static func formatDuration(_ duration: TimeInterval) -> String {
        let clamped = max(duration, 0.001)
        let micros = Int64((clamped * 1_000_000.0).rounded(.toNearestOrEven))
        let whole = micros / 1_000_000
        let frac = Int(micros % 1_000_000)
        if frac >= 100_000 { return "\(whole).\(frac)" }
        if frac >= 10_000 { return "\(whole).0\(frac)" }
        if frac >= 1_000 { return "\(whole).00\(frac)" }
        if frac >= 100 { return "\(whole).000\(frac)" }
        if frac >= 10 { return "\(whole).0000\(frac)" }
        return "\(whole).00000\(frac)"
    }
}

enum HLSPlaylistAttributeFormatter {
    nonisolated static func frameRateAttribute(for frameRate: Double?) -> String {
        guard let frameRate, frameRate.isFinite, frameRate > 0 else { return "" }
        let millis = Int((frameRate * 1000.0).rounded(.toNearestOrEven))
        guard millis > 0 else { return "" }
        let whole = millis / 1000
        let frac = millis % 1000
        if frac == 0 { return ",FRAME-RATE=\(whole)" }
        let padded: String
        if frac >= 100 {
            padded = String(frac)
        } else if frac >= 10 {
            padded = "0\(frac)"
        } else {
            padded = "00\(frac)"
        }
        var trimmed = padded
        while trimmed.last == "0" { trimmed.removeLast() }
        return ",FRAME-RATE=\(whole).\(trimmed)"
    }
}

extension BiliVideoDynamicRange: Codable {}

extension HTTPByteRange: Codable {
    private enum CodingKeys: String, CodingKey { case start, endInclusive }
    nonisolated init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(start: c.decode(Int64.self, forKey: .start), endInclusive: c.decode(Int64.self,
            forKey: .endInclusive))
    }
    nonisolated func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(start, forKey: .start)
        try c.encode(endInclusive, forKey: .endInclusive)
    }
}

nonisolated struct HLSRendition: Codable, Sendable {
    let sourceURL: URL
    let fallbackSourceURLs: [URL]
    let mediaType: HLSBridgeTrack.MediaType
    let quality: Int?
    let initialization: HTTPByteRange
    let initializationData: Data?
    let references: [SIDXParser.Reference]
    let targetDuration: TimeInterval
    let bandwidth: Int
    let codec: String
    let mediaTimeOffset: TimeInterval
    let baseMediaDecodeTimeOffsetTicks: UInt64
    let dynamicRange: BiliVideoDynamicRange
    let dolbyVisionConfiguration: DolbyVisionCodecConfiguration?
    let videoColorInformation: VideoColorInformation?
    let hlsBaseLayerCodec: String?
    let dimensions: CGSize?
    let frameRate: Double?
    nonisolated init(sourceURL: URL, fallbackSourceURLs: [URL], mediaType: HLSBridgeTrack.MediaType, quality: Int?,
        initialization: HTTPByteRange, initializationData: Data?, references: [SIDXParser.Reference],
        targetDuration: TimeInterval, bandwidth: Int, codec: String, mediaTimeOffset: TimeInterval,
        baseMediaDecodeTimeOffsetTicks: UInt64, dynamicRange: BiliVideoDynamicRange,
        dolbyVisionConfiguration: DolbyVisionCodecConfiguration?, videoColorInformation: VideoColorInformation? = nil,
        hlsBaseLayerCodec: String?, dimensions: CGSize?, frameRate: Double?) {
        self.sourceURL = sourceURL
        self.fallbackSourceURLs = fallbackSourceURLs
        self.mediaType = mediaType
        self.quality = quality
        self.initialization = initialization
        self.initializationData = initializationData
        self.references = references
        self.targetDuration = targetDuration
        self.bandwidth = bandwidth
        self.codec = codec
        self.mediaTimeOffset = mediaTimeOffset
        self.baseMediaDecodeTimeOffsetTicks = baseMediaDecodeTimeOffsetTicks
        self.dynamicRange = dynamicRange
        self.dolbyVisionConfiguration = dolbyVisionConfiguration
        self.videoColorInformation = videoColorInformation
        self.hlsBaseLayerCodec = hlsBaseLayerCodec
        self.dimensions = dimensions
        self.frameRate = frameRate
    }
    nonisolated func rebindingSources(url: URL, fallbackURLs: [URL]) -> HLSRendition {
        if sourceURL == url && fallbackSourceURLs == fallbackURLs { return self }
        return HLSRendition(
            sourceURL: url, fallbackSourceURLs: fallbackURLs, mediaType: mediaType, quality: quality,
            initialization: initialization, initializationData: initializationData, references: references,
            targetDuration: targetDuration, bandwidth: bandwidth, codec: codec, mediaTimeOffset: mediaTimeOffset,
            baseMediaDecodeTimeOffsetTicks: baseMediaDecodeTimeOffsetTicks, dynamicRange: dynamicRange,
            dolbyVisionConfiguration: dolbyVisionConfiguration, videoColorInformation: videoColorInformation,
            hlsBaseLayerCodec: hlsBaseLayerCodec, dimensions: dimensions, frameRate: frameRate)
    }
    nonisolated var hlsCompatibleBaseLayerCodec: String {
        hlsBaseLayerCodec ?? DolbyVisionCodecConfiguration.hlsCompatibleBaseLayerCodec(from: codec)
    }
    nonisolated var hlsAdvertisedCodec: String {
        if dynamicRange == .dolbyVision, let dolbyVisionConfiguration {
            return dolbyVisionConfiguration.hlsAdvertisedCodec(baseLayerCodec: hlsCompatibleBaseLayerCodec)
        }
        if mediaType.isVideo, let hlsBaseLayerCodec { return hlsBaseLayerCodec }
        return codec
    }
    nonisolated var hlsVideoRangeAttribute: String {
        guard let hlsVideoRangeValue else { return "" }
        return ",VIDEO-RANGE=\(hlsVideoRangeValue)"
    }
    nonisolated var hlsVideoRangeValue: String? {
        if dynamicRange == .dolbyVision {
            return videoColorInformation?.hlsVideoRangeAttribute ?? dolbyVisionConfiguration?.hlsVideoRangeAttribute
        }
        // 非杜比轨（HDR10 / HLG）此前只依赖 init 段的 colr box。B 站部分 HDR10 流的
        // colr 缺失或 transfer 非 PQ/HLG 时，VIDEO-RANGE 会整个消失，AVPlayer 因此
        // 按 SDR 渲染（清晰度可选、能播，但没有 HDR 效果）。这里先信任 colr，再按
        // B 站权威画质码兜底，避免仅凭标题猜测动态范围。
        return videoColorInformation?.hlsVideoRangeAttribute
            ?? Self.hlsVideoRangeFallback(dynamicRange: dynamicRange, quality: quality)
    }
    /// B 站 HDR 真彩（125）与 HDR Vivid（129）均为 BT.2020 + PQ；其余 HDR10 场景
    /// 不做猜测，保持 nil 交给 init 段 colr 判定。
    nonisolated static func hlsVideoRangeFallback(dynamicRange: BiliVideoDynamicRange, quality: Int?) -> String? {
        switch dynamicRange {
        case .hlg: return "HLG"
        case .hdr10: guard let quality, quality == 125 || quality == 129 else { return nil }
            return "PQ"
        default: return nil
        }
    }
    nonisolated var hlsResolutionAttribute: String {
        guard mediaType.isVideo, let dimensions, dimensions.width > 0, dimensions.height > 0 else { return "" }
        return ",RESOLUTION=\(Int(dimensions.width))x\(Int(dimensions.height))"
    }
    nonisolated var hlsFrameRateAttribute: String {
        guard mediaType.isVideo else { return "" }
        return HLSPlaylistAttributeFormatter.frameRateAttribute(for: frameRate)
    }
    nonisolated var diagnosticSummary: String {
        var parts = [quality.map { "q\($0)" } ?? "q-", hlsAdvertisedCodec]
        if let videoRange = hlsVideoRangeValue { parts.append(videoRange) }
        if let videoColorInformation { parts.append("color=\(videoColorInformation.transferCharacteristics)") }
        return parts.joined(separator: " ")
    }
    nonisolated func playlist(baseURL: URL, routePrefix: String) -> String {
        let initURL = mediaURL(baseURL: baseURL, routePrefix: routePrefix, component: "init.mp4")
        let segmentPrefix = mediaURL(baseURL: baseURL, routePrefix: routePrefix, component: "segment-").absoluteString
        var output = ""
        output.reserveCapacity(192 + references.count * (segmentPrefix.utf8.count + 32))
        output += "#EXTM3U\n"
        output += "#EXT-X-VERSION:7\n"
        output += "#EXT-X-INDEPENDENT-SEGMENTS\n"
        output += "#EXT-X-PLAYLIST-TYPE:VOD\n"
        output += "#EXT-X-TARGETDURATION:\(Int(ceil(targetDuration)))\n"
        output += "#EXT-X-MAP:URI=\"\(initURL.absoluteString)\"\n"
        if references.isEmpty {
            output += "\n"
        } else {
            for (index, reference) in references.enumerated() {
                output += "#EXTINF:"
                output += LocalHLSBridge.formatDuration(reference.duration)
                output += ",\n"
                output += segmentPrefix
                output += String(index)
                output += ".m4s\n"
            }
        }
        output += "#EXT-X-ENDLIST"
        return output
    }
    nonisolated func registerStaticAndDynamicRoutes(
        routePrefix: String,
        into routes: inout [String: HLSProxyRoute],
        dynamicTracks: inout [String: HLSDynamicSegmentTrack]
    ) {
        let contentType = switch mediaType {
            case .audio: "audio/mp4"
            case .video: "video/mp4"
            }
        let routeBase = "/media/\(routePrefix)/"
        if let initializationData {
            routes["\(routeBase)init.mp4"] = .data(initializationData, contentType: contentType)
        } else {
            routes["\(routeBase)init.mp4"] = .remoteByteRange(
                url: sourceURL, fallbackURLs: fallbackSourceURLs, range: initialization, contentType: contentType,
                transform: nil)
        }
        let segmentTransform = baseMediaDecodeTimeOffsetTicks > 0
            ? HLSMediaSegmentTransform(baseMediaDecodeTimeOffset: baseMediaDecodeTimeOffsetTicks) : nil
        dynamicTracks[routePrefix] = HLSDynamicSegmentTrack(
            sourceURL: sourceURL,
            fallbackSourceURLs: fallbackSourceURLs,
            contentType: contentType,
            transform: segmentTransform,
            bandwidth: bandwidth,
            segmentRanges: references.map(\.range))
    }
    nonisolated func registerRoutes(routePrefix: String, into routes: inout [String: HLSProxyRoute]) {
        let contentType = switch mediaType {
            case .audio: "audio/mp4"
            case .video: "video/mp4"
            }
        routes.reserveCapacity(routes.count + references.count + 1)
        let routeBase = "/media/\(routePrefix)/"
        if let initializationData {
            routes["\(routeBase)init.mp4"] = .data(initializationData, contentType: contentType)
        } else {
            routes["\(routeBase)init.mp4"] = .remoteByteRange(
                url: sourceURL, fallbackURLs: fallbackSourceURLs, range: initialization, contentType: contentType,
                transform: nil)
        }
        let segmentTransform = baseMediaDecodeTimeOffsetTicks > 0
            ? HLSMediaSegmentTransform(baseMediaDecodeTimeOffset: baseMediaDecodeTimeOffsetTicks) : nil
        let segmentRoutePrefix = "\(routeBase)segment-"
        for (index, reference) in references.enumerated() {
            routes["\(segmentRoutePrefix)\(index).m4s"] = .remoteByteRange(
                url: sourceURL, fallbackURLs: fallbackSourceURLs, range: reference.range, contentType: contentType,
                transform: segmentTransform, bandwidth: bandwidth)
        }
    }
    nonisolated func seekMap(includeExtraSegment: Bool) -> HLSBridgeSeekMap {
        HLSBridgeSeekMap(
            sourceURLs: ([sourceURL] + fallbackSourceURLs).removingDuplicates(), initialization: initialization,
            segments: references.map {
                HLSBridgeSeekSegment(
                    startTime: max($0.startTime - mediaTimeOffset, 0), duration: $0.duration, range: $0.range)
            }, includeExtraSegment: includeExtraSegment)
    }
    nonisolated private func mediaURL(baseURL: URL, routePrefix: String, component: String) -> URL {
        baseURL.appendingPathComponent("media").appendingPathComponent(routePrefix).appendingPathComponent(component)
    }
}

nonisolated struct HLSBridgeRoutePlan: Sendable {
    let videoRenditions: [HLSRendition]
    let audioRendition: HLSRendition
    let masterPlaylistVersion: Int

    nonisolated func rebindingSources(videoTracks: [HLSBridgeTrack], audioTrack: HLSBridgeTrack) -> HLSBridgeRoutePlan {
        let reboundVideos = videoRenditions.enumerated().map { index, rendition -> HLSRendition in
            guard let track = videoTracks[safe: index] else { return rendition }
            return rendition.rebindingSources(url: track.url, fallbackURLs: track.fallbackURLs)
        }
        let reboundAudio = audioRendition.rebindingSources(url: audioTrack.url, fallbackURLs: audioTrack.fallbackURLs)
        return HLSBridgeRoutePlan(
            videoRenditions: reboundVideos, audioRendition: reboundAudio, masterPlaylistVersion: masterPlaylistVersion)
    }
}

nonisolated struct HLSDynamicSegmentTrack: Sendable {
    let sourceURL: URL
    let fallbackSourceURLs: [URL]
    let contentType: String
    let transform: HLSMediaSegmentTransform?
    let bandwidth: Int
    let segmentRanges: [HTTPByteRange]

    var segmentCount: Int { segmentRanges.count }

    nonisolated func route(forSegmentIndex index: Int) -> HLSProxyRoute? {
        guard segmentRanges.indices.contains(index) else { return nil }
        return .remoteByteRange(
            url: sourceURL, fallbackURLs: fallbackSourceURLs, range: segmentRanges[index],
            contentType: contentType, transform: transform, bandwidth: bandwidth)
    }
}

nonisolated enum HLSDynamicSegmentRouteParser {
    /// O(1) parser for `/media/<track>/segment-<idx>.m4s` without regex or array allocations.
    static func parse(_ relativePath: String) -> (trackPrefix: String, segmentIndex: Int)? {
        let prefix = "/media/"
        let suffix = ".m4s"
        let segmentMarker = "/segment-"
        guard relativePath.hasPrefix(prefix), relativePath.hasSuffix(suffix) else { return nil }
        let bodyStart = relativePath.index(relativePath.startIndex, offsetBy: prefix.count)
        let bodyEnd = relativePath.index(relativePath.endIndex, offsetBy: -suffix.count)
        guard bodyStart < bodyEnd else { return nil }
        let body = relativePath[bodyStart..<bodyEnd]
        guard let markerRange = body.range(of: segmentMarker) else { return nil }
        let trackPrefix = body[..<markerRange.lowerBound]
        let indexSlice = body[markerRange.upperBound...]
        guard !trackPrefix.isEmpty, !trackPrefix.contains("/"), !indexSlice.isEmpty else { return nil }
        var indexValue = 0
        for byte in indexSlice.utf8 {
            guard byte >= 0x30 && byte <= 0x39 else { return nil }
            let digit = Int(byte - 0x30)
            let (multiplied, overflow1) = indexValue.multipliedReportingOverflow(by: 10)
            let (added, overflow2) = multiplied.addingReportingOverflow(digit)
            guard !overflow1, !overflow2 else { return nil }
            indexValue = added
        }
        return (String(trackPrefix), indexValue)
    }
}

nonisolated struct HLSBridgeRenderedPlaylists: Sendable {
    let masterPlaylistURL: URL
    let routes: [String: HLSProxyRoute]
    let dynamicSegmentTracks: [String: HLSDynamicSegmentTrack]

    init(
        masterPlaylistURL: URL,
        routes: [String: HLSProxyRoute],
        dynamicSegmentTracks: [String: HLSDynamicSegmentTrack] = [:]
    ) {
        self.masterPlaylistURL = masterPlaylistURL
        self.routes = routes
        self.dynamicSegmentTracks = dynamicSegmentTracks
    }

    var totalRouteCount: Int {
        routes.count + dynamicSegmentTracks.values.reduce(0) { $0 + $1.segmentCount }
    }
}

nonisolated private final class HLSContinuationResumeGate: Sendable {
    private let didResume = OSAllocatedUnfairLock(initialState: false)
    func claim() -> Bool {
        didResume.withLock { flag in
            guard !flag else { return false }
            flag = true
            return true
        }
    }
}

nonisolated struct HLSSeekTarget: Hashable, Sendable {
    let session: ObjectIdentifier
    let isVideo: Bool
    let ranges: [HTTPByteRange]
}

private struct HLSBridgeSeekPlanner: Sendable {
    let video: HLSBridgeSeekMap?
    let audio: HLSBridgeSeekMap
    let headers: [String: String]
    nonisolated func alignedSeekTime(near playbackTime: TimeInterval) -> TimeInterval? {
        (video ?? audio).alignedSeekTime(near: playbackTime)
    }
    nonisolated func warm(
        _ target: HLSSeekTarget, around playbackTime: TimeInterval, metricsID: String?,
        recoveryScope: RecoveryRangeScope?, recoveryTraceID: String?
    ) async {
        guard !Task.isCancelled, let map = target.isVideo ? video : audio else { return }
        let start = CACurrentMediaTime()
        let track = target.isVideo ? "video" : "audio"
        let didWarm = await Self.warm(ranges: target.ranges, map: map, headers: headers, track: track,
            recoveryScope: recoveryScope, recoveryTraceID: recoveryTraceID)
        guard didWarm, !Task.isCancelled else { return }
        let elapsed = PlayerMetricsLog.elapsedMilliseconds(since: start)
        await MainActor.run {
            PlayerMetricsLog.record(.mediaCache, metricsID: metricsID ?? "hls-seek-warm", message:
                "seekWarm target=\(String(format: "%.2fs", playbackTime)) elapsed=\(String(format: "%.0fms", elapsed)) track=\(track)")
        }
    }
    private nonisolated static func warm(
        ranges: [HTTPByteRange], map: HLSBridgeSeekMap, headers: [String: String], track: String,
        recoveryScope: RecoveryRangeScope?, recoveryTraceID: String?) async -> Bool {
        guard !map.sourceURLs.isEmpty else { return false }
        var didWarm = false
        for range in ranges {
            guard !Task.isCancelled else { return didWarm }
            #if DEBUG
                let ticket = map.sourceURLs.first.flatMap { url in
                    recoveryScope?.begin(
                        identity: RecoveryRangeScope.identity(url: url, track: track, range: range), origin: "warm",
                        traceID: recoveryTraceID)
                }
                let onFirstByte: (@Sendable (URL, Int, Double, CFTimeInterval) async -> Void)? = {
                    sourceURL, count, _, at in
                    recoveryScope?.event(
                        ticket, "rangeFirstByte", source: "network", bytes: count, host: sourceURL.host, at: at)
                }
                let onComplete: (@Sendable (VideoRangeCacheFetchSource, URL, Int, Double) async -> Void)? = {
                    source, sourceURL, count, _ in
                    recoveryScope?.event(ticket, "rangeComplete",
                        source: source == .cache ? "cache" : source == .pending ? "joined" : "network", bytes: count,
                        host: sourceURL.host)
                }
            #else
                let onFirstByte: (@Sendable (URL, Int, Double, CFTimeInterval) async -> Void)? = nil
                let onComplete: (@Sendable (VideoRangeCacheFetchSource, URL, Int, Double) async -> Void)? = nil
            #endif
            do {
                #if DEBUG
                    _ = try await RecoveryRangeTaskContext.$current.withValue(ticket.map { .init(ticket: $0) }) {
                        return try await LocalHLSBridge.fetchByteRange(
                            range, from: map.sourceURLs, headers: headers, strategy: .fastFallback,
                            onFirstByte: onFirstByte, onComplete: onComplete)
                    }
                #else
                    _ = try await LocalHLSBridge.fetchByteRange(
                        range, from: map.sourceURLs, headers: headers, strategy: .fastFallback,
                        onFirstByte: onFirstByte, onComplete: onComplete)
                #endif
                guard !Task.isCancelled else { return didWarm }
                didWarm = true
            } catch {
                #if DEBUG
                    recoveryScope?.event(ticket, RecoveryTraceDiagnostics.rangeFailureEvent(error), source: "unknown")
                #endif
            }
        }
        return didWarm
    }
}

#if DEBUG
    enum LocalLiveHLSProxyTesting {
        nonisolated static func listenerRequiredLocalEndpoint() throws -> NWEndpoint? {
            try HLSLoopbackEndpointPolicy.tcpListenerParameters().requiredLocalEndpoint
        }
        nonisolated static func allowsConnectionEndpoint(_ endpoint: NWEndpoint) -> Bool {
            HLSLoopbackEndpointPolicy.allows(endpoint)
        }
    }
#endif

